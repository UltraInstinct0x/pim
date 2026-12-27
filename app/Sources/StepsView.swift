import SwiftUI

/// The steps between two answers: what was done in a line, each step on a tap; while they go on, the last ones as they
/// come, with what they print.
struct StepsView: View {
    let steps: [Step]
    var session = ""
    var agent: String?
    /// These are the steps under way now, and what the running tool last printed.
    var live = false
    var tail = ""
    @State private var isOpen = false
    @State private var shown: Step?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if steps.count > 1 {
                Button { withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() } } label: {
                    HStack(spacing: 8) {
                        Text("\(summary) · \(steps.count) steps\(failed == 0 ? Text("") : Text(" · \(failed) failed").foregroundStyle(Theme.negative))").lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    .font(.pi(.subheadline))
                    .foregroundStyle(Theme.muted)
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Open" : "Closed")
            }
            ForEach(visible, id: \.offset) { _, step in
                StepLine(step: step, running: live && step.state == .running) { shown = step }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if live, !tail.isEmpty {
                Text(tail)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.muted)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
                    .padding(.leading, 32)
                    .accessibilityLabel("Output: \(tail)")
            }
        }
        .animation(.snappy, value: steps.count)
        .sheet(item: $shown) { StepSheet(step: $0, session: session, agent: agent) }
    }

    private var visible: [(offset: Int, element: Step)] {
        let all = Array(steps.enumerated())
        if isOpen || steps.count == 1 { return all }
        return live ? all.suffix(3) : []
    }

    private var failed: Int { steps.count { $0.state == .failed } }

    /// "Ran 3 commands, edited 2 files": in the order they first happened.
    private var summary: String {
        var counts: [(kind: Step.Kind, count: Int)] = []
        for step in steps {
            if let index = counts.firstIndex(where: { $0.kind == step.sort }) { counts[index].count += 1 } else { counts.append((step.sort, 1)) }
        }
        let words = counts.map { $0.kind.counted($0.count) }.joined(separator: ", ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

struct StepLine: View {
    let step: Step
    let running: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: step.sort.icon)
                    .font(.pi(.footnote))
                    .foregroundStyle(step.state == .failed ? Theme.negative : Theme.muted)
                    .opacity(running ? 0 : 1)
                    .overlay { if running { Comet() } }
                    .frame(width: 20)
                words.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let added = step.added, let removed = step.removed {
                    Text("+\(added)").foregroundStyle(Theme.positive)
                    Text("−\(removed)").foregroundStyle(Theme.negative)
                }
                if step.state == .failed { Text("Failed").foregroundStyle(Theme.negative) }
            }
            .font(.pi(.subheadline))
            .monospacedDigit()
            .frame(minHeight: 38)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(step.entry == nil)
        .accessibilityElement(children: .combine)
    }

    private var words: Text {
        let object = step.object ?? step.detail
        let what = switch step.sort {
        case .command, .search: Text(object).font(.footnote.monospaced())
        default: Text(object)
        }
        return Text("\(Text(verb).foregroundStyle(Theme.muted)) \(what)")
    }

    private var verb: String {
        guard running else { return step.verb ?? step.tool }
        return switch step.sort {
        case .command: "Running"
        case .search: "Searching"
        case .read: "Reading"
        case .edit: "Editing"
        case .write: "Writing"
        case .script: "Running a script"
        case .web: "Looking up"
        case .other: step.verb ?? step.tool
        }
    }
}

/// One step whole: what went in, what came out, or what an edit changed.
struct StepSheet: View {
    let step: Step
    let session: String
    let agent: String?
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var detail: StepDetail?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let error { Notice(text: error) }
                    if let detail {
                        if !detail.diff.isEmpty { DiffText(diff: detail.diff) } else if !detail.input.isEmpty { block("Input", detail.input) }
                        if detail.diff.isEmpty || detail.failed {
                            if detail.output.isEmpty { Text("No output").foregroundStyle(Theme.muted) } else { block(detail.failed ? "Error" : "Output", detail.output) }
                        }
                        if detail.cut { Text("Cut here. The rest is in Pi Roam.").font(.pi(.footnote)).foregroundStyle(Theme.muted) }
                    } else if error == nil {
                        Comet(size: 22).frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
                .padding(20)
            }
            .onCanvas()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                if let detail {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = detail.diff.isEmpty ? "\(detail.input)\n\(detail.output)" : detail.diff }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheetLook()
        .task {
            do {
                guard let entry = step.entry, let id = step.id else { return }
                detail = try await model.client.step(id, entry: entry, in: session, agent: agent)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private var title: String {
        switch step.sort {
        case .command: "Command"
        case .search: "Search"
        case .script: "Script"
        default: "\(step.verb ?? step.tool) \(step.object ?? "")"
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.pi(.subheadline).weight(.semibold)).foregroundStyle(Theme.muted)
            ScrollView(.horizontal) { Text(text).font(.footnote.monospaced()).textSelection(.enabled).padding(12) }
                .scrollIndicators(.hidden)
                .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
        }
    }
}

/// An edit, its lines green where they came and red where they went.
struct DiffText: View {
    let diff: String

    var body: some View {
        ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : String(line))
                        .font(.footnote.monospaced())
                        .foregroundStyle(line.first == "+" || line.first == "-" ? Theme.text : Theme.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 2)
                        .frame(minWidth: 340, maxWidth: .infinity, alignment: .leading)
                        .background(line.first == "+" ? Theme.positive.opacity(0.2) : line.first == "-" ? Theme.negative.opacity(0.14) : .clear)
                }
            }
            .padding(.vertical, 8)
            .textSelection(.enabled)
        }
        .scrollIndicators(.hidden)
        .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
    }
}

nonisolated extension Step.Kind {
    var icon: String {
        switch self {
        case .command: "terminal"
        case .search: "magnifyingglass"
        case .read: "doc.text"
        case .edit: "pencil"
        case .write: "square.and.pencil"
        case .script: "curlybraces"
        case .web: "globe"
        case .other: "wrench.and.screwdriver"
        }
    }

    func counted(_ n: Int) -> String {
        func many(_ one: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(one)s" }
        return switch self {
        case .command: "ran \(many("command"))"
        case .search: n == 1 ? "searched" : "searched \(n) times"
        case .read: "read \(many("file"))"
        case .edit: "edited \(many("file"))"
        case .write: "wrote \(many("file"))"
        case .script: "ran \(many("script"))"
        case .web: "looked up \(many("page"))"
        case .other: "used \(many("tool"))"
        }
    }
}
