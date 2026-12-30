// SPDX-License-Identifier: GPL-3.0-only
// Copyright © 2026 Ryo (RyouDYFZ). Adapted for EdgePad 2026-12-29
// from RecognizeMe 1.9.0, commit 848745cc95c8aef8571500a95767831d619304fe.
// Adapted from Agent/LockScreenPasswordInjector.swift. No focus overrides,
// field clearing, wake keystrokes, global event posting or arbitrary target.
// Pin the same Apple-signed loginwindow control for the entire transaction.
import ApplicationServices
import Carbon.HIToolbox
import Security
import QuartzCore
import Foundation

struct LoginWindowField {
    private let element: AXUIElement
    private let pid: pid_t
    private let verification: SecureFieldVerification
    var usesInputHistory: Bool { verification == .inputHistory }
    private static let axMessagingTimeoutSeconds: Float = 0.18
    nonisolated(unsafe) private static let systemWideElement: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, axMessagingTimeoutSeconds)
        return element
    }()

    nonisolated(unsafe) private static let loginWindowRequirement: SecRequirement? = {
        let expr = #"anchor apple and identifier "com.apple.loginwindow""# as CFString
        var req: SecRequirement?
        guard SecRequirementCreateWithString(expr, [], &req) == errSecSuccess else {
            return nil
        }
        return req
    }()

    private static func trusted(_ pid: pid_t) -> Bool {
        guard pid > 0, pid != getpid(), let req = loginWindowRequirement else { return false }
        let attrs: [CFString: Any] = [kSecGuestAttributePid: NSNumber(value: pid)]
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs as CFDictionary, [], &code) == errSecSuccess,
              let code,
              SecCodeCheckValidity(code, [], req) == errSecSuccess else {
            return false
        }
        return true
    }

    private static func copyCurrentFocusedElement() -> (AXUIElement?, AXError) {
        let systemWide = systemWideElement
        var focusedRef: CFTypeRef?
        var focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )

        if focusStatus != .success || focusedRef == nil {
            var appRef: CFTypeRef?
            let appStatus = AXUIElementCopyAttributeValue(
                systemWide,
                kAXFocusedApplicationAttribute as CFString,
                &appRef
            )
            if appStatus == .success, let appObj = appRef, CFGetTypeID(appObj) == AXUIElementGetTypeID() {
                let appElement = unsafeDowncast(appObj, to: AXUIElement.self)
                AXUIElementSetMessagingTimeout(appElement, axMessagingTimeoutSeconds)
                focusStatus = AXUIElementCopyAttributeValue(
                    appElement,
                    kAXFocusedUIElementAttribute as CFString,
                    &focusedRef
                )
            }
        }

        guard focusStatus == .success,
              let focusedObj = focusedRef,
              CFGetTypeID(focusedObj) == AXUIElementGetTypeID() else {
            return (nil, focusStatus)
        }
        let focusedElement = unsafeDowncast(focusedObj, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(focusedElement, axMessagingTimeoutSeconds)
        return (focusedElement, .success)
    }

    private static func copyStringAttribute(_ attribute: CFString, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    private static func copyBoolAttribute(_ attribute: CFString, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        if let num = value as? NSNumber {
            return num.boolValue
        }
        return value as? Bool
    }

    private static func range(from value: CFTypeRef?) -> CFRange? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var result = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &result) else { return nil }
        return result
    }

    private static func metadataUnavailable(_ status: AXError) -> Bool {
        [.attributeUnsupported, .parameterizedAttributeUnsupported, .noValue, .notImplemented].contains(status)
    }

    private static func characterCount(from element: AXUIElement) -> SecureFieldCount {
        var directValue: CFTypeRef?
        let directStatus = AXUIElementCopyAttributeValue(element,
            kAXNumberOfCharactersAttribute as CFString, &directValue)
        if directStatus == .success {
            guard let direct = (directValue as? NSNumber)?.intValue, direct >= 0 else { return .invalid }
            return .known(direct)
        }
        guard metadataUnavailable(directStatus) else { return .invalid }
        // For Apple's verified single-line secure field only, try documented
        // range metadata. Do not fetch AXValue, AXSelectedText or any string.
        func lineRange(_ line: Int) -> (CFRange?, AXError) {
            var value: CFTypeRef?
            let status = AXUIElementCopyParameterizedAttributeValue(element,
                kAXRangeForLineParameterizedAttribute as CFString, NSNumber(value: line), &value)
            return (status == .success ? range(from: value) : nil, status)
        }
        let first = lineRange(0)
        if metadataUnavailable(first.1) { return .unavailable }
        guard first.1 == .success, let line = first.0 else { return .invalid }
        var selectionValue: CFTypeRef?
        let selectionStatus = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString,
                                           &selectionValue)
        guard selectionStatus == .success else { return .invalid }
        let extra = lineRange(1)
        guard extra.1 == .illegalArgument || metadataUnavailable(extra.1) else { return .invalid }
        guard let count = SecureFieldMetadata.count(direct: nil, line: line, selection: range(from: selectionValue),
                                         extraLine: false) else { return .invalid }
        return .known(count)
    }

    // Diagnostic strings describe only the availability of the secure UI.
    // Never inspect the text, value, or contents of any field.
    static func probeEmpty(compatibilityAllowed: () -> Bool = { false }) -> (field: Self?, reason: String) {
        guard AXIsProcessTrusted(), CurrentLock.snapshot().isLocked else {
            return (nil, "Нет доступа к активному экрану блокировки.")
        }
        guard let el = copyCurrentFocusedElement().0 else {
            return (nil, "macOS не сообщила, какой элемент в фокусе.")
        }
        var pid: pid_t = -1
        guard AXUIElementGetPid(el, &pid) == .success, trusted(pid) else {
            return (nil, "Фокус не принадлежит проверенному системному окну входа.")
        }
        let candidate = Self(element: el, pid: pid, verification: .counted)
        if let reason = candidate.focusRejection() { return (nil, reason) }
        let count = Self.characterCount(from: el)
        guard let mode = SecureFieldVerification.initial(count, compatibility: compatibilityAllowed()) else {
            switch count {
            case .unavailable: return (nil, "macOS скрывает длину поля. Режим совместимости выключен или был ручной ввод.")
            case .invalid: return (nil, "Не удалось получить достоверное состояние защищённого поля.")
            case .known: return (nil, "Состояние защищённого поля изменилось.")
            }
        }
        return (Self(element: el, pid: pid, verification: mode), "")
    }

    // Pin the verified field and its verification mode for the whole attempt.
    // Never switch from a counted field to the weaker fallback mid-submission.
    func isReady(compatibilityAllowed: () -> Bool) -> Bool {
        accepts(count: 0, compatibilityAllowed: compatibilityAllowed) && Self.trusted(pid)
    }

    private func focusRejection() -> String? {
        guard AXIsProcessTrusted(), CurrentLock.snapshot().isLocked else {
            return "Нет доступа к активному экрану блокировки."
        }
        guard let focus = Self.copyCurrentFocusedElement().0, CFEqual(focus, element) else {
            return "Фокус системного окна изменился."
        }
        guard Self.copyBoolAttribute(kAXEnabledAttribute as CFString, from: focus) == true else {
            return "Поле пароля недоступно для ввода."
        }
        guard Self.copyStringAttribute(kAXSubroleAttribute as CFString, from: focus) == kAXSecureTextFieldSubrole as String ||
              Self.copyStringAttribute(kAXRoleAttribute as CFString, from: focus) == kAXSecureTextFieldSubrole as String else {
            return "В фокусе нет защищённого поля пароля."
        }
        return nil
    }

    private func accepts(count: Int, compatibilityAllowed: () -> Bool) -> Bool {
        guard focusRejection() == nil else { return false }
        return verification.allows(Self.characterCount(from: element), expected: count,
                                   compatibility: compatibilityAllowed())
    }

    // Only the active user's preconfigured Keychain item can supply text.
    // Never dispatch through a global tap or fall back to the clipboard.
    func submit(for profile: FaceProfile, compatibilityAllowed: () -> Bool = { false }, diagnostics: (String) -> Void = { _ in }, valid: () -> Bool) -> Bool {
        guard valid() else { diagnostics("submission.authorizationExpired"); return false }
        guard accepts(count: 0, compatibilityAllowed: compatibilityAllowed), Self.trusted(pid) else { diagnostics("submission.fieldRejected"); return false }
        guard var bytes = UnlockStore.read(for: profile) else { diagnostics("submission.keychainUnavailable"); return false }
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        guard let source = CGEventSource(stateID: .privateState) else { diagnostics("submission.eventSourceUnavailable"); return false }
        func send(_ code: CGKeyCode, _ units: inout [UniChar]) -> Bool {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            else { return false }
            down.flags = []
            up.flags = []
            if !units.isEmpty {
                down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            }
            guard valid(), !usesInputHistory || compatibilityAllowed() else { return false }
            down.postToPid(pid)
            up.postToPid(pid)
            return true
        }
        // UTF-16 stored locally by the setup view. Preserve surrogate pairs.
        var position = 0
        while position < bytes.count {
            guard valid(), accepts(count: position / 2, compatibilityAllowed: compatibilityAllowed) else { diagnostics("submission.revalidationFailed"); return false }
            let start = position
            let first = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: position, as: UInt16.self) }
            position += (0xD800...0xDBFF).contains(first) ? 4 : 2
            guard position <= bytes.count else { diagnostics("submission.invalidStoredData"); return false }
            var units = bytes.withUnsafeBytes { raw in
                stride(from: start, to: position, by: 2).map { raw.loadUnaligned(fromByteOffset: $0, as: UInt16.self) }
            }
            defer { _ = units.withUnsafeMutableBytes { memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
            guard send(0, &units) else { diagnostics("submission.eventAborted"); return false }
            usleep(25_000)
        }
        var noText: [UniChar] = []
        guard valid(), accepts(count: position / 2, compatibilityAllowed: compatibilityAllowed), Self.trusted(pid) else { diagnostics("submission.finalFieldRejected"); return false }
        return send(CGKeyCode(kVK_Return), &noText)
    }
}
