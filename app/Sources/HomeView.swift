import SwiftUI

/// What needs the person, what works, and each space in one card: places, never a pile of chats.
struct HomeView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var showsAccount = false
    @State private var showsChief = false
    @State private var makesSpace = false

    private static let columns = [GridItem(spacing: 14), GridItem()]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 16) {
                    AppMark(size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.label).font(.pi(.caption)).foregroundStyle(.secondary)
                        Text(greeting).font(.pi(.title).weight(.medium))
                        if model.loaded { Text(summary).foregroundStyle(.secondary) }
                    }
                }
                if let error = model.error { Notice(text: error) }
                if !model.loaded, model.error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
                ForEach(Array(model.layout.sections.enumerated()), id: \.offset) { _, section in
                    content(section)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .animation(.snappy, value: model.home)
        }
        .onCanvas()
        .refreshable {
            async let layout: Void = model.refreshLayout()
            await model.refresh()
            await layout
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            NewSessionComposer { open(.session(id: $0, name: $0 == model.home.chief ? "Chief" : "New session")) }
        }
        .pimTabs()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                AppsButton()
                Button("Account", systemImage: "person.crop.circle") { showsAccount = true }
            }
        }
        .sheet(isPresented: $showsAccount) { AccountView { open(.session(id: $0, name: "New machine")) } }
        .sheet(isPresented: $showsChief) { ChiefSheet() }
        .makingSpace($makesSpace)
    }

    @ViewBuilder
    private func content(_ section: HomeLayout.Section) -> some View {
        switch section.kind {
        case .needsYou: needsYou(section.title ?? "Needs you")
        case .working: working(section.title ?? "Working")
        case .newAnswers: newAnswers(section.title ?? "New answers", limit: section.limit ?? 5)
        case .spaces: if model.loaded { spaces(section.title ?? "Spaces") }
        case .nextUp: nextUp(section.title ?? "Next steps", limit: section.limit ?? 3)
        case .notice: if let title = section.title { Notice(text: title) }
        case .page:
            if PiPage.works, let title = section.title, let path = section.path {
                PageCard(title: title, path: path).id(path)
            }
        }
    }

    @ViewBuilder
    private func needsYou(_ title: String) -> some View {
        let failed = model.home.sessions.filter { $0.state == .failed }
        if model.needed > 0 {
            VStack(alignment: .leading, spacing: 12) {
                heading(title)
                ForEach(model.questions) { QuestionCard(question: $0) }
                ForEach(failed) { SessionLine(session: $0) }
            }
        }
    }

    @ViewBuilder
    private func working(_ title: String) -> some View {
        let sessions = model.home.sessions.filter { $0.state == .working }
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    heading(title)
                    Spacer()
                    if sessions.count > 1 {
                        Button("Stop all") {
                            Task { await model.change { client in for session in sessions { try await client.stop(session.id) } } }
                        }
                        .font(.pi(.subheadline))
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                    }
                }
                ForEach(sessions) { WorkingLine(session: $0) }
            }
        }
    }

    @ViewBuilder
    private func newAnswers(_ title: String, limit: Int) -> some View {
        let new = model.home.sessions.filter { $0.group == .new }
        if !new.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    heading(title)
                    Spacer()
                    Button("Mark all read") {
                        let now = Date.now.timeIntervalSince1970 * 1000
                        Task { await model.change { client in for session in new { try await client.markRead(session.id, at: now) } } }
                    }
                    .font(.pi(.subheadline))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                }
                ForEach(new.prefix(limit)) { SessionLine(session: $0) }
            }
        }
    }

    private func spaces(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                heading(title)
                Spacer()
                Button("New space", systemImage: "plus") { makesSpace = true }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44, alignment: .trailing)
            }
            chief
            if model.home.places.isEmpty { FirstSpaces() }
            LazyVGrid(columns: Self.columns, spacing: 14) {
                ForEach(places) { SpaceCard(place: $0) }
                if !model.sessions(in: nil).isEmpty { SpaceCard(place: nil) }
            }
        }
    }

    /// The spaces, those with something going on first, then the last used.
    private var places: [Place] {
        let rank = { (place: Place) -> (Int, Double) in
            let sessions = model.sessions(in: place)
            let group = sessions.map { SessionRow.Group.allCases.firstIndex(of: $0.group)! }.min() ?? 4
            return (group, -(sessions.map(\.touchedAt).max() ?? 0))
        }
        return model.home.places.sorted { rank($0) < rank($1) }
    }

    @ViewBuilder
    private var chief: some View {
        if let chief = model.chief {
            Button { open(.session(id: chief.id, name: chief.name)) } label: {
                HStack(spacing: 14) {
                    AppMark(size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chief.name).font(.pi(.body).weight(.semibold))
                        Text(chief.state == .working ? chief.work?.words ?? "Working" : "Hands out work and keeps track")
                            .font(.pi(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    StateMark(session: chief)
                }
                .card()
            }
            .buttonStyle(.plain)
            .zoomSource(chief.id, zoom)
            .contextMenu {
                Button("Where it may work", systemImage: "square.grid.2x2") { showsChief = true }
            }
        } else if !model.home.places.isEmpty {
            Button { showsChief = true } label: {
                HStack(spacing: 14) {
                    AppMark(size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Set up a chief").font(.pi(.body).weight(.semibold))
                        Text("One agent that runs the others for you").font(.pi(.subheadline)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .card()
            }
            .buttonStyle(.plain)
        }
    }

    @Environment(\.zoom) private var zoom

    @ViewBuilder
    private func nextUp(_ title: String, limit: Int) -> some View {
        let steps = model.goals.prefix(limit).compactMap { goal in goal.next.map { (goal: goal, step: $0) } }
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                heading(title)
                ForEach(steps, id: \.goal.id) { NextStep(document: $0.goal, step: $0.step).padding(.leading, -11) }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.pi(.title3).weight(.semibold)).accessibilityAddTraits(.isHeader)
    }

    /// The whole state in a line.
    private var summary: String {
        let working = model.home.sessions.count { $0.state == .working }
        let parts = [model.needed > 0 ? "\(model.needed) \(model.needed == 1 ? "needs" : "need") you" : nil, working > 0 ? "\(working) working" : nil]
        let said = parts.compactMap(\.self)
        return said.isEmpty ? "Nothing needs you" : said.joined(separator: ", ")
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}

private struct PageCard: View {
    let title: String
    let path: String
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Label(title, systemImage: "macwindow").card()
        }
        .buttonStyle(.plain)
        .fullScreenCover(isPresented: $presented) { PiPage(path: path) }
    }
}

/// Says only what differs from a session at rest and read.
struct StateMark: View {
    let session: SessionRow
    var pins = true

    var body: some View {
        HStack(spacing: 6) {
            if pins, session.isPinned { Image(systemName: "pin.fill").font(.pi(.caption)).foregroundStyle(.secondary).accessibilityLabel("Pinned") }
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
            .font(.pi(.callout))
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
