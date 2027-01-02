import GenuiKit
import SwiftUI
import UIKit

/// An answer's Markdown, drawn as Pi Roam's page draws it (elanor-markdown): CommonMark's blocks and GitHub's tables,
/// task lists and strikethrough. A wide table scrolls sideways; a closed mermaid block is a diagram when Pele can draw
/// it (DiagramView), and a dsh-ui block is Pi Roam's Generative UI (GenuiKit's GenuiView, in the app's theme).
struct MarkdownText: View {
    private let blocks: [Block]
    private let onStep: ((OpenStep, Bool) -> Void)?
    private let settled: Bool
    private let selectable: Bool
    private let itemID: String?
    private let onGenuiAction: GenuiActionHandler?
    @State private var genuiLinks = GenuiLinks()

    /// onStep checks a step off or opens it again; without it, checkboxes tick in place. settled is false while the
    /// answer is still being written, which keeps a half-written genui fence as quiet code. selectable is false where
    /// a long press opens the message's tools instead of selecting the text in place. itemID and onGenuiAction wire
    /// a `dsh-ui` block's controls: its items key their state by the item and fence, and a press becomes the person's
    /// message; without a handler (a preview, a document) the blocks draw read-only.
    init(
        _ source: String,
        selectable: Bool = true,
        onStep: ((OpenStep, Bool) -> Void)? = nil,
        settled: Bool = true,
        itemID: String? = nil,
        onGenuiAction: GenuiActionHandler? = nil
    ) {
        self.onStep = onStep
        self.settled = settled
        self.selectable = selectable
        self.itemID = itemID
        self.onGenuiAction = onGenuiAction
        blocks = Block.parse(source)
    }

    var body: some View {
        BlockStack(blocks: blocks, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
            .environment(\.markdownSettled, settled)
            .environment(\.markdownSelectable, selectable)
            .selectableText(selectable)
            .frame(maxWidth: .infinity, alignment: .leading)
            .genuiOpenLink(genuiLinks.handler)
            .alert("Can’t open this file", isPresented: Binding(
                get: { genuiLinks.unopened != nil },
                set: { if !$0 { genuiLinks.unopened = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(genuiLinks.unopened.map { "Pim can’t open \($0) from a block yet." } ?? "")
            }
    }
}

private struct MarkdownSelectableKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether a Markdown answer's text selects in place; false where a long press opens the message's tools.
    var markdownSelectable: Bool {
        get { self[MarkdownSelectableKey.self] }
        set { self[MarkdownSelectableKey.self] = newValue }
    }
}

extension View {
    /// Selectable when `enabled`; `.textSelection` takes a type, not a flag.
    @ViewBuilder func selectableText(_ enabled: Bool) -> some View {
        if enabled { textSelection(.enabled) } else { textSelection(.disabled) }
    }
}

private struct MarkdownSettledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether a Markdown answer is finished: a half-written genui fence stays code until it is.
    var markdownSettled: Bool {
        get { self[MarkdownSettledKey.self] }
        set { self[MarkdownSettledKey.self] = newValue }
    }
}

/// Blocks one under another with the air between them: the answer itself, a quote's paragraphs, a list item's.
struct BlockStack: View {
    let blocks: [Block]
    var spacing: CGFloat = 12
    var onStep: ((OpenStep, Bool) -> Void)?
    /// The answer item a `dsh-ui` block sits in, and where its presses go.
    var itemID: String? = nil
    var onGenuiAction: GenuiActionHandler? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                BlockView(block: block, index: index, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
            }
        }
    }
}

private struct BlockView: View {
    let block: Block
    /// Its place among the blocks, part of a `dsh-ui` block's state key beside its content hash.
    var index = 0
    var onStep: ((OpenStep, Bool) -> Void)?
    var itemID: String? = nil
    var onGenuiAction: GenuiActionHandler? = nil
    @Environment(\.markdownSettled) private var settled

