import AppKit
import Foundation
var tests = 0
func expect(_ result: Bool, _ why: String) {
    if !result { fatalError(why) }
    tests += 1
}
func gesture(_ x: Double,_ y: Double,_ endX: Double,_ endY: Double, count: Int=1, on: Bool=true, id: Int32=1) -> Gesture {
    var g = Gesture()
    g.process(Touch(id:1,x:x,y:y),count:1,enabled:on,width:0.18)
    g.process(Touch(id:id,x:endX,y:endY),count:count,enabled:on,width:0.18)
    return g
}
let cases: [(Double,Double,Double,Double,Zone?,Bool)] = [
    (0.95,0.3,0.95,0.7,.sound,true), (0.86,0.7,0.86,0.3,.sound,false),
    (0.04,0.3,0.04,0.7,.light,true), (0.13,0.7,0.13,0.3,.light,false),
    (0.25,0.09,0.75,0.09,.seek,true), (0.8,0.08,0.4,0.08,.seek,false),
    (0.025,0.06,0.4,0.06,.seek,true), (0.96,0.04,0.5,0.04,.seek,false),
    (0.025,0.06,0.025,0.4,.light,true), (0.96,0.04,0.96,0.4,.sound,true),
    (0.5,0.4,0.98,0.4,nil,false), (0.97,0.5,0.65,0.5,nil,false),
    (0.4,0.05,0.4,0.5,nil,false), (0.89,0.1,0.89,0.11,nil,false)
]
for (x,y,x2,y2,z,up) in cases {
    let g = gesture(x,y,x2,y2)
    expect(g.zone == z && (g.delta>0) == up,"Wrong zone or direction \(x),\(y)")
}
expect(!gesture(0.1,0.3,0.1,0.6,count:2).capturing,"two fingers")
expect(!gesture(0.1,0.3,0.1,0.6,on:false).capturing,"command missing")
expect(!gesture(0.1,0.3,0.1,0.6,id:2).capturing,"different finger")
var g = gesture(0.97,0.4,0.97,0.5)
g.process(Touch(id:1,x:0.6,y:0.1),count:1,enabled:true,width:0.18)
expect(g.zone == .sound && !g.began && g.delta<0,"axis lock")
g.process(nil,count:0,enabled:true,width:0.18)
expect(g.zone == nil && !g.capturing,"lift")
var s = Steps()
expect(s.consume(0.025,density:10) == 0,"dead zone")
expect(s.consume(0.08,density:10) == 1,"fraction accumulation")
expect(s.consume(-0.21,density:10) == -2 && s.total == -1,"reverse")
for id in ["com.adobe.PremierePro","com.blackmagic-design.DaVinciResolve","com.blackmagic-design.DaVinciResolveAppStore","com.apple.Safari","com.google.Chrome","org.mozilla.firefox"] {
    expect(Route.resolve(.auto,id) == .arrows,id)
}
expect(Route.resolve(.system,"com.google.Chrome") == .system,"manual")
expect(Route.resolve(.auto,"com.apple.finder") == .system,"unrelated app")
expect(Route.resolve(.auto,"org.videolan.vlc") == .vlc,"VLC")
expect(Route.resolve(.auto,"com.apple.Music") == .music,"Music")
expect(Route.resolve(.auto,"com.spotify.client") == .spotify,"Spotify")
var gate = FeedbackGate()
expect(gate.shouldPlay(0.7,at:1,began:true),"first change")
expect(!gate.shouldPlay(0.75,at:1.04,began:false),"too soon")
expect(!gate.shouldPlay(0.701,at:1.2,began:false),"ignore jitter")
expect(gate.shouldPlay(0.8,at:1.25,began:false),"volume up")
expect(gate.shouldPlay(0.6,at:1.4,began:false),"volume down")
expect(!gate.shouldPlay(0,at:1.6,began:false),"silent at zero")
expect(gate.shouldPlay(0.1,at:1.7,began:false),"restore from zero")
expect(gate.shouldPlay(0.11,at:1.72,began:true),"new gesture")
for (id,kind) in [("com.adobe.PremierePro.27",Profile.premiere), ("com.blackmagic-design.DaVinciResolveAppStore",.resolve), ("com.google.Chrome",.browser), ("com.apple.Safari",.browser), ("org.videolan.vlc",.player), ("com.apple.Music",.player), ("ru.yandex.desktop.music",.player), ("com.apple.finder",.general)] {
    expect(Profile.match(id)==kind,id)
}
var profiles = Profiles.restore(nil,route:.spotify,seconds:10)
expect(profiles[.browser].route == .spotify && profiles[.player].seconds == 10,"migration")
profiles[.resolve].speed = 1.8
profiles[.premiere].adaptive = false
profiles[.browser].enabled = false
profiles[.general].seconds = 2
expect(profiles[.resolve].speed == 1.8 && profiles[.premiere].speed == 1.0,"isolated profiles")
expect(profiles[.resolve].adaptive && !profiles[.premiere].adaptive,"isolated acceleration")
expect(profiles[.player].seconds == 2 && profiles[.browser].seconds == 10,"inheritance")
let saved = try! JSONEncoder().encode(profiles)
let restored = Profiles.restore(saved,route:.auto,seconds:5)
expect(!restored[.browser].enabled && restored[.resolve] == profiles[.resolve],"persist")
profiles.reset(.resolve)
expect(!profiles.custom(.resolve) && profiles[.resolve] == profiles.base,"reset")
func motion(_ duration: Double, _ adaptive: Bool, hz: Double=120, editor: Bool=true, direction: Double=1) -> Scrubber {
    var scrub = Scrubber()
    let count = Int(duration*hz)
    for i in 0...count {
        let n = scrub.step(i == 0 ? 0 : direction*0.5/Double(count),at:Double(i)/hz,editor:editor,arrows:true,adaptive:adaptive,speed:1)
        if duration == 3 && abs(n)>1 { fatalError("skipped frame") }
    }
    return scrub
}
let precise = motion(3,true), rapid = motion(0.2,true)
expect(precise.total >= 18 && precise.total <= 19,"slow movement")
expect(rapid.total > 3*precise.total,"velocity gain")
expect(abs(rapid.total-motion(0.2,true,hz:60).total)<=3,"independent of sample rate")
expect(motion(0.2,true,direction:-1).total == -rapid.total,"symmetry")
expect(motion(0.2,true,editor:false).total > motion(3,true,editor:false).total,"browser speed")
expect(abs(motion(0.2,false).total-motion(3,false).total)<=1,"fixed mode")
var reversed = rapid
let n = reversed.step(-0.027,at:0.21,editor:true,arrows:true,adaptive:true,speed:1)
expect(n == -1 && reversed.multiplier == 1,"precise reverse")
var paused = rapid
_ = paused.step(0.04,at:0.64,editor:true,arrows:true,adaptive:true,speed:1)
expect(paused.multiplier == 1,"pause")
var pulses = HapticGate()
expect(pulses.pulse(at:0,boundary:false) && !pulses.pulse(at:0.03,boundary:false),"rate limit")
expect(pulses.pulse(at:0.06,boundary:true) && pulses.pulse(at:0.15,boundary:false),"limit feedback")
for brightness in [false,true] {
    var ticks = LevelTicks(brightness:brightness)
    let low = brightness ? 0.01 : 0.0
    expect(ticks.change(from:0.4,to:0.4) == nil,"no change")
    expect(ticks.change(from:0.4,to:0.41) == .step,"initial movement")
    expect(ticks.change(from:0.41,to:0.42) == nil,"minor movement")
    expect(ticks.change(from:0.42,to:0.445) == .step,"accumulated increase")
    expect(ticks.change(from:0.445,to:0.44) == nil,"small reversal")
    expect(ticks.change(from:0.44,to:0.40) == .step,"decrease")
    expect(ticks.change(from:0.40,to:low) == .boundary,"minimum")
    expect(ticks.change(from:low,to:low) == nil,"held minimum")
    expect(ticks.change(from:low,to:0.55) == .step,"resume midrange")
    expect(ticks.change(from:0.55,to:1) == .boundary,"maximum")
    expect(ticks.change(from:1,to:1) == nil,"held maximum")
    var gate = HapticGate()
    var sweep = LevelTicks(brightness:brightness)
    var times = [Double]()
    for i in 1...96 {
        let v = 0.02 + Double(i)/100
        let now = Double(i)/120
        if let tick = sweep.change(from:v-0.01,to:v),
           gate.pulse(at:now,boundary:tick == .boundary) { times.append(now) }
    }
    expect((6...10).contains(times.count),"rapid sweep")
    expect(zip(times,times.dropFirst()).allSatisfy{ $1-$0 >= 0.085 },"same pulse limit as seek")
}
func swipe(_ profile:Profile,_ x:Double,_ y:Double,_ dx:Double,_ dy:Double,_ layout:PadLayout=PadLayout())->Zone? {
    var g = Gesture()
    for n in 0...5 {
        let scale = Double(n)/5
        g.process(Touch(id:1,x:x+dx*scale,y:y+dy*scale),count:1,enabled:true,width:0.18,layout:layout,profile:profile)
    }
    return g.zone
}
for p in [Profile.premiere,.resolve] {
    expect(swipe(p,0.5,0.93,0.12,0) == .zoom,"top")
    expect(swipe(p,0.05,0.93,0.16,0) == .zoom,"top left zoom")
    expect(swipe(p,0.05,0.93,0,-0.16) == .light,"top left brightness")
    expect(swipe(p,0.28,0.5,0,0.2) == .undo,"undo")
    expect(swipe(p,0.50,0.5,0,0.2) == .cut,"blade")
    expect(swipe(p,0.73,0.5,0,0.2) == .marker,"marker")
    expect(swipe(p,0.48,0.5,0.2,0) == nil,"no horizontal blade")
    expect(Zone.marker.standard(false,p) == .off,"no down command")
    expect(Zone.marker.standard(true,p) == .keys(Chord(46,"M")),"M marker")
}
expect(Zone.cut.standard(true,.resolve) == .keys(Chord(11,"⌘B",Chord.cmd)),"resolve split")
expect(Zone.cut.standard(true,.premiere) == .keys(Chord(40,"⌘K",Chord.cmd)),"premiere split")
for p in [Profile.general,.browser,.player] {
    expect(swipe(p,0.5,0.95,0.2,0) == nil,"no top outside editors")
    expect(swipe(p,0.5,0.5,0,0.2) == nil,"no edits outside editors")
}
var map = PadSettings()
map[.browser].set(.cut,true,.keys(Chord(49,"Space")))
map[.browser].resize(.light,0.27)
map[.browser].resize(.undo,0.23)
map.excluded["com.apple.finder"] = "Finder"
let prefs = PadSettings.restore(try! JSONEncoder().encode(map))
expect(prefs.ignores("com.apple.Finder") && !prefs.ignores("com.apple.Music"),"app exclusions")
expect(prefs[.browser].action(.cut,true,.browser) == .keys(Chord(49,"Space")),"key storage")
expect(prefs[.general].action(.cut,true,.general) == .off,"key isolation")
expect(swipe(.browser,0.50,0.5,0,0.2,prefs[.browser]) == .cut,"custom middle")
expect(swipe(.browser,0.22,0.5,0,0.2,prefs[.browser]) == .light,"custom width")
var motionGate = KeyMotion()
expect(!motionGate.fire(0.06,zone:.cut,time:0,continuous:false,gain:2),"small move")
expect(motionGate.fire(0.07,zone:.cut,time:0.1,continuous:false,gain:2),"deliberate cut")
expect(!motionGate.fire(0.22,zone:.cut,time:0.3,continuous:false,gain:2),"never repeat")
var zoomGate = KeyMotion()
expect(zoomGate.fire(-0.06,zone:.zoom,time:0,continuous:true,gain:1),"zoom out")
expect(zoomGate.fire(0.06,zone:.zoom,time:0.1,continuous:true,gain:1),"zoom reversal")
let tray = TrayRules(pinned:["keep"],owner:"edge")
expect(!tray.managed("com.apple.controlcenter"),"control center preserved")
expect(!tray.managed("com.Apple.system"),"system preserved")
expect(!tray.managed("edge"),"own arrow preserved")
expect(!tray.managed(""),"unidentified")
expect(tray.hidden(["edge","hide","keep","com.apple.UI"]) == ["hide"],"pin policy")
expect(tray.visible(["keep","other","hide"],hiding:["keep","hide"]) == ["edge","keep","other"],"unseen apps visible")
expect(tray.visible([],hiding:[]) == ["edge"],"owner always included")
for i in 0..<32 {
    expect(TrayRules.canFold(enabled:i&1 != 0,trusted:i&2 != 0,installed:i&4 != 0,
                            expanded:i&8 == 0,count:i&16) == (i == 31),"tray state")
}
for n in [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,23,24,25,48,125] {
    let layout = TrayLayout(count:n)
    expect((0..<layout.rows).flatMap { Array(layout.range($0)) } == Array(0..<n),"layout covers each app once")
    expect(layout.visibleRows <= 4 && (layout.visibleRows > 0) == (n > 0),"scroll threshold")
    expect(layout.width >= CGFloat(layout.columns)*52+24 && layout.width <= 336,"popup width")
    expect(layout.range(layout.rows).isEmpty,"stale grid row after pin")
}
for (number,word) in [(0,"значков"),(1,"значок"),(2,"значка"),(11,"значков"),(14,"значков"),(21,"значок"),(22,"значка"),(111,"значков")] {
    expect(TrayLayout(count:number).label == "\(number) " + word,"Russian count")
}
var hold = PasteHold()
expect(hold.press(0,commandOnly:false,repeated:false) == .pass,"modified paste passes")
expect(hold.press(0,commandOnly:true,repeated:true) == .pass,"unowned repeated key")
expect(hold.press(0,commandOnly:true,repeated:false) == .swallow,"wait for V")
expect(hold.fire(0.1) == .pass,"not yet")
expect(hold.release(0.22) == .paste,"short tap")
expect(hold.release(0.23) == .pass,"no extra paste")
expect(hold.press(1,commandOnly:true,repeated:false) == .swallow,"start long")
expect(hold.fire(1.38) == .show,"hold opens")
expect(hold.press(1.45,commandOnly:true,repeated:true) == .swallow,"no repeats")
expect(hold.fire(1.5) == .pass && hold.release(1.6) == .swallow,"no paste on release")
_ = hold.press(2,commandOnly:true,repeated:false)
expect(hold.release(2.5) == .show,"timer delayed")
_ = hold.press(3,commandOnly:true,repeated:false)
hold.cancel()
expect(hold.release(3.1) == .pass,"cancel")
// Verify both sides of each delay offered in settings, including a late timer.
for milliseconds in stride(from: 220, through: 800, by: 20) {
    var press = PasteHold()
    press.delay = Double(milliseconds) / 1000
    _ = press.press(0, commandOnly:true, repeated:false)
    expect(press.release(press.delay - 0.001) == .paste, "tap just before threshold")
    _ = press.press(0, commandOnly:true, repeated:false)
    expect(press.fire(press.delay) == .show && press.release(press.delay + 0.2) == .swallow,
           "hold opens exactly once at threshold")
    _ = press.press(0, commandOnly:true, repeated:false)
    expect(press.release(press.delay) == .show && press.fire(press.delay + 0.01) == .pass,
           "release at threshold wins over late timer")
}

