import Foundation

// The WidgetKit-safe subset of Genui: the small, stateless slice a Home Screen widget can draw.
//
// The plugin resolves a widget's manifest view into ordinary Genui JSON (bindings already resolved to values). Here
// that JSON is read into a bounded model, keeping only the types a widget draws (text, row, col, grid, card, stat,
// badge, callout, keyvalue, list, divider, spacer); tables, charts, interactions and unknown types are silently
// dropped, as WidgetKit cannot host them. The limits are the widget's own, smaller than a full block's.

nonisolated enum GenuiWidgetValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([GenuiWidgetValue])
    case object([String: GenuiWidgetValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([GenuiWidgetValue].self) { self = .array(value) }
        else if let value = try? container.decode([String: GenuiWidgetValue].self) { self = .object(value) }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value") }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var stringValue: String? { if case .string(let value) = self { return value } else { return nil } }
    var numberValue: Double? { if case .number(let value) = self { return value } else { return nil } }
    var boolValue: Bool? { if case .bool(let value) = self { return value } else { return nil } }
    var arrayValue: [GenuiWidgetValue]? { if case .array(let value) = self { return value } else { return nil } }
    var objectValue: [String: GenuiWidgetValue]? { if case .object(let value) = self { return value } else { return nil } }
}

/// The limits a widget's block is read with: far below a full `dsh-ui` block, because WidgetKit's memory and body
/// time are tiny.
nonisolated enum GenuiWidgetLimits {
    static let nodes = 40
    static let depth = 4
    static let string = 200
    static let title = 200
    static let listItems = 8
    static let keyValuePairs = 8
    static let sparkPoints = 30
    static let gridColumns = 6
    static let rawBytes = 64 * 1024
}

nonisolated struct GenuiWidgetSpec: Equatable, Sendable {
    var title: String?
    var gap: Double?
    var items: [GenuiWidgetNode] = []
}

nonisolated struct GenuiWidgetNode: Equatable, Sendable {
    let body: GenuiWidgetBody
}

nonisolated enum GenuiWidgetTone: Equatable, Sendable {
    case info, success, warning, danger, accent, muted, neutral
}

nonisolated enum GenuiWidgetBody: Equatable, Sendable {
    enum TextSize: Equatable, Sendable { case display, h1, h2, h3, body, muted, caption }
    enum Align: Equatable, Sendable { case left, center, right }
    enum Justify: Equatable, Sendable { case start, center, end, between }
    enum ListItem: Equatable, Sendable {
        case text(String)
        case entry(title: String, desc: String?)
    }
    struct Pair: Equatable, Sendable {
        let key: String
        let value: String
    }

    case text(content: String, size: TextSize, align: Align?, tone: GenuiWidgetTone?, mono: Bool)
    case row(items: [GenuiWidgetNode], justify: Justify?)
    case col(items: [GenuiWidgetNode], gap: Double?)
    case grid(cols: Int, items: [GenuiWidgetNode])
    case card(title: String?, eyebrow: String?, tone: GenuiWidgetTone?, items: [GenuiWidgetNode])
    case stat(label: String, value: String, delta: String?, spark: [Double]?, hero: Bool)
    case badge(label: String, tone: GenuiWidgetTone?, icon: String?)
    case callout(title: String?, content: String, tone: GenuiWidgetTone)
    case keyValue(pairs: [Pair])
    case list(items: [ListItem])
    case divider(label: String?)
    case spacer
}

/// Reads resolved Genui JSON into the widget subset with the widget's limits. Unsupported or malformed nodes drop
/// silently; the rest is drawn.
nonisolated struct GenuiWidgetReader {
    private var remaining = GenuiWidgetLimits.nodes
    private var dropped = 0

    init() {}

    mutating func spec(_ value: GenuiWidgetValue) -> GenuiWidgetSpec {
        var root: [String: GenuiWidgetValue]
        switch value {
        case .array(let items):
            guard !items.isEmpty else { return GenuiWidgetSpec() }
            root = ["items": value]
        case .object(let object):
            if object["type"]?.stringValue != nil {
                root = ["items": .array([value])]
            } else {
                root = object
            }
        default:
            return GenuiWidgetSpec()
        }
        guard case .array(let rawItems)? = root["items"] else { return GenuiWidgetSpec() }
        let fields = Fields(root)
        var spec = GenuiWidgetSpec()
        spec.title = fields.string("title", limit: GenuiWidgetLimits.title)
        spec.gap = fields.number("gap", 0...96)
        spec.items = nodes(rawItems, depth: 0)
        return spec
    }

    private mutating func nodes(_ values: [GenuiWidgetValue], depth: Int) -> [GenuiWidgetNode] {
        var out: [GenuiWidgetNode] = []
        for value in values {
            guard remaining > 0 else { break }
            if let node = node(value, depth: depth) { out.append(node) }
        }
        return out
    }

    private mutating func node(_ value: GenuiWidgetValue, depth: Int) -> GenuiWidgetNode? {
        guard let object = value.objectValue,
              let rawType = object["type"]?.stringValue else { return nil }
        guard depth <= GenuiWidgetLimits.depth, remaining > 0 else { return nil }
        remaining -= 1
        let fields = Fields(object)
        let type = rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let body: GenuiWidgetBody?
        switch type {
        case "text": body = Self.text(fields)
        case "row": body = Self.row(fields, depth: depth, reader: &self)
        case "col", "column": body = Self.col(fields, depth: depth, reader: &self)
        case "grid": body = Self.grid(fields, depth: depth, reader: &self)
        case "card": body = Self.card(fields, depth: depth, reader: &self)
        case "stat": body = Self.statNode(fields, depth: depth, reader: &self)
        case "badge": body = Self.badge(fields)
        case "callout": body = Self.callout(fields)
        case "keyvalue", "key-value", "key_value": body = Self.keyValue(fields)
        case "list": body = Self.list(fields)
        case "divider", "separator": body = Self.divider(fields)
        case "spacer": body = .spacer
        default: body = nil
        }
        guard let body else {
            dropped += 1
            return nil
        }
        return GenuiWidgetNode(body: body)
    }

    private static func text(_ f: Fields) -> GenuiWidgetBody? {
        guard let content = f.string("content") ?? f.string("text") else { return nil }
        let size: GenuiWidgetBody.TextSize = switch (f.string("size", limit: 16) ?? "").lowercased() {
        case "display": .display
        case "h1", "title": .h1
        case "h2": .h2
        case "h3": .h3
        case "muted", "subtle": .muted
        case "caption", "small": .caption
        default: .body
        }
        let align: GenuiWidgetBody.Align? = switch (f.string("align", limit: 16) ?? "").lowercased() {
        case "center": .center
        case "right": .right
        case "left": .left
        default: nil
        }
        return .text(
            content: content,
            size: size,
            align: align,
            tone: f.tone("tone"),
            mono: f.bool("mono") ?? false
        )
    }

    private static func row(_ f: Fields, depth: Int, reader: inout GenuiWidgetReader) -> GenuiWidgetBody? {
        guard let raw = f.array("items") else { return nil }
        let justify: GenuiWidgetBody.Justify? = switch (f.string("justify", limit: 16) ?? "").lowercased() {
        case "center": .center
        case "end", "right": .end
        case "between", "space-between", "spacebetween": .between
        case "start", "left": .start
        default: nil
        }
        return .row(items: reader.nodes(raw, depth: depth + 1), justify: justify)
    }

    private static func col(_ f: Fields, depth: Int, reader: inout GenuiWidgetReader) -> GenuiWidgetBody? {
        guard let raw = f.array("items") else { return nil }
        return .col(items: reader.nodes(raw, depth: depth + 1), gap: f.number("gap", 0...96))
    }

    private static func grid(_ f: Fields, depth: Int, reader: inout GenuiWidgetReader) -> GenuiWidgetBody? {
        guard let raw = f.array("items") else { return nil }
        let cols = min(GenuiWidgetLimits.gridColumns, max(1, f.int("cols", 1...Double(GenuiWidgetLimits.gridColumns))
            ?? f.int("columns", 1...Double(GenuiWidgetLimits.gridColumns)) ?? 1))
        return .grid(cols: cols, items: reader.nodes(raw, depth: depth + 1))
    }

    private static func card(_ f: Fields, depth: Int, reader: inout GenuiWidgetReader) -> GenuiWidgetBody? {
        guard let raw = f.array("items") ?? f.array("content") ?? f.array("body") else { return nil }
        return .card(
            title: f.string("title") ?? f.string("label"),
            eyebrow: f.string("eyebrow", limit: 64),
            tone: f.tone("tone"),
            items: reader.nodes(raw, depth: depth + 1)
        )
    }

    private static func statNode(_ f: Fields, depth: Int, reader: inout GenuiWidgetReader) -> GenuiWidgetBody? {
        if let stat = simpleStat(f) { return stat }
        // A stat carrying an items list is a row of metrics: the web reads it as a row of stats.
        guard f.value("label") == nil, f.value("value") == nil, let raw = f.array("items"), !raw.isEmpty else { return nil }
        var stats: [GenuiWidgetNode] = []
        for entry in raw {
            guard let object = entry.objectValue else { continue }
            if object["type"]?.stringValue != nil {
                if let node = reader.node(entry, depth: depth + 1) { stats.append(node) }
                continue
            }
            let fields = Fields(object)
            guard let label = fields.string("label") ?? fields.string("name") else { continue }
            let value = fields.string("value", limit: 128) ?? ""
            stats.append(GenuiWidgetNode(body: .stat(label: label, value: value, delta: fields.string("delta", limit: 64), spark: nil, hero: false)))
        }
        return stats.isEmpty ? nil : .row(items: stats, justify: nil)
    }

    private static func simpleStat(_ f: Fields) -> GenuiWidgetBody? {
        guard let label = f.string("label"), let value = f.string("value", limit: 128) else { return nil }
        return .stat(
            label: label,
            value: value,
            delta: f.string("delta", limit: 64),
            spark: spark(f.value("spark")),
            hero: (f.string("size", limit: 16) ?? "").lowercased() == "hero"
        )
    }

    private static func spark(_ value: GenuiWidgetValue?) -> [Double]? {
        guard case .array(let items)? = value, items.count >= 2 else { return nil }
        var numbers: [Double] = []
        for item in items.prefix(GenuiWidgetLimits.sparkPoints) {
            switch item {
            case .number(let number): numbers.append(number)
            case .string(let text): if let number = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) { numbers.append(number) } else { return nil }
            case .bool(let on): numbers.append(on ? 1 : 0)
            case .null: numbers.append(0)
            default: return nil
            }
        }
        return numbers.count >= 2 ? numbers : nil
    }

    private static func badge(_ f: Fields) -> GenuiWidgetBody? {
        guard let label = f.string("label") ?? f.string("text") ?? f.string("value") else { return nil }
        return .badge(label: label, tone: f.tone("tone"), icon: f.string("icon", limit: 64))
    }

    private static func callout(_ f: Fields) -> GenuiWidgetBody? {
        guard let content = f.string("content") ?? f.string("text") ?? f.string("body") ?? f.string("desc") else { return nil }
        return .callout(title: f.string("title"), content: content, tone: f.tone("tone") ?? .info)
    }

    private static func keyValue(_ f: Fields) -> GenuiWidgetBody? {
        guard let raw = f.array("pairs") ?? f.array("items") ?? f.array("rows") ?? f.array("entries") else { return nil }
        let normalized: [GenuiWidgetValue]
        if !raw.isEmpty, raw.allSatisfy({ $0.arrayValue != nil }) {
            normalized = raw.map { entry in
                let cells = entry.arrayValue ?? []
                return .object([
                    "key": cells.first ?? .string(""),
                    "value": cells.count > 1 ? cells[1] : .string(""),
                ])
            }
        } else {
            normalized = raw
        }
        var pairs: [GenuiWidgetBody.Pair] = []
        for entry in normalized {
            guard pairs.count < GenuiWidgetLimits.keyValuePairs else { break }
            guard let object = entry.objectValue else { return nil }
            let fields = Fields(object)
            guard let key = fields.string("key") ?? fields.string("label"), let value = fields.string("value") else { return nil }
            pairs.append(.init(key: key, value: value))
        }
        return .keyValue(pairs: pairs)
    }

    private static func list(_ f: Fields) -> GenuiWidgetBody? {
        guard let raw = f.array("items") else { return nil }
        var items: [GenuiWidgetBody.ListItem] = []
        for entry in raw {
            guard items.count < GenuiWidgetLimits.listItems else { break }
            switch entry {
            case .string(let text):
                items.append(.text(text))
            case .array(let cells):
                if cells.count == 1, case .string(let text) = cells[0] { items.append(.text(text)) }
            case .object(let object):
                if object["type"]?.stringValue != nil { continue }
                let fields = Fields(object)
                let title = fields.string("title") ?? fields.string("label") ?? fields.string("name")
                let desc = fields.string("desc") ?? fields.string("description") ?? fields.string("content") ?? fields.string("text") ?? fields.string("body") ?? fields.string("detail")
                if let title {
                    items.append(.entry(title: title, desc: desc))
                } else if let desc {
                    items.append(.text(desc))
                }
            default:
                continue
            }
        }
        return .list(items: items)
    }

    private static func divider(_ f: Fields) -> GenuiWidgetBody? {
        .divider(label: f.string("label", limit: 64) ?? f.string("title", limit: 64) ?? f.string("text", limit: 64))
    }
}

