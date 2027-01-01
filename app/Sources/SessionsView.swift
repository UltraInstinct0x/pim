import SwiftUI

/// Every session, by space; several at once can be written to, stopped, moved and archived.
struct SessionsView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var search = ""
    @State private var starts = false
    @State private var selects = false
    @State private var chosen: Set<String> = []
    @State private var writes = false

    var body: some View {
        List(selection: $chosen) {
            if let error = model.error { Notice(text: error).listRowSeparator(.hidden) }
            if search.isEmpty {
                section("Pinned", model.home.sessions.filter(\.isPinned))
                ForEach(model.home.places) { section($0.name, unpinned($0)) }
                section("Unsorted", unpinned(nil))
            } else {
                ForEach(found) { SessionLine(session: $0) }
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(selects ? .active : .inactive))
        .overlay { if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) } }
        .onCanvas()
        .navigationSubtitle(model.label)
        .navigationTitle(selects ? "\(chosen.count) selected" : "All sessions")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search sessions")
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(selects ? "Done" : "Select") { withAnimation { selects.toggle(); chosen = [] } }
            }
            if !selects {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink(value: Route.archived) { Label("Archived", systemImage: "archivebox") }
                    Button("New session", systemImage: "square.and.pencil") { starts = true }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if selects { actions } }
        .pimTabs(hidden: selects)
        .sensoryFeedback(.selection, trigger: chosen)
        .sheet(isPresented: $starts) {
            NewSessionSheet(place: nil) { id in
                starts = false
                open(.session(id: id, name: "New session"))
            }
        }
        .sheet(isPresented: $writes) { WriteToAll(sessions: picked) { finish() } }
    }

    private var picked: [SessionRow] { model.home.sessions.filter { chosen.contains($0.id) } }

    private var found: [SessionRow] {
        model.home.sessions.filter {
            $0.name.localizedStandardContains(search) || $0.place?.name.localizedStandardContains(search) == true
        }
    }

    private func unpinned(_ place: Place?) -> [SessionRow] {
        model.home.sessions.filter { $0.place?.id == place?.id && !$0.isPinned }
    }

    @ViewBuilder
    private func section(_ title: String, _ sessions: [SessionRow]) -> some View {
        if !sessions.isEmpty {
            Section(title) { ForEach(sessions) { SessionLine(session: $0, bare: title != "Pinned") } }.listSectionSeparator(.hidden)
        }
    }

    private var actions: some View {
        HStack {
            Button("Message", systemImage: "bubble.left") { writes = true }
            Spacer()
            Button("Stop", systemImage: "stop.circle") { each { try await $0.stop($1) } }
                .disabled(!picked.contains { $0.state == .working })
            Spacer()
            Menu("Move", systemImage: "folder") {
                ForEach(model.home.places) { place in Button(place.name) { each { try await $0.move($1, to: place.id) } } }
                Button("No space") { each { try await $0.move($1, to: nil) } }
            }
            Spacer()
            Button("Archive", systemImage: "archivebox") { each { try await $0.archive($1) } }
        }
        .labelStyle(StackedLabel())
        .disabled(chosen.isEmpty)
        .padding(.horizontal, 26)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 20)
    }

    private func each(_ act: @escaping (PiClient, String) async throws -> Void) {
        let sessions = picked
        Task {
            await model.change { client in for session in sessions { try await act(client, session.id) } }
            finish()
        }
    }

    private func finish() {
        withAnimation {
            selects = false
            chosen = []
        }
    }
}

/// An icon over its word, as the bar of a selection has them.
private struct StackedLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 3) {
            configuration.icon.font(.pi(.body))
            configuration.title.font(.pi(.caption2))
        }
        .frame(minWidth: 52, minHeight: 44)
        .contentShape(.rect)
    }
}

/// One message to several sessions, each its own.
struct WriteToAll: View {
    let sessions: [SessionRow]
    let onSent: () -> Void
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ComposerDraft()

    var body: some View {
        NavigationStack {
            List(sessions) { SessionLine(session: $0).disabled(true) }
                .listStyle(.plain)
                .safeAreaInset(edge: .bottom) {
                    Composer(prompt: "Message \(sessions.count) sessions", draft: draft) { text, files, requestId, after in
                        for session in sessions {
                            let landed = try await files.upload(to: session.id, model.client)
                            // The id is per session, so trying again writes to none twice.
                            try await model.client.send(text, files: landed, to: session.id, after: after, requestId: "\(requestId)-\(session.id)")
                        }
                        dismiss()
                        onSent()
                        Task { await model.refresh() }
                    } destination: { EmptyView() }
                }
                .navigationTitle("Message all")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct SessionLine: View {
    let session: SessionRow
    /// In its place's own screen: no glyph, no place.
    var bare = false
    @Environment(\.open) private var open
    @Environment(SessionsModel.self) private var model
    @Environment(\.editMode) private var editMode

    var body: some View {
        Group {
            if editMode?.wrappedValue == .active { row } else {
                Button { open(.session(id: session.id, name: session.name)) } label: { row }
                    .buttonStyle(.plain)
                    .sessionMenu(session)
            }
        }
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 20))
        .swipeActions {
            Button("Archive", systemImage: "archivebox") { Task { await model.change { try await $0.archive(session.id) } } }
        }
        .swipeActions(edge: .leading) {
            if session.unread { MarkRead(session: session).tint(Pixel.action) }
            PinButton(session: session).tint(.orange)
        }
        .accessibilityElement(children: .combine)
    }

    private var row: some View {
            HStack(spacing: 14) {
                if !bare { Glyph(session.place?.id ?? session.id) }
                Group {
                    if let place = session.place, !bare {
                        Text("\(Text(place.name).fontWeight(.semibold))  \(session.name)")
                    } else {
                        Text(session.name)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                StateMark(session: session)
                Text(session.touched.ago).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
}

struct MarkRead: View {
    let session: SessionRow
    @Environment(SessionsModel.self) private var model

    var body: some View {
        Button("Mark as read", systemImage: "envelope.open") {
            Task { await model.change { try await $0.markRead(session.id, at: Date.now.timeIntervalSince1970 * 1000) } }
        }
    }
}

struct NewSessionSheet: View {
    let place: Place?
    let onStarted: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var state = NewSessionComposerState()

    var body: some View {
        NavigationStack {
            Spacer()
                .safeAreaInset(edge: .bottom) { NewSessionComposer(state, place: place, onStarted: onStarted) }
                .navigationTitle("New session")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
        .presentationDetents([.height(220), .medium])
    }
}
