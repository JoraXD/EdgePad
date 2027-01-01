import AVFoundation
import CoreImage
import Vision

struct ExposureWindow {
    private var stableSince: Double?
    mutating func ready(elapsed: Double, adjusting: Bool) -> Bool {
        if elapsed >= 0.45 { return true }
        if adjusting { stableSince = nil; return false }
        if stableSince == nil { stableSince = elapsed }
        return elapsed >= 0.22 && elapsed - (stableSince ?? elapsed) >= 0.13
    }
}

/// Extract on the capture queue. Only guidance and the
/// final descriptor leave it. Never export or retain a sample buffer.
final class EyeTracking: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Status: Equatable {
        case starting, warming, center, closer, single, open, blink, reopen, done
        case failed(String)
        case turn(FaceSequence.Direction)
        case recenter, scanning, matched, registered
        case mismatch, blocked

        var instruction: String {
            switch self {
            case .starting: return "Включаю камеру…"
            case .warming: return "Камера адаптируется к освещению…"
            case .center: return "Посмотри прямо в камеру"
            case .closer: return "Придвинься чуть ближе"
            case .single: return "В кадре должно быть одно лицо"
            case .open: return "Посмотри прямо, глаза открыты"
            case .blink: return "Моргни обоими глазами"
            case .reopen: return "Открой глаза"
            case .done: return "Моргание распознано"
            case .failed(let reason): return reason
            case .turn(.left): return "Поверни голову влево"
            case .turn(.right): return "Поверни голову вправо"
            case .recenter: return "Снова посмотри прямо"
            case .scanning: return "Смотри прямо"
            case .matched: return "Лицо совпало с профилем"
            case .registered: return "Профиль сохранён"
            case .mismatch: return "Лицо не совпало"
            case .blocked: return "Не удалось подтвердить живое лицо"
            }
        }
    }

    private let queue = DispatchQueue(label: "ru.justsurp.EdgePad.eyes", qos: .userInitiated)
    let session = AVCaptureSession()
    private var stopped = false
    private let report: (Status) -> Void
    private let lifecycle: (String) -> Void
    private var didReportFirstFrame = false
    private var exposureStart: Double?
    private var exposure = ExposureWindow()
    private var cameraDevice: AVCaptureDevice?
    private var exposureReady = false
    private var sequence: FaceSequence?
    private let canCapture: () -> Bool
    private var recognition: RecognizeMe?
    private var evidence = [RecognizeObservation]()
    private var lastCameraTime: Double?
    private var completed = false
    private var missingPrints = 0
    private var lastSeen: Double?
    private let receiveProfile: ((FaceProfile) -> Void)?
    private var lastStatus: Status?
    private var blink = BlinkDetector()
    private var previousBox: CGRect?
    private var visionErrors = 0
    private lazy var fallbackDetector = CIDetector(
        ofType: CIDetectorTypeFace, context: CIContext(options: [.useSoftwareRenderer: true]),
        options: [CIDetectorAccuracy: CIDetectorAccuracyLow, CIDetectorMinFeatureSize: 0.14])
    private let request: VNDetectFaceLandmarksRequest = {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        request.constellation = .constellation76Points
        return request
    }()
    private lazy var eyeDetector = CIDetector(
        ofType: CIDetectorTypeFace, context: nil,
        options: [CIDetectorAccuracy: CIDetectorAccuracyLow, CIDetectorMinFeatureSize: 0.3])

    init(
        sequence: FaceSequence? = nil,
        receiveProfile: ((FaceProfile) -> Void)? = nil,
        canCapture: @escaping () -> Bool = { true },
        lifecycle: @escaping (String) -> Void = { _ in },
        report: @escaping (Status) -> Void
    ) {
        self.canCapture = canCapture
        self.lifecycle = lifecycle
        self.sequence = sequence
        self.receiveProfile = receiveProfile
        self.report = report
    }

    private func send(_ status: Status) {
        guard status != lastStatus, !stopped else { return }
        lastStatus = status
        report(status)
    }

    func start() {
        queue.async { [self] in
            guard !stopped else { return }
            if sequence?.usesRecognizeMe == true {
                lifecycle("models.loading")
                guard #available(macOS 15, *) else {
                    send(.failed("Для RecognizeMe нужна macOS 15 или новее."))
                    return
                }
                guard let folder = ModelResources.directory() else {
                    send(.failed("Не найдены проверенные модели RecognizeMe. Проверь сборку EdgePad."))
                    return
                }
                do {
                    if sequence?.lockAttempt == true {
                        recognition = try UnlockModelCache.shared.model(for: folder, event: lifecycle)
                    } else {
                        do { recognition = try RecognizeMe(directory: folder) }
                        catch { recognition = try RecognizeMe(directory: folder, units: .cpuOnly) }
                    }
                } catch {
                    send(.failed("Не удалось загрузить модели RecognizeMe. Проверь сборку EdgePad."))
                    return
                }
            }
            lifecycle("models.ready")
            // Let any cancellation queued during warmup run before camera startup.
            queue.async { [self] in openCamera() }
        }
    }

    private func openCamera(retry: Int = 0) {
        guard !stopped && canCapture() else { lifecycle("camera.cancelled.beforeOpen"); return }
        lifecycle("camera.configuring")
        guard
            let camera = AVCaptureDevice.default(
                .builtInWideAngleCamera, for: .video, position: .unspecified),
            camera.deviceType == .builtInWideAngleCamera, camera.isConnected, !camera.isSuspended,
            !camera.isContinuityCamera,
            let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
        else {
            if sequence?.lockAttempt == true, retry < 3,
               AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                lifecycle("camera.retry")
                queue.asyncAfter(deadline: .now() + .milliseconds(120 << retry)) { [weak self] in
                    self?.openCamera(retry: retry + 1)
                }
                return
            }
            send(.failed("Встроенная камера недоступна"))
            return
        }
        cameraDevice = camera
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        guard session.canAddOutput(output) else {
            send(.failed("Нет видеосигнала"))
            return
        }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        if let c = output.connection(with: .video), c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = false
        }
        guard canCapture() else { lifecycle("camera.cancelled.beforeStart"); return }
        lifecycle("camera.starting")
        session.startRunning()
        lifecycle(session.isRunning ? "camera.running" : "camera.notRunning")
        if !session.isRunning { send(.failed("Камера занята")) }
    }

    private func failMeasurement(_ text: String = "Попытка прервана. Держи лицо в кадре.") {
        completed = true
        send(.failed(text))
    }

    private func descriptor(_ image: CVPixelBuffer, face: VNFaceObservation, collect: Bool = false) -> FaceProfile? {
        guard sequence?.usesRecognizeMe == true else {
            return FaceDescriptor.extract(image, face: face)
        }
        guard let recognition else { return nil }
        do {
            guard let (identity, frame) = try recognition.sample(image, face: face, includeSurface: collect)
            else { return nil }
            if let frame { evidence.append(frame) }
            return identity
        } catch {
            failMeasurement("Ошибка расчёта RecognizeMe. Повтори проверку.")
            return nil
        }
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            for case let output as AVCaptureVideoDataOutput in session.outputs {
                output.setSampleBufferDelegate(nil, queue: nil)
            }
            if session.isRunning { session.stopRunning() }
            lifecycle("camera.stopped")
        }
    }

    private func closedEyes(_ buffer: CVPixelBuffer, box: CGRect) -> Bool? {
        guard let eyeDetector else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        let bounds = VNImageRectForNormalizedRect(box, Int(image.extent.width), Int(image.extent.height))
        let crop = bounds.insetBy(dx: -0.35 * bounds.width, dy: -0.38 * bounds.height)
            .integral.intersection(image.extent)
        guard crop.width > 0 && crop.height > 0 else { return nil }
        let scale = min(1, 320 / max(crop.width, crop.height))
        let patch = image.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let features = eyeDetector.features(in: patch, options: [CIDetectorEyeBlink: true])
        guard features.count == 1, let face = features.first as? CIFaceFeature,
            face.hasLeftEyePosition && face.hasRightEyePosition
        else { return nil }
        return face.leftEyeClosed && face.rightEyeClosed
    }

    // Keep working if Vision cannot allocate its processing buffers. Stay
    // with one detector for the rest of the session to avoid mixing baselines.
    private func processFallback(_ buffer: CVPixelBuffer, at time: Double) {
        guard sequence == nil else {
            send(.failed("Vision недоступен. Сравнение остановлено."))
            return
        }
        guard let fallbackDetector else {
            send(.failed("Не удалось обработать видео"))
            return
        }
        let image = CIImage(cvPixelBuffer: buffer)
        let factor = min(1, 640 / image.extent.width)
        let reduced = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        let features = fallbackDetector.features(in: reduced, options: [CIDetectorEyeBlink: true])
        guard features.count == 1, let face = features.first as? CIFaceFeature,
            face.hasLeftEyePosition && face.hasRightEyePosition
        else {
            if features.count > 1 {
                blink.reset()
                previousBox = nil
                send(.single)
            } else {
                blink.missing(at: time)
                if blink.phase == .acquiring { send(.center) }
            }
            return
        }
        trackPosition(face.bounds)
        if face.leftEyeClosed != face.rightEyeClosed {
            blink.missing(at: time)
            return
        }
        let closed = face.leftEyeClosed && face.rightEyeClosed
        blink.classified(closed: closed, at: time)
        updateHint()
    }

    private func trackingGap(_ reason: String) {
        if sequence?.lockAttempt == true, sequence?.samples.isEmpty == false {
            lifecycle("tracking." + reason)
            if sequence?.restartTracking() == true {
                evidence.removeAll()
                previousBox = nil
                lastSeen = nil
                blink.reset()
                lifecycle("recognition.reacquiring")
                return
            }
        }
        sequence?.interrupt()
    }

    private func trackPosition(_ box: CGRect) {
        if let prev = previousBox,
            prev.intersection(box).width < min(prev.width, box.width) * 0.55
                || prev.intersection(box).height < min(prev.height, box.height) * 0.55
        {
            blink.reset()
            trackingGap("position")
        }
        previousBox = box
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        process(sample)
    }

    func process(_ sample: CMSampleBuffer) {
        guard !stopped, !completed, sequence != nil || blink.phase != .complete,
            let buffer = CMSampleBufferGetImageBuffer(sample)
        else {
            return
        }
        if !didReportFirstFrame { didReportFirstFrame = true; lifecycle("camera.firstFrame") }
        if sequence?.lockAttempt == true && !canCapture() {
            failMeasurement("Попытка остановлена")
            return
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if sequence != nil {
            guard timestamp.isFinite, lastCameraTime.map({ timestamp > $0 }) ?? true else {
                failMeasurement("Сбой временных меток камеры.")
                return
            }
            lastCameraTime = timestamp
        }
        let now = timestamp.isFinite ? timestamp : ProcessInfo.processInfo.systemUptime
        // The first frames after AVCaptureSession starts can be underexposed
        // or blurred while the built-in camera settles. Never use them as
        // lock-screen identity or PAD evidence.
        if sequence?.lockAttempt == true, !exposureReady {
            if exposureStart == nil {
                exposureStart = now
                lifecycle("camera.exposureSettling")
                send(.warming)
            }
            guard exposure.ready(elapsed: now - (exposureStart ?? now),
                                 adjusting: cameraDevice?.isAdjustingExposure ?? true) else { return }
            exposureReady = true
            lifecycle("camera.exposureReady")
        }
        if visionErrors >= 3 {
            processFallback(buffer, at: now)
            return
        }
        do {
            try FaceDescriptor.perform(request, on: buffer)
            visionErrors = 0
        } catch {
            visionErrors += 1
            if visionErrors == 3 {
                blink.reset()
                previousBox = nil
                processFallback(buffer, at: now)
            } else {
                blink.missing(at: now)
            }
            return
        }
        let faces = request.results ?? []
        guard faces.count == 1, let face = faces.first else {
            if faces.isEmpty, sequence?.lockAttempt == true, sequence?.samples.isEmpty == false {
                trackingGap("missing")
                if sequence?.phase != .rejected { send(.center); return }
            }
            if sequence?.lockAttempt == true && (faces.count > 1 || sequence?.phase == .rejected) {
                failMeasurement("Лицо потеряно или в кадре несколько человек")
                return
            }
            if faces.count > 1 || now - (lastSeen ?? now) >= 0.18 {
                sequence?.interrupt()
                blink.reset()
            }
            if faces.count > 1 {
                blink.reset()
                previousBox = nil
                send(.single)
            } else {
                blink.missing(at: now)
                if blink.phase == .acquiring { send(.center) }
            }
            return
        }
        let box = face.boundingBox
        if let lastSeen, now - lastSeen > 0.32 {
            trackingGap("frameGap")
            blink.reset()
        }
        lastSeen = now
        trackPosition(box)
        guard box.width > (sequence == nil ? 0.13 : 0.16) else {
            trackingGap("distance")
            blink.reset()
            send(.closer)
            return
        }
        if let step = sequence?.phase {
            if step == .rejected {
                if let rejection = sequence?.rejection { lifecycle("recognition.rejected.\(rejection.rawValue)") }
                failMeasurement("Потеряно отслеживание лица"); return
            }
            guard let yaw = face.yaw?.doubleValue, abs(face.pitch?.doubleValue ?? 0) < 0.44 else {
                blink.reset()
                send(.center)
                return
            }
            if step != .blink {
                advance(buffer, face: face, yaw: yaw, at: now)
                return
            }
            if abs(yaw) > 0.15 {
                blink.reset()
                send(.center)
                return
            }
        }
        guard abs(face.yaw?.doubleValue ?? 0) <= 0.32, abs(face.pitch?.doubleValue ?? 0) <= 0.42 else {
            blink.reset()
            send(.center)
            return
        }
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let closed = closedEyes(buffer, box: box)
        guard let landmarks = face.landmarks,
            let left = landmarks.leftEye?.pointsInImage(imageSize: size),
            let right = landmarks.rightEye?.pointsInImage(imageSize: size),
            let l = Eyelid.aperture(left), let r = Eyelid.aperture(right)
        else {
            blink.withoutContours(bilateralClosure: closed, at: now)
            if blink.phase == .acquiring { send(.closer) }
            if blink.phase == .closed { send(.reopen) }
            return
        }
        blink.observe(.init(left: l, right: r), bilateralClosure: closed, at: now)
        if sequence != nil {
            if blink.phase == .complete {
                advance(buffer, face: face, yaw: face.yaw?.doubleValue ?? 0, at: now)
                return
            }
            // Maintain continuity while calibrating. No faceprint is used here.
            sequence?.observe(yaw: 0, at: now, blinked: false, sample: { nil })
        }
        updateHint()
    }

    private func advance(_ buffer: CVPixelBuffer, face: VNFaceObservation, yaw: Double, at time: Double) {
        guard var current = sequence else { return }
        if current.samples.isEmpty { evidence.removeAll(keepingCapacity: true) }
        let oldSampleCount = current.samples.count
        let oldMisses = current.initialMisses
        let oldEvidenceCount = evidence.count
        current.observe(yaw: yaw, at: time, blinked: blink.phase == .complete) {
            let value = descriptor(buffer, face: face, collect: true)
            missingPrints = value == nil ? missingPrints + 1 : 0
            return value
        }
        // discard PAD observations for candidates that did not become part
        // of the accepted identity sequence. No cross-person evidence mixing.
        if current.samples.count == oldSampleCount, evidence.count > oldEvidenceCount {
            evidence.removeSubrange(oldEvidenceCount..<evidence.count)
        }
        guard !completed else { return }
        sequence = current
        if current.lockAttempt {
            if current.initialMisses != oldMisses { lifecycle("recognition.initialCandidateRejected") }
            if current.samples.count > oldSampleCount { lifecycle("recognition.sampleAccepted") }
            if current.phase == .complete { lifecycle("recognition.passiveQuorumReady") }
        }
        blink.reset()
        guard missingPrints < 5 else {
            completed = true
            send(.failed("Не видны черты лица. Посмотри прямо в камеру и проверь свет."))
            return
        }
        switch current.phase {
        case .start, .finish: send(.scanning)
        case .turn(let side): send(.turn(side))
        case .blink: send(.open)
        case .recenter: send(.recenter)
        case .complete:
            completed = true
            guard let profile = FaceProfile.combine(current.samples), let receiveProfile else {
                send(.failed("Сравнение не завершено"))
                return
            }
            if current.usesRecognizeMe {
                guard evidence.map(\.identity) == current.samples else {
                    send(.failed("Не хватает кадров для проверки."))
                    return
                }
                if let reason = RecognizeObservation.failure(evidence, lock: current.lockAttempt) {
                    lifecycle("recognition.liveness.\(reason.rawValue)")
                    if (reason == .individual || reason == .median), canCapture(), current.retryLiveness() {
                        evidence.removeAll(keepingCapacity: true)
                        sequence = current
                        completed = false
                        lifecycle("recognition.liveness.retry")
                        send(.scanning)
                        return
                    }
                    send(.blocked)
                    return
                }
            }
            receiveProfile(profile)
        case .rejected:
            completed = true
            if let rejection = current.rejection { lifecycle("recognition.rejected.\(rejection.rawValue)") }
            send(.mismatch)
        }
    }

    private func updateHint() {
        switch blink.phase {
        case .acquiring: send(.open)
        case .ready: send(.blink)
        case .closed: send(.reopen)
        case .complete: send(.done)
        }
    }
}