    var body: some View {
        switch block {
        case .paragraph(let text):
            InlineText(text).lineSpacing(3)
        case .heading(let level, let text):
            InlineText(text)
                .font(headingFont(level))
                .padding(.top, 4)
        case .thematicBreak:
            Divider().padding(.vertical, 2)
        case .quote(let children):
            BlockquoteView {
                BlockStack(blocks: children, spacing: 8, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
            }
        case .list(let list):
            MarkdownListView(list: list, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
        case .table(let table):
            MarkdownTableView(table: table)
        case .code(let info):
            CodeBlock(code: info.code, language: info.open ? nil : info.language, open: info.open)
        case .diagram(let code):
            DiagramView(code: code)
        case .genui(let raw):
            GenuiView(raw: raw, settled: settled, theme: .pim, itemID: itemID, fenceIndex: index, onAction: onGenuiAction)
        case .details(let summary, let blocks, let open):
            MarkdownDetailsView(summary: summary, blocks: blocks, open: open, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
        }
    }

    /// Pi Roam draws an answer's headings below the page title: h1 is its h2, each the next, the last sizes the same.
    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .pi(.title2).bold()
        case 2: .pi(.title3).weight(.semibold)
        case 3: .pi(.headline).weight(.semibold)
        case 4: .pi(.subheadline).weight(.semibold)
        default: .pi(.footnote).weight(.semibold)
        }
    }
}

/// A blockquote as Elanor draws it: the text right of a large opening quote mark, in the answer's own face.
struct BlockquoteView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.leading, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                Text("\u{201C}")
                    .font(.system(size: 32, weight: .semibold, design: .serif))
                    .foregroundStyle(.secondary)
                    .offset(x: -2, y: -7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

private struct MarkdownListView: View {
    let list: ListBlock
    var onStep: ((OpenStep, Bool) -> Void)?
    var itemID: String? = nil
    var onGenuiAction: GenuiActionHandler? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: list.loose ? 8 : 5) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                MarkdownListItemView(item: item, marker: marker(index), loose: list.loose, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
            }
        }
    }

    private func marker(_ index: Int) -> String {
        list.ordered ? "\(list.start + index)." : "\u{2022}"
    }
}

private struct MarkdownListItemView: View {
    let item: ListItem
    let marker: String
    let loose: Bool
    var onStep: ((OpenStep, Bool) -> Void)?
    var itemID: String? = nil
    var onGenuiAction: GenuiActionHandler? = nil

    var body: some View {
        if let task = item.task {
            HStack(alignment: .top, spacing: 8) {
                TaskCheckbox(task: task, onStep: onStep)
                itemBlocks
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.pi(.body))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(minWidth: 14, alignment: .trailing)
                itemBlocks
            }
        }
    }

    private var itemBlocks: some View {
        BlockStack(blocks: item.blocks, spacing: loose ? 8 : 4, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A task list's checkbox: a document's step goes through onStep (Pi's step route); an answer's ticks in place.
private struct TaskCheckbox: View {
    let task: TaskItem
    var onStep: ((OpenStep, Bool) -> Void)?
    @State private var local: Bool?

    private var done: Bool { local ?? task.checked }

    var body: some View {
        Button(action: toggle) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(width: 22, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: done) { _, now in now }
        .accessibilityLabel(task.label.isEmpty ? "Checkbox" : task.label)
        .accessibilityValue(done ? "Done" : "Not done")
    }

    private func toggle() {
        if let onStep, let line = task.line {
            onStep(OpenStep(line: line, text: task.label), !done)
        } else {
            local = !done
        }
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 8) {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                            InlineText(cell)
                                .fontWeight(index == 0 ? .semibold : nil)
                                .multilineTextAlignment(textAlignment(column))
                                .frame(maxWidth: 260, alignment: frameAlignment(column))
                                .gridColumnAlignment(gridAlignment(column))
                        }
                    }
                    if index == 0, table.rows.count > 1 {
                        Divider()
                            .gridCellUnsizedAxes(.horizontal)
                            .gridCellColumns(max(1, table.alignments.count))
                    }
                }
            }
            .font(.pi(.subheadline))
        }
        .scrollIndicators(.hidden)
    }

    private func alignment(_ column: Int) -> MarkdownTable.Alignment? {
        column < table.alignments.count ? table.alignments[column] : nil
    }

    private func frameAlignment(_ column: Int) -> Alignment {
        switch alignment(column) {
        case .center: .center
        case .end: .trailing
        default: .leading
        }
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch alignment(column) {
        case .center: .center
        case .end: .trailing
        default: .leading
        }
    }

    private func gridAlignment(_ column: Int) -> HorizontalAlignment {
        switch alignment(column) {
        case .center: .center
        case .end: .trailing
        default: .leading
        }
    }
}

/// GitHub's details/summary HTML as a disclosure, closed unless its tag says open.
private struct MarkdownDetailsView: View {
    let summary: String?
    let blocks: [Block]
    let onStep: ((OpenStep, Bool) -> Void)?
    let itemID: String?
    let onGenuiAction: GenuiActionHandler?
    @State private var expanded: Bool

    init(summary: String?, blocks: [Block], open: Bool, onStep: ((OpenStep, Bool) -> Void)?, itemID: String? = nil, onGenuiAction: GenuiActionHandler? = nil) {
        self.summary = summary
        self.blocks = blocks
        self.onStep = onStep
        self.itemID = itemID
        self.onGenuiAction = onGenuiAction
        _expanded = State(initialValue: open)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            BlockStack(blocks: blocks, spacing: 8, onStep: onStep, itemID: itemID, onGenuiAction: onGenuiAction)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            InlineText(summary.flatMap { $0.isEmpty ? nil : $0 } ?? "Details")
                .font(.pi(.subheadline).weight(.medium))
        }
        .padding(12)
        .background(.fill.quaternary.opacity(0.7), in: .rect(cornerRadius: 10))
    }
}

