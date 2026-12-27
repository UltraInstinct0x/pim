import Foundation

/// The last screens, on disk, so the app opens with them: at once, and offline. The system may drop them.
nonisolated enum Cache {
    private static var folder: URL { URL.cachesDirectory.appending(path: "screens") }

    static func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        guard let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func write(_ value: some Encodable, _ name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: options)
    }

    static func drop(_ name: String) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }
}
