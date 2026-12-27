import BackgroundTasks
import UIKit
import UserNotifications

/// Tells the person an answer came while the app was away. Without a push server iOS decides when the app may look:
/// for half a minute after it leaves the screen, then now and then.
enum Notifier {
    static let task = (Bundle.main.bundleIdentifier ?? "") + ".refresh"
    private static let key = "told"

    /// Asks to notify, once, after the first message: when it is clear what for.
    static func askOnce() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// What is on screen needs no notification later.
    static func saw(_ home: Home) {
        guard UIApplication.shared.applicationState == .active else { return }
        UserDefaults.standard.set(told(home), forKey: key)
        UNUserNotificationCenter.current().setBadgeCount(home.sessions.count(where: \.waits))
    }

    private static func told(_ home: Home) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: home.sessions.filter(\.waits).map { ($0.id, $0.touchedAt) })
    }

    static func look(_ client: PiClient) async -> Home? {
        guard let home = try? await client.home() else { return nil }
        let before = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        UserDefaults.standard.set(told(home), forKey: key)
        for session in home.sessions where session.waits && before[session.id] != session.touchedAt {
            let content = UNMutableNotificationContent()
            content.title = session.place.map { "\($0.name): \(session.name)" } ?? session.name
            content.body = switch session.state {
            case .failed: "The run failed."
            case .needsYou: "Pi needs you."
            default: "Pi answered."
            }
            content.sound = .default
            content.badge = home.sessions.count(where: \.waits) as NSNumber
            content.userInfo = ["session": session.id, "name": session.name]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: session.id, content: content, trigger: nil))
        }
        return home
    }

    /// The app leaves the screen: follows what still works for as long as iOS lets it, then asks for a later look.
    static func left(_ client: PiClient) {
        schedule()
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
    var open: ((_ id: String, _ name: String) -> Void)?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let id = info["session"] as? String, let name = info["name"] as? String else { return }
        await MainActor.run { NotificationTaps.shared.open?(id, name) }
    }
}
