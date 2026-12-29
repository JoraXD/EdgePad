import Foundation
import Security
import LocalAuthentication

/// One non-synchronizing login keychain item for this Mac user. The classic
/// macOS keychain works for a locally signed app without a provisioning team.
enum FaceStore {
    enum Failure: Error { case keychain(OSStatus), invalid }
    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ru.justsurp.EdgePad.face-profile.v1",
        kSecAttrAccount as String: "local",
        kSecAttrSynchronizable as String: false,
    ]

    static func load(interactive: Bool = true) throws -> FaceProfile? {
        var query = key
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &item)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess else { throw Failure.keychain(code) }
        guard let data = item as? Data, let profile = FaceProfile(data: data) else { throw Failure.invalid }
        return profile
    }

    static func add(_ profile: FaceProfile) throws {
        var item = key
        item[kSecValueData as String] = profile.data
        item[kSecAttrLabel as String] = "EdgePad · Локальный профиль лица"
        let code = SecItemAdd(item as CFDictionary, nil)
        guard code == errSecSuccess else { throw Failure.keychain(code) }
    }

    // A cancelled or failed enrollment must leave the previous item intact.
    static func replaceLegacy(with profile: FaceProfile) throws {
        guard profile.isAdaFace, let previous = try load(), !previous.isAdaFace else {
            throw Failure.invalid
        }
        let changes = [kSecValueData as String: profile.data]
        let code = SecItemUpdate(key as CFDictionary, changes as CFDictionary)
        guard code == errSecSuccess else { throw Failure.keychain(code) }
    }

    static func remove() throws {
        let code = SecItemDelete(key as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw Failure.keychain(code) }
    }
}
