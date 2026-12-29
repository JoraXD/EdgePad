import AppKit
import AVFoundation
import QuartzCore

// Isolate camera and AX work from the settings window. The monitor never
// accepts a result from the settings preview, notifications or another app.
final class UnlockMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ru.justsurp.EdgePad.lock")
    private let input = SystemLockScreenHIDInputReader()
    private var clock: DispatchSourceTimer?
    private var policy = UnlockPolicy()
    private var camera: EyeTracking?
    private var wakeTime = -Double.infinity
    private var asleep = false
    private var settling: Double?
    private let rehearsal: Bool
    private let report: (String) -> Void
    private let cancellation = NSLock()
    private var epoch = UUID()
    private func invalidate() { cancellation.withLock { epoch = UUID() } }
    private func generation() -> UUID { cancellation.withLock { epoch } }

    init(rehearsal: Bool = false, report: @escaping (String) -> Void) {
        self.rehearsal = rehearsal
        self.report = report
    }
    func setEnabled(_ enabled: Bool) {
        invalidate()
        queue.async { [self] in
            clock?.cancel()
            clock = nil
            reset()
            asleep = false
            settling = nil
            wakeTime = -.infinity
            guard enabled else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.schedule(deadline: .now(), repeating: .milliseconds(350), leeway: .milliseconds(50))
            clock = timer
            timer.resume()
        }
    }
    func sleep() {
        invalidate()
        queue.async { [self] in asleep = true; reset() }
    }
    func wake() {
        queue.async { [self] in
            asleep = false
            wakeTime = CACurrentMediaTime()
            if clock != nil { tick() }
        }
    }
    func unlocked() {
        invalidate()
        queue.async { [self] in
            if clock != nil { tick() }
        }
    }
    private func closeCamera() {
        camera?.stop()
        camera = nil
    }
    private func reset() {
        invalidate()
        closeCamera()
        policy.reset()
    }
    private func finish(_ message: String) {
        policy.stop()
        invalidate()
        closeCamera()
        report(message)
    }
    private func tick() {
        guard clock != nil, !asleep else { return }
        let state = CurrentLock.snapshot()
        let now = CACurrentMediaTime()
        if let sent = settling {
            if state == .unlocked && now - sent <= 4 {
                settling = nil
                UnlockSettings.pending = false
                reset()
                report("Экран разблокирован после проверки.")
            } else if now - sent > 4 || !state.isOnConsole {
                finish("Не удалось подтвердить вход. Отключи разблокировку и настрой её заново.")
                clock?.cancel()
                clock = nil
            }
            return
        }
        guard state.isLocked else {
            if rehearsal, policy.phase != .idle && policy.phase != .spent {
                finish("Проверка остановлена до совпадения. После блокировки подожди секунду, проведи по трекпаду и моргни.")
            }
            if policy.phase != .idle { reset() }
            return
        }
        guard policy.phase != .spent else { return }
        let sample = input.readSnapshot()
        policy.poll(sample, woke: (0...1.5).contains(now - wakeTime))
        if policy.phase == .spent {
            finish(camera == nil ? "Проверь доступ к управлению Mac и фокус пустого поля пароля." :
                "Время вышло или начался ручной ввод. Попробуй снова после следующей блокировки.")
            return
        }
        guard policy.mayStart(at: now), AXIsProcessTrusted(),
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              LoginWindowField.empty() != nil else { return }
        guard let saved = try? FaceStore.load(interactive: false),
              let sequence = FaceSequence(unlock: saved) else {
            finish("Профиль недоступен. Проверь его в разделе «Лицо».")
            return
        }
        let start = CACurrentMediaTime()
        guard let id = policy.begin(at: start) else { return }
        let token = generation()
        let valid: () -> Bool = { [weak self] in
            guard let self, self.generation() == token, (self.rehearsal || UnlockSettings.enabled) else { return false }
            let reading = self.input.readSnapshot()
            return reading.mediaTime - start <= 12 && UnlockPolicy.quiet(reading, since: start)
                && CurrentLock.snapshot().isLocked && AXIsProcessTrusted()
        }
        guard valid() else { finish("Проверка отменена."); return }
        let stream = EyeTracking(sequence: sequence, receiveProfile: { [weak self] result in
            let time = CACurrentMediaTime()
            self?.queue.async { [weak self] in
                guard let self, self.generation() == token,
                      self.policy.consume(id, matchedAt: time, now: CACurrentMediaTime()) else { return }
                self.closeCamera()
                guard valid(), (saved.similarity(result) ?? 0) >= 0.60,
                      let current = try? FaceStore.load(interactive: false), current == saved,
                      let field = LoginWindowField.empty(), valid() else {
                    self.finish("Проверка остановлена до ввода пароля.")
                    return
                }
                if self.rehearsal {
                    self.finish("Проверка пройдена. Лицо совпало, поле пароля доступно. Пароль не вводился.")
                    return
                }
                // Persist uncertainty before submission. Never auto-retry a stale
                // password after a failed attempt, crash or application restart.
                UnlockSettings.pending = true
                let submitted = field.submit(for: current) {
                    valid() && CACurrentMediaTime() - time <= 5
                }
                if submitted {
                    self.settling = CACurrentMediaTime()
                } else {
                    self.finish("Ввод остановлен. Отключи разблокировку и настрой её заново.")
                    self.clock?.cancel()
                    self.clock = nil
                }
            }
        }, canCapture: valid) { [weak self] status in
            switch status {
            case .failed, .mismatch, .blocked, .single:
                self?.queue.async { [weak self] in
                    guard let self, self.generation() == token else { return }
                    self.finish(status.instruction)
                }
            default: break
            }
        }
        camera = stream
        stream.start()
    }
}
