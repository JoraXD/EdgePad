import Cocoa
import ApplicationServices

final class Pointer {
    static let shared = Pointer()
    private var tap: CFMachPort?
    private var hidTap: CFMachPort?
    private var lease = PointerCaptureLease()
    private var anchor: CGPoint?
    private let lock = NSLock()

    private var tapReady: Bool {
        let session = tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
        let hid = hidTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
        return session || hid
    }

    // Called from the multitouch callback as soon as the hold modifiers and a finger are down,
    // before the main queue decides the gesture zone.
    func capture() {
        lock.lock()
        defer { lock.unlock() }
        guard tapReady, AXIsProcessTrusted() else {
            lease.release()
            anchor = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let fresh = lease.renew(at: now)
        if fresh || anchor == nil { anchor = CGEvent(source:nil)?.location }
        // One-finger trackpad motion can move the cursor even when the tap
        // swallows mouseMoved. Two-finger scroll is a different event path,
        // which is why two fingers already looked fine. Warp on every contact
        // frame so the pointer stays put even if those move events never arrive.
        if let anchor { _ = CGWarpMouseCursorPosition(anchor) }
    }

    func release() {
        lock.lock()
        lease.release()
        anchor = nil
        lock.unlock()
    }

    func pause() {
        release()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let hidTap { CGEvent.tapEnable(tap: hidTap, enable: false) }
    }

    fileprivate func filter(_ kind: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
            // Trackpad motion floods the tap; re-enable immediately or suppression dies
            // until the next 2s poll while the gesture keeps scrolling the app.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if let hidTap { CGEvent.tapEnable(tap: hidTap, enable: true) }
            return pass
        }
        lock.lock()
        let currentAnchor = anchor
        let active = lease.isActive(at:ProcessInfo.processInfo.systemUptime)
        if PointerFilter.passThrough(hasAnchor: currentAnchor != nil, leaseActive: active) {
            if currentAnchor != nil {
                lease.release()
                anchor = nil
            }
            lock.unlock()
            return pass
        }
        lock.unlock()
        // An intentional click, modifier change, or release ends capture without swallowing it.
        if kind == .leftMouseDown || kind == .rightMouseDown || kind == .otherMouseDown {
            Controller.shared.cancel()
            return pass
        }
        let modifiers: CGEventFlags = [.maskCommand,.maskAlternate,.maskControl,.maskShift,.maskSecondaryFn]
        let required = CGEventFlags(rawValue: Controller.shared.hold.flags)
        if (kind == .flagsChanged && event.flags.intersection(modifiers) != required) || !gestureHoldActive() {
            Controller.shared.cancel()
            return pass
        }
        if kind == .mouseMoved || kind == .leftMouseDragged || kind == .rightMouseDragged || kind == .otherMouseDragged {
            // At a session tap the WindowServer may have already advanced the hardware cursor.
            // Correct only real drift, and drop the event before it reaches the foreground app.
            // Avoid CGAssociateMouseAndMouseCursorPosition: EdgePad is a background utility.
            if let currentAnchor, let actual = CGEvent(source:nil)?.location, actual != currentAnchor {
                _ = CGWarpMouseCursorPosition(currentAnchor)
            }
            return nil
        }
        // Trackpad scrolling is driven by scrollWheel plus companion gesture events
        // (type 29 and AppKit gesture begin/end). Magic Mouse is mostly scrollWheel,
        // which is why swallowing only the wheel left the trackpad scrolling.
        if kind == .scrollWheel || Self.gestureEvent(kind) { return nil }
        return pass
    }

    private static func gestureEvent(_ kind: CGEventType) -> Bool {
        // NSEventTypeRotate/BeginGesture/EndGesture/Gesture/Magnify/Swipe/SmartMagnify
        [18,19,20,29,30,31,32].contains(kind.rawValue)
    }

    func ensureTap(trusted: Bool = AXIsProcessTrusted()) {
        guard trusted else { release(); return }
        if tap != nil || hidTap != nil {
            if let tap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            if let hidTap, !CGEvent.tapIsEnabled(tap: hidTap) { CGEvent.tapEnable(tap: hidTap, enable: true) }
            return
        }
        let kinds: [CGEventType] = [.mouseMoved,.scrollWheel,.flagsChanged,.leftMouseDown,.rightMouseDown,.otherMouseDown,
                                   .leftMouseDragged,.rightMouseDragged,.otherMouseDragged]
        var mask: CGEventMask = kinds.reduce(0) { $0 | (1 << $1.rawValue) }
        for raw: UInt32 in [18,19,20,29,30,31,32] { mask |= (1 << raw) }
        let callback: CGEventTapCallBack = { _, kind, event, _ in Pointer.shared.filter(kind,event) }
        func attach(_ port: CFMachPort?) {
            guard let port, let src = CFMachPortCreateRunLoopSource(nil,port,0) else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(),src,.commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
        }
        // HID tap catches trackpad motion/scroll early. Session tap sees companion gestures.
        hidTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                   eventsOfInterest: mask, callback: callback, userInfo: nil)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: callback, userInfo: nil)
        attach(hidTap)
        attach(tap)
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
