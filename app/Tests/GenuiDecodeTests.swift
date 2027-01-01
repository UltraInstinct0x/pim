import XCTest
@testable import Roam

/// The eleven components of the first set, each read from its own JSON fixture: what the app is sure it got.
final class GenuiDecodeTests: GenuiTestCase {
    func testText() throws {
        let spec = try decode(fixture: "text")
        XCTAssertEqual(spec.items.count, 3)
        guard case .text(let heading) = spec.items[0].body else { return XCTFail("A text was expected") }
        XCTAssertEqual(heading.size, .h2)
        XCTAssertEqual(heading.content, "Release checklist")
        guard case .text(let body) = spec.items[1].body else { return XCTFail("A text was expected") }
        XCTAssertEqual(body.size, .body)
        XCTAssertTrue(body.content.contains("**done**"))
        guard case .text(let muted) = spec.items[2].body else { return XCTFail("A text was expected") }
        XCTAssertEqual(muted.size, .muted)
    }

    func testRow() throws {
        let spec = try decode(fixture: "row")
        guard case .row(let row) = spec.items[0].body else { return XCTFail("A row was expected") }
        XCTAssertTrue(row.wrap)
        XCTAssertEqual(row.items.count, 2)
        guard case .badge(let first) = row.items[0].body, case .badge(let second) = row.items[1].body else {
            return XCTFail("Two badges were expected")
        }
        XCTAssertEqual(first.label, "stable")
        XCTAssertEqual(first.tone, .success)
        XCTAssertEqual(second.tone, .accent)
    }

    func testCol() throws {
        let spec = try decode(fixture: "col")
        guard case .row(let row) = spec.items[0].body, row.items.count == 2 else { return XCTFail("A row of two columns was expected") }
        guard case .col(let left) = row.items[0].body, case .col(let right) = row.items[1].body else { return XCTFail("Two columns were expected") }
        XCTAssertEqual(left.width, 40)
        XCTAssertEqual(left.gap, 6)
        XCTAssertNil(right.width)
    }

    func testGrid() throws {
        let spec = try decode(fixture: "grid")
        guard case .grid(let grid) = spec.items[0].body else { return XCTFail("A grid was expected") }
        XCTAssertEqual(grid.cols, 3)
        XCTAssertEqual(grid.items.count, 2)
        XCTAssertEqual(grid.items[0].span, 2)
        XCTAssertNil(grid.items[1].span)
        guard case .card(let wide) = grid.items[0].body else { return XCTFail("A card was expected") }
        XCTAssertEqual(wide.title, "Wide")
    }

    func testCard() throws {
        let spec = try decode(fixture: "card")
        guard case .card(let card) = spec.items[0].body else { return XCTFail("A card was expected") }
        XCTAssertEqual(card.tone, .warning)
        XCTAssertEqual(card.eyebrow, "Before you deploy")
        XCTAssertEqual(card.title, "Three risks")
        guard case .list(let list) = card.items[0].body else { return XCTFail("A list was expected") }
        XCTAssertEqual(list.items.count, 3)
        guard case .text(let first) = list.items[0] else { return XCTFail("A plain point was expected") }
        XCTAssertEqual(first, "The migration locks the table")
    }

    func testStat() throws {
        let spec = try decode(fixture: "stat")
        guard case .grid(let grid) = spec.items[0].body else { return XCTFail("A grid was expected") }
        guard case .stat(let requests) = grid.items[0].body, case .stat(let errors) = grid.items[1].body else {
            return XCTFail("Two stats were expected")
        }
        XCTAssertEqual(requests.label, "Requests")
        XCTAssertEqual(requests.value, "1.2M")
        XCTAssertEqual(requests.delta, "+12.4%")
        XCTAssertEqual(requests.spark?.count, 6)
        XCTAssertFalse(requests.hero)
        XCTAssertFalse(requests.falling)
        XCTAssertNil(errors.spark)
        XCTAssertTrue(errors.falling)
    }

