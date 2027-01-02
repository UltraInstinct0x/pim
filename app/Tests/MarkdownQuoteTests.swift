import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// A quote waits in the composer as a chip (not typed into the field), is sent as a Markdown blockquote ahead of the
/// reply, stays in the session's saved draft with the words, and a subagent has its own draft.
@MainActor
final class MarkdownQuoteTests: XCTestCase {
    private func makeAccount() -> Account {
        Account(origin: URL(string: "http://127.0.0.1:9")!, token: "test-token")
    }

    /// A fresh model on the account's cache. Cleared first unless `clear` is false, so nothing a crashed run left in the
    /// drafts file reaches a test (a test that restarts its model keeps what it just saved).
    private func makeHost(_ account: Account, clear: Bool = true) -> (SessionsModel, Cache) {
        let cache = Cache(account: account)
        if clear { cache.clear() }
        return (SessionsModel(client: PiClient(account: account)), cache)
    }

    func testQuoteWaitsAsAChipInsteadOfTypingIntoTheField() {
        let account = makeAccount()
        let (host, cache) = makeHost(account)
        defer { cache.clear() }

        host.draft(for: "s1").text = "my reply"
        host.quote("Answer one", source: "Pi · 14:05", for: "s1")
        let draft = host.draft(for: "s1")
        XCTAssertEqual(draft.quote, ComposerQuote(text: "Answer one", source: "Pi · 14:05"))
        XCTAssertEqual(draft.text, "my reply")
        XCTAssertEqual(draft.quoteRequests, 1)
        XCTAssertFalse(draft.isEmpty)

        // A subagent's draft has its own key: the one SessionView quotes with, \(id)/\(agent).
        host.quote("Sub answer", for: "s1/agent-2")
        XCTAssertEqual(host.draft(for: "s1/agent-2").quote, ComposerQuote(text: "Sub answer", source: nil))
        XCTAssertEqual(host.draft(for: "s1/agent-2").text, "")
        XCTAssertEqual(host.draft(for: "s1").quote?.text, "Answer one")

        // A second quote replaces the chip's words rather than piling up in the field.
        host.quote("More", source: "You · 14:06", for: "s1")
        XCTAssertEqual(host.draft(for: "s1").quote, ComposerQuote(text: "More", source: "You · 14:06"))
        XCTAssertEqual(host.draft(for: "s1").text, "my reply")
        XCTAssertEqual(host.draft(for: "s1").quoteRequests, 2)

        // An empty quote writes nothing and asks for no keyboard.
        host.quote("   ", for: "s1")
        XCTAssertEqual(host.draft(for: "s1").quote?.text, "More")
        XCTAssertEqual(host.draft(for: "s1").quoteRequests, 2)
    }

    func testDraftsKeepTheQuoteWithTheWordsAcrossRestart() {
        let account = makeAccount()
        let (host, cache) = makeHost(account)
        defer { cache.clear() }

        host.draft(for: "s1").text = "my reply"
        host.quote("Answer one\nsecond line", source: "Pi · 14:05", for: "s1")
        host.saveDrafts()

        // A fresh model on the same account reads the words and the quote chip back.
        let (restarted, _) = makeHost(account, clear: false)
        let draft = restarted.draft(for: "s1")
        XCTAssertEqual(draft.text, "my reply")
        XCTAssertEqual(draft.quote, ComposerQuote(text: "Answer one\nsecond line", source: "Pi · 14:05"))

        // A draft saved before quotes had a chip of their own still opens on its words.
        cache.write(["s2": "words from before"], "drafts", guarded: true)
        let (legacy, _) = makeHost(account, clear: false)
        XCTAssertEqual(legacy.draft(for: "s2").text, "words from before")
        XCTAssertNil(legacy.draft(for: "s2").quote)

        // A quote-only draft is kept too, and clearing both removes it.
        legacy.quote("Only a quote", for: "s3")
        legacy.saveDrafts()
        XCTAssertEqual(cache.read([String: SessionsModel.SavedDraft].self, "drafts")?["s3"]?.quote?.text, "Only a quote")
        legacy.draft(for: "s3").quote = nil
        legacy.saveDrafts()
        XCTAssertNil(cache.read([String: SessionsModel.SavedDraft].self, "drafts")?["s3"])
    }

    func testLongAnswerQuoteStaysWithinTheSavedDraft() {
        let account = makeAccount()
        let (host, cache) = makeHost(account)
        defer { cache.clear() }
        let long = String(repeating: "word ", count: 4_000) // 20 000 characters
        host.quote(long, for: "s1")
        let draft = host.draft(for: "s1")
        let quoted = draft.quote?.text ?? ""
        XCTAssertLessThanOrEqual(quoted.count, 10_000)
        XCTAssertTrue(quoted.hasPrefix("word word "))
        XCTAssertTrue(quoted.hasSuffix("\u{2026}"))
        XCTAssertEqual(draft.text, "")

        // What is saved is the quote as it stands: a restart does not cut it in the middle.
        host.saveDrafts()
        let saved = cache.read([String: SessionsModel.SavedDraft].self, "drafts")
        XCTAssertEqual(saved?["s1"]?.quote?.text, quoted)
    }

