import SwiftUI
import UIKit

/// The quote waiting to be sent: a reference chip above the composer's field, as a screenshot's attachment is.
/// Tapping it opens the quoted words to edit; the × takes it off.
struct QuoteChip: View {
    let quote: ComposerQuote
    let onEdit: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button(action: onEdit) {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Pixel.coral.opacity(0.85))
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(quote.source ?? "Quote")
                            .font(.pi(.caption).weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(quote.preview)
                            .font(.pi(.subheadline))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10)
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(QuoteChipSpeech.label(quote.preview))
            .accessibilityHint("Edits the quote")

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(.systemBackground), Color(.systemGray))
                    .font(.pi(.title3))
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove quote")
            .padding(.top, 2)
            .padding(.trailing, 2)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator, lineWidth: 0.5) }
    }
}

/// What VoiceOver reads for a quote chip: the beginning of the quote, not all of a long one.
nonisolated enum QuoteChipSpeech {
    static let limit = 120

    static func label(_ preview: String) -> String {
        let flat = preview.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = flat.count > limit ? String(flat.prefix(limit - 1)) + "\u{2026}" : flat
        return "Quote: \(short)"
    }
}

/// Edits the quoted words of a composer's quote chip.
struct QuoteEditorSheet: View {
    let source: String?
    @State private var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(text: String, source: String?, onSave: @escaping (String) -> Void) {
        _text = State(initialValue: text)
        self.source = source
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                if let source {
                    Text(source)
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                TextEditor(text: $text)
                    .font(.pi(.body))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(.fill.quaternary, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("Quoted text")
            }
            .padding(16)
            .navigationTitle("Edit quote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(text)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// One message a long press opened the tools for.
struct MessageTools: Identifiable {
    let id = UUID()
    let text: String
    let source: String?
}

/// The tools a long press on a message opens: the message's words selectable, with Copy and Quote. What is selected
/// is taken; with nothing selected the whole message is.
struct MessageToolsSheet: View {
    let message: String
    let source: String?
    let canQuote: Bool
    let onQuote: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var copied = false

    private var picked: String? { MessageToolsChoice.picked(selection) }

    private var chosen: String { MessageToolsChoice.chosen(message: message, selection: selection) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                if let source {
                    Text(source)
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                        .padding(.top, 4)
                }
                SelectableMessageText(text: message, selection: $selection)
                    .padding(.horizontal, 16)
                Text(picked == nil ? "Select text to quote or copy part of this message." : "Quotes or copies only the selected text.")
                    .font(.pi(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            .navigationTitle("Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { actions }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                copy()
            } label: {
                Label(copied ? "Copied" : (picked == nil ? "Copy" : "Copy selection"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.pi(.subheadline).weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(copied ? "Copied" : (picked == nil ? "Copy message" : "Copy selection"))

            if canQuote {
                Button {
                    onQuote(chosen)
                    dismiss()
                } label: {
                    Label(picked == nil ? "Quote" : "Quote selection", systemImage: "arrowshape.turn.up.left")
                        .font(.pi(.subheadline).weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(picked == nil ? "Quote message" : "Quote selection")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func copy() {
        UIPasteboard.general.string = chosen
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// What the message tools take: the selected words, with a whitespace-only selection standing for none; with nothing
/// picked, the whole message.
nonisolated enum MessageToolsChoice {
    static func picked(_ selection: String?) -> String? {
        guard let selection else { return nil }
        let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selection
    }

    static func chosen(message: String, selection: String?) -> String {
        picked(selection) ?? message
    }
}

/// A message's text in a system text view, so part of it can be selected and read back to quote or copy.
struct SelectableMessageText: UIViewRepresentable {
    let text: String
    @Binding var selection: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = true
        view.backgroundColor = .clear
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        if let face = UIFont(name: "Atkinson Hyperlegible Next", size: 17) {
            view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: face)
        } else {
            view.font = .preferredFont(forTextStyle: .body)
        }
        view.text = text
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            view.text = text
            // Not in the view update itself: changing the binding here would mutate state while SwiftUI draws.
            let selection = $selection
            DispatchQueue.main.async { selection.wrappedValue = nil }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SelectableMessageText

        init(_ parent: SelectableMessageText) {
            self.parent = parent
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            guard range.length > 0, range.location != NSNotFound, let full = textView.text else {
                if parent.selection != nil { parent.selection = nil }
                return
            }
            let picked = (full as NSString).substring(with: range)
            if parent.selection != picked { parent.selection = picked }
        }
    }
}
