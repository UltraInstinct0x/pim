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

    private func decoded() throws -> SessionThings {
        try JSONDecoder().decode(SessionThings.self, from: Data(wire.utf8))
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
