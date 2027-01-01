import SwiftUI
import ImageIO

private struct ClipPreview: View {
    let value: ClipPayload
    private var thumb: NSImage? {
        guard case .image(let data,_) = value,
              let src = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:88
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage:image,size:.zero)
    }
    private var symbol:String {
        switch value {
        case .image: return "photo"
        case .files(let urls): return urls.count == 1 ? "doc" : "doc.on.doc"
        case .text(let s): return s.hasPrefix("https://") || s.hasPrefix("http://") ? "link" : "text.alignleft"
        }
    }
    var body: some View {
        Group {
            if let thumb { Image(nsImage:thumb).resizable().scaledToFit() }
            else { Image(systemName:symbol).font(.system(size:16)).foregroundStyle(.secondary) }
        }.frame(width:36,height:36).background(.quaternary.opacity(0.52),in:RoundedRectangle(cornerRadius:9))
            .clipShape(RoundedRectangle(cornerRadius:9)).accessibilityHidden(true)
    }
}

private struct ClipSearch: NSViewRepresentable {
    @ObservedObject var model:Clipboard
    class Coordinator: NSObject, NSSearchFieldDelegate {
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { Clipboard.shared.query = field.stringValue }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Поиск в истории"
        field.controlSize = .large
        field.delegate = context.coordinator
        field.recentsAutosaveName = nil
        field.maximumRecents = 0
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }
    func updateNSView(_ field:NSSearchField,context:Context) {
        if field.stringValue != model.query { field.stringValue = model.query }
    }
}

struct ClipboardView: View {
    @ObservedObject var model: Clipboard
    private func row(_ record:ClipRecord,_ index:Int) -> some View {
        HStack(spacing:4) {
            Button { model.choose(record) } label: {
                HStack(spacing:10) {
                    ClipPreview(value:record.content)
                    Text(verbatim:record.content.display).lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    Text(record.time,style:.time).foregroundStyle(.secondary).font(.caption.monospacedDigit())
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { model.remove(record.id) } label: {
                Image(systemName:"xmark").font(.caption).frame(width:24,height:28)
            }.buttonStyle(.borderless).help("Удалить из истории").accessibilityLabel("Удалить из истории")
        }.padding(.leading,8).padding(.trailing,4).frame(height:50)
            .background(index == model.selected ? Color.accentColor.opacity(0.22) : .clear,in:RoundedRectangle(cornerRadius:12))
    }
    var body: some View {
        let choices = model.items
        VStack(spacing:10) {
            HStack {
                ClipSearch(model:model).frame(height:32)
                Button { model.close() } label: { Image(systemName:"xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Закрыть")
            }
            if choices.isEmpty {
                Spacer()
                Image(systemName:"doc.on.clipboard").font(.largeTitle).foregroundStyle(.secondary)
                Text(model.query.isEmpty ? "История пока пуста" : "Ничего не найдено").font(.headline)
                Text(model.query.isEmpty ? "Скопируй текст, изображение или файл." : "Попробуй другой запрос.")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing:3) {
                            ForEach(Array(choices.enumerated()),id:\.element.id) { index,entry in
                                row(entry,index).id(index)
                            }
                        }.padding(.trailing,6)
                    }.onChange(of:model.selected) { _,index in reader.scrollTo(index) }
                        .onChange(of:model.query) { _,_ in reader.scrollTo(0) }
                }
            }
            Divider()
            HStack {
                Text("↑ ↓  Выбор")
                Spacer()
                Text(model.copyOnly ? "↩  Скопировать" : "↩  Вставить")
                Text("Esc  Закрыть").padding(.leading,10)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,6)
        }.padding(16).frame(width:490,height:416).edgeGlass(24)
    }
}

struct ClipboardOptions: View {
    @ObservedObject var model: Clipboard
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(systemName:"doc.on.clipboard").font(.title2).frame(width:40,height:40).edgeGlass(13)
                VStack(alignment:.leading,spacing:3) {
                    Text("История буфера").font(.headline)
                    Text("В памяти · \(model.history.records.count) из \(model.limit)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("История буфера",isOn:$model.enabled).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            HStack {
                Text("⌘V").font(.system(size:15,weight:.medium)).frame(width:60,height:32).edgeGlass(10)
                Text("Нажми для обычной вставки. Удерживай, чтобы выбрать из истории.").fixedSize(horizontal:false,vertical:true)
            }
            Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:16) {
                GridRow {
                    Text("Хранить записей").fixedSize().accessibilityHidden(true)
                    Picker("Хранить записей",selection:$model.limit) {
                        ForEach([10,20,40,80],id:\.self) { Text("\($0)").tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:216,alignment:.leading)
                }
                GridRow {
                    Text("Удержание").accessibilityHidden(true)
                    HStack(spacing:12) {
                        Slider(value:$model.delay,in:0.22...0.80,step:0.02)
                            .accessibilityLabel("Удержание")
                            .accessibilityValue("\(Int((model.delay*1000).rounded())) мс")
                        Text("\(Int((model.delay*1000).rounded())) мс")
                            .monospacedDigit().frame(width:56).accessibilityHidden(true)
                    }
                }
            }.disabled(!model.enabled)
            Divider()
            Label("Текст, изображения и файлы",systemImage:"doc.on.doc").font(.headline)
            Text("История очищается при блокировке, сне, выключении функции и выходе. Копии с пометкой «конфиденциально» пропускаются. Обычный текст может содержать пароли.")
                .fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
            Text("Приложения из списка исключений в разделе «Система» пропускаются.").font(.callout)
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if model.enabled && (model.denied || !model.ready) {
                Text(model.denied ? "Разреши EdgePad доступ к буферу обмена в настройках конфиденциальности macOS." : "Для ⌘V нужен доступ к управлению Mac.")
                    .foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            HStack {
                Button("Очистить историю") { model.clear() }.disabled(model.history.records.isEmpty)
                Spacer()
                Button("Открыть историю") { model.show(copyOnly:true) }.disabled(!model.enabled)
            }
        }.padding(4).frame(minHeight:440)
    }
}
