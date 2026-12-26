import Foundation
import Security

/// The sign-in, kept in this device's keychain.
nonisolated enum AccountStore {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: (Bundle.main.bundleIdentifier ?? "") + ".account"]
    }

    static func load() -> Account? {
        var found: CFTypeRef?
        let asked = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    static func save(_ account: Account) throws {
        clear()
        let item = query.merging([
            kSecValueData: try JSONEncoder().encode(account),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw PiError.refused("The sign-in couldn’t be saved (\(status)).") }
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
