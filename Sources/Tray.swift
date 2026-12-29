import SwiftUI
import ApplicationServices

struct TrayEntry: Identifiable {
    let bundle: String
    let pid: pid_t
    let name: String
    let icon: NSImage
    let index: Int
    let count: Int
    var id: String { "\(pid).\(index)" }
    var title: String { count == 1 ? name : "\(name) · \(index+1)" }
}

private enum Extras {
    static func children(_ pid: pid_t) -> [AXUIElement] {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.22)
        var bar: CFTypeRef?, items: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root,kAXExtrasMenuBarAttribute as CFString,&bar) == .success,
              let bar, CFGetTypeID(bar) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(bar as! AXUIElement,kAXChildrenAttribute as CFString,&items) == .success
        else { return [] }
        return items as? [AXUIElement] ?? []
    }

    static func press(_ entry: TrayEntry) -> Bool {
        guard let app = NSRunningApplication(processIdentifier:entry.pid),
              app.bundleIdentifier == entry.bundle else { return false }
        let items = children(entry.pid)
        guard items.count == entry.count, items.indices.contains(entry.index) else { return false }
        let item = items[entry.index]
        AXUIElementSetMessagingTimeout(item,0.6)
        let result = AXUIElementPerformAction(item,kAXPressAction as CFString)
        // Menu tracking can outlive the timeout. Never send a second click.
        return result == .success || result == .cannotComplete
    }
}

