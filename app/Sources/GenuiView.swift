import SwiftUI

/// The tones a block paints with, in the app's own colours: its pixel palette's blue and green for accented and
/// settled things, the system's orange and red where a warning or a fault must read at a glance.
enum GenuiPalette {
    static let accent = Pixel.blue
    static let success = Pixel.green
    static let warning = Color.orange
    static let danger = Color.red
}

/// One `dsh-ui` block in an answer. A block still being written, or one that cannot be read, stays the code it is;
/// anything else the app draws itself, component by component.
struct GenuiFenceView: View {
    let raw: String
    /// A settled answer may use the plugin's tier-2 fence repair; a body still being written stays quiet code.
    var settled = false

    var body: some View {
        switch GenuiFence.parse(raw, settled: settled) {
        case .spec(let spec):
            GenuiBlockView(spec: spec)
        case .empty:
            EmptyView()
        case .writing:
            GenuiCodeView(raw: raw)
        case .invalid(let reason):
            VStack(alignment: .leading, spacing: 8) {
                GenuiNote(text: reason, icon: "exclamationmark.triangle")
                GenuiCodeView(raw: raw)
            }
        }
    }
}

/// The block's own code, as a Markdown code block draws it.
private struct GenuiCodeView: View {
    let raw: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(raw).font(.footnote.monospaced()).padding(12)
        }
        .scrollIndicators(.hidden)
        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
    }
}

/// A block's components, top to bottom, under its title when it has one.
struct GenuiBlockView: View {
    let spec: GenuiSpec

