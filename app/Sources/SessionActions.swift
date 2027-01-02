import SwiftUI

/// What can be done with a session, the same in every list and on its own screen.
struct SessionActions: View {
    let session: SessionRow
    let onRename: () -> Void
    let onModel: () -> Void
    let onPage: () -> Void
    let onPlace: () -> Void
    @Environment(SessionsModel.self) private var model

    var body: some View {
        Button("Rename", systemImage: "pencil", action: onRename)
        PinButton(session: session)
        if session.unread { MarkRead(session: session) }
        if !model.home.places.isEmpty {
            Menu("Move to space", systemImage: "folder") {
                Picker("Move to space", selection: place) {
                    ForEach(model.home.places) { Text($0.name).tag(Optional($0.id)) }
                    Text("No space").tag(String?.none)
                }
            }
        }
        Button("Model", systemImage: "cpu", action: onModel)
        Button("Works on", systemImage: "desktopcomputer", action: onPlace)
        if PiPage.works { Button("Open in Pi Roam", systemImage: "macwindow", action: onPage) }
        // Archived sessions can be restored (All sessions, Archived), so this asks nothing.
        Button("Archive", systemImage: "archivebox") { Task { await model.change { try await $0.archive(session.id) } } }
    }

    private var place: Binding<String?> {
        Binding { session.place?.id } set: { to in Task { await model.change { try await $0.move(session.id, to: to) } } }
    }
}

struct PinButton: View {
    let session: SessionRow
    @Environment(SessionsModel.self) private var model

    var body: some View {
        Button(session.isPinned ? "Unpin" : "Pin", systemImage: session.isPinned ? "pin.slash" : "pin") {
            Task { await model.change { try await $0.pin(session.id, !session.isPinned) } }
        }
    }
}

/// The session screen's menu.
struct SessionToolbarMenu: View {
    let session: SessionRow
    /// Opens the session's Threads sheet, the one its capsule opens too.
    let onThreads: () -> Void
    @Environment(\.open) private var open
    @State private var renames = false
    @State private var picksModel = false
    @State private var moves = false
    @State private var showsThings = false
    @State private var showsJobs = false

    var body: some View {
        Menu("Session", systemImage: "ellipsis") {
            // Pinned at the top of every session's menu: its documents, questions and widgets on one sheet.
            Button("Session things", systemImage: "square.grid.2x2") { showsThings = true }
            // What the bots took on, from the bots plugin's own jobs: this bot's and every bot's.
            Button("Jobs", systemImage: "checklist") { showsJobs = true }
            Button("Threads…", systemImage: "bubble.left.and.bubble.right", action: onThreads)
            Divider()
            SessionActions(session: session, onRename: { renames = true }, onModel: { picksModel = true }, onPage: { open(.page(path: PiPage.sessionPath(session.id))) }, onPlace: { moves = true })
        }
        .sessionSheets(session, renames: $renames, picksModel: $picksModel)
            .sheet(isPresented: $moves) { LocationSheet(session: session) }
            .sheet(isPresented: $showsThings) { SessionThingsSheet(session: session) }
            .sheet(isPresented: $showsJobs) { BotsJobsSheet(session: session) }
    }
}

private struct SessionMenu: ViewModifier {
    let session: SessionRow
    @Environment(\.open) private var open
    @State private var renames = false
    @State private var picksModel = false
    @State private var moves = false

    func body(content: Content) -> some View {
        content
            .contextMenu { SessionActions(session: session, onRename: { renames = true }, onModel: { picksModel = true }, onPage: { open(.page(path: PiPage.sessionPath(session.id))) }, onPlace: { moves = true }) }
            .sessionSheets(session, renames: $renames, picksModel: $picksModel)
            .sheet(isPresented: $moves) { LocationSheet(session: session) }
    }
}

private struct Renaming: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let name: String
    let rename: (PiClient, String) async throws -> Void
    @Environment(SessionsModel.self) private var model
    @State private var draft = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, shown in if shown { draft = name } }
            .alert(title, isPresented: $isPresented) {
                TextField("Name", text: $draft)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let next = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !next.isEmpty, next != name else { return }
                    Task { await model.change { try await rename($0, next) } }
                }
            }
    }
}

extension View {
    /// A long press on a session's row or card.
    func sessionMenu(_ session: SessionRow) -> some View { modifier(SessionMenu(session: session)) }

    func renaming(
        _ isPresented: Binding<Bool>, _ title: String, _ name: String,
        rename: @escaping (PiClient, String) async throws -> Void
    ) -> some View {
        modifier(Renaming(isPresented: isPresented, title: title, name: name, rename: rename))
    }

    fileprivate func sessionSheets(_ session: SessionRow, renames: Binding<Bool>, picksModel: Binding<Bool>) -> some View {
        renaming(renames, "Rename session", session.name) { try await $0.rename(session: session.id, to: $1) }
            .sheet(isPresented: picksModel) { ModelPicker(target: .session(session.id)) }
    }
}

struct ArchivedView: View {
    @Environment(SessionsModel.self) private var model
    @State private var sessions: [ArchivedSession]?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Notice(text: error).listRowSeparator(.hidden) }
            ForEach(sessions ?? []) { session in
                HStack(spacing: 14) {
                    Glyph(session.id)
                    Text(session.name).lineLimit(1)
                    Spacer()
                    Button("Restore") {
                        Task {
                            await model.change { try await $0.restore(session) }
                            await load()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .overlay {
            if sessions?.isEmpty == true { ContentUnavailableView("Nothing archived", systemImage: "archivebox") }
            if sessions == nil, error == nil { ProgressView() }
        }
        .onCanvas()
        .navigationTitle("Archived")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            sessions = try await model.archivedSessions()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
