import AVFoundation

@main enum VerifyCapture {
    static func main() throws {
        var window = ExposureWindow()
        precondition(!window.ready(elapsed: 0, adjusting: false))
        precondition(!window.ready(elapsed: 0.18, adjusting: true))
        precondition(!window.ready(elapsed: 0.23, adjusting: false))
        precondition(window.ready(elapsed: 0.38, adjusting: false))
        precondition(window.ready(elapsed: 0.45, adjusting: true))
        let w = 640
        let h = 480
        var buffer: CVPixelBuffer?
        precondition(
            CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, nil, &buffer) == 0)
        let image = buffer!
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), 127, CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        var format: CMVideoFormatDescription?
        precondition(
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil, imageBuffer: image, formatDescriptionOut: &format) == noErr)
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        precondition(
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: image, formatDescription: format!, sampleTiming: &timing,
                sampleBufferOut: &sample) == noErr)
        var observation: EyeTracking.Status?
        let tracker = EyeTracking { s in observation = s }
        for _ in 0..<4 { tracker.process(sample!) }
        precondition(observation == .center, "Never complete a blink on a blank frame")
        precondition(!tracker.session.isRunning)
        var passed = false
        let checking = EyeTracking(
            sequence: FaceSequence(reference: nil), receiveProfile: { _ in passed = true }
        ) { state in
            precondition(state != .done && state != .matched && state != .registered)
        }
        for _ in 0..<5 { checking.process(sample!) }
        precondition(!passed && !checking.session.isRunning)
        var rejected = false
        let measuring = EyeTracking(
            sequence: FaceSequence(reference: nil), receiveProfile: { _ in fatalError("no profile on blank frame") }
        ) { state in
            if case .failed = state { rejected = true }
            precondition(state != .matched && state != .registered)
        }
        measuring.process(sample!)
        measuring.process(sample!)
        precondition(rejected && !measuring.session.isRunning, "repeated camera timestamp stops enrollment")
        print("Blank frame and repeated timestamp checks passed, camera stayed off.")
    }
}