    var body: some View {
        VStack(alignment: .leading, spacing: spec.gap ?? 10) {
            if let title = spec.title, !title.isEmpty {
                Text(inlineMarkdown(title))
                    .font(.pi(.footnote).weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(spec.items.enumerated()), id: \.offset) { _, node in
                GenuiNodeView(node: node)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One node: its body, plus the layout gate every node carries. `when` hides the node while its condition fails;
/// `enableWhen` keeps it on screen, dimmed, with the reason it waits. With no field state (nothing in the block is
/// answered here yet) conditions are not read, and the node stays visible, as it does on the web without state.
struct GenuiNodeView: View {
    let node: GenuiNode
    var depth = 0
    var state: [String: GenuiValue]?

    var body: some View {
        if let when = node.when, !when.holds(in: state) {
            EmptyView()
        } else if let enableWhen = node.enableWhen, !enableWhen.holds(in: state) {
            VStack(alignment: .leading, spacing: 4) {
                content.opacity(0.45).allowsHitTesting(false)
                GenuiNote(text: node.disabledReason ?? "Waiting for another field", icon: "lock")
            }
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch node.body {
        case .text(let text): GenuiTextView(text: text)
        case .row(let row): GenuiRowView(row: row, depth: depth)
        case .col(let col): GenuiColView(col: col, depth: depth)
        case .grid(let grid): GenuiGridView(grid: grid, depth: depth)
        case .card(let card): GenuiCardView(card: card, depth: depth)
        case .stat(let stat): GenuiStatView(stat: stat)
        case .list(let list): GenuiListView(list: list, depth: depth)
        case .table(let table): GenuiTableView(table: table, depth: depth)
        case .callout(let callout): GenuiCalloutView(callout: callout)
        case .badge(let badge): GenuiBadgeChip(label: badge.label, tone: badge.tone, icon: badge.icon)
        case .keyValue(let keyValue): GenuiKeyValueView(keyValue: keyValue)
        case .unsupported(let type): GenuiUnsupportedView(type: type)
        }
    }
}

// MARK: - Text

struct GenuiTextView: View {
    let text: GenuiText

    var body: some View {
        Text(inlineMarkdown(text.content))
            .font(font)
            .foregroundStyle(tone ?? (text.size == .muted || text.size == .caption ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
            .multilineTextAlignment(textAlign)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private var font: Font {
        let base: Font = switch text.size {
        case .display: .pi(.largeTitle).weight(.bold)
        case .h1: .pi(.title).weight(.bold)
        case .h2: .pi(.title2).weight(.semibold)
        case .h3: .pi(.title3).weight(.semibold)
        case .body: .pi(.body)
        case .muted: .pi(.callout)
        case .caption: .pi(.footnote)
        }
        return text.mono ? base.monospaced() : base
    }

    private var tone: AnyShapeStyle? {
        switch text.tone {
        case .danger: AnyShapeStyle(GenuiPalette.danger)
        case .success: AnyShapeStyle(GenuiPalette.success)
        case .warning: AnyShapeStyle(GenuiPalette.warning)
        case .info: AnyShapeStyle(GenuiPalette.accent)
        case .muted: AnyShapeStyle(.secondary)
        case nil: nil
        }
    }

    private var textAlign: TextAlignment {
        switch effectiveAlign {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }

    private var alignment: Alignment {
        switch effectiveAlign {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }

    private var effectiveAlign: GenuiText.Align { text.align ?? .left }
}

// MARK: - Layout

/// A share of a row: a column's `width` in percent, or a card taking the rest (as cards do on the web).
nonisolated struct GenuiRowItem: LayoutValueKey, Equatable {
    var percent: Double?
    var grows: Bool

    static let defaultValue = GenuiRowItem(percent: nil, grows: false)
}

/// A row's children side by side: `justify` places them, `wrap` moves what does not fit to the next line, and a
/// column's `width` claims its share of the line.
nonisolated struct GenuiRowLayout: Layout {
    var spacing: CGFloat = 8
    var justify: GenuiRow.Justify = .start
    var wrap = false
    var spacer = false

    private struct Lines {
        var widths: [CGFloat]
        var heights: [CGFloat]
        /// Each item's x in the row and the line it sits on.
        var xs: [CGFloat]
        var lineOf: [Int]
        var lineTops: [CGFloat]
        var lineHeights: [CGFloat]
        var used: CGFloat
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = arrange(subviews, in: width)
        return CGSize(width: width.isFinite ? width : lines.used, height: lines.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let lines = arrange(subviews, in: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let height = lines.heights[index]
            let line = lines.lineOf[index]
            // A row centres its children on the line, as the web's `align-items: center` does.
            let y = bounds.minY + lines.lineTops[line] + (lines.lineHeights[line] - height) / 2
            subview.place(at: CGPoint(x: bounds.minX + lines.xs[index], y: y), anchor: .topLeading, proposal: ProposedViewSize(width: lines.widths[index], height: height))
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> Lines {
        let count = subviews.count
        guard count > 0 else { return Lines(widths: [], heights: [], xs: [], lineOf: [], lineTops: [0], lineHeights: [0], used: 0, height: 0) }
        let items = subviews.map { $0[GenuiRowItem.self] }
        let gaps = CGFloat(count - 1) * spacing

        // Intrinsic widths first: what each child asks for on its own.
        let intrinsic: [CGFloat] = subviews.map { $0.sizeThatFits(.unspecified).width }
        var widths = intrinsic

        if width.isFinite {
            var fixed: CGFloat = 0
            var growers: [Int] = []
            for index in 0..<count {
                if let percent = items[index].percent {
                    widths[index] = max(0, min(CGFloat(percent), 100)) / 100 * width
                    fixed += widths[index]
                } else if items[index].grows {
                    growers.append(index)
                    fixed += intrinsic[index]
                } else {
                    fixed += intrinsic[index]
                }
            }
            var space = width - fixed - gaps
            if space > 0, !growers.isEmpty {
                let share = space / CGFloat(growers.count)
                for index in growers { widths[index] = intrinsic[index] + share }
                space = 0
            }
            // Over-full: the children that asked for their own width give way together.
            if space < 0 {
                let absorbable = (0..<count).filter { items[$0].percent == nil }
                let total = absorbable.reduce(0) { $0 + intrinsic[$1] }
                if total > 0 {
                    let factor = max(0, (total + space) / total)
                    for index in absorbable { widths[index] = intrinsic[index] * factor }
                }
            }
        }
        // Lines: one, or as many as `wrap` needs.
        var starts: [[Int]] = [[]]
        var lineUsed: [CGFloat] = [0]
        for index in 0..<count {
            let needed = widths[index] + (starts[starts.count - 1].isEmpty ? 0 : spacing)
            if wrap, width.isFinite, !starts[starts.count - 1].isEmpty, lineUsed[starts.count - 1] + needed > width + 0.5 {
                starts.append([index])
                lineUsed.append(widths[index])
            } else {
                starts[starts.count - 1].append(index)
                lineUsed[starts.count - 1] += needed
            }
        }

        // Where each line's children start: `justify` places them within the width.
        var xs = [CGFloat](repeating: 0, count: count)
        var heights = [CGFloat](repeating: 0, count: count)
        var lineOf = [Int](repeating: 0, count: count)
        var lineTops: [CGFloat] = []
        var lineHeights: [CGFloat] = []
        var top: CGFloat = 0
        for (lineIndex, indices) in starts.enumerated() {
            for index in indices { lineOf[index] = lineIndex }
            let content = lineUsed[lineIndex]
            let free = width.isFinite ? max(0, width - content) : 0
            var x: CGFloat = 0
            var gap = spacing
            switch justify {
            case .center: x = free / 2
            case .end: x = free
            case .between: gap = indices.count > 1 ? spacing + free / CGFloat(indices.count - 1) : spacing
            case .start: break
            }
            var height: CGFloat = 0
            for (position, index) in indices.enumerated() {
                heights[index] = subviews[index].sizeThatFits(ProposedViewSize(width: widths[index], height: nil)).height
                height = max(height, heights[index])
                xs[index] = x
                x += widths[index] + (position < indices.count - 1 ? gap : 0)
            }
            lineTops.append(top)
            lineHeights.append(height)
            top += height + (lineIndex < starts.count - 1 ? spacing : 0)
        }
        return Lines(widths: widths, heights: heights, xs: xs, lineOf: lineOf, lineTops: lineTops, lineHeights: lineHeights, used: lineUsed.max() ?? 0, height: top)
    }
}

struct GenuiRowView: View {
    let row: GenuiRow
    var depth = 0

    var body: some View {
        GenuiRowLayout(spacing: 8, justify: row.justify ?? .start, wrap: row.wrap, spacer: row.spacer) {
            ForEach(Array(row.items.enumerated()), id: \.offset) { _, child in
                GenuiNodeView(node: child, depth: depth + 1)
                    .layoutValue(key: GenuiRowItem.self, value: GenuiRowItem(percent: child.share, grows: child.grows))
            }
            if row.spacer {
                Color.clear.layoutValue(key: GenuiRowItem.self, value: GenuiRowItem(percent: nil, grows: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension GenuiNode {
    /// Its width as a share of its row, when it is a column with `width`.
    var share: Double? {
        if case .col(let col) = body { return col.width }
        return nil
    }

    /// Whether it takes the rest of its row: a card does, as on the web.
    var grows: Bool {
        if case .card = body { return true }
        return false
    }
}

struct GenuiColView: View {
    let col: GenuiCol
    var depth = 0

    var body: some View {
        VStack(alignment: .leading, spacing: col.gap ?? 8) {
            ForEach(Array(col.items.enumerated()), id: \.offset) { _, child in
                GenuiNodeView(node: child, depth: depth + 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GenuiGridView: View {
    let grid: GenuiGrid
    var depth = 0

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: max(1, min(grid.cols, GenuiLimits.gridColumns))), alignment: .leading, spacing: 10) {
            ForEach(Array(grid.items.enumerated()), id: \.offset) { _, child in
                GenuiNodeView(node: child, depth: depth + 1)
                    .gridCellColumns(min(max(child.span ?? 1, 1), max(1, grid.cols)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Card, stat, badge

struct GenuiCardView: View {
    let card: GenuiCard
    var depth = 0

    var body: some View {
        if card.items.isEmpty {
            // No box around nothing: a titled card with no children is its title said plainly.
            VStack(alignment: .leading, spacing: 2) {
                if let eyebrow = card.eyebrow { eyebrowText(eyebrow) }
                if let title = card.title { titleText(title) }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let eyebrow = card.eyebrow { eyebrowText(eyebrow) }
                if let title = card.title { titleText(title) }
                ForEach(Array(card.items.enumerated()), id: \.offset) { _, child in
                    GenuiNodeView(node: child, depth: depth + 1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(wash, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(border, lineWidth: 1))
        }
    }

    private var toneColor: Color? {
        if let accent = GenuiCard.accentColor(card.accent) { return accent }
        switch card.tone {
        case .info: return GenuiPalette.accent
        case .success: return GenuiPalette.success
        case .warning: return GenuiPalette.warning
        case .danger: return GenuiPalette.danger
        case nil: return nil
        }
    }

    private var wash: Color {
        guard !card.flat, let toneColor else { return Color(.secondarySystemBackground) }
        return toneColor.opacity(0.09)
    }

    private var border: Color {
        guard let toneColor else { return Color(.separator).opacity(0.6) }
        return toneColor.opacity(card.flat ? 0.18 : 0.28)
    }

    private func eyebrowText(_ text: String) -> some View {
        Text(inlineMarkdown(text))
            .font(.pi(.caption).weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
    }

    private func titleText(_ text: String) -> some View {
        Text(inlineMarkdown(text))
            .font(.pi(.callout).weight(.semibold))
            .foregroundStyle(toneColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
    }
}

private extension GenuiCard {
    /// The accent through the same parser the decoder validated with, so rgb()/hsl()/#rgba draw too.
    static func accentColor(_ raw: String?) -> Color? {
        guard let raw, let color = GenuiColor.parse(raw) else { return nil }
        return Color(red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}

struct GenuiStatView: View {
    let stat: GenuiStat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(inlineMarkdown(stat.label))
                .font(.pi(.caption).weight(.semibold))
                .textCase(.uppercase)
                .kerning(0.4)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stat.value)
                    .font((stat.hero ? Font.pi(.largeTitle) : Font.pi(.title2)).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                if let delta = stat.delta { deltaText(delta) }
            }
            if let spark = stat.spark {
                GenuiSparkline(values: spark)
                    .frame(height: 24)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func deltaText(_ delta: String) -> some View {
        let color = stat.falling ? GenuiPalette.danger : GenuiPalette.success
        return Text(inlineMarkdown(delta))
            .font(.pi(.footnote).weight(.medium).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: .rect(cornerRadius: 5))
    }
}

/// A trend line in a 96 × 24 box stretched to its width: the area wash, the line, and its last point.
struct GenuiSparkline: View {
    let values: [Double]
    var line: Color = GenuiPalette.accent

    /// The line's points in the view's box: the web's max - min || 1, so a flat series is finite (never NaN).
    static func points(values: [Double], size: CGSize, pad: CGFloat = 3) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let low = values.min() ?? 0
        let span = (values.max() ?? 0) - low
        let scale = span == 0 ? 1 : span
        let step = (size.width - pad * 2) / CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            CGPoint(x: pad + CGFloat(index) * step, y: size.height - pad - CGFloat((value - low) / scale) * (size.height - pad * 2))
        }
    }

    var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            let pad: CGFloat = 3
            let points = Self.points(values: values, size: size, pad: pad)
            guard let first = points.first, let last = points.last else { return }
            var area = Path()
            area.move(to: CGPoint(x: first.x, y: size.height - pad))
            for point in points { area.addLine(to: point) }
            area.addLine(to: CGPoint(x: last.x, y: size.height - pad))
            area.closeSubpath()
            context.fill(area, with: .color(line.opacity(0.14)))
            var path = Path()
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(line))
        }
        .accessibilityHidden(true)
    }
}

struct GenuiBadgeChip: View {
    let label: String
    var tone: GenuiBadge.Tone?
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon, !icon.isEmpty { Text(icon) }
            Text(inlineMarkdown(label))
        }
        .font(.pi(.caption).weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 2)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.3), lineWidth: 1))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var color: Color {
        switch tone {
        case .success: GenuiPalette.success
        case .warn: GenuiPalette.warning
        case .danger: GenuiPalette.danger
        case .accent: GenuiPalette.accent
        case nil: Color.secondary
        }
    }
}

// MARK: - Callout, key-value, list

struct GenuiCalloutView: View {
    let callout: GenuiCallout

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.pi(.callout).weight(.semibold))
                .foregroundStyle(color)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                if let title = callout.title, !title.isEmpty {
                    Text(inlineMarkdown(title))
                        .font(.pi(.callout).weight(.semibold))
                        .foregroundStyle(color)
                }
                Text(inlineMarkdown(callout.content))
                    .font(.pi(.callout))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.10), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(color.opacity(0.22), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch callout.tone {
        case .info: GenuiPalette.accent
        case .success: GenuiPalette.success
        case .warning: GenuiPalette.warning
        case .error: GenuiPalette.danger
        }
    }

    private var icon: String {
        switch callout.tone {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "exclamationmark.octagon.fill"
        }
    }
}

struct GenuiKeyValueView: View {
    let keyValue: GenuiKeyValue

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(Array(keyValue.pairs.enumerated()), id: \.offset) { _, pair in
                GridRow(alignment: .firstTextBaseline) {
                    Text(inlineMarkdown(pair.key))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(inlineMarkdown(pair.value))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.pi(.subheadline))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GenuiListView: View {
    let list: GenuiList
    var depth = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .text(let text):
                    point(Text(inlineMarkdown(text)))
                case .entry(let title, let desc):
                    point(VStack(alignment: .leading, spacing: 2) {
                        Text(inlineMarkdown(title)).foregroundStyle(.primary)
                        if let desc, !desc.isEmpty {
                            Text(inlineMarkdown(desc)).font(.pi(.subheadline)).foregroundStyle(.secondary)
                        }
                    })
                case .node(let node):
                    GenuiNodeView(node: node, depth: depth + 1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func point(_ content: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            content
        }
        .font(.pi(.callout))
    }
}

// MARK: - Table

struct GenuiTableView: View {
    let table: GenuiTable
    var depth = 0
    @State private var sort: Sort?
    @State private var expanded: Set<Int> = []

    private struct Sort: Equatable {
        var column: Int
        var ascending: Bool
    }

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow(alignment: .firstTextBaseline) {
                    ForEach(table.columns.indices, id: \.self) { column in
                        header(column)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { position, row in
                    rowView(row, index: position)
                    if position < rows.count - 1 || table.hasTotals {
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
                if table.hasTotals {
                    GridRow(alignment: .firstTextBaseline) { totalRow }
                }
            }
            .font(.pi(.subheadline))
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The rows as shown: sections kept whole, and each section's rows in the column the reader chose.
    private var rows: [(row: [GenuiTable.Cell], index: Int)] {
        var sections: [(header: (row: [GenuiTable.Cell], index: Int)?, children: [(row: [GenuiTable.Cell], index: Int)])] = []
        for (index, row) in table.rows.enumerated() {
            if table.isGroupRow(row) {
                sections.append((header: (row, index), children: []))
            } else {
                if sections.isEmpty { sections.append((header: nil, children: [])) }
                sections[sections.count - 1].children.append((row, index))
            }
        }
        var out: [(row: [GenuiTable.Cell], index: Int)] = []
        for section in sections {
            if let header = section.header { out.append(header) }
            let children: [(row: [GenuiTable.Cell], index: Int)]
            if let sort {
                children = section.children.sorted { left, right in
                    compare(left.row, right.row, column: sort.column, ascending: sort.ascending)
                }
            } else {
                children = section.children
            }
            out.append(contentsOf: children)
        }
        return out
    }

    private func compare(_ left: [GenuiTable.Cell], _ right: [GenuiTable.Cell], column: Int, ascending: Bool) -> Bool {
        let first = left.indices.contains(column) ? left[column] : .text("")
        let second = right.indices.contains(column) ? right[column] : .text("")
        let order: Bool
        if let a = first.sortable, let b = second.sortable, a != b {
            order = a < b
        } else {
            order = first.text.localizedStandardCompare(second.text) == .orderedAscending
        }
        return ascending ? order : !order
    }

    @ViewBuilder private func header(_ column: Int) -> some View {
        let sorted = sort?.column == column
        Button {
            if let sort, sort.column == column {
                self.sort = sort.ascending ? Sort(column: column, ascending: false) : nil
            } else {
                sort = Sort(column: column, ascending: true)
            }
        } label: {
            HStack(spacing: 4) {
                Text(inlineMarkdown(table.columns[column]))
                    .fontWeight(.semibold)
                    .foregroundStyle(column == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                if sorted, let sort {
                    Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment(column))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(table.columns[column]), sorted \(sorted ? (sort?.ascending == true ? "ascending" : "descending") : "none")")
    }

    @ViewBuilder private func rowView(_ entry: (row: [GenuiTable.Cell], index: Int), index position: Int) -> some View {
        let row = entry.row
        GridRow(alignment: .firstTextBaseline) {
            if table.isGroupRow(row) {
                Text(inlineMarkdown(row.first?.text ?? ""))
                    .fontWeight(.semibold)
                    .gridCellColumns(max(1, table.columns.count))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, position > 0 ? 4 : 0)
            } else {
                ForEach(table.columns.indices, id: \.self) { column in
                    cellView(column < row.count ? row[column] : .text(""), column: column, row: entry.index, first: column == 0)
                }
            }
        }
        if !table.isGroupRow(row), let details = table.details.indices.contains(entry.index) ? table.details[entry.index] : nil, !details.isEmpty, expanded.contains(entry.index) {
            GridRow {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(details.enumerated()), id: \.offset) { _, node in
                        GenuiNodeView(node: node, depth: depth + 1)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quaternary, in: .rect(cornerRadius: 10))
                .gridCellColumns(max(1, table.columns.count))
            }
        }
    }

    @ViewBuilder private func cellView(_ cell: GenuiTable.Cell, column: Int, row: Int, first: Bool) -> some View {
        let type = table.types.indices.contains(column) ? table.types[column] : .text
        let row = row
        HStack(spacing: 6) {
            if first, table.details.indices.contains(row), let details = table.details[row], !details.isEmpty {
                Button {
                    if expanded.contains(row) { expanded.remove(row) } else { expanded.insert(row) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded.contains(row) ? 90 : 0))
                        .frame(width: 18, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded.contains(row) ? "Hide details" : "Show details")
            }
            switch type {
            case .index:
                Text("\(row + 1)").monospacedDigit().foregroundStyle(.secondary)
            case .badge:
                let tone = GenuiTableView.badgeTone(cell.text)
                GenuiBadgeChip(label: cell.text, tone: tone == nil ? .accent : tone)
            case .bar:
                HStack(spacing: 6) {
                    ProgressView(value: min(100, max(0, cell.sortable ?? 0)), total: 100)
                        .progressViewStyle(.linear)
                        .frame(width: 64)
                        .tint(GenuiPalette.accent)
                    Text(inlineMarkdown(cell.text)).monospacedDigit()
                }
            case .ring:
                HStack(spacing: 6) {
                    ring(value: min(100, max(0, cell.sortable ?? 0)))
                    Text(inlineMarkdown(cell.text)).monospacedDigit()
                }
            case .spark:
                let values = GenuiTableView.sparkValues(cell.text)
                if values.count >= 2 {
                    GenuiSparkline(values: values).frame(width: 76, height: 20)
                } else {
                    Text(inlineMarkdown(cell.text))
                }
            case .delta:
                deltaText(cell.text, falling: cell.text.trimmingCharacters(in: .whitespaces).hasPrefix("-"))
            case .num:
                Text(inlineMarkdown(cell.text))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            case .group, .text:
                if let falling = GenuiTableView.deltaTone(cell.text) {
                    deltaText(cell.text, falling: falling)
                } else {
                    Text(inlineMarkdown(cell.text))
                        .lineLimit(table.wrap ? nil : 1)
                        .frame(maxWidth: table.wrap ? 260 : .infinity, alignment: alignment(column))
                }
            }
        }
        .fontWeight(first ? .semibold : nil)
        .frame(maxWidth: .infinity, alignment: alignment(column))
    }

    @ViewBuilder private var totalRow: some View {
        ForEach(table.columns.indices, id: \.self) { column in
            if column == 0 {
                // The web always labels the first footer cell Total, even when that column is numeric.
                Text("Total")
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if table.totals.indices.contains(column), let total = table.totals[column] {
                Text(GenuiTable.formatTotal(total))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Text("")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func deltaText(_ text: String, falling: Bool) -> some View {
        Text(inlineMarkdown(text))
            .monospacedDigit()
            .foregroundStyle(falling ? GenuiPalette.danger : GenuiPalette.success)
    }

    private func ring(value: Double) -> some View {
        ZStack {
            Circle().stroke(.fill.tertiary, lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: CGFloat(value / 100))
                .stroke(GenuiPalette.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    private func alignment(_ column: Int) -> Alignment {
        table.numericColumns.indices.contains(column) && table.numericColumns[column] ? .trailing : .leading
    }

    /// A signed number in any column reads as a rise or a fall, as on the web; a column typed `num` keeps plain.
    static func deltaTone(_ text: String) -> Bool? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 1 else { return nil }
        let first = trimmed.first
        guard first == "+" || first == "-" || first == "−" else { return nil }
        let rest = trimmed.dropFirst().drop { $0 == " " }
        guard let digit = rest.first, digit.isNumber || digit == "." else { return nil }
        return first != "+"
    }

    static func badgeTone(_ text: String) -> GenuiBadge.Tone? {
        let lowered = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !lowered.isEmpty else { return nil }
        let danger = ["偏高", "异常", "失败", "错误", "故障", "离线", "拒绝", "超限", "危险", "失效", "超时", "fail", "error", "down", "critical", "offline", "blocked"]
        let warn = ["关注", "警告", "波动", "部分", "降级", "观察", "待定", "degraded", "partial", "pending", "warn", "slow"]
        let success = ["正常", "健康", "通过", "成功", "完成", "在线", "稳定", "有效", "命中", "启用", "healthy", "active", "done", "ready", "pass", "ok"]
        if danger.contains(where: { lowered.contains($0) }) { return .danger }
        if warn.contains(where: { lowered.contains($0) }) { return .warn }
        if success.contains(where: { lowered.contains($0) }) { return .success }
        return nil
    }

    static func sparkValues(_ text: String) -> [Double] {
        text.split(whereSeparator: { " ,;\t".contains($0) }).compactMap { Double($0) }
    }
}

// MARK: - Notes

/// A quiet line about a block: why it stays code, or what a component still lacks.
struct GenuiNote: View {
    let text: String
    var icon = "info.circle"

    var body: some View {
        Label(text, systemImage: icon)
            .font(.pi(.footnote))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A component the app has no view for yet: named where it would have been drawn, so nothing vanishes unremarked.
struct GenuiUnsupportedView: View {
    let type: String

    var body: some View {
        Label("“\(type)” isn't drawn in the app yet", systemImage: "square.dashed")
            .font(.pi(.footnote))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quaternary, in: .rect(cornerRadius: 8))
            .accessibilityLabel("\(type) component, not drawn in this app yet")
    }
}
