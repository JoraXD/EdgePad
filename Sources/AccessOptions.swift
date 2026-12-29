import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct AccessOptions: View {
    @ObservedObject var model: BlinkSession
    enum Page: String, CaseIterable {
        case face = "Лицо"
        case unlock = "Замок"
        case learn = "Обучение"
        case test = "Проверка"
        case results = "Итоги"
    }
    private final class Navigation: ObservableObject {
        @Published var page: Page = .face
        @Published var kind = TrialKind.day
        @Published var ask: Confirmation?
        @Published var fileError = false
    }
    @StateObject private var nav = Navigation()

    enum Confirmation: String, Identifiable {
        case train = "Обучить модель и начать новую серию?"
        case erase = "Удалить модель и статистику?"
        case counters = "Обнулить статистику?"
        case upgrade = "Перейти на RecognizeMe?"
        case profile = "Удалить профиль лица?"
        case samples = "Удалить собранные образцы?"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .erase: "Профиль лица останется в Связке ключей."
            case .train:
                "При успешном обучении текущая модель и счётчики будут заменены. Сохрани нужные итоги в CSV заранее."
            case .counters: "Счётчики всех сценариев будут очищены. Профиль и модель останутся."
            case .samples: "Исчезнут только примеры для следующего обучения."
            case .upgrade: "После успешной записи новый профиль заменит старый. Модель обучения, примеры и статистика сбросятся. При отмене всё сохранится."
            case .profile: "Также удалятся пароль автовхода EdgePad, модель, примеры обучения и статистика."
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
    private func export() {
        nav.fileError = false
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "EdgePad-Results.csv"
        let summary = model.log.csv(trained: model.trained, recognize: model.hasProfile && !model.legacyProfile)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try summary.write(to: url, atomically: true, encoding: .utf8) } catch { nav.fileError = true }
    }
    private var headline: String {
        switch model.status {
        case .matched, .registered, .failed, .done, .mismatch, .blocked: model.status.instruction
        default: model.hasProfile ? "Профиль на этом Mac" : "Добавь лицо в EdgePad"
        }
    }
    private var classifierTitle: String {
        if model.brokenStore { return "Модель недоступна" }
        return model.trained ? "Свет и Core ML" : "Отклик на свет"
    }
    private var cameraButton: some View {
        Button("Разрешения камеры") { openSettings("com.apple.preference.security?Privacy_Camera") }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Проверка лица", systemImage: "person.crop.rectangle").font(.headline)
                Spacer()
                if model.running || model.confirming {
                    Button("Остановить") { model.cancel() }.controlSize(.small)
                } else {
                    Label("Камера выключена", systemImage: "video.slash").font(.caption).foregroundStyle(
                        .secondary)
                }
            }
            Picker("Проверка лица", selection: $nav.page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.small)
            .disabled(model.running || model.confirming || model.fitting)
            if model.waitingForWindow {
                Spacer()
                Image(systemName: "video.slash")
                    .font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
                Text(model.needsResume ? "Можно продолжить" : "Возвращаюсь к камере…")
                    .font(.title3.weight(.semibold))
                if model.needsResume {
                    Text("Камера выключена. Нажми «Продолжить», пока действует подтверждение.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Продолжить") { model.resumeCamera() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            } else if model.running {
                Spacer()
                BlinkPrompt(model: model)
                Spacer()
                Text("Камера отключится при выходе из окна EdgePad.").font(.callout).foregroundStyle(.secondary)
            } else {
                switch nav.page {
                case .face: profile
                case .unlock: FaceUnlockView(model: model)
                case .learn: training
                case .test: trial
                case .results: results
                }
            }
        }.padding(4).frame(height: 490)
            .onDisappear { model.cancel() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) {
                _ in
                if model.session != nil { model.cancel() }
            }
            .alert(item: $nav.ask) { item in
                let action: () -> Void = {
                    switch item {
                    case .train: model.fitModel()
                    case .erase: model.clearStudy()
                    case .counters: model.clearLog()
                    case .samples: model.discardTraining()
                    case .profile: model.begin(.remove)
                    case .upgrade: model.begin(.upgrade)
                    }
                }
                return Alert(
                    title: Text(item.rawValue), message: Text(item.detail),
                    primaryButton: .destructive(Text(item == .train ? "Обучить" : item == .upgrade ? "Продолжить" : "Удалить"), action: action),
                    secondaryButton: .cancel(Text("Отмена")))
            }
    }

    private var profile: some View {
        VStack(spacing: 12) {
            Spacer()
            let success = [EyeTracking.Status.matched, .registered, .done].contains(model.status)
            Image(systemName: success ? "checkmark.circle.fill" : "faceid")
                .font(.system(size: 44, weight: .light)).foregroundStyle(success ? Color.mint : Color.secondary)
            Text(model.confirming ? "Ожидаю подтверждения macOS" : headline).font(.title3.weight(.semibold))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text(model.legacyProfile ? "Профиль Vision" :
                "RecognizeMe · AdaFace и проверка живого лица")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if model.confirming {
                ProgressView().controlSize(.small)
            } else {
                if needsPermission {
                    cameraButton
                } else {
                    Button(model.hasProfile ? "Сравнить лицо" : "Создать профиль") {
                        model.begin(model.hasProfile ? .compare : .enroll)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                if model.legacyProfile && !needsPermission {
                    Button("Перейти на RecognizeMe") { nav.ask = .upgrade }.buttonStyle(.link)
                }
                HStack(spacing: 16) {
                    if !needsPermission { Button("Только моргание") { model.begin() } }
                    if model.hasProfile { Button("Удалить профиль", role: .destructive) { nav.ask = .profile } }
                }.buttonStyle(.link).font(.callout)
            }
            Spacer()
            Text(
                model.hasProfile
                    ? "\(classifierTitle). При сравнении фон меняет оттенок. Для замеров выбери «Проверка»."
                    : "Сначала создай профиль. Для проверки фото и видео открой «Обучение»."
            )
            .font(.callout).frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                horizontal: false, vertical: true)
            Text("Шаблон хранится в Связке ключей. Видео не записывается. Автовход настраивается во вкладке «Замок».")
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

    private var training: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.trained ? "Новая модель" : "Настройка Core ML").font(.headline)
                Spacer()
                Text("\(model.training.count) / \(TrainingSet.perKind * TrainingSet.kinds.count)")
                    .monospacedDigit()
            }
            Text(
                "Выбери источник и покажи камере одно лицо. Фон плавно меняет цвет. Меняй освещение и материалы между попытками."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(TrainingSet.kinds, id: \.self) { item in
                let n = model.training.count(item)
                HStack {
                    Text(item.title)
                    Spacer()
                    Text("\(n) / \(TrainingSet.perKind)").foregroundStyle(.secondary).monospacedDigit()
                    Button(n == TrainingSet.perKind ? "Готово" : "Замер") {
                        model.begin(.train, study: .train(item))
                    }.frame(width: 74).disabled(n >= TrainingSet.perKind || model.fitting || needsPermission)
                        .accessibilityLabel("Замер · " + item.title)
                }.frame(height: 25)
            }
            if needsPermission {
                cameraButton
            } else if let message = model.trainingMessage {
                Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            } else if case .failed(let reason) = model.status {
                Text(reason).foregroundStyle(.orange).font(.callout).fixedSize(
                    horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Text(
                "До обучения образцы хранятся в памяти. После него остаются только модель и счётчики на этом Mac."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Сбросить образцы") { nav.ask = .samples }
                    .disabled(model.training.count == 0 || model.fitting)
                Spacer()
                if model.fitting { ProgressView().controlSize(.small) }
                Button("Обучить модель") {
                    if !model.log.empty || model.trained || model.brokenStore {
                        nav.ask = .train
                    } else {
                        model.fitModel()
                    }
                }.buttonStyle(.borderedProminent).disabled(!model.training.ready || model.fitting)
            }
        }
    }

    private var trial: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Сценарий", selection: $nav.kind) {
                ForEach(TrialKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            HStack {
                Text(classifierTitle)
                Spacer()
                Text("\(model.log[nav.kind].completed) / \(nav.kind.target)").monospacedDigit()
            }.foregroundStyle(.secondary).font(.callout)
            ProgressView(value: min(1, Double(model.log[nav.kind].completed) / Double(nav.kind.target)))
            if let result = model.lastResult, model.lastKind == nav.kind {
                let error = result.conclusive && ((result == .match) != nav.kind.owner)
                HStack {
                    Image(systemName: error ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(error ? Color.orange : Color.secondary)
                    Text(error && !nav.kind.owner ? "Ложное совпадение" : result.title).font(.headline)
                    Spacer()
                    if let s = model.lastDuration { Text(String(format: "%.1f с", s)).monospacedDigit() }
                }
                if let report = model.report { diagnostics(report) }
                if case .failed(let reason) = model.status {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Spacer()
                Image(systemName: "viewfinder").font(.system(size: 36, weight: .light))
                    .frame(maxWidth: .infinity).foregroundStyle(.secondary)
                Text(
                    model.hasProfile
                        ? "Выбери сценарий до старта. Покажи одно лицо. Сначала фон поменяет цвет, затем могут появиться задания."
                        : "Создай профиль в разделе «Лицо»."
                )
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                if case .failed(let reason) = model.status {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if needsPermission {
                cameraButton
            } else if model.brokenStore {
                Button("К настройке Core ML") { nav.page = .learn }
            } else if !model.hasProfile {
                Button("К профилю") { nav.page = .face }
            } else {
                Button("Начать проверку") { model.begin(.compare, study: .trial(nav.kind)) }
                    .buttonStyle(.borderedProminent).controlSize(.large).frame(maxWidth: .infinity)
            }
            Text(
                "Сценарий нужен только для подсчёта ошибок. Используй новые примеры и получи согласие других участников."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func diagnostics(_ report: ProbeReport) -> some View {
        let f = report.features
        let signal = f.periodicity.map { String(format: "%.2f", $0) } ?? "—"
        let motion = f.motion.map { String(format: "%.2f пкс", $0) } ?? "—"
        let decision = report.modelAccepted.map { $0 ? "Человек" : "Поверхность" } ?? "Без модели"
        return VStack(spacing: 6) {
            metric("Отклик на свет", f.responds ? "Есть" : "Слабый")
            metric("Core ML", decision)
            metric("Яркость кадра", String(format: "%.0f / 255", f.light))
            metric("Блики", String(format: "%.1f %%", 100 * f.reflection))
            metric("Локальное движение", motion)
            metric("Периодичность цвета", signal)
        }.font(.callout).monospacedDigit().padding(10).background(
            .quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func metric(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(classifierTitle).font(.headline)
                Spacer()
                Button("Экспорт CSV") { export() }.controlSize(.small).disabled(
                    model.log.empty || model.brokenStore)
            }
            Grid(horizontalSpacing: 9, verticalSpacing: 9) {
                GridRow {
                    Text("Сценарий").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(
                        .leading)
                    Text("Готово").gridColumnAlignment(.trailing)
                    Text("Ошибки").gridColumnAlignment(.trailing)
                    Text("Среднее").gridColumnAlignment(.trailing)
                }.foregroundStyle(.secondary)
                ForEach(TrialKind.allCases, id: \.self) { item in
                    let row = model.log[item]
                    GridRow {
                        Text(item.title).lineLimit(1).minimumScaleFactor(0.85)
                        Text("\(row.completed)")
                        Text(row.errorRate(item).map { String(format: "%.1f%%", $0 * 100) } ?? "—")
                            .foregroundStyle(!item.owner && row.matched > 0 ? Color.orange : Color.primary)
                        Text(row.average.map { String(format: "%.1f с", $0) } ?? "—")
                    }
                }
            }.font(.callout).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            let skipped = TrialKind.allCases.reduce(0) { $0 + model.log[$1].excluded }
            Text("Пропущено \(skipped) · сбои, отмены и тайм-ауты").font(.callout)
            let errors = TrialKind.allCases.filter { !$0.owner }.reduce(0) { $0 + model.log[$1].matched }
            if errors > 0 {
                Label("Ложные совпадения · \(errors)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.callout.weight(.medium))
            } else if model.log.empty {
                Text("Начни серию в разделе «Проверка».").font(.callout).foregroundStyle(.secondary)
            }
            Text(
                "Для владельца ошибка означает отказ, для остальных сценариев — совпадение. Ноль ошибок не гарантирует защиту."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if nav.fileError { Text("Не удалось сохранить CSV").foregroundStyle(.orange) }
            Spacer(minLength: 0)
            HStack {
                Button("Очистить итоги") { nav.ask = .counters }.disabled(model.log.empty)
                Spacer()
                Button("Сбросить модель и итоги") { nav.ask = .erase }
            }.controlSize(.small)
        }
    }
}
