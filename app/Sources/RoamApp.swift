import SwiftUI
import UserNotifications

@main
struct RoamApp: App {
    @State private var model = AppModel()

    init() {
        Theme.dress()
        UNUserNotificationCenter.current().delegate = NotificationTaps.shared
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let client = model.client {
                    Shell(client: client)
                        // Another Pi's screens start over.
                        .id(client.account)
                } else {
                    SignInView()
                }
            }
            .font(.pi(.body))
            .environment(model)
            .task { await model.signInFromLaunch() }
        }
        .backgroundTask(.appRefresh(Notifier.task)) {
            await Notifier.schedule()
            if let account = AccountStore.load() { _ = await Notifier.look(PiClient(account: account)) }
        }
    }
}

/// Who is signed in, and where.
@Observable
final class AppModel {
    private(set) var client: PiClient?

    init() {
        #if DEBUG
        // The sign-in screen's test, which leaves the sign-in there is alone.
        if ProcessInfo.processInfo.environment["ROAM_SIGNED_OUT"] != nil { return }
        #endif
        client = AccountStore.load().map(PiClient.init)
    }

    /// Signs in with a device link made in Pi ("Sign in another device"); it works once.
    func signIn(link: String) async throws {
        let account = try await PiClient.redeem(link: link)
        try AccountStore.save(account)
        client = PiClient(account: account)
    }

    func signOut() async {
        await client?.signOut()
        AccountStore.clear()
        Cache.clear()
        client = nil
    }

    /// The server ended this sign-in (signed out elsewhere): there is nothing left to tell it.
    func forget() {
        AccountStore.clear()
        Cache.clear()
        client = nil
    }

    /// A debug build in the simulator signs in with the link given at launch (`SIMCTL_CHILD_ROAM_LINK`).
    func signInFromLaunch() async {
        #if DEBUG
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { return }
        try? await signIn(link: link)
        #endif
    }
}
