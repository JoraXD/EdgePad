import Foundation
import QuartzCore

// One use per lock cycle. A wake or notification is only a reason to check
// the console again, never evidence that the session is actually locked.
struct UnlockPolicy {
    enum Phase: Equatable {
        case idle, waiting, ready(Double), scanning(UUID, Double), spent
    }
    private(set) var phase: Phase = .idle
    private var gate = LockScreenUnlockGate()
    private var intent = LockScreenHIDIntentDetector()
    mutating func reset() { self = Self() }
    mutating func stop() { phase = .spent }
    mutating func poll(_ input: LockScreenHIDInputSnapshot, woke: Bool) {
        let now = input.mediaTime
        guard now.isFinite else { stop(); return }
        if phase == .idle {
            gate.beginCycle(lockTime: now, entryMode: woke ? .wakePassthrough : .strictObservation)
            intent.arm(baseline: input, minimumEventMediaTime: now + 0.6,
                       enablePointerWakeAfterStillness: true)
            phase = .waiting
        }
        if phase == .waiting {
            if woke { gate.promoteForWakeFromSleep() }
            if let event = intent.poll(snapshot: input) {
                if event.kind == .keyDown { stop(); return }
                if event.kind != .modifierKeyDown {
                    gate.recordUserIntentInput(kind: event.kind, eventMediaTime: event.eventMediaTime)
                }
            }
            if gate.isAllowed { phase = .ready(now) }
        }
        switch phase {
        case .ready(let start):
            if now - start > 4 || !Self.quiet(input, since: start) { stop() }
        case .scanning(_, let start):
            if now - start > 12 || !Self.quiet(input, since: start) { stop() }
        default: break
        }
    }

    static func quiet(_ input: LockScreenHIDInputSnapshot, since start: Double) -> Bool {
        let age = input.secondsSinceKeyDown
        return start.isFinite && input.mediaTime.isFinite && input.mediaTime >= start &&
            age.isFinite && age >= 0 && input.mediaTime - age < start &&
            input.activeModifierFlags.intersection(LockScreenHIDIntentDetector.momentaryModifierMask).isEmpty
    }
    func mayStart(at now: Double) -> Bool {
        guard case .ready(let start) = phase else { return false }
        return (0.45...4).contains(now - start)
    }
    mutating func begin(at now: Double) -> UUID? {
        guard mayStart(at: now) else { return nil }
        let id = UUID()
        phase = .scanning(id, now)
        return id
    }
    mutating func consume(_ id: UUID, matchedAt: Double, now: Double) -> Bool {
        guard case .scanning(let expected, let start) = phase, expected == id else { return false }
        stop()
        return matchedAt >= start && (0...12).contains(now - start) && (0...1).contains(now - matchedAt)
    }
}
