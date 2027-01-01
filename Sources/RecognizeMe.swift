// RecognizeMe 1.9.0 model adapter for EdgePad. All inference is local,
// with synchronized per-model inference. Only the identity vector goes to Keychain.
import VideoToolbox
import CoreML
import Vision
import Accelerate
import Foundation

struct RecognizeObservation {
    let identity: FaceProfile
    let points: [CGPoint]
    let live: Float

    // Four observations (passive for lock-screen verification; around movement
    // prompts during enrollment).
    // Never combine evidence across interruptions or partial attempts.
    enum FailureReason: String { case invalid, inconsistent, staticFrames, median, individual }
    static func passes(_ frames: [Self]) -> Bool { failure(frames, lock: false) == nil }

    static func failure(_ frames: [Self], lock: Bool) -> FailureReason? {
        guard frames.count == 4, frames.allSatisfy({
            $0.identity.isAdaFace && $0.points.count == 5 && (0...1).contains($0.live)
                && $0.points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
        }) else { return .invalid }
        var changed = false
        for (index, a) in frames.enumerated() {
            for b in frames.prefix(index) {
                guard let similarity = a.identity.similarity(b.identity), similarity >= FaceProfile.adaFloor else {
                    return .inconsistent
                }
                if similarity < 0.99995 || zip(a.points, b.points).contains(where: {
                    hypot($0.x - $1.x, $0.y - $1.y) >= 0.25
                }) { changed = true }
            }
        }
        guard changed else { return .staticFrames }
        let scores = frames.map(\.live).sorted()
        guard (scores[1] + scores[2]) / 2 >= 0.53 else { return .median }
        if lock && scores[0] < 0.53 { return .individual }
        return nil
    }
}

final class RecognizeMe: @unchecked Sendable {
    enum Failure: Error { case incompatible, prediction }
    private final class Runner {
        let model: MLModel
        let input: MLMultiArray
        let features: MLDictionaryFeatureProvider
        init(_ url: URL, side: Int, units: MLComputeUnits) throws {
            let config = MLModelConfiguration()
            config.computeUnits = units
            model = try MLModel(contentsOf: url, configuration: config)
            let shape = [1, 1, side, side].map { NSNumber(value: $0) }
            guard let spec = model.modelDescription.inputDescriptionsByName["facecrop"]?.multiArrayConstraint,
                  spec.shape == shape, spec.dataType == .float32 else { throw Failure.incompatible }
            input = try MLMultiArray(shape: shape, dataType: .float32)
            guard input.strides.suffix(2).map({ $0.intValue }) == [side, 1] else { throw Failure.incompatible }
            features = try MLDictionaryFeatureProvider(dictionary: ["facecrop": MLFeatureValue(multiArray: input)])
        }
        func predict(_ pixels: [UInt8]) throws -> MLFeatureProvider {
            guard pixels.count == input.count else { throw Failure.incompatible }
            input.withUnsafeMutableBufferPointer(ofType: Float.self) { values, _ in
                pixels.withUnsafeBufferPointer {
                    vDSP_vfltu8($0.baseAddress!, 1, values.baseAddress!, 1, vDSP_Length(pixels.count))
                }
            }
            defer {
                input.withUnsafeMutableBufferPointer(ofType: Float.self) { values, _ in
                    for i in values.indices { values[i] = 0 }
                }
            }
            return try model.prediction(from: features)
        }
    }

    private let face: Runner
    private let surface: Runner
    private let identityLock = NSLock()
    private let surfaceLock = NSLock()

    // Per-frame result storage: both branches must join before any evidence
    // can be returned. Independent locks protect each model's mutable input.
    private final class FrameBranches: @unchecked Sendable {
        private let lock = NSLock()
        private var identity: Result<FaceProfile?, Error>?
        private var surface: Result<Float?, Error>?
        func setIdentity(_ value: Result<FaceProfile?, Error>) {
            lock.withLock { identity = value }
        }
        func setSurface(_ value: Result<Float?, Error>) {
            lock.withLock { surface = value }
        }
        func joined() throws -> (FaceProfile, Float)? {
            try lock.withLock {
                guard let identity, let surface,
                      let profile = try identity.get(), let live = try surface.get() else { return nil }
                return (profile, live)
            }
        }
    }


    init(directory: URL, units: MLComputeUnits = .all) throws {
        face = try Runner(directory.appendingPathComponent("FacePrintArcFace.mlmodelc"), side: 112, units: units)
        surface = try Runner(directory.appendingPathComponent("AntiSpoofLiveness.mlmodelc"), side: 384, units: units)
        // Warm both models before opening the camera so the first frame cannot
        // time out during compilation. Never use these outputs as evidence.
        _ = try identify([UInt8](repeating: 127, count: 112 * 112))
        _ = try liveness([UInt8](repeating: 127, count: 384 * 384))
    }

