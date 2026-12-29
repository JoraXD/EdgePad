import AVFoundation
import CoreImage
import Vision

/// Extract on the capture queue. Only guidance, surface measurements and the
/// final descriptor leave it. Never export or retain a sample buffer.
final class EyeTracking: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Status: Equatable {
        case starting, center, closer, single, open, blink, reopen, done
        case failed(String)
        case turn(FaceSequence.Direction)
        case recenter, scanning, matched, registered
        case lighting(LightCue)
        case learned, mismatch
        case blocked(TrialResult)

        var instruction: String {
            switch self {
            case .starting: return "Включаю камеру…"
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
            case .lighting(let cue): return cue.index == 0 ? "Не двигайся несколько секунд" : "Смотри в камеру"
            case .learned: return "Образец добавлен"
            case .mismatch: return "Лицо не совпало"
            case .blocked(let reason): return reason.title
            }
        }
    }

    private let queue = DispatchQueue(label: "ru.justsurp.EdgePad.eyes", qos: .userInitiated)
    let session = AVCaptureSession()
    private var stopped = false
    private let report: (Status) -> Void
    private var sequence: FaceSequence?
    private var probe: LightProbe?
    private let canCapture: () -> Bool
    private let training: Bool
    private let classifier: LocalClassifier?
    private let measured: ((ProbeReport) -> Void)?
    private var probeFinished = false
    private var lastProbeBox: CGRect?
    private var probeStarted: Double?
    private var recognition: RecognizeMe?
    private var evidence = [RecognizeObservation]()
    private var firstPrint: FaceProfile?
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
        sequence: FaceSequence? = nil, probe: LightProbe? = nil, training: Bool = false,
        classifier: LocalClassifier? = nil, measured: ((ProbeReport) -> Void)? = nil,
        receiveProfile: ((FaceProfile) -> Void)? = nil,
        canCapture: @escaping () -> Bool = { true },
        report: @escaping (Status) -> Void
    ) {
        self.canCapture = canCapture
        self.sequence = sequence
        self.probe = probe
        self.training = training
        self.classifier = classifier
        self.measured = measured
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
                guard #available(macOS 15, *), let root = Bundle.main.resourceURL else {
                    send(.failed("Для RecognizeMe нужна macOS 15 или новее."))
                    return
                }
                let folder = root.appendingPathComponent("RecognizeMe")
                do {
                    recognition = try RecognizeMe(directory: folder)
                } catch {
                    do { recognition = try RecognizeMe(directory: folder, units: .cpuOnly) }
                    catch {
                        send(.failed("Не удалось загрузить модели RecognizeMe. Проверь сборку EdgePad."))
                        return
                    }
                }
            }
            // Let any cancellation queued during warmup run before camera startup.
            queue.async { [self] in openCamera() }
        }
    }

    private func openCamera() {
        guard !stopped && canCapture() else { return }
        guard
            let camera = AVCaptureDevice.default(
                .builtInWideAngleCamera, for: .video, position: .unspecified),
            camera.deviceType == .builtInWideAngleCamera, camera.isConnected, !camera.isSuspended,
            !camera.isContinuityCamera,
            let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
        else {
            send(.failed("Встроенная камера недоступна"))
            return
        }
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
        guard canCapture() else { return }
        session.startRunning()
        if !session.isRunning { send(.failed("Камера занята")) }
    }

    func displayed(_ cue: LightCue) {
        queue.async { [self] in
            guard !stopped, !completed else { return }
            guard let clock = session.synchronizationClock else {
                failMeasurement("Не удалось синхронизировать экран и камеру.")
                return
            }
            probe?.presented(cue, at: CMClockGetTime(clock).seconds)
        }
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

    private func illuminate(_ image: CVPixelBuffer, _ face: VNFaceObservation, at time: Double) {
        guard var active = probe else { return }
        guard let yaw = face.yaw?.doubleValue, abs(yaw) < 0.19,
            abs(face.pitch?.doubleValue ?? 0) < 0.32,
            let value = SurfaceSample.read(image, box: face.boundingBox)
        else {
            if probeStarted != nil { failMeasurement() } else { send(.center) }
            return
        }
        let box = face.boundingBox
        if let origin = lastProbeBox,
            abs(box.midX - origin.midX) > origin.width * 0.22
                || abs(box.midY - origin.midY) > origin.height * 0.22
                || abs(box.width / origin.width - 1) > 0.25
        {
            failMeasurement("Лицо сместилось. Повтори попытку.")
            return
        }
        if probeStarted == nil {
            if !training {
                guard let first = descriptor(image, face: face) else {
                    if !completed { send(.center) }
                    return
                }
                firstPrint = first
            }
            lastProbeBox = box
            probeStarted = time
        }
        let step = active.observe(value, at: time)
        probe = active
        switch step {
        case .display(let cue): send(.lighting(cue))
        case .measuring: break
        case .invalid: failMeasurement("Проверь свет и положение лица. Данных недостаточно.")
        case .finished(let sample):
            let accepted: Bool?
            do { accepted = try classifier?.predict(sample.inputs) } catch {
                failMeasurement("Ошибка Core ML. Проверь локальную модель.")
                return
            }
            let result = ProbeReport(features: sample, modelAccepted: accepted)
            measured?(result)
            probe = nil
            probeFinished = true
            if training {
                completed = true
                send(.learned)
                return
            }
            if let rejection = result.rejection {
                completed = true
                send(.blocked(rejection))
                return
            }
            guard sequence != nil, let firstPrint,
                let after = descriptor(image, face: face), firstPrint.resembles(after)
            else {
                if !completed { failMeasurement("Не удалось подтвердить непрерывность съёмки.") }
                return
            }
            send(.scanning)
        }
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            for case let output as AVCaptureVideoDataOutput in session.outputs {
                output.setSampleBufferDelegate(nil, queue: nil)
            }
            if session.isRunning { session.stopRunning() }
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
        guard sequence == nil, probe == nil, !probeFinished else {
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

    private func trackPosition(_ box: CGRect) {
        if let prev = previousBox,
            prev.intersection(box).width < min(prev.width, box.width) * 0.55
                || prev.intersection(box).height < min(prev.height, box.height) * 0.55
        {
            blink.reset()
            sequence?.interrupt()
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
        guard !stopped, !completed, probe != nil || sequence != nil || blink.phase != .complete,
            let buffer = CMSampleBufferGetImageBuffer(sample)
        else {
            return
        }
        if sequence?.lockAttempt == true && !canCapture() {
            failMeasurement("Попытка остановлена")
            return
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if sequence != nil || probe != nil || probeFinished {
            guard timestamp.isFinite, lastCameraTime.map({ timestamp > $0 }) ?? true else {
                failMeasurement("Сбой временных меток камеры.")
                return
            }
            lastCameraTime = timestamp
        }
        let now = timestamp.isFinite ? timestamp : ProcessInfo.processInfo.systemUptime
        if visionErrors >= 3 {
            processFallback(buffer, at: now)
            return
        }
        do {
            try FaceDescriptor.perform(request, on: buffer)
            visionErrors = 0
        } catch {
            if probeStarted != nil {
                failMeasurement("Vision прервал обработку.")
                return
            }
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
            if sequence?.lockAttempt == true && (faces.count > 1 || sequence?.samples.isEmpty == false) {
                failMeasurement("Лицо потеряно или в кадре несколько человек")
                return
            }
            if probeStarted != nil {
                if faces.count > 1 || now - (lastSeen ?? now) >= 0.18 { failMeasurement() }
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
        if probeStarted != nil, let prev = previousBox,
            now - (lastSeen ?? now) > 0.38 || box.width <= 0.16
                || prev.intersection(box).width < min(prev.width, box.width) * 0.55
                || prev.intersection(box).height < min(prev.height, box.height) * 0.55
        {
            failMeasurement()
            return
        }
        if let lastSeen, now - lastSeen > 0.32 {
            if probeStarted != nil {
                failMeasurement()
                return
            }
            sequence?.interrupt()
            blink.reset()
        }
        lastSeen = now
        trackPosition(box)
        guard box.width > (sequence == nil && probe == nil ? 0.13 : 0.16) else {
            sequence?.interrupt()
            blink.reset()
            send(.closer)
            return
        }
        if probe != nil {
            illuminate(buffer, face, at: now)
            return
        }
        if let step = sequence?.phase {
            if step == .rejected { failMeasurement("Потеряно отслеживание лица"); return }
            guard let yaw = face.yaw?.doubleValue, abs(face.pitch?.doubleValue ?? 0) < 0.44 else {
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
        current.observe(yaw: yaw, at: time, blinked: blink.phase == .complete) {
            let value = descriptor(buffer, face: face, collect: true)
            missingPrints = value == nil ? missingPrints + 1 : 0
            return value
        }
        guard !completed else { return }
        sequence = current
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
            if let firstPrint, !firstPrint.resembles(profile) {
                send(.mismatch)
                return
            }
            if current.usesRecognizeMe {
                guard evidence.map(\.identity) == current.samples else {
                    send(.failed("Не хватает кадров для проверки."))
                    return
                }
                guard RecognizeObservation.passes(evidence),
                      !current.lockAttempt || evidence.allSatisfy({ $0.live >= 0.53 })
                else {
                    send(.blocked(.classifier))
                    return
                }
            }
            receiveProfile(profile)
        case .rejected:
            completed = true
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
