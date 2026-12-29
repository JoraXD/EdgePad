import AVFoundation
import LocalAuthentication
import SwiftUI

/// Single, foreground-only camera request. A new request cannot inherit a
/// completion, timeout or permission callback from a cancelled request.
final class BlinkSession: NSObject, ObservableObject {
    static let shared = BlinkSession()
    @Published private(set) var status: EyeTracking.Status = .starting
    @Published private(set) var session: AVCaptureSession?
    @Published private(set) var running = false
    private var stream: EyeTracking?
    private var timeout: Timer?
    private var token = UUID()
    // The menu bar item and tray have windows too. Only the settings window
    // that owns this request may bring the camera into the foreground.
    weak var settingsWindow: NSWindow?
    private weak var captureWindow: NSWindow?
    private var handoff: CameraHandoff?
    @Published private(set) var waitingForWindow = false
    @Published private(set) var needsResume = false

    private var foreground: Bool {
        guard let window = captureWindow, window === settingsWindow else { return false }
        return NSApp.isActive && window.isVisible && window.isKeyWindow
            && !window.isMiniaturized && window.attachedSheet == nil
    }

    @Published var settingsUnavailable = false

    enum Action { case blink, enroll, upgrade, compare, remove, train }
    @Published private(set) var log = TrialLog()
    @Published private(set) var training = TrainingSet()
    @Published private(set) var fitting = false
    @Published private(set) var report: ProbeReport?
    @Published private(set) var trained = false
    @Published private(set) var lastResult: TrialResult?
    @Published private(set) var lastDuration: Double?
    @Published private(set) var lastKind: TrialKind?
    @Published private(set) var trainingMessage: String?
    private var mode: ProbeMode?
    private var started: Double?
    private var classifier: LocalClassifier?
    private static let storeKey = "presentation.v1"
    private struct Storage: Codable {
        var log = TrialLog()
        var model: Data?
    }
    private var storage = Storage()
    @Published private(set) var brokenStore = false
    private func persist() {
        guard !brokenStore else { return }
        storage.log = log
        if let data = try? JSONEncoder().encode(storage) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    func clearLog() {
        guard !running, !fitting else { return }
        log = TrialLog()
        lastResult = nil
        lastDuration = nil
        lastKind = nil
        report = nil
        persist()
    }

    func discardTraining() {
        guard !running, !fitting else { return }
        training = TrainingSet()
        trainingMessage = nil
    }

    func clearStudy() {
        guard !running, !fitting else { return }
        discardTraining()
        classifier = nil
        storage = Storage()
        trained = false
        brokenStore = false
        clearLog()
        UserDefaults.standard.removeObject(forKey: Self.storeKey)
    }

    func fitModel() {
        guard !running, !fitting, !confirming, training.ready else { return }
        let samples = training
        fitting = true
        trainingMessage = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> (Data, LocalClassifier) in
                let bytes = try samples.fit()
                return (bytes, try LocalClassifier(data: bytes))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.fitting = false
                switch result {
                case .success(let pair):
                    self.classifier = pair.1
                    self.storage.model = pair.0
                    self.brokenStore = false
                    self.trained = true
                    self.training = TrainingSet()
                    self.clearLog()
                    self.trainingMessage = "Модель готова. Для контроля используй новые примеры."
                case .failure:
                    self.trainingMessage = "Модель не обучилась. Очисти образцы и собери разные примеры."
                }
            }
        }
    }

    private func settle(_ outcome: TrialResult) {
        defer {
            mode = nil
            started = nil
        }
        guard case .trial(let kind) = mode, let started else { return }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - started)
        log.record(kind, outcome, seconds: elapsed, report: report)
        lastKind = kind
        lastDuration = elapsed
        lastResult = outcome
        persist()
    }
    @Published private(set) var hasProfile = UserDefaults.standard.bool(forKey: "face.enrolled")
    @Published private(set) var legacyProfile = UserDefaults.standard.bool(forKey: "face.enrolled")
        && !UserDefaults.standard.bool(forKey: "face.ada")
    @Published private(set) var confirming = false
    private var context: LAContext?
    private var action: Action = .blink
    private var reference: FaceProfile?

    private func markEnrolled(_ value: Bool, ada: Bool = false) {
        legacyProfile = value && !ada
        UserDefaults.standard.set(value && ada, forKey: "face.ada")
        hasProfile = value
        UserDefaults.standard.set(value, forKey: "face.enrolled")
    }

    override init() {
        super.init()
        if let bytes = UserDefaults.standard.data(forKey: Self.storeKey) {
            do {
                storage = try JSONDecoder().decode(Storage.self, from: bytes)
                log = storage.log
                if let data = storage.model {
                    classifier = try LocalClassifier(data: data)
                    trained = true
                }
            } catch {
                brokenStore = true
                trainingMessage = "Модель недоступна. Сбрось данные или обучи её заново."
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        for n in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification,
        ] {
            center.addObserver(self, selector: #selector(cancel), name: n, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(cancel),
            name: .init("com.apple.screenIsLocked"), object: nil)
    }

    deinit {
        timeout?.invalidate()
        stream?.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    func begin(_ requested: Action = .blink, study: ProbeMode? = nil) {
        guard !running, !confirming, !fitting else { return }
        switch (requested, study) {
        case (.train, .train(let kind)):
            guard TrainingSet.kinds.contains(kind), training.count(kind) < TrainingSet.perKind else { return }
            trainingMessage = nil
        case (.compare, .trial), (.compare, nil):
            guard !brokenStore else {
                status = .failed("Модель недоступна. Открой «Обучение».")
                return
            }
        case (.blink, nil), (.remove, nil), (.enroll, nil), (.upgrade, nil): break
        default: return
        }
        captureWindow = settingsWindow
        mode = study
        report = nil
        lastResult = nil
        lastKind = nil
        lastDuration = nil
        let id = UUID()
        token = id
        action = requested
        status = .starting
        if requested == .blink || requested == .train {
            capture(id)
            return
        }
        if requested == .compare {
            prepare(id)
            return
        }
        let owner = LAContext()
        context = owner
        confirming = true
        let reason: String
        switch requested {
        case .remove: reason = "Удалить профиль лица из EdgePad"
        case .upgrade: reason = "Заменить профиль Vision после новой проверки лица в EdgePad"
        default: reason = "Создать профиль лица в EdgePad"
        }
        owner.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] accepted, _ in
            DispatchQueue.main.async {
                guard let self, self.token == id else { return }
                self.confirming = false
                self.context = nil
                guard accepted else {
                    self.finish(.failed("Действие отменено"))
                    return
                }
                self.prepare(id)
            }
        }
    }

    private func prepare(_ id: UUID) {
        guard id == token else { return }
        do {
            if action == .remove {
                guard FaceUnlock.shared.disable() else {
                    finish(.failed("Не удалось удалить пароль автовхода. Повтори удаление."))
                    return
                }
                try FaceStore.remove()
                markEnrolled(false)
                cancel()
                clearStudy()
                status = .starting
                return
            }
            let saved = try FaceStore.load()
            guard id == token else { return }
            if saved == nil && hasProfile {
                // A missing Keychain item must not leave the previous owner's metrics in a new series.
                clearStudy()
            }
            markEnrolled(saved != nil, ada: saved?.isAdaFace == true)
            switch action {
            case .upgrade:
                guard let saved, !saved.isAdaFace else {
                    finish(.failed("Профиль Vision не найден."))
                    return
                }
            case .enroll:
                guard saved == nil else {
                    finish(.failed("Профиль уже создан"))
                    return
                }
            case .compare:
                guard let saved else {
                    finish(.failed("Сначала создай профиль"))
                    return
                }
                reference = saved
            default: return
            }
            capture(id)
        } catch { finish(.failed("Связка ключей недоступна")) }
    }

    private func capture(_ id: UUID) {
        running = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.token == id, self.running else { return }
                guard granted else {
                    self.finish(.failed("Нет доступа к камере"))
                    return
                }
                self.awaitWindow(id)
            }
        }
    }

    private func awaitWindow(_ id: UUID) {
        guard token == id, running, session == nil, handoff == nil else { return }
        guard let window = captureWindow, window === settingsWindow, window.isVisible else {
            finish(.failed("Окно EdgePad закрыто. Начни заново."))
            return
        }
        handoff = CameraHandoff(id: id, now: ProcessInfo.processInfo.systemUptime)
        waitingForWindow = true
        DispatchQueue.main.asyncAfter(deadline: .now() + CameraHandoff.validity + 0.05) { [weak self] in
            self?.advanceHandoff(id)
        }
        requestFocus(id)
    }

    private func requestFocus(_ id: UUID) {
        if !foreground, let window = captureWindow, window === settingsWindow, window.isVisible,
            !window.isMiniaturized, !NSApp.isHidden, window.attachedSheet == nil
        {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        windowBecameActive()
        DispatchQueue.main.asyncAfter(deadline: .now() + CameraHandoff.autoInterval + 0.05) { [weak self] in
            self?.advanceHandoff(id)
        }
    }

    // AppKit may deliver didBecomeKey before didBecomeActive or vice versa.
    // Recheck the window on the next event-loop turn after both notifications.
    func windowBecameActive() {
        guard handoff != nil else { return }
        let id = token
        DispatchQueue.main.async { [weak self] in self?.advanceHandoff(id) }
    }

    func resumeCamera() {
        guard needsResume, handoff != nil else { return }
        let id = token
        advanceHandoff(id, clicked: true)
        guard token == id, handoff != nil else { return }
        requestFocus(id)
    }

    private func advanceHandoff(_ id: UUID, clicked: Bool = false) {
        guard token == id, running, stream == nil, handoff != nil else { return }
        let decision = handoff?.update(
            id: id, now: ProcessInfo.processInfo.systemUptime,
            focused: foreground, clicked: clicked)
        switch decision {
        case .start:
            clearHandoff()
            startCamera(id)
        case .resume: needsResume = true
        case .wait: needsResume = false
        case .expired:
            finish(.failed("Время ожидания истекло. Начни ещё раз."))
        default: break
        }
    }

    private func clearHandoff() {
        handoff = nil
        waitingForWindow = false
        needsResume = false
    }

    private func startCamera(_ id: UUID) {
        guard token == id, running, stream == nil else { return }
        guard foreground, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            finish(.failed("Проверь окно EdgePad и разрешение камеры."))
            return
        }
        let challenge = action == .blink || action == .train ? nil : FaceSequence(reference: reference)
        let measuring = mode != nil || action == .compare
        if measuring { started = ProcessInfo.processInfo.systemUptime }
        let frames = EyeTracking(
            sequence: challenge, probe: measuring ? LightProbe() : nil, training: mode?.training == true,
            classifier: action == .compare ? classifier : nil,
            measured: { [weak self] measurement in
                DispatchQueue.main.async {
                    guard let self, self.token == id, self.running, self.foreground else { return }
                    self.report = measurement
                }
            },
            receiveProfile: { [weak self] profile in
                DispatchQueue.main.async {
                    guard let self, self.token == id, self.running, self.foreground else { return }
                    let requested = self.action
                    if requested == .compare {
                        guard let report = self.report, report.rejection == nil,
                            !self.trained || report.modelAccepted == true
                        else {
                            self.finish(.failed("Проверка не завершена"))
                            return
                        }
                        self.settle(.match)
                    }
                    self.cancel()
                    switch requested {
                    case .enroll, .upgrade:
                        do {
                            guard profile.isAdaFace else { throw FaceStore.Failure.invalid }
                            if requested == .upgrade {
                                try FaceStore.replaceLegacy(with: profile)
                                self.clearStudy()
                            } else {
                                try FaceStore.add(profile)
                            }
                            self.markEnrolled(true, ada: profile.isAdaFace)
                            self.status = .registered
                        } catch { self.status = .failed("Не удалось сохранить профиль в Связке ключей") }
                    case .compare: self.status = .matched
                    default: self.status = .failed("Сравнение остановлено")
                    }
                }
            }
        ) { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.token == id, self.running else { return }
                switch state {
                case .done: self.finish(self.action == .blink ? state : .failed("Сравнение остановлено"))
                case .learned:
                    guard case .train(let kind) = self.mode, let sample = self.report?.features,
                        self.training.append(sample, for: kind)
                    else {
                        self.finish(.failed("Образец не добавлен"))
                        return
                    }
                    self.trainingMessage = "Добавлено · " + kind.title
                    self.finish(.learned)
                case .mismatch: self.finish(state, result: .mismatch)
                case .blocked(let reason): self.finish(state, result: reason)
                case .failed: self.finish(state)
                default: self.status = state
                }
            }
        }
        self.stream = frames
        self.session = frames.session
        self.timeout = Timer.scheduledTimer(
            withTimeInterval: measuring ? (action == .train ? 22 : 38) : (challenge == nil ? 15 : 25),
            repeats: false
        ) {
            [weak self] _ in
            guard let self, self.token == id else { return }
            self.finish(.failed("Время вышло. Попробуй при хорошем свете."), result: .timeout)
        }
        frames.start()
    }

    func didDisplay(_ cue: LightCue) {
        guard running, status == .lighting(cue) else { return }
        stream?.displayed(cue)
    }

    @objc func cancel() {
        if mode != nil {
            settle(.cancelled)
            report = nil
        }
        token = UUID()
        clearHandoff()
        captureWindow = nil
        context?.invalidate()
        context = nil
        confirming = false
        reference = nil
        timeout?.invalidate()
        timeout = nil
        stream?.stop()
        stream = nil
        session = nil
        running = false
    }

    private func finish(_ state: EyeTracking.Status, result: TrialResult = .invalid) {
        settle(result)
        cancel()
        status = state
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        view.wantsLayer = true
        view.layer = layer
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view.layer as? AVCaptureVideoPreviewLayer)?.session = nil
    }
}

