import CryptoKit
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// One Pi's Home as the app last read it, cut down to just what a widget draws: which host, when the app read it, the
/// two counts and at most three session lines. Nothing else of Home (question texts, choices, what a tool does, the
/// chief, the list of places with their ids) is ever written to the shared container; the short place name a drawn
/// session line shows is part of the card.
nonisolated struct HostSnapshot: Codable, Equatable, Sendable, Identifiable {
    /// One line of the medium widget: a session's name, where it is, its state and when it was touched.
    struct Row: Codable, Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        let place: String?
        let state: SessionRow.State
        let unread: Bool
        let touchedAt: Double

        var touched: Date { Date(timeIntervalSince1970: touchedAt / 1000) }
    }

    /// The account's id, as `Account.id`.
    let id: String
    /// The host alone, without its scheme: short enough for a widget's header.
    let label: String
    /// When the app read it, milliseconds since 1970 as the plugin sends times.
    let savedAt: Double
    /// What waits on the person: open questions and failed runs, as `Home.needed`.
    let needed: Int
    /// The runs under way now, as `Home.working`.
    let working: Int
    /// At most three session lines, as `Home.widgetRows`: what waits on the person, then what works.
    let rows: [Row]

    init(id: String, label: String, savedAt: Double, needed: Int, working: Int, rows: [Row]) {
        self.id = id
        self.label = label
        self.savedAt = savedAt
        self.needed = needed
        self.working = working
        self.rows = rows
    }

    /// The card a Home makes: only the fields above survive, so nothing else of the Home reaches the shared
    /// container.
    init(id: String, label: String, savedAt: Double, home: Home) {
        self.init(
            id: id,
            label: HostSnapshot.shortLabel(label),
            savedAt: savedAt,
            needed: home.needed,
            working: home.working,
            rows: home.widgetRows.map {
                Row(id: $0.id, name: $0.name, place: $0.place?.name, state: $0.state, unread: $0.unread, touchedAt: $0.touchedAt)
            }
        )
    }

    var saved: Date { Date(timeIntervalSince1970: savedAt / 1000) }

    /// The whole state in a line, as `Home.summary`.
    var summary: String { HomeSummary.text(needed: needed, working: working) }

    /// The host alone, without its scheme: short enough for a widget's header.
    static func shortLabel(_ label: String) -> String {
        guard let url = URL(string: label), let host = url.host() else { return label }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// Everything a widget draws; a change in this alone is worth a reload.
    func drawsSame(as other: HostSnapshot) -> Bool {
        label == other.label && needed == other.needed && working == other.working && rows == other.rows
    }
}

/// A host the app is signed in to, in the app's own order. Only its id and short host name are shared; the full
/// origin stays in the app.
nonisolated struct HostRef: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
}

