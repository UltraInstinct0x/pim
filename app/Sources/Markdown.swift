import Foundation
import GenuiKit

/// A code block's text, the language of its fence (lower case; none for indented code or a fence without one), and
/// whether its fence is still being written.
nonisolated struct CodeInfo: Equatable, Sendable {
    var code: String
    var language: String?
    var open: Bool
}

/// A table's columns' alignments (none: as written) and its rows, the header first. Every row has one cell per column.
nonisolated struct MarkdownTable: Equatable, Sendable {
    enum Alignment: Equatable, Sendable { case start, center, end }
    var alignments: [Alignment?]
    var rows: [[String]]
}

/// A task list item's checkbox: checked, its words on their line, and the line it is on when Pi's step route can
/// change it (a checkbox inside a quote is no step of a document).
nonisolated struct TaskItem: Equatable, Sendable {
    var checked: Bool
    var label: String
    var line: Int?
    var index: Int
}

nonisolated struct ListItem: Equatable, Sendable {
    var task: TaskItem?
    var blocks: [Block]
}

nonisolated struct ListBlock: Equatable, Sendable {
    var ordered: Bool
    var start: Int
    var loose: Bool
    var items: [ListItem]
}

/// A Markdown block, as Pi Roam's Markdown (elanor-markdown: CommonMark and GitHub's tables, task lists and
/// strikethrough) reads it for an answer or a document.
nonisolated indirect enum Block: Equatable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case thematicBreak
    case quote([Block])
    case list(ListBlock)
    case table(MarkdownTable)
    case code(CodeInfo)
    /// A closed mermaid fence: a diagram when Pele can draw it, its code when it can't.
    case diagram(String)
    /// A dsh-ui fence's body: Pi Roam's Generative UI.
    case genui(String)
    /// GitHub's details/summary HTML element.
    case details(summary: String?, blocks: [Block], open: Bool)

    static func parse(_ source: String) -> [Block] {
        var parser = MarkdownParser()
        return parser.blocks(of: MarkdownParser.lines(source))
    }
}

/// One source line, with its line number in the text (0 first), whether Pi's step route looks at that line as written
/// (not inside a quote) and whether it is a lazy continuation of a paragraph in a container.
nonisolated private struct SourceLine: Equatable {
    var text: String
    var number: Int
    var steppable = true
    var lazy = false
}

/// Limits on hostile input, as elanor-markdown has them (`limits.ts`): past a limit what is left shows as text as
/// written, so nothing recurses or hangs on a block built to make the parser slow.
nonisolated enum MarkdownLimits {
    /// How deep quotes, lists and details nest, together (an answer nests three or four levels).
    static let nesting = 32
    /// The most columns a table may have; a header and delimiter row with more are text as written.
    static let tableColumns = 64
    /// The most cells of a table, its header's included; rows past them are text as written.
    static let tableCells = 20_000
}

nonisolated private struct ListMarker {
    var indent: Int
    var ordered: Bool
    var bullet: Character?
    var delimiter: Character?
    var start: Int
    var markerWidth: Int
    var contentIndent: Int
    var content: String

    var interruptsParagraph: Bool { !ordered || start == 1 }
}

