// Generative UI: the `dsh-ui` blocks Pi Roam's genui plugin puts in an answer, read into the kinds this app draws
// itself. The schema, the field aliases and the limits follow the plugin's own (`schema.ts`, `limits.ts`, `guard.ts`),
// with one difference: what the web renderer drops without a word stays visible here, named where it would have been.

import Foundation

// MARK: - JSON

/// One JSON value as a block carries it.
nonisolated enum GenuiValue: Sendable, Equatable, Decodable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([GenuiValue])
    case object([String: GenuiValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([GenuiValue].self) { self = .array(value) }
        else if let value = try? container.decode([String: GenuiValue].self) { self = .object(value) }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value") }
    }

    var stringValue: String? { if case .string(let value) = self { return value } else { return nil } }
    var numberValue: Double? { if case .number(let value) = self { return value } else { return nil } }
    var arrayValue: [GenuiValue]? { if case .array(let value) = self { return value } else { return nil } }
    var objectValue: [String: GenuiValue]? { if case .object(let value) = self { return value } else { return nil } }
}

// MARK: - Limits

/// What one block may hold, in step with the plugin's `GENUI_LIMITS`: a block is model output, so every count, depth
/// and length has a ceiling the view can draw without a stall.
nonisolated enum GenuiLimits {
    static let nodes = 200
    static let depth = 8
    static let string = 2000
    static let title = 2000
    static let eyebrow = 64
    static let gridColumns = 12
    static let listItems = 50
    static let tableRows = 50
    static let tableColumns = 12
    static let tableCell = 256
    static let tableHeader = 128
    static let keyValuePairs = 24
    static let keyValueKey = 256
    static let sparkPoints = 60
    static let span = 12
    static let gap: Double = 96
}

// MARK: - Conditions

/// `when` / `enableWhen`: whether a node shows, by what the block's fields hold. Drops are the plugin's
/// (`conditions.ts`), so a block moved from the web reads the same here.
nonisolated struct GenuiWhen: Sendable, Equatable {
    enum Op: String, Sendable {
        case eq, neq, `in`, notIn = "not-in", gt, gte, lt, lte, empty, notEmpty = "not-empty", checked
    }

    let field: String
    let op: Op
    let value: GenuiValue?

    /// Whether the node shows. `nil` is a block read without its fields (no form is drawn): the node stays visible,
    /// as it does on the web without block state — hiding on missing state would drop a branch of the answer.
    func holds(in state: [String: GenuiValue]?) -> Bool {
        guard let state else { return true }
        let actual: GenuiValue? = state[field]
        switch op {
        case .empty: return Self.blank(actual)
        case .notEmpty: return !Self.blank(actual)
        case .checked:
            guard let actual, actual != .null else { return value == .bool(false) }
            if case .string(let text) = actual { return !text.trimmingCharacters(in: .whitespaces).isEmpty && text != "false" }
            if case .array(let items) = actual { return !items.isEmpty }
            if case .bool(let on) = actual { return on }
            return false
        case .eq, .neq:
            guard let value, let target = Self.text(value) else { return false }
            let equal: Bool
            if let actual, case .string(let text) = actual {
                equal = text.trimmingCharacters(in: .whitespacesAndNewlines) == target
            } else if let actual, case .array(let items) = actual {
                equal = items.contains { Self.text($0) == target }
            } else if let actual, case .number(let number) = actual, let wanted = Double(target) {
                equal = number == wanted
            } else {
                equal = false
            }
            return op == .eq ? equal : (!equal && actual != nil && actual != .null)
        case .`in`, .notIn:
            guard case .array(let targets)? = value else { return false }
            let wanted = targets.compactMap(Self.text)
            let picked = Self.picked(actual)
            let hit = !picked.isEmpty && picked.contains { wanted.contains($0) }
            return op == .`in` ? hit : (!hit && actual != nil && actual != .null)
        case .gt, .gte, .lt, .lte:
            guard let value, let actual, let right = Self.number(value), let left = Self.number(actual) else { return false }
            switch op {
            case .gt: return left > right
            case .gte: return left >= right
            case .lt: return left < right
            default: return left <= right
            }
        }
    }

    /// A scalar as text; numbers print as the model wrote them (`5`, not `5.0`).
    private static func text(_ value: GenuiValue) -> String? {
        switch value {
        case .string(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .number(let number): return number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number)
        case .bool(let on): return on ? "true" : "false"
        default: return nil
        }
    }

    private static func number(_ value: GenuiValue) -> Double? {
        switch value {
        case .number(let number): return number
        case .string(let text): return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let on): return on ? 1 : 0
        default: return nil
        }
    }

    /// The values a field holds, one per pick: a string is one pick, a list its entries.
    private static func picked(_ value: GenuiValue?) -> [String] {
        switch value {
        case .string(let text)?: return [text.trimmingCharacters(in: .whitespacesAndNewlines)]
        case .array(let items)?: return items.compactMap(Self.text)
        default: return []
        }
    }

    private static func blank(_ value: GenuiValue?) -> Bool {
        switch value {
        case nil, .null?: return true
        case .string(let text)?: return text.trimmingCharacters(in: .whitespaces).isEmpty
        case .array(let items)?: return items.isEmpty
        default: return false
        }
    }
}