    func testList() throws {
        let spec = try decode(fixture: "list")
        guard case .list(let list) = spec.items[0].body else { return XCTFail("A list was expected") }
        XCTAssertEqual(list.items.count, 2)
        guard case .entry(let title, let desc) = list.items[0] else { return XCTFail("A titled point was expected") }
        XCTAssertEqual(title, "Backups")
        XCTAssertEqual(desc, "Every night at 02:00")
        guard case .text(let plain) = list.items[1] else { return XCTFail("A plain point was expected") }
        XCTAssertEqual(plain, "Logs kept for 30 days")
    }

    func testTable() throws {
        let spec = try decode(fixture: "table")
        XCTAssertEqual(spec.items.count, 2)
        // The input is a form control the app does not draw yet: it is named, not swallowed.
        guard case .unsupported(let type) = spec.items[0].body else { return XCTFail("An unsupported placeholder was expected") }
        XCTAssertEqual(type, "input")
        guard case .table(let table) = spec.items[1].body else { return XCTFail("A table was expected") }
        XCTAssertEqual(table.columns, ["Service", "P95 (ms)", "Change", "Load", "State"])
        XCTAssertEqual(table.types, [.text, .num, .delta, .bar, .badge])
        XCTAssertEqual(table.rows.count, 3)
        XCTAssertEqual(table.rows[0], [.text("Gateway"), .number(128), .text("-4.1%"), .number(40), .text("ok")])
        XCTAssertTrue(table.total)
        XCTAssertEqual(table.numericColumns, [false, true, true, true, false])
        XCTAssertEqual(table.totals[1], 568.0)
        XCTAssertEqual(try XCTUnwrap(table.totals[3]), 199)
        XCTAssertNil(table.totals[0])
        XCTAssertNil(table.details[0])
        XCTAssertEqual(table.details[1]?.count, 1)
        guard case .keyValue(let owner)? = table.details[1]?.first?.body else { return XCTFail("A key-value detail was expected") }
        XCTAssertEqual(owner.pairs.first?.key, "Owner")
        guard case .text(let note)? = table.details[2]?.first?.body else { return XCTFail("A text detail was expected") }
        XCTAssertEqual(note.content, "Slow since the index was rebuilt.")
    }

    func testCallout() throws {
        let spec = try decode(fixture: "callout")
        guard case .callout(let callout) = spec.items[0].body else { return XCTFail("A callout was expected") }
        XCTAssertEqual(callout.tone, .success)
        XCTAssertEqual(callout.title, "Safe to merge")
        XCTAssertEqual(callout.content, "All 412 tests pass.")
    }

    func testBadge() throws {
        let spec = try decode(fixture: "badge")
        guard case .badge(let badge) = spec.items[0].body else { return XCTFail("A badge was expected") }
        XCTAssertEqual(badge.label, "Passing")
        XCTAssertEqual(badge.tone, .success)
        XCTAssertEqual(badge.icon, "✓")
    }

    func testKeyValue() throws {
        let spec = try decode(fixture: "keyvalue")
        guard case .keyValue(let keyValue) = spec.items[0].body else { return XCTFail("A key-value was expected") }
        XCTAssertEqual(keyValue.pairs.map(\.key), ["Region", "Version"])
        XCTAssertEqual(keyValue.pairs.map(\.value), ["ap-southeast-1", "2.4.1"])
    }

    func testGallery() throws {
        let spec = try decode(fixture: "gallery")
        XCTAssertEqual(spec.title, "Every component of the first set")
        XCTAssertEqual(spec.gap, 12)
        let bodies = spec.items.map { node -> String in
            switch node.body {
            case .text: "text"
            case .row: "row"
            case .col: "col"
            case .grid: "grid"
            case .card: "card"
            case .stat: "stat"
            case .list: "list"
            case .table: "table"
            case .callout: "callout"
            case .badge: "badge"
            case .keyValue: "keyvalue"
            case .unsupported(let type): "unsupported:\(type)"
            }
        }
        XCTAssertEqual(bodies, ["text", "text", "row", "col", "grid", "card", "table", "callout", "keyvalue"])
    }
}
