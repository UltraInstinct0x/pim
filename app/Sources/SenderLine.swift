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

/// A subagent's report to the main conversation, as a thread in the chat: closed, one row naming the subagent and how
/// its run ended with the first line of what it reported; open, its own conversation (what it was asked, what it did,
/// what it answered) fetched when first opened, and a way into its screen.
struct SubagentThread: View {
    let item: Item
    /// The session the report is in: the subagent is one of its own.
    let session: String
    /// The composer draft a Quote from a message in its thread writes into.
    var draftKey = ""
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var expanded = false
    @State private var transcript: Transcript?
    @State private var loading = false
    @State private var failure: String?

    private var conversation: String { item.conversation ?? "" }
    private var name: String { item.author.flatMap { $0.isEmpty ? nil : $0 } ?? "Agent" }
    /// What the subagent reported: the thread's preview while it is closed, and what stands in for its conversation.
    private var report: String { item.text ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded { content }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.separator, lineWidth: 0.5) }
    }

    private var header: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: item.senderIcon ?? "cpu")
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(name).font(.pi(.footnote).weight(.semibold)).lineLimit(1)
                    if let outcome = item.outcome {
                        Text(outcome.word)
                            .font(.pi(.footnote))
                            .foregroundStyle(outcome.tint ?? .secondary)
                    }
                    Spacer(minLength: 8)
                    if loading { ProgressView().controlSize(.mini) }
                    Image(systemName: "chevron.down")
                        .font(.pi(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                if !expanded, !preview.isEmpty {
                    Text(preview)
                        .font(.pi(.subheadline))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityHint(expanded ? "Hides its conversation" : "Shows its conversation")
        .accessibilityValue(expanded ? "Open" : "Closed")
    }

    /// The first line of what it reported, collapsed into one row's worth.
    private var preview: String {
        report.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// The thread's name for a reader: the subagent and its outcome ("scout · failed").
    private var spoken: String {
        item.outcome.map { "\(name) · \($0.word)" } ?? name
    }

    @ViewBuilder private var content: some View {
        Divider().padding(.vertical, 10)
        if let transcript {
            let items = (transcript.items ?? []).filter { !$0.isPluginThing }
            VStack(alignment: .leading, spacing: 14) {
                if transcript.more {
                    Text("Earlier messages are in Pi on your computer.")
                        .font(.pi(.footnote)).foregroundStyle(.secondary)
                }
                if items.isEmpty, !report.isEmpty {
                    Text(report).textSelection(.enabled)
                } else {
                    ForEach(items) { item in
                        ItemView(item: item, session: session, agent: conversation, draftKey: draftKey, tail: transcript.tail ?? "", nested: true)
                    }
                }
            }
            if !transcript.failure.isEmpty { Notice(text: transcript.failure) }
        } else if let failure {
            Notice(text: failure)
            Button { load() } label: {
                Label("Try again", systemImage: "arrow.clockwise").font(.pi(.footnote).weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if !report.isEmpty {
                Text(report).textSelection(.enabled).padding(.top, 8)
            }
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
            .padding(.top, 12)
        }
    }

    private func toggle() {
        withAnimation(.snappy) { expanded.toggle() }
        if expanded { load() }
    }

    /// Reads the subagent's conversation once, the first time the thread opens; a failure keeps the report and
    /// offers another try.
    private func load() {
        guard transcript == nil, !loading, !conversation.isEmpty else { return }
        loading = true
        failure = nil
        Task {
            do {
                transcript = try await model.client.session(session, agent: conversation)
            } catch {
                failure = PiClient.threadFailure(error)
            }
            loading = false
        }
    }
}

extension Item.Outcome {
    /// A failed run is red; an answer or a stop is as quiet as the rest of the line.
    var tint: Color? { self == .failed ? .red : nil }
}
