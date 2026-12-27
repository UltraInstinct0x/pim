import SwiftUI

/// Above the message box: the session's subagents, and how many run.
struct AgentsChip: View {
    let agents: [Agent]
    let onOpen: () -> Void

    var body: some View {
        let running = agents.count { $0.state == .working }
        Button(action: onOpen) {
            HStack(spacing: 8) {
                if running > 0 { Comet(size: 14) }
                Text("Subagents \(Text("· \(running > 0 ? "\(running) running" : "\(agents.count)")").foregroundStyle(Theme.muted))")
            }
            .font(.pi(.subheadline))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
            .outlined(Theme.edge)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// A session's subagents, each a way into what it does.
struct AgentsSheet: View {
    let agents: [Agent]
    let session: String
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(agents) { agent in
                NavigationLink(value: agent) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.name).lineLimit(1)
                            line(agent).font(.pi(.subheadline)).foregroundStyle(agent.state == .failed ? Theme.negative : Theme.muted)
                        }
                        Spacer(minLength: 8)
                        if agent.state == .working { Comet() }
                    }
                    .frame(minHeight: 44)
                }
                .listRowBackground(Theme.canvas)
                .swipeActions {
                    if agent.state == .working {
                        Button("Stop", systemImage: "stop.fill", role: .destructive) { Task { await model.change { try await $0.stop(session, agent: agent.id) } } }
                    }
                }
            }
            .listStyle(.plain)
            .onCanvas()
            .navigationDestination(for: Agent.self) { agent in
                ChatView(id: session, name: agent.name, agent: agent.id)
                    .navigationTitle(agent.name)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .navigationTitle("Subagents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .sheetLook()
    }

    private func line(_ agent: Agent) -> Text {
        switch agent.state {
        case .working: Text(agent.doing?.words ?? "Working")
        case .failed: Text("Failed")
        case .stopped: Text("Stopped")
        case .idle: Text("Done \(Date(timeIntervalSince1970: agent.touchedAt / 1000).ago)")
        }
    }
}

