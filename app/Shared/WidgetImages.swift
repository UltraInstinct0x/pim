import Foundation

/// What a widget's image source id may name inside the App Group container: one file under `widget-images/`, never a
/// path out of it. Pure, so the rules are tested without a simulator or WidgetKit.
nonisolated enum WidgetImageRules {
    /// The App Group container folder a widget's images are left in by the app.
    static let directoryName = "widget-images"
    /// The longest id a spec may carry, as GenuiWidget's own image-source limit is larger; the file name is shorter.
    static let maxLength = 128
    /// The most bytes one image file may have before it is refused (a widget's memory is tiny).
    static let maxBytes = 8 * 1024 * 1024

    /// The file name inside `widget-images/` for a source id, or nil when the id is unusable (empty, too long, or with
    /// anything but `[A-Za-z0-9._-]` in its last path component). A source like `assets/hero.png` names `hero.png`:
    /// only a base name is ever taken, so no id can step out of the folder.
    static func fileName(_ source: String) -> String? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
        guard !trimmed.contains("\\") else { return nil }
        let base = trimmed.split(separator: "/").last.map(String.init) ?? ""
        guard !base.isEmpty, base.count <= maxLength, !base.hasPrefix("."), !base.contains("..") else { return nil }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        guard base.allSatisfy({ allowed.contains($0) }) else { return nil }
        return base
    }

    /// The file URL in `container` for a source id, or nil when the id is unusable or there is no container.
    static func url(container: URL?, source: String) -> URL? {
        guard let container, let file = fileName(source) else { return nil }
        return container
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(file, isDirectory: false)
    }
}
