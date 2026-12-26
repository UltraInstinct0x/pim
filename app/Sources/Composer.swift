import PhotosUI
import SwiftUI

/// The field messages are written in. A refused send keeps the words and says why.
struct Composer<Controls: View>: View {
    let prompt: String
    var working = false
    var onStop: (() async throws -> Void)?
    /// Sends the text; the id is the same when the same text is tried again, so Pi takes it once.
    let onSend: (_ text: String, _ files: [Attachment], _ requestId: String) async throws -> Void
    /// Below the words, on the left: where and on what it runs.
    @ViewBuilder var controls: Controls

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
                        controls
                    }
                    Spacer(minLength: 4)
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
                    }
                }
            }
            .contentShape(.rect)
            .onTapGesture { focused = true }
            .padding(6)
            .glassEffect(.regular.tint(Color(.secondarySystemBackground)).interactive(), in: .rect(cornerRadius: 26))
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
        Button {
            Task {
                busy = true
                defer { busy = false }
                do {
                    error = nil
                    try await run()
                } catch {
                    self.error = error.localizedDescription
                }
            }
        } label: {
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

    private func send() async throws {
        dictation.stop(discarding: true)
        let sending = said
        let sent = files
        let id = attempt?.text == sending ? attempt!.id : UUID().uuidString
        attempt = (sending, id)
        text = ""
        files = []
        do {
            try await onSend(sending, sent, id)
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

/// Starts a session in the place picked: the first message makes and names it.
struct NewSessionComposer: View {
    @Environment(SessionsModel.self) private var model
    @State var place: Place?
    /// Made for a message whose files didn't land yet.
    @State private var waiting: (target: SessionsModel.ModelTarget, id: String)?
    private let prompt: String?
    private let asks: (String) -> String
    let onStarted: (String) -> Void

    private var target: SessionsModel.ModelTarget { .new(place: place?.id) }

    /// `asks` makes the message sent of the words typed.
    init(place: Place? = nil, prompt: String? = nil, asks: @escaping (String) -> String = { $0 }, onStarted: @escaping (String) -> Void) {
        (self.prompt, self.asks) = (prompt, asks)
        _place = State(initialValue: place)
        self.onStarted = onStarted
    }

    var body: some View {
        Composer(prompt: prompt ?? place.map { "Ask Pi in \($0.name)" } ?? "Ask Pi") { text, files, requestId in
            let id = try await start(text.isEmpty ? "" : asks(text), files, requestId)
            waiting = nil
            model.started(in: place?.id)
            await Notifier.askOnce()
            Task { await model.refresh() }
            onStarted(id)
        } controls: {
            if !model.home.places.isEmpty {
                Menu {
                    Picker("Start in", selection: $place) {
                        Text("No space").tag(Place?.none)
                        ForEach(model.home.places) { Text($0.name).tag(Optional($0)) }
                    }
                } label: {
                    Group {
                        if let place { Glyph(place.id, size: 22) } else { Image(systemName: "folder").font(.body.weight(.medium)) }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Start in \(place?.name ?? "no space")")
            }
            ModelButton(target: target).id(target)
        }
    }

    /// Files land in the session they are for, so with some it is made first and written to once they are there. When
    /// one doesn't land, trying again goes on in the session made.
    private func start(_ text: String, _ files: [Attachment], _ requestId: String) async throws -> String {
        let client = model.client
        if files.isEmpty {
            return try await client.start(in: place?.id, text: text, requestId: requestId, model: model.picked[target])
        }
        let id: String
        if let waiting, waiting.target == target {
            id = waiting.id
        } else {
            let line = text.split(separator: "\n").first.map(String.init) ?? files[0].name
            let name = line.count > 60 ? line.prefix(59) + "…" : line
            id = try await client.start(in: place?.id, name: name, text: nil, requestId: requestId, model: model.picked[target])
            waiting = (target, id)
        }
        try await client.send(text, files: files.upload(to: id, client), to: id, requestId: requestId)
        return id
    }
}
