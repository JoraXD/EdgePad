import Foundation

/// Stable three-component release versions; never update to an older or beta build.
struct ReleaseVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ raw: String) {
        let version = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.count <= 9 && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }
    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
    var description: String { "\(major).\(minor).\(patch)" }
}

struct EdgePadRelease {
    static let api = URL(string: "https://api.github.com/repos/JoraXD/EdgePad/releases/latest")!
    static let releases = URL(string: "https://github.com/JoraXD/EdgePad/releases")!
    let version: ReleaseVersion
    let notes: String
    let url: URL

    private struct Wire: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let body: String?
    }

    /// The API is only for announcing releases. It cannot provide an install
    /// command or choose the update source; Sparkle validates signed updates.
    static func decode(_ data: Data) -> Self? {
        guard data.count <= 512 * 1024,
              let wire = try? JSONDecoder().decode(Wire.self, from: data),
              !wire.draft, !wire.prerelease,
              let version = ReleaseVersion(wire.tag_name),
              wire.tag_name == "v\(version)" || wire.tag_name == version.description else { return nil }
        return .init(version: version, notes: String((wire.body ?? "").prefix(1800)),
                     url: releases.appendingPathComponent("tag").appendingPathComponent(wire.tag_name))
    }
}
