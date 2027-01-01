import SwiftUI

struct ZoneEditor: View {
    @ObservedObject var m: Controller
    var z:Zone { m.selection }
    var p:Profile { m.selected }
    var layout:PadLayout { m.pads[p,m.selectedSurface] }
    var fraction:Double {
        switch z {
        case .undo: return layout.first
        case .cut: return layout.second - layout.first
        case .marker: return 1-layout.second
        default: return layout.size(z,m.editorWidth)
        }
    }
    func line(_ positive:Bool) -> some View {
        let action = layout.action(z,positive,p)
        let custom = layout.isCustom(z,positive)
        let label:String
        switch action {
        case .standard:
            switch z {
            case .sound: label = positive ? "Громче" : "Тише"
            case .light: label = positive ? "Ярче" : "Темнее"
            case .seek: label = positive ? "Вперёд" : "Назад"
            default: label = z.rawValue
            }
        case .off: label = "Выкл."
        case .keys(let chord): label = custom ? chord.label : z.rawValue + "  " + chord.label
        }
        return HStack(spacing:9) {
            Text(z.arrow(positive)).font(.title3).frame(width:24)
            Text(m.recording == positive ? "Нажми клавиши…" : label).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            Button(m.recording == positive ? "Отмена" : custom && action != .off ? "Изменить сочетание" : "Назначить клавиши") {
                if m.recording == positive { m.stopRecording() } else { m.record(positive) }
            }
            Menu {
                Button("По умолчанию") { m.stopRecording(); m.pads[p,m.selectedSurface].set(z,positive,nil) }
                Button("Отключить") { m.stopRecording(); m.pads[p,m.selectedSurface].set(z,positive,.off) }
            } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).frame(width:35)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label(z.position,systemImage:z.symbol).font(.headline)
                Spacer()
                Button("Сбросить зону") {
                    m.stopRecording()
                    m.pads[p,m.selectedSurface].set(z,true,nil)
                    m.pads[p,m.selectedSurface].set(z,false,nil)
                    if z.middle { m.pads[p,m.selectedSurface].first = 1.0/3; m.pads[p,m.selectedSurface].second = 2.0/3 }
                    else { m.pads[p,m.selectedSurface].resetEdge(z) }
                }.controlSize(.small)
            }
            HStack {
                Text(z.horizontal ? "Высота" : "Ширина")
                Slider(value:Binding(get:{ fraction },set:{ m.pads[p,m.selectedSurface].resize(z,z == .marker ? 1-$0 : $0) }),
                       in:z.middle ? 0.18...0.64 : 0.10...0.30,step:0.01)
                Text("\(Int((fraction*100).rounded()))%").monospacedDigit().frame(width:40)
            }
            Divider()
            line(true)
            line(false)
            Divider()
            Text(m.recording != nil ? "Нажми сочетание один раз, например ⌘K. Esc — отмена." :
                "Жест в выбранном направлении выполнит назначенное сочетание. В меню «…» можно вернуть исходное действие.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct AppOptions: View {
    @ObservedObject var m: Controller
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Toggle("Запускать при входе в macOS",isOn:Binding(get:{ m.loginEnabled },set:{ m.launchAtLogin($0) }))
                .toggleStyle(.switch).controlSize(.small)
            if m.approval || m.loginError != nil {
                Button(m.approval ? "Подтвердить в настройках входа" : "Проверить объекты входа") { m.openLogin() }
                if let error = m.loginError { Text(error).font(.caption).lineLimit(2) }
            }
            Divider()
            UpdateOptions()
            Divider()
            HStack {
                Text("Исключения").font(.headline)
                Spacer()
                Menu("Добавить") {
                    Button("Выбрать приложение…") { m.addException() }
                    Divider()
                    ForEach(NSWorkspace.shared.runningApplications.filter {
                        $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0 != .current
                    }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id:\.processIdentifier) { app in
                        Button(app.localizedName ?? "Приложение") {
                            if let id = app.bundleIdentifier { m.pads.excluded[id.lowercased()] = app.localizedName ?? id }
                        }
                    }
                }.frame(width:118)
            }
            Text("В выбранных приложениях отключены жесты и история буфера.").font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing:6) {
                    if m.pads.excluded.isEmpty {
                        Text("Нет исключений").foregroundStyle(.secondary).padding(.top,13)
                    }
                    ForEach(m.pads.excluded.keys.sorted(),id:\.self) { id in
                        HStack {
                            Text(m.pads.excluded[id] ?? id).lineLimit(1).help(id)
                            Spacer()
                            Button { m.pads.excluded.removeValue(forKey:id) } label: {
                                Image(systemName:"minus.circle")
                            }.buttonStyle(.plain).help("Вернуть жесты")
                        }
                    }
                }.frame(maxWidth:.infinity)
            }.frame(height:80)
        }
    }
}
