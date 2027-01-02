import PhotosUI
import SwiftUI

/// A quoted message waiting in a composer: shown above the field as a reference chip and sent as a Markdown blockquote
/// ahead of what the person writes. `source` says where it came from (who and when), when known.
nonisolated struct ComposerQuote: Codable, Equatable, Sendable {
    var text: String
    var source: String?
    /// The quote as its chip shows it: plain words, worked out once when the quote is made rather than on every redraw
    /// of the composer while the person types.
    private(set) var preview: String

    init(text: String, source: String? = nil) {
        self.text = text
        self.source = source
        let plain = QuoteText.plain(text)
        preview = plain.isEmpty ? text : plain
    }

    /// `preview` is derived from `text`: the kept drafts stay as they were, and an older draft gets its preview on read.
    private enum CodingKeys: String, CodingKey { case text, source }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(text: try fields.decode(String.self, forKey: .text), source: try fields.decodeIfPresent(String.self, forKey: .source))
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(text, forKey: .text)
        try fields.encodeIfPresent(source, forKey: .source)
    }
}

/// What saving an edit of the quote chip's words leaves: trimmed, cut to the draft's length, and nothing (the chip goes)
/// when nothing is left.
nonisolated enum QuoteEdit {
    static func saved(_ edited: String, source: String?, limit: Int = SessionsModel.draftLength) -> ComposerQuote? {
        let kept = QuoteText.fitted(edited, limit: limit)
        return kept.isEmpty ? nil : ComposerQuote(text: kept, source: source)
    }
}

/// What is written in a composer and how sending it went, kept apart from where the composer is drawn: the same
/// draft rests in the dock and opens in the editor above the keyboard, so every word, file and quote stays put.
@Observable final class ComposerDraft {
    var text = ""
    var files: [Attachment] = []
    /// The message being replied to, kept above the field as a chip; sent as a blockquote ahead of the words typed.
    var quote: ComposerQuote?
    var error: String?
    var busy = false
    /// The editor is open, to write and send in. Otherwise the dock rests in its place.
    var editing = false
    /// The editor should take the keyboard as it opens: the person tapped the dock to write.
    fileprivate var wantsKeyboard = false
    /// Bumped when a Quote writes into this draft, so its composer takes the field and the keyboard.
    var quoteRequests = 0
    fileprivate var attempt: (text: String, id: String)?
    fileprivate var beforeDictation = ""
    let dictation = Dictation()

    var said: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { said.isEmpty && files.isEmpty && quote == nil }
}

/// Where a composer is drawn: both parts in place, resting in the tab bar's dock, or open as the editor above the
/// keyboard.
enum ComposerStyle {
    case inline, dock, editor
}

