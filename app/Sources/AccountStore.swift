import Foundation
import Security

/// The sign-in, kept in this device's keychain.
nonisolated enum AccountStore {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: (Bundle.main.bundleIdentifier ?? "") + ".account"]
    }

    static func load() throws -> [Account] {
        var found: CFTypeRef?
        let asked = query.merging([kSecReturnData: true]) { $1 }
        let status = SecItemCopyMatching(asked as CFDictionary, &found)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = found as? Data else {
            throw PiError.refused("Couldn’t read your sign-ins (\(status)).")
        }
        return try Account.decode(data)
    }

    /// Never delete a working sign-in before its replacement has been saved.
    static func save(_ accounts: [Account]) throws {
        let attributes: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(accounts),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PiError.refused("The sign-ins couldn’t be saved (\(status)).") }
    }
}
