import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// The session things sheet's wire shape and its tiles: one bad item is left out, statuses and answers come through,
/// and every kind of tile draws.
@MainActor
final class SessionThingsTests: XCTestCase {
    private let wire = #"""
    {
      "session": "s1",
      "documents": [
        {"id":"d1","workspace":"s1","session":"s1","name":"Beds","preview":"Three beds along the wall.","done":1,"total":2,"next":{"line":5,"text":"Order timber"}},
        {"id":"broken","name":"No fields"},
        {"id":"d2","workspace":"s1","session":"s1","name":"Note","preview":"","done":0,"total":0,"next":null}
      ],
      "questions": [
        {"id":"q1","session":"s1","place":"Garden","question":"Which wood?","why":"For the beds","choices":["Larch","Oak"],"answerable":true,"at":1000,"status":"open"},
        {"id":"q2","session":null,"place":"Garden","question":"Which hotel?","why":"Trip","choices":null,"answerable":false,"at":2000,"status":"answered","answer":"Grand","answeredAt":4000}
      ],
      "widgets": [
        {"id":"w1","name":"Garden","version":2,"errors":1,"eligible":true}
      ]
    }
    """#

    private let mixedWire = #"""
    {
      "session": "s1",
      "documents": [
        {"id":"d1","workspace":"s1","session":"s1","name":"Beds","preview":"","done":1,"total":2,"next":null}
      ],
      "questions": [
        {"id":"q-answered","session":"s1","place":"Garden","question":"Which hotel?","why":"","choices":null,"answerable":false,"at":2000,"status":"answered","answer":"Grand","answeredAt":4000},
        {"id":"q-late","session":"s1","place":"Garden","question":"Which wood?","why":"","choices":["Larch","Oak"],"answerable":true,"at":3000,"status":"open"},
        {"id":"q-declined","session":"s1","place":"Garden","question":"Skip?","why":"","choices":null,"answerable":false,"at":1000,"status":"declined","answeredAt":5000},
        {"id":"q-early","session":"s1","place":"Garden","question":"Which day?","why":"","choices":null,"answerable":true,"at":1000,"status":"open"},
        {"id":"q-closed","session":"s1","place":"Garden","question":"Old?","why":"","choices":null,"answerable":false,"at":1500,"status":"closed"},
        {"id":"q-expired","session":"s1","place":"Garden","question":"Late?","why":"","choices":null,"answerable":false,"at":2500,"status":"expired","answeredAt":3000}
      ],
      "widgets": [
        {"id":"w1","name":"Garden","version":2,"errors":0}
      ]
    }
    """#

    private func decoded() throws -> SessionThings {
        try JSONDecoder().decode(SessionThings.self, from: Data(wire.utf8))
    }

    private func mixed() throws -> SessionThings {
        try JSONDecoder().decode(SessionThings.self, from: Data(mixedWire.utf8))
    }

    func testDecodesThingsAndLeavesOutBrokenOnes() throws {
        let things = try decoded()
        XCTAssertEqual(things.session, "s1")
        XCTAssertEqual(things.documents.map(\.id), ["d1", "d2"])
        let goal = things.documents[0]
        XCTAssertTrue(goal.isGoal)
        XCTAssertEqual(goal.row.name, "Beds")
        XCTAssertEqual(goal.row.session, "s1")
        XCTAssertEqual(goal.next?.text, "Order timber")
        XCTAssertEqual(things.documents[1].isGoal, false)
        XCTAssertEqual(things.questions.map(\.status), [.open, .answered])
        XCTAssertEqual(things.questions[0].asking.choices, ["Larch", "Oak"])
        XCTAssertTrue(things.questions[0].status.isOpen)
        XCTAssertEqual(things.questions[1].answer, "Grand")
        XCTAssertEqual(things.widgets.first?.version, 2)
        XCTAssertEqual(things.widgets.first?.errors, 1)
    }

    @discardableResult
    private func draw(_ view: some View, named name: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> UIImage? {
        let renderer = ImageRenderer(content: view.frame(width: 170))
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            XCTFail("Nothing was drawn", file: file, line: line)
            return nil
        }
        XCTAssertGreaterThan(image.size.width, 0, file: file, line: line)
        if let name {
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return image
    }

    func testAllShowsOpenQuestionsFirstThenSettledOnesWithDocumentsAndWidgets() throws {
        let things = try mixed()
        let all = SessionThingsShown(things, filter: .all)
        XCTAssertEqual(all.open.map(\.id), ["q-early", "q-late"], "open questions come first, longest waiting first")
        XCTAssertEqual(
            all.answered.map(\.id), ["q-declined", "q-answered", "q-expired", "q-closed"],
            "answered, declined, expired and closed questions sit in their own section, newest settled first"
        )
        XCTAssertEqual(Set(all.answered.map(\.status)), [.answered, .declined, .expired, .closed])
        XCTAssertEqual(all.documents.map(\.id), ["d1"])
        XCTAssertEqual(all.widgets.map(\.id), ["w1"])
    }

    func testOpenAndAnsweredFiltersShowOnlyTheirQuestions() throws {
        let things = try mixed()
        let open = SessionThingsShown(things, filter: .open)
        XCTAssertEqual(open.open.map(\.id), ["q-early", "q-late"])
        XCTAssertTrue(open.answered.isEmpty)
        XCTAssertTrue(open.documents.isEmpty)
        XCTAssertTrue(open.widgets.isEmpty)

        let answered = SessionThingsShown(things, filter: .answered)
        XCTAssertTrue(answered.open.isEmpty)
        XCTAssertEqual(answered.answered.map(\.id), ["q-declined", "q-answered", "q-expired", "q-closed"])
        XCTAssertTrue(answered.documents.isEmpty)
        XCTAssertTrue(answered.widgets.isEmpty)
    }

    func testFilterTitlesAndCounts() throws {
        let things = try mixed()
        XCTAssertEqual(SessionThingsFilter.allCases.map(\.title), ["All", "Open", "Answered"])
        XCTAssertEqual(SessionThingsFilter.all.count(in: things), 6)
        XCTAssertEqual(SessionThingsFilter.open.count(in: things), 2)
        XCTAssertEqual(SessionThingsFilter.answered.count(in: things), 4)
    }

    func testEveryTileDraws() throws {
        let things = try decoded()
        let goal = draw(DocumentThingTile(document: things.documents[0]), named: "tile-goal")
        let note = draw(DocumentThingTile(document: things.documents[1]), named: "tile-document")
        let open = draw(QuestionThingTile(question: things.questions[0]), named: "tile-question-open")
        let answered = draw(QuestionThingTile(question: things.questions[1]), named: "tile-question-answered")
        let widget = draw(WidgetThingTile(widget: things.widgets[0]), named: "tile-widget")
        XCTAssertNotNil(goal)
        XCTAssertNotNil(note)
        XCTAssertNotNil(open)
        XCTAssertNotNil(answered)
        XCTAssertNotNil(widget)
    }
}
