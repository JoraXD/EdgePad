import Foundation

enum Zone: String, CaseIterable {
    case light = "Яркость", sound = "Громкость", seek = "Перемотка"
    case zoom = "Масштаб", undo = "Отмена", cut = "Разрез", marker = "Маркер"
    var symbol: String {
        switch self {
        case .zoom: return "plus.magnifyingglass"
        case .undo: return "arrow.uturn.backward"
        case .cut: return "scissors"
        case .marker: return "bookmark.fill"
        case .light: return "sun.max.fill"
        case .sound: return "speaker.wave.2.fill"
        case .seek: return "arrow.left.and.right"
        }
    }
}

enum InputSurface: Int32, CaseIterable {
    case trackpad = 0, magicMouse = 1
    var title: String { self == .trackpad ? "Трекпад" : "Magic Mouse" }
    var aspect: Double { self == .trackpad ? 1.55 : 0.65 }
    var mask: UInt32 { 1 << Int(rawValue) }
}

// Hold-to-gesture uses modifiers only, so a swipe never types into the foreground app.
struct GestureHold: Equatable {
    static let shift: UInt64 = 1 << 17
    static let control: UInt64 = 1 << 18
    static let option: UInt64 = 1 << 19
    static let command: UInt64 = 1 << 20
    static let function: UInt64 = 1 << 23
    static let mask = shift | control | option | command | function
    static let standard = GestureHold(command)

    let flags: UInt64
    init(_ flags: UInt64 = command) {
        let cleaned = flags & Self.mask
        self.flags = cleaned == 0 ? Self.command : cleaned
    }
    static func restore(_ stored: Int?) -> GestureHold {
        guard let stored, stored > 0 else { return standard }
        return GestureHold(UInt64(stored))
    }
    func matches(_ current: UInt64) -> Bool { current & Self.mask == flags }
    var isStandard: Bool { flags == Self.command }
    var label: String {
        var title = ""
        if flags & Self.function != 0 { title += "fn " }
        if flags & Self.control != 0 { title += "⌃" }
        if flags & Self.option != 0 { title += "⌥" }
        if flags & Self.shift != 0 { title += "⇧" }
        if flags & Self.command != 0 { title += "⌘" }
        return title
    }
}

// Retain the full chord as the user lifts one key at a time.
struct HoldCapture {
    private(set) var keys: UInt64 = 0
    private(set) var rejected = false

    mutating func reject() {
        rejected = rejected || keys != 0
        keys = 0
    }

    mutating func update(_ flags: UInt64) -> GestureHold? {
        let modifiers = flags & GestureHold.mask
        if modifiers == 0 {
            defer { self = HoldCapture() }
            return keys == 0 || rejected ? nil : GestureHold(keys)
        }
        if !rejected { keys |= modifiers }
        return nil
    }
}

// Never combine touch identities from two independent hardware streams.
struct GestureOwner {
    private(set) var token: UInt64?
    private var lastTime = -Double.infinity
    mutating func expire(at time: Double) -> Bool {
        guard token != nil, time-lastTime > 0.45 else { return false }
        self = GestureOwner()
        return true
    }
    mutating func accept(_ device: UInt64, count: Int32, held: Bool, time: Double) -> Bool {
        if let token {
            guard token == device else { return false }
            lastTime = time
            return true
        }
        guard held, count > 0 else { return false }
        token = device
        lastTime = time
        return true
    }
}

// A short, refreshed lease is fail-open if contact frames stop arriving.
// No global cursor association state is changed, so quitting cannot leave the cursor stuck.
struct PointerCaptureLease {
    private var deadline = -Double.infinity
    static let duration: TimeInterval = 0.20

    func isActive(at time: TimeInterval) -> Bool { time < deadline }

    // True when a fresh anchor is required (new gesture or expired stream).
    // `time` is the current uptime so a delayed contact frame still extends the lease.
    mutating func renew(at time: TimeInterval) -> Bool {
        let fresh = !isActive(at:time)
        deadline = time + Self.duration
        return fresh
    }
    mutating func release() { deadline = -.infinity }
}

// Pass events through when capture has no cursor anchor, even if a lease bit is stale.
enum PointerFilter {
    static func passThrough(hasAnchor: Bool, leaseActive: Bool) -> Bool {
        !hasAnchor || !leaseActive
    }
}

struct Touch {
    var id: Int32
    var x, y: Double
}

