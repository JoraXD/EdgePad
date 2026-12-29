// SPDX-License-Identifier: GPL-3.0-only
// Copyright © 2026 Ryo (RyouDYFZ). Adapted for EdgePad 2026-12-29
// from RecognizeMe 1.9.0, commit 848745cc95c8aef8571500a95767831d619304fe.
// LockScreenSessionMonitor.swift: use current-console snapshots only.
// Require a completed login and verified console UID. A future grace deadline
// always wins, and an unavailable session is never considered a locked Mac.
import AppKit
import SystemConfiguration

nonisolated struct CGSessionLockState: Equatable, Sendable {
    /// Raw `CGSSessionScreenIsLocked` boolean from WindowServer.
    let rawScreenIsLocked: Bool
    /// Raw `CGSSessionScreenLockedTime` Unix epoch seconds written by `-[LWScreenLock setCGScreenLocked]`.
    /// Equals `floor(now)` for immediate/manual locks (or 0 s delay) and `floor(now) + delay`
    /// for non-immediate delayed locks (including `floor(now) + INT_MAX` when set to Never).
    let screenLockedTimeEpoch: TimeInterval?
    /// Whether this GUI login session currently owns the active physical console (`kCGSessionOnConsoleKey`).
    /// `false` while another macOS user profile is active via Fast User Switching.
    let isOnConsole: Bool

    init(
        rawScreenIsLocked: Bool,
        screenLockedTimeEpoch: TimeInterval?,
        isOnConsole: Bool = true
    ) {
        self.rawScreenIsLocked = rawScreenIsLocked
        self.screenLockedTimeEpoch = screenLockedTimeEpoch
        self.isOnConsole = isOnConsole
    }

    static let unlocked = CGSessionLockState(rawScreenIsLocked: false, screenLockedTimeEpoch: nil, isOnConsole: true)
    static let offConsole = CGSessionLockState(rawScreenIsLocked: true, screenLockedTimeEpoch: nil, isOnConsole: false)
}

nonisolated enum CGSessionLockEvaluation: Equatable, Sendable {
    case offConsole
    case unlocked
    case grace(until: TimeInterval)
    case locked(uiConfirmed: Bool)

    var isOnConsole: Bool {
        if case .offConsole = self { return false }
        return true
    }

    var isLocked: Bool {
        if case .locked = self { return true }
        return false
    }

    var isLockUIConfirmed: Bool { self == .locked(uiConfirmed: true) }

    var graceLockTimeEpoch: TimeInterval? {
        if case .grace(let epoch) = self { return epoch }
        return nil
    }
}
enum CurrentLock {
    private static func parseBool(_ raw: Any?) -> Bool? {
        if let boolVal = raw as? Bool {
            return boolVal
        }
        if let numVal = raw as? NSNumber {
            return numVal.boolValue
        }
        return nil
    }

    /// Reads the raw WindowServer lock flag, scheduled lock epoch, and active console ownership
    /// (`kCGSessionOnConsoleKey` + `kCGSessionLoginDoneKey`) from `CGSessionCopyCurrentDictionary()`.
    static func queryCGSessionLockState() -> CGSessionLockState {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return CGSessionLockState(rawScreenIsLocked: false, screenLockedTimeEpoch: nil, isOnConsole: false)
        }
        let onConsole = parseBool(dict[kCGSessionOnConsoleKey as String]) ?? false
        let loginDone = parseBool(dict[kCGSessionLoginDoneKey as String]) ?? false
        var uid = uid_t.max
        let owner = SCDynamicStoreCopyConsoleUser(nil, &uid, nil)
        let effectiveOnConsole = onConsole && loginDone && owner != nil && uid == getuid() && uid != 0
        let rawLocked = parseBool(dict["CGSSessionScreenIsLocked"]) ?? false
        guard rawLocked else {
            return CGSessionLockState(
                rawScreenIsLocked: false,
                screenLockedTimeEpoch: nil,
                isOnConsole: effectiveOnConsole
            )
        }
        let lockedTimeEpoch: TimeInterval?
        if let numVal = dict["CGSSessionScreenLockedTime"] as? NSNumber {
            lockedTimeEpoch = numVal.doubleValue
        } else if let dblVal = dict["CGSSessionScreenLockedTime"] as? Double {
            lockedTimeEpoch = dblVal
        } else if let int64Val = dict["CGSSessionScreenLockedTime"] as? Int64 {
            lockedTimeEpoch = TimeInterval(int64Val)
        } else if let intVal = dict["CGSSessionScreenLockedTime"] as? Int {
            lockedTimeEpoch = TimeInterval(intVal)
        } else {
            lockedTimeEpoch = nil
        }
        return CGSessionLockState(
            rawScreenIsLocked: true,
            screenLockedTimeEpoch: lockedTimeEpoch,
            isOnConsole: effectiveOnConsole
        )
    }

    /// Pure single-source-of-truth evaluation distinguishing an off-console session, a genuinely locked
    /// foreground session, and macOS's non-immediate password grace period (`CGSSessionScreenIsLocked == true`
    /// while `CGSSessionScreenLockedTime > now` and `loginwindow` has not raised the Lock UI).
    static func evaluateSessionLock(
        state: CGSessionLockState,
        nowEpoch: TimeInterval,
        confirmedLockUIShowing: () -> Bool,
        graceBoundarySlackSeconds: TimeInterval = 0.0
    ) -> CGSessionLockEvaluation {
        guard state.isOnConsole else {
            return .offConsole
        }
        guard state.screenLockedTimeEpoch?.isFinite != false else { return .offConsole }
        guard state.rawScreenIsLocked else {
            return .unlocked
        }
        // Authoritative override: if `loginwindow` has already raised Lock UI (`screenLockUIIsShowing == 1`),
        // the session is genuinely locked regardless of wall-clock skew / NTP adjustments or grace escalation.
        if confirmedLockUIShowing() {
            return .locked(uiConfirmed: true)
        }
        if let lockedTimeEpoch = state.screenLockedTimeEpoch,
           lockedTimeEpoch.isFinite,
           nowEpoch < (lockedTimeEpoch + max(0.0, graceBoundarySlackSeconds)) {
            return .grace(until: lockedTimeEpoch)
        }
        return .locked(uiConfirmed: false)
    }

    static func snapshot() -> CGSessionLockEvaluation {
        evaluateSessionLock(state: queryCGSessionLockState(), nowEpoch: Date().timeIntervalSince1970,
                            confirmedLockUIShowing: { false })
    }
}
