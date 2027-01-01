import AppKit
import AVFoundation
import QuartzCore
import IOKit.pwr_mgt

// RecognizeMe's GPL-3.0-only lock flow informs the orchestration: lock
// preflight, camera/recognition, secure field verification, then confirmation.
// EdgePad retains its own one-shot, fail-closed authorization and credential store.
final class UnlockMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ru.justsurp.EdgePad.lock")
    private let input = SystemLockScreenHIDInputReader()
    private var clock: DispatchSourceTimer?
    private var fastUntil = 0.0

    // One-shot scheduling lets the display sleep without periodic wakeups.
    private func transition() {
        fastUntil = CACurrentMediaTime() + 2
        tick()
    }
    private func scheduleNext() {
        guard let clock, !asleep else { return }
        let busy = settling != nil || matched != nil || camera != nil ||
            (policy.phase != .idle && policy.phase != .spent) || CACurrentMediaTime() < fastUntil ||
            (lastSession == "locked" && policy.phase == .idle)
        let delay = MonitorInterval.milliseconds(busy: busy, compatibility: UnlockSettings.compatibility,
                                                 waitingForLock: lastSession == "grace")
        clock.schedule(deadline: .now() + .milliseconds(delay), leeway: .milliseconds(delay == 150 ? 25 : 50))
    }
    private var policy = UnlockPolicy()
    private var history = LockInputHistory()
    private var camera: EyeTracking?
    private var displayAssertion: IOPMAssertionID?
    private var sleepState = UnlockSleepState()
    private var asleep: Bool { sleepState.paused }
    private var settling: Double?
    private struct Matched {
        let profile: FaceProfile
        let matchedAt: Double
        let valid: () -> Bool
    }
    private var matched: Matched?
    private let rehearsal: Bool
    private let report: (String) -> Void
    private let progress: (UnlockActivity, String) -> Void
    private var lastProgress = ""
    private var lastActivity: UnlockActivity = .idle
    private var lastSession = ""
    private let cancellation = NSLock()
    private var epoch = UUID()
    private func invalidate() { cancellation.withLock { epoch = UUID() } }
    private func generation() -> UUID { cancellation.withLock { epoch } }

    init(rehearsal: Bool = false, progress: @escaping (UnlockActivity, String) -> Void = { _, _ in }, report: @escaping (String) -> Void) {
        self.rehearsal = rehearsal
        self.progress = progress
        self.report = report
    }
    private func log(_ event: String, _ detail: String = "") {
        UnlockJournal.shared.record(rehearsal ? "test.\(event)" : event, detail)
    }
    private func note(_ stage: UnlockActivity, _ text: String) {
        guard text != lastProgress || stage != lastActivity else { return }
        lastProgress = text
        lastActivity = stage
        log("stage.\(stage.rawValue)", text)
        progress(stage, text)
    }
    func setEnabled(_ enabled: Bool) {
        invalidate()
        queue.async { [self] in
            clock?.cancel()
            clock = nil
            reset()
            sleepState = UnlockSleepState()
            settling = nil
            lastSession = ""
            history = LockInputHistory()
            log(enabled ? "monitor.enabled" : "monitor.disabled")
            guard enabled else {
                UnlockModelCache.shared.clear()
                return
            }
            if #available(macOS 15, *), !rehearsal, let folder = ModelResources.directory() {
                UnlockModelCache.shared.prewarm(directory: folder) { [weak self] in
                    self?.log($0)
                }
            }
            note(.idle, "Автовход готов. Ожидаю блокировку экрана.")
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.schedule(deadline: .now())
            clock = timer
            timer.resume()
        }
    }
    func sleep(_ source: UnlockSleepState.Source) {
        invalidate()
        queue.async { [self] in
            // The display can sleep between the lock transition and the next
            // timer tick. Only a fresh console snapshot can establish a lock.
            if !asleep, clock != nil {
                let state = CurrentLock.snapshot()
                if state.isLocked {
                    history.observe(state, at: CACurrentMediaTime())
                    log("monitor.lockBeforeSleep", history.status(input.readSnapshot()).rawValue)
                }
            }
            sleepState.sleep(source)
            clock?.schedule(deadline: .distantFuture)
            history.suspend()
            if clock != nil {
                log("monitor.sleep")
                if settling == nil, policy.phase != .spent || matched != nil {
                    note(.paused, "Экран или Mac уснул. Ожидаю пробуждение.")
                }
            }
            reset()
        }
    }
    func wake(_ source: UnlockSleepState.Source) {
        queue.async { [self] in
            sleepState.wake(source)
            guard !asleep else { log("monitor.waitingForWake"); return }
            if clock != nil { log("monitor.wake"); transition() }
        }
    }
    func consoleChanged() {
        queue.async { [self] in
            guard clock != nil else { return }
            log("monitor.consoleChanged")
            transition()
        }
    }
    func refresh() {
        queue.async { [self] in
            guard clock != nil, !asleep else { return }
            log("monitor.refresh")
            transition()
        }
    }
    func locked() {
        queue.async { [self] in
            guard clock != nil else { return }
            log("monitor.lockNotification")
            guard policy.phase == .idle, settling == nil else { return }
            note(asleep ? .paused : .waiting, asleep ? "Блокировка получена. Ожидаю пробуждение экрана." :
                "Блокировка получена. Ожидаю подтверждение сеанса macOS.")
            transition()
        }
    }
    func unlocked() {
        invalidate()
        queue.async { [self] in
            if clock != nil { log("monitor.unlockNotification"); transition() }
        }
    }
    private func closeCamera() {
        if camera != nil { log("camera.stopRequested") }
        camera?.stop()
        camera = nil
    }
    // Keep an already lit display awake for this one attempt only. The
    // system independently expires the assertion even if our queue stalls.
    private func holdDisplay() {
        guard displayAssertion == nil else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            "EdgePad face verification" as CFString, nil, nil, nil,
            12, kIOPMAssertionTimeoutActionRelease as CFString, &id)
        if result == kIOReturnSuccess {
            displayAssertion = id
            log("display.holdAcquired")
        } else { log("display.holdUnavailable") }
    }

    private func releaseDisplay() {
        guard let id = displayAssertion else { return }
        displayAssertion = nil
        _ = IOPMAssertionRelease(id)
        log("display.holdReleased")
    }

    private func reset() {
        invalidate()
        closeCamera()
        releaseDisplay()
        matched = nil
        policy.reset()
    }
    private func finish(_ message: String) {
        policy.stop()
        invalidate()
        matched = nil
        closeCamera()
        releaseDisplay()
        lastProgress = message
        lastActivity = .finished
        log("attempt.finished", message)
        report(message)
    }
    private func traceSession(_ state: CGSessionLockEvaluation) {
        let label: String
        switch state {
        case .unlocked: label = "unlocked"
        case .offConsole: label = "offConsole"
        case .grace: label = "grace"
        case .locked: label = "locked"
        }
        guard label != lastSession else { return }
        lastSession = label
        log("session.\(label)")
    }
    private func tick() {
        guard clock != nil, !asleep else { return }
        defer { scheduleNext() }
        let state = CurrentLock.snapshot()
        traceSession(state)
        let now = CACurrentMediaTime()
        history.observe(state, at: now)
        if let sent = settling {
            if state == .unlocked && now - sent <= 4 {
                settling = nil
                UnlockSettings.pending = false
                reset()
                log("submission.confirmed")
                finish("Экран разблокирован после проверки.")
            } else if now - sent > 4 || !state.isOnConsole {
                log("submission.unconfirmed")
                finish("Не удалось подтвердить вход. Отключи разблокировку и настрой её заново.")
                clock?.cancel()
                clock = nil
            }
            return
        }
        guard state.isLocked else {
            if matched != nil || (policy.phase != .idle && policy.phase != .spent) {
                finish(state.isOnConsole ? "Проверка остановлена: сеанс уже не заблокирован." :
                    "Проверка остановлена: текущий пользователь не активен на консоли.")
            }
            if policy.phase != .idle { reset() }
            return
        }
        if let matched { checkFieldAndSubmit(matched); return }
        guard policy.phase != .spent else { return }
        guard AXIsProcessTrusted() else {
            finish("Нет разрешения на управление Mac."); return
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            finish("Нет доступа к камере."); return
        }
        let sample = input.readSnapshot()
        policy.poll(sample)
        if policy.phase == .spent {
            finish(camera == nil ? "Не удалось дождаться готовности ввода после блокировки." :
                "Время вышло или начался ручной ввод. Попробуй снова после следующей блокировки.")
            return
        }
        if case .waiting = policy.phase { note(.waiting, "Сеанс заблокирован. Ожидаю освобождение клавиш.") }
        guard policy.mayStart(sample) else { return }
        note(.opening, "Сеанс заблокирован. Загружаю профиль лица.")
        guard let saved = try? FaceStore.load(interactive: false), let sequence = FaceSequence(unlock: saved) else {
            finish("Профиль недоступен. Проверь его в разделе «Лицо».")
            return
        }
        let start = sample.mediaTime
        guard let id = policy.begin(at: start) else { finish("Не удалось запустить проверку в отведённое время."); return }
        let token = generation()
        let valid: () -> Bool = { [weak self] in
            guard let self, self.generation() == token, (self.rehearsal || UnlockSettings.enabled) else { return false }
            let reading = self.input.readSnapshot()
            return reading.mediaTime - start <= 12 && UnlockPolicy.quiet(reading, since: start)
                && CurrentLock.snapshot().isLocked && AXIsProcessTrusted()
        }
        guard valid() else { finish("Проверка отменена."); return }
        holdDisplay()
        log("recognition.passiveMode")
        note(.opening, "Запускаю камеру и модели RecognizeMe.")
        let stream = EyeTracking(sequence: sequence, receiveProfile: { [weak self] result in
            let time = CACurrentMediaTime()
            self?.queue.async { [weak self] in
                guard let self, self.generation() == token,
                      case .scanning(let expected, _) = self.policy.phase, expected == id else { return }
                guard self.policy.consume(id, matchedAt: time, now: CACurrentMediaTime()) else {
                    self.finish("Результат распознавания не получен вовремя. Попробуй снова после блокировки.")
                    return
                }
                self.closeCamera()
                guard valid(), (saved.similarity(result) ?? 0) >= 0.60,
                      let current = try? FaceStore.load(interactive: false), current == saved, valid() else {
                    self.finish("Проверка лица или текущего сеанса не подтверждена.")
                    return
                }
                self.log("face.matchConfirmed")
                self.note(.verifying, "Лицо совпало. Проверяю системное поле пароля.")
                let match = Matched(profile: current, matchedAt: time, valid: valid)
                self.matched = match
                self.checkFieldAndSubmit(match)
            }
        }, canCapture: valid, lifecycle: { [weak self] event in
            self?.log(event)
        }) { [weak self] status in
            switch status {
            case .failed, .mismatch, .blocked, .single:
                self?.queue.async { [weak self] in
                    guard let self, self.generation() == token else { return }
                    self.finish(status.instruction)
                }
            default:
                self?.queue.async { [weak self] in
                    guard let self, self.generation() == token else { return }
                    self.note(.recognizing, status.instruction)
                }
            }
        }
        camera = stream
        stream.start()
    }

    // Only read-only field probes are retried, within a short fresh-match
    // window. No credentials are retrieved until all original checks pass.
    private func checkFieldAndSubmit(_ match: Matched) {
        guard match.valid(), CACurrentMediaTime() - match.matchedAt <= 2 else {
            finish("Проверка входа отменена или истекло время подтверждения поля пароля.")
            return
        }
        let compatibilityAllowed: () -> Bool = { [self] in
            UnlockSettings.compatibility && history.quiet(input.readSnapshot())
        }
        let probe = LoginWindowField.probeEmpty(compatibilityAllowed: compatibilityAllowed)
        guard let field = probe.field else {
            let reading = input.readSnapshot()
            let status = history.status(reading)
            let detail = status == .manualInput ? "." + history.inputSource(reading) : ""
            let compatibilityStatus = UnlockSettings.compatibility ? status.rawValue + detail : "disabled"
            note(.verifying, "Ожидаю защищённое поле. \(probe.reason) [compatibility=\(compatibilityStatus)]")
            return
        }
        guard match.valid(), CACurrentMediaTime() - match.matchedAt <= 2,
              field.isReady(compatibilityAllowed: compatibilityAllowed), let current = try? FaceStore.load(interactive: false),
              current == match.profile, match.valid() else {
            finish("Лицо совпало, но системное поле или сеанс изменились.")
            return
        }
        matched = nil
        log(field.usesInputHistory ? "field.compatibilityConfirmed" : "field.verified")
        if rehearsal {
            history.consume()
            finish(field.usesInputHistory ? "Проверка пройдена в режиме совместимости. Пароль не вводился; пустота поля не подтверждена напрямую." :
                "Проверка пройдена. Лицо совпало, поле пароля доступно. Пароль не вводился.")
            return
        }
        // Never auto-retry a password after an unconfirmed attempt.
        UnlockSettings.pending = true
        log("submission.begin")
        note(.verifying, field.usesInputHistory ? "Защищённое поле и отсутствие ручного ввода подтверждены. Ожидаю результат macOS." :
            "Поле подтверждено. Ожидаю подтверждение входа macOS.")
        let submitted = field.submit(for: current, compatibilityAllowed: compatibilityAllowed, diagnostics: { log($0) }) {
            match.valid() && CACurrentMediaTime() - match.matchedAt <= 5
        }
        history.consume()
        if submitted {
            log("submission.sent")
            settling = CACurrentMediaTime()
        } else {
            log("submission.aborted")
            finish("Ввод остановлен. Отключи разблокировку и настрой её заново.")
            clock?.cancel()
            clock = nil
        }
    }
}
