import Combine
import SwiftUI
import UIKit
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
                if let error = model.loadError {
                    VStack {
                        Notice(text: error)
                        Button("Try again") { model.load() }
                    }
                } else if !model.hosts.isEmpty {
                    MainView(multiple: model.hosts.count > 1)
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
            guard let accounts = try? AccountStore.load() else { return }
            await withTaskGroup(of: Void.self) { group in
                for account in accounts {
                    group.addTask { _ = await Notifier.look(PiClient(account: account)) }
                }
            }
        }
    }
}

@Observable
final class AppModel {
    private(set) var hosts: [SessionsModel] = []
    private(set) var loadError: String?
    var saveError: String?
    private var connecting: Set<URL> = []

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ROAM_SIGNED_OUT"] != nil { return }
        #endif
        load()
    }

    func load() {
        do {
            hosts = try AccountStore.load().map { SessionsModel(client: PiClient(account: $0)) }
            WidgetStore.shared.save(hosts.map { $0.client.account })
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func signIn(link: String) async throws {
        let (origin, token) = try PiClient.deviceLink(link)
        guard loadError == nil, !hosts.contains(where: { $0.client.account.origin == origin }),
              connecting.insert(origin).inserted else {
            throw PiError.refused("This Pi is already connected.")
        }
        defer { connecting.remove(origin) }
        let account = try await PiClient.redeem(origin: origin, token: token)
        do {
            try AccountStore.save(hosts.map { $0.client.account } + [account])
        } catch {
            Task { await PiClient(account: account).signOut() }
            throw error
        }
        hosts.append(SessionsModel(client: PiClient(account: account)))
        WidgetStore.shared.save(hosts.map { $0.client.account })
    }

    func remove(_ host: SessionsModel) {
        guard hosts.contains(where: { $0 === host }) else { return }
        let remaining = hosts.filter { $0 !== host }
        let accounts = remaining.map { $0.client.account }
        do {
            try AccountStore.save(accounts)
        } catch {
            saveError = error.localizedDescription
            return
        }
        hosts = remaining
        WidgetStore.shared.save(accounts)
        Notifier.forget(host.client.account, remaining: accounts)
        if !host.signedOut { Task { await host.client.signOut() } }
        host.disconnect()
    }

    func signInFromLaunch() async {
        #if DEBUG
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { return }
        try? await signIn(link: link)
        #endif
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: String?
    @State private var tab: Tabs
    @State private var asked: [Route]?
    @State private var keyboardShown = false

    enum Tabs { case hosts, home, goals, all }

    init(multiple: Bool) {
        _tab = State(initialValue: multiple ? .hosts : .home)
    }

    var body: some View {
        Group {
            if let current = model.hosts.first(where: { $0.id == selected }) ?? model.hosts.first {
                tabs(current)
                    // Navigation paths, drafts and selections belong to exactly one host.
                    .id(current.id)
                    .environment(current)
            }
        }
        .background {
            ForEach(model.hosts, id: \.id) { host in
                Color.clear
                    .task(id: phase) {
                        guard phase == .active else { return }
                        await host.follow()
                    }
                    .task(id: phase) {
                        if phase == .active { await host.refreshLayout() }
                    }
                    .onChange(of: host.signedOut) { _, out in
                        if out { model.remove(host) }
                    }
            }
        }
        .onAppear {
            NotificationTaps.shared.open = { id, route in
                guard model.hosts.contains(where: { $0.id == id }) else { return }
                show(id, route)
            }
        }
        .onDisappear { NotificationTaps.shared.open = nil }
        .onOpenURL { url in
            guard let destination = PimLink.destination(for: url, hosts: model.hosts.map(\.id)) else { return }
            switch destination {
            case .home(let host):
                show(host, nil)
            case .session(let host, let id, let name):
                show(host, .session(id: id, name: name))
            }
        }
        .onChange(of: model.hosts.map(\.id)) { before, now in
            if let active = selected ?? before.first, !now.contains(active) {
                asked = nil
                selected = now.first
                tab = .hosts
            }
        }
        .onChange(of: phase) { _, now in
            if now == .background {
                Notifier.schedule()
                for host in model.hosts { Notifier.left(host.client) }
            }
        }
        .alert("Couldn’t remove host", isPresented: Binding(
            get: { model.saveError != nil }, set: { if !$0 { model.saveError = nil } }
        )) { Button("OK") {} } message: { Text(model.saveError ?? "") }
    }

    private func show(_ id: String, _ route: Route?) {
        selected = id
        asked = route.map { [$0] } ?? []
        tab = .home
    }

    private func tabs(_ current: SessionsModel) -> some View {
        TabView(selection: $tab) {
            Tab("Hosts", systemImage: "server.rack", value: .hosts) {
                HostsView(show: show)
            }
            .badge(model.hosts.reduce(0) { $0 + $1.needed })
            Tab("Home", systemImage: "square.grid.2x2", value: .home) {
                SessionStack(asked: $asked) { HomeView() }
            }
            .badge(current.needed)
            Tab("Goals", systemImage: "checklist", value: .goals) {
                SessionStack { GoalsView() }
            }
            Tab("All", systemImage: "list.bullet", value: .all) {
                SessionStack { SessionsView() }
            }
        }
        .tint(.primary)
        .tabBarMinimizeBehavior(reduceMotion ? .never : .onScrollDown)
        .environment(\.pimKeyboardShown, keyboardShown)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            keyboardShown = (frame?.height ?? 0) > 120
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
        .sensoryFeedback(.selection, trigger: tab)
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
    /// The apps of this host, as a grid of tiles.
    case apps
    /// A page of Pi Roam, pushed like any other screen.
    case page(path: String)
}

struct SessionStack<Root: View>: View {
    @State private var path: [Route] = []
    @Binding var asked: [Route]?
    @ViewBuilder let root: Root
    @Namespace private var zoom

    init(asked: Binding<[Route]?> = .constant(nil), @ViewBuilder root: () -> Root) {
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
                case .apps: AppsView()
                case .page(let path): PiPage(path: path)
                }
            }
        }
        .environment(\.open, OpenRoute { path.append($0) })
        .environment(\.zoom, zoom)
        .onChange(of: asked, initial: true) { _, route in
            guard let route else { return }
            path = route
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
    @Entry fileprivate var pimKeyboardShown = false
}

private struct PimTabs: ViewModifier {
    let hidden: Bool
    @Environment(\.pimKeyboardShown) private var keyboardShown

    func body(content: Content) -> some View {
        content.toolbarVisibility(hidden || keyboardShown ? .hidden : .automatic, for: .tabBar)
    }
}

extension View {
    func pimTabs(hidden: Bool = false) -> some View {
        modifier(PimTabs(hidden: hidden))
    }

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
