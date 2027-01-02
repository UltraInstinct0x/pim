import CryptoKit
import Foundation

/// The pure rules of the HTML session widget snapshot pipeline: the canvas each Home Screen family is rendered at,
/// the file name inside the App Group, and the caps. Shared by the app (which renders and writes the PNGs) and the
/// widget extension (which reads them), and tested without a simulator.
nonisolated enum WidgetSnapshotRules {
    /// The folder inside the App Group container the PNGs and their index live in.
    static let directoryName = "widget-snapshots"
    /// The index file recording which source version and state revision each family's PNG shows.
    static let indexName = "index.json"
    /// The point size the widget's HTML is laid out at for each Home Screen family (its design canvas).
    static let small = CGSize(width: 170, height: 170)
    static let medium = CGSize(width: 360, height: 170)
    static let large = CGSize(width: 360, height: 380)
    /// Snapshots are captured at 3x, whatever the device's screen scale: 510×510, 1080×510, 1080×1140 pixels.
    static let pixelScale: CGFloat = 3
    /// The most one PNG may take (bytes); a bigger capture is refused and the Genui fallback draws instead.
    static let maxBytes = 6 * 1024 * 1024
    /// The most PNG files the App Group keeps, and the total bytes of all of them; the oldest renders go first.
    static let maxFiles = 64
    static let maxTotalBytes = 48 * 1024 * 1024
    /// The inset of the Genui fallback (and empty/missing notes) now that session widgets disable WidgetKit's own
    /// content margins so snapshots reach the widget's edge.
    static let fallbackPadding: CGFloat = 16
    /// The timer-lift probe generation the renderer writes into the index. A record from an older app (or without
    /// the field) is rendered once more so its DOM is probed for a timer after the app updates.
    static let probeVersion = 1

    /// The point size a Home Screen family's snapshot is laid out and captured at, or nil for an unknown family.
    static func size(for family: String) -> CGSize? {
        switch family {
        case "small": small
        case "medium": medium
        case "large": large
        default: nil
        }
    }

    /// The pixel size of a family's PNG (the canvas times the 3x capture scale).
    static func pixelSize(for family: String) -> CGSize? {
        guard let size = size(for: family) else { return nil }
        return CGSize(width: size.width * pixelScale, height: size.height * pixelScale)
    }

    /// `address` with the `#snapshot` fragment appended (replacing any other fragment): the fragment is client-side
    /// only and never reaches the signed host page's path or token, and the host page passes it to the widget's frame
    /// so the widget's HTML can switch to its full-bleed stylesheet (no padding, 100vw/100vh, no rounded card).
    static func snapshotAddress(_ address: URL) -> URL {
        guard var components = URLComponents(url: address.absoluteURL, resolvingAgainstBaseURL: true) else {
            return address
        }
        components.fragment = "snapshot"
        return components.url ?? address
    }

    /// The file name of `key`'s snapshot for `family`: `<host>-<id>-<family>.png` when both parts of the key are
    /// plain (letters, digits, `-`, `_`, at most 64 characters each), a SHA-256 name otherwise, so a key can never
    /// step outside the folder. `family` is one of the three fixed names; an unknown family names no file.
    static func fileName(key: String, family: String) -> String? {
        guard size(for: family) != nil else { return nil }
        let parts = key.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        func plain(_ part: String) -> Bool {
            !part.isEmpty && part.count <= 64 && part.allSatisfy { allowed.contains($0) }
        }
        if parts.count == 2, parts.allSatisfy(plain) {
            return "\(parts[0])-\(parts[1])-\(family).png"
        }
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        // "snap-~" (6) + 64 + "-" + family (max 6) + ".png" (4) = 81 characters, well inside the 255-byte file name limit.
        return "snap-~\(digest)-\(family).png"
    }

    /// The file name of the hidden-digits (masked) PNG kept beside a snapshot when a timer was lifted: the same name
    /// with `-mask` before `.png`. The full snapshot stays the family's main PNG, so a widget without the overlay
    /// (or an older build) always shows the untouched artwork.
    static func maskedFileName(key: String, family: String) -> String? {
        guard let name = fileName(key: key, family: family) else { return nil }
        return name.replacingOccurrences(of: ".png", with: "-mask.png")
    }
}

/// One source's rendered snapshots as the App Group index records them: the version and state revision drawn,
/// which families have a PNG (family → when it was rendered, milliseconds since 1970), and — when the renderer
/// lifted a countdown from the HTML — each family's timer overlay (drawn over that family's masked PNG).
nonisolated struct RenderedSnapshot: Codable, Equatable, Sendable {
    var version: Int
    var revision: Int
    var families: [String: Double]
    var overlays: [String: WidgetTimerOverlay]? = nil
    var probe: Int? = nil

    init(version: Int, revision: Int, families: [String: Double], overlays: [String: WidgetTimerOverlay]? = nil, probe: Int? = nil) {
        self.version = version
        self.revision = revision
        self.families = families
        self.overlays = overlays
        self.probe = probe
    }
}

