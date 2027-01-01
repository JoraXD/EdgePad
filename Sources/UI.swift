import SwiftUI

extension Zone {
    var tint: Color {
        switch self {
        case .light: return Color(red:1,green:0.76,blue:0.34)
        case .sound: return Color(red:0.42,green:0.81,blue:1)
        case .seek: return Color(red:0.50,green:0.92,blue:0.74)
        case .zoom: return Color(red:0.72,green:0.69,blue:1)
        case .undo,.cut,.marker: return .white
        }
    }
}

extension View {
    @ViewBuilder func edgeGlass(_ radius:CGFloat = 18) -> some View {
        if #available(macOS 26,*) {
            self.glassEffect(.regular,in:RoundedRectangle(cornerRadius:radius,style:.continuous))
        } else {
            self.background(.regularMaterial,in:RoundedRectangle(cornerRadius:radius))
        }
    }
}

struct Pad: View {
    @ObservedObject var model: Controller
    private var layout: PadLayout { model.pads[model.selected,model.selectedSurface] }
    private func region(_ zone:Zone,_ w:CGFloat,_ h:CGFloat) -> some View {
        let active = model.active == zone
        let selected = model.page == 2 && model.selection == zone
        let on = layout.enabled(zone,model.selected) && (zone != .seek || model.profiles[model.selected].enabled || layout.isCustom(zone,true) || layout.isCustom(zone,false))
        let color = on ? zone.tint : Color.white.opacity(0.60)
        let name = on ? layout.name(zone,model.selected) : zone.rawValue
        return Button {
            model.selection = zone
            model.page = 2
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(color.opacity(active ? 0.44 : selected ? 0.23 : on ? 0.11 : 0.04))
                RoundedRectangle(cornerRadius:12).strokeBorder(color.opacity(selected ? 1:0.28),lineWidth:selected ? 2:1)
                if zone.horizontal {
                    HStack(spacing:8) {
                        Image(systemName:"arrow.left")
                        Image(systemName:zone.symbol)
                        if w >= 115 { Text(name).lineLimit(1).minimumScaleFactor(0.65) }
                        Image(systemName:"arrow.right")
                    }.font(.system(size:12,weight:.medium))
                } else {
                    VStack(spacing:8) {
                        Image(systemName:"chevron.up").font(.caption2)
                        Image(systemName:zone.symbol).font(.system(size:16))
                        if zone.middle && w >= 45 {
                            Text(name).font(.system(size:11,weight:.medium)).lineLimit(1).minimumScaleFactor(0.62)
                        }
                        if !zone.middle || layout.action(zone,false,model.selected) != .off {
                            Image(systemName:"chevron.down").font(.caption2)
                        }
                    }
                }
            }.foregroundStyle(color).frame(width:max(1,w-5),height:max(1,h-5)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(zone.position + " · " + name + (on ? "" : " · выключено")).help("Настроить · " + zone.position)
    }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let left = w*layout.size(.light,model.editorWidth), right = w*layout.size(.sound,model.editorWidth)
            let top = h*layout.size(.zoom,model.editorWidth), bottom = h*layout.size(.seek,model.editorWidth)
            let mw = w-left-right, mh = h-top-bottom
            let first = mw*layout.first, second = mw*layout.second
            ZStack {
                region(.light,left,h).position(x:left/2,y:h/2)
                region(.sound,right,h).position(x:w-right/2,y:h/2)
                region(.zoom,mw,top).position(x:left+mw/2,y:top/2)
                region(.seek,mw,bottom).position(x:left+mw/2,y:h-bottom/2)
                region(.undo,first,mh).position(x:left+first/2,y:top+mh/2)
                region(.cut,second-first,mh).position(x:left+(first+second)/2,y:top+mh/2)
                region(.marker,mw-second,mh).position(x:left+(second+mw)/2,y:top+mh/2)
                if let p = model.location {
                    Circle().fill(.white).frame(width:13,height:13).shadow(radius:4)
                        .position(x:p.x*w,y:(1-p.y)*h).allowsHitTesting(false)
                }
            }
        }.frame(width:model.selectedSurface == .trackpad ? 390 : 230,height:model.selectedSurface == .trackpad ? 220 : 260).padding(6)
            .background(LinearGradient(colors:[Color(red:0.11,green:0.15,blue:0.21),Color(white:0.065)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:19))
            .edgeGlass(19)
    }
}

