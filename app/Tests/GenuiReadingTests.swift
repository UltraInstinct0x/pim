import XCTest
@testable import Roam

/// Reading a fence and its block: what is a block, what is still being written, what cannot be read, and the aliases
/// and limits that keep model-written JSON drawable.
final class GenuiFenceTests: GenuiTestCase {
    func testLanguage() {
        for language in ["dsh-ui", "DSH-UI", " dsh-ui ", "dsh-ui>", "dsh-ui`", "dsh-ui."] {
            XCTAssertTrue(GenuiFence.isGenui(language: language), language)
        }
        for language in ["", "json", "dsh-ui-extra", "dsh-ui2", "svg", "text"] {
            XCTAssertFalse(GenuiFence.isGenui(language: language), language)
        }
    }

    func testCompleteBlockIsASpec() throws {
        let spec = try decode(#"{"items":[{"type":"text","content":"Hi"}]}"#)
        XCTAssertEqual(spec.items.count, 1)
    }

    func testStillWritingStaysQuietCode() {
        // An answer being written ends inside the JSON: no diagnostic while it is still coming.
        XCTAssertEqual(GenuiFence.parse(#"{"items":[{"type":"text","content":"Hi"#), .writing)
        XCTAssertEqual(GenuiFence.parse(#"{"items":[{"type":"text","content":"Hi"}]"#), .writing)
        XCTAssertEqual(GenuiFence.parse("[{\"type\":\"text\""), .writing)
    }

    func testEmptyBody() {
        XCTAssertEqual(GenuiFence.parse(""), .empty)
        XCTAssertEqual(GenuiFence.parse("  \n\t "), .empty)
    }

    func testUnreadableBodiesSayWhy() {
        for body in ["{]", "[}", "not json at all", "{\"items\": \"nope\"}", "{}", "42", "\"just a string\""] {
            guard case .invalid(let reason) = GenuiFence.parse(body) else {
                XCTFail("Expected an invalid block for \(body)")
                continue
            }
            XCTAssertFalse(reason.isEmpty)
        }
    }

    func testRootArrayIsAnItemsEnvelope() throws {
        let spec = try decode(#"[{"type":"text","content":"Root list"}]"#)
        XCTAssertEqual(spec.items.count, 1)
    }

    func testBareComponentRoot() throws {
        // One component as the whole root: a kind with a title of its own keeps it; one without passes it to the block.
        let callout = try decode(#"{"type":"callout","title":"T","content":"C"}"#)
        XCTAssertNil(callout.title)
        guard case .callout(let first) = callout.items[0].body else { return XCTFail("A callout was expected") }
        XCTAssertEqual(first.title, "T")
        let text = try decode(#"{"type":"text","content":"Hi","title":"Heads"}"#)
        XCTAssertEqual(text.title, "Heads")
    }

    func testDoubleEncodedBlock() throws {
        let inner = #"{"items":[{"type":"text","content":"Hi"}]}"#
        let escaped = String(data: try JSONEncoder().encode(inner), encoding: .utf8)!
        let spec = try decode(escaped)
        XCTAssertEqual(spec.items.count, 1)
    }

    func testMarkdownRoutesDshUiFencesToGenui() {
        let blocks = Block.parse("Hello\n\n```dsh-ui\n{\"items\":[]}\n```\n\n```swift\nlet x = 1\n```\n\n```dsh-ui>\n{\"items\":[]}\n```")
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[0], .text("Hello"))
        XCTAssertEqual(blocks[1], .genui("{\"items\":[]}"))
        XCTAssertEqual(blocks[2], .code("let x = 1"))
        XCTAssertEqual(blocks[3], .genui("{\"items\":[]}"))
    }

    func testMarkdownKeepsAnOpenFenceAsGenui() {
        let blocks = Block.parse("```dsh-ui\n{\"items\":[{\"type\":\"text\",")
        XCTAssertEqual(blocks, [.genui("{\"items\":[{\"type\":\"text\",")])
    }
}

/// The aliases, drops and limits of `normalize.ts` and `guard.ts`, as the app reads them.
final class GenuiRepairTests: GenuiTestCase {
    func testFieldAliases() throws {
        let spec = try decode("""
        {"items":[
          {"type":"text","text":"Aliased"},
          {"type":"badge","value":"v1"},
          {"type":"callout","body":"Body","tone":"danger"},
          {"type":"callout","desc":"Desc","tone":"warn"},
          {"type":"grid","columns":4,"items":[{"type":"text","content":"x"}]},
          {"type":"keyvalue","items":[{"label":"K","value":"V"}]},
          {"type":"table","headers":["A","B"],"data":[["x",1]]},
          {"type":"card","label":"Label","content":[{"type":"text","content":"inside"}]},
          {"type":"list","items":[{"label":"L","description":"D"}]}
        ]}
        """)
        guard case .text(let text) = spec.items[0].body else { return XCTFail("text") }
        XCTAssertEqual(text.content, "Aliased")
        guard case .badge(let badge) = spec.items[1].body else { return XCTFail("badge") }
        XCTAssertEqual(badge.label, "v1")
        guard case .callout(let danger) = spec.items[2].body, case .callout(let warn) = spec.items[3].body else { return XCTFail("callouts") }
        XCTAssertEqual(danger.tone, .error)
        XCTAssertEqual(danger.content, "Body")
        XCTAssertEqual(warn.tone, .warning)
        XCTAssertEqual(warn.content, "Desc")
        guard case .grid(let grid) = spec.items[4].body else { return XCTFail("grid") }
        XCTAssertEqual(grid.cols, 4)
        guard case .keyValue(let keyValue) = spec.items[5].body else { return XCTFail("keyvalue") }
        XCTAssertEqual(keyValue.pairs.map(\.key), ["K"])
        XCTAssertEqual(keyValue.pairs.map(\.value), ["V"])
        guard case .table(let table) = spec.items[6].body else { return XCTFail("table") }
        XCTAssertEqual(table.columns, ["A", "B"])
        XCTAssertEqual(table.rows, [[.text("x"), .number(1)]])
        guard case .card(let card) = spec.items[7].body else { return XCTFail("card") }
        XCTAssertEqual(card.title, "Label")
        XCTAssertEqual(card.items.count, 1)
        guard case .list(let list) = spec.items[8].body else { return XCTFail("list") }
        guard case .entry(let title, let desc) = list.items[0] else { return XCTFail("entry") }
        XCTAssertEqual(title, "L")
        XCTAssertEqual(desc, "D")
    }

    func testTableFromRecordsAndHeaders() throws {
        let records = try decode("""
        {"items":[{"type":"table","columns":[{"key":"name","label":"Name"},{"key":"count","label":"Count"}],"rows":[{"name":"a","count":1},{"name":"b","count":2}]}]}
        """)
        guard case .table(let table) = records.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(table.columns, ["Name", "Count"])
        XCTAssertEqual(table.rows, [[.text("a"), .number(1)], [.text("b"), .number(2)]])

        // No columns named: the first row is the header.
        let derived = try decode(#"{"items":[{"type":"table","rows":[["Name","Count"],["a",1]]}]}"#)
        guard case .table(let headed) = derived.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(headed.columns, ["Name", "Count"])
        XCTAssertEqual(headed.rows, [[.text("a"), .number(1)]])
    }

    func testTableTypesAndGroupsAndDetails() throws {
        let spec = try decode("""
        {"items":[{"type":"table","columns":["Group","Value"],"types":["group","num"],
          "rows":[["North",""],["a",1],["b",2],["South",""],["c",3]],
          "details":[null,null,[{"type":"text","content":"why"}],null,null]}]}
        """)
        guard case .table(let table) = spec.items[0].body else { return XCTFail("table") }
        XCTAssertTrue(table.isGroupRow(table.rows[0]))
        XCTAssertFalse(table.isGroupRow(table.rows[1]))
        // Group headers are not part of the sums.
        XCTAssertEqual(table.totals[1], 6)
        XCTAssertNotNil(table.details[2])
        XCTAssertNil(table.details[1])
        XCTAssertNil(table.details[3])

        let unknownTypes = try decode(#"{"items":[{"type":"table","columns":["A","B"],"types":["num","mystery"],"rows":[["x",1]]}]}"#)
        guard case .table(let fallback) = unknownTypes.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(fallback.types, [.num, .text])
    }

    func testInferredTypes() throws {
        let spec = try decode("""
        {"items":[
          {"columns":["A"],"rows":[["x"]]},
          {"pairs":[{"key":"k","value":"v"}]}
        ]}
        """)
        guard case .table = spec.items[0].body else { return XCTFail("table") }
        guard case .keyValue = spec.items[1].body else { return XCTFail("keyvalue") }
    }

    func testStatGroupBecomesARow() throws {
        let spec = try decode(#"{"items":[{"type":"stat","items":[{"label":"A","value":"1","delta":"+1"},{"label":"B","value":"2"}]}]}"#)
        let first = try XCTUnwrap(spec.items.first)
        guard case .row(let row) = first.body else { return XCTFail("A row of stats was expected") }
        XCTAssertEqual(row.items.count, 2)
        guard case .stat(let first) = row.items[0].body else { return XCTFail("stat") }
        XCTAssertEqual(first.label, "A")
        XCTAssertEqual(first.delta, "+1")
    }

    func testUnknownTypesAreNamedInPlace() throws {
        let spec = try decode(#"{"items":[{"type":"chart","kind":"bars","data":[]},{"type":"text","content":"Still here"}]}"#)
        XCTAssertEqual(spec.items.count, 2)
        guard case .unsupported(let type) = spec.items[0].body else { return XCTFail("placeholder") }
        XCTAssertEqual(type, "chart")
        guard case .text = spec.items[1].body else { return XCTFail("text") }
    }

    func testEmptyContainersAreKept() throws {
        // The plugin's repair keeps empty containers and validation accepts them (row items:[], table columns:["a"]
        // rows:[], keyvalue pairs:[]); only their missing required fields drop a component.
        let spec = try decode("""
        {"items":[
          {"type":"row","items":[]},
          {"type":"grid","cols":2,"items":[]},
          {"type":"list","items":[]},
          {"type":"table","columns":["a"],"rows":[]},
          {"type":"keyvalue","pairs":[]},
          {"type":"card","title":"Only a title","items":[]},
          {"type":"col","items":[]},
          {"type":"text","content":"Kept"}
        ]}
        """)
        XCTAssertEqual(spec.items.count, 8)
        guard case .row(let row) = spec.items[0].body, row.items.isEmpty else { return XCTFail("row") }
        guard case .grid(let grid) = spec.items[1].body, grid.items.isEmpty else { return XCTFail("grid") }
        guard case .list(let list) = spec.items[2].body, list.items.isEmpty else { return XCTFail("list") }
        guard case .table(let table) = spec.items[3].body else { return XCTFail("table") }
        XCTAssertEqual(table.columns, ["a"])
        XCTAssertTrue(table.rows.isEmpty)
        guard case .keyValue(let keyValue) = spec.items[4].body, keyValue.pairs.isEmpty else { return XCTFail("keyvalue") }
        guard case .card(let card) = spec.items[5].body else { return XCTFail("card") }
        XCTAssertEqual(card.title, "Only a title")
        XCTAssertTrue(card.items.isEmpty)
        guard case .col(let col) = spec.items[6].body, col.items.isEmpty else { return XCTFail("col") }
        guard case .text = spec.items[7].body else { return XCTFail("text") }
    }

    func testBlockWithNoDrawableComponentIsInvalid() {
        // Every declared component dropped: the web shows the code with a diagnostic, not a blank drawing.
        for raw in [
            #"{"items":[{"type":"text"}]}"#,
            #"{"items":[{"type":"badge"},{"type":"callout"}]}"#,
            #"{"items":[42]}"#,
        ] {
            guard case .invalid(let reason) = GenuiFence.parse(raw) else {
                XCTFail("Expected an invalid block for \(raw)")
                continue
            }
            XCTAssertFalse(reason.isEmpty)
        }
        // A genuinely empty items list is valid (the web renders nothing).
        guard case .spec(let spec) = GenuiFence.parse(#"{"items":[]}"#) else { return XCTFail("empty spec") }
        XCTAssertTrue(spec.items.isEmpty)
    }

    func testNodesMissingWhatTheirTypeNeedsAreDropped() throws {
        let spec = try decode("""
        {"items":[
          {"type":"text"},
          {"type":"callout"},
          {"type":"stat","label":"No value"},
          {"type":"badge"},
          {"type":"keyvalue","pairs":[{"key":"no value"}]},
          {"type":"text","content":"Survivor"}
        ]}
        """)
        XCTAssertEqual(spec.items.count, 1)
        guard case .text(let text) = spec.items[0].body else { return XCTFail("text") }
        XCTAssertEqual(text.content, "Survivor")
    }

    func testSparkRules() throws {
        let spec = try decode("""
        {"items":[
          {"type":"stat","label":"One","value":"1","spark":[1]},
          {"type":"stat","label":"Bad","value":"2","spark":[1,"x"]},
          {"type":"stat","label":"Long","value":"3","spark":[\(Array(repeating: "1", count: 70).joined(separator: ","))]}
        ]}
        """)
        guard case .stat(let one) = spec.items[0].body, case .stat(let bad) = spec.items[1].body, case .stat(let long) = spec.items[2].body else {
            return XCTFail("Three stats were expected")
        }
        XCTAssertNil(one.spark)
        XCTAssertNil(bad.spark)
        XCTAssertEqual(long.spark?.count, 60)
    }

    func testNodeBudget() throws {
        let nodes = Array(repeating: #"{"type":"text","content":"x"}"#, count: 250).joined(separator: ",")
        let spec = try decode("{\"items\":[\(nodes)]}")
        XCTAssertEqual(spec.items.count, 200)
    }

    func testDepthLimit() throws {
        func nested(_ levels: Int) -> String {
            var inner = #"{"type":"text","content":"deep"}"#
            for _ in 0..<levels { inner = "{\"type\":\"col\",\"items\":[\(inner)]}" }
            return "{\"items\":[\(inner)]}"
        }
        // Eight levels of containers around a node is the deepest the renderer goes: the ninth container is kept
        // (empty containers stay, as the plugin repairs them) and only the node past the depth drops.
        let over = try decode(nested(9))
        XCTAssertEqual(over.items.count, 1)
        var current: GenuiNode? = over.items.first
        for _ in 0..<9 {
            guard case .col(let col)? = current?.body else { return XCTFail("A chain of empty columns was expected") }
            current = col.items.first
        }
        XCTAssertNil(current)
        let under = try decode(nested(7))
        XCTAssertEqual(under.items.count, 1)
        guard case .col(let outer) = under.items[0].body else { return XCTFail("col") }
        XCTAssertEqual(outer.items.count, 1)
    }

    func testStringAndNumberLimits() throws {
        let long = String(repeating: "a", count: 3000)
        let spec = try decode("""
        {"items":[
          {"type":"text","content":"\(long)"},
          {"type":"grid","cols":99,"items":[{"type":"text","content":"x","span":99}]},
          {"type":"grid","cols":0,"items":[{"type":"text","content":"y","span":"2"}]},
          {"type":"table","columns":[\(Array(repeating: "\"c\"", count: 15).joined(separator: ","))],"rows":[\(Array(repeating: "[\"v\"]", count: 60).joined(separator: ","))]},
          {"type":"list","items":[\(Array(repeating: "\"item\"", count: 60).joined(separator: ","))]},
          {"type":"keyvalue","pairs":[\(Array(repeating: "{\"key\":\"k\",\"value\":\"v\"}", count: 30).joined(separator: ","))]}
        ]}
        """)
        guard case .text(let text) = spec.items[0].body else { return XCTFail("text") }
        XCTAssertEqual(text.content.count, 2000)
        guard case .grid(let wide) = spec.items[1].body else { return XCTFail("grid") }
        XCTAssertEqual(wide.cols, 12)
        XCTAssertEqual(wide.items[0].span, 12)
        guard case .grid(let narrow) = spec.items[2].body else { return XCTFail("grid") }
        XCTAssertEqual(narrow.cols, 1)
        XCTAssertNil(narrow.items[0].span)
        guard case .table(let table) = spec.items[3].body else { return XCTFail("table") }
        XCTAssertEqual(table.columns.count, 12)
        XCTAssertEqual(table.rows.count, 50)
        guard case .list(let list) = spec.items[4].body else { return XCTFail("list") }
        XCTAssertEqual(list.items.count, 50)
        guard case .keyValue(let keyValue) = spec.items[5].body else { return XCTFail("keyvalue") }
        XCTAssertEqual(keyValue.pairs.count, 24)
    }

    func testKeyOnlyColumnsAndObjectRowsKeepPositions() throws {
        let spec = try decode("""
        {"items":[{"type":"table",
          "columns":[{"key":"name"},{"key":"count"},{"title":"Note","dataIndex":"memo"}],
          "rows":[{"name":"a","count":1},{"name":"b","count":2,"memo":"hi"}]}]}
        """)
        guard case .table(let table) = spec.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(table.columns, ["name", "count", "Note"])
        XCTAssertEqual(table.rows[0], [.text("a"), .number(1), .text("")])
        XCTAssertEqual(table.rows[1], [.text("b"), .number(2), .text("hi")])

        // A column object with no naming field is its JSON, as columnHeaderText falls back to JSON.stringify.
        let json = try decode(#"{"items":[{"type":"table","columns":[{"foo":"bar"}],"rows":[["x"]]}]}"#)
        guard case .table(let fallback) = json.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(fallback.columns, [#"{"foo":"bar"}"#])
    }

    func testNullAndComputedCellsDoNotShiftColumns() throws {
        let spec = try decode("""
        {"computed":[{"id":"total","expr":"1+2"}],
         "items":[{"type":"table",
          "columns":[{"key":"a"},{"key":"b"},{"key":"c"},{"key":"d"}],
          "rows":[{"a":"x","b":null,"c":{"$computed":"total"},"d":1},
                  [null,"y",{"$computed":"total"}]]}]}
        """)
        guard case .table(let table) = spec.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows[0], [.text("x"), .text(""), .computed("total"), .number(1)])
        XCTAssertEqual(table.rows[1], [.text(""), .text("y"), .computed("total")])
        // An undeclared object cell is its JSON text, in its own column.
        let other = try decode(#"{"items":[{"type":"table","columns":["a","b"],"rows":[["x",{"k":1}]]}]}"#)
        guard case .table(let raw) = other.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(raw.rows[0], [.text("x"), .text(#"{"k":1}"#)])
    }

    func testColumnsEmptyDerivesFromFirstRow() throws {
        let spec = try decode(#"{"items":[{"type":"table","columns":[],"rows":[["Name","Count"],["a",1],["b",2]]}]}"#)
        guard case .table(let table) = spec.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(table.columns, ["Name", "Count"])
        XCTAssertEqual(table.rows, [[.text("a"), .number(1)], [.text("b"), .number(2)]])

        let onlyHeader = try decode(#"{"items":[{"type":"table","columns":[],"rows":[["A","B"]]}]}"#)
        guard case .table(let headed) = onlyHeader.items[0].body else { return XCTFail("table") }
        XCTAssertEqual(headed.columns, ["A", "B"])
        XCTAssertTrue(headed.rows.isEmpty)
    }

    func testTotalsMatchWebRules() throws {
        let numericFirst = try decode("""
        {"items":[{"type":"table","columns":[{"key":"n"},{"key":"v"}],"rows":[{"n":10,"v":1200},{"n":20,"v":3000}],"total":true}]}
        """)
        guard case .table(let table) = numericFirst.items[0].body else { return XCTFail("table") }
        XCTAssertTrue(table.hasTotals)
        XCTAssertEqual(table.totals[0], 30)
        XCTAssertEqual(table.totals[1], 4200)
        XCTAssertEqual(GenuiTable.formatTotal(4200), "4,200")
        XCTAssertEqual(GenuiTable.formatTotal(1.234), "1.23")

        // A text-only table with total:true draws no footer, as the web's hasTotals check does.
        let textOnly = try decode(#"{"items":[{"type":"table","columns":["A","B"],"rows":[["x","y"]],"total":true}]}"#)
        guard case .table(let noTotals) = textOnly.items[0].body else { return XCTFail("table") }
        XCTAssertFalse(noTotals.hasTotals)
    }

    func testStatGroupSkipsOnlyBadMetrics() throws {
        let spec = try decode("""
        {"items":[{"type":"stat","items":[{"label":"A","value":"1","delta":"+1"},{"label":"B"},{"foo":"bar"}]}]}
        """)
        guard case .row(let row) = spec.items[0].body else { return XCTFail("row") }
        XCTAssertEqual(row.items.count, 1)
        guard case .stat(let stat) = row.items[0].body else { return XCTFail("stat") }
        XCTAssertEqual(stat.label, "A")
        XCTAssertEqual(stat.delta, "+1")
    }

    func testListAliasesAndSingleCellItem() throws {
        let spec = try decode("""
        {"items":[{"type":"list","items":[
          ["X"],
          {"label":"L","text":"T"},
          {"text":"Only text"},
          {"body":"Only body"},
          {"title":"T","content":"C"},
          {"label":"N","name":"M","description":"D"}
        ]}]}
        """)
        guard case .list(let list) = spec.items[0].body else { return XCTFail("list") }
        XCTAssertEqual(list.items.count, 6)
        XCTAssertEqual(list.items[0], .text("X"))
        guard case .entry(let t1, let d1) = list.items[1] else { return XCTFail("entry") }
        XCTAssertEqual(t1, "L")
        XCTAssertEqual(d1, "T")
        guard case .entry(let t2, let d2) = list.items[2] else { return XCTFail("entry") }
        XCTAssertEqual(t2, "Only text")
        XCTAssertNil(d2)
        guard case .entry(let t3, let d3) = list.items[3] else { return XCTFail("entry") }
        XCTAssertEqual(t3, "Only body")
        XCTAssertNil(d3)
        guard case .entry(let t4, let d4) = list.items[4] else { return XCTFail("entry") }
        XCTAssertEqual(t4, "T")
        XCTAssertEqual(d4, "C")
        guard case .entry(let t5, let d5) = list.items[5] else { return XCTFail("entry") }
        XCTAssertEqual(t5, "N")
        XCTAssertEqual(d5, "D")
    }

    func testSparkReadsBooleansAndEmptyStringsAsNumbers() throws {
        let spec = try decode(#"{"items":[{"type":"stat","label":"S","value":"1","spark":[true,false,"",2]}]}"#)
        guard case .stat(let stat) = spec.items[0].body else { return XCTFail("stat") }
        XCTAssertEqual(stat.spark, [1, 0, 0, 2])
    }

    func testMixedWhenValueKeepsValidEntries() throws {
        let spec = try decode("""
        {"items":[
          {"type":"text","content":"a","when":{"field":"x","op":"in","value":["a",true,{"x":1},2,""]}},
          {"type":"text","content":"b","when":{"field":"x","op":"in","value":[true,false]}}
        ]}
        """)
        XCTAssertEqual(spec.items[0].when?.value, .array([.string("a"), .number(2)]))
        XCTAssertNil(spec.items[1].when?.value)
    }

    func testKeyValueRejectsNonStringValues() {
        // The plugin normalizes [key, value] pairs, then validation fails a non-string value; the node drops and a
        // block with nothing else left is shown as code.
        XCTAssertEqual(GenuiFence.parse(#"{"items":[{"type":"keyvalue","pairs":[["A",2]]}]}"#), .invalid("This block has no components the app can draw, so it is shown as code."))
        let mixed = try? decode(#"{"items":[{"type":"keyvalue","pairs":[{"key":"A","value":"1"},{"key":"B","value":2}]},{"type":"text","content":"kept"}]}"#)
        XCTAssertEqual(mixed?.items.count, 1)
        guard case .text? = mixed?.items.first?.body else { return XCTFail("text") }
        // All-array pairs are normalized to records: string values work.
        let arrayPairs = try? decode(#"{"items":[{"type":"keyvalue","pairs":[["A","2"]]}]}"#)
        guard case .keyValue(let kv)? = arrayPairs?.items.first?.body else { return XCTFail("keyvalue") }
        XCTAssertEqual(kv.pairs.map(\.key), ["A"])
        XCTAssertEqual(kv.pairs.map(\.value), ["2"])
        // Mixed array and object pairs are not all arrays, so they are invalid records too.
        guard case .invalid = GenuiFence.parse(#"{"items":[{"type":"keyvalue","pairs":[["A","1"],{"key":"B","value":"2"}]}]}"#) else {
            return XCTFail("Expected mixed pair forms to be invalid")
        }
    }

    func testColorParserMatchesDecoder() throws {
        for raw in ["rgb(10, 20, 30)", "rgba(10,20,30,0.5)", "hsl(120, 100%, 50%)", "#abcd", "#11223344"] {
            XCTAssertNotNil(GenuiColor.parse(raw), raw)
        }
        for raw in ["rgb(10,20)", "hsl(1,2)", "#12", "red", "var(--dsw-x)"] {
            XCTAssertNil(GenuiColor.parse(raw), raw)
        }
        let spec = try decode(#"{"items":[{"type":"card","accent":"rgb(10, 20, 30)","items":[{"type":"text","content":"x"}]}]}"#)
        guard case .card(let card) = spec.items[0].body else { return XCTFail("card") }
        XCTAssertEqual(card.accent, "rgb(10, 20, 30)")
        // An accent the parser rejects is dropped by the decoder too (no silent mismatch).
        let bad = try decode(#"{"items":[{"type":"card","accent":"var(--dsw-x)","items":[{"type":"text","content":"x"}]}]}"#)
        guard case .card(let dropped) = bad.items[0].body else { return XCTFail("card") }
        XCTAssertNil(dropped.accent)
    }

    func testFenceRepairsPluginShapes() throws {
        // Trailing comma, invalid escape, unescaped quotes, CJK structural punctuation.
        let trailing = try decode(#"{"items":[{"type":"text","content":"Hi"},]}"#)
        XCTAssertEqual(trailing.items.count, 1)
        let path = #"{"items":[{"type":"text","content":"C:\项目"}]}"#
        let windows = try decode(path)
        guard case .text(let text) = windows.items[0].body else { return XCTFail("text") }
        XCTAssertEqual(text.content, #"C:\项目"#)
        let quoted = try decode("{\"items\":[{\"type\":\"text\",\"content\":\"say \"hi\" now\"}]}")
        guard case .text(let said) = quoted.items[0].body else { return XCTFail("text") }
        XCTAssertEqual(said.content, "say \"hi\" now")
        let cjk = try decode("{\"items\"： [{\"type\"：\"text\"，\"content\"：\"Hi\"}]}")
        XCTAssertEqual(cjk.items.count, 1)

        // Missing closing quote/brackets: only a settled body completes them.
        let truncated = #"{"items":[{"type":"text","content":"Hi"#
        XCTAssertEqual(GenuiFence.parse(truncated), .writing)
        let completed = try decode(truncated, settled: true)
        guard case .text(let partial) = completed.items[0].body else { return XCTFail("text") }
        XCTAssertEqual(partial.content, "Hi")

        // Trailing text after the root: the code stays and says why (the web refuses to hide the tail too).
        guard case .invalid(let trailingReason) = GenuiFence.parse(#"{"items":[{"type":"text","content":"Hi"}]}</p>"#, settled: true) else {
            return XCTFail("Expected trailing content to be invalid")
        }
        XCTAssertTrue(trailingReason.contains("after its JSON"))
    }

    func testOversizedFenceIsRefusedBeforeDecoding() {
        let huge = "{\"items\":[" + Array(repeating: #"{"type":"text","content":"x"}"#, count: 20_000).joined(separator: ",") + "]}"
        let started = Date()
        guard case .invalid(let reason) = GenuiFence.parse(huge) else { return XCTFail("Expected oversized block to be invalid") }
        XCTAssertTrue(reason.contains("too large"))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0)
    }
}

/// `when` and `enableWhen`, as `conditions.ts` reads them.
final class GenuiConditionTests: XCTestCase {
    private let state: [String: GenuiValue] = [
        "entity": .string("公司"),
        "count": .number(5),
        "tags": .array([.string("a"), .string("b")]),
        "on": .bool(true),
        "blank": .string("  "),
        "none": .array([]),
    ]

    private func holds(_ field: String, _ op: GenuiWhen.Op, _ value: GenuiValue? = nil) -> Bool {
        GenuiWhen(field: field, op: op, value: value).holds(in: state)
    }

    func testNoStateKeepsNodesVisible() {
        XCTAssertTrue(GenuiWhen(field: "entity", op: .eq, value: .string("nothing")).holds(in: nil))
    }

    func testEquality() {
        XCTAssertTrue(holds("entity", .eq, .string("公司")))
        XCTAssertFalse(holds("entity", .eq, .string("个人")))
        XCTAssertFalse(holds("missing", .eq, .string("x")))
        XCTAssertTrue(holds("entity", .neq, .string("个人")))
        // A field nothing set is not "not equal": it has no answer at all.
        XCTAssertFalse(holds("missing", .neq, .string("x")))
    }

    func testMembership() {
        XCTAssertTrue(holds("entity", .`in`, .array([.string("公司"), .string("x")])))
        XCTAssertFalse(holds("entity", .`in`, .array([.string("个人")])))
        XCTAssertTrue(holds("tags", .`in`, .array([.string("b")])))
        XCTAssertTrue(holds("entity", .notIn, .array([.string("个人")])))
        XCTAssertFalse(holds("entity", .notIn, .array([.string("公司")])))
        // `in` needs a list; a scalar target is no condition.
        XCTAssertFalse(holds("entity", .`in`, .string("公司")))
    }

    func testOrder() {
        XCTAssertTrue(holds("count", .gt, .number(4)))
        XCTAssertFalse(holds("count", .gt, .number(5)))
        XCTAssertTrue(holds("count", .gte, .number(5)))
        XCTAssertTrue(holds("count", .lt, .number(6)))
        XCTAssertTrue(holds("count", .lte, .number(5)))
        XCTAssertFalse(holds("entity", .gt, .number(1)))
    }

    func testBlankAndChecked() {
        XCTAssertTrue(holds("blank", .empty))
        XCTAssertTrue(holds("none", .empty))
        XCTAssertTrue(holds("missing", .empty))
        XCTAssertFalse(holds("entity", .empty))
        XCTAssertTrue(holds("entity", .notEmpty))
        XCTAssertFalse(holds("blank", .notEmpty))
        XCTAssertTrue(holds("on", .checked))
        XCTAssertTrue(holds("tags", .checked))
        XCTAssertFalse(holds("none", .checked))
        XCTAssertFalse(holds("blank", .checked))
        XCTAssertTrue(holds("missing", .checked, .bool(false)))
        XCTAssertFalse(holds("missing", .checked))
    }

    func testConditionsDecodeFromNodes() throws {
        let spec = try GenuiTestSupport.spec("""
        {"items":[
          {"type":"text","content":"shown later","when":{"field":"entity","op":"in","value":["a","b"]}},
          {"type":"text","content":"broken condition","when":{"field":"entity"}},
          {"type":"text","content":"waits","enableWhen":{"field":"count","op":"gt","value":3},"disabledReason":"Count first"}
        ]}
        """)
        XCTAssertNotNil(spec.items[0].when)
        XCTAssertNil(spec.items[1].when)
        XCTAssertNotNil(spec.items[2].enableWhen)
        XCTAssertEqual(spec.items[2].disabledReason, "Count first")
        XCTAssertEqual(spec.items[0].when?.op, .`in`)
        XCTAssertEqual(spec.items[0].when?.value, .array([.string("a"), .string("b")]))
    }
}

/// Reading a full block without a test case instance, for the condition tests.
enum GenuiTestSupport {
    static func spec(_ raw: String) throws -> GenuiSpec {
        guard case .spec(let spec) = GenuiFence.parse(raw) else {
            throw GenuiFailure(message: "Not a spec: \(GenuiFence.parse(raw))")
        }
        return spec
    }
}