/// What the widget draws for one family of a source: the full snapshot PNG, plus — when a timer was lifted — the
/// overlay and the hidden-digits PNG to draw under it. `overlay` and `masked` are either both present or both nil.
nonisolated struct SnapshotContent: Sendable {
    let image: Data
    let overlay: WidgetTimerOverlay?
    let masked: Data?
}

/// The App Group side of HTML session widget snapshots: the PNGs under
/// `widget-snapshots/<host>-<id>-<family>.png` and an `index.json` recording which version and state revision each
/// one shows. The app renders and writes them in the foreground from signed one-time URLs; the WidgetKit extension
/// only reads the PNG that matches the catalog source it draws (a stale PNG is never shown: the widget falls back to
/// the Genui view until the app renders the new state).
///
/// Everything is bounded: a PNG must carry the PNG signature and be at most `WidgetSnapshotRules.maxBytes`; at most
/// `maxFiles` files and `maxTotalBytes` are kept (the oldest renders go first); file names come from the source key
/// and family alone. Without the App Group container (a free Apple account has none) nothing is read or written.
nonisolated final class WidgetSnapshotStore: @unchecked Sendable {
    static let shared = WidgetSnapshotStore(
        container: WidgetStore.container,
        now: { Date.now },
        reloadWidgets: { SessionWidgetStore.reload() }
    )

    let container: URL?
    let now: @Sendable () -> Date
    let reloadWidgets: @Sendable () -> Void

    init(container: URL?, now: @escaping @Sendable () -> Date, reloadWidgets: @escaping @Sendable () -> Void) {
        self.container = container
        self.now = now
        self.reloadWidgets = reloadWidgets
    }

    /// The folder the snapshots live in, `widget-snapshots` inside the App Group container.
    var directoryURL: URL? {
        container?.appendingPathComponent(WidgetSnapshotRules.directoryName, isDirectory: true)
    }

    /// The index file in the snapshots folder.
    var indexURL: URL? {
        directoryURL?.appendingPathComponent(WidgetSnapshotRules.indexName, isDirectory: false)
    }

    /// The file `key`'s snapshot for `family` lives in.
    func imageURL(key: String, family: String) -> URL? {
        guard let directory = directoryURL, let name = WidgetSnapshotRules.fileName(key: key, family: family) else {
            return nil
        }
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    /// The hidden-digits PNG kept beside `key`'s `family` snapshot when a timer was lifted.
    func maskedImageURL(key: String, family: String) -> URL? {
        guard let directory = directoryURL, let name = WidgetSnapshotRules.maskedFileName(key: key, family: family) else {
            return nil
        }
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    // MARK: reading (the app renders, the widget extension draws)

    /// Every key's rendered record; an absent or unreadable index reads as none.
    func index() -> [String: RenderedSnapshot] {
        guard let url = indexURL, let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: RenderedSnapshot].self, from: data)) ?? [:]
    }

    /// One source's rendered record, if it has one.
    func rendered(key: String) -> RenderedSnapshot? {
        index()[key]
    }

    /// Whether `source`'s `family` snapshot must be rendered: snapshot mode, a supported family and a known canvas;
    /// either no PNG exists, or the index says it was drawn for another version/revision than the source's, or an
    /// older app rendered it before the timer probe existed.
    func needsRender(_ source: WidgetSource, family: String) -> Bool {
        guard source.usesSnapshot, source.families.contains(family),
              WidgetSnapshotRules.size(for: family) != nil,
              let url = imageURL(key: source.key, family: family) else { return false }
        guard let record = index()[source.key], record.version == source.version,
              record.revision == source.revision, record.families[family] != nil,
              (record.probe ?? 0) >= WidgetSnapshotRules.probeVersion else { return true }
        return !FileManager.default.fileExists(atPath: url.path)
    }

    /// The families of `source` that need a fresh render, in the manifest's order.
    func familiesToRender(_ source: WidgetSource) -> [String] {
        source.families.filter { needsRender(source, family: $0) }
    }

    /// What the widget draws for `source`'s `family`, only when it was drawn for this exact version and revision;
    /// nil when there is none or it is stale (the widget then draws its Genui fallback). The overlay and masked
    /// PNG are returned only together, when the index holds a valid overlay for this canvas and both files exist.
    func content(for source: WidgetSource, family: String) -> SnapshotContent? {
        guard source.usesSnapshot, source.families.contains(family),
              let url = imageURL(key: source.key, family: family),
              let record = index()[source.key], record.version == source.version,
              record.revision == source.revision, record.families[family] != nil,
              let image = try? Data(contentsOf: url) else { return nil }
        guard let canvas = WidgetSnapshotRules.size(for: family),
              let overlay = record.overlays?[family], overlay.valid(for: canvas),
              let maskedURL = maskedImageURL(key: source.key, family: family),
              let masked = try? Data(contentsOf: maskedURL) else {
            return SnapshotContent(image: image, overlay: nil, masked: nil)
        }
        return SnapshotContent(image: image, overlay: overlay, masked: masked)
    }

    /// The PNG data for `source`'s `family`, only when it was drawn for this exact version and revision; nil when
    /// there is none or it is stale (the widget then draws its Genui fallback).
    func imageData(for source: WidgetSource, family: String) -> Data? {
        content(for: source, family: family)?.image
    }

    /// The timer overlay recorded for `source`'s `family`, when it matches the source's exact version/revision and
    /// is valid for the family's canvas.
    func overlay(for source: WidgetSource, family: String) -> WidgetTimerOverlay? {
        guard source.usesSnapshot, source.families.contains(family),
              let record = index()[source.key], record.version == source.version,
              record.revision == source.revision, record.families[family] != nil,
              let canvas = WidgetSnapshotRules.size(for: family),
              let overlay = record.overlays?[family], overlay.valid(for: canvas) else { return nil }
        return overlay
    }

    /// The PNG data stored for `key`/`family` without checking a catalog revision (tests and diagnostics).
    func imageData(key: String, family: String) -> Data? {
        guard let url = imageURL(key: key, family: family) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// A PNG worth keeping: starts with the PNG signature and is within `maxBytes`.
    static func validPNG(_ data: Data) -> Bool {
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        return data.count >= magic.count && data.count <= WidgetSnapshotRules.maxBytes && Array(data.prefix(8)) == magic
    }

    // MARK: writing (the app)

    /// Stores `png` as `key`/`family` drawn for `version`/`revision`, and reloads the session widget timelines
    /// when it wrote. When the version/revision differs from what the index had, the other families' PNGs of that
    /// key (drawn for the older state) are removed first, so a widget never mixes two states. When `overlay` and a
    /// valid `maskedPNG` are given, the masked PNG is kept beside the snapshot and the overlay is recorded for the
    /// family; otherwise any old overlay/masked file for the family is dropped (the full snapshot stays). Refuses
    /// anything that is not a PNG within the size cap.
    @discardableResult
    func save(
        png: Data,
        key: String,
        family: String,
        version: Int,
        revision: Int,
        overlay: WidgetTimerOverlay? = nil,
        maskedPNG: Data? = nil
    ) -> Bool {
        guard let directory = directoryURL, let url = imageURL(key: key, family: family),
              Self.validPNG(png) else { return false }
        let canvas = WidgetSnapshotRules.size(for: family)
        let acceptedOverlay: (value: WidgetTimerOverlay, data: Data, url: URL)? = overlay.flatMap { value -> (value: WidgetTimerOverlay, data: Data, url: URL)? in
            guard let canvas, value.valid(for: canvas), let maskedPNG, Self.validPNG(maskedPNG),
                  let maskedURL = maskedImageURL(key: key, family: family) else { return nil }
            return (value, maskedPNG, maskedURL)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: url, options: .atomic)
            if let acceptedOverlay {
                do {
                    try acceptedOverlay.data.write(to: acceptedOverlay.url, options: .atomic)
                } catch {
                    // The index still holds the old record: drop the masked file so a reader never pairs the new
                    // full PNG with a stale hidden-digits PNG; without it content() falls back to the full snapshot.
                    try? FileManager.default.removeItem(at: acceptedOverlay.url)
                    return false
                }
            } else if let stale = maskedImageURL(key: key, family: family) {
                try? FileManager.default.removeItem(at: stale)
            }
        } catch {
            return false
        }
        var all = index()
        var record = all[key] ?? RenderedSnapshot(version: version, revision: revision, families: [:], probe: WidgetSnapshotRules.probeVersion)
        if record.version != version || record.revision != revision {
            for other in record.families.keys where other != family {
                removeFiles(key: key, families: [other])
            }
            record = RenderedSnapshot(version: version, revision: revision, families: [:], probe: WidgetSnapshotRules.probeVersion)
        }
        record.version = version
        record.revision = revision
        record.probe = WidgetSnapshotRules.probeVersion
        record.families[family] = now().timeIntervalSince1970 * 1000
        var overlays = record.overlays ?? [:]
        if let acceptedOverlay {
            overlays[family] = acceptedOverlay.value
        } else {
            overlays.removeValue(forKey: family)
        }
        record.overlays = overlays.isEmpty ? nil : overlays
        all[key] = record
        all = pruned(all)
        guard writeIndex(all) else {
            if let acceptedOverlay { try? FileManager.default.removeItem(at: acceptedOverlay.url) }
            return false
        }
        reloadWidgets()
        return true
    }

    /// Drops snapshots that no longer match the host's catalog: keys that left it, versions/revisions the source no
    /// longer has, and families the source no longer supports. Answers whether anything was removed.
    @discardableResult
    func keep(host: String, sources: [WidgetSource]) -> Bool {
        guard container != nil else { return false }
        let byKey = Dictionary(uniqueKeysWithValues: sources.map { ($0.key, $0) })
        let prefix = host + "/"
        var all = index()
        var changed = false
        for key in Array(all.keys) where key.hasPrefix(prefix) {
            guard let record = all[key] else { continue }
            guard let source = byKey[key],
                  record.version == source.version, record.revision == source.revision else {
                removeFiles(key: key, families: Array(record.families.keys))
                all.removeValue(forKey: key)
                changed = true
                continue
            }
            for family in Array(record.families.keys)
            where !source.families.contains(family) || WidgetSnapshotRules.size(for: family) == nil {
                removeFiles(key: key, families: [family])
                all[key]?.families.removeValue(forKey: family)
                all[key]?.overlays?.removeValue(forKey: family)
                changed = true
            }
            if all[key]?.overlays?.isEmpty == true { all[key]?.overlays = nil }
            if all[key]?.families.isEmpty == true {
                all.removeValue(forKey: key)
                changed = true
            }
        }
        guard changed else { return false }
        _ = writeIndex(all)
        return true
    }

    /// Forgets every snapshot of `host` (a signed-out account): its files go and its index entries with them.
    @discardableResult
    func forget(host: String) -> Bool {
        guard container != nil else { return false }
        let prefix = host + "/"
        var all = index()
        var changed = false
        for key in Array(all.keys) where key.hasPrefix(prefix) {
            if let record = all.removeValue(forKey: key) {
                removeFiles(key: key, families: Array(record.families.keys))
                changed = true
            }
        }
        guard changed else { return false }
        _ = writeIndex(all)
        return true
    }

    // MARK: storage

    private func removeFiles(key: String, families: [String]) {
        for family in families {
            if let url = imageURL(key: key, family: family) { try? FileManager.default.removeItem(at: url) }
            if let masked = maskedImageURL(key: key, family: family) { try? FileManager.default.removeItem(at: masked) }
        }
    }

    private func fileSize(key: String, family: String) -> Int {
        guard let url = imageURL(key: key, family: family) else { return 0 }
        var size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        if let masked = maskedImageURL(key: key, family: family) {
            size += (try? FileManager.default.attributesOfItem(atPath: masked.path)[.size] as? NSNumber)?.intValue ?? 0
        }
        return size
    }

    /// Drops the oldest rendered families until the file count (main PNGs plus their masked variants) and total bytes
    /// fit the caps.
    private func pruned(_ original: [String: RenderedSnapshot]) -> [String: RenderedSnapshot] {
        var all = original
        while true {
            let entries = all.flatMap { key, record in record.families.map { (key: key, family: $0.key, at: $0.value) } }
            let total = entries.reduce(0) { $0 + fileSize(key: $1.key, family: $1.family) }
            let maskedCount = entries.reduce(0) { count, entry in
                guard let masked = maskedImageURL(key: entry.key, family: entry.family),
                      FileManager.default.fileExists(atPath: masked.path) else { return count }
                return count + 1
            }
            guard entries.count + maskedCount > WidgetSnapshotRules.maxFiles || total > WidgetSnapshotRules.maxTotalBytes else {
                return all
            }
            guard let oldest = entries.min(by: { $0.at < $1.at }) else { return all }
            removeFiles(key: oldest.key, families: [oldest.family])
            all[oldest.key]?.families.removeValue(forKey: oldest.family)
            all[oldest.key]?.overlays?.removeValue(forKey: oldest.family)
            if all[oldest.key]?.overlays?.isEmpty == true { all[oldest.key]?.overlays = nil }
            if all[oldest.key]?.families.isEmpty == true { all.removeValue(forKey: oldest.key) }
        }
    }

    @discardableResult
    private func writeIndex(_ all: [String: RenderedSnapshot]) -> Bool {
        guard let directory = directoryURL, let url = indexURL else { return false }
        guard let data = try? JSONEncoder().encode(all) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
