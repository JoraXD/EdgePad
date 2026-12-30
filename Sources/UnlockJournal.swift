import Foundation

// Local, bounded diagnostic events. Callers must pass only fixed event labels
// and app-authored status messages, never credentials, face data or key content.
final class UnlockJournal: @unchecked Sendable {
    static let shared = UnlockJournal(directory: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/EdgePad", isDirectory: true))
    let url: URL
    private let directory: URL
    private let mutex = NSLock()
    private let limit: Int
    private let formatter = ISO8601DateFormatter()

    init(directory: URL, limit: Int = 128 * 1024) {
        self.directory = directory
        url = directory.appendingPathComponent("unlock.log")
        self.limit = limit
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    @discardableResult func record(_ event: String, _ detail: String = "") -> Bool {
        mutex.withLock {
            func singleLine(_ text: String) -> String {
                String(text.prefix(240)).replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
            }
            let line = "\(formatter.string(from: Date())) [\(singleLine(event))] \(singleLine(detail))\n"
            let bytes = Data(line.utf8)
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if fm.fileExists(atPath: url.path) {
                    let attrs = try fm.attributesOfItem(atPath: url.path)
                    guard attrs[.type] as? FileAttributeType == .typeRegular else { return false }
                    let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
                    if size + bytes.count > limit {
                        let previous = directory.appendingPathComponent("unlock.previous.log")
                        if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                        try fm.moveItem(at: url, to: previous)
                    }
                }
                if !fm.fileExists(atPath: url.path) {
                    guard fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
                }
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                try file.seekToEnd()
                try file.write(contentsOf: bytes)
                return true
            } catch { return false }
        }
    }
}

enum UnlockActivity: String {
    case idle, waiting, opening, recognizing, verifying, paused, finished
    var active: Bool { [.waiting, .opening, .recognizing, .verifying].contains(self) }
    var title: String {
        switch self {
        case .idle: return "Ожидаю блокировку"
        case .waiting: return "Готовлю проверку"
        case .opening: return "Запуск камеры"
        case .recognizing: return "Распознавание лица"
        case .verifying: return "Проверка входа"
        case .paused: return "Ожидание пробуждения"
        case .finished: return "Последняя попытка"
        }
    }
}
