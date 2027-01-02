import Foundation
#if canImport(GenuiWidget)
import GenuiWidget
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

/// One session widget as an iOS Home Screen source, as the plugin resolved it and the app kept it in the App Group.
/// It carries only the resolved Genui JSON the plugin computed (never the widget's HTML or state): the keys the
/// widget draws and what the source picker shows.
nonisolated struct WidgetSource: Codable, Equatable, Sendable, Identifiable {
    /// The app account's id (`Account.id`), so a source can be opened on the host it came from.
    let host: String
    /// The widget thing's id.
    let id: String
    /// The session (workspace) the widget lives in.
    let session: String
    let sessionName: String
    /// The widget thing's name, as the session lists it.
    let name: String
    /// The manifest's title: shown in the picker and the widget's header.
    let title: String
    /// The widget families the manifest supports: `small`, `medium`, `large`.
    let families: [String]
    /// How the Home Screen draws this source: `snapshot` (the default: the app renders the widget's HTML at the
    /// family's size and the widget shows that PNG) or `native` (the manifest opted out; the resolved Genui spec
    /// is drawn by the widget extension). Catalogs from older plugins lack it and read as `snapshot`.
    let mode: String
    let version: Int
    let revision: Int
    /// The resolved Genui root (bindings already filled from the widget's state).
    let spec: GenuiWidgetValue
    /// When the plugin resolved it, milliseconds since 1970 (the header's "saved" age).
    let savedAt: Double

    /// The mode of a widget drawn from a snapshot of its HTML (the default).
    static let snapshotMode = "snapshot"
    /// The mode of a widget whose manifest opted out of snapshots: the Genui spec draws it natively.
    static let nativeMode = "native"

    init(
        host: String,
        id: String,
        session: String,
        sessionName: String,
        name: String,
        title: String,
        families: [String],
        version: Int,
        revision: Int,
        spec: GenuiWidgetValue,
        savedAt: Double,
        mode: String = WidgetSource.snapshotMode
    ) {
        self.host = host
        self.id = id
        self.session = session
        self.sessionName = sessionName
        self.name = name
        self.title = title
        self.families = families
        self.version = version
        self.revision = revision
        self.spec = spec
        self.savedAt = savedAt
        self.mode = mode
    }

    /// The source's identity across hosts and widgets, as AppIntents entities use it.
    var key: String { "\(host)/\(id)" }
    var saved: Date { Date(timeIntervalSince1970: savedAt / 1000) }

    /// Whether the Home Screen draws a snapshot of the widget's HTML rather than the resolved Genui spec.
    var usesSnapshot: Bool { mode != WidgetSource.nativeMode }

    /// Everything a widget draws or a picker shows; a difference in this alone is worth a reload. `savedAt` is left
    /// out: the header's relative age updates when a real change reloads, not on every refresh.
    func drawsSame(as other: WidgetSource) -> Bool {
        host == other.host && id == other.id && session == other.session && sessionName == other.sessionName
            && name == other.name && title == other.title && families == other.families && mode == other.mode
            && version == other.version && revision == other.revision && spec == other.spec
    }

    private enum CodingKeys: String, CodingKey {
        case host, id, session, sessionName, name, title, families, version, revision, spec, savedAt, mode
    }

    /// Catalogs written before `mode` existed lack the key: they read as snapshot mode, the default.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decode(String.self, forKey: .host)
        id = try container.decode(String.self, forKey: .id)
        session = try container.decode(String.self, forKey: .session)
        sessionName = try container.decode(String.self, forKey: .sessionName)
        name = try container.decode(String.self, forKey: .name)
        title = try container.decode(String.self, forKey: .title)
        families = try container.decode([String].self, forKey: .families)
        mode = try container.decodeIfPresent(String.self, forKey: .mode) ?? WidgetSource.snapshotMode
        version = try container.decode(Int.self, forKey: .version)
        revision = try container.decode(Int.self, forKey: .revision)
        spec = try container.decode(GenuiWidgetValue.self, forKey: .spec)
        savedAt = try container.decode(Double.self, forKey: .savedAt)
    }

    var supportsSmall: Bool { families.contains("small") }
    var supportsMedium: Bool { families.contains("medium") }
    var supportsLarge: Bool { families.contains("large") }
}

/// One source as the plugin's routes send it (no host or savedAt: the app adds those when storing it).
nonisolated struct WidgetSourcePayload: Decodable, Equatable, Sendable {
    let id: String
    let session: String
    let sessionName: String
    let name: String
    let title: String
    let families: [String]
    /// Absent from an older plugin's answer: snapshot mode, the default.
    let mode: String?
    let version: Int
    let revision: Int
    let spec: GenuiWidgetValue
    let updatedAt: Double

    func source(host: String) -> WidgetSource {
        WidgetSource(
            host: host,
            id: id,
            session: session,
            sessionName: sessionName,
            name: name,
            title: title,
            families: families,
            version: version,
            revision: revision,
            spec: spec,
            savedAt: updatedAt,
            mode: mode ?? WidgetSource.snapshotMode
        )
    }
}