nonisolated private struct MarkdownParser {
    private var nextTask = 0
    /// How many containers (quote, list, details) are open around this parse, top level 0.
    private var depth = 0
    /// The bytes of the two details tags, and a scanner for them: a line's markers are counted without a lowercased
    /// copy, so a deep pile of details costs one short read per line at each level, not an allocation per line.
    private static let detailsTagBytes: [UInt8] = Array("<details".utf8)
    private static let detailsCloseBytes: [UInt8] = Array("</details".utf8)

    private static func detailMarkers(_ text: String) -> (opens: Int, closes: Int) {
        let bytes = text.utf8
        var opens = 0
        var closes = 0
        var i = bytes.startIndex
        while i < bytes.endIndex {
            if bytes[i] == 60, Self.matchesBytes(bytes, at: i, detailsTagBytes) {
                let after = bytes.index(i, offsetBy: detailsTagBytes.count)
                if after < bytes.endIndex {
                    let next = bytes[after]
                    if next == 62 || next == 32 || next == 9 || next == 47 { opens += 1 }
                }
            } else if bytes[i] == 60, Self.matchesBytes(bytes, at: i, detailsCloseBytes) {
                let after = bytes.index(i, offsetBy: detailsCloseBytes.count)
                if after < bytes.endIndex, bytes[after] == 62 { closes += 1 }
            }
            i = bytes.index(after: i)
        }
        return (opens, closes)
    }

    /// Whether `needle` (lower case ASCII) stands at `index`, matched without regard to ASCII case.
    private static func matchesBytes<Bytes: Collection>(_ bytes: Bytes, at index: Bytes.Index, _ needle: [UInt8]) -> Bool where Bytes.Element == UInt8 {
        var i = index
        for expected in needle {
            guard i < bytes.endIndex else { return false }
            let byte = bytes[i]
            let lowered = byte >= 65 && byte <= 90 ? byte + 32 : byte
            guard lowered == expected else { return false }
            i = bytes.index(after: i)
        }
        return true
    }

    struct Parsed {
        var blocks: [Block]
        /// A blank line stood between two blocks at this level: the list item holding them is loose.
        var loose: Bool
    }

    static func lines(_ source: String) -> [SourceLine] {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n").enumerated().map { SourceLine(text: $0.element, number: $0.offset) }
    }

    mutating func blocks(of lines: [SourceLine]) -> [Block] { parse(lines).blocks }

    mutating func parse(_ source: [SourceLine]) -> Parsed {
        // Past the nesting limit what is left shows as text as written, markers included (elanor's `maxNesting`).
        if depth >= MarkdownLimits.nesting {
            let text = source.map { trimmed($0.text) }.joined(separator: "\n")
            return Parsed(blocks: text.isEmpty ? [] : [.paragraph(text)], loose: false)
        }
        // A details block whose closing tag shares its line with text hands that text on as the next line.
        var lines = source
        var blocks: [Block] = []
        var loose = false
        var blankPending = false
        var i = 0
        func add(_ block: Block) {
            if blankPending, !blocks.isEmpty { loose = true }
            blankPending = false
            blocks.append(block)
        }
        while i < lines.count {
            let line = lines[i]
            let text = line.text
            let trimmedText = trimmed(text)
            if trimmedText.isEmpty {
                if !blocks.isEmpty { blankPending = true }
                i += 1
                continue
            }

            if quoteRest(text) != nil, !line.lazy {
                let (children, next) = quoteBlocks(lines, from: i)
                add(.quote(children))
                i = next
                continue
            }
            if let open = fenceOpen(text), !line.lazy {
                let (block, next) = fencedBlock(lines, from: i, open: open)
                add(block)
                i = next
                continue
            }
            if let heading = atxHeading(text), !line.lazy {
                add(.heading(level: heading.level, text: heading.content))
                i += 1
                continue
            }
            if thematicBreak(text), !line.lazy {
                add(.thematicBreak)
                i += 1
                continue
            }
            if leadingWhitespace(text).columns >= 4, !line.lazy {
                let (block, next) = indentedCode(lines, from: i)
                add(block)
                i = next
                continue
            }
            if detailsOpen(text), !line.lazy {
                let (block, next, trailing) = detailsBlock(lines, from: i)
                add(block)
                i = next
                if let trailing, i <= lines.count { lines.insert(trailing, at: i) }
                continue
            }
            if tableStart(lines, at: i), !line.lazy {
                let (block, next) = tableBlock(lines, from: i)
                add(block)
                i = next
                continue
            }
            if let marker = listMarker(text), !line.lazy {
                let (block, next) = listBlock(lines, from: i, first: marker)
                add(block)
                i = next
                continue
            }
            let (block, next) = paragraph(lines, from: i)
            add(block)
            i = next
        }
        return Parsed(blocks: blocks, loose: loose)
    }

    // MARK: - Blockquote

    /// The text after a quote's > marker (> , > or >text), when the line starts with one under three spaces of indent.
    fileprivate func quoteRest(_ text: String) -> String? {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return nil }
        var rest = text.dropFirst(lead.count)
        guard rest.first == ">" else { return nil }
        rest = rest.dropFirst()
        if let first = rest.first, first == " " || first == "\t" { rest = rest.dropFirst() }
        return String(rest)
    }

    private mutating func quoteBlocks(_ lines: [SourceLine], from start: Int) -> ([Block], Int) {
        var inner: [SourceLine] = []
        var tail = ParagraphTail(parser: self)
        var j = start
        while j < lines.count {
            let line = lines[j]
            if !line.lazy, let rest = quoteRest(line.text) {
                inner.append(SourceLine(text: rest, number: line.number, steppable: false, lazy: false))
                tail.append(rest)
                j += 1
                continue
            }
            if trimmed(line.text).isEmpty { break }
            // A lazy continuation line belongs to the quote's paragraph, as CommonMark reads it: only while the quote
            // ends in a paragraph, and only when the line is no block start of its own.
            if tail.endsInParagraph, !startsBlockForLazy(line.text) {
                inner.append(SourceLine(text: line.text, number: line.number, steppable: false, lazy: true))
                tail.append(line.text)
                j += 1
                continue
            }
            break
        }
        var parser = self
        parser.depth = depth + 1
        let blocks = parser.parse(inner).blocks
        nextTask = parser.nextTask
        return (blocks, j)
    }

    // MARK: - Code

    fileprivate struct FenceOpen {
        var character: Character
        var length: Int
        var indent: Int
        var info: String
    }

    fileprivate func fenceOpen(_ text: String) -> FenceOpen? {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return nil }
        let rest = text.dropFirst(lead.count)
        guard let first = rest.first, first == "\u{60}" || first == "~" else { return nil }
        var length = 0
        for ch in rest {
            if ch == first { length += 1 } else { break }
        }
        guard length >= 3 else { return nil }
        let info = trimmed(String(rest.dropFirst(length)))
        if first == "\u{60}", info.contains("\u{60}") { return nil }
        return FenceOpen(character: first, length: length, indent: lead.columns, info: info)
    }

    fileprivate func fenceCloses(_ text: String, open: FenceOpen) -> Bool {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return false }
        let rest = text.dropFirst(lead.count)
        var length = 0
        for ch in rest {
            if ch == open.character { length += 1 } else { break }
        }
        guard length >= open.length else { return false }
        return rest.dropFirst(length).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private mutating func fencedBlock(_ lines: [SourceLine], from start: Int, open: FenceOpen) -> (Block, Int) {
        var content: [String] = []
        var j = start + 1
        var closed = false
        while j < lines.count {
            let line = lines[j]
            if !line.lazy, fenceCloses(line.text, open: open) {
                closed = true
                j += 1
                break
            }
            content.append(stripColumns(line.text, open.indent))
            j += 1
        }
        let body = content.joined(separator: "\n")
        let lang = open.info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)?.lowercased() ?? ""
        let language = lang.isEmpty ? nil : lang
        return (fenced(language, body, closed: closed), j)
    }

    private func fenced(_ language: String?, _ body: String, closed: Bool) -> Block {
        if let language, GenuiFence.isGenui(language: language) { return .genui(body) }
        if closed, language == "mermaid" { return .diagram(body) }
        return .code(CodeInfo(code: body, language: language, open: !closed))
    }

    private mutating func indentedCode(_ lines: [SourceLine], from start: Int) -> (Block, Int) {
        var content: [String] = []
        var j = start
        while j < lines.count {
            let line = lines[j]
            if trimmed(line.text).isEmpty {
                content.append("")
                j += 1
                continue
            }
            guard !line.lazy, leadingWhitespace(line.text).columns >= 4 else { break }
            content.append(stripColumns(line.text, 4))
            j += 1
        }
        // Trailing blank lines belong to what follows, not to the code.
        var end = j
        while let last = content.last, last.isEmpty {
            content.removeLast()
            end -= 1
        }
        return (.code(CodeInfo(code: content.joined(separator: "\n"), language: nil, open: false)), max(end, start + 1))
    }

    // MARK: - Headings and rules

    fileprivate func atxHeading(_ text: String) -> (level: Int, content: String)? {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return nil }
        let rest = text.dropFirst(lead.count)
        var level = 0
        for ch in rest {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let after = rest.dropFirst(level)
        if let first = after.first, first != " " && first != "\t" { return nil }
        var content = trimmed(String(after))
        if !content.isEmpty {
            if content.allSatisfy({ $0 == "#" }) {
                content = ""
            } else {
                let chars = Array(content)
                var k = chars.count
                while k > 0, chars[k - 1] == "#" { k -= 1 }
                if k < chars.count, k > 0, chars[k - 1] == " " || chars[k - 1] == "\t" {
                    content = trimmed(String(chars[..<(k - 1)]))
                }
            }
        }
        return (level, content)
    }

    /// 1 for an = underline, 2 for a - underline.
    private func setextUnderline(_ text: String) -> Int? {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return nil }
        let s = trimmed(String(text.dropFirst(lead.count)))
        guard let first = s.first, first == "=" || first == "-" else { return nil }
        guard s.allSatisfy({ $0 == first }) else { return nil }
        return first == "=" ? 1 : 2
    }

    fileprivate func thematicBreak(_ text: String) -> Bool {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return false }
        let s = text.dropFirst(lead.count)
        var marker: Character?
        var count = 0
        for ch in s {
            if ch == " " || ch == "\t" { continue }
            guard ch == "*" || ch == "-" || ch == "_" else { return false }
            if marker == nil { marker = ch } else if marker != ch { return false }
            count += 1
        }
        return count >= 3
    }

    // MARK: - Details (GitHub HTML)

    private func detailsOpen(_ text: String) -> Bool {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return false }
        // A cheap ASCII check: most lines are no HTML at all, and a deep pile of details is read level by level.
        let bytes = text.utf8.dropFirst(lead.count)
        let tag = Self.detailsTagBytes
        guard bytes.count > tag.count, Self.matchesBytes(bytes, at: bytes.startIndex, tag) else { return false }
        let after = bytes[bytes.index(bytes.startIndex, offsetBy: tag.count)]
        guard after == 62 || after == 32 || after == 9 || after == 47 else { return false }
        return text.contains(">")
    }

    /// Walks a line's `<details` and `</details>` tags in order from an open count: whether the count reaches zero
    /// on this line, the text before the closing tag that does it, the text after it (stray closers left out), and
    /// the count left when the line does not close.
    private static func closeOnLine(_ text: String, open: Int) -> (closed: Bool, before: String, after: String, remaining: Int) {
        var depth = open
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let openRange = text.range(of: "<details", options: [.caseInsensitive], range: cursor..<text.endIndex)
            let closeRange = text.range(of: "</details>", options: [.caseInsensitive], range: cursor..<text.endIndex)
            guard let closeRange, openRange == nil || closeRange.lowerBound < openRange!.lowerBound else {
                if let openRange {
                    // Only a real tag (`<details …>`, `<details>`, `<details/>`) opens: `<detailsx>` is text.
                    let after = openRange.upperBound
                    let next: Character = after < text.endIndex ? text[after] : ">"
                    if next == ">" || next == " " || next == "\t" || next == "/" { depth += 1 }
                    cursor = openRange.upperBound
                    continue
                }
                break
            }
            depth -= 1
            if depth <= 0 {
                let before = String(text[..<closeRange.lowerBound])
                let after = Self.removingStrayDetailsCloses(String(text[closeRange.upperBound...]))
                return (true, before, after, 0)
            }
            cursor = closeRange.upperBound
        }
        return (false, text, "", max(depth, 0))
    }

    /// Drops `</details>` tags that close nothing once the disclosure is closed, so they are not shown as text; a
    /// closer for a `<details>` opened later in the text stays (its block still follows).
    private static func removingStrayDetailsCloses(_ text: String) -> String {
        guard text.range(of: "</details>", options: [.caseInsensitive]) != nil else { return text }
        var out = ""
        var rest = text[...]
        var opened = 0
        while true {
            let open = rest.range(of: "<details", options: [.caseInsensitive])
            let close = rest.range(of: "</details>", options: [.caseInsensitive])
            if let close, open == nil || close.lowerBound < open!.lowerBound {
                out += String(rest[..<close.lowerBound])
                if opened > 0 {
                    opened -= 1
                    out += String(rest[close])
                }
                rest = rest[close.upperBound...]
            } else if let open {
                let after = open.upperBound
                let next: Character = after < rest.endIndex ? rest[after] : ">"
                if next == ">" || next == " " || next == "\t" || next == "/" { opened += 1 }
                out += String(rest[..<after])
                rest = rest[after...]
            } else {
                break
            }
        }
        return out + String(rest)
    }

    /// A GitHub details element: its summary, its inner blocks (with the lines' own numbers and whether Pi's step
    /// route may change a line, which a quote's lines are not), and whether it starts open. Text after its closing
    /// tag on the same line, or after an inline `</details>`, is handed back as the line that follows it.
    private mutating func detailsBlock(_ lines: [SourceLine], from start: Int) -> (Block, Int, SourceLine?) {
        let opening = lines[start]
        let openTrim = trimmed(opening.text)
        let tagEnd = openTrim.firstIndex(of: ">")!
        let openTag = String(openTrim[...tagEnd]).lowercased()
        let initialOpen = containsAttribute(openTag, "open")
        let rest = String(openTrim[openTrim.index(after: tagEnd)...])
        var raw: [SourceLine] = []
        var trailing: SourceLine?
        var j = start + 1
        var open = 1
        var done = false
        func add(_ text: String, _ line: SourceLine) {
            raw.append(SourceLine(text: text, number: line.number, steppable: line.steppable))
        }
        let openingScan = Self.closeOnLine(rest, open: 1)
        if openingScan.closed {
            if !trimmed(openingScan.before).isEmpty { add(openingScan.before, opening) }
            let after = trimmed(openingScan.after)
            if !after.isEmpty { trailing = SourceLine(text: after, number: opening.number, steppable: opening.steppable) }
            done = true
        } else {
            open = openingScan.remaining
            if !trimmed(rest).isEmpty { add(rest, opening) }
        }
        while !done, j < lines.count {
            let line = lines[j]
            let (opens, closes) = Self.detailMarkers(line.text)
            if open + opens - closes <= 0 {
                let scanned = Self.closeOnLine(line.text, open: open)
                if scanned.closed {
                    if !trimmed(scanned.before).isEmpty { add(scanned.before, line) }
                    let after = trimmed(scanned.after)
                    if !after.isEmpty { trailing = SourceLine(text: after, number: line.number, steppable: line.steppable) }
                    j += 1
                    done = true
                    break
                }
            }
            open += opens - closes
            raw.append(line)
            j += 1
        }
        // The summary, taken out of the lines it sits in (it may run over more than one), keeping each line's own
        // number and whether Pi's step route may change it.
        var summary: String?
        let joined = raw.map(\.text).joined(separator: "\n")
        if let sOpen = joined.range(of: "<summary", options: [.caseInsensitive]),
           let openEnd = joined[sOpen.upperBound...].firstIndex(of: ">") {
            let contentStart = joined.index(after: openEnd)
            if let cOpen = joined.range(of: "</summary>", options: [.caseInsensitive], range: contentStart..<joined.endIndex) {
                summary = trimmed(String(joined[contentStart..<cOpen.lowerBound]))
                let cutFrom = joined.distance(from: joined.startIndex, to: sOpen.lowerBound)
                let cutTo = joined.distance(from: joined.startIndex, to: cOpen.upperBound)
                var offset = 0
                for index in raw.indices {
                    let count = raw[index].text.count
                    let lineStart = offset
                    let lineEnd = offset + count
                    offset = lineEnd + 1
                    let from = max(cutFrom, lineStart)
                    let to = min(cutTo, lineEnd)
                    guard from < to else { continue }
                    let startIndex = raw[index].text.index(raw[index].text.startIndex, offsetBy: from - lineStart)
                    let endIndex = raw[index].text.index(raw[index].text.startIndex, offsetBy: to - lineStart)
                    raw[index].text.removeSubrange(startIndex..<endIndex)
                }
            }
        }
        var parser = self
        parser.depth = depth + 1
        let blocks = parser.parse(raw).blocks
        nextTask = parser.nextTask
        return (.details(summary: summary, blocks: blocks, open: initialOpen), j, trailing)
    }

    private func containsAttribute(_ tag: String, _ name: String) -> Bool {
        let lower = tag.lowercased()
        let needle = name.lowercased()
        var search = lower.startIndex..<lower.endIndex
        while let found = lower.range(of: needle, range: search) {
            let before = found.lowerBound == lower.startIndex ? " " : lower[lower.index(before: found.lowerBound)]
            let after = found.upperBound == lower.endIndex ? " " : lower[found.upperBound]
            let boundaryBefore = !(before.isLetter || before.isNumber || before == "-" || before == "_")
            let boundaryAfter = after == " " || after == ">" || after == "/" || after == "\t" || after == "="
            if boundaryBefore && boundaryAfter { return true }
            search = found.upperBound..<lower.endIndex
        }
        return false
    }

    // MARK: - Tables

    private func tableStart(_ lines: [SourceLine], at i: Int) -> Bool {
        tableHeader(lines, at: i) != nil
    }

    private func tableHeader(_ lines: [SourceLine], at i: Int) -> ([String], [MarkdownTable.Alignment?])? {
        guard i + 1 < lines.count else { return nil }
        let headerLine = lines[i]
        let delimiterLine = lines[i + 1]
        guard !headerLine.lazy, !delimiterLine.lazy else { return nil }
        guard leadingWhitespace(headerLine.text).columns <= 3, leadingWhitespace(delimiterLine.text).columns <= 3 else { return nil }
        // A line that opens a list item is that item, not a table header: `- A | B` over `---|---` is a list.
        guard listMarker(headerLine.text) == nil else { return nil }
        let headerText = trimmed(headerLine.text)
        guard !headerText.isEmpty else { return nil }
        let delimiterText = trimmed(delimiterLine.text)
        guard headerText.contains("|") || delimiterText.contains("|") else { return nil }
        guard let aligns = delimiterAlignments(delimiterText) else { return nil }
        guard aligns.count <= MarkdownLimits.tableColumns else { return nil }
        let header = tableCells(headerLine.text)
        guard header.count == aligns.count, !header.isEmpty else { return nil }
        return (header, aligns)
    }

    private mutating func tableBlock(_ lines: [SourceLine], from start: Int) -> (Block, Int) {
        guard let header = tableHeader(lines, at: start) else {
            return (.paragraph(trimmed(lines[start].text)), start + 1)
        }
        let aligns = header.1
        let count = aligns.count
        let maxRows = max(1, MarkdownLimits.tableCells / count)
        var rows: [[String]] = [normalizedRow(header.0, count: count)]
        var j = start + 2
        while j < lines.count, rows.count < maxRows {
            let line = lines[j]
            if trimmed(line.text).isEmpty || line.lazy { break }
            if leadingWhitespace(line.text).columns >= 4 { break }
            if startsBlockForTableStop(line.text) { break }
            rows.append(normalizedRow(tableCells(line.text), count: count))
            j += 1
        }
        return (.table(MarkdownTable(alignments: aligns, rows: rows)), j)
    }

    private func startsBlockForTableStop(_ text: String) -> Bool {
        if quoteRest(text) != nil { return true }
        if fenceOpen(text) != nil { return true }
        if atxHeading(text) != nil { return true }
        if thematicBreak(text) { return true }
        if listMarker(text) != nil { return true }
        if detailsOpen(text) { return true }
        return false
    }

    private func normalizedRow(_ cells: [String], count: Int) -> [String] {
        if cells.count == count { return cells }
        if cells.count > count { return Array(cells.prefix(count)) }
        return cells + Array(repeating: "", count: count - cells.count)
    }

    private func tableCells(_ line: String) -> [String] {
        var s = trimmed(line)
        if s.hasPrefix("|") { s.removeFirst() }
        let chars = Array(s)
        var cells: [String] = []
        var current = ""
        var i = 0
        var endedWithPipe = false
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "|" { current.append("|") }
                else { current.append(ch); current.append(next) }
                i += 2
                endedWithPipe = false
                continue
            }
            if ch == "|" {
                cells.append(current)
                current = ""
                i += 1
                endedWithPipe = true
                continue
            }
            current.append(ch)
            i += 1
            endedWithPipe = false
        }
        cells.append(current)
        if endedWithPipe, cells.count > 1 { cells.removeLast() }
        return cells.map { trimmed($0) }
    }

    private func delimiterAlignments(_ line: String) -> [MarkdownTable.Alignment?]? {
        let cells = tableCells(line)
        guard !cells.isEmpty else { return nil }
        var aligns: [MarkdownTable.Alignment?] = []
        for cell in cells {
            var s = cell
            let left = s.hasPrefix(":")
            if left { s.removeFirst() }
            let right = s.hasSuffix(":")
            if right { s.removeLast() }
            guard !s.isEmpty, s.allSatisfy({ $0 == "-" }) else { return nil }
            switch (left, right) {
            case (true, true): aligns.append(.center)
            case (true, false): aligns.append(.start)
            case (false, true): aligns.append(.end)
            default: aligns.append(nil)
            }
        }
        return aligns
    }

    // MARK: - Lists

    fileprivate func listMarker(_ text: String) -> ListMarker? {
        let lead = leadingWhitespace(text)
        guard lead.columns <= 3 else { return nil }
        let rest = Array(text.dropFirst(lead.count))
        guard !rest.isEmpty else { return nil }
        var i = 0
        var ordered = false
        var bullet: Character?
        var delimiter: Character?
        var start = 1
        var markerWidth = 0
        if let first = rest.first, first == "-" || first == "+" || first == "*" {
            bullet = first
            i = 1
            markerWidth = 1
        } else {
            var digits = ""
            while i < rest.count, rest[i].isASCII, rest[i].isNumber {
                digits.append(rest[i])
                i += 1
            }
            guard (1...9).contains(digits.count), i < rest.count, rest[i] == "." || rest[i] == ")" else { return nil }
            delimiter = rest[i]
            start = Int(digits) ?? 1
            i += 1
            markerWidth = digits.count + 1
            ordered = true
        }
        if i < rest.count {
            guard rest[i] == " " || rest[i] == "\t" else { return nil }
        }
        var spaces = 0
        var contentStart = i
        while contentStart < rest.count, rest[contentStart] == " " || rest[contentStart] == "\t" {
            spaces += 1
            contentStart += 1
        }
        let content: String
        let padding: Int
        if spaces == 0 {
            padding = markerWidth + 1
            content = i >= rest.count ? "" : String(rest[i...])
        } else if spaces >= 5 {
            padding = markerWidth + 1
            content = String(rest[(i + 1)...])
        } else {
            padding = markerWidth + spaces
            content = String(rest[contentStart...])
        }
        return ListMarker(indent: lead.columns, ordered: ordered, bullet: bullet, delimiter: delimiter, start: start,
                          markerWidth: markerWidth, contentIndent: lead.columns + padding, content: content)
    }

    /// Whether two markers open items of the same list. Indent is not compared: a marker a few spaces further in
    /// (`- a` then ` - b`, `1. a` then ` 2. b`) is another item of the same list, as Elanor reads it.
    private func sameList(_ a: ListMarker, _ b: ListMarker) -> Bool {
        a.ordered == b.ordered && a.bullet == b.bullet && a.delimiter == b.delimiter
    }

    private mutating func listBlock(_ lines: [SourceLine], from start: Int, first: ListMarker) -> (Block, Int) {
        var items: [ListItem] = []
        var loose = false
        var j = start
        while j < lines.count {
            guard let marker = listMarker(lines[j].text), sameList(marker, first) else { break }
            let itemStart = j
            let firstLine = lines[j]
            var itemLines: [SourceLine] = [SourceLine(text: marker.content, number: firstLine.number, steppable: firstLine.steppable)]
            var tail = ParagraphTail(parser: self)
            tail.append(marker.content)
            j += 1
            var itemEnded = false
            while j < lines.count, !itemEnded {
                let line = lines[j]
                if trimmed(line.text).isEmpty {
                    var k = j
                    while k < lines.count, trimmed(lines[k].text).isEmpty { k += 1 }
                    if k >= lines.count {
                        j = k
                        itemEnded = true
                        break
                    }
                    let next = lines[k]
                    if leadingWhitespace(next.text).columns >= marker.contentIndent {
                        for b in j..<k {
                            itemLines.append(SourceLine(text: "", number: lines[b].number, steppable: false))
                            tail.append("")
                        }
                        j = k
                        continue
                    }
                    if let nextMarker = listMarker(next.text), sameList(nextMarker, first) {
                        loose = true
                        j = k
                        itemEnded = true
                        break
                    }
                    j = k
                    itemEnded = true
                    break
                }
                if line.lazy {
                    itemLines.append(SourceLine(text: line.text, number: line.number, steppable: false, lazy: true))
                    tail.append(line.text)
                    j += 1
                    continue
                }
                let indent = leadingWhitespace(line.text).columns
                if indent >= marker.contentIndent {
                    let stripped = stripColumns(line.text, marker.contentIndent)
                    itemLines.append(SourceLine(text: stripped, number: line.number, steppable: line.steppable, lazy: line.lazy))
                    tail.append(stripped)
                    j += 1
                    continue
                }
                if let nextMarker = listMarker(line.text), sameList(nextMarker, first) {
                    itemEnded = true
                    break
                }
                if let nextMarker = listMarker(line.text), nextMarker.ordered == first.ordered,
                   nextMarker.bullet != first.bullet || nextMarker.delimiter != first.delimiter {
                    itemEnded = true
                    break
                }
                if startsBlock(line.text) {
                    itemEnded = true
                    break
                }
                if tail.endsInParagraph {
                    itemLines.append(SourceLine(text: line.text, number: line.number, steppable: line.steppable, lazy: true))
                    tail.append(line.text)
                    j += 1
                    continue
                }
                itemEnded = true
                break
            }
            var task: TaskItem?
            if let first = itemLines.first, let taken = takeTaskLine(first.text, line: firstLine) {
                itemLines[0].text = taken.remainder
                task = TaskItem(checked: taken.checked, label: taken.label, line: taken.line, index: nextTask)
                nextTask += 1
            }
            var parser = self
            parser.depth = depth + 1
            let parsed = parser.parse(itemLines)
            self.nextTask = parser.nextTask
            if parsed.loose { loose = true }
            items.append(ListItem(task: task, blocks: parsed.blocks))
            if j == itemStart { j += 1 }
            if j >= lines.count { break }
        }
        let block = Block.list(ListBlock(ordered: first.ordered, start: first.ordered ? first.start : 1, loose: loose, items: items))
        return (block, j)
    }

    private func takeTaskLine(_ text: String, line: SourceLine) -> (checked: Bool, label: String, line: Int?, remainder: String)? {
        let chars = Array(text)
        guard chars.count >= 3, chars[0] == "[", chars[2] == "]", chars[1] == " " || chars[1] == "x" || chars[1] == "X" else { return nil }
        if chars.count > 3 {
            let after = chars[3]
            guard after == " " || after == "\t" else { return nil }
        }
        let checked = chars[1] != " "
        var contentIdx = 3
        while contentIdx < chars.count, chars[contentIdx] == " " || chars[contentIdx] == "\t" { contentIdx += 1 }
        let remainder = String(chars[contentIdx...])
        let label = trimmed(remainder)
        return (checked, label, line.steppable && !label.isEmpty ? line.number : nil, remainder)
    }

    // MARK: - Paragraphs

    private mutating func paragraph(_ lines: [SourceLine], from start: Int) -> (Block, Int) {
        var parts: [String] = []
        var j = start
        var headingLevel: Int?
        while j < lines.count {
            let line = lines[j]
            let text = line.text
            if trimmed(text).isEmpty { break }
            if line.lazy {
                parts.append(trimmed(text))
                j += 1
                continue
            }
            if !parts.isEmpty {
                if let level = setextUnderline(text) {
                    headingLevel = level
                    j += 1
                    break
                }
                if thematicBreak(text) { break }
                if tableStart(lines, at: j) { break }
                if startsBlock(text, interruptingParagraph: true) { break }
                if leadingWhitespace(text).columns >= 4 {
                    parts.append(trimmed(text))
                    j += 1
                    continue
                }
            }
            parts.append(trimmed(text))
            j += 1
        }
        let content = parts.joined(separator: "\n")
        if let headingLevel {
            return (.heading(level: headingLevel, text: content), j)
        }
        return (.paragraph(content), j)
    }

    /// Whether the text begins a block that ends a paragraph (or, for a lazy continuation, a block at all).
    private func startsBlock(_ text: String, interruptingParagraph: Bool = false) -> Bool {
        if quoteRest(text) != nil { return true }
        if fenceOpen(text) != nil { return true }
        if atxHeading(text) != nil { return true }
        if thematicBreak(text) { return true }
        if detailsOpen(text) { return true }
        if let marker = listMarker(text) {
            if interruptingParagraph { return marker.interruptsParagraph && !trimmed(marker.content).isEmpty }
            return true
        }
        return false
    }

    private func startsBlockForLazy(_ text: String) -> Bool {
        if quoteRest(text) != nil { return true }
        if fenceOpen(text) != nil { return true }
        if atxHeading(text) != nil { return true }
        if thematicBreak(text) { return true }
        if detailsOpen(text) { return true }
        if let marker = listMarker(text), marker.interruptsParagraph, !trimmed(marker.content).isEmpty { return true }
        return false
    }

    /// Whether the lines gathered so far end in an open paragraph (so a lazy continuation line may join it), kept as
    /// they come: one reading of the lines in all, not a scan of every line gathered so far for each new one (which
    /// takes time in the square of a long quote's lines).
    private struct ParagraphTail {
        let parser: MarkdownParser
        private var fence: FenceOpen?
        private var open = false

        mutating func append(_ text: String) {
            if let f = fence {
                if parser.fenceCloses(text, open: f) { fence = nil; open = false }
                return
            }
            if let f = parser.fenceOpen(text) { fence = f; open = false; return }
            if parser.trimmed(text).isEmpty { open = false; return }
            if parser.atxHeading(text) != nil || parser.thematicBreak(text) { open = false; return }
            if let marker = parser.listMarker(text) {
                open = !parser.trimmed(marker.content).isEmpty
                return
            }
            if let rest = parser.quoteRest(text) {
                open = !parser.trimmed(rest).isEmpty
                return
            }
            open = true
        }

        var endsInParagraph: Bool { fence == nil && open }
    }

    // MARK: - Helpers

    fileprivate func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    private func leadingWhitespace(_ text: String) -> (columns: Int, count: Int) {
        var columns = 0
        var count = 0
        for ch in text {
            if ch == " " { columns += 1; count += 1 }
            else if ch == "\t" { columns += 4 - (columns % 4); count += 1 }
            else { break }
        }
        return (columns, count)
    }

    private func stripColumns(_ text: String, _ columns: Int) -> String {
        var removed = 0
        var index = text.startIndex
        var extra = 0
        while index < text.endIndex, removed < columns {
            let ch = text[index]
            if ch == " " {
                removed += 1
                index = text.index(after: index)
            } else if ch == "\t" {
                let width = 4 - (removed % 4)
                if removed + width <= columns {
                    removed += width
                    index = text.index(after: index)
                } else {
                    extra = removed + width - columns
                    removed = columns
                    index = text.index(after: index)
                }
            } else {
                break
            }
        }
        return String(repeating: " ", count: extra) + String(text[index...])
    }
}