/// The field messages are written in. At rest it is a small dock; writing opens the editor above the keyboard.
struct Composer<Destination: View>: View {
    let prompt: String
    var working = false
    var onStop: (() async throws -> Void)?
    var modelTarget: SessionsModel.ModelTarget? = nil
    @Bindable var draft: ComposerDraft
    var style: ComposerStyle = .inline
    /// Sends the text; the id is the same when the same text is tried again, so Pi takes it once.
    /// `after`: once the run under way ended, not into it.
    let onSend: (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void
    @ViewBuilder var destination: Destination

    @Environment(SessionsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    @State private var editsQuote = false

    /// The dock/editor split (Home, a space, Goals): the dock rests in the tab bar, the editor opens above the
    /// keyboard.
    private var splits: Bool { style != .inline }
    /// The controls are drawn: always in the editor; a session's own composer (and a sheet's) opens up while it is
    /// written in, and rests compact with the small model mark otherwise.
    private var expanded: Bool {
        switch style {
        case .dock: false
        case .editor: true
        case .inline: focused || !draft.text.isEmpty || !draft.files.isEmpty || draft.quote != nil || draft.dictation.isOn || typeSize.isAccessibilitySize
        }
    }
    /// The prompt is a field to write in straight away; only the dock rests as a button that opens the editor.
    private var hasField: Bool { style != .dock }
    private var radius: CGFloat { expanded ? 26 : 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = draft.error { Notice(text: error).padding(.horizontal, 6) }
            if draft.dictation.isOn { DictationMeter(dictation: draft.dictation).padding(.horizontal, 16).padding(.vertical, 6).glassEffect(.regular, in: .capsule) }
            VStack(alignment: .leading, spacing: 0) {
                if let quote = draft.quote {
                    QuoteChip(quote: quote, onEdit: { editsQuote = true }, onRemove: { withAnimation(.snappy) { draft.quote = nil } })
                        .padding(.top, 4)
                }
                if !draft.files.isEmpty { AttachmentStrip(files: $draft.files).padding(.top, 4) }
                ComposerLayout(expanded: expanded) {
                    if hasField {
                        TextField(prompt, text: $draft.text, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(1...(expanded ? 6 : 1))
                            .focused($focused)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilitySortPriority(1)
                    } else {
                        Button { openEditor() } label: {
                            Text(prompt)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(prompt)
                    }
                    ZStack {
                        if draft.dictation.isOn {
                            icon("Discard dictation", "xmark", action: cancelDictation)
                        } else {
                            AttachMenu(files: $draft.files, error: $draft.error)
                        }
                    }
                    HStack(spacing: 2) {
                        if expanded, !draft.dictation.isOn { destination }
                        if let modelTarget, !draft.dictation.isOn {
                            ModelButton(target: modelTarget, compact: !expanded)
                                .id(modelTarget)
                        }
                    }
                    .frame(minHeight: 44)
                    icon(draft.dictation.isOn ? "Keep dictation" : "Dictate", draft.dictation.isOn ? "checkmark" : "mic") {
                        if draft.dictation.isOn { draft.dictation.stop() } else { listen() }
                    }
                    .opacity(expanded ? 1 : 0)
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
                    submit
                }
            }
            .padding(6)
            .modifier(ComposerGlass(radius: radius, plain: style == .dock))
        }
        .padding(.horizontal, style == .dock ? 0 : 14)
        .padding(.bottom, style == .dock ? 0 : 8)
        .animation(reduceMotion ? nil : .snappy, value: expanded)
        .animation(reduceMotion ? nil : .snappy, value: draft.dictation.isOn)
        .sensoryFeedback(.impact(weight: .light), trigger: draft.dictation.isOn)
        .onChange(of: draft.quoteRequests) { _, _ in
            // A quote lands first, then the field opens and takes the keyboard to reply.
            if splits { draft.editing = true }
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                focused = true
            }
        }
        .onChange(of: focused) { _, on in
            guard splits, expanded else { return }
            if !on, draft.isEmpty, !draft.dictation.isOn, !typeSize.isAccessibilitySize { draft.editing = false }
        }
        .onChange(of: draft.files.count) { _, count in
            guard splits else { return }
            if count > 0, !expanded { draft.editing = true }
            if count == 0, expanded, draft.isEmpty, !focused, !draft.dictation.isOn, !typeSize.isAccessibilitySize { draft.editing = false }
        }
        .onChange(of: draft.quote != nil) { _, hasQuote in
            guard splits else { return }
            if hasQuote, !expanded { draft.editing = true }
            if !hasQuote, expanded, draft.isEmpty, !focused, !draft.dictation.isOn, !typeSize.isAccessibilitySize { draft.editing = false }
        }
        .sheet(isPresented: $editsQuote) {
            if let quote = draft.quote {
                QuoteEditorSheet(text: quote.text, source: quote.source) { edited in
                    let saved = QuoteEdit.saved(edited, source: quote.source)
                    withAnimation(.snappy) {
                        draft.quote = saved
                    }
                }
            }
        }
        .onChange(of: draft.dictation.isOn) { _, on in
            guard splits else { return }
            if !on, expanded, draft.isEmpty, !focused, !typeSize.isAccessibilitySize { draft.editing = false }
        }
        .onChange(of: typeSize) { _, size in
            if splits, size.isAccessibilitySize, !draft.editing { draft.editing = true }
        }
        .onAppear {
            if splits, typeSize.isAccessibilitySize, !draft.editing { draft.editing = true }
        }
        .task(id: expanded) {
            guard style == .editor, expanded, draft.wantsKeyboard else { return }
            draft.wantsKeyboard = false
            // The field has to be in the hierarchy before it can take the keyboard.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            focused = true
        }
        .onDisappear {
            // The dock hands over to the editor; only the place that listens stops it when it goes.
            if style != .dock { draft.dictation.stop() }
        }
    }

    @ViewBuilder private var submit: some View {
        if working, draft.isEmpty, let onStop {
            action("Stop", "stop.fill") { try await onStop() }
        } else if !expanded {
            Button(action: listen) {
                Image(systemName: "waveform")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Pixel.coral.opacity(0.35), in: .circle)
                    .overlay { Circle().strokeBorder(Pixel.coral.opacity(0.65), lineWidth: 0.5) }
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(draft.busy)
            .accessibilityLabel("Dictate")
        } else {
            action("Send", "arrow.up", enabled: !draft.isEmpty) { try await send() }
                .contextMenu {
                    if working, !draft.isEmpty {
                        Button("Send now", systemImage: "arrow.up") { run { try await send() } }
                        Button("Send when it’s done", systemImage: "clock.arrow.circlepath") { run { try await send(after: true) } }
                    }
                }
        }
    }

    private func openEditor() {
        draft.wantsKeyboard = true
        draft.editing = true
    }

    private func icon(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Adds what is said to what is written, as it is said.
    private func listen() {
        let before = draft.said.isEmpty ? "" : draft.said + " "
        draft.beforeDictation = draft.text
        if splits { draft.editing = true }
        Task {
            do {
                draft.error = nil
                try await draft.dictation.start { draft.text = before + $0 }
            } catch {
                draft.error = error.localizedDescription
            }
        }
    }

    private func cancelDictation() {
        draft.dictation.stop(discarding: true)
        draft.text = draft.beforeDictation
    }

    private func action(_ title: String, _ icon: String, enabled: Bool = true, run: @escaping () async throws -> Void) -> some View {
        Button { self.run(run) } label: {
            Group {
                if draft.busy { ProgressView().tint(.white) } else { Image(systemName: icon).fontWeight(.semibold) }
            }
            .foregroundStyle(enabled ? Color.white : .secondary)
            .frame(width: 40, height: 40)
            .background(enabled ? AnyShapeStyle(Pixel.action) : AnyShapeStyle(.fill), in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(draft.busy || !enabled)
        .animation(reduceMotion ? nil : .snappy, value: enabled)
        .accessibilityLabel(title)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            draft.busy = true
            defer { draft.busy = false }
            do {
                draft.error = nil
                try await work()
            } catch {
                draft.error = error.localizedDescription
            }
        }
    }

    private func send(after: Bool = false) async throws {
        draft.dictation.stop(discarding: true)
        let reply = draft.said
        let quote = draft.quote
        let sending = QuoteText.outgoing(quote: quote?.text ?? "", reply: reply)
        let sent = draft.files
        guard !sending.isEmpty || !sent.isEmpty else { return }
        let id = draft.attempt?.text == sending ? draft.attempt!.id : UUID().uuidString
        draft.attempt = (sending, id)
        draft.text = ""
        draft.quote = nil
        draft.files = []
        do {
            try await onSend(sending, sent, id, after)
        } catch {
            // Not sent: the words, files and quote come back, before any typed meanwhile.
            draft.files = sent + draft.files
            draft.quote = draft.quote ?? quote
            draft.text = draft.said.isEmpty ? reply : draft.said + "\n" + draft.text
            throw error
        }
        draft.attempt = nil
        focused = false
        if splits { draft.editing = false }
    }
}

/// The composer's own capsule. A docked one rests in the tab bar's bottom accessory, which draws the capsule
/// itself; the others draw their own.
private struct ComposerGlass: ViewModifier {
    let radius: CGFloat
    let plain: Bool

    func body(content: Content) -> some View {
        if plain {
            content
        } else {
            content
                // Not `.interactive()`: on iOS 27 such glass takes the taps meant for a menu lying over it.
                .glassEffect(.regular.tint(Color(.secondarySystemBackground).opacity(0.35)), in: .rect(cornerRadius: radius))
                .overlay {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(.separator, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        }
    }
}

/// Moves the same text field between rows without replacing its focus, selection or input session.
private nonisolated struct ComposerLayout: Layout {
    let expanded: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal, subviews)
        return CGSize(width: width, height: frames(width, subviews).map(\.maxY).max() ?? 0)
    }

    /// The width asked for; without one, the compact dock's own: as wide as its controls and prompt need, so the tab
    /// bar's accessory shrinks around it beside the one tab left when the bar minimizes.
    private func width(_ proposal: ProposedViewSize, _ views: Subviews) -> CGFloat {
        if let given = proposal.width, given.isFinite, given > 0 { return given }
        guard !expanded else { return 320 }
        let hit: CGFloat = 44
        let choices = min(views[2].sizeThatFits(.unspecified).width, hit)
        return views[0].sizeThatFits(.unspecified).width + 2 * hit + choices + 4
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        let hit: CGFloat = 44
        let micWidth: CGFloat = expanded ? hit : 0
        let choicesRoom = max(0, width - 2 * hit - micWidth)
        let choicesWidth = min(views[2].sizeThatFits(.unspecified).width, expanded ? choicesRoom : min(choicesRoom, hit))
        let fieldWidth = max(0, expanded ? width - 24 : choicesRoom - choicesWidth - 4)
        let fieldHeight = views[0].sizeThatFits(ProposedViewSize(width: fieldWidth, height: nil)).height
        let rowY = expanded ? fieldHeight + 4 : 0
        return [
            CGRect(x: expanded ? 12 : hit + 4, y: expanded ? 4 : (hit - fieldHeight) / 2, width: fieldWidth, height: fieldHeight),
            CGRect(x: 0, y: rowY, width: hit, height: hit),
            CGRect(x: expanded ? hit : width - hit - choicesWidth, y: rowY, width: choicesWidth, height: hit),
            CGRect(x: width - hit - micWidth, y: rowY, width: micWidth, height: hit),
            CGRect(x: width - hit, y: rowY, width: hit, height: hit)
        ]
    }
}

/// What a new-session composer has picked and written, kept while its dock and editor trade places.
@Observable final class NewSessionComposerState {
    enum Goal: Hashable {
        case chief
        case new(Place?)
    }

    var picked: Goal?
    /// Made for a message whose files didn't land yet.
    var waiting: (target: SessionsModel.ModelTarget, id: String)?
    /// The machine a new session works on; `nil`: its space's own.
    var machine: String?
    let draft = ComposerDraft()
}

/// Writes to the chief, or starts a session in the space picked: its first message makes and names it.
struct NewSessionComposer: View {
    @Environment(SessionsModel.self) private var model
    let state: NewSessionComposerState
    private let place: Place?
    private let prompt: String?
    private let asks: ((String) -> String)?
    private let style: ComposerStyle
    let onStarted: (String) -> Void

    /// `asks` makes the message sent of the words typed; such a message starts a session, never goes to the chief.
    init(_ state: NewSessionComposerState, place: Place? = nil, prompt: String? = nil, asks: ((String) -> String)? = nil, style: ComposerStyle = .inline, onStarted: @escaping (String) -> Void) {
        (self.state, self.place, self.prompt, self.asks, self.style) = (state, place, prompt, asks, style)
        self.onStarted = onStarted
    }

    private typealias Goal = NewSessionComposerState.Goal
    private var offersChief: Bool { model.chief != nil && asks == nil }
    /// Picked by the person; until then the chief, where there is one and it is offered.
    private var goal: Goal { state.picked ?? (offersChief && place == nil ? .chief : .new(place)) }
    private var target: SessionsModel.ModelTarget {
        switch goal {
        case .chief: .session(model.home.chief ?? "")
        case .new(let place): .new(place: place?.id)
        }
    }

    private var words: String {
        if let prompt { return prompt }
        return switch goal {
        case .chief: "Ask your chief"
        case .new(let place): place.map { "Ask Pi in \($0.name)" } ?? "Ask Pi"
        }
    }

    var body: some View {
        Composer(prompt: words, modelTarget: target, draft: state.draft, style: style) { text, files, requestId, _ in
            let id: String
            switch goal {
            case .chief:
                guard let chief = model.home.chief else { return }
                id = chief
                try await model.client.send(text, files: files.upload(to: id, model.client), to: id, requestId: requestId)
            case .new(let place):
                id = try await start(text.isEmpty ? "" : asks?(text) ?? text, files, requestId, in: place)
                state.waiting = nil
                model.started(in: place?.id)
            }
            await Notifier.askOnce()
            Task { await model.refresh() }
            onStarted(id)
        } destination: {
            if offersChief || !model.home.places.isEmpty {
                Menu {
                    Picker("Send to", selection: Binding { goal } set: { state.picked = $0 }) {
                        if offersChief { Label("Chief", systemImage: "person.crop.square.filled.and.at.rectangle").tag(Goal.chief) }
                        Label("New session", systemImage: "square.and.pencil").tag(Goal.new(nil))
                        ForEach(model.home.places) { Text($0.name).tag(Goal.new($0)) }
                    }
                    if goal != .chief, model.machines.count > 1 {
                        Picker("Works on", selection: Binding { state.machine } set: { state.machine = $0 }) {
                            Text("The space’s machine").tag(String?.none)
                            ForEach(model.machines.filter(\.usable)) { Label($0.name, systemImage: "desktopcomputer").tag(Optional($0.id)) }
                        }
                        .pickerStyle(.menu)
                    }
                } label: {
                    HStack(spacing: 4) {
                        switch goal {
                        case .chief:
                            AppMark(size: 20)
                        case .new(let place):
                            if let place {
                                Glyph(place.id, size: 18)
                                Text(place.name)
                                    .font(.pi(.caption).weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: 64)
                            } else {
                                Image(systemName: "folder").font(.pi(.body).weight(.medium))
                            }
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Send to")
                .accessibilityValue(words)
            }
        }
        .task { try? await model.loadMachines() }
    }

    /// Files land in the session they are for, so with some it is made first and written to once they are there. When
    /// one doesn't land, trying again goes on in the session made.
    private func start(_ text: String, _ files: [Attachment], _ requestId: String, in place: Place?) async throws -> String {
        let client = model.client
        if files.isEmpty {
            return try await client.start(in: place?.id, text: text, requestId: requestId, model: model.picked[target], machine: state.machine)
        }
        let id: String
        if let waiting = state.waiting, waiting.target == target {
            id = waiting.id
        } else {
            let line = text.split(separator: "\n").first.map(String.init) ?? files[0].name
            let name = line.count > 60 ? line.prefix(59) + "…" : line
            id = try await client.start(in: place?.id, name: name, text: nil, requestId: requestId, model: model.picked[target], machine: state.machine)
            state.waiting = (target, id)
        }
        try await client.send(text, files: files.upload(to: id, client), to: id, requestId: requestId)
        return id
    }
}