/// What the app leaves for its widgets, in the App Group's shared container: each host's last Home cut to the card
/// its widget draws, and the hosts in the app's own order. Without the container (a free Apple account has none)
/// nothing is read or written.
///
/// Each piece is a small file written atomically: a temporary file renamed into place. The write has returned before
/// the widget timelines are reloaded, so a widget waking to a reload always reads the new snapshot and never a stale
/// or half-written one. Widgets make no requests of their own: Pi's token stays in the app's keychain, and a widget's
/// timeline is too short to poll. The app writes when it reads a card that draws differently, and reloads the
/// timelines then. A change the card does not hold (what a tool is doing, a question's words) costs neither a write
/// nor a reload; the "last read" time the header shows refreshes on a reload at most once per `reloadInterval`.
nonisolated struct WidgetStore: @unchecked Sendable {
    /// The App Group named in the bundle's Info.plist (`ROAM_APP_GROUP`); `nil` when this build has none.
    static let group: String? = groupName(Bundle.main.object(forInfoDictionaryKey: "PimAppGroup") as? String)

    /// A group name worth using: `group.` and something after it.
    static func groupName(_ value: String?) -> String? {
        guard let value, value.hasPrefix("group."), value.count > "group.".count else { return nil }
        return value
    }

    /// The App Group's shared container, where the app writes and its widgets read; `nil` when this build has none.
    static let container: URL? = group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }

    /// The store the app and its widgets use: the App Group's container, if this build has one.
    static let shared: WidgetStore = {
        purgeLegacyDefaults(group.flatMap { UserDefaults(suiteName: $0) })
        return WidgetStore(container: container, now: { Date.now }, reloadWidgets: { WidgetStore.reload() })
    }()

    /// How often an unchanged Home refreshes the header's "last read" time.
    static let reloadInterval: TimeInterval = 15 * 60

    private static let hostsFile = "hosts.json"
    private static let reloadedFile = "reloaded.json"

    private struct Reloaded: Codable { let at: Double }

    let container: URL?
    let now: @Sendable () -> Date
    let reloadWidgets: @Sendable () -> Void

    init(container: URL?, now: @escaping @Sendable () -> Date, reloadWidgets: @escaping @Sendable () -> Void) {
        self.container = container
        self.now = now
        self.reloadWidgets = reloadWidgets
    }

    // MARK: the app's side

    /// Remembers which hosts there are, in the app's order, so widgets know whose Home they show. Writes and reloads
    /// only when the list differs from what is already there. `true` when it did.
    @discardableResult
    func save(_ accounts: [Account]) -> Bool {
        guard container != nil else { return false }
        let refs = accounts.map { HostRef(id: $0.id, label: HostSnapshot.shortLabel($0.label)) }
        if let old = read([HostRef].self, Self.hostsFile), old == refs { return false }
        guard write(refs, Self.hostsFile) else { return false }
        reload(at: now())
        return true
    }

    /// Leaves a host's Home for its widgets, cut to the card they draw, and reloads their timelines when that card
    /// changed. `true` when it wrote and reloaded.
    @discardableResult
    func save(_ home: Home, account: Account, at date: Date? = nil) -> Bool {
        guard container != nil else { return false }
        let time = date ?? now()
        let ms = time.timeIntervalSince1970 * 1000
        let next = HostSnapshot(id: account.id, label: account.label, savedAt: ms, home: home)
        if let kept = snapshot(for: account.id), kept.drawsSame(as: next) {
            let last = read(Reloaded.self, Self.reloadedFile)?.at ?? 0
            let elapsed = ms - last
            guard last == 0 || elapsed >= Self.reloadInterval * 1000 else { return false }
        }
        guard write(next, Self.hostFile(account.id)) else { return false }
        reload(at: time)
        return true
    }

    /// Leaves a Home for the widgets only when that host has no snapshot yet: what the app opens with on a cold start
    /// must not overwrite a newer Home a background look left. `true` when it wrote and reloaded.
    @discardableResult
    func seed(_ home: Home, account: Account, at date: Date? = nil) -> Bool {
        guard container != nil, snapshot(for: account.id) == nil else { return false }
        return save(home, account: account, at: date)
    }

    /// Forgets a host, when it is signed out or removed.
    func forget(_ account: Account) {
        guard let url = url(Self.hostFile(account.id)), FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
        reload(at: now())
    }

    // MARK: the widgets' side

    /// One host's last Home, when it has one.
    func snapshot(for id: String) -> HostSnapshot? {
        read(HostSnapshot.self, Self.hostFile(id))
    }

    /// Every host's last Home, in the app's order; a host without one is left out.
    func snapshots() -> [HostSnapshot] {
        hosts().compactMap { snapshot(for: $0.id) }
    }

    /// The first host's last Home: the Pi the app opens on. `nil` when the first host has none yet, even if a later
    /// host does, so the widget's header and its link name the same host.
    var primary: HostSnapshot? {
        guard let first = hosts().first else { return nil }
        return snapshot(for: first.id)
    }

    private func hosts() -> [HostRef] {
        read([HostRef].self, Self.hostsFile) ?? []
    }

    // MARK: files

    /// The file a host's card lives in: its id kept clean when it is a plain word or UUID, encoded otherwise, so an
    /// id can never step outside the container. A plain id holds only letters, digits, `-` and `_`, so the encoded
    /// form's `home-~` can never be a plain id's file; an id too long for a file name is named by its SHA-256.
    static func hostFile(_ id: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let chars = Array(id)
        if !chars.isEmpty, chars.count <= 64, chars.allSatisfy({ allowed.contains($0) }) {
            return "home-\(id).json"
        }
        let hex = id.utf8.map { String(format: "%02x", $0) }.joined()
        // "home-~" (6) + 232 + ".json" (5) = 243 characters, inside the 255-byte file name limit.
        if hex.count <= 232 { return "home-~\(hex).json" }
        let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return "home-~h\(digest).json"
    }

    private func url(_ name: String) -> URL? {
        container?.appendingPathComponent(name, isDirectory: false)
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let url = url(name), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    private func write<T: Encodable>(_ value: T, _ name: String) -> Bool {
        guard let container, let data = try? JSONEncoder().encode(value) else { return false }
        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            try data.write(to: container.appendingPathComponent(name, isDirectory: false), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func reload(at date: Date) {
        write(Reloaded(at: date.timeIntervalSince1970 * 1000), Self.reloadedFile)
        reloadWidgets()
    }

    /// Reloads every widget timeline; tests hand the store their own sink instead.
    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// The first builds kept whole Homes in the App Group's defaults. That data must not stay where the widget can
    /// read it, so it is removed the first time this store wakes; harmless when there is none.
    static func purgeLegacyDefaults(_ defaults: UserDefaults?) {
        guard let defaults else { return }
        for key in defaults.dictionaryRepresentation().keys
        where key == "pim.hosts" || key == "pim.reloaded" || key.hasPrefix("pim.home.") {
            defaults.removeObject(forKey: key)
        }
    }
}
