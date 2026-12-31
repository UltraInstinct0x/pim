import PhotosUI
import SwiftUI

/// The field messages are written in. A refused send keeps the words and says why.
struct Composer<Controls: View, Resting: View>: View {
    let prompt: String
    var working = false
    var onStop: (() async throws -> Void)?
    /// Sends the text; the id is the same when the same text is tried again, so Pi takes it once.
    /// `after`: once the run under way ended, not into it.
    let onSend: (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void
    /// Below the words, on the left: where and on what it runs.
    @ViewBuilder var controls: Controls
    /// On the right while nobody is typing: the thing that is picked before the message goes (the model).
    /// While the field has focus the composer makes room for the fuller `controls` instead.
    @ViewBuilder var resting: () -> Resting

    @State private var text = ""
    @State private var attempt: (text: String, id: String)?
    @State private var busy = false
    @State private var error: String?
    @State private var files: [Attachment] = []
    @State private var dictation = Dictation()
    @State private var beforeDictation = ""
    @FocusState private var focused: Bool

    private var isEmpty: Bool { said.isEmpty && files.isEmpty }
    private var said: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error { Notice(text: error).padding(.horizontal, 6) }
            if dictation.isOn { DictationMeter(dictation: dictation).padding(.horizontal, 16).padding(.vertical, 6).glassEffect(.regular, in: .capsule) }
            VStack(alignment: .leading, spacing: 0) {
                if !files.isEmpty { AttachmentStrip(files: $files) }
                TextField(prompt, text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($focused)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                HStack(spacing: 0) {
                    if dictation.isOn {
                        Button { cancelDictation() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Discard dictation")
                    } else {
                        AttachMenu(files: $files, error: $error)
                        // The model chooser is the widest thing here and the field needs those taps: below the words it
                        // only shows while the person is typing, at rest one small button on the right holds the model.
                        if focused { controls }
                    }
                    Spacer(minLength: 4)
                    if !dictation.isOn, !focused { resting() }
                    if dictation.isOn {
                        Button { dictation.stop() } label: {
                            Image(systemName: "checkmark").fontWeight(.semibold).frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Keep dictation")
                    } else {
                        // Also beside words already there: what is said is added to them.
                        Button { listen() } label: { Image(systemName: "mic").frame(width: 44, height: 44).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Dictate")
                    }
                    if working, isEmpty, let onStop {
                        action("Stop", "stop.fill") { try await onStop() }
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
            }
            .contentShape(.rect)
            .onTapGesture { focused = true }
            .padding(6)
            // Not `.interactive()`: on iOS 27 such glass takes the taps meant for a menu lying over it.
            .glassEffect(.regular.tint(Color(.secondarySystemBackground)), in: .rect(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.separator) }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .animation(.snappy, value: dictation.isOn)
        .sensoryFeedback(.impact(weight: .light), trigger: dictation.isOn)
        .onDisappear { dictation.stop() }
    }

    /// Adds what is said to what is written, as it is said.
    private func listen() {
        let before = said.isEmpty ? "" : said + " "
        beforeDictation = text
        Task {
            do {
                error = nil
                try await dictation.start { text = before + $0 }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func cancelDictation() {
        dictation.stop(discarding: true)
        text = beforeDictation
    }

    private func action(_ title: String, _ icon: String, enabled: Bool = true, run: @escaping () async throws -> Void) -> some View {
        Button { self.run(run) } label: {
            Group {
                if busy { ProgressView().tint(.white) } else { Image(systemName: icon).fontWeight(.semibold) }
            }
            .foregroundStyle(enabled ? Color.white : .secondary)
            .frame(width: 36, height: 36)
            .background(enabled ? AnyShapeStyle(Pixel.action) : AnyShapeStyle(.fill), in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(busy || !enabled)
        .animation(.snappy, value: enabled)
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
        text = ""
        files = []
        do {
            try await onSend(sending, sent, id, after)
        } catch {
            // Not sent: the words come back, before any typed meanwhile.
            files = sent + files
            text = said.isEmpty ? sending : sending + "\n" + text
            throw error
        }
        attempt = nil
        focused = false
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
        Composer(prompt: words) { text, files, requestId, _ in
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
        } controls: {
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
                    Group {
                        switch goal {
                        case .chief: AppMark(size: 20)
                        case .new(let place?): Glyph(place.id, size: 22)
                        case .new(nil): Image(systemName: "folder").font(.pi(.body).weight(.medium))
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Send to")
                .accessibilityValue(words)
            }
            ModelButton(target: target).id(target)
        } resting: {
            ModelMark(target: target).id(target)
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
