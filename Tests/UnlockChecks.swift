import Foundation
import CoreGraphics

// No keychain, camera, user password, live UI control or generated input.
@main enum UnlockChecks {
    static func main() {
        for compat in [false,true] {
            precondition(MonitorInterval.milliseconds(busy:true, compatibility:compat, waitingForLock:false) == 150)
            precondition(MonitorInterval.milliseconds(busy:false, compatibility:compat, waitingForLock:true) == 150)
            let idle = MonitorInterval.milliseconds(busy:false, compatibility:compat, waitingForLock:false)
            precondition(idle == 400)
            precondition(idle + 50 <= 600)
        }
        for first in [UnlockSleepState.Source.system, .display] {
            var state = UnlockSleepState()
            state.sleep(.system)
            state.sleep(.display)
            state.wake(first)
            state.wake(first)
            precondition(state.paused)
            state.wake(first == .system ? .display : .system)
            precondition(!state.paused)
        }
        var count = 0
        func check(_ condition: Bool, _ why: String) {
            precondition(condition, why)
            count += 1
        }
        func snapshot(_ time: Double, click: Double = 60, key: Double = 60,
                      move: Double = 60, flags: CGEventFlags = []) -> LockScreenHIDInputSnapshot {
            .init(mediaTime: time, secondsSinceKeyDown: key, secondsSinceFlagsChanged: 60,
                  secondsSinceLeftMouseDown: click, secondsSinceRightMouseDown: 60,
                  secondsSinceOtherMouseDown: 60, activeModifierFlags: flags, secondsSincePointerActivity: move)
        }
        func locked(_ raw: Bool, _ deadline: Double?, _ console: Bool) -> Bool {
            CurrentLock.evaluateSessionLock(state: CGSessionLockState(rawScreenIsLocked: raw,
                screenLockedTimeEpoch: deadline, isOnConsole: console), nowEpoch: 123,
                confirmedLockUIShowing: { false }).isLocked
        }
        check(!locked(true, 10, false), "other console")
        check(!locked(false, nil, true), "already unlocked")
        check(!locked(true, 124, true), "delayed lock")
        check(!locked(true, .nan, true), "invalid deadline")
        check(locked(true, 120, true), "active lock")
        let zero = CFRange(location: 0, length: 0)
        let four = CFRange(location: 0, length: 4)
        check(SecureFieldMetadata.count(direct: 0, line: nil, selection: nil, extraLine: false) == 0, "direct secure length")
        check(SecureFieldMetadata.count(direct: nil, line: nil, selection: zero, extraLine: false) == nil, "missing count is not empty")
        check(SecureFieldMetadata.count(direct: nil, line: zero, selection: zero, extraLine: false) == 0, "confirmed empty single line")
        check(SecureFieldMetadata.count(direct: nil, line: four, selection: zero, extraLine: false) == 4, "selection at start is not emptiness")
        check(SecureFieldMetadata.count(direct: nil, line: zero, selection: CFRange(location: 1, length: 0), extraLine: false) == nil, "reject inconsistent cursor")
        check(SecureFieldMetadata.count(direct: nil, line: zero, selection: nil, extraLine: false) == nil, "reject unavailable selection metadata")
        check(SecureFieldMetadata.count(direct: nil, line: zero, selection: zero, extraLine: true) == nil, "reject second line")
        check(SecureFieldMetadata.count(direct: -1, line: zero, selection: zero, extraLine: false) == nil, "reject invalid direct metadata")
        check(SecureFieldVerification.initial(.unavailable, compatibility: false) == nil, "missing count fails closed by default")
        check(SecureFieldVerification.initial(.unavailable, compatibility: true) == .inputHistory, "explicit compatibility path")
        check(SecureFieldVerification.initial(.known(1), compatibility: true) == nil, "never ignore known nonempty field")
        check(SecureFieldVerification.initial(.invalid, compatibility: true) == nil, "never ignore unreliable AX result")
        check(!SecureFieldVerification.counted.allows(.unavailable, expected: 0, compatibility: true), "never downgrade a counted attempt")
        check(!SecureFieldVerification.inputHistory.allows(.unavailable, expected: 0, compatibility: false), "revoked input evidence aborts")
        check(!SecureFieldVerification.inputHistory.allows(.known(1), expected: 0, compatibility: true), "known count enforced in compatibility")
        check(SecureFieldVerification.inputHistory.allows(.unavailable, expected: 1, compatibility: true), "continue only with proven quiet history")
        var history = LockInputHistory()
        history.observe(.locked(uiConfirmed: false), at: 5)
        check(!history.quiet(snapshot(5.2)), "startup while locked cannot infer prior input")
        history.observe(.unlocked, at: 10)
        history.observe(.locked(uiConfirmed: false), at: 10.1)
        check(history.quiet(snapshot(10.3)), "observed continuous lock transition and no input")
        check(!history.quiet(snapshot(11, key: 0.1)), "manual key cancels compatibility")
        check(!history.quiet(snapshot(11, click: 0.2)), "manual click cancels compatibility")
        check(!history.quiet(snapshot(11, key: .nan)), "unavailable input timer cannot authorize")
        check(!history.quiet(snapshot(11, flags: .maskCommand)), "held modifiers cannot authorize")
        history.suspend()
        history.observe(.locked(uiConfirmed: false), at: 12)
        check(history.anchor == 10.1 && !history.quiet(snapshot(12.1, key: 0.05)), "wake does not reset lock history")
        check(history.quiet(snapshot(12.2)), "quiet display wake retains same lock boundary")
        check(history.inputSource(snapshot(12.2, key: 0.1)) == "keyboard", "key source")
        check(history.inputSource(snapshot(12.2, click: 0.1)) == "click", "click source")
        history.consume()
        check(!history.quiet(snapshot(12.3)), "no second compatibility submission")
        history.observe(.unlocked, at: 20)
        history.suspend()
        history.observe(.locked(uiConfirmed: false), at: 21)
        check(!history.quiet(snapshot(21.3)), "unobserved lock transition during sleep fails closed")
        history.observe(.unlocked, at: 30)
        history.observe(.locked(uiConfirmed: false), at: 31)
        check(!history.quiet(snapshot(31.3)), "stale prior observation fails closed")
        var gate = UnlockPolicy()
        gate.poll(snapshot(10, flags: [.maskCommand, .maskControl]))
        check(!gate.mayStart(snapshot(10, flags: .maskCommand)), "wait only for lock modifiers")
        gate.poll(snapshot(10.3))
        check(gate.mayStart(snapshot(10.3)), "manual lock starts without pointer or click")
        var immediate = UnlockPolicy()
        immediate.poll(snapshot(11))
        check(immediate.mayStart(snapshot(11)), "immediate manual lock")
        var manual = gate
        manual.poll(snapshot(12, key: 0.05))
        check(manual.phase == .spent, "manual typing")
        var wake = UnlockPolicy()
        wake.poll(snapshot(1))
        check(wake.mayStart(snapshot(1)), "immediate wake")
        var wakePrompt = UnlockPolicy()
        wakePrompt.poll(snapshot(100, key: 0.02))
        check(!wakePrompt.mayStart(snapshot(100, key: 0.02)), "wait for physical wake key to settle")
        wakePrompt.poll(snapshot(100.2, key: 0.22))
        check(wakePrompt.phase == .waiting(100), "no scan during wake key")
        wakePrompt.poll(snapshot(100.5, key: 0.52))
        check(wakePrompt.mayStart(snapshot(100.5, key: 0.52)), "camera readiness independent of password field")
        let wakeID = wakePrompt.begin(at: 100.5)!
        wakePrompt.poll(snapshot(101.6, key: 0.05))
        check(!wakePrompt.consume(wakeID, matchedAt: 101.6, now: 101.7), "manual typing during scan remains a cancellation")
        var absent = UnlockPolicy()
        absent.poll(snapshot(200, key: .nan))
        absent.poll(snapshot(212.1, key: .nan))
        check(absent.phase == .spent, "unavailable HID metadata times out")
        let id = gate.begin(at: 12)!
        check(gate.begin(at: 12.1) == nil, "one scan")
        check(!gate.consume(UUID(), matchedAt: 12.3, now: 12.4), "foreign callback")
        var stale = gate
        check(!stale.consume(id, matchedAt: 12.2, now: 14), "old result")
        var expired = gate
        expired.poll(snapshot(25))
        check(!expired.consume(id, matchedAt: 25, now: 25), "timer")
        var changed = gate
        changed.poll(snapshot(13, flags: .maskCommand))
        check(changed.phase == .spent, "modifiers")
        var switched = gate
        switched.reset()
        check(!switched.consume(id, matchedAt: 13, now: 13.2), "cancelled session")
        check(gate.consume(id, matchedAt: 13, now: 13.1), "fresh one-time match")
        check(!gate.consume(id, matchedAt: 13, now: 13.2), "no replay")
        gate.poll(snapshot(14, click: 0.1))
        check(gate.phase == .spent, "no automatic second submission")
        check(!UnlockPolicy.quiet(snapshot(15, key: .nan), since: 14), "missing timer")
        let values = [Float](repeating: 1, count: 512)
        let old = FaceProfile(revision: 1, values: values)!
        check(FaceSequence(unlock: old) == nil, "no legacy unlock")
        let owner = FaceProfile(revision: FaceProfile.adaRevision, values: values)!
        var seq = FaceSequence(unlock: owner)!
        seq.observe(yaw: 0, at: 1, blinked: false) { owner }
        seq.observe(yaw: 0, at: 1.2, blinked: false) { owner }
        check(seq.phase == .finish && seq.samples.count == 2, "passive quorum is incomplete with two samples")
        var interrupted = seq
        interrupted.interrupt()
        check(interrupted.phase == .rejected, "fail closed on change")
        seq.observe(yaw: 0, at: 1.4, blinked: false) { owner }
        check(seq.phase == .finish && seq.samples.count == 3, "three samples cannot authorize")
        seq.observe(yaw: 0, at: 1.6, blinked: false) { owner }
        check(seq.phase == .complete && seq.samples.count == 4, "four passive samples without blink")
        var staleQuorum = FaceSequence(unlock: owner)!
        staleQuorum.observe(yaw: 0, at: 1, blinked: false) { owner }
        staleQuorum.observe(yaw: 0, at: 1.6, blinked: false) { owner }
        check(staleQuorum.phase == .rejected, "stale passive quorum fails closed")
        let wrong = FaceProfile(revision: FaceProfile.adaRevision, values: values.map { -$0 })!
        var stranger = FaceSequence(unlock: owner)!
        stranger.observe(yaw: 0, at: 1, blinked: false) { wrong }
        check(stranger.phase == .start && stranger.samples.isEmpty && stranger.initialMisses == 1, "discard startup mismatch")
        stranger.observe(yaw: 0, at: 1.21, blinked: false) { wrong }
        check(stranger.samples.isEmpty && stranger.initialMisses == 2, "no evidence from foreign face")
        stranger.observe(yaw: 0, at: 1.42, blinked: false) { wrong }
        check(stranger.phase == .rejected && stranger.rejection == .referenceMismatch, "bounded wrong-identity rejection")
        var recovering = FaceSequence(unlock: owner)!
        recovering.observe(yaw: 0, at: 1, blinked: false) { wrong }
        recovering.observe(yaw: 0, at: 1.21, blinked: false) { owner }
        check(recovering.samples.count == 1 && recovering.samples.first == owner, "only valid first sample after warmup")
        recovering.observe(yaw: 0, at: 1.42, blinked: false) { wrong }
        check(recovering.phase == .rejected && recovering.rejection == .referenceMismatch, "identity change after acquisition fails closed")
        // Construct a vector with cosine between the general AdaFace floor
        // and the stricter lock-screen threshold. It must not be accepted.
        let borderline = FaceProfile(revision: FaceProfile.adaRevision, values: (0..<512).map {
            0.55 + ($0.isMultiple(of: 2) ? 0.835 : -0.835)
        })!
        check(owner.resembles(borderline) && (owner.similarity(borderline) ?? 1) < 0.60, "borderline fixture")
        var borderlineAttempt = FaceSequence(unlock: owner)!
        for time in [1.0, 1.21, 1.42] { borderlineAttempt.observe(yaw: 0, at: time, blinked: false) { borderline } }
        check(borderlineAttempt.phase == .rejected && borderlineAttempt.samples.isEmpty, "lock threshold not reduced")
        check(!UnlockStore.acceptable("") && !UnlockStore.acceptable("x\ny"), "unsupported entries")
        check(UnlockStore.acceptable("тест 🧪") && !UnlockStore.acceptable(String(repeating:"0", count:129)), "Unicode, limits")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("unlock-journal-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = UnlockJournal(directory: directory, limit: 128)
        check(journal.record("test.stage", "first\nline"), "write local diagnostic")
        let first = try! String(contentsOf: journal.url, encoding: .utf8)
        check(first.contains("first line") && first.split(separator: "\n").count == 1, "single-line log records")
        let permissions = try! FileManager.default.attributesOfItem(atPath: journal.url.path)[.posixPermissions] as! NSNumber
        check(permissions.intValue == 0o600, "private log permissions")
        check(journal.record("test.stage", String(repeating: "a", count: 60)), "rotate bounded log")
        check(FileManager.default.fileExists(atPath: directory.appendingPathComponent("unlock.previous.log").path), "retain previous log")
        print("\(count) lock checks passed, synthetic inputs only.")
    }
}
