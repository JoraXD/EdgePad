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

    enum Action { case enroll, upgrade, remove }
    @Published private(set) var hasProfile = UserDefaults.standard.bool(forKey: "face.enrolled")
    @Published private(set) var legacyProfile = UserDefaults.standard.bool(forKey: "face.enrolled")
        && !UserDefaults.standard.bool(forKey: "face.ada")
    @Published private(set) var confirming = false
    private var context: LAContext?
    private var action: Action = .enroll

    private func markEnrolled(_ value: Bool, ada: Bool = false) {
        legacyProfile = value && !ada
        UserDefaults.standard.set(value && ada, forKey: "face.ada")
        hasProfile = value
        UserDefaults.standard.set(value, forKey: "face.enrolled")
    }

    override init() {
        super.init()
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

    func begin(_ requested: Action = .enroll) {
        guard !running, !confirming, !Controller.shared.permission.pending else { return }
        captureWindow = settingsWindow
        let id = UUID()
        token = id
        action = requested
        status = .starting
        guard Controller.shared.beginPermission(id) else { return }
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
                Controller.shared.restoreSettings(dialog: true)
                guard self.token == id else { return }
                guard accepted, self.captureWindow === self.settingsWindow,
                      self.captureWindow?.isVisible == true, CurrentLock.snapshot() == .unlocked else {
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
                status = .starting
                return
            }
            let saved = try FaceStore.load()
            guard id == token else { return }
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
            case .remove: return
            }
            capture(id)
        } catch { finish(.failed("Связка ключей недоступна")) }
    }

    private func capture(_ id: UUID) {
        // Keep a single pause across Touch ID, Keychain and camera consent.
        let controller = Controller.shared
        guard controller.permission.id == id || controller.beginPermission(id) else {
            finish(.failed("Сначала заверши текущий запрос macOS."))
            return
        }
        running = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.token == id, self.running else { return }
                Controller.shared.endPermission(id, restore: true)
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
        if !foreground, NSApp.isActive, let window = captureWindow, window === settingsWindow, window.isVisible,
            !window.isMiniaturized, !NSApp.isHidden, window.attachedSheet == nil
        {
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
        let frames = EyeTracking(
            sequence: FaceSequence(reference: nil),
            receiveProfile: { [weak self] profile in
                DispatchQueue.main.async {
                    guard let self, self.token == id, self.running, self.foreground else { return }
                    let requested = self.action
                    self.cancel()
                    switch requested {
                    case .enroll, .upgrade:
                        do {
                            guard profile.isAdaFace else { throw FaceStore.Failure.invalid }
                            if requested == .upgrade {
                                try FaceStore.replaceLegacy(with: profile)
                            } else {
                                try FaceStore.add(profile)
                            }
                            self.markEnrolled(true, ada: profile.isAdaFace)
                            self.status = .registered
                        } catch { self.status = .failed("Не удалось сохранить профиль в Связке ключей") }
                    case .remove: self.status = .failed("Регистрация остановлена")
                    }
                }
            }
        ) { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.token == id, self.running else { return }
                switch state {
                case .done, .mismatch, .blocked, .failed:
                    self.finish(state)
                default: self.status = state
                }
            }
        }
        self.stream = frames
        self.session = frames.session
        self.timeout = Timer.scheduledTimer(
            withTimeInterval: 25,
            repeats: false
        ) {
            [weak self] _ in
            guard let self, self.token == id else { return }
            self.finish(.failed("Время вышло. Попробуй при хорошем свете."))
        }
        frames.start()
    }

    @objc func cancel() {
        let previous = token
        token = UUID()
        Controller.shared.endPermission(previous)
        clearHandoff()
        captureWindow = nil
        context?.invalidate()
        context = nil
        confirming = false
        timeout?.invalidate()
        timeout = nil
        stream?.stop()
        stream = nil
        session = nil
        running = false
    }

    private func finish(_ state: EyeTracking.Status) {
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
            Text(model.status.instruction)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

        }
    }
}
