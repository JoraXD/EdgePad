import SwiftUI

final class ModelInstaller: ObservableObject {
    static let shared = ModelInstaller()
    @Published private(set) var ready = false
    @Published private(set) var busy = true
    @Published private(set) var message = "Проверяю модели…"

    private init() {
        DispatchQueue.global(qos: .utility).async {
            let available = ModelResources.directory() != nil
            DispatchQueue.main.async {
                self.ready = available
                self.busy = false
                self.message = ""
            }
        }
    }

    func install() {
        guard !busy, !ready else { return }
        let alert = NSAlert()
        alert.messageText = "Скачать модели распознавания?"
        alert.informativeText = "Модели имеют отдельные некоммерческие исследовательские и образовательные условия, а не лицензию GPL. Скачивается оригинальный пакет RecognizeMe 1.9.0 (~100 МБ). Из него извлекаются только проверенные файлы моделей. Продолжая, ты принимаешь условия моделей."
        alert.addButton(withTitle: "Принять и скачать")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        message = "Скачиваю модели…"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config)
        session.downloadTask(with: ModelResources.packageURL) { url, response, error in
            defer { session.finishTasksAndInvalidate() }
            do {
                if let error { throw error }
                guard let url, let http = response as? HTTPURLResponse,
                      http.statusCode == 200, http.url?.scheme == "https" else {
                    throw URLError(.badServerResponse)
                }
                DispatchQueue.main.async { self.message = "Проверяю и распаковываю модели…" }
                try ModelResources.installPackage(url)
                DispatchQueue.main.async {
                    self.ready = true
                    self.busy = false
                    self.message = ""
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = "Не удалось установить модели: " + error.localizedDescription
                }
            }
        }.resume()
    }
}

struct ModelInstallView: View {
    @ObservedObject private var installer = ModelInstaller.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Модели распознавания", systemImage: "arrow.down.circle")
                .font(.headline)
            Text("Для входа по лицу нужны дополнительные модели (~100 МБ). Остальные функции EdgePad работают без них.")
                .font(.callout).foregroundStyle(.secondary)
            Link("Лицензии и условия", destination: URL(string: "https://github.com/JoraXD/EdgePad/tree/master/ThirdParty/RecognizeMe")!)
            if installer.busy {
                ProgressView(installer.message).controlSize(.small)
            } else {
                Button("Скачать модели") { installer.install() }
                    .buttonStyle(.borderedProminent)
                if !installer.message.isEmpty {
                    Text(installer.message).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