/// A question an agent asks, answered where it is shown.
struct QuestionCard: View {
    let question: Question
    /// Outside its session: whose it is, and the way there.
    var onOpen: (() -> Void)?
    @Environment(SessionsModel.self) private var model
    @State private var words = ""
    @State private var sending: String?
    @State private var showsPage = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { onOpen?() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.bubble")
                    Text(onOpen == nil ? "Question" : model.session(question.session)?.name ?? question.place).lineLimit(1)
                    Spacer(minLength: 0)
                    if onOpen != nil { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)) }
                }
                .font(.pi(.subheadline))
                .foregroundStyle(Theme.muted)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(onOpen == nil)
            Text(inlineMarkdown(question.question)).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            if !question.why.isEmpty { Text(question.why).font(.pi(.subheadline)).foregroundStyle(Theme.muted) }
            if !question.answerable {
                if PiPage.works {
                    choice("Answer in Pi Roam") { showsPage = true }
                } else {
                    Text("Answer this one in Pi Roam on your computer.").font(.pi(.subheadline)).foregroundStyle(Theme.muted)
                }
            } else if let choices = question.choices {
                VStack(spacing: 8) { ForEach(choices, id: \.self) { text in choice(text) { answer(text) } } }
            } else {
                HStack {
                    TextField("Your answer", text: $words, axis: .vertical).lineLimit(1...4)
                    Button("Answer") { answer(words) }
                        .fontWeight(.semibold)
                        .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending != nil)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
            }
            if let error { Notice(text: error) }
        }
        .padding(14)
        .outlined(corner: 6)
        .fullScreenCover(isPresented: $showsPage) { question.session.map { PiPage.session($0) } ?? PiPage(path: "/") }
        .contextMenu {
            Button("Skip this question", systemImage: "forward") { Task { await model.change { try await $0.decline(question) } } }
        }
        .sensoryFeedback(.success, trigger: sending) { old, now in old != nil && now == nil && error == nil }
    }

    private func choice(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(text).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if sending == text { Comet() }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .outlined(Theme.line)
        .disabled(sending != nil)
    }

    private func answer(_ text: String) {
        Task {
            sending = text
            defer { sending = nil }
            do {
                error = nil
                try await model.client.answer(question, text.trimmingCharacters(in: .whitespacesAndNewlines))
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// What can be done with a session: from its row held, and from its own bar.
struct SessionActions: View {
    let session: SessionRow
    let onRename: () -> Void
    let onPage: () -> Void
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        Button(session.isPinned ? "Unpin" : "Pin", systemImage: session.isPinned ? "pin.slash" : "pin") {
            Task { await model.change { try await $0.pin(session.id, !session.isPinned) } }
        }
        Button("Rename", systemImage: "pencil", action: onRename)
        if !model.home.places.isEmpty {
            Menu("Move", systemImage: "folder") {
                Picker("Move", selection: place) {
                    Text("Without a project").tag(String?.none)
                    ForEach(model.home.places) { Text($0.name).tag(Optional($0.id)) }
                }
            }
        }
        if PiPage.works { Button("Open in Pi Roam", systemImage: "macwindow", action: onPage) }
        // Archived sessions can be restored (the sidebar's Archive), so this asks nothing.
        Button("Archive", systemImage: "archivebox", role: .destructive) {
            router.gone(session.id)
            Task { await model.change { try await $0.archive(session.id) } }
        }
    }

    private var place: Binding<String?> {
        Binding { session.place?.id } set: { to in Task { await model.change { try await $0.move(session.id, to: to) } } }
    }
}

struct SessionMenuButton: View {
    let session: SessionRow
    @State private var renames = false
    @State private var showsPage = false

    var body: some View {
        Menu { SessionActions(session: session, onRename: { renames = true }, onPage: { showsPage = true }) } label: { IconLabel(icon: "ellipsis") }
            .buttonStyle(.plain)
            .accessibilityLabel("Session")
            .renaming($renames, "Rename session", session.name) { try await $0.rename(session: session.id, to: $1) }
            .fullScreenCover(isPresented: $showsPage) { PiPage.session(session.id) }
    }
}

private struct SessionMenu: ViewModifier {
    let session: SessionRow
    @State private var renames = false
    @State private var showsPage = false

    func body(content: Content) -> some View {
        content
            .contextMenu { SessionActions(session: session, onRename: { renames = true }, onPage: { showsPage = true }) }
            .renaming($renames, "Rename session", session.name) { try await $0.rename(session: session.id, to: $1) }
            .fullScreenCover(isPresented: $showsPage) { PiPage.session(session.id) }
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
            // Set before the alert shows: its field keeps what it starts with.
            .onChange(of: name, initial: true) { draft = name }
            .alert(title, isPresented: $isPresented) {
                TextField("Name", text: $draft)
                Button("Cancel", role: .cancel) { draft = name }
                Button("Save") {
                    let next = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !next.isEmpty, next != name else { return }
                    Task { await model.change { try await rename($0, next) } }
                }
            }
    }
}

extension View {
    /// A long press on a session's row.
    func sessionMenu(_ session: SessionRow) -> some View { modifier(SessionMenu(session: session)) }

    func renaming(
        _ isPresented: Binding<Bool>, _ title: String, _ name: String,
        rename: @escaping (PiClient, String) async throws -> Void
    ) -> some View {
        modifier(Renaming(isPresented: isPresented, title: title, name: name, rename: rename))
    }
}

/// What waits for the person, in any session.
struct InboxSheet: View {
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(model.questions) { question in
                        QuestionCard(question: question) {
                            guard let session = model.session(question.session) else { return }
                            dismiss()
                            router.show(.session(id: session.id, name: session.name))
                        }
                    }
                }
                .padding(16)
            }
            .overlay { if model.questions.isEmpty { Text("Nothing is waiting for you.").foregroundStyle(Theme.muted) } }
            .onCanvas()
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .sheetLook()
    }
}

struct ArchiveSheet: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [ArchivedSession]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error { Notice(text: error).listRowBackground(Theme.canvas) }
                ForEach(sessions ?? []) { session in
                    HStack(spacing: 12) {
                        Text(session.name).lineLimit(1)
                        Spacer()
                        Button("Restore") {
                            Task {
                                await model.change { try await $0.restore(session) }
                                await load()
                            }
                        }
                        .font(.pi(.subheadline))
                        .buttonStyle(.borderless)
                    }
                    .frame(minHeight: 40)
                    .listRowBackground(Theme.canvas)
                }
            }
            .listStyle(.plain)
            .overlay {
                if sessions?.isEmpty == true { Text("Nothing is archived.").foregroundStyle(Theme.muted) }
                if sessions == nil, error == nil { Comet(size: 22) }
            }
            .onCanvas()
            .navigationTitle("Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
        .sheetLook()
    }

    private func load() async {
        do {
            sessions = try await model.client.archived()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asks = false
    @State private var showsPage = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Pi", value: model.client?.account.origin.host() ?? "")
                    if PiPage.works { Button("Open Pi Roam", systemImage: "macwindow") { showsPage = true } }
                    if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link(destination: settings) { Label("Notifications", systemImage: "bell") }
                    }
                } footer: { Text("Models, machines, plugins and everything else are set up in Pi Roam itself.") }
                Section {
                    Button("Sign out", role: .destructive) { asks = true }
                        .confirmationDialog("Sign out of this Pi?", isPresented: $asks, titleVisibility: .visible) {
                            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
                        }
                } footer: { Text("An unofficial app. Pi Roam is made by Earendil, who don’t make or endorse this.") }
            }
            .listRowBackground(Theme.fill)
            .onCanvas()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .fullScreenCover(isPresented: $showsPage) { PiPage(path: "/") }
        }
        .presentationDetents([.medium, .large])
        .sheetLook()
    }
}
