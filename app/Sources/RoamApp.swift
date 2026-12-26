import SwiftUI
import UserNotifications

@main
struct RoamApp: App {
    @State private var model = AppModel()

    init() {
        Look.dress()
        UNUserNotificationCenter.current().delegate = NotificationTaps.shared
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let client = model.client {
                    MainView(client: client)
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

struct MainView: View {
    let client: PiClient
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var sessions: SessionsModel
    @State private var tab = Tabs.home
    /// Where a tapped notification leads, in Home's stack.
    @State private var asked: Route?

    enum Tabs { case home, goals, all }

    init(client: PiClient) {
        self.client = client
        _sessions = State(initialValue: SessionsModel(client: client))
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "square.grid.2x2", value: .home) {
                SessionStack(asked: $asked) { HomeView() }
            }
            .badge(sessions.needed)
            Tab("Goals", systemImage: "checklist", value: .goals) {
                SessionStack { GoalsView() }
            }
            Tab("All", systemImage: "list.bullet", value: .all) {
                SessionStack { SessionsView() }
            }
        }
        .tint(.primary)
        .sensoryFeedback(.selection, trigger: tab)
        .onAppear {
            NotificationTaps.shared.open = { route in
                tab = .home
                asked = route
            }
        }
        .onChange(of: phase) { _, now in
            if now == .background { Notifier.left(client) }
        }
        .environment(sessions)
        // Follows Pi only while on screen.
        .task(id: phase) {
            guard phase == .active else { return }
            await sessions.follow()
        }
        .onChange(of: sessions.signedOut) { _, out in
            if out { model.forget() }
        }
    }
}

/// Where a tab's stack leads.
enum Route: Hashable {
    case archived
    /// A space; `nil`: what is in none.
    case space(Place?)
    case agent(Agent, session: String)
    case document(DocumentRow)
    case session(id: String, name: String)
}

struct SessionStack<Root: View>: View {
    @State private var path: [Route] = []
    @Binding var asked: Route?
    @ViewBuilder let root: Root
    @Namespace private var zoom

    init(asked: Binding<Route?> = .constant(nil), @ViewBuilder root: () -> Root) {
        _asked = asked
        self.root = root()
    }

    var body: some View {
        NavigationStack(path: $path) {
            root.navigationDestination(for: Route.self) { route in
                switch route {
                case .archived: ArchivedView()
                case .space(let place): SpaceView(place: place).navigationTransition(.zoom(sourceID: place?.id ?? "unsorted", in: zoom))
                case .agent(let agent, let session): SessionView(id: session, name: agent.name, agent: agent.id)
                case .document(let row): DocumentScreen(row: row)
                case .session(let id, let name):
                    SessionView(id: id, name: name).id(id).navigationTransition(.zoom(sourceID: id, in: zoom))
                }
            }
        }
        .environment(\.open, OpenRoute { path.append($0) })
        .environment(\.zoom, zoom)
        .onChange(of: asked) { _, route in
            guard let route else { return }
            path = [route]
            asked = nil
        }
    }
}

/// Opens a route in the tab it is called in.
struct OpenRoute {
    var action: (Route) -> Void = { _ in }
    func callAsFunction(_ route: Route) { action(route) }
}

extension EnvironmentValues {
    @Entry var open = OpenRoute()
    /// The stack's zoom from a card to its screen.
    @Entry var zoom: Namespace.ID?
}

extension View {
    @ViewBuilder
    func zoomSource(_ id: String, _ zoom: Namespace.ID?) -> some View {
        if let zoom { matchedTransitionSource(id: id, in: zoom) } else { self }
    }

    /// A card's frame, as on Today and Spaces.
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
    }
}
