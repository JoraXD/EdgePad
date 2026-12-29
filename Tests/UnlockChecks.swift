import Foundation
import CoreGraphics

// No keychain, camera, user password, live UI control or generated input.
@main enum UnlockChecks {
    static func main() {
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
        var gate = UnlockPolicy()
        gate.poll(snapshot(10), woke: false)
        gate.poll(snapshot(10.3, click: 0.1, key: 0.25), woke: false)
        check(gate.phase == .waiting, "lock shortcut and trailing click")
        gate.poll(snapshot(11), woke: false)
        gate.poll(snapshot(11.4, move: 0.03), woke: false)
        check(!gate.mayStart(at: 11.6) && gate.mayStart(at: 12), "settled pointer")
        var manual = gate
        manual.poll(snapshot(12, key: 0.05), woke: false)
        check(manual.phase == .spent, "manual typing")
        var wake = UnlockPolicy()
        wake.poll(snapshot(1), woke: true)
        check(wake.mayStart(at: 1.5), "wake")
        let id = gate.begin(at: 12)!
        check(gate.begin(at: 12.1) == nil, "one scan")
        check(!gate.consume(UUID(), matchedAt: 12.3, now: 12.4), "foreign callback")
        var stale = gate
        check(!stale.consume(id, matchedAt: 12.2, now: 14), "old result")
        var expired = gate
        expired.poll(snapshot(25), woke: false)
        check(!expired.consume(id, matchedAt: 25, now: 25), "timer")
        var changed = gate
        changed.poll(snapshot(13, flags: .maskCommand), woke: false)
        check(changed.phase == .spent, "modifiers")
        var switched = gate
        switched.reset()
        check(!switched.consume(id, matchedAt: 13, now: 13.2), "cancelled session")
        check(gate.consume(id, matchedAt: 13, now: 13.1), "fresh one-time match")
        check(!gate.consume(id, matchedAt: 13, now: 13.2), "no replay")
        gate.poll(snapshot(14, click: 0.1), woke: true)
        check(gate.phase == .spent, "no automatic second submission")
        check(!UnlockPolicy.quiet(snapshot(15, key: .nan), since: 14), "missing timer")
        let values = [Float](repeating: 1, count: 512)
        let old = FaceProfile(revision: 1, values: values)!
        check(FaceSequence(unlock: old) == nil, "no legacy unlock")
        let owner = FaceProfile(revision: FaceProfile.adaRevision, values: values)!
        var seq = FaceSequence(unlock: owner)!
        seq.observe(yaw: 0, at: 1, blinked: false) { owner }
        seq.observe(yaw: 0, at: 1.2, blinked: false) { owner }
        check(seq.phase == .blink, "require blink")
        var interrupted = seq
        interrupted.interrupt()
        check(interrupted.phase == .rejected, "fail closed on change")
        seq.observe(yaw: 0, at: 1.4, blinked: false) { owner }
        check(seq.phase == .blink, "no static match")
        seq.observe(yaw: 0, at: 1.5, blinked: true) { nil }
        seq.observe(yaw: 0, at: 1.6, blinked: false) { owner }
        seq.observe(yaw: 0, at: 1.8, blinked: false) { owner }
        check(seq.phase == .complete && seq.samples.count == 4, "four samples")
        var stranger = FaceSequence(unlock: owner)!
        stranger.observe(yaw: 0, at: 1, blinked: false) {
            FaceProfile(revision: FaceProfile.adaRevision, values: values.map { -$0 })
        }
        check(stranger.phase == .rejected, "wrong identity")
        check(!UnlockStore.acceptable("") && !UnlockStore.acceptable("x\ny"), "unsupported entries")
        check(UnlockStore.acceptable("тест 🧪") && !UnlockStore.acceptable(String(repeating:"0", count:129)), "Unicode, limits")
        print("\(count) lock checks passed, synthetic inputs only.")
    }
}
