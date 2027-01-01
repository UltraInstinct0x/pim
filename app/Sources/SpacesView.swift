import SwiftUI

/// Offered while there is no space.
struct FirstSpaces: View {
    @Environment(SessionsModel.self) private var model
    @State private var busy = false
    private static let names = ["Work", "Planning", "Play", "Personal"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("A space keeps one part of your life together: its sessions, goals and documents.").foregroundStyle(.secondary)
            Button("Start with \(Self.names.formatted())") {
                Task {
                    busy = true
                    defer { busy = false }
                    await model.change { client in for name in Self.names { try await client.makeSpace(name) } }
                }
            }
            .buttonStyle(.glass)
            .disabled(busy)
        }
    }
}

private struct MakingSpace: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(SessionsModel.self) private var model
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("New space", isPresented: $isPresented) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Make") {
                let made = name.trimmingCharacters(in: .whitespacesAndNewlines)
                name = ""
                guard !made.isEmpty else { return }
                Task { await model.change { try await $0.makeSpace(made) } }
            }
        }
    }
}

extension View {
    /// Asks for a new space's name and makes it.
    func makingSpace(_ isPresented: Binding<Bool>) -> some View { modifier(MakingSpace(isPresented: isPresented)) }
}

/// A space in one card: how things stand there. `nil`: the sessions in no space.
struct SpaceCard: View {
    let place: Place?
    @Environment(SessionsModel.self) private var model
    @Environment(\.zoom) private var zoom
    @State private var renames = false

    var body: some View {
        let sessions = model.sessions(in: place)
        NavigationLink(value: Route.space(place)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    if let place { Glyph(place.id, size: 40) } else {
                        Image(systemName: "tray").font(.pi(.title2)).foregroundStyle(.secondary).frame(width: 40, height: 40, alignment: .topLeading)
                    }
                    Spacer()
                    if let first = sessions.min(by: { rank($0) < rank($1) }), first.group != .earlier { StateMark(session: first, pins: false) }
                }
                Spacer(minLength: 18)
                Text(place?.name ?? "Unsorted").font(.pi(.title3).weight(.semibold)).lineLimit(1)
                Text(line(sessions)).font(.pi(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
            }
            .card()
        }
        .buttonStyle(.plain)
        .zoomSource(place?.id ?? "unsorted", zoom)
        .contextMenu { if place != nil { Button("Rename", systemImage: "pencil") { renames = true } } }
        .renaming($renames, "Rename space", place?.name ?? "") { try await $0.rename(space: place?.id ?? "", to: $1) }
        .accessibilityElement(children: .combine)
    }

    private func rank(_ session: SessionRow) -> Int { SessionRow.Group.allCases.firstIndex(of: session.group)! }

    /// What is going on, else how much is there and since when it rests.
    private func line(_ sessions: [SessionRow]) -> String {
        let counts = Dictionary(grouping: sessions, by: \.group).mapValues(\.count)
        var parts: [String] = []
        if let needs = counts[.needsYou] { parts.append("\(needs) \(needs == 1 ? "needs" : "need") you") }
        if let working = counts[.working] { parts.append("\(working) working") }
        if parts.isEmpty, let new = counts[.new] { parts.append("\(new) new") }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        guard let last = sessions.first else { return "Nothing yet" }
        return "\(sessions.count) \(sessions.count == 1 ? "session" : "sessions") · \(last.touched.ago)"
    }
}

/// A space: its sessions by what they need, its goals and its documents.
struct SpaceView: View {
    let place: Place?
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open

    var body: some View {
        let documents = place == nil ? [] : model.documents.filter { $0.place?.id == place?.id }
        let goals = documents.filter(\.isGoal), papers = documents.filter { !$0.isGoal }
        let sessions = model.sessions(in: place)
        let groups = Dictionary(grouping: sessions, by: \.group)
        List {
            if let error = model.error { Notice(text: error).listRowSeparator(.hidden) }
            section("Needs you", groups[.needsYou]) { session in
                let asked = model.questions(in: session.id)
                if asked.isEmpty { SessionLine(session: session, bare: true) } else {
                    ForEach(asked) { QuestionCard(question: $0).listRowInsets(.init(top: 6, leading: 20, bottom: 6, trailing: 20)) }
                }
            }
            section("Working", groups[.working]) { WorkingLine(session: $0).listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 8)) }
            section("New answers", groups[.new]) { SessionLine(session: $0, bare: true) }
            section("Goals", goals) { DocumentLine(document: $0, showsPlace: false) }
            section(groups.count > 1 || !goals.isEmpty ? "Earlier" : "Sessions", groups[.earlier]) { SessionLine(session: $0, bare: true) }
            section("Documents", papers) { DocumentLine(document: $0, showsPlace: false) }
        }
        .listStyle(.plain)
        .animation(.snappy, value: sessions)
        .overlay {
            if sessions.isEmpty, documents.isEmpty {
                ContentUnavailableView {
                    Label { Text(place?.name ?? "Unsorted") } icon: { if let place { Glyph(place.id, size: 56) } else { Image(systemName: "tray") } }
                } description: {
                    Text(place == nil ? "Everything is in a space." : "Ask Pi something to start this space.")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { NewSessionComposer(place: place) { open(.session(id: $0, name: "New session")) } }
        .onCanvas()
        .navigationTitle(place?.name ?? "Unsorted")
        .pimTabs()
        .refreshable { await model.refresh() }
    }

    @ViewBuilder
    private func section<Row: Identifiable>(_ title: String, _ rows: [Row]?, @ViewBuilder row: @escaping (Row) -> some View) -> some View {
        if let rows, !rows.isEmpty {
            Section(title) { ForEach(rows) { row($0).listRowSeparator(.hidden) } }.listSectionSeparator(.hidden)
        }
    }
}
