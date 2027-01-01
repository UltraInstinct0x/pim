import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// Every fixture drawn once through SwiftUI's own rasteriser: the views lay out and paint without a trap.
final class GenuiRenderTests: GenuiTestCase {
    @MainActor
    private func draw(_ view: some View, named name: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        // The plain view at a phone's width: no background or scheme of its own, so ScrollViews (a table's, a code
        // block's) lay out as they do in the app and ImageRenderer keeps them.
        let renderer = ImageRenderer(content: view.frame(width: 390).padding(16))
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            XCTFail("Nothing was drawn", file: file, line: line)
            return
        }
        XCTAssertGreaterThan(image.size.width, 0, file: file, line: line)
        XCTAssertGreaterThan(image.size.height, 0, file: file, line: line)
        // Kept with the test result, so what the app drew can be looked at beside a failing run.
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testEveryFixtureDraws() throws {
        for name in ["text", "row", "col", "grid", "card", "stat", "list", "table", "callout", "badge", "keyvalue", "gallery"] {
            let spec = try decode(fixture: name)
            draw(GenuiBlockView(spec: spec), named: name)
        }
    }

    @MainActor
    func testUnsupportedAndUnreadableBlocksDraw() throws {
        let unknown = try decode(#"{"items":[{"type":"chart","data":[]},{"type":"text","content":"Still here"}]}"#)
        draw(GenuiBlockView(spec: unknown))

        let groups = try decode("""
        {"items":[{"type":"table","columns":["Group","Value"],"types":["group","num"],"rows":[["North",""],["a",1],["b",2]],"total":true,
          "details":[null,null,[{"type":"callout","tone":"danger","content":"why"}]]}]}
        """)
        draw(GenuiBlockView(spec: groups))

        // A fence still being written shows its code; one that cannot be read shows its code and why.
        draw(GenuiFenceView(raw: #"{"items":[{"type":"text","content":"Partial"#))
        draw(GenuiFenceView(raw: #"{ not json }"#))
    }

    @MainActor
    func testSparklinePointsStayFiniteForFlatSeries() {
        let box = CGSize(width: 96, height: 24)
        for values in [[5.0, 5.0, 5.0], [0.0, -1.0, 2.5]] {
            let points = GenuiSparkline.points(values: values, size: box)
            XCTAssertEqual(points.count, values.count)
            for point in points {
                XCTAssertTrue(point.x.isFinite && point.y.isFinite, "\(point)")
                XCTAssertGreaterThanOrEqual(point.y, 0)
                XCTAssertLessThanOrEqual(point.y, box.height)
            }
        }
        let flat = GenuiSparkline.points(values: [5.0, 5.0, 5.0], size: box)
        XCTAssertEqual(flat[0].y, flat[1].y, accuracy: 0.0001)
        XCTAssertEqual(flat[1].y, flat[2].y, accuracy: 0.0001)
    }

    @MainActor
    func testGatedNodeDraws() throws {
        let spec = try decode("""
        {"items":[
          {"type":"text","content":"waits","enableWhen":{"field":"count","op":"gt","value":3},"disabledReason":"Count first"},
          {"type":"text","content":"hidden later","when":{"field":"entity","op":"eq","value":"公司"}}
        ]}
        """)
        draw(GenuiBlockView(spec: spec))
    }
}