final class Tray: NSObject, ObservableObject {
    static let shared = Tray()
    private let prefs = UserDefaults.standard
    private var rules = TrayRules(pinned:Set(UserDefaults.standard.stringArray(forKey:"tray.pins") ?? []),
                                  owner:Bundle.main.bundleIdentifier ?? "ru.justsurp.EdgePad")
    @Published private(set) var enabled = UserDefaults.standard.object(forKey:"tray.enabled") as? Bool ?? true
    @Published private(set) var entries:[TrayEntry] = []
    @Published private(set) var expanded = false
    @Published private(set) var scanning = false
    @Published private(set) var folded = false
    @Published private(set) var error: String?
    @Published private(set) var access = false
    @Published private(set) var pins = Set<String>()
    private var revision = 0
    private var sequence = 0
    private var pending = Set<pid_t>()
    private var rescan: DispatchWorkItem?
    private var timer: Timer?
    private let queue = OperationQueue()
    private let popup = NSPopover()
    private weak var button: NSStatusBarButton?
    var settings: () -> Void = {}
    var supported: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    var installed: Bool { Bundle.main.bundleURL.standardizedFileURL.path.hasPrefix("/Applications/") }
    var available: Bool { supported && installed && access }
    var hidden: [TrayEntry] { entries.filter { !pins.contains($0.bundle) } }
    var apps: [TrayEntry] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.bundle).inserted }
    }
    var status: String {
        if !supported { return "Для сворачивания нужна macOS 27." }
        if !installed { return "Перенеси EdgePad в «Программы» и открой оттуда." }
        if !access { return "Разреши управление Mac для доступа к значкам." }
        if let error { return error }
        if !enabled { return "Все значки остаются в строке меню." }
        if scanning && entries.isEmpty { return "Ищу значки приложений…" }
        if expanded { return "Все значки временно видны в строке меню." }
        if entries.isEmpty { return "Значков приложений пока нет." }
        if hidden.isEmpty { return "Все приложения закреплены." }
        return folded ? "В трее · " + TrayLayout(count:hidden.count).label : "Обновляю строку меню…"
    }

    func attach(_ target: NSStatusBarButton) {
        button = target
        pins = rules.pinned
        queue.maxConcurrentOperationCount = 5
        queue.qualityOfService = .utility
        popup.behavior = .transient
        popup.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let hub = NSWorkspace.shared.notificationCenter
        hub.addObserver(self,selector:#selector(changed(_:)),name:NSWorkspace.didLaunchApplicationNotification,object:nil)
        hub.addObserver(self,selector:#selector(changed(_:)),name:NSWorkspace.didTerminateApplicationNotification,object:nil)
        updateButton()
        checkAccess()
    }
    func checkAccess() {
        let trusted = AXIsProcessTrusted()
        guard trusted != access else { return }
        access = trusted
        if enabled && available { refresh() } else { reset() }
        updateButton()
    }
    private func updateButton() {
        let tray = enabled && available
        let symbol = tray ? (expanded ? "chevron.right" : "chevron.down") : "rectangle.and.hand.point.up.left"
        button?.image = NSImage(systemSymbolName:symbol,accessibilityDescription:tray ? "Трей EdgePad" : "EdgePad")
        button?.toolTip = tray ? "Трей EdgePad · Правый клик — настройки" : "EdgePad"
    }
    func toggle(_ value: Bool) {
        enabled = value
        prefs.set(value,forKey:"tray.enabled")
        reset()
        updateButton()
        if value && available { refresh() }
    }
    private func reset() {
        close()
        timer?.invalidate()
        rescan?.cancel()
        sequence += 1
        queue.cancelAllOperations()
        pending.removeAll()
        scanning = false
        expanded = false
        error = nil
        entries = []
        releaseBar()
    }
    func stop() { reset() }
    func pin(_ id: String) {
        if rules.pinned.contains(id) { rules.pinned.remove(id) } else { rules.pinned.insert(id) }
        pins = rules.pinned
        prefs.set(pins.sorted(),forKey:"tray.pins")
        fold()
    }
    @objc private func changed(_ note:Notification) {
        guard enabled && available, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              rules.managed(app.bundleIdentifier ?? "") else { return }
        if note.name == NSWorkspace.didTerminateApplicationNotification {
            entries.removeAll { $0.pid == app.processIdentifier }
            if hidden.isEmpty { releaseBar() }
            return
        }
        pending.insert(app.processIdentifier)
        rescan?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.refresh(full:false) }
        rescan = job
        DispatchQueue.main.asyncAfter(deadline:.now()+2.5,execute:job)
    }
    func refresh(full: Bool = true) {
        guard enabled && available else { return }
        if scanning && !full { return }
        if full {
            releaseBar()
            error = nil
            sequence += 1
            queue.cancelAllOperations()
        }
        scanning = true
        let token = sequence
        let targets = pending
        pending.removeAll()
        DispatchQueue.main.asyncAfter(deadline:.now()+(full ? 0.35 : 0)) { [weak self] in
            guard let self, self.sequence == token else { return }
            let candidates = NSWorkspace.shared.runningApplications.filter {
                self.rules.managed($0.bundleIdentifier ?? "") && (full || targets.contains($0.processIdentifier))
            }
            var found = [TrayEntry]()
            var left = candidates.count
            func finish() {
                if !full { found += self.entries.filter { !targets.contains($0.pid) } }
                let old = Set(self.entries.map(\.id))
                self.entries = found.sorted { a,b in
                    a.name == b.name ? a.index < b.index : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                }
                self.scanning = false
                if full || old != Set(found.map(\.id)) || !self.folded { self.fold() }
                if !self.pending.isEmpty { self.refresh(full:false) }
            }
            if left == 0 { finish(); return }
            for app in candidates {
                let pid = app.processIdentifier
                self.queue.addOperation {
                    let count = Extras.children(pid).count
                    DispatchQueue.main.async {
                        guard self.sequence == token else { return }
                        if count > 0, !app.isTerminated, let bundle = app.bundleIdentifier {
                            let name = app.localizedName ?? bundle
                            let image = app.icon ?? NSImage(systemSymbolName:"app",accessibilityDescription:name)!
                            for n in 0..<count {
                                found.append(TrayEntry(bundle:bundle,pid:pid,name:name,icon:image,index:n,count:count))
                            }
                        }
                        left -= 1
                        if left == 0 { finish() }
                    }
                }
            }
        }
    }

    private func releaseBar() {
        revision += 1
        trayStop()
        folded = false
    }
    private func failed() {
        releaseBar()
        error = "Не удалось свернуть значки. Нажми «Обновить»."
    }
    func fold() {
        releaseBar()
        guard TrayRules.canFold(enabled:enabled,trusted:access,installed:installed && supported,
                                expanded:expanded,count:hidden.count), !scanning else { return }
        let token = revision
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let visible = rules.visible(running,hiding:Set(entries.map(\.bundle)))
        let active = trayStart(visible) { [weak self] ok in
            guard let self, self.revision == token else { return }
            if ok { self.folded = true; self.error = nil } else { self.failed() }
        }
        if !active { failed(); return }
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
            guard let self, self.revision == token, !self.folded else { return }
            self.failed()
        }
    }
    func reveal(_ entry: TrayEntry? = nil) {
        close()
        releaseBar()
        expanded = true
        updateButton()
        timer?.invalidate()
        let token = revision
        if let entry {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [weak self] in
                guard let self, self.revision == token, self.expanded else { return }
                self.queue.addOperation {
                    if !Extras.press(entry) {
                        DispatchQueue.main.async {
                            guard self.expanded else { return }
                            HUD.shared.show(.seek,"Выбери значок в строке меню",nil,true)
                        }
                    }
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval:12,repeats:true) { [weak self] timer in
            guard let self, self.expanded else { timer.invalidate(); return }
            let p = NSEvent.mouseLocation
            if NSScreen.screens.contains(where: { $0.frame.contains(p) && p.y >= $0.frame.maxY-40 }) { return }
            self.collapse()
        }
    }
    func collapse() {
        close()
        timer?.invalidate()
        expanded = false
        updateButton()
        refresh()
    }
    func close() { popup.close() }
    func show() {
        if expanded { collapse(); return }
        if popup.isShown { close(); return }
        guard enabled && available, let button else { settings(); return }
        popup.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let host = NSHostingController(rootView:TrayGrid(tray:self,highlight:TrayHighlight()))
        host.sizingOptions = [.preferredContentSize]
        popup.contentViewController = host
        popup.contentSize = host.view.fittingSize
        popup.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
    }
}