var clips = ClipHistory()
for item in ["а","б","а","в"] { clips.add(.text(item),limit:2) }
expect(clips.records.map(\.content) == [.text("в"),.text("а")],"dedup and cap")
clips.add(.text("   "),limit:2)
expect(clips.records.count == 2 && clips.records.first?.content == .text("в"),"empty copies ignored")
expect(ClipPayload.text("СтрОка").matches("строка"),"case insensitive")
expect(!ClipHistory.canRead(["org.nspasteboard.ConcealedType"],owner:""),"concealed")
expect(!ClipHistory.canRead(["org.nspasteboard.TransientType"],owner:""),"transient")
expect(!ClipHistory.canRead(["public.utf8-plain-text"],owner:"com.agilebits.onepassword7"),"password manager")
expect(ClipHistory.canRead(["public.utf8-plain-text"],owner:"com.apple.TextEdit"),"text allowed")
clips.remove(clips.records[0].id)
expect(clips.records.count == 1,"delete")
clips.add(.text(String(repeating:"0",count:530000)),limit:5)
expect(clips.records.count == 1,"oversized text")
clips.trim(0)
expect(clips.records.isEmpty,"clear")
for n in 1...4 { clips.add(.image(Data(repeating:UInt8(n),count:9*1024*1024),"public.png"),limit:40) }
expect(clips.records.count == 3,"byte budget")
final class MockPasteboard: ClipboardStore {
    var types: [NSPasteboard.PasteboardType]?
    var value: ClipPayload?
    func put(_ item:ClipPayload) -> Bool {
        value = item
        switch item {
        case .files: types = [.fileURL]
        case .image(_,let name): types = [.init(name)]
        case .text: types = [.string]
        }
        return true
    }
    func files() -> [URL]? { if case .files(let urls) = value { return urls }; return nil }
    func string(forType type:NSPasteboard.PasteboardType) -> String? { if case .text(let text) = value { return text }; return nil }
    func data(forType type:NSPasteboard.PasteboardType) -> Data? { if case .image(let data,_) = value { return data }; return nil }
}
let privateBoard = MockPasteboard()
let sampleClips: [ClipPayload] = [.text("EdgePad · тест 🧪\nстрока 2"),.files([URL(fileURLWithPath:"/tmp/EdgePad-a.txt"),URL(fileURLWithPath:"/tmp/EdgePad-b.txt")]),.image(Data([0,1,2,3]),"public.png")]
for payload in sampleClips {
    expect(PasteboardIO.write(payload,to:privateBoard),"write private clipboard")
    expect(PasteboardIO.read(privateBoard,owner:"test") == payload,"clipboard roundtrip")
}
_ = privateBoard.put(.text("sensitive test"))
privateBoard.types?.append(.init("org.nspasteboard.ConcealedType"))
expect(PasteboardIO.read(privateBoard,owner:"test") == nil,"skip private clipboard")
if ProcessInfo.processInfo.environment["EDGEPAD_PASTEBOARD_TEST"] == "1" {
    let scratch = NSPasteboard.withUniqueName()
    for payload in sampleClips {
        expect(scratch.put(payload),"write isolated pasteboard")
        expect(PasteboardIO.read(scratch,owner:"test") == payload,"isolated pasteboard roundtrip")
    }
    scratch.releaseGlobally()
}
// Contour-derived aperture must survive a change in posture or framing.
func outline(_ scale: Double, _ angle: Double) -> [CGPoint] {
    var points = [CGPoint]()
    for i in 0..<8 {
        let t = Double(i)*Double.pi/4
        let x = cos(t)*20*scale, y = sin(t)*5*scale
        points.append(CGPoint(x:240+cos(angle)*x-sin(angle)*y, y:410+cos(angle)*y+sin(angle)*x))
    }
    return points
}
let baseAperture = Eyelid.aperture(outline(1,0))!
expect((0.16...0.2).contains(baseAperture),"valid eye contour")
for angle in [-0.5,-0.22,0,0.27,0.4] {
    for size in [0.6,1.0,1.8] {
        let value = Eyelid.aperture(outline(size,angle))!
        expect(abs(value-baseAperture) < 1e-8,"tilt and size invariant")
    }
}
expect(Eyelid.aperture(outline(0.1,0)) == nil,"require enough pixels")
expect(Eyelid.aperture([]) == nil,"empty contour")
expect(Eyelid.aperture(Array(repeating:CGPoint(x:CGFloat.nan,y:1),count:4)) == nil,"invalid coordinates")

