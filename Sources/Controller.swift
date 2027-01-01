import SwiftUI
import ApplicationServices
import AVFoundation

private func store(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey:key) }
private func load<T>(_ key: String, _ fallback: T) -> T { UserDefaults.standard.object(forKey:key) as? T ?? fallback }

final class Controller: ObservableObject {
    static let shared = Controller()
    @Published var enabled = load("enabled",true) { didSet { store("enabled",enabled); cancel() } }
    @Published var width = load("width",0.18) { didSet { store("width",width) } }
    @Published var gain = load("gain",1.0) { didSet { store("gain",gain) } }
    @Published var mouseWidth = load("mouse.width",0.22) { didSet { store("mouse.width",mouseWidth) } }
    @Published var mouseGain = load("mouse.gain",1.0) { didSet { store("mouse.gain",mouseGain) } }
    @Published var mouseEnabled = load("mouse.enabled",true) { didSet { store("mouse.enabled",mouseEnabled); if testing && selectedSurface == .magicMouse { testing = false }; cancel() } }
    @Published var hold = GestureHold.restore(UserDefaults.standard.object(forKey:"gesture.hold") as? Int) {
        didSet {
            store("gesture.hold", Int(hold.flags))
            setGestureHold(hold.flags)
            cancel()
        }
    }
    @Published var selectedSurface: InputSurface = .trackpad {
        didSet { stopRecording(); cancel(); message = nil }
    }
    @Published private(set) var connectedSurfaces: UInt32 = 0
    var editorWidth: Double {
        get { selectedSurface == .trackpad ? width : mouseWidth }
        set { if selectedSurface == .trackpad { width = newValue } else { mouseWidth = newValue } }
    }
    var editorGain: Double {
        get { selectedSurface == .trackpad ? gain : mouseGain }
        set { if selectedSurface == .trackpad { gain = newValue } else { mouseGain = newValue } }
    }
    func connected(_ surface: InputSurface) -> Bool { connectedSurfaces & surface.mask != 0 }
    @Published var profiles = Profiles.restore(UserDefaults.standard.data(forKey:"profiles.v1"),
        route:Route(rawValue:load("mode","")) ?? .auto,seconds:load("interval",5)) {
        didSet {
            if let data = try? JSONEncoder().encode(profiles) { store("profiles.v1",data) }
        }
    }
    @Published var pads = PadSettings.restore(UserDefaults.standard.data(forKey:"padsettings.v1")) {
        didSet { if let data = try? JSONEncoder().encode(pads) { store("padsettings.v1",data) } }
    }
    @Published var loginEnabled = false
    @Published var loginError: String?
    @Published var approval = false
    @Published var recording: Bool?
    @Published var recordingHold = false
    var recordToken: Any?
    @Published var page = 2 {
        didSet {
            stopRecording()
            if page >= 3 && testing { testing = false }
            if oldValue == 6 && page != 6 {
                BlinkSession.shared.cancel()
                FaceUnlock.shared.cancelSetup()
                FaceUnlock.shared.stopTest()
            }
        }
    }
    @Published var selection = Zone.sound { didSet { stopRecording() } }
    @Published var selected = Profile.general { didSet { stopRecording(); cancel(); message = nil } }
    private var targetApp: NSRunningApplication?
    private var current = Profile.general
    private var currentLayout = PadLayout()
    private var motion = KeyMotion()
    private var lockedDirection: Bool?
    private var inContact = false
    private var blocked = false
    @Published var overlay = Overlay(rawValue:load("overlay","")) ?? (load("hud",true) ? .system : .off) {
        didSet { store("overlay",overlay.rawValue); bezel.reset() }
    }
    @Published var haptics = load("haptics",true) { didSet { store("haptics",haptics) } }
    private var hapticGate = HapticGate()
    private var levelTicks = LevelTicks(brightness:false)
    let bezel = LevelIndicator()
    private var lastLevelTime = -Double.infinity
    private var lastLevelZone: Zone?
    private var lastPercent = -1
    private func pulse(_ time: Double, boundary: Bool = false) {
        guard currentSurface == .trackpad, haptics, hapticGate.pulse(at:time,boundary:boundary) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(boundary ? .levelChange : .alignment,
                                                        performanceTime:.now)
    }
    func previewLevel(_ zone: Zone) {
        let v = Double(getLevel(zone == .sound))
        guard (0...1).contains(v) else { HUD.shared.show(zone,"Уровень недоступен",nil,true); return }
        lastLevelZone = nil
        bezel.reset()
        indicator(zone,"\(zone.rawValue)   \(Int((v*100).rounded()))%",v,false)
    }
    let feedback = VolumeFeedback()
    @Published var clicks = load("clicks",true) { didSet { store("clicks", clicks) } }
    @Published var testing = false {
        didSet {
            cancel()
            message = nil
            if testing {
                let v = getLevel(true), b = getLevel(false)
                func format(_ x: Float) -> String { (0...1).contains(x) ? "\(Int((x*100).rounded()))%" : "—" }
                levels = "Яркость \(format(b))   ·   Звук \(format(v))"
            }
        }
    }
    @Published var levels = ""
    @Published var permission = PermissionFlow()
    @Published var permissionMessage: String?
    @Published var access = false
    @Published private(set) var cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var running = false
    @Published var location: CGPoint?
    @Published var active: Zone?
    @Published var message: String?
    var visible = false
    private var gesture = Gesture()
    private var seek: Seek?
    private var value = 0.0, lastWritten = -2.0
    private var problem: String?
    private var owner = GestureOwner()
    private var currentSurface: InputSurface = .trackpad
    private var refresh: Timer?

