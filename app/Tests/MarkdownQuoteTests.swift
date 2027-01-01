import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// Quote writes into the session's own draft (the one the composer's dock and editor share), a subagent has its own
/// draft, and a long answer's quote stays within the length the app keeps on disk.
@MainActor
final class MarkdownQuoteTests: XCTestCase {
    private func makeHost() -> (SessionsModel, Cache) {
        let account = Account(origin: URL(string: "http://127.0.0.1:9")!, token: "test-token")
        let cache = Cache(account: account)
        cache.clear()
        return (SessionsModel(client: PiClient(account: account)), cache)
    }

    func testQuoteWritesIntoTheSessionsOwnDraft() {
        let (host, cache) = makeHost()
        defer { cache.clear() }
        host.quote("Answer one", for: "s1")
        let draft = host.draft(for: "s1")
        XCTAssertEqual(draft.text, "> Answer one\n\n")
        XCTAssertEqual(draft.quoteRequests, 1)

        // A subagent's draft has its own key: the one SessionView quotes with, \(id)/\(agent).
        host.quote("Sub answer", for: "s1/agent-2")
        XCTAssertEqual(host.draft(for: "s1/agent-2").text, "> Sub answer\n\n")
        XCTAssertEqual(host.draft(for: "s1/agent-2").quoteRequests, 1)
        XCTAssertEqual(host.draft(for: "s1").text, "> Answer one\n\n")

        // A quote goes after what the person wrote, with a blank line to reply in.
        host.draft(for: "s1").text = "my reply\n\n"
        host.quote("More", for: "s1")
        XCTAssertEqual(host.draft(for: "s1").text, "my reply\n\n> More\n\n")
        XCTAssertEqual(host.draft(for: "s1").quoteRequests, 2)

        // An empty answer writes nothing and asks for no keyboard.
        host.quote("", for: "s1")
        XCTAssertEqual(host.draft(for: "s1").text, "my reply\n\n> More\n\n")
        XCTAssertEqual(host.draft(for: "s1").quoteRequests, 2)
    }

    func testLongAnswerQuoteStaysWithinTheSavedDraft() {
        let (host, cache) = makeHost()
        defer { cache.clear() }
        let long = String(repeating: "word ", count: 4_000) // 20 000 characters
        host.quote(long, for: "s1")
        let draft = host.draft(for: "s1")
        XCTAssertLessThanOrEqual(draft.text.count, 10_000)
        XCTAssertTrue(draft.text.hasPrefix("> word word "))
        XCTAssertTrue(draft.text.hasSuffix("\u{2026}\n\n"))

        // What is saved is the draft as it stands, whole: a restart does not cut the quote in the middle.
        host.saveDrafts()
        let saved = cache.read([String: String].self, "drafts")
        XCTAssertEqual(saved?["s1"], draft.text)
    }

    func testAnswerFootAndQuotedBubbleDraw() {
        let (host, cache) = makeHost()
        defer { cache.clear() }
        host.quote("An answer", for: "s1")
        let renderer = ImageRenderer(content: AnswerFoot(text: "An answer", at: 1_700_000_000_000, draftKey: "s1").environment(host).frame(width: 390).padding(16))
        renderer.scale = 2
        let image = renderer.uiImage
        XCTAssertNotNil(image)
        XCTAssertGreaterThan(image?.size.height ?? 0, 0)

        let bubble = ImageRenderer(content: UserBubbleText(text: "hello\n> quoted line\n> second line\nmy reply").frame(width: 390).padding(16))
        bubble.scale = 2
        XCTAssertNotNil(bubble.uiImage)
    }

    func testAnswerTimeReads() {
        let now = Date().timeIntervalSince1970 * 1000
        let label = AnswerTime.label(now)
        XCTAssertFalse(label.isEmpty)
        XCTAssertFalse(AnswerTime.label(0).isEmpty)
    }
}
