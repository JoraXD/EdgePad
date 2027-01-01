import SwiftUI

private var trayAnimation: Animation? {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration:0.18)
}

struct TraySettings: View {
    @ObservedObject var tray: Tray

    private func appRow(_ entry: TrayEntry) -> some View {
        let pinned = tray.pins.contains(entry.bundle)
        let action = pinned ? "Убрать в трей" : "Оставить в строке меню"
        return HStack(spacing:10) {
            Image(nsImage:entry.icon).resizable().interpolation(.high)
                .frame(width:30,height:30).accessibilityHidden(true)
            Text(entry.name).lineLimit(1).help(entry.name)
            Spacer()
            Button { tray.pin(entry.bundle) } label: {
                Image(systemName:pinned ? "pin.fill" : "pin")
                    .font(.system(size:13,weight:.medium))
                    .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                    .frame(width:30,height:28).contentShape(Rectangle())
            }.buttonStyle(.borderless)
                .accessibilityLabel(action + " " + entry.name)
                .help(action).animation(trayAnimation,value:pinned)
        }.frame(height:40).padding(.horizontal,4)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:11) {
                Image(systemName:"menubar.rectangle").font(.system(size:19,weight:.medium))
                    .frame(width:38,height:38).edgeGlass(12)
                VStack(alignment:.leading,spacing:3) {
                    Text("Собирать значки в трее").font(.headline)
                    Text(tray.status).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                Toggle("Собирать значки в трее",isOn:Binding(get:{ tray.enabled },set:{ tray.toggle($0) }))
                    .labelsHidden().toggleStyle(.switch).disabled(!tray.supported)
            }
            Divider()
            if tray.enabled && tray.available {
                HStack {
                    Text("Оставить в строке меню").font(.headline)
                    Spacer()
                    if tray.scanning { ProgressView().controlSize(.small) }
                    Button { tray.refresh() } label: {
                        Image(systemName:"arrow.clockwise").frame(width:22,height:20)
                    }.buttonStyle(.borderless).disabled(tray.scanning)
                        .help("Обновить").accessibilityLabel("Обновить")
                }
                if tray.apps.isEmpty {
                    Spacer()
                    Image(systemName:tray.scanning ? "ellipsis" : "menubar.rectangle")
                        .font(.largeTitle).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(tray.apps) { entry in
                                appRow(entry)
                                if entry.id != tray.apps.last?.id { Divider().padding(.leading,44) }
                            }
                        }.padding(.trailing,8)
                    }
                }
                Divider()
                HStack {
                    Button(tray.expanded ? "Свернуть" : "Показать все") {
                        if tray.expanded { tray.collapse() } else { tray.reveal() }
                    }.help("Вернуть значки в строку меню на 12 секунд")
                    Spacer()
                    Button("Открыть трей") { tray.show() }.disabled(tray.expanded)
                }
            } else {
                Spacer()
                VStack(spacing:12) {
                    Image(systemName:"chevron.down.circle").font(.system(size:32,weight:.light))
                    Text("Клик по стрелке открывает трей.\nПравый клик открывает настройки EdgePad.")
                        .font(.callout).multilineTextAlignment(.center)
                }.foregroundStyle(.secondary).frame(maxWidth:.infinity)
                Spacer()
            }
        }.padding(4).frame(height:460)
    }
}

// One shared label keeps the grid stationary and the full name legible on hover.
final class TrayHighlight: ObservableObject {
    @Published var id: String?
    func hover(_ item: String, _ inside: Bool) {
        if inside { id = item }
        else if id == item { id = nil }
    }
}

private struct IconPress: ButtonStyle {
    let hovered: Bool
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : hovered ? 1.09 : 1)
            .frame(width:52,height:52)
            .background(.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.085 : 0),
                        in:RoundedRectangle(cornerRadius:15,style:.continuous))
            .contentShape(Rectangle())
            .animation(trayAnimation,value:hovered)
            .animation(trayAnimation,value:configuration.isPressed)
    }
}

struct TrayGrid: View {
    @ObservedObject var tray: Tray
    @ObservedObject var highlight: TrayHighlight

    private func tile(_ entry: TrayEntry) -> some View {
        Button { tray.reveal(entry) } label: {
            Image(nsImage:entry.icon).resizable().interpolation(.high).frame(width:43,height:43)
        }
        .buttonStyle(IconPress(hovered:highlight.id == entry.id))
        .onHover { highlight.hover(entry.id,$0) }
        .help(entry.title).accessibilityLabel(entry.title)
        .contextMenu {
            Button { tray.pin(entry.bundle) } label: {
                Label("Оставить в строке меню",systemImage:"pin")
            }
        }
    }

    private func grid(_ entries: [TrayEntry], _ layout: TrayLayout) -> some View {
        VStack(spacing:0) {
            ForEach(0..<layout.rows,id:\.self) { row in
                HStack(spacing:0) {
                    ForEach(entries[layout.range(row)]) { entry in tile(entry) }
                }
            }
        }.frame(maxWidth:.infinity)
    }

    private func control(_ symbol:String,_ label:String,_ hint:String? = nil,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:13,weight:.medium))
                .frame(width:28,height:28).contentShape(Circle())
        }.buttonStyle(.borderless).buttonBorderShape(.circle)
            .accessibilityLabel(label).help(hint ?? label)
    }

    var body: some View {
        let entries = tray.hidden
        let layout = TrayLayout(count:entries.count)
        let selected = entries.first { $0.id == highlight.id }
        VStack(spacing:9) {
            if entries.isEmpty {
                Text(tray.status).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(height:54)
            } else if layout.rows > layout.visibleRows {
                ScrollView { grid(entries,layout) }.frame(height:CGFloat(layout.visibleRows)*52)
            } else {
                grid(entries,layout)
            }
            HStack(spacing:6) {
                Text(selected?.title ?? layout.label)
                    .font(.system(size:12,weight:.medium))
                    .foregroundStyle(selected == nil ? Color.secondary : Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.82)
                    .contentTransition(.opacity)
                    .animation(trayAnimation,value:selected?.id).padding(.leading,7)
                Spacer(minLength:0)
                HStack(spacing:3) {
                    control("menubar.rectangle","Показать все","Показать все значки на 12 секунд") { tray.reveal() }
                    if tray.scanning {
                        ProgressView().controlSize(.small).frame(width:28,height:28)
                    } else {
                        control("arrow.clockwise","Обновить") { tray.refresh() }
                    }
                    control("gearshape","Настройки EdgePad") {
                        Controller.shared.page = 4
                        tray.settings()
                    }
                }.padding(.horizontal,4).padding(.vertical,2).edgeGlass(18)
            }.padding(.trailing,2)
        }.padding(12).frame(width:layout.width).fixedSize(horizontal:false,vertical:true)
    }
}
