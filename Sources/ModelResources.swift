import Foundation
import CryptoKit

/// Preserve the independently licensed, locally obtained model files outside
/// the app bundle before Sparkle can replace it with a weights-free release.
enum ModelResources {
    private static let lock = NSLock()
    private static var checkedExternal: URL?
    private static let fm = FileManager.default

    private static var bundleDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("RecognizeMe", isDirectory: true)
    }
    private static var externalDirectory: URL? {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("EdgePad/RecognizeMe-1.9.0", isDirectory: true)
    }
    private static let allowedRoots = ["FacePrintArcFace.mlmodelc/", "AntiSpoofLiveness.mlmodelc/"]
    private static func entries() -> [(String, String)]? {
        guard let manifest = bundleDirectory?.appendingPathComponent("Licenses/SHA256SUMS"),
              let text = try? String(contentsOf: manifest, encoding: .utf8) else { return nil }
        var entries = [(String, String)]()
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 2, fields[0].count == 64,
                  fields[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
            let path = String(fields[1])
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
                  !path.split(separator: "/").contains("."),
                  allowedRoots.contains(where: { path.hasPrefix($0) }) ||
                    path == "manifest.json" || path == "calibration_lut.json" else { return nil }
            entries.append((String(fields[0]), path))
        }
        guard !entries.isEmpty, Set(entries.map { $0.1 }).count == entries.count else { return nil }
        return entries
    }

    private static func checksum(_ url: URL) throws -> String {
        let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard metadata.isRegularFile == true, metadata.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var digest = SHA256()
        while let block = try file.read(upToCount: 1024 * 1024), !block.isEmpty {
            digest.update(data: block)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func verify(_ directory: URL, entries: [(String, String)]) -> Bool {
        guard let root = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              root.isDirectory == true, root.isSymbolicLink != true,
              let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        let expected = Set(entries.map { $0.1 })
        var found = Set<String>()
        for case let file as URL in enumerator {
            guard let metadata = try? file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  metadata.isSymbolicLink != true else { return false }
            if metadata.isDirectory == true { continue }
            let prefix = directory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            let canonicalPath = file.resolvingSymlinksInPath().standardizedFileURL.path
            guard canonicalPath.hasPrefix(prefix), metadata.isRegularFile == true else { return false }
            let path = String(canonicalPath.dropFirst(prefix.count))
            guard expected.contains(path) else { return false }
            found.insert(path)
        }
        guard found == expected else { return false }
        return entries.allSatisfy { (try? checksum(directory.appendingPathComponent($0.1))) == $0.0 }
    }

    private static func hasBundledModels(_ url: URL) -> Bool {
        allowedRoots.allSatisfy { fm.fileExists(atPath: url.appendingPathComponent(String($0.dropLast())).path) }
    }

    /// Bundled models are protected by the app signature; external models
    /// must match the pinned manifest from the signed app before their use.
    static func directory() -> URL? {
        lock.withLock {
            if let bundled = bundleDirectory, hasBundledModels(bundled) { return bundled }
            if let checkedExternal { return checkedExternal }
            guard let external = externalDirectory, let entries = entries(), verify(external, entries: entries) else { return nil }
            checkedExternal = external
            return external
        }
    }

    static let packageURL = URL(string: "https://github.com/RyoShiori/RecognizeMe/releases/download/v1.9.0/RecognizeMe-1.9.0-arm64.pkg")!
    private static let packageHash = "819df9101ea1de6b9a2564b801117fd0267f1fafc414f138c4d20402613339a7"

    /// Extract only data from the pinned upstream package; never execute its installer.
    static func installPackage(_ package: URL) throws {
        guard let destination = externalDirectory, let manifest = entries() else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard try checksum(package) == packageHash else {
            throw NSError(domain: "EdgePad.Models", code: 1, userInfo: [NSLocalizedDescriptionKey: "Контрольная сумма пакета не совпала."])
        }
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".models-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let unpacked = staging.appendingPathComponent("unpacked")
        let models = staging.appendingPathComponent("models")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
        process.arguments = ["--expand-full", package.path, unpacked.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        let base = unpacked.appendingPathComponent("RecognizeMeApp.pkg/Payload/RecognizeMe.app/Contents/Resources")
        try fm.createDirectory(at: models, withIntermediateDirectories: false)
        for (_, path) in manifest {
            let fromModels = path.hasPrefix("FacePrintArcFace.mlmodelc/") || path == "calibration_lut.json"
            let source = (fromModels ? base.appendingPathComponent("Models") : base).appendingPathComponent(path)
            let target = models.appendingPathComponent(path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
        }
        guard verify(models, entries: manifest) else { throw CocoaError(.fileReadCorruptFile) }
        try lock.withLock {
            if verify(destination, entries: manifest) { checkedExternal = destination; return }
            guard !fm.fileExists(atPath: destination.path) else {
                throw NSError(domain: "EdgePad.Models", code: 2, userInfo: [NSLocalizedDescriptionKey: "Папка моделей уже существует, но не прошла проверку. Обратись в поддержку."])
            }
            try fm.moveItem(at: models, to: destination)
            checkedExternal = destination
        }
    }

    /// Called off the main thread before enabling Sparkle. Copy only pinned
    /// data, not the installer, application, or any of the user's profile.
    static func preserveBeforeUpdates() -> Bool {
        lock.withLock {
            guard let destination = externalDirectory, let entries = entries() else { return false }
            if verify(destination, entries: entries) {
                checkedExternal = destination
                return true
            }
            guard let bundled = bundleDirectory, hasBundledModels(bundled) else { return false }
            let parent = destination.deletingLastPathComponent()
            let staging = parent.appendingPathComponent(".models-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: staging) }
            do {
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                for (_, path) in entries {
                    let source = bundled.appendingPathComponent(path)
                    let target = staging.appendingPathComponent(path)
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: source, to: target)
                }
                guard verify(staging, entries: entries) else { return false }
                // Refuse to overwrite an unexpected existing directory.
                guard !fm.fileExists(atPath: destination.path) else { return false }
                try fm.moveItem(at: staging, to: destination)
                checkedExternal = destination
                return true
            } catch { return false }
        }
    }
}
