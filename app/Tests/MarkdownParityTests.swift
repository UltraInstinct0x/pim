import SwiftUI
import XCTest
@testable import Roam

/// The block parser and inline styling against elanor-markdown's own readings (CommonMark, GitHub tables, task lists,
/// details, and the HTML formatting tags Pi Roam's answers draw), and the quoting helpers of the composer and messages.
final class MarkdownParityTests: XCTestCase {
    private func p(_ s: String) -> Block { .paragraph(s) }
    private func q(_ b: [Block]) -> Block { .quote(b) }
    private func item(_ blocks: [Block], task: TaskItem? = nil) -> ListItem { ListItem(task: task, blocks: blocks) }
    private func list(_ items: [ListItem], ordered: Bool = false, start: Int = 1, loose: Bool = false) -> Block {
        .list(ListBlock(ordered: ordered, start: start, loose: loose, items: items))
    }
    private func table(_ aligns: [MarkdownTable.Alignment?], _ rows: [[String]]) -> Block {
        .table(MarkdownTable(alignments: aligns, rows: rows))
    }
    private func code(_ s: String, _ lang: String? = nil, open: Bool = false) -> Block {
        .code(CodeInfo(code: s, language: lang, open: open))
    }
    private func h(_ level: Int, _ s: String) -> Block { .heading(level: level, text: s) }

