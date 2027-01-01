import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// `NoticeRow`: another plugin's entry drawn as a quiet line (icon per kind, title, tone, unfolded details).
final class NoticeTests: XCTestCase {
    private func item(_ json: String) throws -> Item {
        try JSONDecoder().decode(Item.self, from: Data(json.utf8))
    }

    @MainActor
    @discardableResult
    private func draw(_ view: some View, named name: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> UIImage? {
        let renderer = ImageRenderer(content: view.frame(width: 390).padding(16))
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            XCTFail("Nothing was drawn", file: file, line: line)
            return nil
        }
        XCTAssertGreaterThan(image.size.width, 0, file: file, line: line)
        XCTAssertGreaterThan(image.size.height, 0, file: file, line: line)
        if let name {
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return image
    }

    @MainActor
    func testEveryNoticeIconAndToneDraws() throws {
        let expected = [
            "bot": "cpu",
            "comms": "bubble.left.and.text.bubble.right",
            "report": "doc.text",
            "voice": "phone",
            "reaction": "hand.thumbsup",
            "ask": "questionmark.circle",
            "something-new": "info.circle",
            nil: "info.circle",
        ]
        for (icon, symbol) in expected {
            let raw = #"{"kind":"notice","id":"1","icon":\#(icon.map { "\"\($0)\"" } ?? "null"),"text":"A quiet line"}"#
            let notice = try item(raw)
            XCTAssertEqual(NoticeRow(item: notice).symbol, symbol, "symbol for \(icon ?? "no icon")")
            draw(NoticeRow(item: notice), named: "notice-\(icon ?? "none")")
        }
        for tone in ["quiet", "warning", "error"] {
            let notice = try item(#"{"kind":"notice","id":"1","icon":"report","text":"It failed.","tone":"\#(tone)"}"#)
            draw(NoticeRow(item: notice), named: "notice-tone-\(tone)")
        }
    }

    @MainActor
    func testNoticeTextIsPlainWordsAndEmptyPartsAreLeftOut() throws {
        // Another plugin's stored text: markup reaches the row as plain characters, never as HTML.
        let markup = try item(#"{"kind":"notice","id":"1","icon":"bot","title":"","text":"<b>hi</b> & bye","detail":"  <i>more</i>  "}"#)
        let plain = try item(#"{"kind":"notice","id":"1","icon":"bot","text":"<b>hi</b> & bye","detail":"  <i>more</i>  "}"#)
        let full = try item(#"{"kind":"notice","id":"1","icon":"bot","title":"Chat","text":"<b>hi</b> & bye","detail":"  <i>more</i>  "}"#)
        let bare = try item(#"{"kind":"notice","id":"1","icon":"bot","text":"<b>hi</b> & bye"}"#)
        let emptyTitle = draw(NoticeRow(item: markup), named: "notice-empty-title")
        let noTitle = draw(NoticeRow(item: plain), named: "notice-plain")
        let withTitle = draw(NoticeRow(item: full), named: "notice-titled")
        let noDetail = draw(NoticeRow(item: bare), named: "notice-bare")
        XCTAssertNotNil(emptyTitle)
        XCTAssertNotNil(noTitle)
        XCTAssertNotNil(withTitle)
        XCTAssertNotNil(noDetail)
        // An empty title draws nothing, as a missing one does.
        XCTAssertEqual(emptyTitle?.size, noTitle?.size, "an empty title takes no room")
        // A title and the Details disclosure each add height.
        XCTAssertGreaterThan(withTitle!.size.height, noTitle!.size.height, "a title takes room")
        XCTAssertGreaterThan(withTitle!.size.height, noDetail!.size.height, "Details takes room")
        // A title turns the line from quiet secondary to primary.
        XCTAssertEqual(NoticeRow(item: plain).lineTint, .secondary)
        XCTAssertEqual(NoticeRow(item: full).lineTint, .primary)
    }

    @MainActor
    func testWarningToneIsDrawnDifferently() throws {
        let quiet = try item(#"{"kind":"notice","id":"1","icon":"report","text":"It failed."}"#)
        let warning = try item(#"{"kind":"notice","id":"1","icon":"report","text":"It failed.","tone":"warning"}"#)
        XCTAssertNotEqual(NoticeRow(item: quiet).tint, NoticeRow(item: warning).tint, "a warning has its own tone")
        let a = draw(NoticeRow(item: quiet), named: "notice-quiet")?.pngData()
        let b = draw(NoticeRow(item: warning), named: "notice-warning")?.pngData()
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        XCTAssertNotEqual(a, b, "the warning draws differently from a quiet notice")
    }
}
