import SwiftUI

struct GoalsView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open

    var body: some View {
        List {
            if let error = model.error { Notice(text: error).listRowSeparator(.hidden) }
            ForEach(model.goals) { DocumentLine(document: $0).listRowInsets(.init(top: 10, leading: 20, bottom: 10, trailing: 20)) }
        }
        .listStyle(.plain)
        .overlay {
            if model.goals.isEmpty, model.loaded {
                ContentUnavailableView("No goals yet", systemImage: "checklist", description: Text("Say what you want to get done. Pi writes the plan, and you check it off."))
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            NewSessionComposer(prompt: "A goal for Pi to plan", asks: Self.plan) { open(.session(id: $0, name: "New goal")) }
        }
        .pimTabs()
        .onCanvas()
        .navigationSubtitle(model.label)
        .navigationTitle("Goals")
        .refreshable { await model.refresh() }
    }

    /// What a goal's message asks: the plan as a document, which is what makes it a goal here.
    static func plan(_ goal: String) -> String {
        """
        \(goal)

        Make this a goal: write a Markdown document in this session, named in a few words, with the steps as a checklist \
        ("- [ ] step"), in the order to do them. Put a step under the one it depends on. Keep it short, tell me your \
        assumptions, and ask only what you can't assume. Check steps off in the document as they get done.
        """
    }
}

/// A document's line: a goal with how far it is and what is next, or a plain document.
struct DocumentLine: View {
    let document: DocumentRow
    /// Off in its space's own screen.
    var showsPlace = true
    @Environment(\.open) private var open

    var body: some View {
        Button { open(.document(document)) } label: {
            HStack(spacing: 14) {
                if document.isGoal {
                    ProgressRing(done: document.done, total: document.total)
                } else {
                    Image(systemName: "doc.text").foregroundStyle(.secondary).frame(width: 32)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(document.name).font(.pi(.body).weight(.semibold)).lineLimit(2)
                    if let next = document.next {
                        Text(inlineMarkdown(next.text)).foregroundStyle(.secondary).lineLimit(1)
                    } else if document.isGoal {
                        Text("Done").foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if showsPlace, let place = document.place { Glyph(place.id, size: 20) }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// How far a goal is: a ring, full with a check.
struct ProgressRing: View {
    let done: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(.fill, lineWidth: 3.5)
            Circle().trim(from: 0, to: CGFloat(done) / CGFloat(max(total, 1)))
                .stroke(done == total ? Color.green : Pixel.blue, style: .init(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if done == total { Image(systemName: "checkmark").font(.pi(.caption).bold()).foregroundStyle(.green) }
        }
        .frame(width: 28, height: 28)
        .padding(2)
        .animation(.snappy, value: done)
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) steps done")
    }
}

/// A goal's next step, checked off in place.
struct NextStep: View {
    let document: DocumentRow
    let step: OpenStep
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @State private var checked = false

    var body: some View {
        HStack(spacing: 6) {
            CheckBox(done: checked, label: step.text) {
                checked = true
                Task {
                    await model.change { try await $0.setStep(step, done: true, document: document.id, in: document.workspace) }
                    checked = false
                }
            }
            Button { open(.document(document)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(inlineMarkdown(step.text)).lineLimit(2).strikethrough(checked)
                    Text(document.name).font(.pi(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

struct CheckBox: View {
    let done: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.pi(.title3))
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: done) { _, now in now }
        .accessibilityLabel(label)
        .accessibilityValue(done ? "Done" : "Not done")
    }
}

/// A document, its steps to check off, and the way to the session that keeps it.
struct DocumentScreen: View {
    let row: DocumentRow
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @Environment(\.scenePhase) private var phase
    @State private var document: DocumentText?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error { Notice(text: error) }
                if let document {
                    if document.total > 0 {
                        HStack(spacing: 10) {
                            ProgressRing(done: document.done, total: document.total)
                            Text("\(document.done) of \(document.total) done").foregroundStyle(.secondary)
                        }
                    }
                    MarkdownText(document.markdown, onStep: document.writable ? { setStep($0, done: $1) } : nil)
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(20)
        }
        .onCanvas()
        .navigationTitle(row.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem {
                if let session = row.session {
                    Button("Talk to Pi about this", systemImage: "bubble.left.and.text.bubble.right") {
                        open(.session(id: session, name: row.name))
                    }
                }
            }
        }
        .refreshable { await load() }
        .task(id: phase) {
            // Agents write in it meanwhile.
            while phase == .active && !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func load() async {
        do {
            let next = try await model.client.document(row.id, in: row.workspace)
            if next != document { document = next }
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func setStep(_ step: OpenStep, done: Bool) {
        Task {
            do {
                try await model.client.setStep(step, done: done, document: row.id, in: row.workspace)
                await load()
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
