import SwiftUI

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let m = Controller.shared
    private var item: NSStatusItem!
    private var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName:"rectangle.and.hand.point.up.left",accessibilityDescription:"EdgePad")
                ?? NSImage(systemSymbolName:"command",accessibilityDescription:"EdgePad")
            button.toolTip = "EdgePad"
            button.target = self
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            button.action = #selector(statusClick)
            Tray.shared.settings = { [weak self] in self?.showSettings() }
            Tray.shared.attach(button)
        }
        let host = NSHostingController(rootView:SettingsView(m:m))
        host.sizingOptions = [.preferredContentSize,.minSize]
        window = NSWindow(contentViewController:host)
        window.title = "EdgePad"
        window.styleMask = [.titled,.closable,.fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = self
        BlinkSession.shared.settingsWindow = window
        m.launchStatus()
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                      NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(endVisit(_:)), name: event, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(endVisit(_:)), name: .init("com.apple.screenIsLocked"), object: nil)
        m.connect()
        Clipboard.shared.start()
        FaceUnlock.shared.start()
        EdgePadUpdates.shared.start()
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(wake),name:NSWorkspace.didWakeNotification,object:nil)
        window.center()
        // Login window launches should stay in the menu bar.
        let login = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword:0x70726474)?.enumCodeValue == 0x6c676974
        if !login { showSettings() }
    }
    func applicationWillTerminate(_ notification: Notification) { FaceUnlock.shared.stop(); BlinkSession.shared.cancel(); Tray.shared.stop() }
    @objc func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true { showSettings() }
        else { Tray.shared.show() }
    }
    @objc private func endVisit(_ note: Notification) { m.cancelSettingsVisit() }
    @objc func wake() {
        Tray.shared.refresh()
        m.cancel()
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { self.m.connect() }
    }
    @objc func showSettings() {
        Tray.shared.close()
        m.launchStatus()
        m.check()
        m.visible = true
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
    func windowDidResignKey(_ notification: Notification) { m.stopRecording() }
    func windowDidBecomeKey(_ notification: Notification) {
        m.launchStatus()
        BlinkSession.shared.windowBecameActive()
    }
    func applicationDidResignActive(_ notification: Notification) {
        if m.permission.external { m.permission.resign() }
        if BlinkSession.shared.session != nil { BlinkSession.shared.cancel() }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        m.check()
        BlinkSession.shared.windowBecameActive()
    }
    func windowWillClose(_ notification: Notification) {
        m.visible = false
        m.cancelSettingsVisit()
        FaceUnlock.shared.stopTest()
        FaceUnlock.shared.cancelSetup()
        BlinkSession.shared.cancel()
        m.testing = false
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }
}
let app = NSApplication.shared
let delegate = App()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