struct SettingsView: View {
    @ObservedObject var m: Controller

    private func option<T>(_ key: WritableKeyPath<SeekOptions,T>) -> Binding<T> {
        Binding(get: { m.profiles[m.selected][keyPath:key] }, set: { newValue in
            var opts = m.profiles[m.selected]
            opts[keyPath:key] = newValue
            m.profiles[m.selected] = opts
        })
    }

    var explanation: String {
        if m.testing { return "Проверка имитирует выбранный профиль. Звук, яркость и позиция остаются без изменений." }
        let opt = m.profiles[m.selected]
        if !opt.enabled { return "В этом профиле нижний край отключён. Яркость и громкость работают как обычно." }
        switch opt.route {
        case .auto:
            switch m.selected {
            case .general: return "Общие настройки действуют во всех приложениях без индивидуальных настроек."
            case .browser: return "Кликни по видео. Шаг стрелок зависит от сайта. Выбери плеер, чтобы вместо видео перематывать музыку."
            case .player: return "Музыка, Spotify и VLC используют автоматизацию. QuickTime и IINA получают стрелки, остальные — команду «Сейчас играет»."
            case .premiere,.resolve: return "Кликни по таймлайну. Медленное движение отправляет одиночные стрелки для точной работы по кадрам."
            }
        case .arrows: return "Кликни по плееру или таймлайну. Один шаг соответствует одному нажатию ← или →."
        case .system: return "Системная команда «Сейчас играет». Некоторые плееры меняют шаг или игнорируют её."
        default: return "Запусти выбранный плеер. При первом жесте разреши управление им в разделе «Автоматизация»."
        }
    }

    private var footer: String {
        if m.testing { return "Проверка · \(m.selected.title)" }
        switch m.page {
        case 6: return "Обработка на этом Mac"
        case 5: return "История очищается при блокировке"
        case 4: return "Правый клик по значку EdgePad открывает настройки"
        case 3: return "EdgePad \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"
        default: return "Профили переключаются автоматически"
        }
    }

    private var basic: some View {
        VStack(alignment:.leading,spacing:14) {
            Grid(horizontalSpacing:12,verticalSpacing:14) {
                GridRow {
                    Text("Ширина зон").gridColumnAlignment(.leading).help("Ширина по умолчанию для краёв без индивидуальной настройки")
                    Slider(value:Binding(get:{ m.editorWidth },set:{ m.editorWidth = $0 }),in:0.12...0.26,step:0.01)
                    Text("\(Int((100*m.editorWidth).rounded()))%").monospacedDigit().frame(width:40,alignment:.trailing)
                }
                GridRow {
                    Text("Скорость").help("Чувствительность жестов выбранного устройства")
                    Slider(value:Binding(get:{ m.editorGain },set:{ m.editorGain = $0 }),in:0.5...2.0,step:0.1)
                    Text(String(format:"%.1f×",m.editorGain)).monospacedDigit().frame(width:40,alignment:.trailing)
                }
                GridRow {
                    Text("Индикатор")
                    Picker("Индикатор",selection:$m.overlay) {
                        ForEach(Overlay.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).gridCellColumns(2)
                }
            }
            HStack(spacing:8) {
                IndicatorStatus(indicator:m.bezel, overlay:m.overlay)
                Spacer()
                Button { m.previewLevel(.light) } label: { Image(systemName:Zone.light.symbol).accessibilityLabel("Показать яркость") }
                Button { m.previewLevel(.sound) } label: { Image(systemName:Zone.sound.symbol).accessibilityLabel("Показать громкость") }
            }.controlSize(.small).disabled(m.overlay == .off)
            Divider()
            if m.selectedSurface == .magicMouse {
                Toggle("Жесты Magic Mouse",isOn:$m.mouseEnabled)
                Text("Удерживай \(m.hold.label) и проведи одним пальцем. Если палец уже на мыши, жест начнётся после движения. Тактильная отдача недоступна.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Toggle("Тактильная отдача",isOn:$m.haptics)
                        .help("При перемотке и по всей шкале громкости и яркости")
                    Spacer()
                    Button("Попробовать") {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime:.now)
                    }.controlSize(.small).disabled(!m.haptics)
                }
            }
            HStack {
                Toggle("Звук при изменении громкости",isOn:$m.clicks)
                Spacer()
                Button { m.feedback.preview() } label: {
                    Image(systemName:"speaker.wave.2").accessibilityLabel("Послушать щелчок")
                }.controlSize(.small).help("Послушать щелчок")
            }
        }.toggleStyle(.checkbox)
    }

