import Foundation

@main
struct InputSurfaceChecks {
    static func main() throws {
        func expect(_ condition: @autoclosure () -> Bool, _ why: String) {
            precondition(condition(), why)
        }
        // Old trackpad preferences decode into their original keys, not mouse keys.
        var old = PadSettings()
        old[.resolve].resize(.light,0.27)
        old[.resolve].set(.sound,true,.off)
        var settings = PadSettings.restore(try JSONEncoder().encode(old))
        expect(settings[.resolve,.trackpad].size(.light,0.18) == 0.27,"legacy width")
        expect(settings[.resolve,.trackpad].action(.sound,true,.resolve) == .off,"legacy action")
        expect(settings[.resolve,.magicMouse].size(.light,0.22) == 0.22,"separate defaults")
        expect(settings[.resolve,.magicMouse].action(.sound,true,.resolve) == .standard,"mouse defaults")
        settings[.resolve,.magicMouse].resize(.light,0.15)
        settings[.resolve,.magicMouse].set(.sound,true,.keys(Chord(2,"D")))
        let saved = PadSettings.restore(try JSONEncoder().encode(settings))
        expect(saved[.resolve,.magicMouse].size(.light,0.22) == 0.15,"mouse persistence")
        expect(saved[.resolve,.magicMouse].action(.sound,true,.resolve) == .keys(Chord(2,"D")),"mouse chord")
        expect(saved[.resolve,.trackpad].size(.light,0.18) == 0.27,"preserved trackpad")
        expect(saved[.browser,.magicMouse].action(.sound,true,.browser) == .standard,"profile isolation")

        var owner = GestureOwner()
        expect(!owner.accept(2,count:0,held:false,time:0),"ignore idle stream")
        expect(owner.accept(1,count:1,held:true,time:1),"first device owns gesture")
        expect(!owner.accept(2,count:1,held:true,time:1.05),"reject overlapping device")
        expect(!owner.accept(2,count:0,held:false,time:1.06),"foreign lift cannot cancel")
        expect(owner.accept(1,count:1,held:true,time:1.1),"owner continues")
        expect(!owner.expire(at:1.3),"active device retained")
        expect(owner.expire(at:1.6),"expired device reset")
        expect(owner.accept(2,count:1,held:true,time:1.61),"other device takes ownership")
        expect(owner.accept(2,count:0,held:false,time:1.62),"owner lift delivered")

        func swipe(_ surface: InputSurface,_ x:Double,_ y:Double,_ x2:Double,_ y2:Double,_ profile:Profile = .general) -> Zone? {
            var g = Gesture()
            g.process(Touch(id:1,x:x,y:y),count:1,enabled:true,width:0.22,profile:profile,surface:surface)
            g.process(Touch(id:1,x:x2,y:y2),count:1,enabled:true,width:0.22,profile:profile,surface:surface)
            return g.zone
        }
        for surface in InputSurface.allCases {
            expect(swipe(surface,0.95,0.4,0.95,0.64) == .sound,"volume")
            expect(swipe(surface,0.07,0.4,0.07,0.64) == .light,"brightness")
            expect(swipe(surface,0.35,0.08,0.7,0.08) == .seek,"seek")
            expect(swipe(surface,0.35,0.9,0.7,0.9,.resolve) == .zoom,"zoom")
            expect(swipe(surface,0.5,0.5,0.7,0.5) == nil,"ordinary center movement")
        }
        // The tall mouse surface changes the directional dead-zone geometry.
        expect(swipe(.trackpad,0.1,0.1,0.2,0.18) == .seek,"trackpad diagonal")
        expect(swipe(.magicMouse,0.1,0.1,0.2,0.18) == .light,"mouse diagonal")
        expect(InputSurface.magicMouse.mask == 2 && InputSurface.trackpad.mask == 1,"native mask ABI")
        expect(GestureHold.restore(nil) == .standard && GestureHold.restore(0).isStandard,"default hold")
        expect(GestureHold.standard.matches(GestureHold.command) && !GestureHold.standard.matches(GestureHold.command|GestureHold.option),"exact command")
        var holdCapture = HoldCapture()
        for first in [GestureHold.control, GestureHold.option] {
            expect(holdCapture.update(first) == nil, "wait for release")
            expect(holdCapture.update(GestureHold.control | GestureHold.option) == nil, "joined chord")
            expect(holdCapture.update(first) == nil, "partial release")
            expect(holdCapture.update(0)?.label == "⌃⌥", "preserve both modifiers")
        }
        _ = holdCapture.update(GestureHold.command)
        holdCapture.reject()
        expect(holdCapture.update(0) == nil, "invalid shortcut must not overwrite hold")
        _ = holdCapture.update(GestureHold.shift)
        expect(holdCapture.update(0)?.label == "⇧", "retry after rejection")
        let custom = GestureHold(GestureHold.control|GestureHold.option|1)
        expect(custom.label == "⌃⌥" && custom.matches(GestureHold.control|GestureHold.option),"custom hold")
        expect(!custom.matches(GestureHold.control) && !custom.matches(GestureHold.control|GestureHold.option|GestureHold.shift),"hold mismatch")
        expect(GestureHold(GestureHold.function|GestureHold.command).label == "fn ⌘","function label")
        // The pointer lease locks before movement and releases on cancellation or lost frames.
        var capture = PointerCaptureLease()
        expect(!capture.isActive(at:1),"idle pointer")
        expect(capture.renew(at:1),"anchor on first accepted frame")
        expect(capture.isActive(at:1.10),"continuous lock")
        expect(!capture.renew(at:1.10),"keep original anchor on next frame")
        expect(capture.isActive(at:1.25),"renewed watchdog")
        expect(!capture.isActive(at:1.31),"no stuck cursor after missing touch frames")
        expect(capture.renew(at:2),"new anchor after timeout")
        capture.release()
        expect(!capture.isActive(at:2.01),"immediate release")
        expect(capture.renew(at:2.02),"new anchor after release")
        expect(!capture.isActive(at:2.23),"previous lease expired")
        expect(capture.renew(at:2.40),"late processing still starts a fresh lease")
        expect(capture.isActive(at:2.50),"watchdog uses the renewed processing time")
        expect(PointerFilter.passThrough(hasAnchor:false, leaseActive:true),"nil anchor never suppresses")
        expect(PointerFilter.passThrough(hasAnchor:false, leaseActive:false),"idle pointer passes through")
        expect(!PointerFilter.passThrough(hasAnchor:true, leaseActive:true),"active anchored capture filters")
        expect(PointerFilter.passThrough(hasAnchor:true, leaseActive:false),"expired lease passes through")
        print("Input surface checks passed")
    }
}
