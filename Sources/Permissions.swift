import AppKit
import ApplicationServices
import AVFoundation

// All mutations and event taps run on the main run loop.
extension Controller {
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func beginPermission(_ id: UUID, for kind: PermissionFlow.Request = .dialog) -> Bool {
        guard permission.begin(kind, id: id, now: uptime) else { return false }
        permissionMessage = nil
        stopRecording()
        cancel()
        Pointer.shared.pause()
        Clipboard.shared.pauseForPermission()
        return true
    }

    func endPermission(_ id: UUID, restore: Bool = false) {
        guard permission.id == id else { return }
        let dialog = permission.request == .dialog
        guard permission.finish(id) else { return }
        check()
        if restore { restoreSettings(dialog: dialog) }
    }

    func restoreSettings(dialog: Bool) {
        // visible tracks an explicit open/close, even if AppKit temporarily
        // orders the window out while the authorization UI is frontmost.
        guard visible, let window = BlinkSession.shared.settingsWindow,
              !window.isMiniaturized, !NSApp.isHidden,
              window.attachedSheet == nil, CurrentLock.snapshot() == .unlocked else { return }
        let front = NSWorkspace.shared.frontmostApplication
        // The authorization UI may still be the frontmost accessory when its
        // reply arrives. Leave a regular app chosen by the user undisturbed.
        let returning = dialog ? front?.activationPolicy != .regular
                               : front?.bundleIdentifier == "com.apple.systempreferences"
        guard NSApp.isActive || returning else { return }
        if !NSApp.isActive { NSApp.activate() }
        if !window.isVisible || !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
    }

    func permissions(camera: Bool = false) {
        guard !permission.pending else { return }
        guard !BlinkSession.shared.running else {
            permissionMessage = "Заверши проверку камеры перед настройкой доступа."
            return
        }
        if !camera && AXIsProcessTrusted() { check(); return }
        if camera {
            BlinkSession.shared.settingsUnavailable = false
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .authorized { check(); return }
            if status == .notDetermined {
                // Request consent explicitly without starting a capture session.
                let id = UUID()
                guard beginPermission(id) else { return }
                AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, self.permission.id == id else { return }
                        self.endPermission(id, restore: true)
                    }
                }
                return
            }
        }
        let pane = camera ? "Privacy_Camera" : "Privacy_Accessibility"
        let id = UUID()
        guard beginPermission(id, for: camera ? .cameraSettings : .accessibility) else { return }
        // One user action opens one pane. Do not race an asynchronous AX
        // prompt against a second activation of System Settings.
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane),
              NSWorkspace.shared.open(url) else {
            if camera {
                BlinkSession.shared.settingsUnavailable = true
            } else {
                permissionMessage = "Открой «Конфиденциальность и безопасность» в настройках macOS."
            }
            endPermission(id)
            return
        }
    }

    func updatePermission(trusted: Bool) {
        guard permission.external, let id = permission.id else { return }
        let camera = permission.request == .cameraSettings
        let granted = camera ? AVCaptureDevice.authorizationStatus(for: .video) == .authorized : trusted
        let result = permission.poll(granted: granted, active: NSApp.isActive, now: uptime)
        guard result != .waiting else { return }
        if !granted && !camera {
            permissionMessage = "macOS пока не подтвердила доступ. Проверь, что в списке выбрана запущенная копия EdgePad."
        }
        endPermission(id, restore: result == .granted)
    }

    func cancelSettingsVisit() {
        guard permission.external, let id = permission.id else { return }
        endPermission(id)
    }
}
