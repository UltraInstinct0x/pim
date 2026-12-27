import AVFoundation
import Speech
import SwiftUI

/// Speech to text for the composer, with Apple's recognizer: on the device where the language allows it.
@Observable
final class Dictation {
    private(set) var isOn = false
    private(set) var since = Date.now
    /// How loud the last moments were, 0 to 1, the newest last.
    private(set) var levels = [Double](repeating: 0, count: 28)
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    /// Listens until `stop`; `heard` gets the words so far, whole each time.
    func start(heard: @escaping (String) -> Void) async throws {
        guard await Self.mayListen() else {
            throw PiError.refused("Allow the microphone and speech recognition for \(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "this app") in Settings.")
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw PiError.refused("Speech recognition isn’t available right now.")
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        let engine = AVAudioEngine()
        levels = levels.map { _ in 0 }
        Self.feed(request, from: engine.inputNode) { [weak self] level in
            guard let self, isOn else { return }
            levels.removeFirst()
            levels.append(level)
        }
        engine.prepare()
        try engine.start()
        (self.engine, self.request) = (engine, request)
        since = .now
        isOn = true
        var words = Words()
        task = Self.recognize(request, with: recognizer) { [weak self] said, ended in
            guard let self, self.request === request else { return }
            if let said { heard(words.with(said)) }
            if ended { finished() }
        }
    }

    /// Stops listening. The last words may still change a moment after, unless they are discarded.
    func stop(discarding: Bool = false) {
        if discarding {
            task?.cancel()
            (request, task) = (nil, nil)
        }
        guard isOn else { return }
        isOn = false
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func finished() {
        stop()
        (request, task) = (nil, nil)
    }

    private nonisolated static func mayListen() async -> Bool {
        let speech = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    // The tap runs on the audio thread and the recognizer calls back on its own queue: made outside the main actor.

    private nonisolated static func feed(
        _ request: SFSpeechAudioBufferRecognitionRequest, from input: AVAudioInputNode,
        level: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        nonisolated(unsafe) let request = request
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
            let loud = loudness(buffer)
            Task { @MainActor in level(loud) }
        }
    }

    private nonisolated static func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        let power = (0..<count).reduce(Float(0)) { $0 + samples[$1] * samples[$1] } / Float(count)
        // From -50 dB, a quiet room, to -10 dB, a voice close by.
        return Double(min(max((10 * log10(max(power, 1e-9)) + 50) / 40, 0), 1))
    }

    private nonisolated static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
        heard: @escaping @MainActor @Sendable (_ words: String?, _ ended: Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let words = result?.bestTranscription.formattedString
            let ended = error != nil || result?.isFinal == true
            Task { @MainActor in heard(words, ended) }
        }
    }
}

/// What was said so far. After a pause the recognizer may start its text over: what it had is kept before the new.
nonisolated struct Words {
    private var kept = ""
    private var last = ""

    mutating func with(_ now: String) -> String {
        if now.count < last.count / 2, !last.hasPrefix(now) { kept += last + " " }
        if !now.isEmpty { last = now }
        return kept + last
    }
}

/// How loud it is and how long it listens.
struct DictationMeter: View {
    let dictation: Dictation

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                ForEach(Array(dictation.levels.enumerated()), id: \.offset) { _, level in
                    Capsule().fill(Theme.primary).frame(maxWidth: 3).frame(height: 3 + 23 * level)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            Text(dictation.since, style: .timer).monospacedDigit().font(.pi(.footnote)).foregroundStyle(Theme.muted)
        }
        .accessibilityElement()
        .accessibilityLabel("Listening")
    }
}