struct EyeStream {
    var detector = BlinkDetector()
    var time: Double = 0
    var dt: Double = 1.0/30
    var left: Double = 0.18
    var right: Double = 0.21
    mutating func frames(_ n: Int, _ l: Double = 1, _ r: Double = 1, _ ci: Bool? = nil) {
        for _ in 0..<n {
            detector.observe(.init(left:l*left,right:r*right),bilateralClosure:ci,at:time)
            time += dt
        }
    }
    mutating func dropout(_ n: Int) {
        for _ in 0..<n {
            detector.missing(at:time)
            time += dt
        }
    }
}

for fps in [10.0,15,24,30,60] {
    for aperture in [0.065,0.12,0.19,0.29] {
        var feed = EyeStream(dt:1/fps,left:aperture,right:aperture*1.35)
        feed.frames(Int(fps))
        expect(feed.detector.phase == .ready,"individual baseline")
        var quick = feed
        quick.frames(1,0.26,0.34)
        quick.frames(4)
        expect(quick.detector.phase == .complete,"short bilateral blink")
        var slow = feed
        slow.frames(Int(fps*0.75),0.66,0.63)
        expect(slow.detector.phase == .closed,"wait for eyes to reopen")
        slow.frames(4)
        expect(slow.detector.phase == .complete,"deliberate blink")
        var partial = feed
        partial.frames(1,0.85,0.81,true)
        partial.frames(5)
        expect(partial.detector.phase == .complete,"CI corroborates weak contour")
        var noise = feed
        noise.frames(1,0.67,0.61,false)
        noise.frames(10)
        expect(noise.detector.phase == .ready,"isolated jitter")
        var wink = feed
        wink.frames(3,0.12,1)
        wink.frames(6)
        expect(wink.detector.phase == .ready,"one eye is insufficient")
        var prolonged = feed
        prolonged.frames(Int(fps*2),0.08,0.12,true)
        prolonged.frames(Int(fps))
        expect(prolonged.detector.phase == .ready,"long closure expires")
        var motion = feed
        motion.frames(30,0.93,0.91)
        motion.frames(10,1.1,1.08)
        expect(motion.detector.phase == .ready,"small changes are not a blink")
        var gap = feed
        gap.frames(2,0.55,0.58)
        gap.dropout(Int(fps/2))
        gap.frames(Int(fps))
        expect(gap.detector.phase == .ready,"loss of tracking cancels closure")
    }
}
var missed = EyeStream()
missed.frames(18)
missed.frames(1,0.25,0.32)
missed.dropout(2)
missed.frames(3)
expect(missed.detector.phase == .complete,"short landmark gap during blink")
missed.detector.reset()
expect(missed.detector.phase == .acquiring,"reset before next session")
missed.frames(20,0.07,0.08,true)
expect(missed.detector.phase == .acquiring,"closed eyes are not a usable baseline")
missed.frames(12)
missed.frames(4,0.32,0.31)
missed.time -= 0.5
missed.frames(1)
expect(missed.detector.phase == .acquiring,"nonmonotonic timestamp")
missed.frames(16)
missed.frames(1,.nan,0.8)
expect(missed.detector.phase == .acquiring,"unexpected NaN")
for signal in [true, false, nil] as [Bool?] {
    var gap = EyeStream()
    gap.frames(15)
    gap.detector.withoutContours(bilateralClosure:signal,at:gap.time)
    gap.time += gap.dt
    gap.frames(4)
    expect((gap.detector.phase == .complete) == (signal == true), "need positive second detector with missing contours")
}
// Exercise full motion sampled at arbitrary phases between frame boundaries.
for samplesPerSecond in [15.0,24,30,60] {
    for subframe in 0..<12 {
        var feed = EyeStream(dt:1/samplesPerSecond)
        feed.frames(60)
        let offset = Double(subframe)/12 * feed.dt
        for index in 0..<Int(samplesPerSecond*0.5) {
            let time = Double(index)*feed.dt + offset
            let amount = max(0,1-abs(time-0.16)/0.11)
            feed.frames(1,1-0.85*amount,1-0.80*amount)
        }
        expect(feed.detector.phase == .complete,"220 ms blink, arbitrary phase")
    }
}
var frozen = EyeStream()
frozen.frames(120)
expect(frozen.detector.phase == .ready,"static face")
frozen.frames(5,0.2,0.2)
frozen.dropout(12)
frozen.frames(15)
expect(frozen.detector.phase == .ready,"reacquire without completing a stale blink")
var fallback = BlinkDetector()
for n in 0..<18 { fallback.classified(closed:false,at:Double(n)/30) }
expect(fallback.phase == .ready,"no false closure on open eyes")
for n in 18...20 { fallback.classified(closed:true,at:Double(n)/30) }
expect(fallback.phase == .closed,"fallback awaits reopening")
for n in 21...24 { fallback.classified(closed:false,at:Double(n)/30) }
expect(fallback.phase == .complete,"bilateral classification recovers")
fallback.reset()
for n in 0..<18 { fallback.classified(closed:true,at:Double(n)/30) }
expect(fallback.phase == .acquiring,"fallback requires open eyes first")