    func identify(_ pixels: [UInt8]) throws -> FaceProfile {
        try identityLock.withLock {
            let output = try face.predict(pixels)
            guard let vector = output.featureValue(for: "faceprint")?.multiArrayValue,
                  vector.shape == [1, 512], vector.dataType == .float32,
                  let profile = FaceProfile(revision: FaceProfile.adaRevision,
                                            values: (0..<512).map { vector[$0].floatValue })
            else { throw Failure.prediction }
            return profile
        }
    }

    func liveness(_ pixels: [UInt8]) throws -> Float {
        try surfaceLock.withLock {
            let output = try surface.predict(pixels)
            guard let tensor = output.featureValue(for: "log_cosine")?.multiArrayValue,
                  tensor.shape == [1, 1], tensor.dataType == .float32 else { throw Failure.prediction }
            let probability = tensor[0].floatValue
            guard (0...1).contains(probability) else { throw Failure.prediction }
            return probability
        }
    }

    func sample(_ buffer: CVPixelBuffer, face: VNFaceObservation, includeSurface: Bool) throws
        -> (FaceProfile, RecognizeObservation?)? {
        var frame: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
              let image = frame else { return nil }
        guard let points = FaceAligner.extractFivePoints(from: face, imageWidth: CVPixelBufferGetWidth(buffer),
                                                          imageHeight: CVPixelBufferGetHeight(buffer))
        else { return nil }

        func identityForFrame() throws -> FaceProfile? {
            guard let pixels = FaceAligner.aligned(image, points: points),
                  let lo = pixels.min(), let hi = pixels.max(), hi > lo else { return nil }
            return try identify(pixels)
        }

        guard includeSurface else {
            guard let identity = try identityForFrame() else { return nil }
            return (identity, nil)
        }
        guard let box = AntiSpoofCropSpec.cropRect(visionBoundingBox: face.boundingBox,
                                                    imageWidth: CGFloat(image.width), imageHeight: CGFloat(image.height))
        else { return nil }

        // Adapted from RecognizeMe IdentityMatcher.swift (GPL-3.0-only,
        // Ryo/RyouDYFZ, 2026; commit 848745cc95c8aef8571500a95767831d619304fe):
        // overlap alignment/identity with PAD crop/inference on the same
        // immutable image, then join both before accepting the observation.
        let branches = FrameBranches()
        DispatchQueue.concurrentPerform(iterations: 2) { branch in
            if branch == 0 {
                branches.setIdentity(Result { try identityForFrame() })
            } else {
                branches.setSurface(Result {
                    guard let crop = AntiSpoofCropExtractor.extractGrayscaleCrop(from: image, cropRectTopLeft: box)
                    else { return nil }
                    return try liveness(crop)
                })
            }
        }
        guard let (identity, live) = try branches.joined() else { return nil }
        return (identity, RecognizeObservation(identity: identity, points: points, live: live))
    }
}


// Retain compiled models, not observations or verification state, between
// attempts. The cache queue serializes warmup, reuse and eviction.
final class UnlockModelCache: @unchecked Sendable {
    static let shared = UnlockModelCache()
    private let queue = DispatchQueue(label: "ru.justsurp.EdgePad.unlockModels", qos: .userInitiated)
    private var cached: (URL, RecognizeMe)?
    private let pressure: DispatchSourceMemoryPressure
    init() {
        pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
        pressure.setEventHandler { [weak self] in self?.cached = nil }
        pressure.resume()
    }

    private func load(_ directory: URL, event: (String) -> Void) throws -> RecognizeMe {
        if let (url, model) = cached, url == directory {
            event("models.cacheHit")
            return model
        }
        let model: RecognizeMe
        do { model = try RecognizeMe(directory: directory) }
        catch { model = try RecognizeMe(directory: directory, units: .cpuOnly) }
        cached = (directory, model)
        return model
    }

    func prewarm(directory: URL, event: @escaping (String) -> Void) {
        queue.async { [self] in
            event("models.prewarmStarted")
            do {
                _ = try load(directory, event: event)
                event("models.prewarmReady")
            } catch { event("models.prewarmFailed") }
        }
    }

    func model(for directory: URL, event: (String) -> Void = { _ in }) throws -> RecognizeMe {
        try queue.sync { try load(directory, event: event) }
    }

    func clear() {
        queue.async { [self] in cached = nil }
    }
}
