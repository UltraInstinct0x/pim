import SwiftUI

/// Which of a session's things the sheet lists: everything, or only questions waiting for an answer or already settled.
nonisolated enum SessionThingsFilter: String, CaseIterable, Identifiable, Sendable {
    case all, open, answered

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .open: "Open"
        case .answered: "Answered"
        }
    }

    /// How many of a session's questions this filter lists (under "All": every question).
    func count(in things: SessionThings) -> Int {
        switch self {
        case .all: things.questions.count
        case .open: things.questions.filter { $0.status.isOpen }.count
        case .answered: things.questions.filter { !$0.status.isOpen }.count
        }
    }
}

/// What the sheet lists under a filter: open questions longest waiting first, settled ones (answered, declined,
/// expired or closed) newest settled first, and under "All" also the session's documents and widgets. "Open" and
/// "Answered" narrow the sheet to those questions alone.
nonisolated struct SessionThingsShown: Equatable, Sendable {
    let open: [SessionThingQuestion]
    let answered: [SessionThingQuestion]
    let documents: [SessionThingDocument]
    let widgets: [SessionThingWidget]

    init(_ things: SessionThings, filter: SessionThingsFilter) {
        let open = things.questions
            .filter { $0.status.isOpen }
            .sorted { $0.at < $1.at }
        let answered = things.questions
            .filter { !$0.status.isOpen }
            .sorted { ($0.answeredAt ?? $0.at) > ($1.answeredAt ?? $1.at) }
        switch filter {
        case .all:
            self.open = open
            self.answered = answered
            documents = things.documents
            widgets = things.widgets
        case .open:
            self.open = open
            self.answered = []
            documents = []
            widgets = []
        case .answered:
            self.open = []
            self.answered = answered
            documents = []
            widgets = []
        }
    }
}

