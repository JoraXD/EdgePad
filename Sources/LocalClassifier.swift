import CoreML
import CreateML
import Foundation
import TabularData

// Fit a small personal classifier on labelled presentation cues. Class balance
// and separate evaluation sessions matter more than training-set accuracy.
struct TrainingSet {
    static let kinds: [TrialKind] = [.day, .night, .print, .phone]
    static let perKind = 6
    private var examples: [TrialKind: [[String: Double]]] = [:]
    func count(_ kind: TrialKind) -> Int { examples[kind]?.count ?? 0 }
    var count: Int { Self.kinds.reduce(0) { $0 + count($1) } }
    var ready: Bool { Self.kinds.allSatisfy { count($0) == Self.perKind } }
    mutating func append(_ sample: SurfaceFeatures, for kind: TrialKind) -> Bool {
        guard sample.usable, Self.kinds.contains(kind), count(kind) < Self.perKind else { return false }
        examples[kind, default: []].append(sample.inputs)
        return true
    }
    enum Failure: Error { case incomplete, uninformative, invalid }
    func fit() throws -> Data {
        guard ready else { throw Failure.incomplete }
        let rows = Self.kinds.flatMap { examples[$0] ?? [] }
        var table = DataFrame()
        // Drop constant inputs, including flow when all samples lack texture.
        for key in rows[0].keys.sorted() {
            let values = rows.compactMap { $0[key] }
            guard values.count == rows.count else { throw Failure.invalid }
            if Set(values).count > 1 { table.append(column: Column(name: key, contents: values)) }
        }
        guard !table.columns.isEmpty else { throw Failure.uninformative }
        let labels = Self.kinds.flatMap {
            Array(repeating: $0.owner ? "person" : "surface", count: Self.perKind)
        }
        table.append(column: Column(name: "scene", contents: labels))
        let classifier = try MLLogisticRegressionClassifier(
            trainingData: table, targetColumn: "scene",
            parameters: .init(validation: .none))
        return try LocalClassifier.temporaryFile { url in
            try classifier.write(to: url)
            let data = try Data(contentsOf: url)
            let loaded = try LocalClassifier(data: data)
            // A degenerate model reporting only one class must never be enabled.
            let answers = try rows.map { try loaded.predict($0) }
            guard Set(answers).count == 2 else { throw Failure.uninformative }
            return data
        }
    }
}

final class LocalClassifier {
    private let model: MLModel
    private let compiled: URL
    static func temporaryFile<T>(_ block: (URL) throws -> T) throws -> T {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(
            at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        return try block(dir.appendingPathComponent("Surface.mlmodel"))
    }
    init(data: Data) throws {
        guard !data.isEmpty, data.count < 65536 else { throw TrainingSet.Failure.invalid }
        let path = try Self.temporaryFile { url -> URL in
            try data.write(to: url, options: .atomic)
            return try MLModel.compileModel(at: url)
        }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuOnly
            let loaded = try MLModel(contentsOf: path, configuration: config)
            guard loaded.modelDescription.predictedFeatureName == "scene" else {
                throw TrainingSet.Failure.invalid
            }
            self.model = loaded
            self.compiled = path
        } catch {
            try? FileManager.default.removeItem(at: path)
            throw error
        }
    }
    deinit { try? FileManager.default.removeItem(at: compiled) }
    func predict(_ inputs: [String: Double]) throws -> Bool {
        let required = model.modelDescription.inputDescriptionsByName.keys
        guard !required.isEmpty, required.allSatisfy({ inputs[$0]?.isFinite == true }) else {
            throw TrainingSet.Failure.invalid
        }
        let dictionary = inputs.filter { required.contains($0.key) }
        let answer = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: dictionary))
        guard let label = answer.featureValue(for: "scene")?.stringValue,
            label == "person" || label == "surface"
        else { throw TrainingSet.Failure.invalid }
        return label == "person"
    }
}
