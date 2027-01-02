import SwiftUI

/// The native form of another plugin's request (howaboua.ask's prompts, a bot's question, a routine or bot suggestion,
/// a Discord post): drawn inside `QuestionCard`, it sends the typed answer the plugin maps to the request type's own.
struct QuestionFormView: View {
    let question: Question
    let form: WaitingForm
    @Environment(SessionsModel.self) private var model
    @State private var drafts: [AskDraft]
    @State private var words = ""
    @State private var editing: String
    @State private var sending = false
    @State private var error: String?

    init(question: Question, form: WaitingForm) {
        self.question = question
        self.form = form
        _drafts = State(initialValue: form.shownPrompts.map { _ in AskDraft() })
        _editing = State(initialValue: form.text ?? "")
    }

    /// One ask prompt's answers as the person fills it in.
    private struct AskDraft: Equatable {
        var selections: Set<String> = []
        /// `nil`: Other not chosen. `""`: Other chosen but blank, which asks the agent for a rephrase.
        var other: String?
        var comment = ""
    }

    private var locked: Bool { sending || !form.canAnswer }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch form.kind {
            case .ask: askForm
            case .text: textForm
            case .confirm: confirmForm
            case .edit: editForm
            }
            if let error { Notice(text: error) }
        }
    }

    // MARK: - The four forms

    @ViewBuilder
    private var askForm: some View {
        let prompts = form.shownPrompts
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(prompts.enumerated()), id: \.offset) { index, prompt in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    // The first prompt's title is the card's heading (the request description); later ones show here.
                    if index > 0 {
                        Text(prompt.title).font(.pi(.subheadline).weight(.semibold))
                    }
                    if let body = prompt.body, !body.isEmpty {
                        Text(body).font(.pi(.subheadline)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if drafts.indices.contains(index) { askPrompt(prompt, index: index) }
                }
            }
            if form.canAnswer {
                buttons(valid: askValid) { submit() } decline: { decline() }
            }
        }
    }

    @ViewBuilder
    private var textForm: some View {
        details
        TextField(form.placeholder ?? "Your answer", text: $words, axis: .vertical)
            .lineLimit(2...6)
            .font(.pi(.body))
            .padding(12)
            .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            .disabled(locked)
        if form.canAnswer {
            buttons(valid: !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { submit() } decline: { decline() }
        }
    }

    @ViewBuilder
    private var confirmForm: some View {
        details
        if form.canAnswer {
            buttons(valid: true) { submit() } decline: { decline() }
        }
    }

    @ViewBuilder
    private var editForm: some View {
        details
        TextField("Text", text: $editing, axis: .vertical)
            .lineLimit(4...12)
            .font(.pi(.body))
            .padding(12)
            .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            .disabled(locked)
        if form.canAnswer {
            buttons(valid: !editing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { submit() } decline: { decline() }
        }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var details: some View {
        if !form.shownDetails.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(form.shownDetails.enumerated()), id: \.offset) { _, detail in
                    VStack(alignment: .leading, spacing: 3) {
                        if let label = detail.label, !label.isEmpty {
                            Text(label).font(.pi(.caption)).foregroundStyle(.secondary)
                        }
                        if detail.isCode {
                            Text(detail.text)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.fill.quaternary, in: .rect(cornerRadius: 8))
                        } else {
                            Text(detail.text).font(.pi(.subheadline)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func askPrompt(_ prompt: WaitingForm.Prompt, index: Int) -> some View {
        let value = drafts[index]
        let otherChosen = value.other != nil
        VStack(alignment: .leading, spacing: 8) {
            if !prompt.choices.isEmpty {
                ForEach(prompt.choices, id: \.label) { choice in
                    choiceRow(choice, multiple: prompt.multiple, selected: value.selections.contains(choice.label)) {
                        select(choice.label, prompt: prompt, index: index)
                    }
                }
                if form.allowsOther {
                    choiceRow(
                        WaitingForm.Choice(label: "Other/rephrase", description: nil),
                        multiple: prompt.multiple,
                        selected: otherChosen
                    ) {
                        toggleOther(prompt: prompt, index: index)
                    }
                }
            }
            if prompt.choices.isEmpty || otherChosen {
                TextField(
                    prompt.choices.isEmpty || !form.allowsOther
                        ? "Your answer"
                        : "Leave blank to request a rephrase",
                    text: Binding(
                        get: { drafts[index].other ?? "" },
                        set: { next in
                            // With no choices, clearing the words is no answer; requesting a rephrase is the toggle below.
                            if prompt.choices.isEmpty, next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                drafts[index].other = nil
                            } else {
                                drafts[index].other = next
                            }
                        }
                    ),
                    axis: .vertical
                )
                .lineLimit(2...5)
                .font(.pi(.body))
                .padding(12)
                .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
                .disabled(locked)
            }
            if prompt.choices.isEmpty, form.allowsOther {
                Button {
                    // Blank Other asks for a rephrase; the toggle is the same as clearing the text.
                    drafts[index].other = drafts[index].other == "" ? nil : ""
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: value.other == "" ? "checkmark.square.fill" : "square")
                            .foregroundStyle(value.other == "" ? Pixel.action : .secondary)
                        Text("Request a rephrase").font(.pi(.subheadline))
                    }
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(locked)
            }
            TextField(
                "Comment",
                text: Binding(get: { drafts[index].comment }, set: { drafts[index].comment = $0 }),
                axis: .vertical
            )
            .lineLimit(1...3)
            .font(.pi(.subheadline))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.systemBackground), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .disabled(locked)
        }
    }

    private func choiceRow(
        _ choice: WaitingForm.Choice,
        multiple: Bool,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: multiple
                    ? (selected ? "checkmark.square.fill" : "square")
                    : (selected ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(selected ? Pixel.action : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.label).font(.pi(.subheadline)).multilineTextAlignment(.leading)
                    if let description = choice.description, !description.isEmpty {
                        Text(description).font(.pi(.caption)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? Pixel.action.opacity(0.7) : Color(.separator), lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(locked)
    }

    private func buttons(valid: Bool, submit: @escaping () -> Void, decline: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button(form.decline, action: decline)
                .font(.pi(.subheadline))
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .disabled(sending)
            Spacer(minLength: 0)
            Button(action: submit) {
                HStack(spacing: 6) {
                    if sending { ProgressView().controlSize(.small) }
                    Text(form.submit).fontWeight(.semibold)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Pixel.action)
            .disabled(!valid || sending || !form.canAnswer)
        }
    }

    // MARK: - Ask state

    private var askValid: Bool {
        let prompts = form.shownPrompts
        guard form.canAnswer, !sending, drafts.count == prompts.count else { return false }
        for (index, prompt) in prompts.enumerated() {
            let draft = drafts[index]
            let count = draft.selections.count + (draft.other == nil ? 0 : 1)
            if count == 0, draft.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
            if !prompt.multiple, count > 1 { return false }
            if draft.other != nil, !form.allowsOther, !prompt.choices.isEmpty, !(draft.other ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
        }
        return true
    }

    private func select(_ label: String, prompt: WaitingForm.Prompt, index: Int) {
        if prompt.multiple {
            if drafts[index].selections.contains(label) { drafts[index].selections.remove(label) }
            else { drafts[index].selections.insert(label) }
        } else {
            drafts[index].selections = [label]
            drafts[index].other = nil
        }
    }

    private func toggleOther(prompt: WaitingForm.Prompt, index: Int) {
        if drafts[index].other == nil {
            if !prompt.multiple { drafts[index].selections = [] }
            drafts[index].other = ""
        } else {
            drafts[index].other = nil
        }
    }

    private var askResponses: [FormAnswer.Response] {
        form.shownPrompts.enumerated().map { index, prompt in
            let draft = drafts[index]
            let selections = prompt.choices.map(\.label).filter { draft.selections.contains($0) }
            let comment = draft.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draft.comment
            return FormAnswer.Response(selections: selections, other: draft.other, comment: comment)
        }
    }

    // MARK: - Sending

    private func submit() {
        guard form.canAnswer, !sending else { return }
        let answer: FormAnswer
        switch form.kind {
        case .ask: answer = .ask(askResponses)
        case .text: answer = .text(words.trimmingCharacters(in: .whitespacesAndNewlines))
        case .confirm: answer = .confirm
        case .edit: answer = .edit(editing)
        }
        send(answer)
    }

    private func send(_ answer: FormAnswer) {
        Task {
            sending = true
            defer { sending = false }
            do {
                error = nil
                try await model.client.answer(question, form: answer)
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func decline() {
        Task {
            sending = true
            defer { sending = false }
            do {
                error = nil
                try await model.client.decline(question)
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
