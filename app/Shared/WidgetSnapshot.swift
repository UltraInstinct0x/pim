import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// One Pi's Home as the app last read it: what its widgets draw while the app is away.
nonisolated struct HostSnapshot: Codable, Equatable, Sendable, Identifiable {
    /// The account's id, as `Account.id`.
    let id: String
    /// The host's address, as `Account.label`.
    let label: String
    /// When the app read it, milliseconds since 1970 as the plugin sends times.
    let savedAt: Double
    let home: Home

    var saved: Date { Date(timeIntervalSince1970: savedAt / 1000) }

    /// The host alone, without its scheme: short enough for a widget's header.
    var shortLabel: String {
        guard let url = URL(string: label), let host = url.host() else { return label }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}

/// A host the app is signed in to, in the app's own order.
nonisolated struct HostRef: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
}

/// What the app leaves for its widgets, in the App Group both may read: each host's last Home, and the hosts in the
/// order the app lists them. Without the group (a free Apple account has none) nothing is written or read.
///
/// Widgets make no requests of their own: Pi's token stays in the app's keychain, and a widget's timeline is too
/// short to poll. The app writes when it reads a Home that draws differently, and reloads the timelines then. A change
/// `Drawn` below does not see (what a tool is doing, a question's words) costs neither a write nor a reload; the
/// "last read" time the header shows refreshes on a reload at most once per `reloadInterval`.
nonisolated struct WidgetStore: @unchecked Sendable {
    /// The App Group named in the bundle's Info.plist (`ROAM_APP_GROUP`); `nil` when this build has none.
    static let group: String? = groupName(Bundle.main.object(forInfoDictionaryKey: "PimAppGroup") as? String)

    /// A group name worth using: `group.` and something after it.
    static func groupName(_ value: String?) -> String? {
        guard let value, value.hasPrefix("group."), value.count > "group.".count else { return nil }
        return value
    }

    /// The store the app and its widgets use: the App Group's defaults, if this build has one.
    static let shared = WidgetStore(
        defaults: group.flatMap { UserDefaults(suiteName: $0) },
        now: { Date.now },
        reloadWidgets: { WidgetStore.reload() }
    )

    /// How often an unchanged Home refreshes the header's "last read" time.
    static let reloadInterval: TimeInterval = 15 * 60

    private static let hostsKey = "pim.hosts"
    private static let reloadedKey = "pim.reloaded"
    private static func homeKey(_ id: String) -> String { "pim.home." + id }

    let defaults: UserDefaults?
    let now: @Sendable () -> Date
    let reloadWidgets: @Sendable () -> Void

    init(defaults: UserDefaults?, now: @escaping @Sendable () -> Date, reloadWidgets: @escaping @Sendable () -> Void) {
        self.defaults = defaults
        self.now = now
        self.reloadWidgets = reloadWidgets
    }

    // MARK: the app's side

    /// Remembers which hosts there are, in the app's order, so widgets know whose Home they show. Writes and reloads
    /// only when the list differs from what is already there. `true` when it did.
    @discardableResult
    func save(_ accounts: [Account]) -> Bool {
        guard let defaults else { return false }
        let refs = accounts.map { HostRef(id: $0.id, label: $0.label) }
        guard let data = try? JSONEncoder().encode(refs) else { return false }
        if let old = defaults.data(forKey: Self.hostsKey).flatMap({ try? JSONDecoder().decode([HostRef].self, from: $0) }),
           old == refs {
            return false
        }
        defaults.set(data, forKey: Self.hostsKey)
        reload(defaults, at: now())
        return true
    }

    /// Leaves a host's Home for its widgets, and reloads their timelines when what they draw changed. `true` when it
    /// wrote and reloaded.
    @discardableResult
    func save(_ home: Home, account: Account, at date: Date? = nil) -> Bool {
        guard let defaults else { return false }
        let time = date ?? now()
        let next = HostSnapshot(id: account.id, label: account.label, savedAt: time.timeIntervalSince1970 * 1000, home: home)
        if let kept = snapshot(of: account.id, in: defaults) {
            if Self.drawn(kept) == Self.drawn(next) {
                let last = defaults.double(forKey: Self.reloadedKey)
                let elapsed = time.timeIntervalSince1970 * 1000 - last
                guard last == 0 || elapsed >= Self.reloadInterval * 1000 else { return false }
            }
        }
        guard let data = try? JSONEncoder().encode(next) else { return false }
        defaults.set(data, forKey: Self.homeKey(account.id))
        reload(defaults, at: time)
        return true
    }

    /// Leaves a Home for the widgets only when that host has no snapshot yet: what the app opens with on a cold start
    /// must not overwrite a newer Home a background look left. `true` when it wrote and reloaded.
    @discardableResult
    func seed(_ home: Home, account: Account, at date: Date? = nil) -> Bool {
        guard let defaults, snapshot(of: account.id, in: defaults) == nil else { return false }
        return save(home, account: account, at: date)
    }

    /// Forgets a host, when it is signed out or removed.
    func forget(_ account: Account) {
        guard let defaults, defaults.object(forKey: Self.homeKey(account.id)) != nil else { return }
        defaults.removeObject(forKey: Self.homeKey(account.id))
        reload(defaults, at: now())
    }

    // MARK: the widgets' side

    /// One host's last Home, when it has one.
    func snapshot(for id: String) -> HostSnapshot? {
        guard let defaults else { return nil }
        return snapshot(of: id, in: defaults)
    }

    /// Every host's last Home, in the app's order; a host without one is left out.
    func snapshots() -> [HostSnapshot] {
        guard let defaults else { return [] }
        return hosts(defaults).compactMap { snapshot(of: $0.id, in: defaults) }
    }

    /// The first host's last Home: the Pi the app opens on. `nil` when the first host has none yet, even if a later
    /// host does, so the widget's header and its link name the same host.
    var primary: HostSnapshot? {
        guard let defaults, let first = hosts(defaults).first else { return nil }
        return snapshot(of: first.id, in: defaults)
    }

    private func hosts(_ defaults: UserDefaults) -> [HostRef] {
        guard let data = defaults.data(forKey: Self.hostsKey) else { return [] }
        return (try? JSONDecoder().decode([HostRef].self, from: data)) ?? []
    }

    private func snapshot(of id: String, in defaults: UserDefaults) -> HostSnapshot? {
        defaults.data(forKey: Self.homeKey(id)).flatMap { try? JSONDecoder().decode(HostSnapshot.self, from: $0) }
    }

    private func reload(_ defaults: UserDefaults, at date: Date) {
        defaults.set(date.timeIntervalSince1970 * 1000, forKey: Self.reloadedKey)
        reloadWidgets()
    }

    /// Reloads every widget timeline; tests hand the store their own sink instead.
    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: what the widgets draw

    /// Just the fields the widget's views read, in the order they read them, so a change under them is a no-op.
    private struct Drawn: Equatable {
        struct Row: Equatable {
            let id: String
            let name: String
            let place: String?
            let state: SessionRow.State
            let unread: Bool
            let touchedAt: Double
        }
        let label: String
        let needed: Int
        let working: Int
        let rows: [Row]
    }

    private static func drawn(_ snapshot: HostSnapshot) -> Drawn {
        let home = snapshot.home
        return Drawn(
            label: snapshot.shortLabel,
            needed: home.needed,
            working: home.working,
            rows: home.widgetRows.map {
                Drawn.Row(id: $0.id, name: $0.name, place: $0.place?.name, state: $0.state, unread: $0.unread, touchedAt: $0.touchedAt)
            }
        )
    }
}
