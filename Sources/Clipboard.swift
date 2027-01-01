import SwiftUI
import ApplicationServices
import Carbon.HIToolbox

private final class ClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { Clipboard.shared.close() }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command,.control,.option]).isEmpty {
            let model = Clipboard.shared
            switch event.keyCode {
            case 53: model.close(); return
            case 36,76: model.choose(); return
            case 125: model.move(1); return
            case 126: model.move(-1); return
            default: break
            }
        }
        super.sendEvent(event)
    }
}

final class Clipboard: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = Clipboard()
    private let prefs = UserDefaults.standard
    @Published var enabled = UserDefaults.standard.object(forKey:"clips.enabled") as? Bool ?? true {
        didSet {
            prefs.set(enabled,forKey:"clips.enabled")
            if !enabled { clear(); close(); detach() }
            lastChange = NSPasteboard.general.changeCount
            check()
        }
    }
    @Published var limit = UserDefaults.standard.object(forKey:"clips.limit") as? Int ?? 40 {
        didSet { prefs.set(limit,forKey:"clips.limit"); history.trim(limit) }
    }
    @Published var delay = UserDefaults.standard.object(forKey:"clips.delay") as? Double ?? 0.36 {
        didSet { prefs.set(delay,forKey:"clips.delay") }
    }
    @Published private(set) var history = ClipHistory()
    @Published var query = "" { didSet { selected = 0 } }
    @Published var selected = 0
    @Published private(set) var ready = false
    @Published private(set) var denied = false
    @Published private(set) var copyOnly = false
    var items: [ClipRecord] { history.records.filter { $0.content.matches(query) } }
    private var lastChange = NSPasteboard.general.changeCount
    private var poll: Timer?
    private var rapidUntil = 0.0
    private var hold = PasteHold()
    private var heldTimer: Timer?
    private var target: NSRunningApplication?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var panel: ClipPanel?
    private var suspended = false
    private var locked = false
    private var switched = false
    private var asleep = false
    private var showing: Bool { panel?.isVisible == true }
    private static let stamp: Int64 = 0x455047505354

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self,selector:#selector(suspend(_:)),name:n,object:nil)
        }
        for n in [NSWorkspace.didWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self,selector:#selector(resume(_:)),name:n,object:nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self,selector:#selector(suspend(_:)),name:.init("com.apple.screenIsLocked"),object:nil)
        distributed.addObserver(self,selector:#selector(resume(_:)),name:.init("com.apple.screenIsUnlocked"),object:nil)
        check()
    }
    @objc private func suspend(_ notification:Notification) {
        switch notification.name {
        case NSWorkspace.willSleepNotification: asleep = true
        case NSWorkspace.sessionDidResignActiveNotification: switched = true
        default: locked = true
        }
        suspended = true
        close()
        clear()
        detach()
    }
    @objc private func resume(_ notification:Notification) {
        switch notification.name {
        case NSWorkspace.didWakeNotification: asleep = false
        case NSWorkspace.sessionDidBecomeActiveNotification: switched = false
        default: locked = false
        }
        guard !locked && !asleep && !switched else { return }
        lastChange = NSPasteboard.general.changeCount
        suspended = false
        check()
    }
    private func detach() {
        poll?.invalidate(); poll = nil
        heldTimer?.invalidate(); hold.cancel()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil; tap = nil; ready = false
    }
    func pauseForPermission() {
        close()
        detach()
    }
    func check(trusted: Bool = AXIsProcessTrusted()) {
        guard !Controller.shared.permission.pending else { return }
        guard enabled, !suspended else { return }
        if #available(macOS 15.4,*) {
            let blocked = NSPasteboard.general.accessBehavior == .alwaysDeny
            if blocked != denied { denied = blocked }
        }
        guard trusted, !denied else {
            if tap != nil || poll != nil { close(); clear(); detach() }
            return
        }
        if poll == nil {
            lastChange = NSPasteboard.general.changeCount
            schedulePoll(rapid: true)
        }
        if let tap {
            if !CGEvent.tapIsEnabled(tap:tap) { CGEvent.tapEnable(tap:tap,enable:true) }
            return
        }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
            eventsOfInterest:mask,callback:{ _,type,event,_ in
                let clips = Clipboard.shared
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    clips.hold.cancel()
                    clips.heldTimer?.invalidate()
                    return Unmanaged.passUnretained(event)
                }
                return clips.handle(type,event) ? nil : Unmanaged.passUnretained(event)
            },userInfo:nil), let source = CFMachPortCreateRunLoopSource(nil,port,0) else { return }
        self.tap = port; self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:port,enable:true)
        ready = true
    }

    private func schedulePoll(rapid: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if rapid { rapidUntil = now + 5 }
        let fast = now < rapidUntil
        let interval = fast ? 0.22 : 1.0
        if let poll, poll.timeInterval == interval { return }
        poll?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self, self.poll === timer else { return }
            let previous = self.lastChange
            self.capture()
            if self.poll === timer { self.schedulePoll(rapid: self.lastChange != previous) }
        }
        timer.tolerance = fast ? 0.035 : 0.12
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }
    private func capture() {
        let board = NSPasteboard.general
        let tick = board.changeCount
        guard tick != lastChange else { return }
        lastChange = tick
        let owner = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard enabled, !suspended, !IsSecureEventInputEnabled(), !showing, !owner.isEmpty,
              !Controller.shared.pads.ignores(owner),
              ClipHistory.canRead([],owner:owner),
              let value = PasteboardIO.read(board,owner:owner), tick == board.changeCount,
              enabled, !suspended else { return }
        history.add(value,limit:limit)
    }
    private func handle(_ type:CGEventType,_ event:CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != Self.stamp else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags.intersection([.maskCommand,.maskAlternate,.maskShift,.maskControl,.maskSecondaryFn])
        if type == .flagsChanged {
            if hold.down && !flags.contains(.maskCommand) { _ = finish(now) }
            return false
        }
        // Restore the original cadence before the foreground app processes Copy or Cut.
        if type == .keyDown, flags.contains(.maskCommand), (code == 8 || code == 7), poll != nil {
            schedulePoll(rapid: true)
        }
        guard code == 9 else {
            if hold.down && type == .keyDown && !showing { _ = finish(now) }
            return false
        }
        if type == .keyUp { return finish(now) }
        if showing && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
        if hold.down { return true }
        guard type == .keyDown, flags == .maskCommand, !showing, !suspended,
              !IsSecureEventInputEnabled(), Controller.shared.recording == nil, !Controller.shared.recordingHold,
              let app = NSWorkspace.shared.frontmostApplication, app != .current,
              !Controller.shared.pads.ignores(app.bundleIdentifier ?? ""),
              ClipHistory.canRead([],owner:app.bundleIdentifier ?? "") else { return false }
        hold.delay = min(0.9,max(0.22,delay))
        guard hold.press(now,commandOnly:true,repeated:event.getIntegerValueField(.keyboardEventAutorepeat) != 0) == .swallow else { return false }
        target = app
        heldTimer?.invalidate()
        let timer = Timer(timeInterval:hold.delay+0.005,repeats:false) { [weak self] _ in
            guard let self, self.hold.fire(ProcessInfo.processInfo.systemUptime) == .show else { return }
            self.openHeld()
        }
        RunLoop.main.add(timer,forMode:.common)
        heldTimer = timer
        return true
    }
    private func finish(_ now:Double) -> Bool {
        heldTimer?.invalidate()
        switch hold.release(now) {
        case .pass: return false
        case .swallow: return true
        case .show: DispatchQueue.main.async { self.openHeld() }
        case .paste:
            if let app = target, app.isActive { Self.paste(app) }
            target = nil
        }
        return true
    }
    private static func paste(_ app:NSRunningApplication) {
        guard app.isActive, !app.isTerminated, let down = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
              let up = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false) else { return }
        for e in [down,up] {
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData,value:stamp)
            e.postToPid(app.processIdentifier)
        }
    }
    private func openHeld() {
        guard target?.isActive == true, !IsSecureEventInputEnabled(), !suspended else { return }
        capture()
        show(copyOnly:false)
    }
    func show(copyOnly:Bool) {
        guard enabled && !suspended && !Controller.shared.permission.pending else { return }
        if copyOnly { target = nil }
        if showing { return }
        self.copyOnly = copyOnly
        query = ""
        let p = ClipPanel(contentRect:NSMakeRect(0,0,490,416),styleMask:[.nonactivatingPanel,.borderless],
                          backing:.buffered,defer:false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.delegate = self
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        p.contentView = NSHostingView(rootView:ClipboardView(model:self))
        panel = p
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x:f.midX-p.frame.width/2,y:f.midY-p.frame.height/2))
        }
        p.makeKeyAndOrderFront(nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === panel { close() }
    }
    func close() {
        let old = panel
        panel = nil
        old?.orderOut(nil)
        target = nil; query = ""
    }
    func clear() { history = ClipHistory(); selected = 0; lastChange = NSPasteboard.general.changeCount }
    func remove(_ id:UUID) { history.remove(id); move(0) }
    func move(_ step:Int) { selected = max(0,min(items.count-1,selected+step)) }
    func choose() {
        let choices = items
        guard choices.indices.contains(selected) else { return }
        choose(choices[selected])
    }
    func choose(_ clip:ClipRecord) {
        let app = target
        let copy = copyOnly
        let board = NSPasteboard.general
        guard enabled, !suspended, history.records.contains(where:{ $0.id == clip.id }) else { return }
        guard copy || (app?.isActive == true && !IsSecureEventInputEnabled()) else { close(); NSSound.beep(); return }
        close()
        guard PasteboardIO.write(clip.content,to:board) else { NSSound.beep(); return }
        lastChange = board.changeCount
        history.add(clip.content,limit:limit)
        guard !copy, let app else { return }
        let count = lastChange
        DispatchQueue.main.asyncAfter(deadline:.now()+0.09) {
            guard self.enabled, !self.suspended, !Controller.shared.permission.pending, app.isActive, !app.isTerminated,
                  NSWorkspace.shared.frontmostApplication == app, !IsSecureEventInputEnabled(),
                  board.changeCount == count, !self.showing else { NSSound.beep(); return }
            Self.paste(app)
        }
    }
}