// MARK: - Inline markup

/// The HTML tags whose inline look the app draws natively, and their marker characters in the inline source passed to
/// AttributedString: private-use characters that survive its parser and are turned into attributes afterwards.
nonisolated enum InlineTag: Int, CaseIterable, Sendable {
    case kbd, sub, sup, u, s, mark, small, bold, italic, code

    static let openBase = 0xE000
    static let closeBase = 0xE040

    var open: Character { Character(UnicodeScalar(InlineTag.openBase + rawValue)!) }
    var close: Character { Character(UnicodeScalar(InlineTag.closeBase + rawValue)!) }

    static func marker(_ character: Character) -> (tag: InlineTag, close: Bool)? {
        guard character.unicodeScalars.count == 1, let value = character.unicodeScalars.first?.value else { return nil }
        if value >= UInt32(openBase) && value < UInt32(openBase) + UInt32(allCases.count) {
            return (allCases[Int(value) - openBase], false)
        }
        if value >= UInt32(closeBase) && value < UInt32(closeBase) + UInt32(allCases.count) {
            return (allCases[Int(value) - closeBase], true)
        }
        return nil
    }
}

nonisolated enum MarkdownInline {
    /// The source with images as links (as Pi Roam's answers draw them), GitHub's inline HTML as marker characters the
    /// renderer styles (links as Markdown links, a tag Pim draws as its content dropped), comments dropped and br as a
    /// line break. Code spans, backslash escapes and a single `~` (strikethrough is `~~` only, as Elanor reads it)
    /// stay as written.
    static func transform(_ source: String) -> String {
        let chars = Array(source)
        var out = ""
        var i = 0
        var stack: [InlineTag] = []
        var links: [(href: String, start: Int)] = []
        let anchorCloses = anchorClosePositions(chars)
        while i < chars.count {
            let ch = chars[i]
            if ch == "\u{60}" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "\u{60}" { run += 1 }
                if let end = backtickClose(chars, from: i + run, length: run) {
                    out.append(contentsOf: chars[i..<end])
                    i = end
                } else {
                    out.append(contentsOf: chars[i..<(i + run)])
                    i += run
                }
                continue
            }
            if ch == "\\", i + 1 < chars.count {
                out.append(ch)
                out.append(chars[i + 1])
                i += 2
                continue
            }
            if ch == "~" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "~" { run += 1 }
                if run == 1 {
                    out += "\\~"
                } else {
                    out.append(contentsOf: Array(repeating: "~", count: run))
                }
                i += run
                continue
            }
            if ch == "!", i + 1 < chars.count, chars[i + 1] == "[" {
                if let image = parseImage(chars, at: i) {
                    out += image.replacement
                    i = image.end
                    continue
                }
            }
            if ch == "<" {
                if let html = parseHTML(chars, at: i, stack: &stack, links: &links, out: &out, anchorCloses: anchorCloses) {
                    out += html.replacement
                    i = html.end
                    continue
                }
                if let end = autolinkEnd(chars, at: i) {
                    // An autolink (`<https://…>`, `<a@b.c>`) stays exactly as written, a single ~ included.
                    out.append(contentsOf: chars[i..<end])
                    i = end
                    continue
                }
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    private static func backtickClose(_ chars: [Character], from start: Int, length: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "\u{60}" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "\u{60}" { run += 1 }
                if run == length { return i + run }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func parseImage(_ chars: [Character], at start: Int) -> (replacement: String, end: Int)? {
        var i = start + 2
        var label = ""
        var depth = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count {
                label.append(ch)
                label.append(chars[i + 1])
                i += 2
                continue
            }
            if ch == "[" { depth += 1 }
            if ch == "]" {
                if depth == 0 { break }
                depth -= 1
            }
            label.append(ch)
            i += 1
        }
        guard i < chars.count, chars[i] == "]", i + 1 < chars.count, chars[i + 1] == "(" else { return nil }
        var j = i + 2
        var parenDepth = 1
        var insideAngle = false
        var content = ""
        while j < chars.count {
            let ch = chars[j]
            if ch == "\\", j + 1 < chars.count {
                content.append(ch)
                content.append(chars[j + 1])
                j += 2
                continue
            }
            if ch == "<", trimmed(content).isEmpty {
                insideAngle = true
                content.append(ch)
                j += 1
                continue
            }
            if ch == ">", insideAngle {
                insideAngle = false
                content.append(ch)
                j += 1
                continue
            }
            if !insideAngle {
                if ch == "(" { parenDepth += 1; content.append(ch); j += 1; continue }
                if ch == ")" {
                    parenDepth -= 1
                    if parenDepth == 0 { j += 1; break }
                    content.append(ch)
                    j += 1
                    continue
                }
            }
            content.append(ch)
            j += 1
        }
        guard parenDepth == 0 else { return nil }
        let trimmedContent = trimmed(content)
        var destination = ""
        if trimmedContent.hasPrefix("<") {
            if let close = trimmedContent.firstIndex(of: ">") {
                destination = String(trimmedContent[trimmedContent.index(after: trimmedContent.startIndex)..<close])
            }
        } else {
            destination = String(trimmedContent.prefix { $0 != " " && $0 != "\t" })
        }
        guard !destination.isEmpty else { return nil }
        let alt = trimmed(label)
        let name = alt.isEmpty ? destination : alt
        let safe = name.replacingOccurrences(of: "]", with: "\\]").replacingOccurrences(of: "[", with: "\\[")
        return ("[\(safe)](\(destination))", j)
    }

    private struct HTMLTag {
        var name: String
        var closing: Bool
        var selfClosing: Bool
        var attributes: String
        var end: Int
    }

    private static func htmlTag(_ chars: [Character], at start: Int) -> HTMLTag? {
        guard start < chars.count, chars[start] == "<" else { return nil }
        var i = start + 1
        var closing = false
        if i < chars.count, chars[i] == "/" { closing = true; i += 1 }
        let nameStart = i
        while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "-" { i += 1 }
        guard i > nameStart else { return nil }
        let name = String(chars[nameStart..<i]).lowercased()
        guard i < chars.count, chars[i].isWhitespace || chars[i] == ">" || chars[i] == "/" else { return nil }
        let attrStart = i
        var quote: Character?
        while i < chars.count {
            let ch = chars[i]
            if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == ">" {
                let attrs = trimmed(String(chars[attrStart..<i]))
                let selfClosing = attrs.hasSuffix("/")
                return HTMLTag(name: name, closing: closing, selfClosing: selfClosing, attributes: attrs, end: i + 1)
            }
            i += 1
        }
        return nil
    }

    private static func parseHTML(_ chars: [Character], at start: Int, stack: inout [InlineTag], links: inout [(href: String, start: Int)], out: inout String, anchorCloses: [Int]) -> (replacement: String, end: Int)? {
        if start + 3 < chars.count, chars[start + 1] == "!", chars[start + 2] == "-", chars[start + 3] == "-" {
            var i = start + 4
            while i + 2 < chars.count {
                if chars[i] == "-", chars[i + 1] == "-", chars[i + 2] == ">" { return ("", i + 3) }
                i += 1
            }
            return ("", chars.count)
        }
        guard let tag = htmlTag(chars, at: start) else { return nil }
        if tag.name == "br", !tag.closing {
            return ("\n", tag.end)
        }
        if tag.name == "img", !tag.closing {
            let src = attribute(tag.attributes, "src") ?? ""
            guard !src.isEmpty else { return nil }
            let alt = attribute(tag.attributes, "alt") ?? ""
            let name = alt.isEmpty ? src : alt
            let safe = name.replacingOccurrences(of: "]", with: "\\]").replacingOccurrences(of: "[", with: "\\[")
            return ("[\(safe)](\(src))", tag.end)
        }
        if tag.name == "picture", !tag.closing {
            let tail = String(chars[tag.end...])
            guard let closeRange = tail.range(of: "</picture>", options: [.caseInsensitive]) else { return nil }
            let inside = String(tail[..<closeRange.lowerBound])
            let insideChars = Array(inside)
            var k = 0
            while k < insideChars.count {
                if insideChars[k] == "<" {
                    if let inner = htmlTag(insideChars, at: k), inner.name == "img", !inner.closing {
                        let src = attribute(inner.attributes, "src") ?? ""
                        if !src.isEmpty {
                            let alt = attribute(inner.attributes, "alt") ?? ""
                            let name = alt.isEmpty ? src : alt
                            let safe = name.replacingOccurrences(of: "]", with: "\\]").replacingOccurrences(of: "[", with: "\\[")
                            let consumed = tail.distance(from: tail.startIndex, to: closeRange.upperBound)
                            return ("[\(safe)](\(src))", tag.end + consumed)
                        }
                    }
                }
                k += 1
            }
            return nil
        }
        if tag.name == "a" {
            // A link becomes a Markdown link: Pi Roam's page draws `<a href>` the same, and the same link policy
            // (web and mail only) then applies to it. A link left open is swallowed, never shown as a bracket.
            if tag.closing {
                guard let link = links.popLast(), !link.href.isEmpty else { return ("", tag.end) }
                escapeBracketText(&out, from: link.start)
                return ("](\(linkDestination(link.href)))", tag.end)
            }
            guard !tag.selfClosing, let lastClose = anchorCloses.last, lastClose >= tag.end else { return ("", tag.end) }
            let href = (attribute(tag.attributes, "href") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            links.append((href, out.count + (href.isEmpty ? 0 : 1)))
            return (href.isEmpty ? "" : "[", tag.end)
        }
        let mapped: InlineTag?
        switch tag.name {
        case "kbd": mapped = .kbd
        case "sub": mapped = .sub
        case "sup": mapped = .sup
        case "u", "ins": mapped = .u
        case "s", "del", "strike": mapped = .s
        case "mark": mapped = .mark
        case "small": mapped = .small
        case "b", "strong": mapped = .bold
        case "i", "em": mapped = .italic
        case "code": mapped = .code
        default: mapped = nil
        }
        guard let inline = mapped else {
            // GitHub's other allowed tags (elanor's `githubTags`: div, pre, table, span, …) draw as their content on
            // Pi Roam's page: the tag goes, the words inside stay.
            return htmlContainerTags.contains(tag.name) ? ("", tag.end) : nil
        }
        guard !tag.selfClosing else { return ("", tag.end) }
        if tag.closing {
            // A closer for an outer tag closes the tags opened inside it first; an unmatched closer is swallowed.
            guard let found = stack.lastIndex(of: inline) else { return ("", tag.end) }
            var out = ""
            for open in stack[found...].reversed() { out.append(open.close) }
            stack.removeSubrange(found...)
            return (out, tag.end)
        }
        stack.append(inline)
        return (String(inline.open), tag.end)
    }

    /// Positions of closing </a> tags in the text, outside code spans and backslash escapes: an opening <a> then
    /// knows in O(1) whether a close stands later (no rescan of the tail for each one), and a `</a>` written inside
    /// a code span does not count as one.
    private static func anchorClosePositions(_ chars: [Character]) -> [Int] {
        var out: [Int] = []
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\u{60}" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "\u{60}" { run += 1 }
                if let end = backtickClose(chars, from: i + run, length: run) { i = end } else { i += run }
                continue
            }
            if ch == "\\", i + 1 < chars.count { i += 2; continue }
            if ch == "<", i + 2 < chars.count, chars[i + 1] == "/", chars[i + 2] == "a" || chars[i + 2] == "A" {
                var j = i + 3
                while j < chars.count, chars[j] == " " || chars[j] == "\t" { j += 1 }
                if j < chars.count, chars[j] == ">" {
                    out.append(i)
                    i = j + 1
                    continue
                }
            }
            i += 1
        }
        return out
    }

    /// Escapes `]` in the words a `<a href>` holds, so a plain bracket in them stays the link's text; a code span,
    /// an already escaped bracket and a Markdown link's own `]` (`](…)`, `][…]`) are left as they are.
    private static func escapeBracketText(_ out: inout String, from start: Int) {
        guard start >= 0, start <= out.count else { return }
        let index = out.index(out.startIndex, offsetBy: start)
        let chars = Array(out[index...])
        guard chars.contains("]") else { return }
        var escaped = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\u{60}" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "\u{60}" { run += 1 }
                if let end = backtickClose(chars, from: i + run, length: run) {
                    escaped.append(contentsOf: chars[i..<end])
                    i = end
                    continue
                }
            }
            if ch == "\\", i + 1 < chars.count {
                escaped.append(ch)
                escaped.append(chars[i + 1])
                i += 2
                continue
            }
            if ch == "]" {
                let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
                if next != "(" && next != "[" { escaped.append("\\") }
                escaped.append(ch)
                i += 1
                continue
            }
            escaped.append(ch)
            i += 1
        }
        out = String(out[..<index]) + escaped
    }

    /// The end of an autolink (`<https://…>`, `<a@b.c>`) starting at `<`, or nil: its text stays exactly as written.
    private static func autolinkEnd(_ chars: [Character], at start: Int) -> Int? {
        guard start + 2 < chars.count, chars[start] == "<" else { return nil }
        var i = start + 1
        while i < chars.count, i - start <= 2_048 {
            let ch = chars[i]
            if ch == ">" {
                guard i > start + 1 else { return nil }
                let inner = chars[(start + 1)..<i]
                if inner.contains(where: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "<" }) { return nil }
                guard inner.contains(":") || inner.contains("@") else { return nil }
                return i + 1
            }
            if ch == " " || ch == "\t" || ch == "\n" || ch == "<" { return nil }
            i += 1
        }
        return nil
    }

    /// GitHub's allowed HTML tags that Pim draws as their content (the elements of elanor's `githubTags` that are
    /// not formatting tags, links or images): the tag goes, what it holds stays.
    private static let htmlContainerTags: Set<String> = [
        "abbr", "bdo", "blockquote", "caption", "cite", "dd", "details", "dfn", "div", "dl", "dt",
        "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "li", "ol", "p", "pre", "q",
        "rp", "rt", "ruby", "samp", "source", "span", "summary", "table", "tbody", "td", "tfoot", "th",
        "thead", "time", "tr", "tt", "ul", "var", "wbr",
    ]

    /// A link's destination as Markdown writes it: in angle brackets when it has a space or a parenthesis.
    private static func linkDestination(_ href: String) -> String {
        if href.contains(where: { $0.isWhitespace || $0 == "(" || $0 == ")" || $0 == "<" || $0 == ">" }) {
            return "<" + href.replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E") + ">"
        }
        return href
    }

    static func attribute(_ attributes: String, _ name: String) -> String? {
        let chars = Array(attributes)
        let target = name.lowercased()
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace || chars[i] == "/" { i += 1 }
            let start = i
            while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "-" || chars[i] == "_" { i += 1 }
            if i == start { i += 1; continue }
            let attrName = String(chars[start..<i]).lowercased()
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count, chars[i] == "=" else { continue }
            i += 1
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count else { break }
            var value = ""
            if chars[i] == "\"" || chars[i] == "'" {
                let quote = chars[i]
                i += 1
                while i < chars.count, chars[i] != quote { value.append(chars[i]); i += 1 }
                if i < chars.count { i += 1 }
            } else {
                while i < chars.count, !chars[i].isWhitespace, chars[i] != ">" { value.append(chars[i]); i += 1 }
            }
            if attrName == target { return value }
        }
        return nil
    }

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
}

