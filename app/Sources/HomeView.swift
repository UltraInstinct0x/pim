import SwiftUI

struct HomeView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var showsAccount = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 18) {
                    RoamMark()
                    Text(greeting).font(.largeTitle.weight(.medium))
                }
                if let error = model.error { Notice(text: error) }
                if model.home.sessions.isEmpty {
                    if model.loaded {
                        Text("No sessions yet. Ask Pi something to start one.").foregroundStyle(.secondary)
                    } else if model.error == nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(spacing: 14), GridItem()], spacing: 14) {
                        ForEach(cards) { SessionCard(session: $0) }
                    }
                    if !steps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Next up").font(.title3.weight(.medium))
                            ForEach(steps, id: \.goal.id) { NextStep(document: $0.goal, step: $0.step).padding(.leading, -11) }
                        }
                    }
                    NavigationLink(value: Route.allSessions) { MoreLine(title: "All sessions") }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .refreshable { await model.refresh() }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            NewSessionComposer { open(.session(id: $0, name: "New session")) }
        }
        .toolbar {
            Button("Account", systemImage: "person.crop.circle") { showsAccount = true }
        }
        .sheet(isPresented: $showsAccount) { AccountView() }
    }

    /// The pinned sessions, then the newest others.
    private var cards: [SessionRow] {
        let pinned = model.home.sessions.filter(\.isPinned)
        return pinned + model.home.sessions.filter { !$0.isPinned }.prefix(max(0, 4 - pinned.count))
    }

    /// The next step of the goals worked on last.
    private var steps: [(goal: DocumentRow, step: OpenStep)] {
        model.goals.prefix(4).compactMap { goal in goal.next.map { (goal, $0) } }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}

struct SessionCard: View {
    let session: SessionRow
    @Environment(\.zoom) private var zoom

    var body: some View {
        NavigationLink(value: Route.session(id: session.id, name: session.name)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Glyph(session.place?.id ?? session.id, size: 44)
                    Spacer()
                    StateMark(session: session)
                }
                Spacer(minLength: 22)
                Text(session.place?.name ?? session.name).font(.title3.weight(.semibold)).lineLimit(1)
                HStack(spacing: 4) {
                    if session.place != nil {
                        Text(session.name).lineLimit(1)
                        Text("·")
                    }
                    Text(session.touched.ago).layoutPriority(1)
                }
                .foregroundStyle(.secondary)
            }
            .card()
        }
        .buttonStyle(.plain)
        .zoomSource(session.id, zoom)
        .sessionMenu(session)
        .accessibilityElement(children: .combine)
    }
}

/// Says only what differs from a session at rest and read.
struct StateMark: View {
    let session: SessionRow

    var body: some View {
        HStack(spacing: 6) {
            if session.isPinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pinned") }
            state
        }
    }

    @ViewBuilder
    private var state: some View {
        switch session.state {
        case .working: ProgressView().controlSize(.small).accessibilityLabel("Working")
        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
        case .needsYou: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Needs you")
        case .idle:
            if session.unread { Circle().fill(Pixel.blue).frame(width: 9, height: 9).accessibilityLabel("Unread") }
        }
    }
}

struct Notice: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Date {
    /// "44m", "6h", "3d": how long ago, as short as it gets.
    var ago: String {
        let minutes = max(0, Int(-timeIntervalSinceNow / 60))
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        return "\(minutes / (60 * 24))d"
    }
}
