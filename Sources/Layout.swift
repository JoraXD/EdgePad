import Foundation

struct Chord: Codable, Equatable {
    let code: UInt16
    let flags: UInt64
    let label: String
    init(_ code: UInt16, _ label: String, _ flags: UInt64 = 0) {
        self.code = code; self.flags = flags; self.label = label
    }
    static let cmd: UInt64 = 1 << 20
}

enum Assignment: Codable, Equatable {
    case standard, off, keys(Chord)
}

extension Zone {
    var horizontal: Bool { self == .seek || self == .zoom }
    var middle: Bool { self == .undo || self == .cut || self == .marker }
    var position: String {
        switch self {
        case .light: return "Левый край"
        case .sound: return "Правый край"
        case .zoom: return "Верхний край"
        case .seek: return "Нижний край"
        case .undo: return "Центр слева"
        case .cut: return "Центр"
        case .marker: return "Центр справа"
        }
    }
    var key: String {
        switch self {
        case .light: return "left"
        case .sound: return "right"
        case .zoom: return "top"
        case .seek: return "bottom"
        case .undo: return "first"
        case .cut: return "second"
        case .marker: return "third"
        }
    }
    func arrow(_ positive: Bool) -> String {
        horizontal ? (positive ? "→" : "←") : (positive ? "↑" : "↓")
    }
    func standard(_ positive: Bool, _ profile: Profile) -> Assignment {
        if self == .sound || self == .light || self == .seek { return .standard }
        guard profile.editor else { return .off }
        if self == .zoom {
            let code: UInt16 = positive ? 24 : 27
            let key = positive ? "=" : "−"
            return .keys(Chord(code,profile == .resolve ? "⌘"+key : key,profile == .resolve ? Chord.cmd : 0))
        }
        guard positive else { return .off }
        switch self {
        case .undo: return .keys(Chord(6,"⌘Z",Chord.cmd))
        case .cut: return .keys(profile == .resolve ? Chord(11,"⌘B",Chord.cmd) : Chord(40,"⌘K",Chord.cmd))
        case .marker: return .keys(Chord(46,"M"))
        default: return .off
        }
    }
}

struct PadLayout: Codable, Equatable {
    private var sizes: [String:Double] = [:]
    private var bindings: [String:Assignment] = [:]
    var first = 1.0/3
    var second = 2.0/3
    func size(_ zone: Zone, _ width: Double) -> Double {
        min(0.30,max(0.10,sizes[zone.key] ?? width))
    }
    mutating func resize(_ zone:Zone, _ amount: Double) {
        if zone == .undo { first = min(second-0.18,max(0.18,amount)) }
        else if zone == .marker { second = max(first+0.18,min(0.82,amount)) }
        else if zone == .cut {
            let center = (first+second)/2
            let half = max(0.09,min(amount/2,center-0.18,0.82-center))
            first = center-half; second = center+half
        } else { sizes[zone.key] = min(0.30,max(0.10,amount)) }
    }
    mutating func resetEdge(_ zone:Zone) { sizes.removeValue(forKey:zone.key) }
    mutating func resetSizes() { sizes = [:]; first = 1.0/3; second = 2.0/3 }
    func slot(_ x:Double, width:Double) -> Zone {
        let left = size(.light,width)
        let fraction = (x-left)/(1-left-size(.sound,width))
        return fraction < first ? .undo : (fraction < second ? .cut : .marker)
    }
    func isCustom(_ zone:Zone,_ positive:Bool) -> Bool {
        bindings[zone.key+(positive ? "+" : "-")] != nil
    }
    func action(_ zone: Zone, _ positive: Bool, _ profile: Profile) -> Assignment {
        bindings[zone.key+(positive ? "+" : "-")] ?? zone.standard(positive,profile)
    }
    func enabled(_ zone: Zone, _ profile: Profile) -> Bool {
        action(zone,true,profile) != .off || action(zone,false,profile) != .off
    }
    mutating func set(_ zone: Zone, _ positive: Bool, _ action: Assignment?) {
        bindings[zone.key+(positive ? "+" : "-")] = action
    }
    func name(_ zone:Zone, _ profile:Profile) -> String {
        if !enabled(zone,profile) { return "Выкл." }
        if bindings[zone.key+"+"] != nil || bindings[zone.key+"-"] != nil {
            if case let .keys(chord) = action(zone,true,profile) { return chord.label }
            if case let .keys(chord) = action(zone,false,profile) { return chord.label }
        }
        return zone.rawValue
    }
}

struct PadSettings: Codable {
    private var layouts = [String:PadLayout]()
    var excluded = [String:String]()
    subscript(_ profile:Profile) -> PadLayout {
        get { layouts[profile.rawValue] ?? PadLayout() }
        set { layouts[profile.rawValue] = newValue }
    }
    subscript(_ profile:Profile, _ surface:InputSurface) -> PadLayout {
        get { surface == .trackpad ? self[profile] : layouts["mouse."+profile.rawValue] ?? PadLayout() }
        set {
            if surface == .trackpad { self[profile] = newValue }
            else { layouts["mouse."+profile.rawValue] = newValue }
        }
    }
    func ignores(_ id:String) -> Bool { excluded[id.lowercased()] != nil }
    static func restore(_ data:Data?) -> PadSettings {
        guard let data, let value = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        return value
    }
}

// One command for each deliberate swipe. Only the built-in zoom repeats.
struct KeyMotion {
    private var done = false
    private var travel = 0.0
    private var lastTime = -Double.infinity
    mutating func resetTravel() { travel = 0 }
    mutating func fire(_ delta:Double, zone:Zone, time:Double, continuous:Bool, gain:Double) -> Bool {
        guard !done, delta != 0, delta.isFinite else { return false }
        if travel * delta < 0 { travel = 0 }
        travel += delta
        let threshold = zone.middle ? 0.115 : (continuous ? 0.055/max(0.5,gain) : 0.085)
        guard abs(travel) >= threshold, time-lastTime >= 0.065 else { return false }
        travel = 0
        lastTime = time
        done = !continuous
        return true
    }
}
