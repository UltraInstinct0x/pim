import AppIntents

/// "Ask Pi" from Siri, Shortcuts, Spotlight and the Action button: starts a session without opening the app.
struct AskPi: AppIntent {
    static let title: LocalizedStringResource = "Ask Pi"
    static let description = IntentDescription("Starts a session in Pi with your message.")

    @Parameter(title: "Message", requestValueDialog: "What should Pi do?")
    var message: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let account = try AccountStore.load().first else { return .result(dialog: "Open the app and sign in to your Pi first.") }
        _ = try await PiClient(account: account).start(in: nil, text: message, requestId: UUID().uuidString)
        return .result(dialog: "Pi is on it.")
    }
}

struct RoamShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskPi(),
            phrases: ["Ask \(.applicationName)", "Tell \(.applicationName) something"],
            shortTitle: "Ask Pi",
            systemImageName: "bubble.left"
        )
    }
}