struct BlinkPrompt: View {
    @ObservedObject var model: BlinkSession
    private var ready: Bool {
        switch model.status {
        case .blink, .reopen, .turn, .recenter: return true
        default: return false
        }
    }
    private var cue: LightCue? {
        if case .lighting(let cue) = model.status { return cue }
        return nil
    }
    private var field: Color {
        switch cue?.tone {
        case .warm: Color(red: 1, green: 0.80, blue: 0.50)
        case .cool: Color(red: 0.52, green: 0.84, blue: 1)
        default: Color(white: 0.83)
        }
    }
    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(.quaternary)
                if let session = model.session {
                    CameraPreview(session: session).clipShape(Circle())
                } else if model.running {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: model.status == .done ? "checkmark" : "video.slash")
                        .font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
                }
                Circle().strokeBorder(.primary.opacity(0.10), lineWidth: 1)
                Circle().trim(from: 0, to: ready ? 1 : 0.28)
                    .stroke(
                        ready ? Color.mint : Color.accentColor,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90)).padding(-6)
                    .animation(.easeInOut(duration: 0.22), value: ready)
            }.frame(width: 164, height: 164)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background {
                    if cue != nil {
                        RoundedRectangle(cornerRadius: 20).fill(field)
                            .animation(.easeInOut(duration: 0.16), value: cue)
                    }
                }
                .onChange(of: cue, initial: true) { _, next in
                    if let next { model.didDisplay(next) }
                }
            Text(model.status.instruction)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let cue {
                ProgressView(value: Double(cue.index + 1), total: 7).frame(width: 145)
                    .accessibilityLabel("Замер света")
            }
        }
    }
}
