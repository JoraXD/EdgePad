import AVFoundation
import LocalAuthentication
import SwiftUI
import OpenDirectory

enum UnlockSettings {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lock.enabled.v1") }
        set { UserDefaults.standard.set(newValue, forKey: "lock.enabled.v1") }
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
    @Published private(set) var busy = false
    @Published private(set) var message = ""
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
        let checker = UnlockMonitor(rehearsal: true) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.testID == id else { return }
                self.stopTest()
                self.message = result
            }
        }
        testMonitor = checker
        message = "В течение минуты нажми ⌃⌘Q. Подожди секунду, проведи пальцем по трекпаду и моргни, когда загорится камера. Через несколько секунд войди вручную и проверь результат здесь."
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
    }
    private var context: LAContext?
    private var attempt: UUID?
    private lazy var monitor = UnlockMonitor { [weak self] text in
        DispatchQueue.main.async {
            guard let self, self.enabled else { return }
            self.pending = UnlockSettings.pending
            self.message = text
        }
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                  NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(sleep), name: n, object: nil)
        }
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                  NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(wake), name: n, object: nil)
        }
        let nc = DistributedNotificationCenter.default()
        nc.addObserver(self, selector: #selector(cancelSetup), name: .init("com.apple.screenIsLocked"), object: nil)
        nc.addObserver(self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil)
        monitor.setEnabled(enabled && !pending && !cleanup)
    }
    func stop() { stopTest(); cancelSetup(); monitor.setEnabled(false) }
    @objc private func sleep() { cancelSetup(); monitor.sleep(); testMonitor?.sleep() }
    @objc private func wake() { monitor.wake(); testMonitor?.wake() }
    @objc private func unlocked() { monitor.unlocked(); testMonitor?.unlocked() }
    @objc func cancelSetup() {
        attempt = nil
        context?.invalidate()
        context = nil
        busy = false
    }
    func configure(_ password: String) {
        guard !enabled, !busy, !testing, !cleanup, UnlockStore.acceptable(password),
              let window = BlinkSession.shared.settingsWindow, window.isKeyWindow,
              NSApp.isActive, CurrentLock.snapshot() == .unlocked,
              AXIsProcessTrusted(), AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        else { message = "Проверь окно EdgePad, разрешения и введённый пароль."; return }
        let id = UUID()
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
                self.cancelSetup()
                guard ok, let window, window.isVisible, !window.isMiniaturized,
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
                    try UnlockStore.add(password, for: profile)
                    self.pending = false
                    UnlockSettings.pending = false
                    self.enabled = true
                    UnlockSettings.enabled = true
                    self.message = "Включено. Для проверки заблокируй экран, затем проведи пальцем по трекпаду и моргни."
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
    @ObservedObject var model: BlinkSession
    @ObservedObject private var unlock = FaceUnlock.shared
    @ObservedObject private var controller = Controller.shared
    private final class Entry: ObservableObject {
        @Published var text = ""
        @Published var cameraOK = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }
    @StateObject private var entry = Entry()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Label(unlock.pending ? "Автовход приостановлен" :
                        (unlock.enabled ? "Разблокировка включена" : "Разблокировка Mac"),
                      systemImage: unlock.enabled && !unlock.pending ? "lock.open" : "lock")
                    .font(.title3.weight(.semibold))
                Text("После сна посмотри в камеру и моргни. После ручной блокировки сначала подожди секунду и проведи пальцем по трекпаду. Для первого входа после перезагрузки нужен пароль.")
                if unlock.pending {
                    Text("Вход не подтверждён. Повторный ввод заблокирован до новой настройки.").foregroundStyle(.orange)
                }
                if unlock.enabled || unlock.cleanup {
                    Button(unlock.enabled ? "Выключить и удалить пароль" : "Удалить сохранённый пароль",
                           role: .destructive) { unlock.disable() }
                } else if !model.hasProfile || model.legacyProfile {
                    Text("Во вкладке «Лицо» создай профиль RecognizeMe или обнови старый профиль.")
                } else if !controller.access || !entry.cameraOK {
                    Text("Нужны разрешения на управление Mac и использование встроенной камеры.")
                    if !controller.access { Button("Настроить управление Mac") { controller.permissions() } }
                    if !entry.cameraOK {
                        Button("Разрешения камеры") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                } else if unlock.testing {
                    Button("Завершить тест") { unlock.stopTest() }
                } else if unlock.busy {
                    ProgressView("Подтверди действие в macOS")
                    Button("Отменить") { unlock.cancelSetup() }
                } else {
                    Text("EdgePad сохранит пароль входа в локальной Связке ключей и введёт его в системное поле после совпадения лица. Обычную камеру можно обмануть видеозаписью. Это экспериментальная функция.")
                        .foregroundStyle(.secondary)
                    Button("Проверить без пароля") {
                        entry.text = ""
                        unlock.rehearse()
                    }
                    SecureField("Пароль входа в этот Mac", text: $entry.text)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                    Button("Сохранить пароль и включить") {
                        unlock.configure(entry.text)
                        entry.text = ""
                    }.buttonStyle(.borderedProminent).disabled(!UnlockStore.acceptable(entry.text))
                }
                if !unlock.message.isEmpty { Text(unlock.message).foregroundStyle(.secondary) }
                Divider()
                Text("EdgePad должен быть запущен. Для автоматического запуска открой «Система». При ручном вводе пароля проверка прекращается.")
                    .font(.caption).foregroundStyle(.secondary)
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(5)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            entry.cameraOK = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in entry.text = "" }
        .onDisappear { entry.text = ""; unlock.cancelSetup(); unlock.stopTest() }
    }
}
