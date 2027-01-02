import SwiftUI
import UIKit

/// Above the message box: how many subagent threads the session has (the ones not archived), how many work, and how
/// many failed; its press opens the Threads sheet. Shown only while a thread is not archived.
struct ThreadsCapsule: View {
    let list: ThreadList
    let onOpen: () -> Void

    var body: some View {
        let active = list.threads
        let working = list.working
        let shown = working.isEmpty ? active : working
        Button(action: onOpen) {
            HStack(spacing: 10) {
                HStack(spacing: -7) {
                    ForEach(shown.prefix(4)) { thread in
                        Glyph(thread.name, size: 18).padding(4).background(Color(.systemBackground), in: .circle)
                    }
                }
                Text(list.summary).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.pi(.footnote).weight(.semibold)).foregroundStyle(.secondary)
            }
            .font(.pi(.subheadline))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(list.summary))
        .accessibilityHint("Shows the session’s threads")
    }
}

/// A session's threads: its subagents grouped as Pi Roam's page groups them (Failed, Running, Done, then the archived
/// ones behind a fold), with Archive/Restore (Archive all done for the finished ones), a name filter from eight rows,
/// each row's last report preview and a way into its transcript. Under them, the other agents and conversations that
/// wrote in the session's chat ("Other agents here"). An older plugin's list works the same without the extra fields
/// and archive actions.
struct ThreadsSheet: View {
    let session: String
    /// The session's chat as loaded: thread previews and "Other agents here" come from it.
    let items: [Item]
    /// Called whenever the sheet reads a newer thread list, so the session's capsule keeps in step.
    var onChange: ((ThreadList) -> Void)? = nil
    @State private var list: ThreadList
    @State private var query = ""
    @State private var showsArchived = false
    /// The threads whose archive or restore is under way: their controls wait.
    @State private var busy: Set<String> = []
    @State private var archivingAll = false
    @State private var error: String?
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.open) private var open

    init(list: ThreadList, items: [Item], session: String, onChange: ((ThreadList) -> Void)? = nil) {
        self.session = session
        self.items = items
        self.onChange = onChange
        _list = State(initialValue: list)
    }

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shown: [AgentThread] { list.threads.filter(matches) }
    private var shownArchived: [AgentThread] { list.archivedThreads.filter(matches) }
    private var failed: [AgentThread] { shown.filter { $0.group == .failed } }
    private var running: [AgentThread] { shown.filter { $0.group == .running } }
    private var done: [AgentThread] { shown.filter { $0.group == .done } }
    private var others: [OtherAgent] {
        OtherAgents.derive(items: items, session: session, threads: list.threads + list.archivedThreads)
    }
    /// From eight rows on (or while a name is typed) a filter narrows the list by name.
    private var showsFilter: Bool { list.threads.count + list.archivedThreads.count >= 8 || !needle.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                if list.threads.isEmpty, list.archivedThreads.isEmpty, others.isEmpty, error == nil {
                    ContentUnavailableView(
                        "No threads yet",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Subagents this session starts appear here.")
                    )
                    .listRowSeparator(.hidden)
                }
                if showsFilter {
                    TextField("Filter by name", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .listRowSeparator(.hidden)
                }
                if !failed.isEmpty {
                    Section("Failed") {
                        ForEach(failed) { threadRow($0) }
                    }
                }
                if !running.isEmpty {
                    Section("Running") {
                        ForEach(running) { threadRow($0) }
                    }
                }
                if !done.isEmpty {
                    Section {
                        ForEach(done) { threadRow($0) }
                    } header: {
                        HStack(spacing: 8) {
                            Text("Done")
                            Spacer(minLength: 8)
                            if list.canArchiveThreads, list.finished.count >= 2, needle.isEmpty {
                                if archivingAll {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button("Archive all done") { archiveAll() }
                                        .font(.pi(.footnote).weight(.medium))
                                        .textCase(nil)
                                        .disabled(archivingAll)
                                }
                            }
                        }
                    }
                }
                if !list.archivedThreads.isEmpty {
                    archivedSection
                }
                if !others.isEmpty {
                    otherSection
                }
                if let error {
                    Notice(text: error)
                        .listRowSeparator(.hidden)
                }
            }
            .navigationTitle("Threads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            // Follows while the sheet stays open, so a thread starting or finishing shows as it happens.
            .task {
                await reload()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(list.working.isEmpty ? 6 : 2))
                    if Task.isCancelled { return }
                    await reload()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func matches(_ thread: AgentThread) -> Bool {
        let words = needle.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        return words.allSatisfy { thread.name.localizedCaseInsensitiveContains($0) }
    }

    /// One thread not archived: its press opens its transcript; Archive and Stop (while it works) in its swipe
    /// actions and long-press menu, with Open and Copy name.
    private func threadRow(_ thread: AgentThread) -> some View {
        let pending = busy.contains(thread.conversation) || archivingAll
        let report = ThreadPreview.lastItem(for: thread.conversation, in: items)
        let openThread = {
            dismiss()
            open(.conversation(session: session, conversation: thread.conversation, name: thread.name))
        }
        return Button(action: openThread) {
            rowLabel(thread, report: report, pending: pending)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken(thread, report: report, archived: false))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if list.canArchiveThreads {
                Button("Archive", systemImage: "archivebox") { archive(thread, true) }
                    .disabled(pending)
            }
            if thread.isWorking {
                Button("Stop", systemImage: "stop.fill", role: .destructive) { stop(thread) }
                    .disabled(pending)
            }
        }
        .contextMenu {
            Button("Open \(thread.name)", systemImage: "arrow.up.forward.app", action: openThread)
            if thread.isWorking {
                Button("Stop", systemImage: "stop.fill") { stop(thread) }
            }
            if list.canArchiveThreads {
                Button("Archive", systemImage: "archivebox") { archive(thread, true) }
            }
            Button("Copy name", systemImage: "doc.on.doc") { UIPasteboard.general.string = thread.name }
        }
    }

    /// The archived threads behind a fold that starts closed, with how many there are on its line.
    private var archivedSection: some View {
        Section {
            Button {
                withAnimation(.snappy) { showsArchived.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "archivebox")
                        .font(.pi(.body))
                        .foregroundStyle(.secondary)
                    Text("Archived").fontWeight(.medium)
                    Spacer(minLength: 8)
                    Text("\(list.archivedThreads.count)").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.pi(.footnote).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showsArchived ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Archived")
            .accessibilityValue(showsArchived ? "Open" : "Closed")
            .accessibilityHint(showsArchived ? "Hides archived threads" : "Shows archived threads")
            if showsArchived {
                ForEach(shownArchived) { archivedRow($0) }
            }
        }
    }

    /// One archived thread: its press opens its transcript; Restore brings it back among the active ones.
    private func archivedRow(_ thread: AgentThread) -> some View {
        let pending = busy.contains(thread.conversation) || archivingAll
        let report = ThreadPreview.lastItem(for: thread.conversation, in: items)
        let openThread = {
            dismiss()
            open(.conversation(session: session, conversation: thread.conversation, name: thread.name))
        }
        return Button(action: openThread) {
            rowLabel(thread, report: report, pending: pending)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken(thread, report: report, archived: true))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if list.canArchiveThreads {
                Button("Restore", systemImage: "arrow.uturn.backward") { archive(thread, false) }
                    .disabled(pending)
            }
        }
        .contextMenu {
            Button("Open \(thread.name)", systemImage: "arrow.up.forward.app", action: openThread)
            if list.canArchiveThreads {
                Button("Restore", systemImage: "arrow.uturn.backward") { archive(thread, false) }
            }
            Button("Copy name", systemImage: "doc.on.doc") { UIPasteboard.general.string = thread.name }
        }
    }

    /// The other senders in the chat: another session's agent (a chief, a bot) or a conversation that is no thread
    /// the session lists. Pressing one opens its session or conversation.
    private var otherSection: some View {
        Section("Other agents here (\(others.count))") {
            ForEach(others) { other in
                Button {
                    dismiss()
                    switch other.target {
                    case .session(let id):
                        open(.session(id: id, name: other.name))
                    case .conversation(let session, let conversation):
                        open(.conversation(session: session, conversation: conversation, name: other.name))
                    }
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Glyph(other.name)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(other.name).fontWeight(.semibold).lineLimit(1)
                            if !other.preview.isEmpty {
                                Text(other.preview)
                                    .font(.pi(.footnote))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 6)
                        if other.at > 0 {
                            Text(Date(timeIntervalSince1970: other.at / 1000).ago)
                                .font(.pi(.footnote))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.pi(.caption).weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(other.name), other agent here\(other.preview.isEmpty ? "" : ", \(other.preview)")")
            }
        }
    }

    private func rowLabel(_ thread: AgentThread, report: Item?, pending: Bool) -> some View {
        let preview = ThreadPreview.text(report?.text ?? "")
        return HStack(alignment: .top, spacing: 14) {
            Glyph(thread.name)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(thread.name).fontWeight(.semibold).lineLimit(1)
                    if thread.forked == true {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.pi(.caption))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Forked from the main conversation")
                    }
                    if let model = thread.modelLabel(main: list.mainModel) {
                        Text(model)
                            .font(.pi(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    time(thread)
                }
                Text(status(thread, report: report))
                    .font(.pi(.subheadline))
                    .foregroundStyle(thread.state == .failed ? .red : .secondary)
                    .lineLimit(2)
                if !preview.isEmpty {
                    Text(preview)
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if pending { ProgressView().controlSize(.small) }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    /// While it works, the working mark and how long it has run; else how long since its last activity.
    @ViewBuilder private func time(_ thread: AgentThread) -> some View {
        if thread.isWorking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                if let since = thread.doing?.since, since > 0 {
                    Text(ThreadCopy.elapsed(since: since))
                        .font(.pi(.footnote).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } else if thread.touchedAt > 0 {
            Text(Date(timeIntervalSince1970: thread.touchedAt / 1000).ago)
                .font(.pi(.footnote))
                .foregroundStyle(.secondary)
        }
    }

    /// The thread's state in words: what it does now, or how it ended (its failed reason, stopped or done).
    private func status(_ thread: AgentThread, report: Item?) -> String {
        switch thread.state {
        case .working:
            return thread.doing?.words ?? "Working"
        case .failed:
            if let why = thread.failedReason, !why.isEmpty { return "Failed · \(why)" }
            return "Failed"
        case .stopped:
            return "Stopped"
        case .idle:
            if thread.touchedAt == 0 { return "Starting" }
            return report?.outcome == .stopped ? "Stopped" : "Done"
        }
    }

    private func spoken(_ thread: AgentThread, report: Item?, archived: Bool) -> String {
        var parts = [thread.name]
        if archived { parts.append("archived") }
        parts.append(status(thread, report: report))
        if thread.forked == true { parts.append("forked") }
        let preview = ThreadPreview.text(report?.text ?? "")
        if !preview.isEmpty { parts.append(preview) }
        return parts.joined(separator: ", ")
    }

    /// Archives (`archived`) or restores thread `thread`, then reads the list again; a refusal (a name another
    /// subagent took meanwhile, say) shows in the sheet.
    private func archive(_ thread: AgentThread, _ archived: Bool) {
        guard !busy.contains(thread.conversation), !archivingAll else { return }
        busy.insert(thread.conversation)
        Task {
            defer { busy.remove(thread.conversation) }
            do {
                try await model.client.archive(agent: thread.conversation, of: session, archived: archived)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            await reload()
            await model.refresh()
        }
    }

    /// Archives every finished thread (done or failed), in one call of the plugin's route.
    private func archiveAll() {
        guard !archivingAll else { return }
        archivingAll = true
        Task {
            defer { archivingAll = false }
            do {
                try await model.client.archiveAllAgents(of: session)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            await reload()
            await model.refresh()
        }
    }

    /// Stops a working thread.
    private func stop(_ thread: AgentThread) {
        Task {
            await model.change { try await $0.stop(session, agent: thread.conversation) }
            await reload()
        }
    }

    /// Reads the thread list again; a failure keeps the one shown.
    private func reload() async {
        if let now = try? await model.client.threads(of: session), now != list {
            withAnimation(.snappy) { list = now }
            onChange?(now)
        }
    }
}

/// A question an agent asks, answered where it is shown.
struct QuestionCard: View {
    let question: Question
    /// In its own session: whose it is goes without saying.
    var inSession = false
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var words = ""
    @State private var sending: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !inSession, let session = model.session(question.session) {
                Button { open(.session(id: session.id, name: session.name)) } label: {
                    HStack(spacing: 8) {
                        Glyph(session.place?.id ?? session.id, size: 18)
                        Text(session.place.map { "\($0.name) · \(session.name)" } ?? session.name).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.pi(.caption).weight(.semibold))
                    }
                    .font(.pi(.subheadline))
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            InlineText(question.question).font(.pi(.body).weight(.medium)).fixedSize(horizontal: false, vertical: true)
            if !question.why.isEmpty { Text(question.why).font(.pi(.subheadline)).foregroundStyle(.secondary) }
            if let form = question.form {
                QuestionFormView(question: question, form: form)
            } else if !question.answerable {
                if PiPage.works {
                    Button("Answer in Pi Roam") { open(.page(path: question.session.map(PiPage.sessionPath) ?? "/")) }.buttonStyle(.bordered)
                } else {
                    Text("Answer this one in Pi on your computer.").font(.pi(.subheadline)).foregroundStyle(.secondary)
                }
            } else if let choices = question.choices {
                VStack(spacing: 8) { ForEach(choices, id: \.self) { choice($0) } }
            } else {
                HStack {
                    TextField("Your answer", text: $words, axis: .vertical).lineLimit(1...4)
                    Button("Answer") { answer(words) }
                        .fontWeight(.semibold)
                        .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending != nil)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(.fill.tertiary, in: .rect(cornerRadius: 12))
            }
            if let error { Notice(text: error) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pixel.yellow.opacity(0.14), in: .rect(cornerRadius: 16))
        .contextMenu {
            Button(question.form?.decline ?? "Skip this question", systemImage: "forward") { Task { await model.change { try await $0.decline(question) } } }
        }
        .sensoryFeedback(.success, trigger: sending) { old, now in old != nil && now == nil && error == nil }
    }

    private func choice(_ text: String) -> some View {
        Button { answer(text) } label: {
            HStack {
                Text(text).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if sending == text { ProgressView() }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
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

/// A session at work: what it does now, for how long, with how many agents, and a way to stop it.
struct WorkingLine: View {
    let session: SessionRow
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open

    var body: some View {
        HStack(spacing: 4) {
            Button { open(.session(id: session.id, name: session.name)) } label: {
                HStack(spacing: 14) {
                    Glyph(session.place?.id ?? session.id)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.name).fontWeight(.medium).lineLimit(1)
                        Text(line).font(.pi(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 52)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sessionMenu(session)
            Button("Stop \(session.name)", systemImage: "stop.circle") { Task { await model.change { try await $0.stop(session.id) } } }
                .labelStyle(.iconOnly)
                .font(.pi(.title3))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
        }
    }

    private var line: String {
        var parts = [session.work?.words ?? "Working"]
        if let started = session.work?.started, started.ago != "now" { parts.append(started.ago) }
        if let agents = session.work?.agents, agents > 0 { parts.append(agents == 1 ? "1 agent" : "\(agents) agents") }
        return parts.joined(separator: " · ")
    }
}

/// Explains the chief, and makes it in the spaces chosen.
struct ChiefSheet: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var left: Set<String> = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        AppMark(size: 40)
                        Text("Tell one agent what you want. It answers what is quick, starts sessions for the rest, checks what comes back, and brings you what you need to decide.")
                        Text("It is told to ask you before anything is sent, bought, published or deleted.").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    ForEach(model.home.places) { place in
                        Toggle(isOn: Binding { !left.contains(place.id) } set: { on in
                            if on { left.remove(place.id) } else { left.insert(place.id) }
                        }) {
                            Label { Text(place.name) } icon: { Glyph(place.id, size: 22) }
                        }
                        .tint(Pixel.action)
                    }
                } header: { Text("Where it may work") } footer: {
                    Text("There it can start, read, write to, move and archive sessions and documents. Spaces you make in this app later are added.")
                }
                if let error { Notice(text: error) }
            }
            .navigationTitle("Your chief")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button(model.chief == nil ? "Create" : "Save") { make() } }
                }
            }
        }
    }

    private func make() {
        Task {
            busy = true
            defer { busy = false }
            do {
                error = nil
                try await model.client.setChief(spaces: model.home.places.map(\.id).filter { !left.contains($0) })
                await model.refresh()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
