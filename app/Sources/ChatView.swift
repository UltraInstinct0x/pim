import SwiftUI

/// A session: what was said and done, live, and the message box.
struct ChatView: View {
    let id: String
    let name: String
    /// A subagent of the session, shown instead of its main agent.
    var agent: String?
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router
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
    /// The steps under way: the last item's, while one of them runs.
    private var liveSteps: String? {
        guard transcript?.working == true, let last = items.last, last.steps?.contains(where: { $0.state == .running }) == true else { return nil }
        return last.id
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let transcript {
                    if transcript.more {
                        Text("Earlier messages are in Pi Roam on your computer.").font(.pi(.footnote)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        // An answer ends where the person speaks again, or where nothing goes on.
                        let ends = item.kind == .answer && (index + 1 < items.count ? items[index + 1].kind == .input : !transcript.working)
                        ItemView(item: item, session: id, agent: agent, live: item.id == liveSteps, tail: transcript.tail ?? "", ends: ends)
                    }
                    if let pending {
                        VStack(alignment: .trailing, spacing: 8) {
                            ForEach(pending.files) { AttachmentThumb(file: $0, size: 120) }
                            if !pending.text.isEmpty { ItemView(item: Item(kind: .input, id: "pending", mine: true, text: pending.text)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(0.6)
                    }
                    if !transcript.writing.isEmpty { MarkdownText(transcript.writing) }
                    if transcript.working || pending != nil, transcript.writing.isEmpty, liveSteps == nil {
                        HStack(spacing: 10) {
                            Comet()
                            Text("Thinking")
                        }
                        .font(.pi(.subheadline))
                        .foregroundStyle(Theme.muted)
                    }
                    if !transcript.failure.isEmpty { Notice(text: transcript.failure) }
                    if agent == nil { ForEach(model.questions(in: id)) { QuestionCard(question: $0) } }
                } else if error == nil {
                    Comet(size: 22).frame(maxWidth: .infinity, minHeight: 300)
                }
                if let error { Notice(text: error) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
        }
        // Opens at the newest and follows it; a short conversation starts at the top.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 120 } action: { atEnd = $1 }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) { if agent == nil { bar } }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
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

    private var row: SessionRow? { model.session(id) }

    /// "Shop / Compare three systems", as Pi Roam's bar says where one is.
    private var bar: some View {
        TopBar {
            HStack(spacing: 6) {
                if transcript?.working == true { Comet(size: 14) }
                if let place = row?.place {
                    Text(place.name).foregroundStyle(Theme.muted).lineLimit(1).frame(maxWidth: 110, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    Text("/").foregroundStyle(Theme.muted)
                }
                Text(row?.name ?? transcript?.name ?? name).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        } end: {
            if let row { SessionMenuButton(session: row) }
        }
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 0) {
            if agent == nil, !agents.isEmpty { AgentsChip(agents: agents) { showsAgents = true }.padding(.horizontal, 12) }
            Composer(
                draft: cached,
                prompt: agent == nil ? "Message Pi…" : "Message \(name)…",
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
            } footer: {
                if agent == nil { ModelButton(target: .session(id)) }
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .overlay(alignment: .top) {
            if !atEnd {
                Button { withAnimation { position.scrollTo(edge: .bottom) } } label: {
                    Image(systemName: "arrow.down").font(.system(size: 15, weight: .medium)).frame(width: 38, height: 38)
                        .background(Theme.canvas, in: .circle).overlay { Circle().strokeBorder(Theme.line) }
                        .frame(width: 44, height: 44).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Jump to latest")
                .offset(y: -52)
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.2), value: atEnd)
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

struct ItemView: View {
    let item: Item
    /// The session it was said in, where its files are.
    var session = ""
    var agent: String?
    /// Its steps are under way, and what they last printed.
    var live = false
    var tail = ""
    /// The answer is whole: what can be done with it, and when it came.
    var ends = false
    @State private var copied = false

    var body: some View {
        switch item.kind {
        case .input: input
        case .answer:
            VStack(alignment: .leading, spacing: 4) {
                MarkdownText(item.text ?? "")
                if ends {
                    HStack(spacing: 2) {
                        Button {
                            UIPasteboard.general.string = item.text
                            copied = true
                        } label: {
                            Image(systemName: copied ? "checkmark" : "square.on.square").font(.system(size: 13)).frame(width: 32, height: 36, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Copy")
                        .sensoryFeedback(.success, trigger: copied) { _, now in now }
                        if let time { Text(time) }
                    }
                    .font(.pi(.footnote).monospacedDigit())
                    .foregroundStyle(Theme.muted)
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
            }
        case .steps: StepsView(steps: item.steps ?? [], session: session, agent: agent, live: live, tail: tail)
        }
    }

    private var time: String? {
        item.at.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .omitted, time: .shortened) }
    }

    private var input: some View {
        VStack(alignment: .trailing, spacing: 6) {
            // Only what someone or something else sent is named.
            if item.mine == false, let author = item.author, !author.isEmpty { Text(author).font(.pi(.footnote)).foregroundStyle(Theme.muted) }
            ForEach(item.files ?? [], id: \.path) { SentFileView(file: $0, session: session) }
            if let text = item.text, !text.isEmpty {
                HStack(alignment: .lastTextBaseline, spacing: 14) {
                    Text(text).textSelection(.enabled)
                    if let time { Text(time).font(.pi(.caption).monospacedDigit()).foregroundStyle(Theme.muted) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
            }
        }
        .padding(.leading, 40)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
