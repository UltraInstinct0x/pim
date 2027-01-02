import SwiftUI
import UIKit

/// What sits under a finished answer, as Pi Roam's AnswerFoot does: Copy, Quote, and when it was answered.
struct AnswerFoot: View {
    let text: String
    /// When it was answered, milliseconds since the epoch (as Pi's assistant message stamps it).
    var at: Double? = nil
    /// The session whose composer Quote writes into.
    let draftKey: String
    /// Where the quote came from, shown on the composer's quote chip ("Pi · 14:05").
    var source: String? = nil

    @Environment(SessionsModel.self) private var model
    @State private var copied = false
    @State private var quoted = false

    /// Whether the answer has words at all: an image-only answer has nothing to copy or quote.
    nonisolated static func hasWords(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasWords: Bool { Self.hasWords(text) }

    var body: some View {
        if hasWords || at != nil {
            HStack(spacing: 2) {
                if hasWords {
                    action(copied ? "checkmark" : "doc.on.doc", title: "Copy answer", spoken: copied ? "Copied" : "Copy answer", action: copy)
                    action(quoted ? "checkmark" : "arrowshape.turn.up.left", title: "Quote answer", spoken: quoted ? "Quoted" : "Quote answer", action: quote)
                }
                if let at {
                    Text(AnswerTime.label(at))
                        .font(.pi(.caption))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.leading, 6)
                        .accessibilityLabel("Answered \(AnswerTime.label(at))")
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private func action(_ symbol: String, title: String, spoken: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.pi(.footnote))
                .frame(width: 32, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }

    private func copy() {
        guard hasWords else { return }
        UIPasteboard.general.string = text
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func quote() {
        guard hasWords, draftKey.isEmpty == false else { return }
        model.quote(text, source: source, for: draftKey)
        quoted = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            quoted = false
        }
    }
}

/// When a message was sent, as Pi Roam's transcript shows it: the time today, Yesterday 14:05, the weekday within the
/// week, else the day (with the year when it is another year), each with the time.
nonisolated enum AnswerTime {
    static func label(_ milliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1000)
        let now = Date()
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99
        if days >= 0, days < 7 {
            return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return "\(date.formatted(.dateTime.month(.abbreviated).day())) \(time)"
        }
        return "\(date.formatted(.dateTime.year().month(.abbreviated).day())) \(time)"
    }
}

/// What a person's message says: its own words, with the lines it quotes shown as references (as Pi Roam draws
/// Message.Quote), their Markdown markers gone and cut to two lines.
struct UserBubbleText: View {
    let text: String

    var body: some View {
        let parts = QuoteText.messageParts(text)
        if parts.contains(where: { part in if case .quote = part { return true } else { return false } }) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .text(let words):
                        Text(words)
                    case .quote(let quoted):
                        QuoteReference(text: QuoteText.plain(quoted))
                    }
                }
            }
        } else {
            Text(text)
        }
    }
}

/// A quoted reply as its reference shows it: plain secondary words beside a bar, two lines at most.
struct QuoteReference: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.pi(.subheadline))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .padding(.leading, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color(.tertiaryLabel))
                    .frame(width: 3)
            }
            .accessibilityLabel("Quoted: \(text)")
    }
}
