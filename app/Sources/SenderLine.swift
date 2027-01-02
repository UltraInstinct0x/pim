import SwiftUI

/// Who sent a message that isn't the person's, above its words: a robot for an agent's, another session's or another
/// conversation's, shapes for a plugin's (as Pi Roam's page draws it). Another session's agent opens that session; a
/// conversation opens the subagent it belongs to.
struct SenderLine: View {
    let item: Item
    /// The session the message shows in: a conversation is one of its subagents'.
    var session = ""
    @Environment(\.open) private var open

    var body: some View {
        if let route {
            Button { open(route) } label: {
                line
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(sent)")
        } else {
            line
        }
    }

    /// Where a tap opens: another session's agent its session, a conversation its subagent's screen.
    private var route: Route? {
        switch item.authorKind {
        case .agent:
            guard let session = item.session, !session.isEmpty else { return nil }
            return .session(id: session, name: item.senderName)
        case .subagent, .conversation:
            guard let conversation = item.conversation, !conversation.isEmpty else { return nil }
            return .conversation(session: session, conversation: conversation, name: item.senderName)
        case .person, .plugin, nil:
            return nil
        }
    }

    /// The line as one phrase: the sender, and a subagent's outcome ("scout · failed").
    private var sent: String {
        item.outcome.map { "\(item.senderName) · \($0.word)" } ?? item.senderName
    }

    private var line: some View {
        HStack(spacing: 6) {
            if let icon = item.senderIcon {
                Image(systemName: icon)
                    .font(.pi(.footnote))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(item.senderName)
                .font(.pi(.footnote).weight(.medium))
                .foregroundStyle(.secondary)
            if let outcome = item.outcome {
                Text(outcome.word)
                    .font(.pi(.footnote))
                    .foregroundStyle(outcome.tint ?? .secondary)
            }
            if route != nil {
                Image(systemName: "arrow.up.right")
                    .font(.pi(.caption2).weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Subagent reports in the chat as flat disclosure rows (no card, stroke or preview): one report is its own row;
/// two or more consecutive reports fold into one summary row that opens to their compact rows. Tapping a report
/// opens its conversation lazily, keeping its own words and files when that conversation is empty, missing or fails
/// to load. State is kept per report id so a new report does not close one that is already open.
struct SubagentReportsRow: View {
    let reports: [Item]
    /// The session the reports are in: each subagent is one of its own.
    let session: String
    /// The composer draft a Quote from a message in a conversation writes into.
    var draftKey = ""
    /// The agent whose transcript these reports came from (their own pictures load through it).
    var agent: String? = nil
    /// Called after a report's subagent was archived, so the session's thread list and capsule stay in step.
    var onThreadsChanged: (() -> Void)? = nil
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var groupOpen = false
    /// Per report (by its id): open, its transcript, whether a read is under way, and why it failed.
    @State private var openReports: Set<String> = []
    @State private var transcripts: [String: Transcript] = [:]
    @State private var loading: Set<String> = []
    @State private var failures: [String: String] = [:]
    /// Why archiving a subagent from its report row failed, shown under the row.
    @State private var archiveError: String?

    private var folded: Bool { reports.count > 1 }
    /// A last report arriving beside one that is already open keeps the open report in view.
    private var showsChildren: Bool { groupOpen || reports.contains { openReports.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if folded {
                groupHeader
                if showsChildren {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(reports) { report in
                            reportRow(report)
                        }
                    }
                    .padding(.top, 8)
                }
            } else if let report = reports.first {
                reportRow(report)
            }
            if let archiveError {
                Notice(text: archiveError).padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var groupHeader: some View {
        let summary = reports.subagentReportSummary
        return Button(action: toggleGroup) {
            ReportDisclosureLabel(icon: "cpu", title: summary, expanded: showsChildren, wraps: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary)
        .accessibilityHint(showsChildren ? "Hides the reports" : "Shows the reports")
        .accessibilityValue(showsChildren ? "Open" : "Closed")
    }

    @ViewBuilder private func reportRow(_ report: Item) -> some View {
        let isOpen = openReports.contains(report.id)
        VStack(alignment: .leading, spacing: 0) {
            Button { toggle(report) } label: {
                ReportDisclosureLabel(
                    icon: report.senderIcon ?? "cpu",
                    title: report.senderName,
                    outcome: report.outcome,
                    loading: loading.contains(report.id),
                    expanded: isOpen
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken(report))
            .accessibilityHint(isOpen ? "Hides its conversation" : "Shows its conversation")
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .contextMenu {
                if let conversation = report.conversation, !conversation.isEmpty {
                    Button("Archive \(report.senderName)", systemImage: "archivebox") { archive(report) }
                    Button("Open \(report.senderName)", systemImage: "arrow.up.forward.app") {
                        open(.conversation(session: session, conversation: conversation, name: report.senderName))
                    }
                }
            }
            if isOpen { reportContent(report) }
        }
    }

    private func spoken(_ report: Item) -> String {
        report.outcome.map { "\(report.senderName) · \($0.word)" } ?? report.senderName
    }

    @ViewBuilder private func reportContent(_ report: Item) -> some View {
        let conversation = report.conversation ?? ""
        let name = report.senderName
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            if conversation.isEmpty {
                reportFallback(report)
            } else if let transcript = transcripts[report.id] {
                transcriptContent(transcript, report: report)
            } else if let failure = failures[report.id] {
                Notice(text: failure)
                Button { load(report) } label: {
                    Label("Try again", systemImage: "arrow.clockwise").font(.pi(.footnote).weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                reportFallback(report)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading \(name)’s conversation…").font(.pi(.footnote)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44, alignment: .leading)
            }
            if !conversation.isEmpty {
                Button { open(.conversation(session: session, conversation: conversation, name: name)) } label: {
                    Label("Open \(name)", systemImage: "arrow.up.forward.app")
                        .font(.pi(.footnote).weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func transcriptContent(_ transcript: Transcript, report: Item) -> some View {
        let items = (transcript.items ?? []).filter { !$0.isPluginThing }
        let files = report.files ?? []
        VStack(alignment: .leading, spacing: 14) {
            if transcript.more {
                Text("Earlier messages are in Pi on your computer.")
                    .font(.pi(.footnote)).foregroundStyle(.secondary)
            }
            if items.isEmpty {
                reportFallback(report)
            } else {
                ForEach(items) { item in
                    ItemView(item: item, session: session, agent: report.conversation ?? "", agentName: report.senderName, draftKey: draftKey, tail: transcript.tail ?? "", nested: true)
                }
                if !files.isEmpty {
                    ForEach(files, id: \.path) { SentFileView(file: $0, session: session) }
                }
            }
        }
        if !transcript.failure.isEmpty { Notice(text: transcript.failure) }
    }

    /// The report as it came, kept readably inside the disclosure when its conversation cannot stand in for it.
    @ViewBuilder private func reportFallback(_ report: Item) -> some View {
        let text = report.text ?? ""
        let files = report.files ?? []
        let images = report.images ?? []
        if !text.isEmpty || !files.isEmpty || !images.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !text.isEmpty { Text(text).textSelection(.enabled) }
                if !images.isEmpty { ChatImageGrid(images: images, session: session, agent: agent) }
                ForEach(files, id: \.path) { SentFileView(file: $0, session: session) }
            }
        }
    }

    private func toggleGroup() {
        if showsChildren {
            withAnimation(.snappy) {
                groupOpen = false
                openReports.removeAll()
            }
        } else {
            withAnimation(.snappy) { groupOpen = true }
        }
    }

    private func toggle(_ report: Item) {
        if openReports.contains(report.id) {
            withAnimation(.snappy) {
                _ = openReports.remove(report.id)
                // Closing the last transcript of a folded run keeps its compact rows open to choose from.
                if folded, openReports.isEmpty { groupOpen = true }
            }
        } else {
            withAnimation(.snappy) { _ = openReports.insert(report.id) }
            load(report)
        }
    }

    /// Archives the subagent a report came from, so it leaves the session's Agents list; a refusal says why under
    /// the reports.
    private func archive(_ report: Item) {
        let conversation = report.conversation ?? ""
        guard !conversation.isEmpty else { return }
        Task {
            do {
                archiveError = nil
                try await model.client.archive(agent: conversation, of: session, archived: true)
                onThreadsChanged?()
                await model.refresh()
            } catch {
                archiveError = error.localizedDescription
            }
        }
    }

    /// Reads the subagent's conversation once, the first time its report opens; a failure keeps the report and
    /// offers another try. Never called while the reports are folded shut.
    private func load(_ report: Item) {
        let conversation = report.conversation ?? ""
        let id = report.id
        guard !conversation.isEmpty, transcripts[id] == nil, !loading.contains(id) else { return }
        loading.insert(id)
        failures[id] = nil
        Task {
            do {
                transcripts[id] = try await model.client.session(session, agent: conversation)
            } catch {
                failures[id] = PiClient.threadFailure(error)
            }
            loading.remove(id)
        }
    }
}

/// One flat report line: robot, agent name, outcome, chevron. The outcome keeps its word before the name truncates;
/// the row grows with text size while its hit target is at least 44 pt tall and the whole width.
private struct ReportDisclosureLabel: View {
    let icon: String
    let title: String
    var outcome: Item.Outcome?
    var loading = false
    var expanded = false
    /// A folded summary may wrap so its outcome counts stay in words; a report's name stays on one line.
    var wraps = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.pi(.footnote))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.pi(.footnote).weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(wraps ? nil : 1)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: wraps)
            if let outcome {
                Text(outcome.word)
                    .font(.pi(.footnote))
                    .foregroundStyle(outcome.tint ?? .secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            }
            Spacer(minLength: 6)
            if loading { ProgressView().controlSize(.mini) }
            Image(systemName: "chevron.down")
                .font(.pi(.caption).weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

extension Item.Outcome {
    /// A failed run is red; an answer or a stop is as quiet as the rest of the line.
    var tint: Color? { self == .failed ? .red : nil }
}
