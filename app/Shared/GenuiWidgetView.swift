import SwiftUI

/// A session widget's resolved Genui block, drawn with the WidgetKit-safe subset: no scroll views, buttons, gestures,
/// animation or local state, and only the types the model keeps (text, row, col, grid, card, stat, badge, callout,
/// keyvalue, list, divider, spacer). Everything is static `Text` and shapes over the value the server resolved.
struct GenuiWidgetView: View {
    let spec: GenuiWidgetSpec
    /// Small widgets show fewer top-level nodes, as there is room for a couple of lines and a number.
    var compact = false

    private var items: [GenuiWidgetNode] {
        compact ? Array(spec.items.prefix(3)) : spec.items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(spec.gap ?? (compact ? 4 : 6))) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, node in
                GenuiWidgetNodeView(node: node, compact: compact)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct GenuiWidgetNodeView: View {
    let node: GenuiWidgetNode
    let compact: Bool

    var body: some View {
        switch node.body {
        case let .text(content, size, align, tone, mono):
            Text(content)
                .font(Self.font(size, mono: mono))
                .foregroundStyle((tone ?? .neutral).color)
                .multilineTextAlignment(alignment(align))
                .lineLimit(compact ? 2 : 3)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: frameAlignment(align))
        case let .row(items, justify):
            row(items, justify: justify)
        case let .col(items, gap):
            VStack(alignment: .leading, spacing: CGFloat(gap ?? 4)) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, child in
                    GenuiWidgetNodeView(node: child, compact: compact)
                }
            }
        case let .grid(cols, items):
            grid(items, cols: cols)
        case let .card(title, eyebrow, tone, items):
            card(title: title, eyebrow: eyebrow, tone: tone, items: items)
        case let .stat(label, value, delta, spark, hero):
            stat(label: label, value: value, delta: delta, spark: spark, hero: hero)
        case let .badge(label, tone, icon):
            badge(label: label, tone: tone, icon: icon)
        case let .callout(title, content, tone):
            callout(title: title, content: content, tone: tone)
        case let .keyValue(pairs):
            keyValue(pairs)
        case let .list(items):
            list(items)
        case let .divider(label):
            divider(label)
        case .spacer:
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func row(_ items: [GenuiWidgetNode], justify: GenuiWidgetBody.Justify?) -> some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, child in
                GenuiWidgetNodeView(node: child, compact: compact)
                if justify == .between, index < items.count - 1 { Spacer(minLength: 2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: hAlignment(justify))
    }