/// A node's fields as written, with the same strictness as GenuiKit's reader.
private nonisolated struct Fields {
    let raw: [String: GenuiWidgetValue]

    init(_ raw: [String: GenuiWidgetValue]) { self.raw = raw }

    func value(_ key: String) -> GenuiWidgetValue? { raw[key] }

    func string(_ key: String, limit: Int = GenuiWidgetLimits.string) -> String? {
        guard case .string(let text)? = raw[key] else { return nil }
        return text.count > limit ? String(text.prefix(limit)) : text
    }

    func bool(_ key: String) -> Bool? {
        if case .bool(let value)? = raw[key] { return value }
        return nil
    }

    func number(_ key: String, _ range: ClosedRange<Double>? = nil) -> Double? {
        guard case .number(let value)? = raw[key], value.isFinite else { return nil }
        guard let range else { return value }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    func int(_ key: String, _ range: ClosedRange<Double>) -> Int? {
        number(key, range).map { Int($0.rounded(.towardZero)) }
    }

    func array(_ key: String) -> [GenuiWidgetValue]? { raw[key]?.arrayValue }

    func tone(_ key: String) -> GenuiWidgetTone? {
        guard let text = string(key, limit: 16) else { return nil }
        return switch text.lowercased() {
        case "info": .info
        case "success", "ok": .success
        case "warning", "warn": .warning
        case "danger", "error", "failed": .danger
        case "accent", "brand": .accent
        case "muted": .muted
        case "neutral": .neutral
        default: nil
        }
    }
}
