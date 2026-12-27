import SwiftUI

/// What the one screen shows, and whether the sidebar is out.
@Observable
final class Router {
    enum Shown: Hashable {
        /// Something new, in a project or in none.
        case start(Place?)
        case session(id: String, name: String)
    }

    private(set) var shown: Shown
    var isOut = false

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ROAM_FRESH"] != nil {
            shown = .start(nil)
            return
        }
        #endif
        // Back where the person was.
        shown = Cache.read(Last.self, "last").map { .session(id: $0.id, name: $0.name) } ?? .start(nil)
    }

    private struct Last: Codable { let id: String; let name: String }

    func show(_ next: Shown) {
        shown = next
        withAnimation(Self.slide) { isOut = false }
        if case .session(let id, let name) = next { Cache.write(Last(id: id, name: name), "last") } else { Cache.drop("last") }
    }

    /// Session `id` was archived.
    func gone(_ id: String) {
        if case .session(id, _) = shown { show(.start(nil)) }
    }

    static let slide = Animation.spring(duration: 0.32, bounce: 0)
}

/// Pi Roam on a phone: a session or the start screen, and the sidebar a swipe away.
struct Shell: View {
    let client: PiClient
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var sessions: SessionsModel
    @State private var router = Router()
    /// How far the finger has pulled the sidebar from where it rests.
    @State private var pull: CGFloat = 0

    init(client: PiClient) {
        self.client = client
        _sessions = State(initialValue: SessionsModel(client: client))
    }

    var body: some View {
        GeometryReader { screen in
            let width = min(330, screen.size.width * 0.84)
            let open = min(max((router.isOut ? width : 0) + pull, 0), width)
            ZStack(alignment: .leading) {
                Group {
                    switch router.shown {
                    case .start(let place): StartView(place: place).id(place?.id)
                    case .session(let id, let name): ChatView(id: id, name: name).id(id)
                    }
                }
                .frame(width: screen.size.width)
                .accessibilityHidden(router.isOut)
                Color.black.opacity(0.42 * open / width)
                    .ignoresSafeArea()
                    .allowsHitTesting(router.isOut)
                    .onTapGesture { withAnimation(Router.slide) { router.isOut = false } }
                    .accessibilityHidden(true)
                Sidebar()
                    .frame(width: width)
                    .background(Theme.canvas.ignoresSafeArea())
                    .overlay(alignment: .trailing) { Theme.line.frame(width: 1).ignoresSafeArea() }
                    .offset(x: open - width - 1)
                    .accessibilityHidden(!router.isOut)
            }
            .gesture(SidebarPan(isOut: router.isOut) { moved in
                pull = moved
            } ended: { moved, speed in
                let rest = (router.isOut ? width : 0) + moved + speed * 0.15
                let isOut = rest > width / 2
                withAnimation(Router.slide) {
                    pull = 0
                    router.isOut = isOut
                }
            })
        }
        .background(Theme.canvas.ignoresSafeArea())
        .font(.pi(.body))
        .foregroundStyle(Theme.text)
        .tint(Theme.link)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: router.isOut)
        .onChange(of: router.isOut) { _, isOut in if isOut { hideKeyboard() } }
        .onAppear { NotificationTaps.shared.open = { id, name in router.show(.session(id: id, name: name)) } }
        .onChange(of: phase) { _, now in if now == .background { Notifier.left(client) } }
        .environment(sessions)
        .environment(router)
        // Follows Pi only while on screen.
        .task(id: phase) {
            guard phase == .active else { return }
            await sessions.follow()
        }
        .onChange(of: sessions.signedOut) { _, out in if out { model.forget() } }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// A sideways pull anywhere moves the sidebar; up and down stays the list's, and wide code's own scrolling comes first.
struct SidebarPan: UIGestureRecognizerRepresentable {
    let isOut: Bool
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.isOut = isOut }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .changed: moved(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOut = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let speed = pan.velocity(in: view)
            guard abs(speed.x) > abs(speed.y) * 1.4, isOut ? speed.x < 0 : speed.x > 0 else { return false }
            var under = view.hitTest(pan.location(in: view), with: nil)
            while let part = under, part !== view {
                if let scroll = part as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1,
                   isOut || scroll.contentOffset.x > 1 { return false }
                under = part.superview
            }
            return true
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}

/// The top of the screen: the sidebar's button, what shows, what can be done with it.
struct TopBar<Title: View, End: View>: View {
    @ViewBuilder var title: Title
    @ViewBuilder var end: End
    @Environment(Router.self) private var router
    @Environment(SessionsModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            IconButton("Sidebar", "line.3.horizontal") { withAnimation(Router.slide) { router.isOut = true } }
                .overlay(alignment: .topTrailing) {
                    // Something waits elsewhere.
                    if waits { Circle().fill(Theme.primary).frame(width: 7, height: 7).overlay { Circle().stroke(Theme.canvas, lineWidth: 1.5) }.padding(.top, 10).padding(.trailing, 9) }
                }
            title.frame(maxWidth: .infinity, alignment: .leading)
            end
        }
        .padding(.horizontal, 4)
        .frame(height: 48)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private var waits: Bool {
        guard case .session(let id, _) = router.shown else { return model.waiting(except: nil) }
        return model.waiting(except: id)
    }
}