/// The session widget catalog the app leaves for its widgets in the App Group's shared container: one small JSON
/// file, per host, written atomically. Widgets only read it (no requests, no tokens); the app writes it after reading
/// the plugin's sources route and reloads the timelines when what a widget draws changed.
///
/// The catalog holds at most 128 KiB of resolved specs; if more arrives, the oldest sources (by `savedAt`) drop until
/// it fits. Without the App Group container (a free Apple account has none) nothing is read or written.
nonisolated final class SessionWidgetStore: @unchecked Sendable {
    /// The widget kind the extension registers and this store reloads.
    static let kind = "SessionWidget"
    /// The catalog file's name in the App Group container.
    static let fileName = "session-widgets.json"
    /// The most a catalog file may hold, before the oldest sources are trimmed.
    static let maxBytes = 128 * 1024

    static let shared = SessionWidgetStore(
        container: WidgetStore.container,
        now: { Date.now },
        reloadWidgets: { SessionWidgetStore.reload() }
    )

    let container: URL?
    let now: @Sendable () -> Date
    let reloadWidgets: @Sendable () -> Void

    private struct HostSources: Codable {
        let host: String
        var sources: [WidgetSource]
    }

    private struct Stored: Codable {
        var hosts: [HostSources]
    }

    init(container: URL?, now: @escaping @Sendable () -> Date, reloadWidgets: @escaping @Sendable () -> Void) {
        self.container = container
        self.now = now
        self.reloadWidgets = reloadWidgets
    }

    // MARK: the app's side

    /// Replaces `host`'s sources with what the plugin just read. Writes and reloads the widgets only when something
    /// they draw differs from what is already stored; answers whether it did.
    @discardableResult
    func replaceSources(host: String, with sources: [WidgetSource]) -> Bool {
        guard container != nil else { return false }
        var stored = readStored()
        let index = stored.hosts.firstIndex { $0.host == host }
        let old = index.map { stored.hosts[$0].sources } ?? []
        if old.count == sources.count && zip(old, sources).allSatisfy({ $0.drawsSame(as: $1) }) {
            return false
        }
        let bounded = Array(sources.prefix(SessionWidgetStore.maxSources))
        if let index {
            stored.hosts[index].sources = bounded
        } else if !bounded.isEmpty {
            stored.hosts.append(HostSources(host: host, sources: bounded))
        }
        stored = trimmed(stored)
        guard write(stored) else { return false }
        reloadWidgets()
        return true
    }

    /// Leaves only the requested host's sources: the catalog for a host that is signed out is forgotten.
    @discardableResult
    func forget(host: String) -> Bool {
        var stored = readStored()
        let before = stored.hosts.count
        stored.hosts.removeAll { $0.host == host }
        guard stored.hosts.count != before, write(stored) else { return false }
        reloadWidgets()
        return true
    }

    // MARK: the widgets' side

    /// Every host's sources, in the app's host order (the order hosts were written), flattened.
    func sources() -> [WidgetSource] {
        readStored().hosts.flatMap(\.sources)
    }

    /// One host's sources, as the background refresh asks the plugin for their ids.
    func sources(host: String) -> [WidgetSource] {
        readStored().hosts.first { $0.host == host }?.sources ?? []
    }

    /// The source named `key` (`<host>/<id>`), if it is still in the catalog.
    func source(key: String) -> WidgetSource? {
        for host in readStored().hosts {
            if let found = host.sources.first(where: { $0.key == key }) { return found }
        }
        return nil
    }

    // MARK: storage

    /// The most sources kept per host, as the plugin's catalog bounds.
    static let maxSources = 30

    private func fileURL() -> URL? {
        container?.appendingPathComponent(SessionWidgetStore.fileName, isDirectory: false)
    }

    private func readStored() -> Stored {
        guard let url = fileURL(), let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            return Stored(hosts: [])
        }
        return stored
    }

    @discardableResult
    private func write(_ stored: Stored) -> Bool {
        guard let container, let data = try? JSONEncoder().encode(stored) else { return false }
        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            try data.write(to: container.appendingPathComponent(SessionWidgetStore.fileName, isDirectory: false), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Drops the oldest sources until the encoded catalog is at most `maxBytes`.
    private func trimmed(_ original: Stored) -> Stored {
        var stored = original
        while encodedSize(stored) > SessionWidgetStore.maxBytes {
            var oldestHost: Int?
            var oldestIndex: Int?
            var oldestSaved = Double.infinity
            for (hostIndex, host) in stored.hosts.enumerated() {
                for (sourceIndex, source) in host.sources.enumerated() where source.savedAt < oldestSaved {
                    oldestSaved = source.savedAt
                    oldestHost = hostIndex
                    oldestIndex = sourceIndex
                }
            }
            guard let oldestHost, let oldestIndex else { break }
            stored.hosts[oldestHost].sources.remove(at: oldestIndex)
            if stored.hosts[oldestHost].sources.isEmpty { stored.hosts.remove(at: oldestHost) }
        }
        return stored
    }

    private func encodedSize(_ stored: Stored) -> Int {
        (try? JSONEncoder().encode(stored))?.count ?? Int.max
    }

    /// Reloads the session widgets' timelines; tests hand the store their own sink instead.
    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
        #endif
    }
}
