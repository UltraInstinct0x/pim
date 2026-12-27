import SwiftUI

/// Pi Roam's sidebar: something new, search, the sessions pinned, those in no project, and each project with its own.
struct Sidebar: View {
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router
    @AppStorage("open-projects") private var openProjects = ""
    @State private var search = ""
    @State private var searches = false
    @State private var sheet: Sheet?
    @State private var makes = false
    @State private var name = ""
    @FocusState private var typing: Bool

    enum Sheet: String, Identifiable { case archive, inbox, settings; var id: Self { self } }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    row(icon: "plus", "New") { router.show(.start(nil)) }
                    Menu {
                        Button("New session", systemImage: "square.and.pencil") { router.show(.start(nil)) }
                        Button("New project", systemImage: "folder.badge.plus") { makes = true }
                    } label: { IconLabel(icon: "ellipsis", size: 16) }
                        .accessibilityLabel("New…")
                }
                if searches {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").font(.system(size: 16)).frame(width: 20).foregroundStyle(Theme.muted)
                        TextField("Search sessions", text: $search).focused($typing).autocorrectionDisabled().submitLabel(.done)
                        IconButton("End search", "xmark", size: 14) {
                            search = ""
                            searches = false
                        }
                    }
                    .padding(.leading, 12)
                    .frame(height: 46)
                } else {
                    row(icon: "magnifyingglass", "Search") {
                        searches = true
                        typing = true
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let error = model.error { Notice(text: error).padding(12) }
                    if searches, !search.isEmpty { results } else { tree }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await model.refresh() }
            foot
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .archive: ArchiveSheet()
            case .inbox: InboxSheet()
            case .settings: SettingsSheet()
            }
        }
        .alert("New project", isPresented: $makes) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Create") {
                let made = name.trimmingCharacters(in: .whitespacesAndNewlines)
                name = ""
                guard !made.isEmpty else { return }
                Task { await model.change { try await $0.makeSpace(made) } }
            }
        }
    }

    @ViewBuilder
    private var tree: some View {
        let pinned = model.home.sessions.filter(\.isPinned)
        if !pinned.isEmpty {
            Text("Pinned").font(.pi(.footnote)).foregroundStyle(Theme.muted).padding(.horizontal, 12).frame(height: 28)
            // Each part of the list has rows of its own: one that moves between them is drawn anew.
            ForEach(pinned, id: \.pinnedRow) { SessionLine(session: $0) }
            Color.clear.frame(height: 12)
        }
        ForEach(model.sessions(in: nil), id: \.looseRow) { SessionLine(session: $0) }
        ForEach(model.home.places) { place in
            ProjectLine(place: place, isOpen: isOpen(place)) { toggle(place) }
            if isOpen(place) {
                let inside = model.sessions(in: place)
                ForEach(inside, id: \.projectRow) { SessionLine(session: $0, depth: 1) }
                if inside.isEmpty {
                    Text("Nothing here yet").font(.pi(.subheadline)).foregroundStyle(Theme.muted).padding(.leading, 44).frame(height: 38)
                }
            }
        }
        Color.clear.frame(height: 8)
        row(icon: "archivebox", "Archive") { sheet = .archive }
    }

    @ViewBuilder
    private var results: some View {
        let found = model.home.sessions.filter { $0.name.localizedStandardContains(search) || $0.place?.name.localizedStandardContains(search) == true }
        ForEach(found, id: \.foundRow) { SessionLine(session: $0, showsPlace: true) }
        if found.isEmpty { Text("No session has this in its name.").foregroundStyle(Theme.muted).padding(12) }
    }

    private var foot: some View {
        HStack(spacing: 2) {
            Button { router.show(.start(nil)) } label: { Mark(size: 22).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Start")
            Spacer()
            IconButton("Inbox", "tray") { sheet = .inbox }
                .overlay(alignment: .topTrailing) {
                    if !model.questions.isEmpty { Circle().fill(Theme.primary).frame(width: 8, height: 8).padding(9) }
                }
                .accessibilityValue(model.questions.isEmpty ? "" : "\(model.questions.count) waiting")
            IconButton("Settings", "gearshape") { sheet = .settings }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func row(icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 20)
                Text(title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
    }

    /// Projects with something new or at work start open.
    private func isOpen(_ place: Place) -> Bool { openProjects.contains(place.id) }

    private func toggle(_ place: Place) {
        withAnimation(.snappy(duration: 0.2)) {
            openProjects = isOpen(place) ? openProjects.replacingOccurrences(of: place.id + " ", with: "") : openProjects + place.id + " "
        }
    }
}

/// A row darkens under the finger, as Pi Roam's do.
struct RowPress: ButtonStyle {
    var isChosen = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(isChosen || configuration.isPressed ? Theme.edge : .clear, in: .rect(cornerRadius: Theme.corner))
    }
}

struct ProjectLine: View {
    let place: Place
    let isOpen: Bool
    let onToggle: () -> Void
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router
    @State private var renames = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                Image(systemName: "folder").font(.system(size: 16)).frame(width: 20)
                Text(place.name).lineLimit(1)
                Spacer(minLength: 4)
                if !isOpen, let state = inside { StatusMark(state: state) }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .contextMenu {
            Button("New session here", systemImage: "square.and.pencil") { router.show(.start(place)) }
            Button("Rename", systemImage: "pencil") { renames = true }
        }
        .renaming($renames, "Rename project", place.name) { try await $0.rename(space: place.id, to: $1) }
    }

    /// What a folded project has going on.
    private var inside: SessionRow.Mark? {
        let marks = model.sessions(in: place).compactMap(\.mark)
        return [.failed, .waiting, .new, .working].first { marks.contains($0) }
    }
}

struct SessionLine: View {
    let session: SessionRow
    var depth = 0
    var showsPlace = false
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let isShown = if case .session(session.id, _) = router.shown { true } else { false }
        Button { router.show(.session(id: session.id, name: session.name)) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.name).lineLimit(1)
                    if showsPlace, let place = session.place { Text(place.name).font(.pi(.footnote)).foregroundStyle(Theme.muted) }
                }
                Spacer(minLength: 4)
                if let mark = session.mark { StatusMark(state: mark) } else {
                    Text(session.touched.ago).font(.pi(.footnote)).foregroundStyle(Theme.muted)
                }
            }
            .foregroundStyle(isShown || session.unread ? Theme.text : Theme.muted)
            .padding(.leading, depth == 0 ? 12 : 44)
            .padding(.trailing, 12)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress(isChosen: isShown))
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .sessionMenu(session)
    }
}

/// What a session's row says instead of its time.
struct StatusMark: View {
    let state: SessionRow.Mark

    var body: some View {
        switch state {
        case .working: Comet(size: 14)
        case .new: dot(Theme.primary, "New answer")
        case .waiting: dot(Theme.brand[2], "Needs you")
        case .failed: dot(Theme.negative, "Failed")
        }
    }

    private func dot(_ color: Color, _ label: String) -> some View {
        Circle().fill(color).frame(width: 8, height: 8).padding(3).accessibilityLabel(label)
    }
}

private extension SessionRow {
    var pinnedRow: String { "pinned " + id }
    var looseRow: String { "loose " + id }
    var projectRow: String { "\(place?.id ?? "") " + id }
    var foundRow: String { "found " + id }
}
