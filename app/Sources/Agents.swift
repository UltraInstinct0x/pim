import SwiftUI

/// Above the message box: how many subagents the session has (the ones not archived), and how many work. When none
/// is left unarchived but some are archived, it stays, counting them, so the archived ones can still be restored from
/// the sheet.
struct AgentsBar: View {
    let agents: [Agent]
    var archived: [Agent] = []
    let onOpen: () -> Void

    var body: some View {
        let working = agents.filter { $0.state == .working }
        let active = agents.isEmpty ? archived : (working.isEmpty ? agents : working)
        Button(action: onOpen) {
            HStack(spacing: 10) {
                HStack(spacing: -7) {
                    ForEach(active.prefix(4)) { agent in
                        Glyph(agent.name, size: 18).padding(4).background(Color(.systemBackground), in: .circle)
                    }
                }
                if agents.isEmpty {
                    Text(archived.count == 1 ? "1 archived" : "\(archived.count) archived").fontWeight(.medium)
                } else {
                    Text("^[\(agents.count) agent](inflect: true)").fontWeight(.medium)
                    if !working.isEmpty { Text("\(working.count) working").foregroundStyle(.secondary) }
                }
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
        .accessibilityHint("Shows the session’s subagents")
    }
}

/// A session's subagents, each a way into what it does: the ones not archived, with Archive per row (Stop while one
/// works) and Archive all for the finished ones; the archived ones in a fold (closed at first), with Restore. As Pi
/// Roam's page draws them: Archive all takes the done and failed ones, never one at work.
struct AgentsSheet: View {
    let session: String
    @State private var list: AgentList
    @State private var showsArchived = false
    /// The subagents whose archive or restore is under way: their controls wait.
    @State private var busy: Set<String> = []
    @State private var archivingAll = false
    @State private var error: String?
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.open) private var open

    init(list: AgentList, session: String) {
        self.session = session
        _list = State(initialValue: list)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(list.agents) { agent in
                    row(agent)
                }
                if !list.archivedAgents.isEmpty {
                    archivedSection
                }
                if let error {
                    Notice(text: error)
                        .listRowSeparator(.hidden)
                }
            }
            .navigationTitle("Agents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if list.canArchiveAgents, !list.finished.isEmpty {
                        if archivingAll {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Archive all") { archiveAll() }
                                .accessibilityHint("Archives the finished subagents")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            // Follows while the sheet stays open, so a subagent starting or finishing shows as it happens.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(list.agents.contains { $0.state == .working } ? 2 : 6))
                    if Task.isCancelled { return }
                    await reload()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// One subagent not archived: its press opens it; Archive (with Restore's role) and Stop (while it works) in its
    /// swipe actions and long-press menu.
    private func row(_ agent: Agent) -> some View {
        let pending = busy.contains(agent.id) || archivingAll
        return Button {
            dismiss()
            open(.agent(agent, session: session))
        } label: {
            rowLabel(agent, pending: pending)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(agent.name), \(status(agent))")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if list.canArchiveAgents {
                Button("Archive", systemImage: "archivebox") { archive(agent, true) }
                    .disabled(pending)
            }
            if agent.state == .working {
                Button("Stop", systemImage: "stop.fill", role: .destructive) {
                    Task { await model.change { try await $0.stop(session, agent: agent.id) } }
                }
                .disabled(pending)
            }
        }
        .contextMenu {
            if agent.state == .working {
                Button("Stop", systemImage: "stop.fill") {
                    Task { await model.change { try await $0.stop(session, agent: agent.id) } }
                }
            }
            if list.canArchiveAgents {
                Button("Archive", systemImage: "archivebox") { archive(agent, true) }
            }
        }
    }

    /// The archived subagents behind a fold that starts closed, with how many there are on its line.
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
                    Text("\(list.archivedAgents.count)").foregroundStyle(.secondary)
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
            .accessibilityHint(showsArchived ? "Hides archived subagents" : "Shows archived subagents")
            if showsArchived {
                ForEach(list.archivedAgents) { agent in
                    archivedRow(agent)
                }
            }
        }
    }

    /// One archived subagent: its press opens it; Restore brings it back among the active ones.
    private func archivedRow(_ agent: Agent) -> some View {
        let pending = busy.contains(agent.id) || archivingAll
        return Button {
            dismiss()
            open(.agent(agent, session: session))
        } label: {
            rowLabel(agent, pending: pending)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(agent.name), archived, \(status(agent))")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if list.canArchiveAgents {
                Button("Restore", systemImage: "arrow.uturn.backward") { archive(agent, false) }
                    .disabled(pending)
            }
        }
        .contextMenu {
            if list.canArchiveAgents {
                Button("Restore", systemImage: "arrow.uturn.backward") { archive(agent, false) }
            }
        }
    }

    private func rowLabel(_ agent: Agent, pending: Bool) -> some View {
        HStack(spacing: 14) {
            Glyph(agent.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).fontWeight(.semibold).lineLimit(1)
                Text(status(agent)).font(.pi(.subheadline)).foregroundStyle(agent.state == .failed ? .red : .secondary)
            }
            Spacer(minLength: 8)
            if pending || agent.state == .working { ProgressView().controlSize(.small) }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    /// The subagent's state in words: what it does now, or how it ended.
    private func status(_ agent: Agent) -> String {
        switch agent.state {
        case .working: agent.doing?.words ?? "Working"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .idle: "Done \(Date(timeIntervalSince1970: agent.touchedAt / 1000).ago)"
        }
    }

    /// Archives (`archived`) or restores subagent `agent`, then reads the list again; a refusal (a name another
    /// subagent took meanwhile, say) shows in the sheet.
    private func archive(_ agent: Agent, _ archived: Bool) {
        guard !busy.contains(agent.id), !archivingAll else { return }
        busy.insert(agent.id)
        Task {
            defer { busy.remove(agent.id) }
            do {
                try await model.client.archive(agent: agent.id, of: session, archived: archived)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            await reload()
            await model.refresh()
        }
    }

    /// Archives every finished subagent (done or failed), in one call of the plugin's route.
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

    /// Reads the agent list again; a failure keeps the one shown.
    private func reload() async {
        if let now = try? await model.client.agents(of: session), now != list {
            withAnimation(.snappy) { list = now }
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
