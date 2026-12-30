import Foundation
import CryptoKit

@main enum ReleaseChecks {
    static func main() {
        precondition(ReleaseVersion("v1.12.12")! > ReleaseVersion("1.12.9")!)
        precondition(ReleaseVersion("2.0.0")! > ReleaseVersion("1.99.99")!)
        precondition(ReleaseVersion("1.12.12") == ReleaseVersion("v1.12.12"))
        for bad in ["1.12", "1.12.12-beta", "1..12", "-1.0.0", "999999999999.0.0", "1.0.0/../"] {
            precondition(ReleaseVersion(bad) == nil)
        }
        let good = Data(#"{"tag_name":"v1.12.12","draft":false,"prerelease":false,"body":"Changes","html_url":"https://evil.example/","assets":[{"browser_download_url":"https://evil.example/file"}]}"#.utf8)
        let release = EdgePadRelease.decode(good)!
        precondition(release.url.absoluteString == "https://github.com/JoraXD/EdgePad/releases/tag/v1.12.12")
        precondition(release.notes == "Changes")
        precondition(EdgePadRelease.decode(Data(#"{"tag_name":"v1.12.12","draft":true,"prerelease":false}"#.utf8)) == nil)
        precondition(EdgePadRelease.decode(Data(#"{"tag_name":"v1.12.12","draft":false,"prerelease":true}"#.utf8)) == nil)
        precondition(EdgePadRelease.decode(Data(#"{"tag_name":"v01.12.12","draft":false,"prerelease":false}"#.utf8)) == nil)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("EdgePad-Update-\(UUID())")
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data("model test".utf8)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let file = directory.appendingPathComponent("expected.bin")
        try! bytes.write(to: file)
        precondition(ModelResources.verify(directory, entries: [(digest, "expected.bin")]))
        try! Data("extra".utf8).write(to: directory.appendingPathComponent("extra.bin"))
        precondition(!ModelResources.verify(directory, entries: [(digest, "expected.bin")]))
        try! FileManager.default.removeItem(at: directory.appendingPathComponent("extra.bin"))
        try! Data("modified".utf8).write(to: file)
        precondition(!ModelResources.verify(directory, entries: [(digest, "expected.bin")]))
        print("Release checks passed: stable versions only, no untrusted asset URL.")
    }
}
