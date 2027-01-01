import AVFoundation
import LocalAuthentication
import SwiftUI
import OpenDirectory

enum UnlockSettings {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lock.enabled.v1") }
        set { UserDefaults.standard.set(newValue, forKey: "lock.enabled.v1") }
    }
    static var compatibility: Bool {
        get { UserDefaults.standard.bool(forKey: "lock.compatibility.inputHistory.v1") }
        set { UserDefaults.standard.set(newValue, forKey: "lock.compatibility.inputHistory.v1") }
    }
    static var pending: Bool {
        get { UserDefaults.standard.bool(forKey: "lock.pending.v1") }
        set { UserDefaults.standard.set(newValue, forKey: "lock.pending.v1") }
    }
}

final class FaceUnlock: NSObject, ObservableObject {
    static let shared = FaceUnlock()
    @Published private(set) var enabled = UnlockSettings.enabled
    @Published private(set) var pending = UnlockSettings.pending
    @Published private(set) var compatibility = UnlockSettings.compatibility
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var activity: UnlockActivity = .idle
    @Published private(set) var statusTime: Date?
    @Published private(set) var cleanup = UserDefaults.standard.bool(forKey: "lock.cleanup.v1")
    @Published private(set) var testing = false
    private var testMonitor: UnlockMonitor?
    private var testID: UUID?
    func rehearse() {
        guard !enabled, !testing, !busy, CurrentLock.snapshot() == .unlocked else {
            message = "Не удалось подтвердить активный сеанс macOS."
            return
        }
        let id = UUID()
        testID = id
        testing = true
        let checker = UnlockMonitor(rehearsal: true, progress: { [weak self] stage, text in
            DispatchQueue.main.async {
                guard let self, self.testID == id else { return }
                self.activity = stage
                self.statusTime = Date()
                self.message = text
            }
        }) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.testID == id else { return }
                self.stopTest()
                self.activity = .finished
                self.statusTime = Date()
                self.message = result
            }
        }
        testMonitor = checker
        message = "В течение минуты нажми ⌃⌘Q. Посмотри прямо в камеру, когда она включится. Через несколько секунд войди вручную и проверь результат здесь."
        checker.setEnabled(true)
        DispatchQueue.main.asyncAfter(deadline: .now()+60) { [weak self] in
            guard let self, self.testID == id else { return }
            self.stopTest()
            self.message = "Время теста вышло без подтверждения. Проверь разрешения и наличие поля пароля."
        }
    }
    func stopTest() {
        guard testing else { return }
        testMonitor?.setEnabled(false)
        testMonitor = nil
        testID = nil
        message = ""
        testing = false
        activity = .idle
    }
    private var context: LAContext?
    private var attempt: UUID?
    private func displayStatus(_ stage: UnlockActivity, _ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled else { return }
            self.pending = UnlockSettings.pending
            self.activity = stage
            self.statusTime = Date()
            self.message = text
        }
    }
    private lazy var monitor = UnlockMonitor(progress: { [weak self] stage, text in self?.displayStatus(stage, text) }) {
        [weak self] in self?.displayStatus(.finished, $0)
    }
    func setCompatibility(_ value: Bool) {
        guard CurrentLock.snapshot() == .unlocked, !busy, !testing else { return }
        UnlockSettings.compatibility = value
        compatibility = value
        UnlockJournal.shared.record(value ? "compatibility.enabled" : "compatibility.disabled")
        monitor.refresh()
    }
    func openJournal() {
        if !FileManager.default.fileExists(atPath: UnlockJournal.shared.url.path) {
            guard UnlockJournal.shared.record("journal.opened") else {
                message = "Не удалось создать журнал диагностики."
                return
            }
        }
        NSWorkspace.shared.activateFileViewerSelecting([UnlockJournal.shared.url])
    }

    func start() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        UnlockJournal.shared.record("app.start", "version=\(version) enabled=\(enabled) pending=\(pending) cleanup=\(cleanup) compatibility=\(compatibility)")
        let center = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(sleep(_:)), name: n, object: nil)
        }
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(wake(_:)), name: n, object: nil)
        }
        for n in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(consoleChanged(_:)), name: n, object: nil)
        }
        let nc = DistributedNotificationCenter.default()
        nc.addObserver(self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil)
        nc.addObserver(self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil)
        monitor.setEnabled(enabled && !pending && !cleanup)
    }
    func stop() { stopTest(); cancelSetup(); monitor.setEnabled(false) }
    @objc private func sleep(_ note: Notification) {
        if enabled || testing { UnlockJournal.shared.record("workspace.sleep", note.name.rawValue) }
        cancelSetup()
        let source: UnlockSleepState.Source = note.name == NSWorkspace.willSleepNotification ? .system : .display
        monitor.sleep(source)
        testMonitor?.sleep(source)
    }
    @objc private func wake(_ note: Notification) {
        if enabled || testing { UnlockJournal.shared.record("workspace.wake", note.name.rawValue) }
        let source: UnlockSleepState.Source = note.name == NSWorkspace.didWakeNotification ? .system : .display
        monitor.wake(source)
        testMonitor?.wake(source)
    }
    @objc private func consoleChanged(_ note: Notification) {
        if enabled || testing { UnlockJournal.shared.record("workspace.session", note.name.rawValue) }
        monitor.consoleChanged(); testMonitor?.consoleChanged()
    }
    @objc private func locked() { cancelSetup(); monitor.locked(); testMonitor?.locked() }
    @objc private func unlocked() { monitor.unlocked(); testMonitor?.unlocked() }
    @objc func cancelSetup() {
        let id = attempt
        attempt = nil
        context?.invalidate()
        context = nil
        busy = false
        if let id { Controller.shared.endPermission(id) }
    }
    func configure(_ password: String) {
        guard !enabled, !busy, !testing, !cleanup, UnlockStore.acceptable(password),
              let window = BlinkSession.shared.settingsWindow, window.isKeyWindow,
              NSApp.isActive, CurrentLock.snapshot() == .unlocked,
              AXIsProcessTrusted(), AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        else { message = "Проверь окно EdgePad, разрешения и введённый пароль."; return }
        let id = UUID()
        guard Controller.shared.beginPermission(id) else {
            message = "Сначала заверши текущий запрос macOS."
            return
        }
        let auth = LAContext()
        context = auth
        attempt = id
        busy = true
        message = ""
        auth.evaluatePolicy(.deviceOwnerAuthentication,
            localizedReason: "Разрешить EdgePad сохранять и вводить пароль этого Mac после проверки лица") {
            [weak self, weak window] ok, _ in
            DispatchQueue.main.async {
                guard let self, self.attempt == id else { return }
                defer { if self.attempt == id { self.cancelSetup() } }
                Controller.shared.restoreSettings(dialog: true)
                guard self.attempt == id, ok, let window, window === BlinkSession.shared.settingsWindow,
                      window.isVisible, !window.isMiniaturized, !NSApp.isHidden,
                      AXIsProcessTrusted(), AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                      CurrentLock.snapshot() == .unlocked else { self.message = "Настройка отменена."; return }
                do {
                    guard let profile = try FaceStore.load(), profile.isAdaFace else {
                        self.message = "Сначала создай профиль RecognizeMe."
                        return
                    }
                    // Validate only the owner's explicitly entered password, once,
                    // during authenticated setup. Never retry at the lock screen.
                    do {
                        let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeLocalNodes))
                        let owner = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
                        try owner.verifyPassword(password)
                    } catch {
                        self.message = "macOS не подтвердила пароль локальной учётной записи. Ничего не сохранено."
                        return
                    }
                    guard self.attempt == id, CurrentLock.snapshot() == .unlocked,
                          window.isVisible, !window.isMiniaturized, !NSApp.isHidden,
                          AXIsProcessTrusted(), AVCaptureDevice.authorizationStatus(for: .video) == .authorized
                    else { self.message = "Настройка отменена."; return }
                    try UnlockStore.add(password, for: profile)
                    self.pending = false
                    UnlockSettings.pending = false
                    self.enabled = true
                    UnlockSettings.enabled = true
                    self.message = "Включено. Для проверки заблокируй экран, посмотри прямо в камеру."
                    self.monitor.setEnabled(true)
                } catch FaceStore.Failure.keychain(errSecDuplicateItem) {
                    self.markCleanup(true)
                    self.message = "В Связке ключей есть старая запись EdgePad. Удали её перед настройкой."
                } catch {
                    self.message = "Связка ключей недоступна. Разблокировка выключена."
                }
            }
        }
    }
    private func markCleanup(_ value: Bool) {
        cleanup = value
        UserDefaults.standard.set(value, forKey: "lock.cleanup.v1")
    }
    @discardableResult func disable() -> Bool {
        stopTest()
        cancelSetup()
        monitor.setEnabled(false)
        UnlockSettings.enabled = false
        enabled = false
        activity = .idle
        UnlockSettings.pending = false
        pending = false
        markCleanup(true)
        do {
            try UnlockStore.remove()
            markCleanup(false)
            message = "Выключено. Пароль EdgePad удалён из Связки ключей."
            return true
        } catch {
            message = "Выключено, но пароль остался в Связке ключей. Повтори удаление."
            return false
        }
    }
}

