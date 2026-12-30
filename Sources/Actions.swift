import Cocoa
import ApplicationServices

final class Pointer {
    static let shared = Pointer()
    private var tap: CFMachPort?
    var until: TimeInterval = 0
    var surface: InputSurface = .trackpad

    func pause() {
        until = 0
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    func ensureTap() {
        guard AXIsProcessTrusted() else { return }
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue) | (1 << CGEventType.scrollWheel.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, kind, event, _ in
            let pointer = Pointer.shared
            let suppress = (kind == .mouseMoved && pointer.surface == .trackpad) ||
                (kind == .scrollWheel && pointer.surface == .magicMouse)
            if suppress && ProcessInfo.processInfo.systemUptime < pointer.until
                && event.flags.contains(.maskCommand) && commandOnly() { return nil }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil)
        if let tap, let src = CFMachPortCreateRunLoopSource(nil,tap,0) {
            CFRunLoopAddSource(CFRunLoopGetMain(),src,.commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }
}

final class Seek {
    let target: Route
    let app: NSRunningApplication?
    let editor: Bool
    var scrubber = Scrubber()
    var blocked: String?
    let options: SeekOptions
    let profile: Profile

    init(_ profiles: Profiles, preview: Profile? = nil) {
        let front = NSWorkspace.shared.frontmostApplication
        let id = preview?.sampleID ?? front?.bundleIdentifier ?? ""
        let chosen = preview ?? Profile.match(id)
        app = front
        profile = chosen
        editor = chosen.editor
        options = profiles[chosen]
        target = Route.resolve(profiles[chosen].route,id)
    }

    func step(_ dx: Double, time: TimeInterval, gain: Double) -> Int {
        scrubber.step(dx,at:time,editor:editor,arrows:target == .arrows,
                      adaptive:options.adaptive,speed:gain*options.speed)
    }

    static func editingText(_ pid: pid_t) -> Bool {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.075)
        var focus: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root,kAXFocusedUIElementAttribute as CFString,&focus) == .success,
              let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() else { return false }
        let e = focus as! AXUIElement
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(e,kAXRoleAttribute as CFString,&role)
        return ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role as? String ?? "")
    }

    func send(_ n: Int, seconds: Int, error: @escaping (String)->Void) {
        guard blocked == nil else { return }
        switch target {
        case .arrows:
            guard AXIsProcessTrusted() else { blocked = "Нужен Универсальный доступ"; return }
            guard let app, app.isActive, app != NSRunningApplication.current else {
                blocked = "Выбери видео или таймлайн"; return
            }
            let pid = app.processIdentifier
            guard !Self.editingText(pid) else { blocked = "Кликни по видео или таймлайну"; return }
            let code: CGKeyCode = n > 0 ? 124 : 123
            for _ in 0..<abs(n) {
                for down in [true,false] {
                    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                    else { blocked = "Стрелки недоступны"; return }
                    event.flags = [.maskNumericPad,.maskSecondaryFn]
                    event.postToPid(pid)
                }
            }
        case .system:
            if !skipMedia(Int32(n*seconds)) { blocked = "Плеер не принял перемотку" }
        case .music, .spotify, .vlc:
            let id = target == .music ? "com.apple.Music" : target == .spotify ? "com.spotify.client" : "org.videolan.vlc"
            guard NSRunningApplication.runningApplications(withBundleIdentifier: id).first != nil else {
                blocked = "Сначала запусти плеер"; return
            }
            Scripts.shared.enqueue(id, n*seconds, error)
        case .auto: break
        }
    }
}

// Combine fast finger movements while the player handles the previous Apple event.
private final class Scripts {
    static let shared = Scripts()
    private let queue = DispatchQueue(label: "EdgePad.player")
    private var pending = [String:Int]()
    private var busy = false
    func enqueue(_ id: String, _ amount: Int, _ error: @escaping (String)->Void) {
        pending[id,default:0] += amount
        pump(error)
    }
    private func pump(_ error: @escaping (String)->Void) {
        guard !busy, let id = pending.keys.first, let delta = pending.removeValue(forKey:id) else { return }
        guard delta != 0 else { pump(error); return }
        busy = true
        let prop = id == "org.videolan.vlc" ? "current time" : "player position"
        let script = """
        with timeout of 2 seconds
            if application id "\(id)" is running then
                tell application id "\(id)"
                    set dest to (get \(prop)) + (\(delta))
                    if dest < 0 then set dest to 0
                    set \(prop) to dest
                end tell
            end if
        end timeout
        """
        queue.async {
            var info: NSDictionary?
            let result = NSAppleScript(source:script)?.executeAndReturnError(&info)
            let failed = info != nil || result == nil
            let denied = info?[NSAppleScript.errorNumber] as? Int == -1743
            DispatchQueue.main.async {
                self.busy = false
                if failed {
                    self.pending.removeValue(forKey:id)
                    error(denied ? "Разреши автоматизацию плеера" : "Проверь доступ к плееру")
                }
                self.pump(error)
            }
        }
    }
}
