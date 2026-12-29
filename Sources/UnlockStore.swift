import Foundation
import Security
import LocalAuthentication
import CryptoKit

// The classic login Keychain supports ad-hoc builds. Use its default app ACL.
// Never sync. Bind the item to the exact normalized profile loaded from Keychain.
// No generic password lookup, export, clipboard or defaults fallback.
enum UnlockStore {
    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ru.justsurp.EdgePad.lock-screen.v1",
        kSecAttrAccount as String: String(getuid()),
        kSecAttrSynchronizable as String: false
    ]
    private static func digest(_ profile: FaceProfile) -> Data {
        Data(SHA256.hash(data: profile.data))
    }
    static func acceptable(_ text: String) -> Bool {
        (1...128).contains(text.utf16.count) &&
            !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    static func add(_ text: String, for profile: FaceProfile) throws {
        guard profile.isAdaFace, acceptable(text), CurrentLock.snapshot() == .unlocked
        else { throw FaceStore.Failure.invalid }
        var record = digest(profile)
        defer { record.resetBytes(in: 0..<record.count) }
        for var unit in text.utf16 {
            withUnsafeBytes(of: &unit) { record.append(contentsOf: $0) }
        }
        var item = key
        item[kSecValueData as String] = record
        item[kSecAttrLabel as String] = "EdgePad · Разблокировка этого Mac"
        let status = SecItemAdd(item as CFDictionary, nil)
        item[kSecValueData as String] = nil
        guard status == errSecSuccess else { throw FaceStore.Failure.keychain(status) }
    }
    static func read(for profile: FaceProfile) -> Data? {
        guard profile.isAdaFace, CurrentLock.snapshot().isLocked else { return nil }
        var query = key
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              var record = item as? Data else { return nil }
        item = nil
        defer { record.resetBytes(in: 0..<record.count) }
        let hash = digest(profile)
        guard record.prefix(hash.count) == hash, record.count.isMultiple(of: 2),
              (2...256).contains(record.count - hash.count) else { return nil }
        return record.subdata(in: hash.count..<record.count)
    }
    static func remove() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw FaceStore.Failure.keychain(status)
        }
    }
}
