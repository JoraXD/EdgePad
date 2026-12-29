import AppKit

protocol ClipboardStore {
    var types: [NSPasteboard.PasteboardType]? { get }
    func string(forType type:NSPasteboard.PasteboardType) -> String?
    func data(forType type:NSPasteboard.PasteboardType) -> Data?
    func files() -> [URL]?
    func put(_ payload:ClipPayload) -> Bool
}

extension NSPasteboard: ClipboardStore {
    func files() -> [URL]? {
        readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]
    }
    func put(_ value:ClipPayload) -> Bool {
        clearContents()
        switch value {
        case .files(let urls): return writeObjects(urls.map { $0 as NSURL })
        case .text(let s): return setString(s,forType:.string)
        case .image(let data,let type): return setData(data,forType:.init(type))
        }
    }
}

enum PasteboardIO {
    static func read(_ board:ClipboardStore, owner:String) -> ClipPayload? {
        guard let types = board.types,
              ClipHistory.canRead(types.map(\.rawValue),owner:owner) else { return nil }
        if types.contains(.fileURL) {
            guard let urls = board.files(),
                  !urls.isEmpty, urls.count <= 256, urls.allSatisfy({ $0.isFileURL }) else { return nil }
            return .files(urls)
        }
        if types.contains(.string), let text = board.string(forType:.string), !text.isEmpty {
            return .text(text)
        }
        for format in [NSPasteboard.PasteboardType.png,.tiff] where types.contains(format) {
            if let data = board.data(forType:format), data.count <= ClipHistory.itemLimit {
                return .image(data,format.rawValue)
            }
        }
        return nil
    }
    static func write(_ value:ClipPayload, to board:ClipboardStore) -> Bool { board.put(value) }
}
