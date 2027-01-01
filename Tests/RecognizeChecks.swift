import Foundation
import CoreImage

@main enum RecognizeChecks {
    static func main() throws {
        let path = URL(fileURLWithPath: CommandLine.arguments[1])
        let a = FaceAligner.arcFaceTemplate112
        let b = a.map { CGPoint(x: -$0.y * 1.25 + 180, y: $0.x * 1.25 + 20) }
        let t = FaceAligner.estimateSimilarityTransform(source: b, destination: a)!
        for (src, dst) in zip(b, a) {
            let pt = src.applying(t)
            precondition(hypot(pt.x - dst.x, pt.y - dst.y) < 0.0001)
        }
        precondition(FaceAligner.estimateSimilarityTransform(source: Array(repeating: .zero, count: 5), destination: a) == nil)
        let ctx = CGContext(data: nil, width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: 448,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let area = CGRect(x: 0, y: 0, width: 112, height: 112)
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(area)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 20, y: 80, width: 20, height: 20))
        let image = ctx.makeImage()!
        let crop = FaceAligner.aligned(image, points: a)!
        precondition(crop[20 * 112 + 30] > crop[90 * 112 + 30])
        precondition(crop.count == 112 * 112 && crop[0] > 0)
        let box = AntiSpoofCropSpec.cropRect(visionBoundingBox: CGRect(x: 0.8, y: 0.5, width: 0.2, height: 0.3),
                                               imageWidth: 1280, imageHeight: 720)!
        precondition(box.maxX == 1280 && box.width == 512 && box.minY >= 0)
        precondition(AntiSpoofCropSpec.cropRect(visionBoundingBox: .zero, imageWidth: 640, imageHeight: 480) == nil)
        let pad = AntiSpoofCropExtractor.extractGrayscaleCrop(from: image, cropRectTopLeft: area)!
        precondition(pad.count == 384 * 384 && abs(Int(pad[0]) - 76) <= 1)
        let cache = UnlockModelCache()
        let model = try cache.model(for: path)
        var cacheHit = false
        let reused = try cache.model(for: path) { cacheHit = $0 == "models.cacheHit" }
        precondition(model === reused && cacheHit)
        cache.clear()
        let reloaded = try cache.model(for: path)
        precondition(reloaded !== model)
        let id = try model.identify(crop)
        let prob = try model.liveness(pad)
        precondition((0...1).contains(prob) && id.isAdaFace && id.vector.count == 512)
        DispatchQueue.concurrentPerform(iterations: 4) { branch in
            if branch.isMultiple(of: 2) {
                let concurrentID = try! model.identify(crop)
                precondition((concurrentID.similarity(id) ?? 0) > 0.999)
            } else {
                let concurrentPAD = try! model.liveness(pad)
                precondition(abs(concurrentPAD - prob) < 0.001)
            }
        }
        precondition(FaceProfile(data: id.data)!.resembles(id))
        precondition(FaceProfile(revision: FaceProfile.adaRevision, values: [Float](repeating: 1, count: 64)) == nil)
        let old = FaceProfile(revision: 1, values: id.vector)!
        precondition(!old.resembles(id) && !id.resembles(old))
        precondition(!FaceSequence(reference: old).usesRecognizeMe)
        precondition(FaceSequence(reference: id).usesRecognizeMe && FaceSequence(reference: nil).usesRecognizeMe)
        func frame(_ score: Float, _ moved: Bool = false, profile: FaceProfile? = nil) -> RecognizeObservation {
            RecognizeObservation(identity: profile ?? id, points: moved ? b : a, live: score)
        }
        let good = frame(0.9), changed = frame(0.8, true)
        precondition(RecognizeObservation.failure([good, good, changed, frame(0.52)], lock: true) == .individual)
        precondition(RecognizeObservation.failure([good, good, changed, frame(0.53)], lock: true) == nil)
        precondition(RecognizeObservation.failure([good, frame(0.1), frame(0.1), changed], lock: true) == .median)
        precondition(RecognizeObservation.failure([good, good, good, good], lock: true) == .staticFrames)
        var scan = FaceSequence(unlock: id)!
        precondition(!scan.retryLiveness())
        for batch in 0...1 {
            for i in 0..<4 {
                scan.observe(yaw: 0, at: Double(batch * 4 + i) * 0.25, blinked: false) { id }
            }
            precondition(scan.phase == .complete && scan.samples.count == 4)
            if batch == 0 { precondition(scan.retryLiveness() && scan.samples.isEmpty) }
            else { precondition(!scan.retryLiveness()) }
        }
        precondition(RecognizeObservation.passes([good, good, changed, changed]))
        precondition(!RecognizeObservation.passes([good, good, good, good]))
        precondition(!RecognizeObservation.passes([good, good, changed]))
        precondition(!RecognizeObservation.passes([good, frame(.nan), changed, changed]))
        precondition(!RecognizeObservation.passes([good, frame(0.8, profile: old), changed, changed]))
        precondition(!RecognizeObservation.passes([good, frame(0.1), frame(0.1), changed]))
        precondition(!RecognizeObservation.passes([good, good, changed, frame(1, profile: FaceProfile(revision: id.revision, values: id.vector.map { -$0 })!)]))
        do { _ = try model.identify([0]); fatalError("invalid input") } catch RecognizeMe.Failure.incompatible {}
        print("RecognizeMe: both real models ran, 512-D identity, PAD, alignment, revision separation and replay checks passed.")
    }
}