// MARK: - Spec

/// A whole `dsh-ui` block: what the app can be sure of from its JSON.
nonisolated struct GenuiSpec: Sendable, Equatable {
    var title: String?
    var gap: Double?
    /// The block updates the web client's side panel; the app draws it in the answer like any other.
    var panel = false
    var items: [GenuiNode] = []
}

/// One component: its body and the layout hints any node may carry.
nonisolated struct GenuiNode: Sendable, Equatable {
    /// How many grid columns the node takes (`2...12`).
    var span: Int?
    var when: GenuiWhen?
    var enableWhen: GenuiWhen?
    var disabledReason: String?
    let body: GenuiBody
}

nonisolated enum GenuiBody: Sendable, Equatable {
    case text(GenuiText)
    case row(GenuiRow)
    case col(GenuiCol)
    case grid(GenuiGrid)
    case card(GenuiCard)
    case stat(GenuiStat)
    case list(GenuiList)
    case table(GenuiTable)
    case callout(GenuiCallout)
    case badge(GenuiBadge)
    case keyValue(GenuiKeyValue)
    /// A type this app has no view for yet: named where it would have been, so nothing goes missing in silence.
    case unsupported(type: String)
}

nonisolated struct GenuiText: Sendable, Equatable {
    enum Size: String, Sendable { case display, h1, h2, h3, body, muted, caption }
    enum Align: String, Sendable { case left, center, right }
    enum Tone: String, Sendable { case danger, success, warning, info, muted }

    var content: String
    var size: Size = .body
    var align: Align?
    var tone: Tone?
    var mono = false
}

nonisolated struct GenuiRow: Sendable, Equatable {
    enum Justify: String, Sendable { case start, center, end, between }

    var items: [GenuiNode]
    var wrap = false
    var spacer = false
    var justify: Justify?
}

nonisolated struct GenuiCol: Sendable, Equatable {
    var items: [GenuiNode]
    var gap: Double?
    /// Its share of the row, in percent (`1...100`).
    var width: Double?
}

nonisolated struct GenuiGrid: Sendable, Equatable {
    var cols: Int
    var items: [GenuiNode]
}

nonisolated struct GenuiCard: Sendable, Equatable {
    enum Tone: String, Sendable { case info, success, warning, danger }

    var items: [GenuiNode]
    var title: String?
    var eyebrow: String?
    var tone: Tone?
    var accent: String?
    var flat = false
}

nonisolated struct GenuiStat: Sendable, Equatable {
    var label: String
    var value: String
    var delta: String?
    var spark: [Double]?
    var hero = false

    /// A delta starting with a minus is a fall; anything else counts as a rise, as on the web.
    var falling: Bool { delta?.hasPrefix("-") ?? false }
}

nonisolated struct GenuiList: Sendable, Equatable {
    enum Item: Sendable, Equatable {
        case text(String)
        case entry(title: String, desc: String?)
        case node(GenuiNode)
    }

    var items: [Item]
    /// The id of an input whose value narrows the list: no inputs are drawn yet, so it stays unread.
    var filter: String?
}

