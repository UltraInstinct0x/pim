import SwiftUI

struct SpacesView: View {
    @Environment(SessionsModel.self) private var model
    @State private var names = false
    @State private var name = ""
    @State private var busy = false

    /// Offered while there is no space; any other name works as well.
    private static let first = ["Work", "Planning", "Play", "Personal"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let error = model.error { Notice(text: error) }
                if model.home.places.isEmpty, model.loaded {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("A space keeps one part of your life together: its sessions, goals and documents.")
                            .foregroundStyle(.secondary)
                        Button("Start with \(Self.first.formatted())") { make(Self.first) }
                            .buttonStyle(.glass)
                            .disabled(busy)
                    }
                }
                LazyVGrid(columns: [GridItem(spacing: 14), GridItem()], spacing: 14) {
                    ForEach(model.home.places) { SpaceCard(place: $0) }
                }
                NavigationLink(value: Route.allSessions) { MoreLine(title: "All sessions") }.buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .navigationTitle("Spaces")
        .refreshable { await model.refresh() }
        .toolbar { Button("New space", systemImage: "plus") { names = true }.disabled(busy) }
        .alert("New space", isPresented: $names) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Make") { make([name]) }
        }
    }

    private func make(_ all: [String]) {
        name = ""
        Task {
            busy = true
            defer { busy = false }
            await model.change { client in
                for name in all where !name.trimmingCharacters(in: .whitespaces).isEmpty { try await client.makeSpace(name) }
            }
        }
    }
}

struct MoreLine: View {
    let title: String

    var body: some View {
        HStack {
            Text(title).font(.title3.weight(.medium))
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

struct SpaceCard: View {
    let place: Place
    @Environment(SessionsModel.self) private var model
    @Environment(\.zoom) private var zoom
    @State private var renames = false

    var body: some View {
        let sessions = model.sessions(in: place)
        let goals = model.goals.count { $0.place?.id == place.id && $0.next != nil }
        NavigationLink(value: Route.space(place)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Glyph(place.id, size: 44)
                    Spacer()
                    if let waiting = sessions.first(where: \.waits) ?? sessions.first(where: { $0.state == .working }) { StateMark(session: waiting) }
                }
                Spacer(minLength: 22)
                Text(place.name).font(.title3.weight(.semibold)).lineLimit(1)
                Text(goals > 0 ? "^[\(goals) goal](inflect: true)" : "^[\(sessions.count) session](inflect: true)").foregroundStyle(.secondary)
            }
            .card()
        }
        .buttonStyle(.plain)
        .zoomSource(place.id, zoom)
        .contextMenu { Button("Rename", systemImage: "pencil") { renames = true } }
        .renaming($renames, "Rename space", place.name) { try await $0.rename(space: place.id, to: $1) }
        .accessibilityElement(children: .combine)
    }
}

struct SpaceView: View {
    let place: Place
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open

    var body: some View {
        let documents = model.documents.filter { $0.place?.id == place.id }
        let goals = documents.filter(\.isGoal), papers = documents.filter { !$0.isGoal }
        let sessions = model.sessions(in: place)
        List {
            if let error = model.error { Notice(text: error).listRowSeparator(.hidden) }
            if !goals.isEmpty { Section("Goals") { ForEach(goals) { DocumentLine(document: $0) } }.listSectionSeparator(.hidden) }
            if !sessions.isEmpty { Section("Sessions") { ForEach(sessions) { SessionLine(session: $0, bare: true) } }.listSectionSeparator(.hidden) }
            if !papers.isEmpty { Section("Documents") { ForEach(papers) { DocumentLine(document: $0) } }.listSectionSeparator(.hidden) }
        }
        .listStyle(.plain)
        .overlay {
            if sessions.isEmpty, documents.isEmpty {
                ContentUnavailableView { Label { Text(place.name) } icon: { Glyph(place.id, size: 56) } } description: { Text("Ask Pi something to start this space.") }
            }
        }
        .safeAreaInset(edge: .bottom) { NewSessionComposer(place: place) { open(.session(id: $0, name: "New session")) } }
        .navigationTitle(place.name)
        .toolbarVisibility(.hidden, for: .tabBar)
        .refreshable { await model.refresh() }
    }
}