    init() { setGestureHold(hold.flags) }

    func connect() {
        let mask = refreshTouchDevices { token,kind,count,id,x,y,held in
            let time = ProcessInfo.processInfo.systemUptime
            // Freeze pointer and scroll immediately. Magic Mouse emits the first
            // scroll events before the main queue can accept the contact frame.
            if held && count >= 1 { Pointer.shared.capture() }
            DispatchQueue.main.async {
                let p = Touch(id:id,x:x,y:y)
                if let surface = InputSurface(rawValue:kind) {
                    Controller.shared.receive(token,surface,count,p,held,time)
                }
            }
        }
        updateDevices(mask)
        check()
        if refresh == nil {
            refresh = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.check()
            }
            refresh?.tolerance = 0.5
        }
    }
    func check() {
        let trusted = AXIsProcessTrusted()
        if access != trusted { access = trusted }
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        if cameraStatus != camera { cameraStatus = camera }
        if trusted && permissionMessage != nil { permissionMessage = nil }
        if permission.pending {
            updatePermission(trusted: trusted)
            return
        }
        Tray.shared.checkAccess()
        Clipboard.shared.check()
        Pointer.shared.ensureTap()
        updateDevices(refreshTouchDevices(nil))
        if owner.expire(at:ProcessInfo.processInfo.systemUptime) || (owner.token != nil && !gestureHoldActive()) { cancel() }
    }
    private func updateDevices(_ mask: UInt32) {
        if connectedSurfaces != mask { connectedSurfaces = mask }
        if running != (mask != 0) { running = mask != 0 }
        if owner.token != nil && !connected(currentSurface) { cancel() }
    }
    func cancel() {
        owner = GestureOwner()
        gesture = Gesture()
        inContact = false
        blocked = false
        targetApp = nil
        lockedDirection = nil
        motion = KeyMotion()
        location = nil
        active = nil
        seek = nil
        Pointer.shared.release()
    }
    func receive(_ token: UInt64, _ surface: InputSurface, _ count: Int32, _ p: Touch, _ held: Bool, _ time: TimeInterval) {
        guard !permission.pending else { Pointer.shared.release(); return }
        if ProcessInfo.processInfo.systemUptime-time > 0.45 {
            if owner.token == nil || owner.token == token { cancel() }
            return
        }
        if owner.expire(at:time) { cancel() }
        guard enabled, connected(surface), recording == nil, !recordingHold, !testing || surface == selectedSurface,
              surface != .magicMouse || mouseEnabled else {
            if owner.token == nil || owner.token == token { Pointer.shared.release() }
            return
        }
        guard owner.accept(token,count:count,held:held,time:time) else { return }
        if !held || count == 0 { cancel(); return }
        if !gestureHoldActive() { cancel(); return }
        let width = surface == .trackpad ? self.width : mouseWidth
        let gain = surface == .trackpad ? self.gain : mouseGain
        let front = NSWorkspace.shared.frontmostApplication
        if !inContact {
            inContact = true
            currentSurface = surface
            targetApp = front
            let id = front?.bundleIdentifier ?? ""
            current = testing ? selected : Profile.match(id)
            currentLayout = pads[current,surface]
            if !profiles[current].enabled {
                for direction in [false,true] where currentLayout.action(.seek,direction,current) == .standard {
                    currentLayout.set(.seek,direction,.off)
                }
            }
        }
        if front?.processIdentifier != targetApp?.processIdentifier ||
            (!testing && pads.ignores(front?.bundleIdentifier ?? "")) { blocked = true }
        if blocked { Pointer.shared.release(); return }
        gesture.process(p,count:Int(count),enabled:true,width:width,layout:currentLayout,profile:current,surface:surface)
        // Keep the trackpad locked for the whole hold+contact, even if a palm
        // briefly cancels zone recognition. Releasing here is what let scrolling leak.
        if held && count > 0 { Pointer.shared.capture() }
        else { Pointer.shared.release() }
        if visible && surface == selectedSurface {
            location = count == 1 ? CGPoint(x:p.x,y:p.y) : nil
            if active != gesture.zone { active = gesture.zone }
        }
        guard let zone = gesture.zone else { return }
        if gesture.began {
            problem = nil
            let positive = gesture.delta > 0
            let plus = currentLayout.action(zone,true,current)
            let minus = currentLayout.action(zone,false,current)
            if plus != .standard || minus != .standard { lockedDirection = positive }
        }
        let positive = gesture.delta > 0
        let direction = lockedDirection ?? positive
        let fastZoom = zone == .zoom && current.editor &&
            !currentLayout.isCustom(zone,true) && !currentLayout.isCustom(zone,false)
        let action = currentLayout.action(zone,fastZoom ? positive : direction,current)
        if action == .off {
            Pointer.shared.release()
            if testing { message = "Направление отключено" }
            return
        }
        if let lockedDirection, lockedDirection != positive && !fastZoom {
            if gesture.delta != 0 { motion.resetTravel() }
            return
        }
        if case .keys(let key) = action {
            guard motion.fire(gesture.delta,zone:zone,time:time,continuous:fastZoom,gain:gain) else { return }
            if !testing, let error = sendChord(key,to:targetApp) {
                show(zone,error,nil,true)
                blocked = true
                Pointer.shared.release()
                return
            }
            pulse(time)
            let title = currentLayout.isCustom(zone,direction) ? zone.position : zone.rawValue
            show(zone,"\(title)   \(key.label)",nil)
            return
        }
        if gesture.began {
            if zone == .seek { seek = Seek(profiles, preview:testing ? selected : nil) }
            else {
                lastLevelZone = nil
                levelTicks = LevelTicks(brightness:zone == .light)
                value = Double(getLevel(zone == .sound))
                if testing && !(0...1).contains(value) { value = 0.5 }
                lastWritten = value
                if !(0...1).contains(value) {
                    problem = zone == .sound ? "Выход без регулировки звука" : "Яркость этого дисплея недоступна"
                }
            }
        }
        if let problem { Pointer.shared.release(); show(zone,problem,nil,true); return }
        if zone == .seek, let seek {
            guard seek.options.enabled else {
                if testing { message = "В профиле выключена перемотка" }
                Pointer.shared.release()
                return
            }
            let interval = seek.options.seconds
            let n = seek.step(gesture.delta,time:time,gain:gain)
            if n == 0 { return }
            if !testing {
                seek.send(n,seconds:interval) { [weak self] err in self?.show(.seek,err,nil,true) }
            }
            if let error = seek.blocked { Pointer.shared.release(); show(.seek,error,nil,true); return }
            let keys = seek.target == .arrows
            pulse(time)
            let sum = seek.scrubber.total * (keys ? 1 : interval)
            let label = keys ? (seek.editor ? "кадр." : "шаг.") : "с"
            let title = keys ? (seek.editor ? seek.profile.title : "Перемотка") : seek.target.rawValue
            show(.seek,"\(title)   \(sum > 0 ? "+" : "")\(sum) \(label)",nil)
        } else if zone != .seek {
            value = max(zone == .light ? 0.01 : 0,min(1,value+gesture.delta*gain*1.25))
            guard abs(value-lastWritten) >= 0.004 || (value != lastWritten && (value == 1 || value <= 0.01)) else { return }
            if !testing && !setLevel(zone == .sound, Float(value)) {
                problem = "Регулировка недоступна"
                Pointer.shared.release()
                show(zone,problem!,nil,true)
                return
            }
            if zone == .sound && !testing && clicks {
                feedback.changed(to:value, at:time, began:gesture.began)
            }
            if let tick = levelTicks.change(from:lastWritten,to:value) {
                pulse(time,boundary:tick == .boundary)
            }
            lastWritten = value
            show(zone,"\(zone.rawValue)   \(Int((value*100).rounded()))%",value)
        }
    }
    private func show(_ zone: Zone,_ text: String,_ level: Double?,_ warning: Bool = false) {
        if visible && message != text { message = text }
        if !testing { indicator(zone,text,level,warning) }
    }
    private func indicator(_ zone:Zone, _ text:String, _ level:Double?, _ warning:Bool) {
        guard overlay != .off || warning else { return }
        if overlay == .system, let level, !warning {
            let time = ProcessInfo.processInfo.systemUptime
            let percent = Int((level*100).rounded())
            if lastLevelZone == zone && percent == lastPercent && time-lastLevelTime < 0.3 { return }
            lastLevelTime = time
            lastPercent = percent
            lastLevelZone = zone
            bezel.show(zone,text,level)
            return
        }
        bezel.cancelCheck()
        HUD.shared.show(zone,text,level,warning)
    }
}