/// How a boxed inline run looks: a keycap for `<kbd>`, a soft chip for code.
nonisolated enum InlineBoxStyle: Hashable, Sendable {
    case keycap
    case code
}

/// Marks a run of inline text for `InlineBoxRenderer`: it draws the keycap or code chip behind that run.
nonisolated struct InlineBoxAttribute: TextAttribute, Hashable {
    let style: InlineBoxStyle
}

/// Draws inline text and, behind keycap and code runs, the rounded fill (and border, for a keycap) Pi Roam's page gives
/// elanor's `KeyboardKey` and `InlineCode`: a keycap key is monospaced, padded and outlined; code sits on a soft chip.
nonisolated struct InlineBoxRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let box = run[InlineBoxAttribute.self] else {
                    context.draw(run)
                    continue
                }
                let bounds = run.typographicBounds.rect
                switch box.style {
                case .keycap:
                    let path = Path(roundedRect: bounds.insetBy(dx: -2.5, dy: -1.5), cornerRadius: 4.5)
                    context.fill(path, with: .color(Color(uiColor: .tertiarySystemFill)))
                    context.stroke(path, with: .color(Color(uiColor: .separator)), lineWidth: 1)
                case .code:
                    let path = Path(roundedRect: bounds.insetBy(dx: -2, dy: -0.5), cornerRadius: 3.5)
                    context.fill(path, with: .color(Color(uiColor: .secondarySystemFill)))
                }
                context.draw(run)
            }
        }
    }
}

/// One run of inline text, drawn as Pi Roam's answers draw it: images as links to what they name, web and mail
/// addresses linkable (a path stays its words), GitHub's formatting tags drawn natively, keycaps and inline code as
/// rounded chips. Plain text draws without the box renderer.
struct InlineText: View {
    private let styled: (markdown: AttributedString, boxes: [InlineBoxStyle?])

    init(_ source: String) {
        styled = inlineStyled(source)
    }

    var body: some View {
        let text = inlineText(styled)
        if styled.boxes.contains(where: { $0 != nil }) {
            text.textRenderer(InlineBoxRenderer())
        } else {
            text
        }
    }
}

/// The inline source as styled Markdown, with one entry per character saying whether it is a keycap or code chip.
nonisolated func inlineStyled(_ text: String) -> (markdown: AttributedString, boxes: [InlineBoxStyle?]) {
    let source = MarkdownInline.transform(text)
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    let parsed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
    return styledInline(parsed)
}

nonisolated func inlineMarkdown(_ text: String) -> AttributedString {
    inlineStyled(text).markdown
}

/// The styled inline text as a SwiftUI `Text`, each keycap or code run marked with `InlineBoxAttribute` so the box
/// renderer draws its chip behind it.
private nonisolated func inlineText(_ styled: (markdown: AttributedString, boxes: [InlineBoxStyle?])) -> Text {
    let attr = styled.markdown
    let boxes = styled.boxes
    guard attr.characters.count == boxes.count, boxes.contains(where: { $0 != nil }) else { return Text(attr) }
    var result = Text("")
    var offset = 0
    while offset < boxes.count {
        let box = boxes[offset]
        var end = offset + 1
        while end < boxes.count, boxes[end] == box { end += 1 }
        let start = attr.characters.index(attr.startIndex, offsetBy: offset)
        let finish = attr.characters.index(attr.startIndex, offsetBy: end)
        let slice = AttributedString(attr[start..<finish])
        let piece = box.map { Text(slice).customAttribute(InlineBoxAttribute(style: $0)) } ?? Text(slice)
        result = Text("\(result)\(piece)")
        offset = end
    }
    return result
}

