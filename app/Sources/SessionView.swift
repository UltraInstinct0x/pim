import SwiftUI

struct SessionView: View {
    let id: String
    let name: String
    /// A subagent of the session, shown instead of its main agent.
    var agent: String?
    @Environment(SessionsModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var transcript: Transcript?
    @State private var error: String?
    /// Sent, not in the transcript yet: shown at once. `after` is how many inputs there were before it.
    @State private var pending: (text: String, files: [Attachment], after: Int)?
    /// The newest answer marked read, so each is marked once.
    @State private var readAt = 0.0
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var atEnd = true
    @State private var sent = 0
    @State private var finished = 0
    @State private var agents: [Agent] = []
    @State private var showsAgents = false

    /// The composer's draft for this session (or subagent): where a Quote writes and what is typed stays while the
    /// app runs.
    private var draftKey: String { agent.map { "\(id)/\($0)" } ?? id }
    private var draft: ComposerDraft { model.draft(for: draftKey) }

    private var cached: String { "session-\(id)\(agent.map { "-\($0)" } ?? "")" }
    private var items: [Item] { transcript?.items ?? [] }
    /// What the chat draws: a bots plugin input stays out, the plugin has a screen of its own for it.
    private var shown: [Item] { items.filter { !$0.isPluginThing } }
    /// The steps under way: the last item's, while one of them runs.
    private var liveSteps: String? {
        guard transcript?.working == true, let last = shown.last, last.steps?.contains(where: { $0.state == .running }) == true else { return nil }
        return last.id
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if let transcript {
                    if transcript.more {
                        Text("Earlier messages are in Pi on your computer.")
                            .font(.pi(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                    ForEach(shown) { item in
                        ItemView(item: item, session: id, agent: agent, draftKey: draftKey, live: item.id == liveSteps, tail: transcript.tail ?? "")
                    }
                    if let pending {
                        VStack(alignment: .trailing, spacing: 8) {
                            ForEach(pending.files) { AttachmentThumb(file: $0, size: 120) }
                            if !pending.text.isEmpty { ItemView(item: Item(kind: .input, id: "pending", mine: true, text: pending.text)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(0.6)
                    }
                    if !transcript.writing.isEmpty { MarkdownText(transcript.writing, settled: false) }
                    if transcript.working || pending != nil, transcript.writing.isEmpty, liveSteps == nil { Working() }
                    if !transcript.failure.isEmpty { Notice(text: transcript.failure) }
                    if agent == nil {
                        ForEach(model.documents.filter { $0.session == id }) { DocumentLine(document: $0) }
                        ForEach(model.questions(in: id)) { QuestionCard(question: $0, inSession: true) }
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
                if let error { Notice(text: error) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        // Opens at the newest and follows it; a short conversation starts at the top.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 120 } action: { atEnd = $1 }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if !atEnd {
                    Button("Jump to latest", systemImage: "arrow.down") { withAnimation { position.scrollTo(edge: .bottom) } }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular, in: .circle)
                        .transition(.scale.combined(with: .opacity))
                }
                if agent == nil, !agents.isEmpty { AgentsBar(agents: agents) { showsAgents = true } }
                Composer(
                    prompt: agent == nil ? "Message Pi" : "Message \(name)",
                    working: transcript?.working == true,
                    onStop: { try await model.client.stop(id, agent: agent) },
                    modelTarget: agent == nil ? .session(id) : nil,
                    draft: draft
                ) { text, files, requestId, after in
                    let before = pending
                    pending = (text, files, inputs(items))
                    sent += 1
                    position.scrollTo(edge: .bottom)
                    do {
                        let landed = try await files.upload(to: id, model.client)
                        try await model.client.send(text, files: landed, to: id, agent: agent, after: after, requestId: requestId)
                    } catch {
                        pending = before
                        throw error
                    }
                    await Notifier.askOnce()
                } destination: { EmptyView() }
            }
            .animation(.snappy, value: atEnd)
        }
        .onCanvas()
        .navigationSubtitle(model.label)
        .navigationTitle(agent == nil ? transcript?.name ?? name : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if agent == nil, let row = model.session(id) { SessionToolbarMenu(session: row) }
        }
        .toolbarVisibility(.hidden, for: .tabBar)
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        .sensoryFeedback(.success, trigger: finished)
        .task(id: phase) {
            guard phase == .active else { return }
            await follow()
        }
        .task(id: phase) {
            // A subagent has none of its own.
            while phase == .active && agent == nil && !Task.isCancelled {
                if let now = try? await model.client.agents(of: id), now != agents { withAnimation(.snappy) { agents = now } }
                try? await Task.sleep(for: .seconds(transcript?.working == true ? 2 : 10))
            }
        }
        .sheet(isPresented: $showsAgents) { AgentsSheet(agents: agents, session: id) }
        .onDisappear { model.saveDrafts() }
    }

    private func inputs(_ items: [Item]) -> Int { items.count { $0.kind == .input && $0.mine == true } }

    /// Shows what was last seen here at once, then each change as it comes.
    private func follow() async {
        if transcript == nil { transcript = model.cache.read(Transcript.self, cached) }
        var seen: Transcript.Versions?
        while !Task.isCancelled {
            do {
                var next = try await model.client.session(id, agent: agent, seen: seen)
                guard !Task.isCancelled, !model.signedOut else { return }
                if next.items == nil {
                    next.items = transcript?.items
                    next.more = transcript?.more ?? false
                }
                if transcript?.working == true, !next.working, next.failure.isEmpty { finished += 1 }
                if let pending, inputs(next.items ?? []) > pending.after { self.pending = nil }
                let isNew = next.versions.items != seen?.items
                seen = next.versions
                if next != transcript { transcript = next }
                error = nil
                if isNew { model.cache.write(next, cached) }
                await markRead(next)
                // An answer being written changes many times a second: a few redraws of them are enough.
                try? await Task.sleep(for: .milliseconds(120))
            } catch PiError.signedOut {
                return await model.refresh()
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
                seen = nil
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func markRead(_ transcript: Transcript) async {
        guard agent == nil, !transcript.working, let at = transcript.items?.last(where: { $0.kind == .answer })?.at, at > readAt else { return }
        if (try? await model.client.markRead(id, at: at)) != nil {
            readAt = at
            await model.refresh()
        }
    }
}

struct Working: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Label("Thinking", systemImage: "ellipsis")
            .symbolEffect(.variableColor.iterative, isActive: !still)
            .foregroundStyle(.secondary)
    }
}

struct ItemView: View {
    let item: Item
    /// The session it was said in, where its files are.
    var session = ""
    var agent: String?
    /// The composer draft a Quote from its answer writes into.
    var draftKey = ""
    /// Its steps are under way, and what they last printed.
    var live = false
    var tail = ""
    /// Inside a subagent's thread shown in the chat: a report there is its sender line and words, not another thread.
    var nested = false
    @Environment(SessionsModel.self) private var model
    @State private var tools: MessageTools?

    var body: some View {
        Group {
            switch item.kind {
            case .input: input
            case .answer:
                VStack(alignment: .leading, spacing: 6) {
                    if let text = item.text, !text.isEmpty {
                        MarkdownText(text, selectable: false)
                            .onLongPressGesture(minimumDuration: 0.35) { openTools() }
                    }
                    if let images = item.images, !images.isEmpty {
                        ChatImageGrid(images: images, session: session, agent: agent)
                    }
                    if !draftKey.isEmpty {
                        AnswerFoot(text: item.text ?? "", at: item.at, draftKey: draftKey, source: origin)
                    }
                }
            case .steps:
                StepsView(
                    steps: item.steps ?? [], session: session, agent: agent, live: live, tail: tail,
                    featuredImages: item.featuredImages ?? []
                )
            case .widget: WidgetCard(item: item, session: session)
            case .notice: NoticeRow(item: item)
            }
        }
        .sheet(item: $tools) { tools in
            MessageToolsSheet(message: tools.text, source: tools.source, canQuote: !draftKey.isEmpty) { quoted in
                model.quote(quoted, source: tools.source, for: draftKey)
            }
        }
    }

    /// Who said the message and when, named on its quote chip.
    private var origin: String {
        let who: String
        if item.kind == .answer { who = "Pi" }
        else if item.mine == true { who = "You" }
        else { who = item.senderName }
        guard let at = item.at else { return who }
        return "\(who) · \(AnswerTime.label(at))"
    }

    /// Opens the message's writing tools (Copy, Quote) with its words selectable.
    private func openTools() {
        let text = item.text ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        tools = MessageTools(text: text, source: origin)
    }

    @ViewBuilder private var input: some View {
        if item.mine == false {
            theirs
        } else {
            mine
        }
    }

    /// The person's own: a bubble on the right.
    private var mine: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(item.files ?? [], id: \.path) { SentFileView(file: $0, session: session) }
            if let text = item.text, !text.isEmpty {
                UserBubbleText(text: text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 20))
                    .onLongPressGesture(minimumDuration: 0.35) { openTools() }
            }
            if let images = item.images, !images.isEmpty {
                ChatImageGrid(images: images, session: session, agent: agent)
            }
        }
        .padding(.leading, 44)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Someone else's: on the left, under who sent it. A subagent's report is its thread; the rest their words.
    @ViewBuilder private var theirs: some View {
        if item.authorKind == .subagent, let conversation = item.conversation, !conversation.isEmpty, !nested {
            SubagentThread(item: item, session: session, draftKey: draftKey)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                SenderLine(item: item, session: session)
                ForEach(item.files ?? [], id: \.path) { SentFileView(file: $0, session: session) }
                if let text = item.text, !text.isEmpty {
                    Text(text)
                        .onLongPressGesture(minimumDuration: 0.35) { openTools() }
                }
                if let images = item.images, !images.isEmpty {
                    ChatImageGrid(images: images, session: session, agent: agent)
                }
            }
            .padding(.trailing, 44)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A quiet line another plugin's entry draws in the chat (a bot's notice, a comms checkpoint, a coordinator's report,
/// a voice call, a reaction, loaded commands): an icon, a line, and what it holds under Details. Its words are plain
/// text from the plugin, never HTML.
struct NoticeRow: View {
    let item: Item

    var symbol: String {
        switch item.icon {
        case "bot": "cpu"
        case "comms": "bubble.left.and.text.bubble.right"
        case "report": "doc.text"
        case "voice": "phone"
        case "reaction": "hand.thumbsup"
        case "ask": "questionmark.circle"
        default: "info.circle"
        }
    }

    var tint: Color {
        switch item.tone {
        case "warning": .orange
        case "error": .red
        default: .secondary
        }
    }

    var lineTint: Color { item.title == nil ? .secondary : .primary }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.pi(.footnote))
                .foregroundStyle(tint)
                .frame(width: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                if let title = item.title, !title.isEmpty {
                    Text(title).font(.pi(.footnote).weight(.semibold))
                }
                if let text = item.text, !text.isEmpty {
                    Text(text)
                        .font(.pi(.footnote))
                        .foregroundStyle(lineTint)
                        .textSelection(.enabled)
                }
                if let detail = item.detail, !detail.isEmpty {
                    DisclosureGroup("Details") {
                        Text(detail)
                            .font(.pi(.footnote))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    .font(.pi(.footnote))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4)
    }
}
