import Foundation
import QuartzCore

// A system wake may precede the screen wake. Do not spend a scan in the dark.
struct UnlockSleepState {
    enum Source { case system, display }
    private var sleeping = Set<Source>()
    var paused: Bool { !sleeping.isEmpty }
    mutating func sleep(_ source: Source) { sleeping.insert(source) }
    mutating func wake(_ source: Source) { sleeping.remove(source) }
}

// One use per lock cycle. A wake or notification is only a reason to check
// the console again, never evidence that the session is actually locked.
struct UnlockPolicy {
    enum Phase: Equatable {
        case idle, waiting(Double), ready(Double), scanning(UUID, Double), spent
    }
    private(set) var phase: Phase = .idle
    mutating func reset() { self = Self() }
    mutating func stop() { phase = .spent }
    // RecognizeMe's immediate workflow starts biometric scanning after lock
    // preflight, independently of password-box readiness. The secure field is
    // verified separately after a fresh face match and before any submission.
    mutating func poll(_ input: LockScreenHIDInputSnapshot) {
        let now = input.mediaTime
        guard now.isFinite else { stop(); return }
        if phase == .idle { phase = .waiting(now) }
        switch phase {
        case .waiting(let start):
            if !(0...12).contains(now - start) { stop(); return }
            guard input.secondsSinceKeyDown.isFinite, input.secondsSinceKeyDown >= 0.35,
                  input.activeModifierFlags.intersection(LockScreenHIDIntentDetector.momentaryModifierMask).isEmpty
            else { return }
            phase = .ready(now)
        case .ready(let start):
            if now - start > 6 || !Self.noNewKey(input, since: start) { stop() }
        case .scanning(_, let start):
            if now - start > 12 || !Self.quiet(input, since: start) { stop() }
        default: break
        }
    }

    private static func noNewKey(_ input: LockScreenHIDInputSnapshot, since start: Double) -> Bool {
        let age = input.secondsSinceKeyDown
        return start.isFinite && input.mediaTime.isFinite && input.mediaTime >= start &&
            age.isFinite && age >= 0 && input.mediaTime - age < start
    }

    static func quiet(_ input: LockScreenHIDInputSnapshot, since start: Double) -> Bool {
        noNewKey(input, since: start) &&
        input.activeModifierFlags.intersection(LockScreenHIDIntentDetector.momentaryModifierMask).isEmpty
    }
    func mayStart(at now: Double) -> Bool {
        guard case .ready(let start) = phase else { return false }
        return (0...6).contains(now - start)
    }
    func mayStart(_ input: LockScreenHIDInputSnapshot) -> Bool {
        guard case .ready(let start) = phase else { return false }
        return mayStart(at: input.mediaTime) && Self.quiet(input, since: start)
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

// Conservative, session-scoped input evidence for opt-in compatibility with
// NSSecureTextField. It uses only event ages, never the events' contents. It
// is not proof of an empty field and cannot be re-anchored within a lock cycle.
struct LockInputHistory {
    private var lastUnlocked: Double?
    private(set) var anchor: Double?
    private var wasLocked = false
    private var used = false

    mutating func observe(_ state: CGSessionLockEvaluation, at now: Double) {
        guard now.isFinite else { self = Self(); return }
        if state.isLocked {
            if !wasLocked {
                // No compatibility if monitoring began already locked or
                // if there is an unobserved gap in the lock transition.
                if let lastUnlocked, (0...0.6).contains(now - lastUnlocked) { anchor = now }
                else { anchor = nil }
                wasLocked = true
                used = false
            }
        } else {
            anchor = nil
            wasLocked = false
            used = false
            lastUnlocked = state.isOnConsole ? now : nil
        }
    }

    mutating func suspend() {
        // Preserve the original observed lock boundary over display sleep;
        // never establish one from the first observation after sleeping.
        lastUnlocked = nil
    }

    enum Status: String { case quiet, noObservedBoundary, consumed, timingUnavailable, modifiersHeld, manualInput }

    func status(_ input: LockScreenHIDInputSnapshot) -> Status {
        guard let anchor else { return .noObservedBoundary }
        guard !used else { return .consumed }
        guard input.mediaTime.isFinite, input.mediaTime >= anchor else { return .timingUnavailable }
        guard input.activeModifierFlags.intersection(LockScreenHIDIntentDetector.momentaryModifierMask).isEmpty
        else { return .modifiersHeld }
        let ages = [input.secondsSinceKeyDown, input.secondsSinceLeftMouseDown,
                    input.secondsSinceRightMouseDown, input.secondsSinceOtherMouseDown]
        guard ages.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return .timingUnavailable }
        return ages.allSatisfy({ input.mediaTime - $0 < anchor }) ? .quiet : .manualInput
    }

    func inputSource(_ input: LockScreenHIDInputSnapshot) -> String {
        guard status(input) == .manualInput, let anchor else { return "unknown" }
        return input.mediaTime - input.secondsSinceKeyDown >= anchor ? "keyboard" : "click"
    }

    func quiet(_ input: LockScreenHIDInputSnapshot) -> Bool { status(input) == .quiet }

    // Called after the one submission attempt, regardless of its result.
    mutating func consume() { used = true }
}

// Compatibility needs a verified unlocked sample within the existing 600 ms boundary.
// Idle polling stays at 400 ms even before the option is enabled, so turning it on
// cannot leave a 3 s stale unlocked observation at the next lock.
enum MonitorInterval {
    static func milliseconds(busy: Bool, compatibility: Bool, waitingForLock: Bool) -> Int {
        _ = compatibility
        if busy || waitingForLock { return 150 }
        return 400
    }
}
