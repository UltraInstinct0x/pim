import SwiftUI

/// What the bots took on: the jobs howaboua.bots lists for the bots the person may write to, every bot's or this
/// session's own bot and the jobs it took on in this chat. Opened from a session's menu. Cancel goes through the
/// bots plugin's own object; without the plugin the sheet says so instead of guessing.
struct BotsJobsSheet: View {
    let session: SessionRow
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var page: BotJobs?
    @State private var loadError: String?
    @State private var actionError: String?
    /// Counts loads so a slower, older answer never replaces a newer page or error.
    @State private var loadCount = 0
    /// nil: this session's bot when it is one, else all bots. false: this bot; true: all bots.
    @State private var picked: Bool?
    @State private var cancelling: BotJob?
    @State private var busy: Set<String> = []

    private var error: String? { actionError ?? loadError }
    private var isBot: Bool { page?.bots.contains { $0.session == session.id } ?? false }
    private var every: Bool { picked ?? !isBot }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Jobs")
                .navigationSubtitle(session.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                            .accessibilityLabel("Refresh jobs")
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: phase) {
            while phase == .active && !Task.isCancelled {
                await load()
                let live = page?.jobs.contains { !$0.state.isEnded } ?? false
                try? await Task.sleep(for: .seconds(live ? 3 : 8))
                if Task.isCancelled { return }
            }
        }
        .alert("Cancel this job?", isPresented: cancellingBinding, presenting: cancelling) { job in
            Button("Cancel job", role: .destructive) { Task { await cancel(job) } }
            Button("Keep", role: .cancel) {}
        } message: { job in
            Text("“\(job.title)” stops, and its bot won’t go on with it.")
        }
    }

    private var cancellingBinding: Binding<Bool> {
        Binding { cancelling != nil } set: { if !$0 { cancelling = nil } }
    }

    private var scoping: Binding<Bool> {
        Binding { every } set: { picked = $0 }
    }

    @ViewBuilder private var content: some View {
        if let page {
            if page.available {
                jobsList(page)
            } else {
                ContentUnavailableView {
                    Label("Bots aren’t available", systemImage: "cpu")
                } description: {
                    Text("Install or turn on the Bots plugin on this Pi to see and cancel their jobs.")
                }
                .accessibilityIdentifier("jobs.unavailable")
            }
        } else if let error {
            Notice(text: error).padding(20)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 280)
        }
    }

    private func jobsList(_ page: BotJobs) -> some View {
        let sections = page.sections(only: every ? nil : session.id)
        return List {
            if isBot {
                Section {
                    Picker("Show", selection: scoping) {
                        Text("This bot").tag(false)
                        Text("All bots").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("jobs.scope")
                    .listRowSeparator(.hidden)
                }
            }
            if let error {
                Notice(text: error).listRowSeparator(.hidden)
            }
            if sections.isEmpty {
                ContentUnavailableView {
                    Label(page.jobs.isEmpty ? "No jobs" : "No jobs here", systemImage: "checklist")
                } description: {
                    Text(page.jobs.isEmpty
                        ? "What a bot takes on shows up here, with how it is doing."
                        : "This bot hasn’t taken on a job. See All bots for the rest.")
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("jobs.empty")
            } else {
                ForEach(sections) { section in
                    Section(section.group.title) {
                        ForEach(section.jobs) { job in
                            BotJobRow(job: job, botName: page.botName(of: job), cancelling: busy.contains(job.id))
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if !job.state.isEnded {
                                        Button("Cancel", systemImage: "xmark.circle", role: .destructive) { cancelling = job }
                                            .disabled(busy.contains(job.id))
                                    }
                                }
                                .contextMenu {
                                    if !job.state.isEnded {
                                        Button("Cancel job", systemImage: "xmark.circle", role: .destructive) { cancelling = job }
                                            .disabled(busy.contains(job.id))
                                    }
                                }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
        .animation(.snappy, value: sections)
    }

    private func load() async {
        loadCount += 1
        let current = loadCount
        do {
            let next = try await model.client.botJobs()
            guard !Task.isCancelled, current == loadCount else { return }
            if next != page { page = next }
            // A load clears only a load failure: a cancel Notice stays through the poll.
            loadError = nil
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, current == loadCount else { return }
            loadError = error.localizedDescription
        }
    }

    private func cancel(_ job: BotJob) async {
        cancelling = nil
        guard !busy.contains(job.id) else { return }
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        do {
            try await model.client.cancelBotJob(job.id)
            actionError = nil
            await load()
        } catch {
            actionError = error.localizedDescription
        }
    }
}

/// A job's state as a badge: its word, tinted per state (waiting orange, working blue, sleeping violet, done green,
/// failed red).
struct BotJobBadge: View {
    let state: BotJob.State

    var tint: Color {
        switch state {
        case .waiting: .orange
        case .working: Pixel.blue
        case .sleeping: Pixel.violet
        case .done: Pixel.green
        case .failed: .red
        }
    }

    var body: some View {
        Text(state.word)
            .font(.pi(.caption2).weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.2), in: .capsule)
            .accessibilityLabel("State: \(state.word)")
    }
}

/// One job as the list shows it: its title and state badge, the bot it belongs to and when it last moved, what the job
/// says (the awaiting question included), and its note under a fold. Its swipe and long-press cancel live in the sheet.
struct BotJobRow: View {
    let job: BotJob
    let botName: String
    var cancelling = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(job.title)
                    .font(.pi(.body).weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 8)
                if cancelling { ProgressView().controlSize(.small) }
                BotJobBadge(state: job.state)
            }
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .font(.pi(.caption))
                    .foregroundStyle(.secondary)
                Text(botName).font(.pi(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                Text("·").foregroundStyle(.tertiary)
                Text(job.isPaused ? "Paused" : job.updated.ago).font(.pi(.footnote)).foregroundStyle(.secondary)
            }
            if let says = job.says, !says.isEmpty {
                Text(says)
                    .font(.pi(.footnote))
                    .foregroundStyle(job.state == .waiting ? .primary : .secondary)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            if job.state == .waiting {
                Label(job.request?.isEmpty == false ? "Waiting for an answer in Pi’s Inbox" : "Waiting for an answer",
                      systemImage: "questionmark.bubble")
                    .font(.pi(.caption))
                    .foregroundStyle(.secondary)
            }
            if job.isPaused {
                Label("Its own idea, once people have left", systemImage: "pause.circle")
                    .font(.pi(.caption))
                    .foregroundStyle(.secondary)
            }
            if let note = job.note, !note.isEmpty {
                DisclosureGroup("Where it stands") {
                    Text(note)
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
