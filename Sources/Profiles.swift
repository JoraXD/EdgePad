import Foundation

enum Profile: String, CaseIterable, Codable {
    case general, browser, premiere, resolve, player

    var title: String {
        switch self {
        case .general: return "Общий"
        case .browser: return "Браузеры"
        case .premiere: return "Premiere Pro"
        case .resolve: return "DaVinci Resolve"
        case .player: return "Плееры"
        }
    }
    var icon: String {
        switch self {
        case .general: return "macwindow"
        case .browser: return "globe"
        case .premiere: return "film"
        case .resolve: return "timeline.selection"
        case .player: return "play.circle"
        }
    }
    var editor: Bool { self == .premiere || self == .resolve }
    static func match(_ identifier: String) -> Profile {
        let id = identifier.lowercased()
        if id.hasPrefix("com.adobe.premierepro") { return .premiere }
        if id.hasPrefix("com.blackmagic-design.davinciresolve") { return .resolve }
        if ["com.apple.quicktimeplayerx","com.colliderli.iina","com.apple.music",
            "com.spotify.client","org.videolan.vlc","ru.yandex.desktop.music",
            "com.apple.tv","com.apple.podcasts"].contains(id) { return .player }
        if Route.resolve(.auto,id) == .arrows { return .browser }
        return .general
    }
    var sampleID: String {
        switch self {
        case .general: return "com.apple.finder"
        case .browser: return "com.apple.safari"
        case .premiere: return "com.adobe.PremierePro"
        case .resolve: return "com.blackmagic-design.DaVinciResolve"
        case .player: return "com.apple.Music"
        }
    }
}

struct SeekOptions: Codable, Equatable {
    var route: Route = .auto
    var seconds = 5
    var speed = 1.0
    var adaptive = true
    var enabled = true
}

struct Profiles: Codable {
    var base = SeekOptions()
    private var overrides: [String:SeekOptions] = [:]
    func custom(_ profile: Profile) -> Bool { overrides[profile.rawValue] != nil }
    subscript(_ profile: Profile) -> SeekOptions {
        get { overrides[profile.rawValue] ?? base }
        set {
            if profile == .general { base = newValue }
            else { overrides[profile.rawValue] = newValue }
        }
    }
    mutating func reset(_ profile: Profile) {
        if profile == .general { base = SeekOptions() }
        else { overrides.removeValue(forKey:profile.rawValue) }
    }
    static func restore(_ data: Data?, route: Route, seconds: Int) -> Profiles {
        if let data, let profiles = try? JSONDecoder().decode(Self.self,from:data) { return profiles }
        var profiles = Profiles()
        profiles.base.route = route
        profiles.base.seconds = seconds
        return profiles
    }
}

struct Scrubber {
    private var previousTime: TimeInterval?
    private var direction = 0
    private var velocity = 0.0
    private var remainder = 0.0
    private(set) var total = 0
    private(set) var multiplier = 1.0

    mutating func step(_ delta: Double, at time: TimeInterval, editor: Bool, arrows: Bool,
                       adaptive: Bool, speed: Double) -> Int {
        guard delta.isFinite && time.isFinite && speed.isFinite else { return 0 }
        let dt = time - (previousTime ?? time)
        previousTime = time
        let sign = delta == 0 ? 0 : (delta > 0 ? 1 : -1)
        let reversed = sign != 0 && direction != 0 && sign != direction
        if sign != 0 { direction = sign }
        let oldSpeed = velocity
        let reset = reversed || dt > 0.12 || dt <= 0
        if reset {
            velocity = 0
            remainder = 0
        } else {
            // Normalized trackpad widths per second. Filter samples over ~40 ms.
            let v = min(4,abs(delta) / max(dt,0.004))
            velocity += (v - velocity) * (1 - exp(-dt / 0.04))
        }
        let timeline = editor && arrows
        let midSpeed = reset ? 0 : (velocity + oldSpeed) * 0.5
        let t = min(1,max(0,(midSpeed - 0.30) / 1.85))
        let ramp = t*t*(3-2*t)
        let density: Double
        if adaptive {
            density = timeline ? 38 : (arrows ? 9 : 11)
            multiplier = 1 + ramp * (timeline ? 3.8 : 1.8)
        } else {
            density = timeline ? 65 : (arrows ? 12 : 14)
            multiplier = 1
        }
        // Never queue a long train of keystrokes after a stalled application.
        let limit = timeline ? min(10.0,max(5.0,dt*570)) : min(3.0,max(1.5,dt*170))
        remainder += min(limit,max(-limit,delta * density * multiplier * max(0.1,min(speed,4))))
        let amount = Int(remainder.rounded(.towardZero))
        remainder -= Double(amount)
        total += amount
        return amount
    }
}

struct HapticGate {
    private var last = -Double.infinity
    mutating func pulse(at now: TimeInterval, boundary: Bool) -> Bool {
        guard now - last >= (boundary ? 0.045 : 0.085) else { return false }
        last = now
        return true
    }
}
// Keep the level continuous. Only the tactile ticks use a discrete spacing.
struct LevelTicks {
    enum Tick { case step, boundary }
    private var anchor: Double?
    private var lastValue: Double?
    private let minimum: Double
    init(brightness: Bool) { minimum = brightness ? 0.01 : 0 }

    mutating func change(from old: Double, to level: Double) -> Tick? {
        guard old != level, level.isFinite, (minimum...1).contains(level),
              lastValue != level else { return nil }
        lastValue = level
        if level == minimum || level == 1 {
            anchor = level
            return .boundary
        }
        guard let anchor else {
            self.anchor = level
            return .step
        }
        guard abs(level - anchor) >= 1.0 / 32.0 else { return nil }
        self.anchor = level
        return .step
    }
}
enum Overlay: String, CaseIterable {
    case system = "macOS", custom = "EdgePad", off = "Выкл."
}