// MARK: - Quoting

/// Markdown quoted into a message or a composer: Pi Roam's blockquote and quote-text message parts.
nonisolated enum QuoteText {
    /// Markdown as a blockquote: each line > , an empty line > (as Pi Roam's composer writes a quote).
    static func blockquote(_ markdown: String) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let text = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        return text.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
    }

    /// The draft with the markdown quoted into it and a blank line to reply in, as Quote inserts it. With a `limit`,
    /// a quote too long for it is cut short (with an ellipsis) so the draft stays within the length the app keeps:
    /// quoting a long answer must not push the draft past it, where a restart would cut it in the middle.
    static func inserted(_ markdown: String, into draft: String, limit: Int = .max) -> String {
        let full = insert(markdown, into: draft)
        guard full.count > limit else { return full }
        var low = 0
        var high = markdown.count
        var best: String?
        while low <= high {
            let mid = (low + high) / 2
            let prefix = String(markdown.prefix(mid)).trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = prefix.isEmpty ? draft : insert(prefix + "\u{2026}", into: draft)
            if candidate.count <= limit {
                best = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best ?? draft
    }

    private static func insert(_ markdown: String, into draft: String) -> String {
        let quoted = blockquote(markdown)
        guard !quoted.isEmpty else { return draft }
        if draft.isEmpty { return quoted + "\n\n" }
        if draft.hasSuffix("\n\n") { return draft + quoted + "\n\n" }
        if draft.hasSuffix("\n") { return draft + "\n" + quoted + "\n\n" }
        return draft + "\n\n" + quoted + "\n\n"
    }

    /// A quote as a reference shows it: plain text, its lines joined by spaces, without Markdown markers.
    static func plain(_ markdown: String) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var kept: [String] = []
        for line in normalized.components(separatedBy: "\n") {
            if fenceRun(line) != nil { continue }
            var s = line
            s = stripAtx(s)
            s = stripListPrefix(s)
            s = stripQuotes(s)
            kept.append(s)
        }
        let joined = kept.joined(separator: " ")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let text = (try? AttributedString(markdown: joined, options: options)).map { String($0.characters) } ?? joined
        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    enum Part: Equatable {
        case text(String)
        case quote(String)
    }

    /// A message's text in its parts: runs of lines starting with > are quotes (with the marker removed), the rest is
    /// the person's own words. A code fence of the message's own keeps everything to its closing fence as its own.
    static func messageParts(_ text: String) -> [Part] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var parts: [Part] = []
        var lines: [String] = []
        var quoting: Bool?
        var fence: String?
        func close() {
            let whole = lines.joined(separator: "\n")
            let joined = whole.trimmingCharacters(in: .whitespacesAndNewlines)
            if quoting == true, !joined.isEmpty { parts.append(.quote(joined)) }
            else if quoting == false, !joined.isEmpty { parts.append(.text(joined)) }
            lines = []
        }
        for line in normalized.components(separatedBy: "\n") {
            let marker = fenceRun(line)
            if fence == nil, let marker {
                fence = marker
            } else if let open = fence, let marker, closes(marker, open, line) {
                fence = nil
            }
            let quoted = fence == nil && marker == nil && quoteMarker(line) != nil
            if quoted != quoting, (!line.trimmingCharacters(in: .whitespaces).isEmpty || quoting == true) {
                close()
                quoting = quoted
            }
            lines.append(quoted ? (quoteMarker(line) ?? line) : line)
        }
        close()
        return parts
    }

    private static func fenceRun(_ line: String) -> String? {
        var index = line.startIndex
        var spaces = 0
        while index < line.endIndex, line[index] == " ", spaces < 4 {
            index = line.index(after: index)
            spaces += 1
        }
        guard spaces <= 3, index < line.endIndex else { return nil }
        let ch = line[index]
        guard ch == "\u{60}" || ch == "~" else { return nil }
        var end = index
        while end < line.endIndex, line[end] == ch { end = line.index(after: end) }
        let run = String(line[index..<end])
        return run.count >= 3 ? run : nil
    }

    private static func closes(_ marker: String, _ opener: String, _ line: String) -> Bool {
        guard let first = marker.first, let openFirst = opener.first, first == openFirst, marker.count >= opener.count else { return false }
        return line.trimmingCharacters(in: .whitespaces) == marker
    }

    /// The line after its quote marker (up to three spaces, then > and one optional space), when it has one.
    private static func quoteMarker(_ line: String) -> String? {
        let chars = Array(line)
        var i = 0
        while i < chars.count, i < 4, chars[i] == " " { i += 1 }
        guard i <= 3, i < chars.count, chars[i] == ">" else { return nil }
        i += 1
        if i < chars.count, chars[i] == " " { i += 1 }
        return String(chars[i...])
    }

    private static func stripQuotes(_ line: String) -> String {
        var s = line
        while let rest = quoteMarker(s) { s = rest }
        return s
    }

    private static func stripAtx(_ line: String) -> String {
        let chars = Array(line)
        var i = 0
        while i < chars.count, chars[i] == " ", i < 4 { i += 1 }
        guard i <= 3 else { return line }
        var level = 0
        var k = i
        while k < chars.count, chars[k] == "#", level < 6 { level += 1; k += 1 }
        guard level > 0, k < chars.count, chars[k] == " " || chars[k] == "\t" else { return line }
        while k < chars.count, chars[k] == " " || chars[k] == "\t" { k += 1 }
        return String(chars[k...])
    }

    private static func stripListPrefix(_ line: String) -> String {
        let chars = Array(line)
        var i = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        guard i < chars.count else { return line }
        var markerEnd = i
        if chars[markerEnd] == "-" || chars[markerEnd] == "+" || chars[markerEnd] == "*" {
            markerEnd += 1
        } else {
            var digits = 0
            while markerEnd < chars.count, chars[markerEnd].isNumber { digits += 1; markerEnd += 1 }
            guard digits > 0, markerEnd < chars.count, chars[markerEnd] == "." || chars[markerEnd] == ")" else { return line }
            markerEnd += 1
        }
        guard markerEnd < chars.count, chars[markerEnd] == " " || chars[markerEnd] == "\t" else { return line }
        while markerEnd < chars.count, chars[markerEnd] == " " || chars[markerEnd] == "\t" { markerEnd += 1 }
        if markerEnd + 2 < chars.count, chars[markerEnd] == "[", chars[markerEnd + 2] == "]",
           chars[markerEnd + 1] == " " || chars[markerEnd + 1] == "x" || chars[markerEnd + 1] == "X" {
            var after = markerEnd + 3
            guard after < chars.count, chars[after] == " " || chars[after] == "\t" else { return line }
            while after < chars.count, chars[after] == " " || chars[after] == "\t" { after += 1 }
            markerEnd = after
        }
        return String(chars[markerEnd...])
    }
}