/// A session's things as a two-column grid of tiles: open questions first, settled ones folded away under "Answered
/// (N)", then its documents and goals and its widgets, each section foldable with its count. A small All / Open /
/// Answered filter narrows the sheet to the questions that need an answer or those already settled. Opened from the
/// session's menu; a tile opens the thing, and its context menu renames or checks a document, skips a question.
struct SessionThingsSheet: View {
    let session: SessionRow
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.open) private var open
    @Environment(\.scenePhase) private var phase
    @State private var things: SessionThings?
    @State private var error: String?
    @State private var path: [SessionThingRoute] = []
    @State private var renaming: SessionThingDocument?
    @State private var renameDraft = ""
    @State private var filter: SessionThingsFilter = .all
    @State private var showsAnswered = false
    @State private var showsDocuments = true
    @State private var showsWidgets = true

    private static let columns = [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                content
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
            }
            .onCanvas()
            .refreshable { await load() }
            .navigationTitle("Session things")
            .navigationSubtitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                        .accessibilityLabel("Refresh things")
                }
            }
            .navigationDestination(for: SessionThingRoute.self) { destination($0) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // A page the things open from here leaves the sheet and goes where any session screen would.
        .environment(\.open, OpenRoute { route in
            dismiss()
            open(route)
        })
        .task(id: phase) {
            while phase == .active && !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .onChange(of: model.questions) { _, _ in Task { await load() } }
        .alert("Rename document", isPresented: renamingBinding) {
            TextField("Name", text: $renameDraft)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") { saveRename() }
        } message: {
            if let renaming { Text("“\(renaming.name)” gets a new name everywhere it is shown.") }
        }
    }

    @ViewBuilder private var content: some View {
        if let things {
            loaded(things)
        } else if let error {
            Notice(text: error).padding(.top, 48)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 280)
        }
    }

    @ViewBuilder private func loaded(_ things: SessionThings) -> some View {
        let shown = SessionThingsShown(things, filter: filter)
        VStack(alignment: .leading, spacing: 22) {
            if let error { Notice(text: error) }
            if things.documents.isEmpty, things.questions.isEmpty, things.widgets.isEmpty {
                ContentUnavailableView {
                    Label("No notes or questions in this session", systemImage: "square.grid.2x2")
                } description: {
                    Text("Documents, questions and widgets this session makes show up here.")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 56)
                .accessibilityIdentifier("things.empty")
            } else {
                if !things.questions.isEmpty {
                    ThingFilterBar(filter: $filter, things: things)
                    questions(shown)
                }
                if !shown.documents.isEmpty {
                    foldable("Documents", count: shown.documents.count, isExpanded: $showsDocuments, identifier: "things.section.documents") {
                        ForEach(shown.documents) { document in
                            Button { path.append(.document(document.row)) } label: { DocumentThingTile(document: document) }
                                .buttonStyle(.plain)
                                .contextMenu { documentMenu(document) }
                                .accessibilityIdentifier("things.tile.document")
                        }
                    }
                }
                if !shown.widgets.isEmpty {
                    foldable("Widgets", count: shown.widgets.count, isExpanded: $showsWidgets, identifier: "things.section.widgets") {
                        ForEach(shown.widgets) { widget in
                            Button { path.append(.widget(widget)) } label: { WidgetThingTile(widget: widget) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("things.tile.widget")
                        }
                    }
                }
            }
        }
    }

    /// The question sections for the filter: open ones first, then settled ones under a foldable "Answered (N)"
    /// heading that starts closed.
    @ViewBuilder private func questions(_ shown: SessionThingsShown) -> some View {
        switch filter {
        case .all:
            if !shown.open.isEmpty {
                section("Questions", count: shown.open.count) {
                    questionTiles(shown.open)
                }
            }
            if !shown.answered.isEmpty {
                foldable("Answered", count: shown.answered.count, isExpanded: $showsAnswered, identifier: "things.section.answered") {
                    questionTiles(shown.answered)
                }
            }
        case .open:
            if shown.open.isEmpty {
                emptyFilter("No open questions in this session")
            } else {
                section("Questions", count: shown.open.count) {
                    questionTiles(shown.open)
                }
            }
        case .answered:
            if shown.answered.isEmpty {
                emptyFilter("No answered questions yet")
            } else {
                section("Answered", count: shown.answered.count) {
                    questionTiles(shown.answered)
                }
            }
        }
    }

    @ViewBuilder private func questionTiles(_ questions: [SessionThingQuestion]) -> some View {
        ForEach(questions) { question in
            Button { path.append(.question(question)) } label: { QuestionThingTile(question: question) }
                .buttonStyle(.plain)
                .contextMenu { questionMenu(question) }
                .accessibilityIdentifier("things.tile.question")
        }
    }

    private func emptyFilter(_ words: String) -> some View {
        Text(words)
            .font(.pi(.subheadline))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 24)
            .accessibilityIdentifier("things.filter.empty")
    }

    private func section<Content: View>(_ title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(title) (\(count))")
                .font(.pi(.title3).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("things.section.\(title.lowercased())")
            LazyVGrid(columns: Self.columns, spacing: 14) { content() }
        }
    }

    /// A section whose heading folds its tiles away; the heading always shows the count as "Title (N)".
    private func foldable<Content: View>(_ title: String, count: Int, isExpanded: Binding<Bool>, identifier: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy) { isExpanded.wrappedValue.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(title) (\(count))")
                        .font(.pi(.title3).weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.pi(.subheadline).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .accessibilityLabel("\(title) (\(count))")
            .accessibilityHint(isExpanded.wrappedValue ? "Hides the section" : "Shows the section")
            if isExpanded.wrappedValue {
                LazyVGrid(columns: Self.columns, spacing: 14) { content() }
            }
        }
    }

    @ViewBuilder private func destination(_ route: SessionThingRoute) -> some View {
        switch route {
        case .document(let row):
            DocumentScreen(row: row)
        case .question(let asked):
            let current = things?.questions.first { $0.id == asked.id } ?? asked
            if current.status.isOpen {
                ScrollView {
                    QuestionCard(question: current.asking, inSession: true)
                        .padding(20)
                }
                .onCanvas()
                .navigationTitle("Question")
                .navigationBarTitleDisplayMode(.inline)
            } else {
                AnsweredQuestion(question: current)
                    .navigationTitle("Question")
            }
        case .widget(let widget):
            WidgetSheet(widget: widget.id, name: widget.name, version: widget.version, session: session.id)
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    @ViewBuilder private func questionMenu(_ question: SessionThingQuestion) -> some View {
        Button("Open", systemImage: "questionmark.bubble") { path.append(.question(question)) }
        if question.status.isOpen {
            Button("Skip this question", systemImage: "forward") { skip(question) }
        }
    }

    @ViewBuilder private func documentMenu(_ document: SessionThingDocument) -> some View {
        Button("Open", systemImage: "doc.text") { path.append(.document(document.row)) }
        if let next = document.next {
            Button("Check “\(next.text)”", systemImage: "checkmark.circle") { check(next, of: document) }
        }
        Button("Rename…", systemImage: "pencil") { startRename(document) }
    }

    private var renamingBinding: Binding<Bool> {
        Binding { renaming != nil } set: { if !$0 { renaming = nil } }
    }

    private func startRename(_ document: SessionThingDocument) {
        renameDraft = document.name
        renaming = document
    }

    private func saveRename() {
        guard let document = renaming else { return }
        let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !next.isEmpty, next != document.name else { return }
        Task {
            do {
                try await model.client.renameDocument(document.id, in: document.workspace, to: next)
                await load()
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func check(_ step: OpenStep, of document: SessionThingDocument) {
        Task {
            do {
                try await model.client.setStep(step, done: true, document: document.id, in: document.workspace)
                await load()
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func skip(_ question: SessionThingQuestion) {
        Task {
            do {
                try await model.client.decline(question.asking)
                await load()
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func load() async {
        do {
            let next = try await model.client.things(of: session.id)
            guard !Task.isCancelled else { return }
            if next != things { things = next }
            error = nil
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}

/// The small All / Open / Answered filter over a session's questions, with how many each choice lists.
private struct ThingFilterBar: View {
    @Binding var filter: SessionThingsFilter
    let things: SessionThings

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SessionThingsFilter.allCases) { option in
                let picked = filter == option
                Button {
                    withAnimation(.snappy) { filter = option }
                } label: {
                    HStack(spacing: 5) {
                        Text(option.title).font(.pi(.subheadline).weight(.semibold))
                        Text("\(option.count(in: things))")
                            .font(.pi(.caption).weight(.semibold))
                            .opacity(0.85)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(picked ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background(picked ? AnyShapeStyle(Pixel.action) : AnyShapeStyle(Color(.secondarySystemBackground)), in: .capsule)
                    .overlay {
                        Capsule().strokeBorder(picked ? AnyShapeStyle(.clear) : AnyShapeStyle(.separator))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("things.filter.\(option.rawValue)")
                .accessibilityLabel(option.title)
                .accessibilityValue("\(option.count(in: things))")
                .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
            }
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("things.filter")
    }
}

/// Where the things sheet leads.
private enum SessionThingRoute: Hashable {
    case document(DocumentRow)
    case question(SessionThingQuestion)
    case widget(SessionThingWidget)
}

/// One tile's frame: a tinted preview band over the title and its detail, on a rounded card.
private struct ThingTile<Preview: View, Details: View>: View {
    let tint: Color
    let preview: Preview
    let details: Details

    init(tint: Color, @ViewBuilder preview: () -> Preview, @ViewBuilder details: () -> Details) {
        self.tint = tint
        self.preview = preview()
        self.details = details()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 106, maxHeight: 106, alignment: .topLeading)
                .background(tint.opacity(0.16))
            details
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(.rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
        .contentShape(.rect)
    }
}

/// A document or goal: its first lines over a blue (plain) or green (goal) band, with a progress ring when it has steps.
struct DocumentThingTile: View {
    let document: SessionThingDocument

    private var tint: Color { document.isGoal ? Pixel.green : Pixel.blue }

    var body: some View {
        ThingTile(tint: tint) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Glyph(document.id, size: 26)
                    Spacer(minLength: 4)
                    if document.isGoal { ProgressRing(done: document.done, total: document.total).scaleEffect(0.9) }
                }
                Text(preview).font(.pi(.footnote)).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
            }
        } details: {
            VStack(alignment: .leading, spacing: 4) {
                Text(document.name).font(.pi(.subheadline).weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Label(detail, systemImage: document.isGoal ? "checklist" : "doc.text")
                    .font(.pi(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(document.isGoal ? "Goal" : "Document"), \(document.name). \(detail)")
        .accessibilityHint("Opens the document")
    }

    private var preview: String {
        if !document.preview.isEmpty { return document.preview }
        if let next = document.next { return "Next: \(next.text)" }
        return document.isGoal ? "All steps done" : "Empty document"
    }

    private var detail: String {
        guard document.isGoal else { return "Document" }
        return "\(document.done) of \(document.total) steps"
    }
}

/// A question: its words over a yellow (open) or green (answered) band, with how it stands beneath.
struct QuestionThingTile: View {
    let question: SessionThingQuestion

    private var tint: Color { question.status.tint }

    var body: some View {
        ThingTile(tint: tint) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: question.status.symbol)
                        .font(.pi(.title3))
                        .foregroundStyle(tint)
                    Spacer(minLength: 4)
                    Text(question.status.word)
                        .font(.pi(.caption2).weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.24), in: .capsule)
                }
                InlineText(question.question)
                    .font(.pi(.footnote).weight(.medium))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        } details: {
            VStack(alignment: .leading, spacing: 4) {
                Text(question.status.isOpen ? "Waiting for you" : question.status.word)
                    .font(.pi(.subheadline).weight(.semibold))
                    .lineLimit(1)
                if let note {
                    Text(note).font(.pi(.caption)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Question, \(question.status.word). \(question.question)")
        .accessibilityHint(question.status.isOpen ? "Opens the question to answer it" : "Opens the question and its answer")
    }

    private var note: String? {
        if let answer = question.answer, !answer.isEmpty { return "Answer: \(answer)" }
        if !question.why.isEmpty { return question.why }
        if let choices = question.choices, !choices.isEmpty { return "\(choices.count) choices" }
        return nil
    }
}

/// A widget: its grid mark over a violet band, with its version (and errors, when it has any).
struct WidgetThingTile: View {
    let widget: SessionThingWidget

    var body: some View {
        ThingTile(tint: Pixel.violet) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: "square.grid.2x2.fill").font(.pi(.title2)).foregroundStyle(Pixel.violet)
                    Spacer(minLength: 4)
                    Text("v\(widget.version)")
                        .font(.pi(.caption2).weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Pixel.violet.opacity(0.24), in: .capsule)
                }
                if widget.errors > 0 {
                    Label(widget.errors == 1 ? "1 error" : "\(widget.errors) errors", systemImage: "exclamationmark.triangle.fill")
                        .font(.pi(.footnote))
                        .foregroundStyle(.red)
                } else {
                    Text("A live widget in this session.").font(.pi(.footnote)).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        } details: {
            VStack(alignment: .leading, spacing: 4) {
                Text(widget.name).font(.pi(.subheadline).weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Label("Widget", systemImage: "square.grid.2x2").font(.pi(.caption)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Widget, \(widget.name), version \(widget.version)")
        .accessibilityHint("Opens the widget")
    }
}

/// A settled question's page: what was asked, its choices with the one taken, and the answer given.
private struct AnsweredQuestion: View {
    let question: SessionThingQuestion

    private var tint: Color { question.status.tint }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Image(systemName: question.status.symbol).foregroundStyle(tint)
                    Text(question.status.word).font(.pi(.subheadline).weight(.semibold))
                    Spacer(minLength: 0)
                    if let at = question.answeredAt, at > 0 {
                        Text(Date(timeIntervalSince1970: at / 1000).ago).font(.pi(.caption)).foregroundStyle(.secondary)
                    }
                }
                InlineText(question.question)
                    .font(.pi(.title3).weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !question.why.isEmpty {
                    Text(question.why).font(.pi(.subheadline)).foregroundStyle(.secondary)
                }
                if let choices = question.choices, !choices.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Choices").font(.pi(.caption).weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(choices, id: \.self) { choice in
                            Label(choice, systemImage: choice == question.answer ? "checkmark.circle.fill" : "circle")
                                .font(.pi(.callout))
                                .foregroundStyle(choice == question.answer ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(tint.opacity(0.12), in: .rect(cornerRadius: 14))
                }
                if let answer = question.answer, !answer.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Answer").font(.pi(.caption).weight(.semibold)).foregroundStyle(.secondary)
                        Text(answer).font(.pi(.body))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Pixel.green.opacity(0.14), in: .rect(cornerRadius: 14))
                } else if question.status == .answered {
                    Text("Answered in Pi.").font(.pi(.subheadline)).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .onCanvas()
    }
}

private extension SessionThingQuestion.Status {
    var tint: Color {
        switch self {
        case .open: Pixel.yellow
        case .answered: Pixel.green
        case .declined, .expired, .closed: Pixel.coral
        }
    }

    var symbol: String {
        switch self {
        case .open: "questionmark.bubble.fill"
        case .answered: "checkmark.bubble.fill"
        case .declined: "arrow.uturn.forward.circle.fill"
        case .expired: "clock.fill"
        case .closed: "xmark.circle.fill"
        }
    }
}