nonisolated struct GenuiTable: Sendable, Equatable {
    enum Cell: Sendable, Equatable {
        case text(String)
        case number(Double)

        var text: String {
            switch self {
            case .text(let text): return text
            case .number(let number): return GenuiTable.format(number)
            }
        }

        /// The cell read as a number for ordering, the way the web reads `-4.1%`, `1,204` and `2.4k`.
        var sortable: Double? {
            switch self {
            case .number(let number): return number
            case .text(let text):
                var trimmed = text.trimmingCharacters(in: .whitespaces)
                if let first = trimmed.first, "¥$€£".contains(first) { trimmed.removeFirst() }
                if trimmed.hasSuffix("%") { trimmed.removeLast() }
                let multiplier: Double
                let suffix = trimmed.last?.lowercased() ?? ""
                if suffix == "k" { multiplier = 1_000 } else if suffix == "m" { multiplier = 1_000_000 } else if suffix == "b" { multiplier = 1_000_000_000 } else { multiplier = 1 }
                if multiplier != 1 { trimmed.removeLast() }
                trimmed = trimmed.replacingOccurrences(of: ",", with: "")
                return Double(trimmed).map { $0 * multiplier }
            }
        }
    }

    /// What a column's cells are drawn as (`table.types`); `text` leaves it to the cell.
    enum CellType: String, Sendable {
        case text, num, delta, bar, badge, spark, ring, index, group
    }

    var columns: [String]
    var rows: [[Cell]]
    var types: [CellType]
    var total = false
    var wrap = false
    /// Per row, the nodes that row opens into; `nil` at an index that does not open.
    var details: [[GenuiNode]?]

    /// A row that names the rows under it: its first cell is filled and the rest empty (`types[0] == group`).
    func isGroupRow(_ row: [Cell]) -> Bool {
        guard types.first == .group, case .text(let label)? = row.first else { return false }
        return !label.trimmingCharacters(in: .whitespaces).isEmpty && row.dropFirst().allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Columns a `total` row adds up: every filled cell a number, and at least one of them.
    var numericColumns: [Bool] {
        columns.indices.map { column in
            var any = false
            for row in rows where !isGroupRow(row) {
                guard column < row.count else { continue }
                let cell = row[column]
                if case .text(let text) = cell, text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                guard cell.sortable != nil else { return false }
                any = true
            }
            return any
        }
    }

    /// The sums a `total` row shows, one per column; `nil` where the column is not a number's.
    var totals: [Double?] {
        let numeric = numericColumns
        return columns.indices.map { column in
            guard numeric[column] else { return nil }
            return rows.reduce(0.0) { sum, row in
                guard column < row.count else { return sum }
                return sum + (row[column].sortable ?? 0)
            }
        }
    }

    /// A sum as the row prints it: whole numbers unbroken, others to two places.
    static func format(_ number: Double) -> String {
        if number == number.rounded() && abs(number) < 1e15 { return String(Int(number)) }
        return String((number * 100).rounded() / 100)
    }
}

nonisolated struct GenuiCallout: Sendable, Equatable {
    enum Tone: String, Sendable { case info, success, warning, error }

    var content: String
    var title: String?
    var tone: Tone = .info
}

nonisolated struct GenuiBadge: Sendable, Equatable {
    enum Tone: String, Sendable { case success, warn, danger, accent }

    var label: String
    var tone: Tone?
    var icon: String?
}

nonisolated struct GenuiKeyValue: Sendable, Equatable {
    nonisolated struct Pair: Sendable, Equatable {
        var key: String
        var value: String
    }

    var pairs: [Pair]
}

// MARK: - Reading a block's fields

/// A node's fields as written, with the schema's own strictness: a string is a string, a number is a finite number,
/// an enum value outside its list is no value at all.
private nonisolated struct GenuiFields {
    let raw: [String: GenuiValue]

    init(_ raw: [String: GenuiValue]) { self.raw = raw }

    func string(_ key: String, limit: Int = GenuiLimits.string) -> String? {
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

    func choice<T: RawRepresentable>(_ key: String, as type: T.Type = T.self) -> T? where T.RawValue == String {
        guard case .string(let text)? = raw[key] else { return nil }
        return T(rawValue: text)
    }

    func array(_ key: String) -> [GenuiValue]? { raw[key]?.arrayValue }
    func value(_ key: String) -> GenuiValue? { raw[key] }

    /// The `when` a node carries; a malformed one is no condition (the node stays visible).
    func when(_ key: String) -> GenuiWhen? {
        guard let object = raw[key]?.objectValue else { return nil }
        let fields = GenuiFields(object)
        guard let field = fields.string("field", limit: 80), let op = fields.choice("op", as: GenuiWhen.Op.self) else { return nil }
        let target: GenuiValue?
        switch fields.value("value") {
        case .string?, .number?, .bool?: target = fields.value("value")
        case .array(let entries)?:
            // A short list of scalars; anything else is no value.
            let scalars = entries.prefix(12).filter { if case .string = $0 { return true } else if case .number = $0 { return true } else { return false } }
            target = scalars.isEmpty || scalars.count != entries.count ? nil : .array(Array(scalars))
        default: target = nil
        }
        return GenuiWhen(field: field, op: op, value: target)
    }
}

// MARK: - Decoding

/// Why a block cannot be read: said to the person in place of the drawing.
nonisolated struct GenuiFailure: Error, Equatable {
    let message: String
}

/// The block's tree, read with its limits: nodes past the budget, past the depth, or missing what their type needs
/// are dropped; a type the app does not know stays as a placeholder.
nonisolated struct GenuiReader {
    private var remaining = GenuiLimits.nodes

    mutating func spec(_ value: GenuiValue) -> Result<GenuiSpec, GenuiFailure> {
        var root: [String: GenuiValue]
        switch value {
        case .array(let items):
            guard !items.isEmpty else { return .failure(GenuiFailure(message: "A block needs at least one item.")) }
            root = ["items": value]
        case .object(let object):
            if Self.isComponentRoot(object) {
                var wrapper: [String: GenuiValue] = ["items": .array([value])]
                // A root that is one component: its `title` is the block's when the component has none of its own.
                if let type = object["type"]?.stringValue, let title = object["title"]?.stringValue, !Self.hasOwnTitle(type) {
                    wrapper["title"] = .string(String(title.prefix(GenuiLimits.string)))
                }
                root = wrapper
            } else {
                root = object
            }
        default:
            return .failure(GenuiFailure(message: "A block is a JSON object with a list of items."))
        }
        guard case .array(let rawItems)? = root["items"] else {
            return .failure(GenuiFailure(message: "A block is a JSON object with a list of items."))
        }
        let fields = GenuiFields(root)
        var spec = GenuiSpec(title: fields.string("title", limit: GenuiLimits.title), gap: fields.number("gap", 0...GenuiLimits.gap))
        spec.panel = fields.bool("panel") ?? false
        spec.items = nodes(rawItems, depth: 0)
        return .success(spec)
    }

    /// A node's children, within the budget.
    private mutating func nodes(_ values: [GenuiValue], depth: Int) -> [GenuiNode] {
        var out: [GenuiNode] = []
        for value in values {
            if let node = node(value, depth: depth) { out.append(node) }
        }
        return out
    }

    private mutating func node(_ value: GenuiValue, depth: Int) -> GenuiNode? {
        guard let object = value.objectValue else { return nil }
        // A node may leave its `type` out when its fields name the one component they fit (`columns` + `rows`).
        guard let type = object["type"]?.stringValue ?? Self.inferredType(object) else { return nil }
        guard depth <= GenuiLimits.depth, remaining > 0 else { return nil }
        remaining -= 1
        let fields = GenuiFields(object)
        let body: GenuiBody?
        switch type {
        case "text": body = Self.text(fields)
        case "row": body = row(fields, depth: depth)
        case "col": body = col(fields, depth: depth)
        case "grid": body = grid(fields, depth: depth)
        case "card": body = card(fields, depth: depth)
        case "stat": body = Self.stat(fields) ?? statGroup(fields, depth: depth)
        case "list": body = list(fields, depth: depth)
        case "table": body = table(fields, depth: depth)
        case "callout": body = Self.callout(fields)
        case "badge": body = Self.badge(fields)
        case "keyvalue": body = Self.keyValue(fields)
        default:
            // Anything else (`chart`, `mermaid`, a form control, a name nobody knows): named, not swallowed.
            body = .unsupported(type: String(type.prefix(40)))
        }
        guard let body else { return nil }
        var node = GenuiNode(body: body)
        node.span = fields.int("span", 2...Double(GenuiLimits.span))
        node.when = fields.when("when")
        node.enableWhen = fields.when("enableWhen")
        node.disabledReason = fields.string("disabledReason", limit: 200)
        return node
    }

    // MARK: Nodes

    private static func text(_ f: GenuiFields) -> GenuiBody? {
        guard let content = f.string("content") ?? f.string("text") else { return nil }
        var text = GenuiText(content: content)
        text.size = f.choice("size") ?? .body
        // `center: true` is the older spelling of `align: center`.
        text.align = f.choice("align") ?? ((f.bool("center") ?? false) ? .center : nil)
        text.tone = f.choice("tone")
        text.mono = f.bool("mono") ?? false
        return .text(text)
    }

    private mutating func row(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        guard let items = f.array("items") else { return nil }
        let children = nodes(items, depth: depth + 1)
        guard !children.isEmpty else { return nil }
        var row = GenuiRow(items: children)
        row.wrap = f.bool("wrap") ?? false
        row.spacer = f.bool("spacer") ?? false
        row.justify = f.choice("justify")
        return .row(row)
    }

    private mutating func col(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        guard let items = f.array("items") else { return nil }
        let children = nodes(items, depth: depth + 1)
        guard !children.isEmpty else { return nil }
        return .col(GenuiCol(items: children, gap: f.number("gap", 0...GenuiLimits.gap), width: f.number("width", 1...100)))
    }

    private mutating func grid(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        guard let items = f.array("items") else { return nil }
        let children = nodes(items, depth: depth + 1)
        guard !children.isEmpty else { return nil }
        let cols = f.int("cols", 1...Double(GenuiLimits.gridColumns)) ?? f.int("columns", 1...Double(GenuiLimits.gridColumns)) ?? 1
        return .grid(GenuiGrid(cols: cols, items: children))
    }

    private mutating func card(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        var children: [GenuiNode] = []
        if let items = f.array("items") ?? f.array("content") ?? f.array("body") {
            children = nodes(items, depth: depth + 1)
        }
        var card = GenuiCard(items: children)
        card.title = f.string("title") ?? f.string("label")
        card.eyebrow = f.string("eyebrow", limit: GenuiLimits.eyebrow)
        card.tone = f.choice("tone")
        card.accent = Self.color(f.string("accent"))
        card.flat = f.bool("flat") ?? false
        // A card with nothing inside is no box; its title, if it has one, is still something said.
        if children.isEmpty, card.title == nil, card.eyebrow == nil { return nil }
        return .card(card)
    }

    private static func stat(_ f: GenuiFields) -> GenuiBody? {
        guard let label = f.string("label"), let value = f.string("value", limit: 128) else { return nil }
        var stat = GenuiStat(label: label, value: value)
        stat.delta = f.string("delta", limit: 64)
        stat.spark = spark(f.value("spark"))
        stat.hero = (f.string("size", limit: 16) ?? "") == "hero"
        return .stat(stat)
    }

    /// One `stat` carrying a list of metrics (`{type: "stat", items: [{label, value}, …]}`) means those metrics side
    /// by side: the web reads it as a row of stats, and so does the app.
    private mutating func statGroup(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        guard let items = f.array("items"), !items.isEmpty else { return nil }
        var stats: [GenuiNode] = []
        for entry in items {
            if case .object(let object) = entry, object["type"]?.stringValue != nil {
                if let node = node(entry, depth: depth + 1) { stats.append(node) }
                continue
            }
            guard let object = entry.objectValue else { return nil }
            let fields = GenuiFields(object)
            guard let label = fields.string("label") ?? fields.string("name"), let value = fields.string("value", limit: 128) else { return nil }
            var stat = GenuiStat(label: label, value: value)
            stat.delta = fields.string("delta", limit: 64)
            stat.spark = Self.spark(fields.value("spark"))
            stat.hero = (fields.string("size", limit: 16) ?? "") == "hero"
            stats.append(GenuiNode(body: .stat(stat)))
        }
        return stats.isEmpty ? nil : .row(GenuiRow(items: stats))
    }

    /// A spark is at least two points and at most 60, all numbers.
    private static func spark(_ value: GenuiValue?) -> [Double]? {
        guard case .array(let items)? = value else { return nil }
        let points = items.prefix(GenuiLimits.sparkPoints)
        let numbers = points.compactMap { item -> Double? in
            switch item {
            case .number(let number): return number.isFinite ? number : nil
            case .string(let text): return Double(text)
            default: return nil
            }
        }
        guard numbers.count >= 2, numbers.count == points.count else { return nil }
        return numbers
    }

    private mutating func list(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        guard let raw = f.array("items") else { return nil }
        var items: [GenuiList.Item] = []
        for entry in raw {
            guard items.count < GenuiLimits.listItems else { break }
            switch entry {
            case .string(let text):
                items.append(.text(String(text.prefix(GenuiLimits.string))))
            case .object(let object):
                if object["type"]?.stringValue != nil {
                    if let node = node(entry, depth: depth + 1) { items.append(.node(node)) }
                } else {
                    let fields = GenuiFields(object)
                    // `label`, `name`, `text` and `content` are what models write for a title; `description` for a desc.
                    let title = fields.string("title") ?? fields.string("label") ?? fields.string("name") ?? fields.string("text") ?? fields.string("content")
                    let desc = fields.string("desc") ?? fields.string("description") ?? fields.string("detail")
                    if let title { items.append(.entry(title: title, desc: desc)) }
                }
            default:
                continue
            }
        }
        guard !items.isEmpty else { return nil }
        return .list(GenuiList(items: items, filter: f.string("filter", limit: 64)))
    }

    private mutating func table(_ f: GenuiFields, depth: Int) -> GenuiBody? {
        // `headers` and `data` are what models write for `columns` and `rows`.
        let declaredColumns = f.array("columns") ?? f.array("headers")
        let rawRows = f.array("rows") ?? f.array("data") ?? f.array("items")
        var columns = Self.columns(declaredColumns)
        var rows = Self.rows(rawRows, keys: Self.columnKeys(declaredColumns))
        // No columns named: the first row is the header, as a pasted table reads.
        if declaredColumns == nil, let header = rows.first {
            columns = header.prefix(GenuiLimits.tableColumns).map { String($0.text.prefix(GenuiLimits.tableHeader)) }
            rows.removeFirst()
        }
        guard !columns.isEmpty else { return nil }
        rows = rows.compactMap { row in
            let cells = row.prefix(columns.count)
            return cells.isEmpty ? nil : Array(cells)
        }
        guard !rows.isEmpty else { return nil }
        let rawTypes = f.array("types")
        let types: [GenuiTable.CellType] = columns.indices.map { index in
            guard let rawTypes, index < rawTypes.count, case .string(let name) = rawTypes[index], let type = GenuiTable.CellType(rawValue: name) else { return .text }
            return type
        }
        var table = GenuiTable(columns: columns, rows: rows, types: types, details: Array(repeating: nil, count: rows.count))
        table.total = f.bool("total") ?? false
        table.wrap = f.bool("wrap") ?? false
        if let rawDetails = f.array("details") {
            var any = false
            for (index, entry) in rawDetails.enumerated() where index < rows.count {
                guard !table.isGroupRow(rows[index]), case .array(let rawNodes) = entry else { continue }
                let nodes = nodes(rawNodes, depth: depth + 1)
                if !nodes.isEmpty {
                    table.details[index] = nodes
                    any = true
                }
            }
            if !any { table.details = [] }
        }
        return .table(table)
    }

    private static func columns(_ raw: [GenuiValue]?) -> [String] {
        guard let raw else { return [] }
        var out: [String] = []
        for entry in raw {
            guard out.count < GenuiLimits.tableColumns else { break }
            switch entry {
            case .string(let text): out.append(String(text.prefix(GenuiLimits.tableHeader)))
            case .object(let object):
                let fields = GenuiFields(object)
                if let label = fields.string("label") ?? fields.string("value") ?? fields.string("title") ?? fields.string("name", limit: GenuiLimits.tableHeader) {
                    out.append(String(label.prefix(GenuiLimits.tableHeader)))
                }
            default: continue
            }
        }
        return out
    }

    private static func columnKeys(_ raw: [GenuiValue]?) -> [String] {
        raw?.compactMap { entry in
            guard case .object(let object) = entry else { return nil }
            let fields = GenuiFields(object)
            return fields.string("key") ?? fields.string("name") ?? fields.string("field") ?? fields.string("label") ?? fields.string("title")
        } ?? []
    }

    /// Rows as cells: a list of lists, or a list of records read by the columns' keys.
    private static func rows(_ raw: [GenuiValue]?, keys: [String]) -> [[GenuiTable.Cell]] {
        guard let raw else { return [] }
        var out: [[GenuiTable.Cell]] = []
        var objectKeys: [String] = keys
        for entry in raw {
            guard out.count < GenuiLimits.tableRows else { break }
            switch entry {
            case .array(let cells):
                let converted = cells.prefix(GenuiLimits.tableColumns).compactMap(cell)
                if !converted.isEmpty { out.append(converted) }
            case .object(let object):
                if objectKeys.isEmpty { objectKeys = object.keys.sorted() }
                let converted = objectKeys.prefix(GenuiLimits.tableColumns).compactMap { cell(object[$0]) }
                if !converted.isEmpty { out.append(converted) }
            default:
                continue
            }
        }
        return out
    }

    private static func cell(_ value: GenuiValue?) -> GenuiTable.Cell? {
        switch value {
        case .string(let text)?: return .text(String(text.prefix(GenuiLimits.tableCell)))
        case .number(let number)?: return number.isFinite ? .number(number) : nil
        case .bool(let on)?: return .text(on ? "true" : "false")
        default: return nil
        }
    }

    private static func callout(_ f: GenuiFields) -> GenuiBody? {
        // The prose is `content`; models also write `text`, `body` or `desc`.
        guard let content = f.string("content") ?? f.string("text") ?? f.string("body") ?? f.string("desc") else { return nil }
        var callout = GenuiCallout(content: content)
        callout.title = f.string("title")
        // `danger` and `warn` are the other families' spellings of the same tones.
        switch (f.string("tone", limit: 16) ?? "").lowercased() {
        case "success": callout.tone = .success
        case "warning", "warn": callout.tone = .warning
        case "error", "danger": callout.tone = .error
        default: callout.tone = .info
        }
        return .callout(callout)
    }

    private static func badge(_ f: GenuiFields) -> GenuiBody? {
        guard let label = f.string("label") ?? f.string("text") ?? f.string("value") else { return nil }
        var badge = GenuiBadge(label: label)
        badge.tone = f.choice("tone")
        badge.icon = f.string("icon", limit: 64)
        return .badge(badge)
    }

    private static func keyValue(_ f: GenuiFields) -> GenuiBody? {
        guard let raw = f.array("pairs") ?? f.array("items") ?? f.array("rows") ?? f.array("entries") else { return nil }
        var pairs: [GenuiKeyValue.Pair] = []
        for entry in raw {
            guard pairs.count < GenuiLimits.keyValuePairs else { break }
            switch entry {
            case .object(let object):
                let fields = GenuiFields(object)
                // `label` is what models write for `key`.
                guard let key = fields.string("key", limit: GenuiLimits.keyValueKey) ?? fields.string("label", limit: GenuiLimits.keyValueKey),
                      let value = fields.string("value")
                else { continue }
                pairs.append(.init(key: key, value: value))
            case .array(let cells):
                // A pair written as two cells: `[key, value]`.
                guard let key = cells.first?.stringValue.map({ String($0.prefix(GenuiLimits.keyValueKey)) }) else { continue }
                pairs.append(.init(key: key, value: cells.count > 1 ? stringOf(cell: cells[1]) : ""))
            default:
                continue
            }
        }
        guard !pairs.isEmpty else { return nil }
        return .keyValue(GenuiKeyValue(pairs: pairs))
    }

    // MARK: Rules

    /// A root that is itself a component (`{type: "callout", ...}`) instead of a block with `items`.
    private static func isComponentRoot(_ object: [String: GenuiValue]) -> Bool {
        guard let type = object["type"]?.stringValue, !type.isEmpty else { return false }
        if object["items"]?.arrayValue == nil { return true }
        return type != "genui" && !(type == "stack" && object["children"]?.arrayValue != nil)
    }

    /// The kinds that carry a `title` of their own, so a single-component root's title is not the block's.
    private static func hasOwnTitle(_ type: String) -> Bool { type == "card" || type == "callout" }

    /// A node with no `type` whose fields name the one component they fit.
    private static func inferredType(_ object: [String: GenuiValue]) -> String? {
        guard object["type"] == nil else { return nil }
        var matches: [String] = []
        if object["columns"]?.arrayValue != nil, object["rows"]?.arrayValue != nil || object["data"]?.arrayValue != nil { matches.append("table") }
        if object["pairs"]?.arrayValue != nil { matches.append("keyvalue") }
        return matches.count == 1 ? matches[0] : nil
    }

    /// A colour the block may paint with: a hex literal or a short rgb()/rgba() (nothing else reaches a view).
    private static func color(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard text.count <= 64 else { return nil }
        if text.hasPrefix("#") {
            let digits = text.dropFirst()
            let valid = digits.count == 3 || digits.count == 4 || digits.count == 6 || digits.count == 8
            return valid && digits.allSatisfy(\.isHexDigit) ? text : nil
        }
        for prefix in ["rgb(", "rgba(", "hsl(", "hsla("] where text.hasPrefix(prefix) && text.hasSuffix(")") && text.count <= 66 {
            return text
        }
        return nil
    }
}

/// A text value out of a keyvalue's array pair: numbers print as the model wrote them.
private nonisolated func stringOf(cell value: GenuiValue) -> String {
    switch value {
    case .number(let number): return GenuiTable.format(number)
    case .bool(let on): return on ? "true" : "false"
    case .string(let text): return String(text.prefix(GenuiLimits.string))
    default: return ""
    }
}

// MARK: - Fences

/// A ```dsh-ui code block in an answer, as the app reads it.
nonisolated enum GenuiFence {
    /// What a fence's body is right now.
    enum Parsed: Sendable, Equatable {
        case spec(GenuiSpec)
        /// Nothing written yet.
        case empty
        /// JSON that is not closed yet: the answer is still being written, so the code shows quietly.
        case writing
        /// A finished block that cannot be read: the code stays and this says why.
        case invalid(String)
    }

    /// Whether a fence's language marks a genui block. Trailing punctuation and case are absorbed, as the plugin's
    /// `normalizeFenceLanguage` does (`dsh-ui>`, `DSH-UI`), while `dsh-ui-something` stays another language.
    static func isGenui(language: String) -> Bool {
        var text = language.trimmingCharacters(in: .whitespaces).lowercased()
        while let last = text.last, ">`\"'.,;:)]】」』".contains(last) { text.removeLast() }
        return text == "dsh-ui"
    }

    /// Reads a fence's body: the spec, or why there is none yet.
    static func parse(_ raw: String) -> Parsed {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        switch balance(text) {
        case .malformed: return .invalid("This block's JSON has a bracket that doesn't match, so it is shown as code.")
        case .unclosed: return .writing
        case .complete: break
        }
        guard let value = decode(text) else {
            return .invalid("This block isn't valid JSON, so it is shown as code.")
        }
        var root = value
        // The model escaped the whole block into a string: read it once more, and only once.
        if case .string(let inner) = value, let decoded = decode(inner) { root = decoded }
        var reader = GenuiReader()
        switch reader.spec(root) {
        case .success(let spec): return .spec(spec)
        case .failure(let failure): return .invalid(failure.message)
        }
    }

    private static func decode(_ text: String) -> GenuiValue? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(GenuiValue.self, from: data)
    }

    private enum Balance { case complete, unclosed, malformed }

    /// Whether the JSON's brackets and strings close, ignoring what is between them.
    private static func balance(_ text: String) -> Balance {
        var open: [Character] = []
        var inString = false
        var escaped = false
        for character in text {
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
                continue
            }
            switch character {
            case "\"": inString = true
            case "{": open.append("}")
            case "[": open.append("]")
            case "}", "]":
                if open.popLast() != character { return .malformed }
            default: break
            }
        }
        return inString || !open.isEmpty ? .unclosed : .complete
    }
}