    func testOutgoingMessageQuotesAheadOfTheReply() {
        XCTAssertEqual(QuoteText.outgoing(quote: "one\ntwo", reply: "my reply"), "> one\n> two\n\nmy reply")
        XCTAssertEqual(QuoteText.outgoing(quote: "one\ntwo", reply: ""), "> one\n> two")
        XCTAssertEqual(QuoteText.outgoing(quote: "one\n\ntwo", reply: "  reply  "), "> one\n>\n> two\n\nreply")
        XCTAssertEqual(QuoteText.outgoing(quote: "", reply: "my reply"), "my reply")
        XCTAssertEqual(QuoteText.outgoing(quote: "  ", reply: ""), "")
    }

    func testAnswerFootAndQuotedBubbleDraw() {
        let account = makeAccount()
        let (host, cache) = makeHost(account)
        defer { cache.clear() }
        let renderer = ImageRenderer(content: AnswerFoot(text: "An answer", at: 1_700_000_000_000, draftKey: "s1", source: "Pi · 14:05").environment(host).frame(width: 390).padding(16))
        renderer.scale = 2
        let image = renderer.uiImage
        XCTAssertNotNil(image)
        XCTAssertGreaterThan(image?.size.height ?? 0, 0)

        let bubble = ImageRenderer(content: UserBubbleText(text: "hello\n> quoted line\n> second line\nmy reply").frame(width: 390).padding(16))
        bubble.scale = 2
        XCTAssertNotNil(bubble.uiImage)

        let chip = ImageRenderer(content: QuoteChip(quote: ComposerQuote(text: "An answer with a long enough line to fill the chip", source: "Pi · 14:05"), onEdit: {}, onRemove: {}).frame(width: 350).padding(16))
        chip.scale = 2
        XCTAssertNotNil(chip.uiImage)
    }

    func testAnswerTimeReads() {
        let now = Date().timeIntervalSince1970 * 1000
        let label = AnswerTime.label(now)
        XCTAssertFalse(label.isEmpty)
        XCTAssertFalse(AnswerTime.label(0).isEmpty)
    }

    func testQuoteChipKeepsItsPlainPreview() {
        let quote = ComposerQuote(text: "**Bold** answer\n> quoted *line*\n- item", source: "Pi · 14:05")
        XCTAssertEqual(quote.preview, "Bold answer quoted line item")
        XCTAssertEqual(QuoteChipSpeech.label(quote.preview), "Quote: Bold answer quoted line item")

        // What is saved carries no preview: it is worked out again when a draft is read.
        let long = ComposerQuote(text: String(repeating: "word ", count: 2_000), source: nil)
        let encoded = try? JSONEncoder().encode(long)
        XCTAssertNotNil(encoded)
        XCTAssertFalse(String(decoding: encoded ?? Data(), as: UTF8.self).contains("preview"))
        let decoded = try? JSONDecoder().decode(ComposerQuote.self, from: encoded ?? Data())
        XCTAssertEqual(decoded, long)
    }

    func testQuoteChipVoiceOverLabelIsShort() {
        let short = QuoteChipSpeech.label("A short quote")
        XCTAssertEqual(short, "Quote: A short quote")
        let long = QuoteChipSpeech.label(String(repeating: "word ", count: 3_000))
        XCTAssertLessThanOrEqual(long.count, "Quote: ".count + QuoteChipSpeech.limit)
        XCTAssertTrue(long.hasSuffix("\u{2026}"))
    }

    func testEditingAQuoteCapsItAndEmptyRemovesIt() {
        XCTAssertNil(QuoteEdit.saved("   \n ", source: "Pi · 14:05"))
        XCTAssertEqual(QuoteEdit.saved("  shorter words  ", source: "Pi · 14:05"), ComposerQuote(text: "shorter words", source: "Pi · 14:05"))

        let long = String(repeating: "word ", count: 4_000) // 20 000 characters
        let kept = QuoteEdit.saved(long, source: "You · 14:06")
        XCTAssertEqual(kept?.text.count, SessionsModel.draftLength)
        XCTAssertTrue(kept?.text.hasSuffix("\u{2026}") == true)
        XCTAssertEqual(kept?.source, "You · 14:06")
        XCTAssertEqual(QuoteEdit.saved(long, source: nil, limit: 10)?.text, "word word\u{2026}")
        XCTAssertEqual(QuoteEdit.saved(long, source: nil, limit: 10)?.text.count, 10)
    }

    func testMessageToolsTakeTheSelectionOrTheWholeMessage() {
        XCTAssertNil(MessageToolsChoice.picked(nil))
        XCTAssertNil(MessageToolsChoice.picked(" \n "))
        XCTAssertEqual(MessageToolsChoice.picked("  picked words "), "  picked words ")
        XCTAssertEqual(MessageToolsChoice.chosen(message: "the whole message", selection: nil), "the whole message")
        XCTAssertEqual(MessageToolsChoice.chosen(message: "the whole message", selection: " \t"), "the whole message")
        XCTAssertEqual(MessageToolsChoice.chosen(message: "the whole message", selection: "part"), "part")
    }

    func testSelectableMessageTextReportsTheSelection() {
        final class Box { var value: String? }
        let box = Box()
        let binding = Binding<String?>(get: { box.value }, set: { box.value = $0 })
        let view = SelectableMessageText(text: "hello brave world", selection: binding)
        let coordinator = view.makeCoordinator()
        let textView = UITextView()
        textView.text = "hello brave world"

        textView.selectedRange = NSRange(location: 6, length: 5)
        coordinator.textViewDidChangeSelection(textView)
        XCTAssertEqual(box.value, "brave")

        textView.selectedRange = NSRange(location: 0, length: 0)
        coordinator.textViewDidChangeSelection(textView)
        XCTAssertNil(box.value)
    }
}
