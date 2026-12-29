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

    private static func copyIntAttribute(_ attribute: CFString, from element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return (value as? NSNumber)?.intValue
    }

    static func empty() -> Self? {
        guard AXIsProcessTrusted(), CurrentLock.snapshot().isLocked,
              let el = copyCurrentFocusedElement().0 else { return nil }
        var pid: pid_t = -1
        guard AXUIElementGetPid(el, &pid) == .success, trusted(pid) else { return nil }
        let field = Self(element: el, pid: pid)
        return field.accepts(count: 0) ? field : nil
    }

    private func accepts(count: Int) -> Bool {
        guard AXIsProcessTrusted(), CurrentLock.snapshot().isLocked,
              let focus = Self.copyCurrentFocusedElement().0, CFEqual(focus, element),
              Self.copyBoolAttribute(kAXEnabledAttribute as CFString, from: focus) == true,
              Self.copyStringAttribute(kAXSubroleAttribute as CFString, from: focus) == kAXSecureTextFieldSubrole as String ||
              Self.copyStringAttribute(kAXRoleAttribute as CFString, from: focus) == kAXSecureTextFieldSubrole as String,
              Self.copyIntAttribute(kAXNumberOfCharactersAttribute as CFString, from: focus) == count
        else { return false }
        return true
    }

    // Only the active user's preconfigured Keychain item can supply text.
    // Never dispatch through a global tap or fall back to the clipboard.
    func submit(for profile: FaceProfile, valid: () -> Bool) -> Bool {
        guard valid(), accepts(count: 0), Self.trusted(pid),
              var bytes = UnlockStore.read(for: profile) else { return false }
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        func send(_ code: CGKeyCode, _ units: inout [UniChar]) -> Bool {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            else { return false }
            down.flags = []
            up.flags = []
            if !units.isEmpty {
                down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            }
            guard valid() else { return false }
            down.postToPid(pid)
            up.postToPid(pid)
            return true
        }
        // UTF-16 stored locally by the setup view. Preserve surrogate pairs.
        var position = 0
        while position < bytes.count {
            guard valid(), accepts(count: position / 2) else { return false }
            let start = position
            let first = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: position, as: UInt16.self) }
            position += (0xD800...0xDBFF).contains(first) ? 4 : 2
            guard position <= bytes.count else { return false }
            var units = bytes.withUnsafeBytes { raw in
                stride(from: start, to: position, by: 2).map { raw.loadUnaligned(fromByteOffset: $0, as: UInt16.self) }
            }
            defer { _ = units.withUnsafeMutableBytes { memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
            guard send(0, &units) else { return false }
            usleep(25_000)
        }
        var noText: [UniChar] = []
        guard valid(), accepts(count: position / 2), Self.trusted(pid) else { return false }
        return send(CGKeyCode(kVK_Return), &noText)
    }
}
