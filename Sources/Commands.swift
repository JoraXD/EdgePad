import Cocoa
import ServiceManagement

extension Controller {
    func launchStatus() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled
        approval = status == .requiresApproval
    }
    func launchAtLogin(_ yes:Bool) {
        loginError = nil
        do {
            if yes { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginError = error.localizedDescription }
        launchStatus()
        if loginEnabled == yes { loginError = nil }
    }
    func openLogin() { SMAppService.openSystemSettingsLoginItems() }
    func addException() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = true
        picker.directoryURL = URL(fileURLWithPath:"/Applications")
        picker.prompt = "Исключить"
        if picker.runModal() == .OK {
            for url in picker.urls {
                if let id = Bundle(url:url)?.bundleIdentifier {
                    pads.excluded[id.lowercased()] = url.deletingPathExtension().lastPathComponent
                }
            }
        }
    }
    func stopRecording() {
        if let token = recordToken { NSEvent.removeMonitor(token) }
        recordToken = nil
        recording = nil
        if recordingHold { message = nil }
        recordingHold = false
    }
    func record(_ positive: Bool) {
        guard !permission.pending else { return }
        stopRecording()
        cancel()
        recording = positive
        let profile = selected, slot = selection, surface = selectedSurface
        recordToken = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, self.recording != nil, NSApp.isActive else { return event }
            guard !event.isARepeat else { return nil }
            let flags = event.modifierFlags.intersection([.command,.shift,.option,.control,.function])
            let code = event.keyCode
            if code == 53 && flags.isEmpty { self.stopRecording(); return nil }
            let names:[UInt16:String] = [36:"↩",48:"⇥",49:"Space",51:"⌫",53:"Esc",76:"Enter",117:"⌦",123:"←",124:"→",125:"↓",126:"↑",115:"Home",119:"End",116:"Page ↑",121:"Page ↓"]
            let fn:[UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
            let f = fn.firstIndex(of:code).map { "F\($0+1)" }
            let key = names[code] ?? f ?? event.characters(byApplyingModifiers:[])?.uppercased() ?? "#\(code)"
            let mods = [(NSEvent.ModifierFlags.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")]
            var title = mods.filter{ flags.contains($0.0) }.map{$0.1}.joined()
            if flags.contains(.function) && names[code] == nil && f == nil { title = "fn " + title }
            let chord = Chord(code,title + key,UInt64(flags.rawValue))
            self.stopRecording()
            self.pads[profile,surface].set(slot,positive,.keys(chord))
            return nil
        }
    }
    func recordHold() {
        guard !permission.pending else { return }
        stopRecording()
        cancel()
        recordingHold = true
        let prompt = "Зажми одну или несколько клавиш из ⌃ ⌥ ⇧ ⌘ fn и отпусти, чтобы сохранить. Esc отменяет запись."
        message = prompt
        var capture = HoldCapture()
        recordToken = NSEvent.addLocalMonitorForEvents(matching:[.flagsChanged,.keyDown]) { [weak self] event in
            guard let self, self.recordingHold, NSApp.isActive else { return event }
            if event.type == .keyDown {
                guard !event.isARepeat else { return nil }
                if event.keyCode == 53 { self.stopRecording(); return nil }
                capture.reject()
                self.message = "Можно использовать только ⌃ ⌥ ⇧ ⌘ fn. Отпусти клавиши и попробуй снова. Esc — отмена."
                return nil
            }
            guard let chord = capture.update(UInt64(event.modifierFlags.rawValue)) else {
                if !capture.rejected {
                    self.message = capture.keys == 0 ? prompt :
                        "Отпусти клавиши, чтобы сохранить \(GestureHold(capture.keys).label). Esc — отмена."
                }
                return nil
            }
            self.hold = chord
            self.stopRecording()
            self.message = nil
            return nil
        }
    }
}

func sendChord(_ key:Chord, to app:NSRunningApplication?) -> String? {
    guard AXIsProcessTrusted() else { return "Нужен доступ к управлению" }
    guard let app, app.isActive, app != .current else { return "Выбери рабочее окно" }
    let pid = app.processIdentifier
    if Seek.editingText(pid) { return "Курсор в текстовом поле" }
    guard let down = CGEvent(keyboardEventSource:nil,virtualKey:key.code,keyDown:true),
          let up = CGEvent(keyboardEventSource:nil,virtualKey:key.code,keyDown:false),
          app.isActive else { return "Команда недоступна" }
    for event in [down,up] {
        var flags = CGEventFlags(rawValue:key.flags)
        if (123...126).contains(key.code) { flags.formUnion([.maskNumericPad,.maskSecondaryFn]) }
        event.flags = flags
        event.postToPid(pid)
    }
    return nil
}
