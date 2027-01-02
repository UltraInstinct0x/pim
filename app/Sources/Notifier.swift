import BackgroundTasks
import UIKit
import UserNotifications

/// Tells the person an answer came while the app was away. Without a push server iOS decides when the app may look:
/// for half a minute after it leaves the screen, then now and then.
enum Notifier {
    static let task = (Bundle.main.bundleIdentifier ?? "") + ".refresh"
    private static func key(_ id: String) -> String { id == "legacy" ? "told" : "told." + id }

    private static func badge(_ accounts: [Account]) -> Int {
        accounts.reduce(0) { $0 + (UserDefaults.standard.dictionary(forKey: key($1.id))?.count ?? 0) }
    }

    static func forget(_ account: Account, remaining: [Account]) {
        UserDefaults.standard.removeObject(forKey: key(account.id))
        SessionWidgetStore.shared.forget(host: account.id)
        WidgetSnapshotStore.shared.forget(host: account.id)
        UNUserNotificationCenter.current().setBadgeCount(badge(remaining))
    }

    /// Asks to notify, once, after the first message: when it is clear what for.
    static func askOnce() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// What is on screen needs no notification later.
    static func saw(_ home: Home, account: Account) {
        guard UIApplication.shared.applicationState == .active, let accounts = try? AccountStore.load(), accounts.contains(account) else { return }
        UserDefaults.standard.set(told(home), forKey: key(account.id))
        UNUserNotificationCenter.current().setBadgeCount(badge(accounts))
    }

    private static func told(_ home: Home) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: home.sessions.filter(\.waits).map { ($0.id, $0.touchedAt) })
    }

    static func look(_ client: PiClient) async -> Home? {
        let account = client.account
        guard let home = try? await client.home(), !Task.isCancelled,
              let accounts = try? AccountStore.load(), accounts.contains(account) else { return nil }
        let before = UserDefaults.standard.dictionary(forKey: key(account.id)) as? [String: Double] ?? [:]
        UserDefaults.standard.set(told(home), forKey: key(account.id))
        // Off screen the app still reads Home for a while: widgets follow along, reloaded only when it changed, and the
        // app's own cache does too, so a cold start does not open on an older Home.
        WidgetStore.shared.save(home, account: account)
        // The session widgets follow only the sources already in the catalog, at most 12 in a background look: the
        // plugin reads those widgets' states and the app writes back what changed.
        let known = SessionWidgetStore.shared.sources(host: account.id)
        if !known.isEmpty {
            let ids = Array(known.prefix(12).map(\.id))
            if let next = try? await client.sources(ids: ids) {
                SessionWidgetStore.shared.replaceSources(host: account.id, with: next)
            }
        }
        Cache(account: account).write(home, "home")
        for session in home.sessions where session.waits && before[session.id] != session.touchedAt {
            let content = UNMutableNotificationContent()
            content.title = session.place.map { "\($0.name): \(session.name)" } ?? session.name
            if accounts.count > 1 { content.title = "\(account.label) · \(content.title)" }
            content.body = switch session.state {
            case .failed: "The run failed."
            case .needsYou: "Pi needs you."
            default: "Pi answered."
            }
            content.sound = .default
            content.badge = badge(accounts) as NSNumber
            content.userInfo = ["host": account.id, "session": session.id, "name": session.name]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: account.id + ":" + session.id, content: content, trigger: nil))
        }
        return home
    }

    /// The app leaves the screen: follows what still works for as long as iOS lets it, then asks for a later look.
    static func left(_ client: PiClient) {
        let time = BackgroundTime()
        let watch = Task {
            while !Task.isCancelled, let home = await look(client), home.sessions.contains(where: { $0.state == .working }) {
                try? await Task.sleep(for: .seconds(3))
                if UIApplication.shared.applicationState == .active { break }
            }
            time.end()
        }
        time.begin { watch.cancel() }
    }

    /// The time iOS gives after the app leaves; ended once.
    private final class BackgroundTime {
        private var id = UIBackgroundTaskIdentifier.invalid

        func begin(expired: @escaping () -> Void) {
            id = UIApplication.shared.beginBackgroundTask { [self] in
                expired()
                end()
            }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: task)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Opens the session a tapped notification names.
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()
    var open: ((String, Route) -> Void)? {
        didSet {
            if let pending, let open {
                self.pending = nil
                open(pending.0, pending.1)
            }
        }
    }
    private var pending: (String, Route)?

    private func receive(_ host: String, _ route: Route) {
        if let open { open(host, route) } else { pending = (host, route) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let id = info["session"] as? String, let name = info["name"] as? String else { return }
        let host = info["host"] as? String ?? "legacy"
        await MainActor.run { NotificationTaps.shared.receive(host, .session(id: id, name: name)) }
    }
}
