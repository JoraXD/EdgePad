import AVFoundation
import SwiftUI

struct AccessOptions: View {
    @ObservedObject var model: BlinkSession
    @ObservedObject private var controller = Controller.shared
    @ObservedObject private var assets = ModelInstaller.shared

    enum Page: String, CaseIterable {
        case face = "Лицо"
        case unlock = "Разблокировка"
    }
    private final class Navigation: ObservableObject {
        @Published var page: Page = .face
        @Published var ask: Confirmation?
    }
    @StateObject private var nav = Navigation()

    enum Confirmation: String, Identifiable {
        case upgrade = "Обновить профиль лица?"
        case profile = "Удалить профиль лица?"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .upgrade: "Новый профиль заменит старый только после успешной регистрации."
            case .profile: "Будет также отключена разблокировка и удалён сохранённый пароль EdgePad."
            }
        }
    }

    private var needsPermission: Bool {
        [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
    }
    private func openSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:" + pane) else { return }
        model.settingsUnavailable = !NSWorkspace.shared.open(url)
    }
    private var headline: String {
        switch model.status {
        case .registered, .failed, .mismatch, .blocked: model.status.instruction
        default: model.hasProfile ? "Лицо зарегистрировано" : "Добавь лицо в EdgePad"
        }
    }
    private var cameraButton: some View {
        Button("Разрешения камеры") { controller.permissions(camera: true) }
            .disabled(controller.permission.pending)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Вход по лицу", systemImage: "faceid").font(.headline)
                Spacer()
                if model.running || model.confirming {
                    Button("Остановить") { model.cancel() }.controlSize(.small)
                }
            }
            Picker("Вход по лицу", selection: $nav.page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.regular)
            .disabled(model.running || model.confirming)
            if model.waitingForWindow {
                Spacer()
                Image(systemName: "video.slash")
                    .font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
                Text(model.needsResume ? "Можно продолжить" : "Возвращаюсь к камере…")
                    .font(.title3.weight(.semibold))
                if model.needsResume {
                    Text("Камера выключена. Нажми «Продолжить», пока действует подтверждение.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Продолжить") { model.resumeCamera() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else { ProgressView().controlSize(.small) }
                Spacer()
            } else if model.running {
                Spacer()
                BlinkPrompt(model: model)
                Spacer()
                Text("Камера отключится при выходе из окна EdgePad.").font(.callout).foregroundStyle(.secondary)
            } else {
                switch nav.page {
                case .face:
                    if !assets.ready {
                        Spacer()
                        ModelInstallView()
                        if model.hasProfile {
                            Button("Удалить профиль", role: .destructive) { nav.ask = .profile }
                                .buttonStyle(.link)
                        }
                        Spacer()
                    } else { profile }
                case .unlock: FaceUnlockView(model: model)
                }
            }
        }.padding(4).frame(height: 460)
            .onChange(of: nav.page) { previous, current in
                if previous == .unlock && current != .unlock {
                    FaceUnlock.shared.cancelSetup()
                    FaceUnlock.shared.stopTest()
                }
            }
            .alert(item: $nav.ask) { item in
                Alert(
                    title: Text(item.rawValue), message: Text(item.detail),
                    primaryButton: .destructive(Text(item == .upgrade ? "Продолжить" : "Удалить")) {
                        model.begin(item == .upgrade ? .upgrade : .remove)
                    },
                    secondaryButton: .cancel(Text("Отмена")))
            }
    }

    private var profile: some View {
        VStack(spacing: 12) {
            Spacer()
            let success = model.hasProfile && !model.legacyProfile
            Image(systemName: success ? "checkmark.circle.fill" : "faceid")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(success ? Color.mint : Color.secondary)
            Text(model.confirming ? "Ожидаю подтверждения macOS" : headline)
                .font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(model.legacyProfile ? "Для разблокировки обнови профиль." :
                model.hasProfile ? "Профиль готов для разблокировки Mac." : "Зарегистрируй лицо, чтобы настроить разблокировку.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if model.confirming {
                ProgressView().controlSize(.small)
            } else {
                if model.hasProfile && !model.legacyProfile {
                    Button("Настроить разблокировку") { nav.page = .unlock }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else if needsPermission {
                    cameraButton
                } else if model.legacyProfile {
                    Button("Обновить профиль") { nav.ask = .upgrade }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button("Создать профиль") { model.begin(.enroll) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
                if model.hasProfile {
                    Button("Удалить профиль", role: .destructive) { nav.ask = .profile }
                        .buttonStyle(.link).font(.callout)
                }
            }
            Spacer()
            Text("Профиль хранится локально в Связке ключей. Видео не записывается.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            Button {
                openSettings("com.apple.Touch-ID-Settings.extension")
            } label: {
                HStack {
                    Label("Touch ID и пароль", systemImage: "touchid")
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                }.contentShape(Rectangle()).padding(.horizontal, 6).padding(.vertical, 3)
            }.controlSize(.large).disabled(model.confirming)
            if model.settingsUnavailable { Text("Открой системные настройки вручную.").font(.caption) }
        }
    }
}