// Face profiles are fabricated orthogonal vectors. Nothing is read from the keychain.
func profile(_ position:Int, _ rev:UInt64=1) -> FaceProfile {
    var values = [Float](repeating:0,count:128)
    values[position] = 2
    return FaceProfile(revision:rev,values:values)!
}
let enrolled = profile(0)
let stranger = profile(1)
expect(FaceProfile(data:enrolled.data) == enrolled,"template roundtrip")
expect(FaceProfile(data:Data()) == nil,"empty template")
expect(FaceProfile(data:enrolled.data.dropLast()) == nil,"truncated template")
expect(FaceProfile(revision:1,values:Array(repeating:0,count:128)) == nil,"zero embedding")
expect(FaceProfile(revision:1,values:Array(repeating:Float.nan,count:128)) == nil,"invalid embedding")
expect(!enrolled.resembles(stranger),"wrong face vector")
expect(!enrolled.resembles(profile(0,2)),"different revision")
expect(FaceProfile.combine([enrolled,enrolled,stranger]) == nil,"mixed registration")
expect(FaceProfile.combine([enrolled,enrolled]) == nil,"incomplete registration")

for first in [true,false] {
    for direction in FaceSequence.Direction.allCases {
        for swapped in [true,false] {
            var sequence = FaceSequence(reference:enrolled,direction:direction,blinkFirst:first)
            let sign:Double = direction == .left ? 1 : -1
            var time = 0.0
            func frames(_ n:Int, _ yaw:Double=0, _ blinked:Bool=false, _ sample:FaceProfile?=enrolled) {
                for _ in 0..<n {
                    time += 0.05
                    sequence.observe(yaw:yaw,at:time,blinked:blinked,sample:{sample})
                }
            }
            frames(10,0,false,nil)
            expect(sequence.samples.isEmpty,"no features means no progress")
            frames(22)
            expect(sequence.phase == (first ? .blink : .turn(direction)),"still photo cannot pass")
            if first { frames(1,0,true) }
            frames(8,-sign*0.39)
            expect(sequence.phase == .turn(direction),"wrong direction")
            frames(1,sign*0.39)
            frames(1)
            expect(sequence.phase == .turn(direction),"head jitter")
            frames(4,sign*0.39)
            expect(sequence.phase == .recenter,"require return to center")
            frames(2)
            if !first {
                expect(sequence.phase == .blink,"await bilateral blink")
                frames(1,0,true)
            }
            expect(sequence.phase == .finish,"recheck user after challenge")
            frames(6,0,false,swapped ? stranger : enrolled)
            expect(sequence.phase == (swapped ? .rejected : .complete),"final comparison")
            sequence.interrupt()
            expect(sequence.phase == .start && sequence.samples.isEmpty,"interrupt clears samples")
            frames(8)
            time += 0.55
            frames(1)
            expect(sequence.phase == .start && sequence.samples.isEmpty,"tracking gap resets attempt")
        }
    }
}
var unauthorized = FaceSequence(reference:enrolled)
unauthorized.observe(yaw:0,at:1,blinked:true,sample:{stranger})
expect(unauthorized.phase == .rejected,"unauthorized at start")
unauthorized.interrupt()
unauthorized.observe(yaw:0,at:3,blinked:true,sample:{stranger})
expect(unauthorized.phase == .rejected,"interruption does not erase enrolled reference")
// Delayed app/window activation after LocalAuthentication and camera consent.
do {
    let current = UUID()
    let stale = UUID()
    var request = CameraHandoff(id: current, now: 10)
    expect(request.update(id: stale, now: 10, focused: true) == .idle, "old callback ignored")
    expect(request.update(id: current, now: 10, focused: false) == .wait, "system sheet still active")
    expect(request.update(id: current, now: 11.6, focused: false) == .wait, "survive old 1.5 s cutoff")
    expect(request.update(id: current, now: 12.5, focused: true) == .start, "late window activation")
    expect(request.update(id: current, now: 12.6, focused: true) == .idle, "single camera start")
    var delayed = CameraHandoff(id: current, now: 10)
    expect(delayed.update(id: current, now: 13.1, focused: false) == .resume, "show Continue")
    expect(delayed.update(id: current, now: 17, focused: true) == .resume, "no surprise capture")
    expect(delayed.update(id: current, now: 18, focused: false, clicked: true) == .wait, "click before focus")
    expect(delayed.update(id: current, now: 18.2, focused: true) == .start, "manual return")
    expect(delayed.update(id: current, now: 18.3, focused: true, clicked: true) == .idle, "no double start")
    var immediate = CameraHandoff(id: current, now: 0)
    expect(immediate.update(id: current, now: 0, focused: true) == .start, "normal foreground")
    var absent = CameraHandoff(id: current, now: 0)
    expect(absent.update(id: current, now: 44, focused: false, clicked: true) == .wait, "still hidden")
    expect(absent.update(id: current, now: 45, focused: true, clicked: true) == .expired, "no extension")
    expect(absent.update(id: current, now: 46, focused: true, clicked: true) == .idle, "final expiry")
    var replacement = CameraHandoff(id: current, now: 0)
    expect(replacement.update(id: stale, now: 65, focused: true) == .idle, "old timeout ignored")
    expect(replacement.update(id: current, now: 4, focused: true, clicked: true) == .start, "continue immediately")
}
expect(ClipboardPoll.interval == 0.22, "clipboard history keeps the documented 220 ms sample window")
expect(ClipboardPoll.tolerance == 0.035, "clipboard poll tolerance stays tight enough for rapid copies")
print("\(tests) checks passed. Half-width timeline motion: \(precise.total) slow, \(rapid.total) fast.")

let trackingReference = FaceProfile(revision: FaceProfile.adaRevision, values: Array(repeating: 1, count: 512))!
var acquisition = FaceSequence(unlock: trackingReference)!
func trackingSample(_ time: Double) {
    acquisition.observe(yaw: 0, at: time, blinked: false) { trackingReference }
}
trackingSample(0)
trackingSample(0.16)
expect(acquisition.restartTracking() && acquisition.samples.isEmpty, "discard interrupted evidence")
for t in [0.32, 0.48, 0.64] { trackingSample(t) }
expect(acquisition.phase != .complete && acquisition.samples.count == 3, "require four fresh frames")
expect(!acquisition.restartTracking(), "bounded recovery")
trackingSample(0.8)
expect(acquisition.phase == .complete, "fresh sequence completes")
