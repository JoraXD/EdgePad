// RecognizeMe 1.9.0 model adapter for EdgePad. All inference is local,
// on the serial session queue. Only the identity vector goes to Keychain.
import VideoToolbox
import CoreML
import Vision
import Accelerate

struct RecognizeObservation {
    let identity: FaceProfile
    let points: [CGPoint]
    let live: Float

    // Four observations, two on either side of the movement challenge.
    // Never combine evidence across interruptions or partial attempts.
    static func passes(_ frames: [Self]) -> Bool {
        guard frames.count == 4, frames.allSatisfy({
            $0.identity.isAdaFace && $0.points.count == 5 && (0...1).contains($0.live)
                && $0.points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
        }) else { return false }
        let scores = frames.map(\.live).sorted()
        guard (scores[1] + scores[2]) / 2 >= 0.53 else { return false }
        var changed = false
        for (index, a) in frames.enumerated() {
            for b in frames.prefix(index) {
                guard let similarity = a.identity.similarity(b.identity), similarity >= FaceProfile.adaFloor else {
                    return false
                }
                if similarity < 0.99995 || zip(a.points, b.points).contains(where: {
                    hypot($0.x - $1.x, $0.y - $1.y) >= 0.25
                }) { changed = true }
            }
        }
        return changed
    }
}

final class RecognizeMe {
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
            return try model.prediction(from: features)
        }
    }

    private let face: Runner
    private let surface: Runner


    init(directory: URL, units: MLComputeUnits = .all) throws {
        face = try Runner(directory.appendingPathComponent("FacePrintArcFace.mlmodelc"), side: 112, units: units)
        surface = try Runner(directory.appendingPathComponent("AntiSpoofLiveness.mlmodelc"), side: 384, units: units)
        // Warm both models before opening the camera so the first frame cannot
        // time out during compilation. Never use these outputs as evidence.
        _ = try identify([UInt8](repeating: 127, count: 112 * 112))
        _ = try liveness([UInt8](repeating: 127, count: 384 * 384))
    }

    func identify(_ pixels: [UInt8]) throws -> FaceProfile {
        let output = try face.predict(pixels)
        guard let vector = output.featureValue(for: "faceprint")?.multiArrayValue,
              vector.shape == [1, 512], vector.dataType == .float32,
              let profile = FaceProfile(revision: FaceProfile.adaRevision,
                                        values: (0..<512).map { vector[$0].floatValue })
        else { throw Failure.prediction }
        return profile
    }

    func liveness(_ pixels: [UInt8]) throws -> Float {
        let output = try surface.predict(pixels)
        guard let tensor = output.featureValue(for: "log_cosine")?.multiArrayValue,
              tensor.shape == [1, 1], tensor.dataType == .float32 else { throw Failure.prediction }
        let probability = tensor[0].floatValue
        guard (0...1).contains(probability) else { throw Failure.prediction }
        return probability
    }

    func sample(_ buffer: CVPixelBuffer, face: VNFaceObservation, includeSurface: Bool) throws
        -> (FaceProfile, RecognizeObservation?)? {
        var frame: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
              let image = frame else { return nil }
        guard let points = FaceAligner.extractFivePoints(from: face, imageWidth: CVPixelBufferGetWidth(buffer),
                                                          imageHeight: CVPixelBufferGetHeight(buffer)),
              let pixels = FaceAligner.aligned(image, points: points),
              let lo = pixels.min(), let hi = pixels.max(), hi > lo
        else { return nil }
        let identity = try identify(pixels)
        guard includeSurface else { return (identity, nil) }
        guard let box = AntiSpoofCropSpec.cropRect(visionBoundingBox: face.boundingBox,
                                                    imageWidth: CGFloat(image.width), imageHeight: CGFloat(image.height)),
              let crop = AntiSpoofCropExtractor.extractGrayscaleCrop(from: image, cropRectTopLeft: box)
        else { return nil }
        return (identity, RecognizeObservation(identity: identity, points: points, live: try liveness(crop)))
    }
}