private nonisolated func styledInline(_ parsed: AttributedString) -> (markdown: AttributedString, boxes: [InlineBoxStyle?]) {
    var attr = parsed

    // The HTML tags' marker characters become attributes; the markers themselves go.
    var markers: [(offset: Int, tag: InlineTag, close: Bool)] = []
    var offset = 0
    for character in attr.characters {
        if let marker = InlineTag.marker(character) {
            markers.append((offset, marker.tag, marker.close))
        }
        offset += 1
    }
    var boxes = [InlineBoxStyle?](repeating: nil, count: attr.characters.count - markers.count)
    func markBoxes(_ style: InlineBoxStyle, _ range: Range<AttributedString.Index>, onlyEmpty: Bool = false) {
        let start = attr.characters.distance(from: attr.startIndex, to: range.lowerBound)
        let end = attr.characters.distance(from: attr.startIndex, to: range.upperBound)
        guard start >= 0, end <= boxes.count, start < end else { return }
        for index in start..<end where !onlyEmpty || boxes[index] == nil {
            boxes[index] = style
        }
    }
    if !markers.isEmpty {
        for marker in markers.reversed() {
            let index = attr.characters.index(attr.startIndex, offsetBy: marker.offset)
            attr.characters.remove(at: index)
        }
        var stack: [(tag: InlineTag, at: Int)] = []
        for (index, marker) in markers.enumerated() {
            let at = marker.offset - index
            if marker.close {
                if let found = stack.lastIndex(where: { $0.tag == marker.tag }) {
                    let open = stack[found].at
                    stack.removeSubrange(found...)
                    if at > open {
                        let range = attr.characters.index(attr.startIndex, offsetBy: open)..<attr.characters.index(attr.startIndex, offsetBy: at)
                        if let style = applyTag(marker.tag, to: &attr, range: range) {
                            markBoxes(style, range)
                        }
                    }
                }
            } else {
                stack.append((marker.tag, at))
            }
        }
        // A formatting tag left open runs to the end of the text, as Pi Roam's page reads `<b>unclosed`.
        let textEnd = attr.characters.count
        for entry in stack where entry.at < textEnd {
            let range = attr.characters.index(attr.startIndex, offsetBy: entry.at)..<attr.characters.index(attr.startIndex, offsetBy: textEnd)
            if let style = applyTag(entry.tag, to: &attr, range: range) {
                markBoxes(style, range)
            }
        }
    }

    // Inline code (backticks) in the code face, on a chip the box renderer draws.
    var codeRanges: [Range<AttributedString.Index>] = []
    for run in attr.runs where run.inlinePresentationIntent?.contains(.code) == true {
        codeRanges.append(run.range)
    }
    for range in codeRanges {
        attr[range].font = .system(.subheadline, design: .monospaced)
        markBoxes(.code, range, onlyEmpty: true)
    }

    // Only web and mail addresses link; a path or a fragment keeps its words as plain text.
    var unlinked: [Range<AttributedString.Index>] = []
    for run in attr.runs {
        guard let url = run.link else { continue }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme != "http" && scheme != "https" && scheme != "mailto" {
            unlinked.append(run.range)
        }
    }
    for range in unlinked { attr[range].link = nil }

    return (attr, boxes)
}

/// Styles one HTML formatting tag's run and answers the chip the box renderer draws behind it, if any.
private nonisolated func applyTag(_ tag: InlineTag, to attr: inout AttributedString, range: Range<AttributedString.Index>) -> InlineBoxStyle? {
    switch tag {
    case .kbd:
        attr[range].font = .system(.subheadline, design: .monospaced).weight(.medium)
        return .keycap
    case .sub:
        attr[range].font = .pi(.footnote)
        attr[range].baselineOffset = -2
    case .sup:
        attr[range].font = .pi(.footnote)
        attr[range].baselineOffset = 3
    case .u:
        attr[range].underlineStyle = .single
    case .s:
        attr[range].strikethroughStyle = .single
    case .mark:
        // As a browser draws `<mark>`: a bright yellow highlight with dark words, readable in either appearance.
        attr[range].backgroundColor = Color(uiColor: .systemYellow)
        attr[range].foregroundColor = Color.black
    case .small:
        attr[range].font = .pi(.footnote)
    case .bold:
        addIntent(.stronglyEmphasized, to: &attr, range: range)
    case .italic:
        addIntent(.emphasized, to: &attr, range: range)
    case .code:
        attr[range].font = .system(.subheadline, design: .monospaced)
        return .code
    }
    return nil
}

private nonisolated func addIntent(_ intent: InlinePresentationIntent, to attr: inout AttributedString, range: Range<AttributedString.Index>) {
    var existing: [(Range<AttributedString.Index>, InlinePresentationIntent)] = []
    for run in attr[range].runs {
        if let current = run.inlinePresentationIntent { existing.append((run.range, current)) }
    }
    attr[range].inlinePresentationIntent = intent
    for (subrange, current) in existing {
        attr[subrange].inlinePresentationIntent = current.union(intent)
    }
}

/// A code block: its language and Copy above it, its lines in the code face, a failed diagram's source too.
struct CodeBlock: View {
    let code: String
    var language: String? = nil
    var open = false
    @State private var copied = false
    @Environment(\.markdownSelectable) private var selectable

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let language, !language.isEmpty, !open {
                    Text(language)
                        .font(.pi(.caption).weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: copy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.pi(.footnote))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 26)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "Copied" : "Copy code")
            }
            .padding(.horizontal, 10)
            .padding(.top, 5)
            Divider().opacity(0.5)
            ScrollView(.horizontal) {
                Text(code)
                    .font(.footnote.monospaced())
                    .padding(12)
                    .selectableText(selectable)
            }
            .scrollIndicators(.hidden)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
    }

    private func copy() {
        UIPasteboard.general.string = code
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
