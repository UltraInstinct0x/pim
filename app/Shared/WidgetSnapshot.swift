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
/// short to poll. The app writes when it reads a changed Home, and reloads the timelines then.
nonisolated enum WidgetStore {
    /// The App Group named in the bundle's Info.plist (`ROAM_APP_GROUP`); `nil` when this build has none.
    static var group: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "PimAppGroup") as? String,
              group.hasPrefix("group."), group.count > "group.".count else { return nil }
        return group
    }

    private static var defaults: UserDefaults? { group.flatMap { UserDefaults(suiteName: $0) } }

    private static let hostsKey = "pim.hosts"
    private static func homeKey(_ id: String) -> String { "pim.home." + id }

    // MARK: the app's side

    /// Remembers which hosts there are, in the app's order, so widgets know whose Home they show.
    static func save(_ accounts: [Account]) {
        guard let defaults, let data = try? JSONEncoder().encode(accounts.map { HostRef(id: $0.id, label: $0.label) }) else { return }
        defaults.set(data, forKey: hostsKey)
        reload()
    }

    /// Leaves a host's Home for its widgets, and reloads their timelines when it changed. `true` when it did.
    @discardableResult
    static func save(_ home: Home, account: Account) -> Bool {
        guard let defaults else { return false }
        if let data = defaults.data(forKey: homeKey(account.id)),
           let kept = try? JSONDecoder().decode(HostSnapshot.self, from: data),
           kept.label == account.label, kept.home == home {
            return false
        }
        let snapshot = HostSnapshot(id: account.id, label: account.label, savedAt: Date.now.timeIntervalSince1970 * 1000, home: home)
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        defaults.set(data, forKey: homeKey(account.id))
        reload()
        return true
    }

    /// Forgets a host, when it is signed out or removed.
    static func forget(_ account: Account) {
        guard let defaults else { return }
        defaults.removeObject(forKey: homeKey(account.id))
        reload()
    }

    // MARK: the widgets' side

    /// Every host's last Home, in the app's order.
    static func snapshots() -> [HostSnapshot] {
        guard let defaults, let data = defaults.data(forKey: hostsKey),
              let hosts = try? JSONDecoder().decode([HostRef].self, from: data) else { return [] }
        return hosts.compactMap { host in
            defaults.data(forKey: homeKey(host.id)).flatMap { try? JSONDecoder().decode(HostSnapshot.self, from: $0) }
        }
    }

    /// The first host's last Home: the Pi the app opens on.
    static var primary: HostSnapshot? { snapshots().first }

    private static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