    private func check(_ source: String, _ expected: [Block], _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Block.parse(source), expected, name, file: file, line: line)
    }

    func testBlocksMatchElanorProbes() {
// Quotes
check("> line one\n> line two\n>\n> para two", [q([p("line one\nline two"), p("para two")])], "quoteMulti")
check(">quoted", [q([p("quoted")])], "quoteNoSpace")
check(">> inner", [q([q([p("inner")])])], "nestedQuote")
check("> - a\n> - b", [q([list([item([p("a")]), item([p("b")])])])], "quoteList")
check("> [!NOTE]\n> Something", [q([p("[!NOTE]\nSomething")])], "quoteNote")
check("> - [ ] task", [q([list([item([p("task")], task: TaskItem(checked: false, label: "task", line: nil, index: 0))])])], "quoteTask")
check("> lazy\ncontinuation", [q([p("lazy\ncontinuation")])], "lazyQuote")
check("> a\n> > b\n> c", [q([p("a"), q([p("b\nc")])])], "blockquoteNested")
check("> Title\n> ---", [q([h(2, "Title")])], "quoteSetext")
check("> \u{60}\u{60}\u{60}js\n> let x = 1\n> \u{60}\u{60}\u{60}", [q([code("let x = 1", "js")])], "quoteCode")
check("> a\n\n> b", [q([p("a")]), q([p("b")])], "quoteBlankSep")
check(">", [q([])], "quoteEmpty")
check("> a\n===", [q([p("a\n===")])], "setextLazy")
check("> para\n> - item\nlazy", [q([p("para"), list([item([p("item\nlazy")])])])], "quoteLazy2")

// Headings, rules
check("Title\n=====", [h(1, "Title")], "setext")
check("Sub\n---", [h(2, "Sub")], "setext2")
check("a\n\n---\n\nb", [p("a"), .thematicBreak, p("b")], "hr")
check("## Title ##", [h(2, "Title")], "headingClose")
check("## Title ### x", [h(2, "Title ### x")], "headingCloseOnly")
check("### ", [h(3, "")], "headingEmpty")
check("#", [h(1, "")], "headingOne")
check("# Title #", [h(1, "Title")], "headingTrail")
check("#hashtag", [p("#hashtag")], "headingNoSpace")
check("#\tTitle", [h(1, "Title")], "headingTab")
check("a\n---", [h(2, "a")], "setextAfterPara")
check("a\n-", [h(2, "a")], "setextSingleDash")
check("--", [p("--")], "hrDashTwo")
check("* * *", [.thematicBreak], "hrStarList")
check("- - -", [.thematicBreak], "hrSpaces")
check("***", [.thematicBreak], "hrStars")
check("a\n***\nb", [p("a"), .thematicBreak, p("b")], "hrAfterParaStars")

// Code
check("\u{60}\u{60}\u{60}python\nprint(1)\n\u{60}\u{60}\u{60}", [code("print(1)", "python")], "fencedLang")
check("  \u{60}\u{60}\u{60}js\n  code\n    more\n  \u{60}\u{60}\u{60}", [code("code\n  more", "js")], "fenceIndent")
check("\u{60}\u{60}\u{60}js title=x\ncode\n\u{60}\u{60}\u{60}", [code("code", "js")], "fenceInfoExtra")
check("\u{60}\u{60}\u{60}js\nlet a = 1", [code("let a = 1", "js", open: true)], "fenceUnclosed")
check("\u{60}\u{60}\u{60}\u{60}\n\u{60}\u{60}\u{60}\n\u{60}\u{60}\u{60}\u{60}", [code("\u{60}\u{60}\u{60}")], "fenceWithTicksInCode")
check("~~~js\ncode\n~~~", [code("code", "js")], "tilde")
check("~~~\ncode\n~~~", [code("code")], "tildeNoInfo")
check("~~~\n\u{60}\u{60}\u{60}\nx\n~~~", [code("\u{60}\u{60}\u{60}\nx")], "fenceTildeInCode")
check("\u{60}\u{60}\u{60}\nx\n~~~", [code("x\n~~~", nil, open: true)], "fenceBackClosedByTilde")
check("\u{60}\u{60}\u{60}mermaid\ngraph TD\n\u{60}\u{60}\u{60}", [.diagram("graph TD")], "mermaid")
check("\u{60}\u{60}\u{60}mermaid\ngraph TD", [code("graph TD", "mermaid", open: true)], "mermaidOpen")
check("\u{60}\u{60}\u{60}dsh-ui\n{\"items\":[]}\n\u{60}\u{60}\u{60}", [.genui("{\"items\":[]}")], "genui")
check("\u{60}\u{60}\u{60}dsh-ui\n{\"items\":[]}", [.genui("{\"items\":[]}")], "genuiOpen")
check("    let x = 1", [code("let x = 1")], "indented")
check("    a\n\n    b", [code("a\n\nb")], "indentedBlank")
check("para\n\n    code", [p("para"), code("code")], "codeAfterPara")
check("para\n    still para", [p("para\nstill para")], "indentedPara")
check("\tcode", [code("code")], "codeIndentTab")

// Paragraph whitespace
check("  two spaces\n   three\n    four", [p("two spaces\nthree\nfour")], "paraLead")
check("a   \nb  ", [p("a\nb")], "paraTrail")
check("a\n\tb", [p("a\nb")], "paraTab")
check("a\n\n\nb", [p("a"), p("b")], "paraBlankLines")

// Lists
check("- a\n    - b\n        - c", [list([item([p("a"), list([item([p("b"), list([item([p("c")])])])])])])], "listNested")
check("- item one\n  continues here", [list([item([p("item one\ncontinues here")])])], "listCont")
check("- a\n\n  second para", [list([item([p("a"), p("second para")])], loose: true)], "listLoose")
check("- a\n\noutside", [list([item([p("a")])]), p("outside")], "listBlankEnd")
check("- a\n+ b", [list([item([p("a")])]), list([item([p("b")])])], "listTwoLists")
check("3. third\n4. fourth", [list([item([p("third")]), item([p("fourth")])], ordered: true, start: 3)], "ordered")
check("1. a\n1) b", [list([item([p("a")])], ordered: true), list([item([p("b")])], ordered: true)], "listOrderedChange")
check("- [ ] todo\n- [x] done\n- plain", [list([
    item([p("todo")], task: TaskItem(checked: false, label: "todo", line: 0, index: 0)),
    item([p("done")], task: TaskItem(checked: true, label: "done", line: 1, index: 1)),
    item([p("plain")])
])], "task")
check("- [ ]x", [list([item([p("[ ]x")])])], "taskNoSpace")
check("- [ ] parent\n  - [x] child", [list([
    item([p("parent"), list([item([p("child")], task: TaskItem(checked: true, label: "child", line: 1, index: 1))])],
         task: TaskItem(checked: false, label: "parent", line: 0, index: 0))
])], "listTaskNested")
check("- item\n\n      code\n\n  more", [list([item([p("item"), code("code"), p("more")])], loose: true)], "listCode")
check("- a\n\n  - b\n  - c", [list([item([p("a"), list([item([p("b")]), item([p("c")])])])], loose: true)], "listBlankNested")
check("- a\n  - b\n\n  - c", [list([item([p("a"), list([item([p("b")]), item([p("c")])], loose: true)])])], "listLooseBetweenNested")
check("-     a\n      b", [list([item([code("a\nb")])])], "list5")
check("- a\n   b", [list([item([p("a\nb")])])], "list3")
check("1. a\n   - b\n   - c\n2. d", [list([
    item([p("a"), list([item([p("b")]), item([p("c")])])]),
    item([p("d")])
], ordered: true)], "nestedListOrdered")
check("- a\nlazy continuation", [list([item([p("a\nlazy continuation")])])], "lazyList")
check("- item\n\n  > quote\n  > more", [list([item([p("item"), q([p("quote\nmore")])])], loose: true)], "quoteInList")
check("- a\n  ---\n- b", [list([item([h(2, "a")]), item([p("b")])])], "thematicInList")
check("- a\n\n- b", [list([item([p("a")]), item([p("b")])], loose: true)], "listBlankBetween")

// Tables
check("A | B\n---|---\n1 | 2", [table([nil, nil], [["A","B"],["1","2"]])], "tableNoLeadingPipe")
check("| A | B | C |\n|:---|:---:|---:|\n| 1 | 2 | 3 |", [table([.start,.center,.end], [["A","B","C"],["1","2","3"]])], "tableAlign")
check("| a \\| b | c |\n|---|---|\n| 1 | 2 |", [table([nil,nil], [["a | b","c"],["1","2"]])], "tableEsc")
check("| \u{60}a \\| b\u{60} | c |\n|---|---|\n| 1 | 2 |", [table([nil,nil], [["\u{60}a | b\u{60}","c"],["1","2"]])], "tableCodePipeEsc")
check("| a | b |\n|---|---|\n| - | - |", [table([nil,nil], [["a","b"],["-","-"]])], "tableDashCell")
check("A | B\n---|---\n1 | 2\nplain line", [table([nil,nil], [["A","B"],["1","2"],["plain line",""]])], "tableRowNoPipe")
check("A | B\n---|---\n1 | 2\n\nplain", [table([nil,nil], [["A","B"],["1","2"]]), p("plain")], "tableBlankEnd")
check("A | B\n---\n1 | 2", [h(2, "A | B"), p("1 | 2")], "tableDelimNotMatch")
check("A\n---\n1", [h(2, "A"), p("1")], "tableNoPipeSingle")
check("a | b\nc | d\n---|---\n1 | 2", [p("a | b"), table([nil,nil], [["c","d"],["1","2"]])], "tableNoEndPipe")
check("A | B\n---|---\n1 | 2 | 3", [table([nil,nil], [["A","B"],["1","2"]])], "tableExtraCells")
check("A | B | C\n---|---|---\n1 | 2", [table([nil,nil,nil], [["A","B","C"],["1","2",""]])], "tableMissingCells")
check("> | A | B |\n> |---|---|\n> | 1 | 2 |", [q([table([nil,nil], [["A","B"],["1","2"]])])], "tableInQuote")
check("\u{60}\u{60}\u{60}\nA | B\n---|---\n\u{60}\u{60}\u{60}", [code("A | B\n---|---")], "tableInsideCode")

// Details
check("<details>\n<summary>x</summary>\nbody\n</details>", [.details(summary: "x", blocks: [p("body")], open: false)], "details")
check("<details><summary>Open</summary>\n\n**bold** text\n\n</details>", [.details(summary: "Open", blocks: [p("**bold** text")], open: false)], "detailsInline")
check("<details open>\n<summary>x</summary>\ny\n</details>", [.details(summary: "x", blocks: [p("y")], open: true)], "detailsOpenAttr")
check("- item\n\n  <details>\n  <summary>x</summary>\n  y\n  </details>", [list([item([p("item"), .details(summary: "x", blocks: [p("y")], open: false)])], loose: true)], "detailsInList")

// CRLF
check("> a\r\n> b", [q([p("a\nb")])], "crlf")

    }

    func testTaskLinesAndIndices() {
        let blocks = Block.parse("Intro\n\n- [ ] one\n- [x] two\n\n> - [ ] quoted")
        guard case .paragraph = blocks[0], case .list(let first) = blocks[1], case .quote(let inner) = blocks[2],
              case .list(let quoted) = inner[0] else { return XCTFail("Unexpected shape: \(blocks)") }
        XCTAssertEqual(first.items[0].task, TaskItem(checked: false, label: "one", line: 2, index: 0))
        XCTAssertEqual(first.items[1].task, TaskItem(checked: true, label: "two", line: 3, index: 1))
        XCTAssertEqual(quoted.items[0].task, TaskItem(checked: false, label: "quoted", line: nil, index: 2))
    }

    @MainActor
    func testInlineMirrorsPiRoam() throws {
        let image = inlineMarkdown("![alt](https://x/a.png) and [l](https://x)")
        XCTAssertEqual(String(image.characters), "alt and l")
        let imageRun = try XCTUnwrap(image.runs.first { String(image[$0.range].characters) == "alt" })
        XCTAssertEqual(imageRun.link, URL(string: "https://x/a.png"))
        let linkRun = try XCTUnwrap(image.runs.first { String(image[$0.range].characters) == "l" })
        XCTAssertEqual(linkRun.link, URL(string: "https://x"))

        // Only web and mail addresses link; a path or a fragment keeps its words.
        let local = inlineMarkdown("[rel](docs/a.md) and [mail](mailto:a@b.c) and [frag](#top)")
        XCTAssertTrue(local.runs.allSatisfy { run in
            guard let link = run.link else { return true }
            return link.scheme == "mailto"
        }, "local links must lose their link attribute")

        // Inline code wears the code face; its soft chip is drawn by InlineBoxRenderer from the box style.
        let code = inlineStyled("a \u{60}code\u{60} b")
        XCTAssertEqual(String(code.markdown.characters), "a code b")
        let codeRun = try XCTUnwrap(code.markdown.runs.first { String(code.markdown[$0.range].characters) == "code" })
        XCTAssertNotNil(codeRun.font)
        XCTAssertEqual(Array(code.boxes[2..<6]), [.code, .code, .code, .code])

        // GitHub's inline formatting tags are drawn, not shown as tags.
        let tagged = inlineStyled("<kbd>Cmd</kbd> <sub>a</sub> <sup>2</sup> <mark>hi</mark> <u>u</u> <s>s</s> <small>sm</small> <code>x</code>")
        let tags = tagged.markdown
        XCTAssertEqual(String(tags.characters), "Cmd a 2 hi u s sm x")
        XCTAssertEqual(Array(tagged.boxes[0..<3]), [.keycap, .keycap, .keycap])
        XCTAssertNil(tagged.boxes[3])
        let keycap = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "Cmd" })
        XCTAssertNotNil(keycap.font)
        let mark = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "hi" })
        XCTAssertNotNil(mark.backgroundColor)
        XCTAssertEqual(mark.foregroundColor, Color.black)
        let underline = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "u" })
        XCTAssertNotNil(underline.underlineStyle)
        let strike = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "s" })
        XCTAssertNotNil(strike.strikethroughStyle)
        let sup = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "2" })
        XCTAssertGreaterThan(sup.baselineOffset ?? 0, 0)
        let sub = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "a" })
        XCTAssertLessThan(sub.baselineOffset ?? 0, 0)
        let small = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "sm" })
        XCTAssertNotNil(small.font)
        let tagCode = try XCTUnwrap(tags.runs.first { String(tags[$0.range].characters) == "x" })
        XCTAssertNotNil(tagCode.font)
        XCTAssertEqual(tagged.boxes.last, .code)

        XCTAssertEqual(String(inlineMarkdown("a<br>b").characters), "a\nb")
        let bold = inlineMarkdown("<b>bold</b> and <i>it</i>")
        XCTAssertEqual(String(bold.characters), "bold and it")
        let boldRun = try XCTUnwrap(bold.runs.first { String(bold[$0.range].characters) == "bold" })
        XCTAssertEqual(boldRun.inlinePresentationIntent, .stronglyEmphasized)
        XCTAssertEqual(String(inlineMarkdown("a <!-- hidden --> b").characters), "a  b")

        // An unclosed formatting tag runs to the end, keycaps and code included.
        let open = inlineStyled("plain <kbd>K")
        XCTAssertEqual(Array(open.boxes), [nil, nil, nil, nil, nil, nil, .keycap])
    }


    // MARK: - Reviewer-17 fixes

    func testDetailsKeepLineNumbersAndTextAfterTheClose() {
        // A step inside a disclosure is the line it is written on, not an offset from the opening tag.
        check("<details>\n<summary>x</summary>\n- [ ] step\n</details>",
              [.details(summary: "x", blocks: [list([item([p("step")], task: TaskItem(checked: false, label: "step", line: 2, index: 0))])], open: false)],
              "detailsTaskLine")
        // Inside a quote no line is a document's step, so the task has no line to change.
        check("> <details>\n> <summary>x</summary>\n> - [ ] a\n> </details>",
              [q([.details(summary: "x", blocks: [list([item([p("a")], task: TaskItem(checked: false, label: "a", line: nil, index: 0))])], open: false)])],
              "detailsInQuoteTaskLine")
        // Text after the closing tag is the line that follows the disclosure, not dropped.
        check("<details><summary>x</summary>\nbody\n</details> after",
              [.details(summary: "x", blocks: [p("body")], open: false), p("after")],
              "detailsTrailing")
        check("<details><summary>x</summary>body</details> after",
              [.details(summary: "x", blocks: [p("body")], open: false), p("after")],
              "detailsInlineTrailing")
        // A summary running over two lines is taken out, the body keeps its own line numbers.
        check("<details>\n<summary>one\ntwo</summary>\n- [x] done\n</details>",
              [.details(summary: "one\ntwo", blocks: [list([item([p("done")], task: TaskItem(checked: true, label: "done", line: 3, index: 0))])], open: false)],
              "detailsSummarySpan")
        // More closers than open tags on one line: the extra ones are swallowed, and only text after the close is kept.
        check("<details>\nbody\n</details></details>",
              [.details(summary: nil, blocks: [p("body")], open: false)],
              "detailsDoubleClose")
        check("<details>\nbody\n</details> tail </details>",
              [.details(summary: nil, blocks: [p("body")], open: false), p("tail")],
              "detailsStrayCloseAfterTail")
        check("<details>\n<details>x</details>y</details> after",
              [.details(summary: nil, blocks: [.details(summary: nil, blocks: [p("x")], open: false), p("y")], open: false), p("after")],
              "detailsNestedInline")
        // A details opened later in the tail keeps its own closer; only a closer that closes nothing is dropped.
        check("<details>a</details> mid <details>b</details>",
              [.details(summary: nil, blocks: [p("a")], open: false), p("mid <details>b</details>")],
              "detailsLaterOpenKept")
        // `<detailsx>` is no details tag, in the block parser either.
        check("<detailsx>\ntext", [p("<detailsx>\ntext")], "detailsPrefixNotTag")
    }

    func testTablesInsideListItemsAreLists() {
        // A list marker is a list item first: its table is inside the item, as Elanor reads it.
        check("- A | B\n  ---|---\n  1 | 2",
              [list([item([table([nil, nil], [["A", "B"], ["1", "2"]])])])],
              "tableInListItem")
        check("1. A | B\n   ---|---\n   1 | 2",
              [list([item([table([nil, nil], [["A", "B"], ["1", "2"]])])], ordered: true)],
              "tableInOrderedListItem")
    }

    func testListItemsShareAListAcrossIndent() {
        // Elanor keeps one list when only the indent of the markers changes.
        check("- a\n - b", [list([item([p("a")]), item([p("b")])])], "listIndent1")
        check("- a\n - b\n- c", [list([item([p("a")]), item([p("b")]), item([p("c")])])], "listIndent1Three")
        check("1. a\n 2. b", [list([item([p("a")]), item([p("b")])], ordered: true)], "orderedIndent1")
        check("- a\n  - b\n   - c",
              [list([item([p("a"), list([item([p("b")]), item([p("c")])])])])],
              "listNestedIndent")
        // A nested list after a blank line stays nested, whether or not a sibling follows it.
        check("- a\n\n  - b",
              [list([item([p("a"), list([item([p("b")])])])], loose: true)],
              "blankThenNested")
        check("- a\n  - b\n\n  - c",
              [list([item([p("a"), list([item([p("b")]), item([p("c")])], loose: true)])])],
              "nestedLooseBetween")
    }

    func testDeeplyNestedDetailsAreBounded() {
        // 30 000 nested details used to re-read every remaining line at every level (12 s). The marker scan is a
        // short byte read per line, and nesting stops at the limit.
        let nested = String(repeating: "<details>\n", count: 30_000) + "</details>\n"
        XCTAssertFalse(Block.parse(nested).isEmpty)
        let closed = String(repeating: "<details>\n", count: 200) + String(repeating: "</details>\n", count: 200)
        XCTAssertFalse(Block.parse(closed).isEmpty)
    }

    /// The block a single-child container holds: a quote's blocks or a one-item list's item blocks.
    private static func singleChild(_ block: Block) -> [Block]? {
        switch block {
        case .quote(let inner): return inner
        case .list(let list):
            guard list.items.count == 1, let first = list.items.first else { return nil }
            return first.blocks
        default: return nil
        }
    }

    func testNestingLimitCountsQuotesListsAndDetailsTogether() {
        // 20 quotes and 20 list levels in one line: one nesting budget, spent at 32.
        let mixed = String(repeating: "> ", count: 20) + String(repeating: "- ", count: 20) + "a"
        var blocks = Block.parse(mixed)
        var nesting = 0
        while let first = blocks.first, let inner = Self.singleChild(first) {
            nesting += 1
            blocks = inner
        }
        XCTAssertEqual(nesting, MarkdownLimits.nesting)
        XCTAssertEqual(blocks, [p(String(repeating: "- ", count: 8) + "a")])
    }

    func testHostileNestingIsBounded() {
        // 30 000 nested quote markers used to overflow the stack; past the nesting limit what is left is text.
        let deep = String(repeating: "> ", count: 30_000) + "x"
        var blocks = Block.parse(deep)
        var depth = 0
        while let first = blocks.first, case .quote(let inner) = first {
            depth += 1
            blocks = inner
        }
        XCTAssertEqual(depth, MarkdownLimits.nesting)
        XCTAssertEqual(blocks, [p(String(repeating: "> ", count: 30_000 - MarkdownLimits.nesting) + "x")])

        // Nested lists stop at the same limit.
        let nested = (0..<600).map { String(repeating: "  ", count: $0) + "- a" }.joined(separator: "\n")
        XCTAssertFalse(Block.parse(nested).isEmpty)
    }

    func testLazyContinuationLinesAreReadOnce() {
        // 5 000 lazy continuation lines used to take ten seconds; the paragraph state now moves with each line.
        let source = "> a\n" + String(repeating: "lazy line\n", count: 5_000)
        let blocks = Block.parse(source)
        XCTAssertEqual(blocks.count, 1)
        guard case .quote(let inner) = blocks[0], case .paragraph(let text)? = inner.first else { return XCTFail("quote") }
        XCTAssertTrue(text.hasPrefix("a\nlazy line\n"))
        XCTAssertTrue(text.hasSuffix("lazy line"))
    }

    func testTableLimitsMatchElanor() {
        let wide = (0..<65).map { "c\($0)" }.joined(separator: " | ")
        let delimiter = (0..<65).map { _ in "---" }.joined(separator: "|")
        check("\(wide)\n\(delimiter)", [p("\(wide)\n\(delimiter)")], "tableTooWide")

        let many = "A | B\n---|---\n" + String(repeating: "1 | 2\n", count: 10_005)
        let blocks = Block.parse(many)
        guard case .table(let table)? = blocks.first else { return XCTFail("table") }
        XCTAssertEqual(table.rows.count, MarkdownLimits.tableCells / 2)
        XCTAssertEqual(blocks.count, 2)
    }

    @MainActor
    func testInlineHTMLMatchesPiRoam() throws {
        // <a href> is a link, as Pi Roam's page draws it; a non-web destination keeps its words only.
        let anchor = inlineMarkdown("see <a href=\"https://example.com/x\">the page</a> now")
        XCTAssertEqual(String(anchor.characters), "see the page now")
        let link = try XCTUnwrap(anchor.runs.first { String(anchor[$0.range].characters) == "the page" })
        XCTAssertEqual(link.link, URL(string: "https://example.com/x"))
        XCTAssertNil(inlineMarkdown("<a href=\"docs/a.md\">local</a>").runs.compactMap(\.link).first)

        // GitHub's other allowed tags draw as their content: the tag goes, the words stay.
        XCTAssertEqual(String(inlineMarkdown("<div>hello</div> <pre>code</pre>").characters), "hello code")

        // An unclosed <b> holds to the end of the text; a mismatched closer is swallowed, not shown.
        let unclosed = inlineMarkdown("<b>unclosed")
        XCTAssertEqual(String(unclosed.characters), "unclosed")
        XCTAssertTrue(unclosed.runs.allSatisfy { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })

        let mismatch = inlineMarkdown("<b><i>x</b></i>")
        XCTAssertEqual(String(mismatch.characters), "x")
        let x = try XCTUnwrap(mismatch.runs.first { String(mismatch[$0.range].characters) == "x" })
        XCTAssertTrue(x.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        XCTAssertTrue(x.inlinePresentationIntent?.contains(.emphasized) == true)

        // Only web and mail links stay links: javascript: and data: lose the link, keeping their words.
        let unsafe = inlineMarkdown("[click](javascript:alert(1)) and <a href=\"data:text/html,hi\">data</a>")
        XCTAssertEqual(String(unsafe.characters), "click and data")
        XCTAssertTrue(unsafe.runs.allSatisfy { $0.link == nil })

        // An <a> left open is swallowed, never shown as a bracket or a tag.
        let open = inlineMarkdown("a <a href=\"https://example.com\">open only")
        XCTAssertEqual(String(open.characters), "a open only")
        XCTAssertTrue(open.runs.allSatisfy { $0.link == nil })

        // A </a> written inside a code span is no close of the anchor.
        let codeClose = inlineMarkdown("<a href=\"https://example.com\">x and `</a>` tail")
        XCTAssertEqual(String(codeClose.characters), "x and </a> tail")
        XCTAssertTrue(codeClose.runs.allSatisfy { $0.link == nil })

        // A bracket in a link's words stays its words.
        let bracket = inlineMarkdown("<a href=\"https://example.com\">a]b</a>")
        XCTAssertEqual(String(bracket.characters), "a]b")
        XCTAssertTrue(bracket.runs.compactMap(\.link).contains(URL(string: "https://example.com")!))

        // A code span or a Markdown link inside an anchor keeps its own bracket: only a plain ] is escaped.
        let anchorCode = inlineMarkdown("<a href=\"https://example.com\">code `a]b` end</a>")
        XCTAssertEqual(String(anchorCode.characters), "code a]b end")
        XCTAssertFalse(String(anchorCode.characters).contains("\\"))
        let anchorLink = inlineMarkdown("<a href=\"https://example.com\">see [doc](https://d)</a>")
        XCTAssertFalse(String(anchorLink.characters).contains("\\"))
        XCTAssertTrue(String(anchorLink.characters).contains("doc"))

        // An autolink stays as written: a single ~ inside it is not escaped.
        let auto = inlineMarkdown("see <https://example.com/~u> now")
        XCTAssertEqual(String(auto.characters), "see https://example.com/~u now")
        XCTAssertTrue(auto.runs.compactMap(\.link).contains(URL(string: "https://example.com/~u")!))

        // Strikethrough is ~~ only: a single ~ stays its character, as Elanor reads it.
        let tilde = inlineMarkdown("~~gone~~ and ~one~")
        XCTAssertEqual(String(tilde.characters), "gone and ~one~")
        let gone = try XCTUnwrap(tilde.runs.first { String(tilde[$0.range].characters) == "gone" })
        XCTAssertTrue(gone.inlinePresentationIntent?.contains(.strikethrough) == true)
        // Only the ~~ pair is struck through; the single-tilde words keep their tildes.
        let struck = tilde.runs
            .filter { $0.inlinePresentationIntent?.contains(.strikethrough) == true }
            .map { String(tilde[$0.range].characters) }
        XCTAssertEqual(struck, ["gone"])
    }

    func testQuoteHelpers() {
        XCTAssertEqual(QuoteText.blockquote("one\n\ntwo"), "> one\n>\n> two")
        XCTAssertEqual(QuoteText.blockquote(""), "")
        XCTAssertEqual(QuoteText.outgoing(quote: "one", reply: "reply"), "> one\n\nreply")
        XCTAssertEqual(QuoteText.outgoing(quote: "one", reply: ""), "> one")
        XCTAssertEqual(QuoteText.outgoing(quote: "", reply: "reply"), "reply")
        XCTAssertEqual(QuoteText.outgoing(quote: "", reply: "  "), "")

        XCTAssertEqual(QuoteText.messageParts("hello"), [.text("hello")])
        XCTAssertEqual(QuoteText.messageParts("hello\n> one\n> two\nbye"), [.text("hello"), .quote("one\ntwo"), .text("bye")])
        XCTAssertEqual(QuoteText.messageParts("> a\n\n> b"), [.quote("a"), .quote("b")])
        XCTAssertEqual(QuoteText.messageParts("> a\n\u{60}\n\ncode\n\u{60}"), [.quote("a"), .text("\u{60}\n\ncode\n\u{60}")])
        XCTAssertEqual(QuoteText.plain("## Title\n\n**bold** [link](https://x)\n- a\n> b"), "Title bold link a b")

        // A quote within the limit is whole; past it, it is cut short with an ellipsis.
        XCTAssertEqual(QuoteText.fitted("  hi  ", limit: 10), "hi")
        XCTAssertEqual(QuoteText.fitted("", limit: 10), "")
        let long = String(repeating: "a", count: 200)
        let fitted = QuoteText.fitted(long, limit: 60)
        XCTAssertEqual(fitted.count, 60)
        XCTAssertTrue(fitted.hasPrefix("aaa"))
        XCTAssertTrue(fitted.hasSuffix("\u{2026}"))
        XCTAssertEqual(QuoteText.fitted(long, limit: 0), "")
    }
}
