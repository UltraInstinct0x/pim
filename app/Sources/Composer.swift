import PhotosUI
import SwiftUI

/// The field messages are written in. A refused send keeps the words and says why.
struct Composer<Footer: View>: View {
    /// Names the words not sent yet, which stay when the person goes elsewhere.
    let draft: String
    let prompt: String
    var working = false
    var onStop: (() async throws -> Void)?
    /// Sends the text; the id is the same when the same text is tried again, so Pi takes it once.
    /// `after`: once the run under way ended, not into it.
    let onSend: (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void
    /// Below the box: what it runs on.
    @ViewBuilder var footer: Footer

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
        VStack(alignment: .leading, spacing: 0) {
            if let error { Notice(text: error).padding(.bottom, 8) }
            VStack(alignment: .leading, spacing: 0) {
                if !files.isEmpty { AttachmentStrip(files: $files) }
                TextField("Message", text: $text, prompt: Text(prompt).foregroundStyle(Theme.muted), axis: .vertical)
                    .lineLimit(1...7)
                    .focused($focused)
                    .padding(.horizontal, 14)
                    .padding(.top, 13)
                    .padding(.bottom, 2)
                HStack(spacing: 0) {
                    if dictation.isOn {
                        IconButton("Discard dictation", "xmark", size: 16) { cancelDictation() }
                        DictationMeter(dictation: dictation).padding(.horizontal, 6)
                        IconButton("Keep dictation", "checkmark", size: 17) { dictation.stop() }.foregroundStyle(Theme.primary)
                    } else {
                        AttachMenu(files: $files, error: $error)
                        Spacer(minLength: 4)
                        // Also beside words already there: what is said is added to them.
                        IconButton("Dictate", "mic", size: 17) { listen() }
                        if working, isEmpty, let onStop {
                            action("Stop", "square") { try await onStop() }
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
                .padding(.horizontal, 2)
            }
            .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
            .outlined(focused ? Theme.primary.opacity(0.55) : Theme.edge)
            .contentShape(.rect)
            .onTapGesture { focused = true }
            HStack(spacing: 0) { footer }.frame(minHeight: focused ? 0 : 36)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, focused ? 6 : 0)
        .background(Theme.canvas.ignoresSafeArea())
        .animation(.snappy(duration: 0.2), value: dictation.isOn)
        .sensoryFeedback(.impact(weight: .light), trigger: dictation.isOn)
        .onAppear { if text.isEmpty { text = UserDefaults.standard.string(forKey: "draft-\(draft)") ?? "" } }
        .onChange(of: text) { _, now in UserDefaults.standard.set(now.isEmpty ? nil : now, forKey: "draft-\(draft)") }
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
                if busy { Comet(size: 18) } else { Image(systemName: icon).font(.system(size: icon == "square" ? 15 : 19, weight: .medium)) }
            }
            .foregroundStyle(Theme.primary.opacity(enabled ? 1 : 0.4))
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(busy || !enabled)
        .animation(.snappy(duration: 0.15), value: enabled)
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