struct Gesture {
    private var start: Touch?
    private var last: Touch?
    private var rejected = false
    private(set) var zone: Zone?
    private(set) var delta = 0.0
    private(set) var began = false
    var capturing: Bool { start != nil && !rejected }

    mutating func process(_ point: Touch?, count: Int, enabled: Bool, width: Double, layout:PadLayout = PadLayout(), profile:Profile = .general, surface:InputSurface = .trackpad) {
        delta = 0
        began = false
        if count == 0 { self = Gesture(); return }
        guard !rejected, enabled, count == 1, let p = point,
              (-0.05...1.05).contains(p.x), (-0.05...1.05).contains(p.y) else {
            reject(); return
        }
        let origin = start ?? p
        let left = origin.x <= layout.size(.light,width)
        let right = origin.x >= 1-layout.size(.sound,width)
        let bottom = origin.y <= layout.size(.seek,width)
        let top = origin.y >= 1-layout.size(.zoom,width)
        let vertical: Zone? = left ? .light : (right ? .sound : nil)
        let horizontal: Zone? = bottom ? .seek : (top ? .zoom : nil)
        let middle = !left && !right && !bottom && !top
        let center = layout.slot(origin.x,width:width)
        if start == nil {
            let candidates = [vertical,horizontal,middle ? center : nil].compactMap { $0 }
            guard candidates.contains(where:{ layout.enabled($0,profile) }) else { reject(); return }
            start = p
            last = p
            return
        }
        guard p.id == origin.id else { reject(); return }
        if zone == nil {
            let dx = abs(p.x-origin.x) * surface.aspect, dy = abs(p.y-origin.y)
            guard max(dx, dy) >= 0.025 else { return }
            if dx > 1.15 * dy, let horizontal { zone = horizontal }
            else if dy > 1.15 * dx, let vertical { zone = vertical }
            else if middle && dy > dx * 1.5 { zone = center }
            else if max(dx,dy) > 0.065 { reject(); return }
            else { return }
            guard let zone, layout.enabled(zone,profile) else { reject(); return }
            began = true
        }
        if let prev = last {
            delta = zone?.horizontal == true ? p.x - prev.x : p.y - prev.y
        }
        last = p
    }

    mutating func reject() { rejected = true; zone = nil; delta = 0; began = false }
}

struct Steps {
    private var residual = 0.0
    private(set) var total = 0
    mutating func consume(_ dx: Double, density: Double) -> Int {
        residual += dx * density
        let n = Int(residual.rounded(.towardZero))
        residual -= Double(n)
        total += n
        return n
    }
}

enum Route: String, CaseIterable, Codable {
    case auto = "Автоматически", arrows = "Стрелки в активном окне"
    case system = "Сейчас играет", music = "Музыка Apple", spotify = "Spotify", vlc = "VLC"
    static func editor(_ id: String) -> Bool {
        let s = id.lowercased()
        return s.hasPrefix("com.blackmagic-design.davinciresolve") || s.hasPrefix("com.adobe.premierepro")
    }
    static func resolve(_ mode: Route, _ id: String) -> Route {
        guard mode == .auto else { return mode }
        let s = id.lowercased()
        if editor(s) || ["com.apple.safari","com.apple.safaritechnologypreview","com.google.chrome",
                     "com.google.chrome.canary","org.mozilla.firefox","com.microsoft.edgemac",
                     "com.brave.browser","com.operasoftware.opera","company.thebrowser.browser",
                     "ru.yandex.desktop.yandex-browser","com.vivaldi.vivaldi","app.zen-browser.zen",
                     "com.apple.quicktimeplayerx","com.colliderli.iina"].contains(s) { return .arrows }
        switch s {
        case "com.apple.music": return .music
        case "com.spotify.client": return .spotify
        case "org.videolan.vlc": return .vlc
        default: return .system
        }
    }
}

struct FeedbackGate {
    private var previous: Double?
    private var lastTime: TimeInterval = -.infinity
    mutating func shouldPlay(_ level: Double, at time: TimeInterval, began: Bool) -> Bool {
        guard level > 0 && level <= 1 else { previous = nil; return false }
        if !began, let previous {
            guard time - lastTime >= 0.11, abs(level - previous) >= 1.0 / 32.0 else { return false }
        }
        lastTime = time
        previous = level
        return true
    }
}
