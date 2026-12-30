import Cocoa
import ApplicationServices

final class Pointer {
    static let shared = Pointer()
    private var tap: CFMachPort?
    private var lease = PointerCaptureLease()
    private var anchor: CGPoint?

    // Called for every accepted contact frame, including before the direction is decided.
    func capture(at time: TimeInterval) {
        guard let tap, CGEvent.tapIsEnabled(tap:tap), AXIsProcessTrusted() else {
            release()
            return
        }
        let fresh = lease.renew(at:time)
        if fresh || anchor == nil { anchor = CGEvent(source:nil)?.location }
    }

    func release() {
        lease.release()
        anchor = nil
    }

    func pause() {
        release()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    fileprivate func filter(_ kind: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
            release()
            return pass
        }
        guard lease.isActive(at:ProcessInfo.processInfo.systemUptime) else {
            release()
            return pass
        }
        // An intentional click, modifier change, or release ends capture without swallowing it.
        if kind == .leftMouseDown || kind == .rightMouseDown || kind == .otherMouseDown {
            Controller.shared.cancel()
            return pass
        }
        let modifiers: CGEventFlags = [.maskCommand,.maskAlternate,.maskControl,.maskShift,.maskSecondaryFn]
        if (kind == .flagsChanged && event.flags.intersection(modifiers) != .maskCommand) || !commandOnly() {
            Controller.shared.cancel()
            return pass
        }
        if kind == .mouseMoved || kind == .leftMouseDragged || kind == .rightMouseDragged || kind == .otherMouseDragged {
            // At a session tap the WindowServer may have already advanced the hardware cursor.
            // Correct only real drift, and drop the event before it reaches the foreground app.
            // Avoid CGAssociateMouseAndMouseCursorPosition: EdgePad is a background utility.
            if let anchor, let actual = CGEvent(source:nil)?.location, actual != anchor {
                _ = CGWarpMouseCursorPosition(anchor)
            }
            return nil
        }
        // Both surfaces can emit scroll events; Cmd-scroll can otherwise zoom or scrub the app.
        if kind == .scrollWheel { return nil }
        return pass
    }

    func ensureTap() {
        guard AXIsProcessTrusted() else { release(); return }
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let kinds: [CGEventType] = [.mouseMoved,.scrollWheel,.flagsChanged,.leftMouseDown,.rightMouseDown,.otherMouseDown,
                                   .leftMouseDragged,.rightMouseDragged,.otherMouseDragged]
        let mask: CGEventMask = kinds.reduce(0) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, kind, event, _ in Pointer.shared.filter(kind,event) }
        // Prefer the earliest available tap; fall back to the existing session-level permission path.
        tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: callback, userInfo: nil)
            ?? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                 eventsOfInterest: mask, callback: callback, userInfo: nil)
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
