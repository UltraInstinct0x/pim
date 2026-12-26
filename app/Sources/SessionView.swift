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

    private var cached: String { "session-\(id)\(agent.map { "-\($0)" } ?? "")" }
    private var items: [Item] { transcript?.items ?? [] }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if let transcript {
                    if transcript.more {
                        Text("Earlier messages are in Pi on your computer.")
                            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                    ForEach(items) { ItemView(item: $0, session: id) }
                    if let pending {
                        VStack(alignment: .trailing, spacing: 8) {
                            ForEach(pending.files) { AttachmentThumb(file: $0, size: 120) }
                            if !pending.text.isEmpty { ItemView(item: Item(kind: .input, id: "pending", mine: true, text: pending.text)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(0.6)
                    }
                    if !transcript.writing.isEmpty { MarkdownText(transcript.writing) }
                    if transcript.working || pending != nil, transcript.writing.isEmpty { Working() }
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
                        .glassEffect(.regular.interactive(), in: .circle)
                        .transition(.scale.combined(with: .opacity))
                }
                if agent == nil, !agents.isEmpty { AgentsBar(agents: agents) { showsAgents = true } }
                Composer(
                    prompt: agent == nil ? "Message Pi" : "Message \(name)",
                    working: transcript?.working == true,
                    onStop: { try await model.client.stop(id, agent: agent) }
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
                } controls: { if agent == nil { ModelButton(target: .session(id)) } }
            }
            .animation(.snappy, value: atEnd)
        }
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
    }

    private func inputs(_ items: [Item]) -> Int { items.count { $0.kind == .input && $0.mine == true } }

    /// Shows what was last seen here at once, then each change as it comes.
    private func follow() async {
        if transcript == nil { transcript = Cache.read(Transcript.self, cached) }
        var seen: Transcript.Versions?
        while !Task.isCancelled {
            do {
                var next = try await model.client.session(id, agent: agent, seen: seen)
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
                if isNew { Cache.write(next, cached) }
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
        Label("Working", systemImage: "ellipsis")
            .symbolEffect(.variableColor.iterative, isActive: !still)
            .foregroundStyle(.secondary)
    }
}

struct ItemView: View {
    let item: Item
    /// The session it was said in, where its files are.
    var session = ""

    var body: some View {
        switch item.kind {
        case .input: input
        case .answer: MarkdownText(item.text ?? "")
        case .steps: StepsView(steps: item.steps ?? [])
        }
    }

    private var input: some View {
        VStack(alignment: .trailing, spacing: 4) {
            // Only what someone or something else sent is named.
            if item.mine == false, let author = item.author, !author.isEmpty {
                Text(author).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(item.files ?? [], id: \.path) { SentFileView(file: $0, session: session) }
            if let text = item.text, !text.isEmpty {
                Text(text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 20))
            }
        }
        .padding(.leading, 44)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct StepsView: View {
    let steps: [Step]
    @State private var isOpen = false

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.tool).font(.footnote.weight(.semibold))
                        if !step.detail.isEmpty {
                            Text(step.detail).font(.footnote.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            Label("\(steps.count) \(steps.count == 1 ? "step" : "steps")", systemImage: "checklist")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 32)
        }
        .tint(.secondary)
    }
}
