import GenuiKit
import SwiftUI
import UIKit

struct SessionView: View {
    let id: String
    let name: String
    /// A subagent of the session, shown instead of its main agent.
    var agent: String?
    @Environment(SessionsModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var transcript: Transcript?
    @State private var error: String?
    /// The composer's and the blocks' sends: the pending bubbles, and the one way a message reaches Pi.
    @State private var sender = SessionSender()
    /// The `dsh-ui` blocks' fields, answers and submit state, kept for the screen's life so a recycled row keeps them.
    @State private var genui = GenuiInteractionStore()
    /// The newest answer marked read, so each is marked once.
    @State private var readAt = 0.0
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var atEnd = true
    @State private var finished = 0
    @State private var threads = ThreadList()
    @State private var showsThreads = false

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

    /// A block's press goes through the same send as the composer, steering into the run under way; the press id is
    /// the request id so a retry is taken once.
    private var genuiHandler: GenuiActionHandler {
        let client = model.client
        let session = id
        let agent = self.agent
        return sender.handler { text, files, requestId, after in
            let landed = try await files.upload(to: session, client)
            try await client.send(text, files: landed, to: session, agent: agent, after: after, requestId: requestId)
            await Notifier.askOnce()
        }
    }

    var body: some View {
        let rows = self.rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let transcript {
                    if transcript.more {
                        Text("Earlier messages are in Pi on your computer.")
                            .font(.pi(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        chatRow(row)
                            .padding(.top, topGap(index: index, rows: rows, hasEarlier: transcript.more))
                    }
                    if hasTail(transcript) {
                        tail(transcript)
                            .padding(.top, tailGap(rows: rows, hasEarlier: transcript.more))
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
                if let error {
                    Notice(text: error)
                        .padding(.top, hasChatContent ? 22 : 0)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        // Opens at the newest and follows it; a short conversation starts at the top.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 120 } action: { atEnd = $1 }
        .onChange(of: sender.sent) { _, _ in position.scrollTo(edge: .bottom) }
        .scrollDismissesKeyboard(.interactively)
        .genuiInteractionStore(genui)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if !atEnd {
                    Button("Jump to latest", systemImage: "arrow.down") { withAnimation { position.scrollTo(edge: .bottom) } }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular, in: .circle)
                        .transition(.scale.combined(with: .opacity))
                }
                if agent == nil, !threads.threads.isEmpty {
                    ThreadsCapsule(list: threads) { showsThreads = true }
                }
                Composer(
                    prompt: agent == nil ? "Message Pi" : "Message \(name)",
                    working: transcript?.working == true,
                    onStop: { try await model.client.stop(id, agent: agent) },
                    modelTarget: agent == nil ? .session(id) : nil,
                    draft: draft
                ) { text, files, requestId, after in
                    let client = model.client
                    try await sender.send(text: text, files: files, requestId: requestId, after: after) { text, files, requestId, after in
                        let landed = try await files.upload(to: id, client)
                        try await client.send(text, files: landed, to: id, agent: agent, after: after, requestId: requestId)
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
            if agent == nil, let row = model.session(id) {
                SessionToolbarMenu(session: row, onThreads: { showsThreads = true })
            }
        }
        .toolbarVisibility(.hidden, for: .tabBar)
        .sensoryFeedback(.impact(weight: .light), trigger: sender.sent)
        .sensoryFeedback(.success, trigger: finished)
        .task(id: phase) {
            guard phase == .active else { return }
            if agent == nil { await model.refreshSources(in: id) }
            await follow()
        }
        .task(id: phase) {
            // A subagent has none of its own.
            while phase == .active && agent == nil && !Task.isCancelled {
                await refreshThreads()
                let working = transcript?.working == true || !threads.working.isEmpty
                try? await Task.sleep(for: .seconds(working ? 2 : 10))
            }
        }
        .sheet(isPresented: $showsThreads) {
            ThreadsSheet(list: threads, items: shown, session: id) { now in
                withAnimation(.snappy) { threads = now }
            }
        }
        .onDisappear { model.saveDrafts() }
    }

    private func inputs(_ items: [Item]) -> Int { items.count { $0.kind == .input && $0.mine == true } }

    /// What the chat draws: consecutive subagent reports and consecutive bot notices each folded into one row,
    /// everything else as itself, in order.
    private var rows: [ChatRow] { ChatRows.rows(shown) }

    @ViewBuilder private func chatRow(_ row: ChatRow) -> some View {
        switch row {
        case .item(let item):
            ItemView(item: item, session: id, agent: agent, agentName: agent == nil ? nil : name, draftKey: draftKey, live: item.id == liveSteps, tail: transcript?.tail ?? "", onGenuiAction: genuiHandler)
        case .reports(let reports):
            SubagentReportsRow(reports: reports, session: id, draftKey: draftKey, agent: agent) {
                Task { await refreshThreads() }
            }
        case .notices(let notices):
            BotNoticesRow(notices: notices)
        }
    }

    /// Report rows sit closer to what is beside them than the 22 pt between ordinary messages.
    private func topGap(index: Int, rows: [ChatRow], hasEarlier: Bool) -> CGFloat {
        guard index > 0 else {
            guard hasEarlier else { return 0 }
            return rows[index].isReport ? 10 : 22
        }
        return rows[index - 1].isReport || rows[index].isReport ? 10 : 22
    }

    private func tailGap(rows: [ChatRow], hasEarlier: Bool) -> CGFloat {
        guard let last = rows.last else { return hasEarlier ? 22 : 0 }
        return last.isReport ? 10 : 22
    }

    /// The newest words, steps, notices and documents wait under the messages with the ordinary gap between them.
    private func hasTail(_ transcript: Transcript) -> Bool {
        if !sender.pending.isEmpty || !transcript.writing.isEmpty || !transcript.failure.isEmpty { return true }
        if transcript.working, transcript.writing.isEmpty, liveSteps == nil { return true }
        return false
    }

    @ViewBuilder private func tail(_ transcript: Transcript) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            if !sender.pending.isEmpty {
                VStack(alignment: .trailing, spacing: 8) {
                    ForEach(sender.pending) { send in
                        VStack(alignment: .trailing, spacing: 8) {
                            ForEach(send.files) { AttachmentThumb(file: $0, size: 120) }
                            if !send.text.isEmpty { ItemView(item: Item(kind: .input, id: "pending-\(send.id)", mine: true, text: send.text)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(0.6)
                    }
                }
            }
            if !transcript.writing.isEmpty { MarkdownText(transcript.writing, settled: false) }
            if transcript.working || !sender.pending.isEmpty, transcript.writing.isEmpty, liveSteps == nil { Working() }
            if !transcript.failure.isEmpty { Notice(text: transcript.failure) }
        }
    }

    private var hasChatContent: Bool {
        guard let transcript else { return false }
        return transcript.more || !rows.isEmpty || hasTail(transcript)
    }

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
                sender.sawInputs(inputs(next.items ?? []))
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

    /// Reads the thread list again; a failure keeps the one shown.
    private func refreshThreads() async {
        if let now = try? await model.client.threads(of: id), now != threads {
            withAnimation(.snappy) { threads = now }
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

/// One row of a session's chat: an item as it came, a run of consecutive subagent reports folded together, or a run
/// of consecutive bot notices folded together.
nonisolated enum ChatRow: Identifiable, Equatable {
    case item(Item)
    case reports([Item])
    case notices([Item])

    /// A folded run is keyed by its first item, so a later one does not change the run's identity; an item by its own
    /// id.
    var id: String {
        switch self {
        case .item(let item): "item:\(item.id)"
        case .reports(let reports): "reports:\(reports.first?.id ?? "")"
        case .notices(let notices): "notices:\(notices.first?.id ?? "")"
        }
    }

    var isReport: Bool {
        if case .reports = self { return true }
        return false
    }
}

/// Subagent reports, bot notices and how runs of them read: grouping stays in the order they arrived; any other item
/// breaks a run. A report with no conversation left to read still belongs here, so its own words can be opened; two or
/// more consecutive bot notices fold into one row, while one stays the quiet NoticeRow it is.
nonisolated enum ChatRows {
    static func isBotNotice(_ item: Item) -> Bool {
        item.kind == .notice && item.icon == "bot"
    }

    static func rows(_ items: [Item]) -> [ChatRow] {
        var rows: [ChatRow] = []
        var reports: [Item] = []
        var notices: [Item] = []
        func flushReports() {
            guard !reports.isEmpty else { return }
            rows.append(.reports(reports))
            reports.removeAll(keepingCapacity: true)
        }
        func flushNotices() {
            guard !notices.isEmpty else { return }
            if notices.count == 1, let one = notices.first {
                rows.append(.item(one))
            } else {
                rows.append(.notices(notices))
            }
            notices.removeAll(keepingCapacity: true)
        }
        for item in items {
            if SubagentReports.isReport(item) {
                flushNotices()
                reports.append(item)
            } else if isBotNotice(item) {
                flushReports()
                notices.append(item)
            } else {
                flushReports()
                flushNotices()
                rows.append(.item(item))
            }
        }
        flushReports()
        flushNotices()
        return rows
    }
}

/// Subagent reports: a report is another agent's input that came as a report or a sibling conversation's message.
nonisolated enum SubagentReports {
    static func isReport(_ item: Item) -> Bool {
        item.kind == .input && item.mine == false && item.authorKind == .subagent && !item.isPluginThing
    }
}

/// Consecutive bot notices folded into one disclosure line ("3 bot notices"), closed at first; unfolded, each is the
/// quiet NoticeRow it is. The run is keyed by its first notice, so a notice arriving later keeps an open fold open.
struct BotNoticesRow: View {
    let notices: [Item]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, alignment: .leading)
                        .accessibilityHidden(true)
                    Text(summary)
                        .font(.pi(.footnote).weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.pi(.footnote).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summary)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityHint(open ? "Hides the bot notices" : "Shows the bot notices")
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(notices) { NoticeRow(item: $0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "3 bot notices": never folded for one, but worded sensibly if it is.
    var summary: String { notices.count == 1 ? "1 bot notice" : "\(notices.count) bot notices" }
}

nonisolated extension Collection where Element == Item {
    /// "3 subagent reports · 1 failed": how many there are, then the outcomes that need saying. Answered reports
    /// need no extra word; failed and stopped are always written, not only coloured.
    var subagentReportSummary: String {
        var parts = ["\(count) subagent report\(count == 1 ? "" : "s")"]
        let failed = count { $0.outcome == .failed }
        let stopped = count { $0.outcome == .stopped }
        if failed > 0 { parts.append("\(failed) failed") }
        if stopped > 0 { parts.append("\(stopped) stopped") }
        return parts.joined(separator: " · ")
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
    /// The subagent whose screen or thread this is: its answers are its own, not Pi's.
    var agentName: String?
    /// The composer draft a Quote from its answer writes into.
    var draftKey = ""
    /// Its steps are under way, and what they last printed.
    var live = false
    var tail = ""
    /// Inside a subagent's thread shown in the chat: a report there is its sender line and words, not another thread.
    var nested = false
    /// Where a settled answer's `dsh-ui` blocks send a press; nil leaves them read-only (a subagent report, a preview).
    var onGenuiAction: GenuiActionHandler? = nil
    @Environment(SessionsModel.self) private var model
    @State private var tools: MessageTools?

    var body: some View {
        Group {
            switch item.kind {
            case .input: input
            case .answer:
                VStack(alignment: .leading, spacing: 6) {
                    if let text = item.text, !text.isEmpty {
                        MarkdownText(text, selectable: false, itemID: item.id, onGenuiAction: onGenuiAction)
                            .onLongPressGesture(minimumDuration: 0.35) { openTools() }
                            .messageActions(text, canQuote: !draftKey.isEmpty, quote: quoteMessage)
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
        if item.kind == .answer {
            // In a subagent's thread the answer is the subagent's; on a session's screen it is Pi's.
            if let agentName, !agentName.isEmpty { who = agentName }
            else if item.authorKind == .subagent || item.authorKind == .agent { who = item.senderName }
            else { who = "Pi" }
        } else if item.mine == true { who = "You" }
        else { who = item.senderName }
        guard let at = item.at else { return who }
        return "\(who) · \(AnswerTime.label(at))"
    }

    /// Quotes the message into the composer the chip's source names.
    private func quoteMessage() {
        guard !draftKey.isEmpty, let text = item.text else { return }
        model.quote(text, source: origin, for: draftKey)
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
                    .messageActions(text, canQuote: !draftKey.isEmpty, quote: quoteMessage)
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
        if SubagentReports.isReport(item), !nested {
            SubagentReportsRow(reports: [item], session: session, draftKey: draftKey, agent: agent)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                SenderLine(item: item, session: session)
                ForEach(item.files ?? [], id: \.path) { SentFileView(file: $0, session: session) }
                if let text = item.text, !text.isEmpty {
                    Text(text)
                        .onLongPressGesture(minimumDuration: 0.35) { openTools() }
                        .messageActions(text, canQuote: !draftKey.isEmpty, quote: quoteMessage)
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

private extension View {
    /// What a long press opens, for VoiceOver: Copy always, Quote where a composer takes it.
    @ViewBuilder func messageActions(_ text: String, canQuote: Bool, quote: @escaping () -> Void) -> some View {
        if canQuote {
            self
                .accessibilityAction(named: Text("Copy")) { UIPasteboard.general.string = text }
                .accessibilityAction(named: Text("Quote")) { quote() }
        } else {
            self
                .accessibilityAction(named: Text("Copy")) { UIPasteboard.general.string = text }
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
