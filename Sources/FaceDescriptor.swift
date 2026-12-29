import CoreML
import CoreVideo
import Vision

/// Runtime availability varies. Use only a newly observed face supplied by
/// this app's camera session. Never query Photos or system biometric data.
enum FaceDescriptor {
    // A compute backend can be unavailable even with a supported request.
    // Retry once, on this same frame, and only on a device advertised by Vision.
    static func perform(_ request: VNImageBasedRequest, on buffer: CVPixelBuffer) throws {
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
        } catch {
            guard let stages = try? request.supportedComputeStageDevices else { throw error }
            var changed = false
            for (stage, devices) in stages {
                if let cpu = devices.first(where: {
                    if case .cpu = $0 { return true }
                    return false
                }) {
                    request.setComputeDevice(cpu, for: stage)
                    changed = true
                }
            }
            guard changed else { throw error }
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
        }
    }

    static func extract(_ buffer: CVPixelBuffer, face: VNFaceObservation) -> FaceProfile? {
        guard let cls = NSClassFromString("VNCreateFaceprintRequest") as? VNImageBasedRequest.Type
        else { return nil }
        let request = cls.init(completionHandler: nil)
        guard let accepting = request as? VNFaceObservationAccepting else { return nil }
        accepting.inputFaceObservations = [face]
        do { try perform(request, on: buffer) } catch { return nil }
        let output = request.results as? [VNFaceObservation] ?? []
        guard output.count <= 1 else { return nil }
        // Some revisions populate the supplied observation in place.
        let candidates = output + [face]
        guard
            let descriptor = candidates.compactMap({ observation -> NSObject? in
                guard observation.responds(to: NSSelectorFromString("faceprint")) else { return nil }
                return observation.value(forKey: "faceprint") as? NSObject
            }).first,
            ["descriptorData", "elementType", "elementCount", "requestRevision"].allSatisfy({
                descriptor.responds(to: NSSelectorFromString($0))
            }),
            let data = descriptor.value(forKey: "descriptorData") as? Data,
            let count = (descriptor.value(forKey: "elementCount") as? NSNumber)?.intValue,
            let type = (descriptor.value(forKey: "elementType") as? NSNumber)?.uintValue,
            let revision = (descriptor.value(forKey: "requestRevision") as? NSNumber)?.uint64Value,
            type == VNElementType.float.rawValue, (64...4096).contains(count), data.count == count * 4
        else { return nil }
        let floats = data.withUnsafeBytes { bytes in
            (0..<count).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
        return FaceProfile(revision: revision, values: floats)
    }
}