struct FaceUnlockView: View {
    @ObservedObject private var assets = ModelInstaller.shared
    @ObservedObject var model: BlinkSession
    @ObservedObject private var unlock = FaceUnlock.shared
    @ObservedObject private var controller = Controller.shared
    private final class Entry: ObservableObject {
        @Published var text = ""
        @Published var diagnosticsExpanded = false
    }
    @StateObject private var entry = Entry()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var activityCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().strokeBorder(.secondary.opacity(0.18), lineWidth: 3)
                if unlock.activity.active && !reduceMotion {
                    ProgressView().progressViewStyle(.circular).controlSize(.small)
                        .scaleEffect(1.7)
                } else {
                    Image(systemName: unlock.activity == .paused ? "moon.zzz" : "faceid")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }.frame(width: 46, height: 46)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(unlock.activity.title).font(.headline)
                if !unlock.message.isEmpty { Text(unlock.message).foregroundStyle(.secondary) }
                if let time = unlock.statusTime {
                    Text(time, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }.padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: unlock.activity)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Label(unlock.pending ? "Автовход приостановлен" :
                        (unlock.enabled ? "Разблокировка включена" : "Разблокировка Mac"),
                      systemImage: unlock.enabled && !unlock.pending ? "lock.open" : "lock")
                    .font(.title3.weight(.semibold))
                Text("Посмотри в камеру после пробуждения или блокировки. EdgePad распознает лицо автоматически, без моргания. После перезагрузки нужен пароль.")
                Text("Если остаться перед камерой после ручной блокировки, Mac может сразу разблокироваться.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Совместимость с защищённым полем", isOn: Binding(get: { unlock.compatibility }, set: { unlock.setCompatibility($0) }))
                    .disabled(unlock.busy || unlock.testing)
                Text("Если macOS скрывает длину поля, разрешить одну попытку после совпадения лица при отсутствии клавиатурного ввода и кликов с момента блокировки. Пустота поля не гарантирована; содержимое не читается и не очищается.")
                    .font(.caption).foregroundStyle(.secondary)
                if unlock.pending {
                    Text("Вход не подтверждён. Повторный ввод заблокирован до новой настройки.").foregroundStyle(.orange)
                }
                if unlock.enabled || unlock.cleanup {
                    Button(unlock.enabled ? "Выключить и удалить пароль" : "Удалить сохранённый пароль",
                           role: .destructive) { unlock.disable() }
                } else if !assets.ready {
                    ModelInstallView()
                } else if !model.hasProfile || model.legacyProfile {
                    Text("Во вкладке «Лицо» создай профиль RecognizeMe или обнови старый профиль.")
                } else if !controller.access || controller.cameraStatus != .authorized {
                    Text("Нужны разрешения на управление Mac и использование встроенной камеры.")
                    if !controller.access {
                        Button("Настроить управление Mac") { controller.permissions() }
                            .disabled(controller.permission.pending)
                    }
                    if controller.cameraStatus != .authorized {
                        Button("Разрешения камеры") { controller.permissions(camera: true) }
                            .disabled(controller.permission.pending)
                        if model.settingsUnavailable { Text("Открой настройки камеры в macOS вручную.") }
                    }
                } else if unlock.testing {
                    Button("Завершить тест") { unlock.stopTest() }
                } else if unlock.busy {
                    ProgressView("Подтверди действие в macOS")
                    Button("Отменить") { unlock.cancelSetup() }
                } else {
                    Text("EdgePad сохранит пароль входа в локальной Связке ключей и введёт его в системное поле после совпадения лица. Обычную камеру можно обмануть видеозаписью. Это экспериментальная функция.")
                        .foregroundStyle(.secondary)
                    SecureField("Пароль входа в этот Mac", text: $entry.text)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                    Button("Сохранить пароль и включить") {
                        unlock.configure(entry.text)
                        entry.text = ""
                    }.buttonStyle(.borderedProminent).disabled(!UnlockStore.acceptable(entry.text))
                }
                if unlock.enabled || unlock.testing { activityCard }
                else if !unlock.message.isEmpty { Text(unlock.message).foregroundStyle(.secondary) }
                DisclosureGroup("Диагностика", isExpanded: $entry.diagnosticsExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Показать журнал") { unlock.openJournal() }
                        if !unlock.enabled && !unlock.cleanup && !unlock.testing && !unlock.busy
                            && assets.ready && model.hasProfile && !model.legacyProfile && controller.access
                            && controller.cameraStatus == .authorized {
                            Button("Проверить без пароля") {
                                entry.text = ""
                                unlock.rehearse()
                            }
                            Text("Не вводит пароль; проверяет распознавание и доступность системного поля.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
                Divider()
                Text("EdgePad должен быть запущен. Для автоматического запуска открой «Система». При ручном вводе пароля проверка прекращается.")
                    .font(.caption).foregroundStyle(.secondary)
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(5)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in entry.text = "" }
        .onDisappear { entry.text = "" }
    }
}
