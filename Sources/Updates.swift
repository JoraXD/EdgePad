import AppKit
import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class EdgePadUpdates: ObservableObject {
    static let shared = EdgePadUpdates()
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    @Published private(set) var checking = false
    @Published private(set) var release: EdgePadRelease?
    @Published private(set) var status = "Обновления ещё не проверялись"
    @Published private(set) var installReady = false
    @Published private(set) var automaticallyChecks = UserDefaults.standard.object(forKey: "updates.autoCheck.v1") as? Bool ?? true
    @Published private(set) var automaticallyInstalls = UserDefaults.standard.bool(forKey: "updates.autoInstall.v1")
    private var timer: Timer?
    #if canImport(Sparkle)
    private var sparkle: SPUStandardUpdaterController?
    #endif

    func start() {
        #if canImport(Sparkle)
        // Without an independently provisioned signing key, never install.
        if Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String != nil {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let preserved = ModelResources.preserveBeforeUpdates()
                DispatchQueue.main.async {
                    guard let self else { return }
                    if preserved {
                        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
                        self.sparkle = controller
                        controller.updater.automaticallyChecksForUpdates = self.automaticallyChecks
                        controller.updater.automaticallyDownloadsUpdates = self.automaticallyInstalls
                        controller.startUpdater()
                        self.installReady = true
                    } else {
                        self.status = "Установка недоступна: не удалось сохранить проверенные модели."
                    }
                }
            }
        }
        #endif
        if automaticallyChecks { check() }
        schedule()
    }

    func setChecks(_ enabled: Bool) {
        automaticallyChecks = enabled
        UserDefaults.standard.set(enabled, forKey: "updates.autoCheck.v1")
        if !enabled { setInstalls(false) }
        #if canImport(Sparkle)
        sparkle?.updater.automaticallyChecksForUpdates = enabled
        #endif
        schedule()
        if enabled { check() }
    }

    func setInstalls(_ enabled: Bool) {
        let allowed = enabled && installReady && automaticallyChecks
        automaticallyInstalls = allowed
        UserDefaults.standard.set(allowed, forKey: "updates.autoInstall.v1")
        #if canImport(Sparkle)
        sparkle?.updater.automaticallyDownloadsUpdates = allowed
        #endif
    }

    private func schedule() {
        timer?.invalidate()
        guard automaticallyChecks else { timer = nil; return }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func check() {
        guard !checking else { return }
        checking = true
        status = "Проверяю GitHub…"
        var request = URLRequest(url: EdgePadRelease.api)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("EdgePad/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { [weak self] data, response, error in
            defer { session.finishTasksAndInvalidate() }
            Task { @MainActor in
                guard let self else { return }
                self.checking = false
                guard error == nil, let http = response as? HTTPURLResponse,
                      http.url?.host == "api.github.com" else {
                    self.status = "Не удалось связаться с GitHub."; return
                }
                if http.statusCode == 404 {
                    self.status = "В GitHub пока нет доступного релиза."; self.release = nil; return
                }
                guard http.statusCode == 200, let data, let release = EdgePadRelease.decode(data),
                      let current = ReleaseVersion(self.currentVersion) else {
                    self.status = "Не удалось прочитать данные о версии."; return
                }
                if release.version > current {
                    self.release = release
                    self.status = "Доступно обновление \(release.version)"
                } else {
                    self.release = nil
                    self.status = "Установлена последняя стабильная версия."
                }
            }
        }.resume()
    }

    func installOrOpen() {
        #if canImport(Sparkle)
        if installReady, let sparkle {
            // Sparkle checks its authenticated appcast and archive independently.
            sparkle.checkForUpdates(nil)
            return
        }
        #endif
        NSWorkspace.shared.open(release?.url ?? EdgePadRelease.releases)
    }
}

struct UpdateOptions: View {
    @ObservedObject private var model = EdgePadUpdates.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Обновления", systemImage: "arrow.trianglehead.clockwise.rotate.90")
                    .font(.headline)
                Spacer()
                Text("v\(model.currentVersion)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Toggle("Проверять обновления автоматически", isOn: Binding(
                get: { model.automaticallyChecks }, set: { model.setChecks($0) }))
                .toggleStyle(.switch).controlSize(.small)
            if model.installReady {
                Toggle("Автоматически загружать обновления", isOn: Binding(
                    get: { model.automaticallyInstalls }, set: { model.setInstalls($0) }))
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(!model.automaticallyChecks)
            }
            HStack {
                if model.checking { ProgressView().controlSize(.small) }
                Text(model.status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Проверить") { model.check() }.disabled(model.checking).controlSize(.small)
            }
            if let release = model.release {
                if !release.notes.isEmpty {
                    Text(release.notes).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                }
                Button(model.installReady ? "Обновить" : "Открыть релиз на GitHub") { model.installOrOpen() }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            } else if model.installReady {
                Button("Проверить и установить") { model.installOrOpen() }.controlSize(.small)
            }
            if !model.installReady {
                Text("Автоустановка доступна только в сборках с подписанным каналом обновлений.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
