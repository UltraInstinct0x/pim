import SwiftUI

/// The sessions and projects the sidebar shows, read again while the app is on screen.
@Observable
final class SessionsModel {
    let client: PiClient
    private(set) var home: Home
    private(set) var loaded: Bool
    private(set) var error: String?
    private(set) var signedOut = false

    init(client: PiClient) {
        self.client = client
        let kept = Cache.read(Home.self, "home")
        home = kept ?? Home()
        loaded = kept != nil
    }

    var questions: [Question] { home.questions ?? [] }

    /// Whether anything waits for the person outside session `shown`.
    func waiting(except shown: String?) -> Bool { home.sessions.contains { $0.id != shown && $0.waits } }

    func session(_ id: String?) -> SessionRow? { home.sessions.first { $0.id == id } }
    func questions(in session: String) -> [Question] { questions.filter { $0.session == session } }

    /// Whose model is chosen: a session's, or the next one's started in a space (`nil`: in none).
    enum ModelTarget: Hashable {
        case session(String)
        case new(place: String?)
    }

    /// The models read so far, each with the one in use.
    private(set) var models: [ModelTarget: SessionModelList] = [:]
    /// Picked for a session not started yet; without one it starts on its space's default.
    private(set) var picked: [ModelTarget: ModelChoice] = [:]

    func loadModels(_ target: ModelTarget) async throws {
        var list = switch target {
        case .session(let id): try await client.models(for: id)
        case .new(let place): try await client.models(in: place)
        }
        if let choice = picked[target] { list.current = choice }
        models[target] = list
    }

    /// Shows the choice at once; a refusal puts the one before back.
    func choose(_ choice: ModelChoice, for target: ModelTarget) async throws {
        let before = models[target]?.current
        models[target]?.current = choice
        switch target {
        case .new: picked[target] = choice
        case .session(let id):
            do {
                try await client.setModel(choice, for: id)
            } catch {
                models[target]?.current = before
                throw error
            }
        }
    }

    /// A session started: the next one in that space starts on the default again.
    func started(in place: String?) {
        let target = ModelTarget.new(place: place)
        if picked.removeValue(forKey: target) != nil { models[target] = nil }
    }

    /// The sessions of a project; `nil`: those in none. A pinned one shows above instead.
    func sessions(in place: Place?) -> [SessionRow] { home.sessions.filter { $0.place?.id == place?.id && !$0.isPinned } }

    func follow() async {
        while !Task.isCancelled {
            await refresh()
            let working = home.sessions.contains { $0.state == .working }
            try? await Task.sleep(for: .seconds(working ? 3 : 10))
        }
    }

    func refresh() async {
        do {
            let home = try await client.home()
            if home != self.home {
                self.home = home
                Cache.write(home, "home")
            }
            error = nil
            loaded = true
            Notifier.saw(home)
        } catch PiError.signedOut {
            signedOut = true
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    /// Runs a change, then reads the lists again; a refusal shows where every list shows its error.
    func change(_ run: (PiClient) async throws -> Void) async {
        do {
            try await run(client)
            await refresh()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

nonisolated extension SessionRow {
    var waits: Bool { unread || state == .failed || state == .needsYou }

    /// What its row shows instead of its time.
    enum Mark: Hashable, Sendable { case failed, waiting, new, working }

    var mark: Mark? {
        switch state {
        case .failed: .failed
        case .needsYou: .waiting
        case .working: .working
        case .idle: unread ? .new : nil
        }
    }
}