    private var profiles: some View {
        let p = m.selected
        let config = m.profiles[p]
        let keys = config.route == .arrows || (config.route == .auto && (p.editor || p == .browser))
        return VStack(alignment:.leading,spacing:11) {
            HStack {
                Text("Настройки перемотки").font(.headline)
                Spacer()
                Button("Сбросить") { m.profiles.reset(p) }
                    .disabled(p != .general && !m.profiles.custom(p)).controlSize(.small)
                    .help(p == .general ? "Сбросить общий профиль" : "Использовать общие настройки")
            }
            HStack {
                Toggle("Перемотка",isOn:option(\.enabled))
                Spacer()
                Toggle("Ускорение",isOn:option(\.adaptive)).disabled(!config.enabled)
                    .help("Чем быстрее движение, тем больше шагов. Смена направления сбрасывает ускорение.")
            }.toggleStyle(.checkbox)
            Grid(horizontalSpacing:12,verticalSpacing:10) {
                GridRow {
                    Text("Управление").gridColumnAlignment(.leading)
                    Picker("Управление",selection:option(\.route)) {
                        ForEach(Route.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().gridCellColumns(2).frame(maxWidth:.infinity).controlSize(.small)
                }
                GridRow {
                    Text("Скорость")
                    Slider(value:option(\.speed),in:0.5...2,step:0.1)
                    Text(String(format:"%.1f×",config.speed)).monospacedDigit().frame(width:40,alignment:.trailing)
                }
                GridRow {
                    Text(keys ? "Шаг" : "Шаг плеера")
                    if keys {
                        Text(p.editor ? "По кадрам  ·  ←  →" : "Задаётся плеером  ·  ←  →")
                            .foregroundStyle(.secondary).gridCellColumns(2)
                    } else {
                        Picker("Шаг плеера",selection:option(\.seconds)) {
                            ForEach([2,5,10,15],id:\.self) { Text("\($0) с").tag($0) }
                        }.labelsHidden().pickerStyle(.segmented).gridCellColumns(2)
                    }
                }
            }.disabled(!config.enabled)
            Text(explanation).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    @FocusState private var sidebarFocus: Int?
    private let names = ["Отклик", "Перемотка", "Зоны жестов", "Система", "Строка меню", "Буфер обмена", "Вход по лицу"]
    private let symbols = ["slider.horizontal.3", "forward.end", "rectangle.split.3x1", "gearshape", "menubar.rectangle", "doc.on.clipboard", "faceid"]
    private let hints = [
        "Настрой чувствительность и обратную связь для устройства.",
        "Выбери, как нижний край управляет видео или музыкой.",
        "Выбери зону и назначь действия. Серым показаны отключённые зоны.",
        "Автозапуск, обновления и исключения для приложений.",
        "Выбери значки, которые будут собраны в меню EdgePad.",
        "Удерживай ⌘V, чтобы открыть историю копирования.",
        "Настрой профиль лица и разблокировку Mac."
    ]

    private func section(_ title:String, _ pages:[Int]) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.leading,11).padding(.bottom,3)
            ForEach(pages,id: \.self) { i in
                Button {
                    sidebarFocus = i
                    if m.page != i { m.page = i }
                } label: {
                    HStack(spacing:10) {
                        Image(systemName:symbols[i]).frame(width:18).foregroundStyle(Color.accentColor)
                        Text(names[i]).fontWeight(m.page == i ? .semibold : .regular)
                        Spacer()
                    }.padding(.horizontal,10).frame(height:34).contentShape(Rectangle())
                        .background(Color.accentColor.opacity(m.page == i ? 0.15 : 0),in:RoundedRectangle(cornerRadius:9))
                }.buttonStyle(.plain)
                    .focused($sidebarFocus, equals:i)
                    .focusEffectDisabled()
                    .overlay(alignment:.trailing) {
                        if sidebarFocus == i && m.page != i {
                            Image(systemName:"return").font(.caption).foregroundStyle(.secondary)
                                .padding(.trailing,10).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .accessibilityAddTraits(m.page == i ? .isSelected : [])
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack(spacing:8) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:36,height:36)
                Text("EdgePad").font(.system(size:20,weight:.semibold,design:.rounded))
            }.padding(.leading,4)
            section("Управление",[2,0,1])
            section("Возможности",[4,5,6])
            section("Приложение",[3])
            Spacer(minLength:0)
            Divider()
            Toggle("Жесты",isOn:$m.enabled).toggleStyle(.switch).controlSize(.small)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,10)
                .help("Включить или приостановить жесты на всех устройствах")
        }.padding(.horizontal,12).padding(.top,40).padding(.bottom,20)
            .frame(width:196).background(.regularMaterial)
    }

    private var gestureShortcut: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:10) {
                Text("Сочетание для жестов").font(.headline)
                Spacer(minLength:0)
                Text(m.hold.label).font(.system(size:15,weight:.medium))
                    .padding(.horizontal,9).frame(height:25)
                    .background(.quaternary,in:RoundedRectangle(cornerRadius:6))
                Button(m.recordingHold ? "Отмена" : "Изменить") {
                    if m.recordingHold { m.stopRecording() } else { m.recordHold() }
                }.disabled(m.permission.pending)
            }
            if m.recordingHold {
                Text(m.message ?? "Нажми нужные клавиши").foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal:false,vertical:true)
            } else {
                HStack {
                    Text("Для всех профилей и устройств").foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    if !m.hold.isStandard {
                        Button("Вернуть ⌘") {
                            m.stopRecording()
                            m.hold = .standard
                            m.message = nil
                        }.buttonStyle(.link)
                    }
                }
            }
        }.font(.callout).padding(12)
            .background(Color.accentColor.opacity(m.recordingHold ? 0.12 : 0.055),in:RoundedRectangle(cornerRadius:12))
    }

    private var device: some View {
        VStack(spacing:15) {
                gestureShortcut
                Picker("Профиль",selection:$m.selected) {
                    ForEach(Profile.allCases,id:\.self) { group in
                        Label(group.title,systemImage:group.icon).tag(group)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                HStack {
                    Picker("Устройство",selection:$m.selectedSurface) {
                        ForEach(InputSurface.allCases,id:\.self) { surface in
                            Text(surface.title).tag(surface)
                        }
                    }.labelsHidden().pickerStyle(.segmented)
                    Circle().fill(m.connected(m.selectedSurface) ? Color.green : Color.secondary).frame(width:7,height:7)
                    Text(m.connected(m.selectedSurface) ? "Подключено" : "Нет устройства").font(.caption).foregroundStyle(.secondary)
                }
                Pad(model:m)
                HStack {
                    Text(m.testing ? (m.message ?? m.levels) : "Удерживай \(m.hold.label) и проведи пальцем")
                        .font(.system(size:12)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button(m.testing ? "Завершить" : "Проверить") { m.testing.toggle() }
                        .disabled(m.recordingHold || (!m.enabled || !m.connected(m.selectedSurface) || (m.selectedSurface == .magicMouse && !m.mouseEnabled)) && !m.testing).controlSize(.small)
                }
        }.frame(width:402)
    }

    private var inspector: some View {
        VStack(alignment:.leading,spacing:18) {
            switch m.page {
            case 0:
                Text("Отклик устройства").font(.headline)
                basic
            case 1: profiles
            default:
                ZoneEditor(m:m)
                if m.selection == .seek {
                    Button("Настроить перемотку…") { m.page = 1 }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
            .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.primary.opacity(0.08)))
    }

    @ViewBuilder private func content(wide:Bool) -> some View {
        switch m.page {
        case 3: AppOptions(m:m).padding(20).edgeGlass()
        case 4: TraySettings(tray:Tray.shared).padding(18).edgeGlass()
        case 5: ClipboardOptions(model:Clipboard.shared).padding(18).edgeGlass()
        case 6: AccessOptions(model:BlinkSession.shared).padding(18).edgeGlass()
        default:
            if wide {
                HStack(alignment:.top,spacing:24) {
                    device
                    inspector.frame(minWidth:380)
                }
            } else {
                VStack(spacing:22) { device; inspector }
            }
        }
    }

    var body: some View {
        HStack(spacing:0) {
            sidebar
                .onChange(of:m.page) { _, page in
                    if sidebarFocus != nil { sidebarFocus = page }
                }
            Divider()
            VStack(alignment:.leading,spacing:0) {
                VStack(alignment:.leading,spacing:6) {
                    Text(names[m.page]).font(.system(size:26,weight:.bold))
                    Text(hints[m.page]).foregroundStyle(.secondary)
                }.padding(.horizontal,24).padding(.top,40).padding(.bottom,18)
                GeometryReader { area in
                    ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        permissionNotice
                        content(wide:area.size.width >= 854).frame(maxWidth:m.page < 3 ? 920 : 650)
                    }.frame(maxWidth:.infinity).padding(.horizontal,24).padding(.vertical,10)
                    }.id(m.page)
                }
                Divider()
                HStack {
                    Image(systemName:m.testing ? "hand.draw" : "info.circle")
                    Text(m.testing ? "Проверка без выполнения действий · " + m.selected.title : footer)
                    Spacer()
                    if !m.enabled { Text("Жесты на паузе") }
                    Button("Выйти") { NSApp.terminate(nil) }
                        .buttonStyle(.plain).help("Завершить EdgePad и остановить жесты")
                }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,24).frame(height:40)
            }.background(Color(nsColor:.windowBackgroundColor))
        }.ignoresSafeArea()
    }

    @ViewBuilder private var permissionNotice: some View {
            if m.permission.external {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Подтверди доступ в macOS и вернись в EdgePad.").font(.callout)
                    Spacer()
                    Button("Отмена") { m.cancelSettingsVisit() }.controlSize(.small)
                }.padding(11).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
            } else if !m.running || !m.access {
                HStack(spacing:10) {
                    Image(systemName: m.running ? "hand.raised" : "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(m.running ? (m.permissionMessage ?? "Разреши управление Mac. Если EdgePad нет в списке, добавь его через «+».") : "Нет сигнала от трекпада или Magic Mouse. Попробуй подключиться снова.")
                        .font(.callout).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                    VStack(spacing:6) {
                        Button(m.running ? "Настроить" : "Повторить") {
                            if m.running { m.permissions() } else { m.connect() }
                        }
                        if m.running {
                            Button("В Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                            }
                        }
                    }.controlSize(.small).disabled(m.permission.pending)
                }.padding(11).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
            }
    }
}

private class Feedback: ObservableObject {
    @Published var text = ""
    var zone: Zone = .sound
    var value: Double?
    var warning = false
}
private struct Indicator: View {
    @ObservedObject var f: Feedback
    var body: some View {
        HStack(spacing:13) {
            Image(systemName:f.warning ? "exclamationmark.circle" : f.zone.symbol)
                .font(.system(size:18)).foregroundStyle(f.warning ? Color.orange : f.zone.tint)
            VStack(alignment:.leading,spacing:6) {
                Text(f.text).font(.system(size:13,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                if let x = f.value {
                    GeometryReader { g in
                        ZStack(alignment:.leading) {
                            Capsule().fill(.white.opacity(0.18))
                            Capsule().fill(f.zone.tint).frame(width:g.size.width*x)
                        }
                    }.frame(height:4)
                }
            }
        }.padding(.horizontal,19).frame(width:264,height:60)
         .foregroundStyle(.white).background(.black.opacity(0.84),in:RoundedRectangle(cornerRadius:19))
    }
}
final class HUD {
    static let shared = HUD()
    private let f = Feedback()
    private let panel = NSPanel(contentRect:NSMakeRect(0,0,264,60),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private var hide: Timer?
    init() {
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView:Indicator(f:f))
    }
    func show(_ zone: Zone,_ text: String,_ level: Double?,_ warning: Bool) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse,$0.frame,false) }) ?? NSScreen.main else { return }
        f.zone = zone; f.value = level; f.warning = warning; f.text = text
        panel.setFrameOrigin(NSPoint(x:screen.frame.midX-132,y:screen.visibleFrame.minY+64))
        if !panel.isVisible { panel.orderFrontRegardless() }
        hide?.invalidate()
        hide = Timer.scheduledTimer(withTimeInterval: warning ? 1.8:0.85,repeats:false) { [weak self] _ in
            self?.panel.orderOut(nil)
        }
    }
}
