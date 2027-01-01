import PhotosUI
import SwiftUI

/// The field messages are written in. A refused send keeps the words and says why.
struct Composer<Destination: View>: View {
    let prompt: String
    var working = false
    var onStop: (() async throws -> Void)?
    var modelTarget: SessionsModel.ModelTarget? = nil
    /// The session whose kept draft this composer writes to; none: the field keeps its words to itself.
    var draftKey: String? = nil
    /// Sends the text; the id is the same when the same text is tried again, so Pi takes it once.
    /// `after`: once the run under way ended, not into it.
    let onSend: (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void
    @ViewBuilder var destination: Destination

    @Environment(SessionsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text = ""
    @State private var attempt: (text: String, id: String)?
    @State private var busy = false
    @State private var error: String?
    @State private var files: [Attachment] = []
    @State private var dictation = Dictation()
    @State private var beforeDictation = ""
    @FocusState private var focused: Bool

    private var isEmpty: Bool { said.isEmpty && files.isEmpty }
    private var said: String { field.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var expanded: Bool { focused || !field.wrappedValue.isEmpty || !files.isEmpty || dictation.isOn || typeSize.isAccessibilitySize }
    /// What is typed here: a session's kept draft (where Quote writes too), or the field's own.
    private var field: Binding<String> {
        guard let draftKey else { return $text }
        let model = model
        return Binding(get: { model.draft(for: draftKey) }, set: { model.setDraft($0, for: draftKey) })
    }
    private var quoteRequests: Int { draftKey.map { model.quoteRequests[$0] ?? 0 } ?? 0 }
    private var radius: CGFloat { expanded ? 26 : 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error { Notice(text: error).padding(.horizontal, 6) }
            if dictation.isOn { DictationMeter(dictation: dictation).padding(.horizontal, 16).padding(.vertical, 6).glassEffect(.regular, in: .capsule) }
            VStack(alignment: .leading, spacing: 0) {
                if !files.isEmpty { AttachmentStrip(files: $files).padding(.top, 4) }
                ComposerLayout(expanded: expanded) {
                    TextField(prompt, text: field, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...(expanded ? 6 : 1))
                        .focused($focused)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilitySortPriority(1)
                    ZStack {
                        if dictation.isOn {
                            icon("Discard dictation", "xmark", action: cancelDictation)
                        } else {
                            AttachMenu(files: $files, error: $error)
                        }
                    }
                    HStack(spacing: 2) {
                        if expanded, !dictation.isOn { destination }
                        if let modelTarget, !dictation.isOn {
                            ModelButton(target: modelTarget, compact: !expanded)
                                .id(modelTarget)
                        }
                    }
                    .frame(minHeight: 44)
                    icon(dictation.isOn ? "Keep dictation" : "Dictate", dictation.isOn ? "checkmark" : "mic") {
                        if dictation.isOn { dictation.stop() } else { listen() }
                    }
                    .opacity(expanded ? 1 : 0)
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
                    submit
                }
            }
            .padding(6)
            // Not `.interactive()`: on iOS 27 such glass takes the taps meant for a menu lying over it.
            .glassEffect(.regular.tint(Color(.secondarySystemBackground).opacity(0.35)), in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(.separator, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .snappy, value: expanded)
        .animation(reduceMotion ? nil : .snappy, value: dictation.isOn)
        .sensoryFeedback(.impact(weight: .light), trigger: dictation.isOn)
        .onChange(of: quoteRequests) { _, _ in
            guard draftKey != nil else { return }
            Task {
                // The quoted words land first, then the field takes the keyboard to reply.
                try? await Task.sleep(for: .milliseconds(60))
                focused = true
            }
        }
        .onDisappear { dictation.stop() }
    }

    @ViewBuilder private var submit: some View {
        if working, isEmpty, let onStop {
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
            .disabled(busy)
            .accessibilityLabel("Dictate")
        } else {
            action("Send", "arrow.up", enabled: !isEmpty) { try await send() }
                .contextMenu {
                    if working, !isEmpty {
                        Button("Send now", systemImage: "arrow.up") { run { try await send() } }
                        Button("Send when it’s done", systemImage: "clock.arrow.circlepath") { run { try await send(after: true) } }
                    }
                }
        }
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
        let before = said.isEmpty ? "" : said + " "
        beforeDictation = field.wrappedValue
        let field = field
        Task {
            do {
                error = nil
                try await dictation.start { field.wrappedValue = before + $0 }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func cancelDictation() {
        dictation.stop(discarding: true)
        field.wrappedValue = beforeDictation
    }

    private func action(_ title: String, _ icon: String, enabled: Bool = true, run: @escaping () async throws -> Void) -> some View {
        Button { self.run(run) } label: {
            Group {
                if busy { ProgressView().tint(.white) } else { Image(systemName: icon).fontWeight(.semibold) }
            }
            .foregroundStyle(enabled ? Color.white : .secondary)
            .frame(width: 40, height: 40)
            .background(enabled ? AnyShapeStyle(Pixel.action) : AnyShapeStyle(.fill), in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(busy || !enabled)
        .animation(reduceMotion ? nil : .snappy, value: enabled)
        .accessibilityLabel(title)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            busy = true
            defer { busy = false }
            do {
                error = nil
                try await work()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func send(after: Bool = false) async throws {
        dictation.stop(discarding: true)
        let sending = said
        let sent = files
        let id = attempt?.text == sending ? attempt!.id : UUID().uuidString
        attempt = (sending, id)
        field.wrappedValue = ""
        files = []
        do {
            try await onSend(sending, sent, id, after)
        } catch {
            // Not sent: the words come back, before any typed meanwhile.
            files = sent + files
            let typed = field.wrappedValue
            field.wrappedValue = typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? sending : sending + "\n" + typed
            throw error
        }
        attempt = nil
        focused = false
    }
}

/// Moves the same text field between rows without replacing its focus, selection or input session.
private nonisolated struct ComposerLayout: Layout {
    let expanded: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 44)).width
        return CGSize(width: width, height: frames(width, subviews).map(\.maxY).max() ?? 0)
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

/// Writes to the chief, or starts a session in the space picked: its first message makes and names it.
struct NewSessionComposer: View {
    /// Where what is written goes.
    enum Goal: Hashable {
        case chief
        case new(Place?)
    }

    @Environment(SessionsModel.self) private var model
    /// Picked by the person; until then the chief, where there is one and it is offered.
    @State private var picked: Goal?
    /// Made for a message whose files didn't land yet.
    @State private var waiting: (target: SessionsModel.ModelTarget, id: String)?
    /// The machine a new session works on; `nil`: its space's own.
    @State private var machine: String?
    private let place: Place?
    private let prompt: String?
    private let asks: ((String) -> String)?
    let onStarted: (String) -> Void

    /// `asks` makes the message sent of the words typed; such a message starts a session, never goes to the chief.
    init(place: Place? = nil, prompt: String? = nil, asks: ((String) -> String)? = nil, onStarted: @escaping (String) -> Void) {
        (self.place, self.prompt, self.asks) = (place, prompt, asks)
        self.onStarted = onStarted
    }

    private var offersChief: Bool { model.chief != nil && asks == nil }
    private var goal: Goal { picked ?? (offersChief && place == nil ? .chief : .new(place)) }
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
        Composer(prompt: words, modelTarget: target) { text, files, requestId, _ in
            let id: String
            switch goal {
            case .chief:
                guard let chief = model.home.chief else { return }
                id = chief
                try await model.client.send(text, files: files.upload(to: id, model.client), to: id, requestId: requestId)
            case .new(let place):
                id = try await start(text.isEmpty ? "" : asks?(text) ?? text, files, requestId, in: place)
                waiting = nil
                model.started(in: place?.id)
            }
            await Notifier.askOnce()
            Task { await model.refresh() }
            onStarted(id)
        } destination: {
            if offersChief || !model.home.places.isEmpty {
                Menu {
                    Picker("Send to", selection: Binding { goal } set: { picked = $0 }) {
                        if offersChief { Label("Chief", systemImage: "person.crop.square.filled.and.at.rectangle").tag(Goal.chief) }
                        Label("New session", systemImage: "square.and.pencil").tag(Goal.new(nil))
                        ForEach(model.home.places) { Text($0.name).tag(Goal.new($0)) }
                    }
                    if goal != .chief, model.machines.count > 1 {
                        Picker("Works on", selection: $machine) {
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
            return try await client.start(in: place?.id, text: text, requestId: requestId, model: model.picked[target], machine: machine)
        }
        let id: String
        if let waiting, waiting.target == target {
            id = waiting.id
        } else {
            let line = text.split(separator: "\n").first.map(String.init) ?? files[0].name
            let name = line.count > 60 ? line.prefix(59) + "…" : line
            id = try await client.start(in: place?.id, name: name, text: nil, requestId: requestId, model: model.picked[target], machine: machine)
            waiting = (target, id)
        }
        try await client.send(text, files: files.upload(to: id, client), to: id, requestId: requestId)
        return id
    }
}