    @ViewBuilder private func grid(_ items: [GenuiWidgetNode], cols: Int) -> some View {
        let width = max(1, cols)
        let rows = stride(from: 0, to: items.count, by: width).map { start in
            Array(items[start..<min(start + width, items.count)])
        }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 6) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, child in
                        GenuiWidgetNodeView(node: child, compact: compact)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
    }

    @ViewBuilder private func card(
        title: String?, eyebrow: String?, tone: GenuiWidgetTone?, items: [GenuiWidgetNode]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let eyebrow, !eyebrow.isEmpty {
                Text(eyebrow.uppercased())
                    .font(.pi(.caption2).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let title, !title.isEmpty {
                Text(title)
                    .font(.pi(.caption).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, child in
                GenuiWidgetNodeView(node: child, compact: compact)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder((tone ?? .neutral).color.opacity(tone == nil ? 0.18 : 0.35), lineWidth: 0.5)
        }
    }

    @ViewBuilder private func stat(
        label: String, value: String, delta: String?, spark: [Double]?, hero: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.pi(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.pi(hero ? .title3 : .headline).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                if let delta, !delta.isEmpty {
                    Text(delta)
                        .font(.pi(.caption2).weight(.medium))
                        .foregroundStyle(delta.hasPrefix("-") ? Color.red : Pixel.green)
                        .lineLimit(1)
                }
            }
            if let spark, spark.count >= 2 {
                WidgetSparkline(values: spark)
                    .frame(height: compact ? 10 : 14)
                    .padding(.top, 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func badge(label: String, tone: GenuiWidgetTone?, icon: String?) -> some View {
        let color = (tone ?? .accent).color
        HStack(spacing: 3) {
            if let icon, !icon.isEmpty {
                Image(systemName: icon)
                    .font(.pi(.caption2))
            }
            Text(label)
                .font(.pi(.caption2).weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.15), in: Capsule())
    }

    @ViewBuilder private func callout(title: String?, content: String, tone: GenuiWidgetTone) -> some View {
        let color = tone.color
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: Self.symbol(tone))
                .font(.pi(.caption))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.pi(.caption).weight(.semibold))
                        .lineLimit(1)
                }
                Text(content)
                    .font(.pi(.caption))
                    .foregroundStyle(.primary)
                    .lineLimit(compact ? 2 : 3)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.25), lineWidth: 0.5)
        }
    }

    @ViewBuilder private func keyValue(_ pairs: [GenuiWidgetBody.Pair]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(pair.key)
                        .font(.pi(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(pair.value)
                        .font(.pi(.caption2).weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func list(_ items: [GenuiWidgetBody.ListItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .text(let text):
                    HStack(alignment: .top, spacing: 4) {
                        Text("•").font(.pi(.caption2)).foregroundStyle(.secondary)
                        Text(text)
                            .font(.pi(.caption))
                            .lineLimit(compact ? 2 : 3)
                    }
                case .entry(let title, let desc):
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.pi(.caption).weight(.medium))
                            .lineLimit(1)
                        if let desc, !desc.isEmpty {
                            Text(desc)
                                .font(.pi(.caption2))
                                .foregroundStyle(.secondary)
                                .lineLimit(compact ? 2 : 3)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func divider(_ label: String?) -> some View {
        if let label, !label.isEmpty {
            HStack(spacing: 6) {
                line
                Text(label)
                    .font(.pi(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                line
            }
        } else {
            line
        }
    }

    private var line: some View {
        Rectangle().fill(Color(.separator).opacity(0.6)).frame(height: 0.5).frame(maxWidth: .infinity)
    }

    private func alignment(_ align: GenuiWidgetBody.Align?) -> TextAlignment {
        switch align {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }

    private func frameAlignment(_ align: GenuiWidgetBody.Align?) -> Alignment {
        switch align {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }

    private func hAlignment(_ justify: GenuiWidgetBody.Justify?) -> Alignment {
        switch justify {
        case .center: .center
        case .end: .trailing
        default: .leading
        }
    }

    private static func font(_ size: GenuiWidgetBody.TextSize, mono: Bool) -> Font {
        let font: Font = switch size {
        case .display: .pi(.title2).weight(.bold)
        case .h1: .pi(.title3).weight(.semibold)
        case .h2: .pi(.headline).weight(.semibold)
        case .h3: .pi(.subheadline).weight(.semibold)
        case .body: .pi(.subheadline)
        case .muted: .pi(.footnote)
        case .caption: .pi(.caption)
        }
        return mono ? font.monospaced() : font
    }

    private static func symbol(_ tone: GenuiWidgetTone) -> String {
        switch tone {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        default: "info.circle.fill"
        }
    }
}

/// A small static line chart for a stat's spark values: no state, no gestures, just a path.
private struct WidgetSparkline: View {
    let values: [Double]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, let low = values.min(), let high = values.max() else { return }
            let span = max(high - low, 0.0001)
            var path = Path()
            for (index, value) in values.enumerated() {
                let x = size.width * CGFloat(index) / CGFloat(values.count - 1)
                let y = size.height * (1 - CGFloat((value - low) / span))
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(Pixel.blue), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

private extension GenuiWidgetTone {
    var color: Color {
        switch self {
        case .info, .accent: Pixel.blue
        case .success: Pixel.green
        case .warning: .orange
        case .danger: .red
        case .muted: .secondary
        case .neutral: .primary
        }
    }
}
