import GenuiKit
import SwiftUI

/// An answer's Markdown: headings, lists, quotes, code blocks, and inline styles by the system's own parser.
/// A wide table scrolls sideways; a ```mermaid block is drawn as a diagram when it can be (`DiagramView`), and a
/// ```dsh-ui block is drawn as Pi Roam's Generative UI (`GenuiView`, from GenuiKit).
struct MarkdownText: View {
    private let blocks: [Block]
    private let onStep: ((OpenStep, Bool) -> Void)?
    private let settled: Bool

    /// `onStep` checks a step off or opens it again; without it, checkboxes only show. `settled` is false while the
    /// answer is still being written, which keeps a half-written genui fence as quiet code.
    init(_ source: String, onStep: ((OpenStep, Bool) -> Void)? = nil, settled: Bool = true) {
        self.onStep = onStep
        self.settled = settled
        blocks = Block.parse(source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text): Text(inline(text)).lineSpacing(3)
                case .heading(let level, let text): Text(inline(text)).font(level == 1 ? .pi(.title2).bold() : .pi(.headline).weight(.semibold)).padding(.top, 4)
                case .item(let marker, let depth, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(marker).foregroundStyle(.secondary).monospacedDigit()
                        Text(inline(text)).lineSpacing(3)
                    }
                    .padding(.leading, CGFloat(depth) * 18)
                case .step(let step, let done, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        CheckBox(done: done, label: step.text) { onStep?(step, !done) }
                            .disabled(onStep == nil)
                        Text(inline(step.text)).foregroundStyle(done ? .secondary : .primary).strikethrough(done)
                    }
                    .padding(.leading, CGFloat(depth) * 22 - 11)
                    .padding(.vertical, -6)
                case .table(let rows):
                    ScrollView(.horizontal) {
                        Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                GridRow {
                                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                        Text(inline(cell)).fontWeight(index == 0 ? .semibold : nil).frame(maxWidth: 240, alignment: .leading)
                                    }
                                }
                                if index < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
                            }
                        }
                        .font(.pi(.subheadline))
                    }
                    .scrollIndicators(.hidden)
                case .quote(let text): Text(inline(text)).italic().foregroundStyle(.secondary).padding(.leading, 14)
                case .code(let code): CodeBlock(code: code)
                case .diagram(let code): DiagramView(code: code)
                case .genui(let raw): GenuiView(raw: raw, settled: settled, theme: .pim)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> AttributedString { inlineMarkdown(text) }
}

/// Bold, code, links and such in one run of text.
nonisolated func inlineMarkdown(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
}

nonisolated enum Block: Equatable {
    case text(String)
    case heading(Int, String)
    case item(marker: String, depth: Int, String)
    /// A checkbox, by its line in the source: what Pi's `step` route takes.
    case step(OpenStep, done: Bool, depth: Int)
    /// Rows of cells, the header first.
    case table([[String]])
    case quote(String)
    case code(String)
    /// A ```mermaid block with its closing fence: a diagram when it can be drawn, its code when it can't.
    case diagram(String)
    /// A `dsh-ui` fence's body: Pi Roam's Generative UI, drawn natively by GenuiKit (`GenuiView`).
    case genui(String)

    static func parse(_ source: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: (language: String, lines: [String])?
        var table: [String] = []
        func endText() {
            if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))) }
            if !table.isEmpty { blocks.append(.table(cells(table))) }
            paragraph = []
            table = []
        }
        for (number, line) in source.components(separatedBy: "\n").enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let open = code {
                    // As Pi Roam's Markdown draws them: only a closed ```mermaid block is a diagram; a `dsh-ui` fence is
                    // Generative UI (even while the answer writes it); anything else stays code.
                    blocks.append(fenced(open.language, open.lines.joined(separator: "\n")))
                    code = nil
                } else {
                    endText()
                    code = (String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces), [])
                }
            } else if var open = code {
                open.lines.append(line)
                code = open
            } else if trimmed.isEmpty {
                endText()
            } else if trimmed.hasPrefix("|") {
                if table.isEmpty { endText() }
                table.append(trimmed)
            } else if let match = trimmed.wholeMatch(of: /(#{1,6})\s+(.+)/) {
                endText()
                blocks.append(.heading(match.1.count, String(match.2)))
            } else if let match = line.wholeMatch(of: /(\s*)(?:[-*+]|\d+[.)])\s+\[([ xX])\]\s+(.+?)\s*/) {
                endText()
                let step = OpenStep(line: number, text: String(match.3))
                blocks.append(.step(step, done: match.2 != " ", depth: min(match.1.count / 2, 4)))
            } else if let match = line.wholeMatch(of: /(\s*)([-*+]|\d+[.)])\s+(.+)/) {
                endText()
                let marker = match.2.first?.isNumber == true ? String(match.2) : "•"
                blocks.append(.item(marker: marker, depth: min(match.1.count / 2, 4), String(match.3)))
            } else if trimmed.hasPrefix("> ") {
                endText()
                blocks.append(.quote(String(trimmed.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        // An answer still being written may end inside a code block.
        if let code { blocks.append(fenced(code.language, code.lines.joined(separator: "\n"), closed: false)) }
        endText()
        return blocks
    }

    /// A fenced block by its language: a `dsh-ui` fence is a Generative UI block, a closed ```mermaid block is a
    /// diagram, anything else stays code.
    private static func fenced(_ language: String, _ body: String, closed: Bool = true) -> Block {
        if GenuiFence.isGenui(language: language) { return .genui(body) }
        if closed, fenceWord(language) == "mermaid" { return .diagram(body) }
        return .code(body)
    }

    /// A table's cells, without the line under its header.
    private static func cells(_ lines: [String]) -> [[String]] {
        lines
            .filter { $0.contains { !"|-: ".contains($0) } }
            .map { $0.trimmingCharacters(in: ["|"]).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    /// The first word of a fence's info string (`mermaid` in ```mermaid): the language, as Pi Roam's Markdown reads it.
    private static func fenceWord(_ info: String) -> String {
        info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
    }
}

/// A code block, and the source of a diagram that couldn't be drawn.
struct CodeBlock: View {
    let code: String

    var body: some View {
        ScrollView(.horizontal) { Text(code).font(.footnote.monospaced()).padding(12) }
            .scrollIndicators(.hidden)
            .background(.fill.quaternary, in: .rect(cornerRadius: 10))
    }
}
