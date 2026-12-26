import SwiftUI

struct SessionsView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var search = ""
    @State private var opened: Set<String> = []
    @State private var starting: Start?

    /// A new session's sheet, in a place or none.
    struct Start: Identifiable {
        let id = UUID()
        var place: Place?
    }

    var body: some View {
        List {
            if let error = model.error { Notice(text: error).listRowSeparator(.hidden) }
            if search.isEmpty {
                let pinned = model.home.sessions.filter(\.isPinned)
                if !pinned.isEmpty {
                    Section("Pinned") { ForEach(pinned) { SessionLine(session: $0) } }
                        .listSectionSeparator(.hidden)
                }
                Section("Recent") {
                    ForEach(model.home.sessions.filter { !$0.isPinned }.prefix(6)) { SessionLine(session: $0) }
                }
                .listSectionSeparator(.hidden)
                if !model.home.places.isEmpty {
                    Section("Spaces") {
                        ForEach(model.home.places) { place in
                            placeLine(place)
                            if opened.contains(place.id) { sessionsBelow(place) }
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
                let loose = model.home.sessions.filter { $0.place == nil }
                if !loose.isEmpty {
                    Section("No space") { ForEach(loose) { SessionLine(session: $0) } }
                        .listSectionSeparator(.hidden)
                }
            } else {
                ForEach(found) { SessionLine(session: $0) }
            }
        }
        .listStyle(.plain)
        .overlay { if !search.isEmpty, found.isEmpty { ContentUnavailableView.search(text: search) } }
        .navigationTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search sessions")
        .refreshable { await model.refresh() }
        .toolbar {
            NavigationLink(value: Route.archived) { Label("Archived", systemImage: "archivebox") }
            Button("New session", systemImage: "square.and.pencil") { starting = Start() }
        }
        .sheet(item: $starting) { start in
            NewSessionSheet(place: start.place) { id in
                starting = nil
                open(.session(id: id, name: "New session"))
            }
        }
    }

    private var found: [SessionRow] {
        model.home.sessions.filter {
            $0.name.localizedStandardContains(search) || $0.place?.name.localizedStandardContains(search) == true
        }
    }

    private func placeLine(_ place: Place) -> some View {
        let isOpen = opened.contains(place.id)
        return HStack(spacing: 14) {
            Button {
                withAnimation(.snappy) { opened.formSymmetricDifference([place.id]) }
            } label: {
                HStack(spacing: 14) {
                    Glyph(place.id)
                    Text(place.name).font(.body.weight(.semibold)).lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityValue(isOpen ? "Open" : "Closed")
            Button { starting = Start(place: place) } label: {
                Image(systemName: "plus").frame(width: 44, height: 44).contentShape(.rect)
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("New session in \(place.name)")
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 8))
    }

    @ViewBuilder
    private func sessionsBelow(_ place: Place) -> some View {
        let sessions = model.sessions(in: place)
        if sessions.isEmpty {
            Text("No sessions here yet").foregroundStyle(.secondary).padding(.leading, 42).listRowSeparator(.hidden)
        }
        ForEach(sessions) { SessionLine(session: $0, below: true) }
    }
}

struct SessionLine: View {
    let session: SessionRow
    /// Below its place's line, which has the glyph and the name.
    var below = false
    /// In its place's own screen: no glyph, no place.
    var bare = false
    @Environment(\.open) private var open
    @Environment(SessionsModel.self) private var model

    var body: some View {
        Button { open(.session(id: session.id, name: session.name)) } label: {
            HStack(spacing: 14) {
                if bare { EmptyView() } else if below { Color.clear.frame(width: 28, height: 1) } else { Glyph(session.place?.id ?? session.id) }
                Group {
                    if let place = session.place, !below, !bare {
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
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 20))
        .sessionMenu(session)
        .swipeActions {
            Button("Archive", systemImage: "archivebox") { Task { await model.change { try await $0.archive(session.id) } } }
        }
        .swipeActions(edge: .leading) {
            if session.unread { MarkRead(session: session).tint(Pixel.action) }
            PinButton(session: session).tint(.orange)
        }
        .accessibilityElement(children: .combine)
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

    var body: some View {
        NavigationStack {
            Spacer()
                .safeAreaInset(edge: .bottom) { NewSessionComposer(place: place, onStarted: onStarted) }
                .navigationTitle("New session")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
        .presentationDetents([.height(220), .medium])
    }
}

struct InboxView: View {
    @Environment(SessionsModel.self) private var model

    var body: some View {
        List {
            if let error = model.error { Notice(text: error).listRowSeparator(.hidden) }
            ForEach(model.inbox) { SessionLine(session: $0) }
        }
        .listStyle(.plain)
        .overlay {
            if model.inbox.isEmpty, model.loaded {
                ContentUnavailableView("You’re caught up", systemImage: "tray", description: Text("New answers and failed runs show up here."))
            }
        }
        .navigationTitle("Inbox")
        .refreshable { await model.refresh() }
    }
}
