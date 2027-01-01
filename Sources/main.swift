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
        host.sizingOptions = []
        window = NSWindow(contentViewController:host)
        window.title = "EdgePad"
        window.styleMask = [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentMinSize = NSSize(width: 840, height: 500)
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width:1100,height:720)
        window.setContentSize(NSSize(width:min(1080,screen.width-36),height:min(660,screen.height-36)))
        window.isRestorable = false
        installMenu()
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
        window.setFrameAutosaveName("EdgePad.Settings")
        // Login window launches should stay in the menu bar.
        let login = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword:0x70726474)?.enumCodeValue == 0x6c676974
        if !login { showSettings() }
    }
    func applicationWillTerminate(_ notification: Notification) { FaceUnlock.shared.stop(); BlinkSession.shared.cancel(); Tray.shared.stop() }
    private func installMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = bar.addItem(withTitle:title, action:nil, keyEquivalent:"")
            let submenu = NSMenu(title:title)
            item.submenu = submenu
            return submenu
        }
        let app = menu("EdgePad")
        app.addItem(withTitle:"Настройки…",action:#selector(showSettings),keyEquivalent:",").target = self
        app.addItem(.separator())
        app.addItem(withTitle:"Скрыть EdgePad",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"Завершить EdgePad",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = menu("Правка")
        for (name, action, key) in [("Отменить","undo:","z"), ("Вырезать","cut:","x"),
            ("Скопировать","copy:","c"), ("Вставить","paste:","v"), ("Выбрать всё","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        let windows = menu("Окно")
        windows.addItem(withTitle:"Свернуть",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"Закрыть",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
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
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.unhide(nil)
        NSApp.activate()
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
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
