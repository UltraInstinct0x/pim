import Foundation

/// The last screens, on disk, so the app opens with them: at once, and offline. The system may drop them.
nonisolated struct Cache {
    private let folder: URL

    init(account: Account) {
        folder = URL.cachesDirectory.appending(path: account.id == "legacy" ? "screens" : "screens-" + account.id)
    }

    func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        guard !name.contains("/"), let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Writes the value atomically. `guarded`: readable only while the device is unlocked (a draft, not a screen).
    func write(_ value: some Encodable, _ name: String, guarded: Bool = false) {
        guard !name.contains("/") else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let options: Data.WritingOptions = guarded
            ? [.atomic, .completeFileProtection]
            : [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: options)
    }

    func clear() {
        try? FileManager.default.removeItem(at: folder)
    }
}
