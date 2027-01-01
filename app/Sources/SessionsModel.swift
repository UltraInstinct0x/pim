import Observation
import SwiftUI

/// The sessions, spaces and documents every list shows, read again while the app is on screen.
@Observable
final class SessionsModel {
    let client: PiClient
    let cache: Cache
    var id: String { client.account.id }
    var label: String { client.account.label }
    private(set) var layout = HomeLayout.standard
    private(set) var home: Home
    private(set) var documents: [DocumentRow]
    private(set) var loaded: Bool
    private(set) var error: String?
    private(set) var signedOut = false

    /// Each session's composer, kept while the app runs so a draft is still there after leaving the chat and coming
    /// back; the words typed are also kept on disk for the next start.
    @ObservationIgnored private var drafts: [String: ComposerDraft] = [:]
    @ObservationIgnored private var savedDrafts: [String: String]

    init(client: PiClient) {
        self.client = client
        let cache = Cache(account: client.account)
        self.cache = cache
        let kept = cache.read(Home.self, "home")
        home = kept ?? Home()
        documents = cache.read([DocumentRow].self, "documents") ?? []
        savedDrafts = cache.read([String: String].self, "drafts") ?? [:]
        loaded = kept != nil
        if let saved = cache.read(HomeLayout.self, "layout"), saved.valid { layout = saved }
    }

    /// The composer of a session (a subagent's its own); the draft stays while the app runs.
    func draft(for session: String) -> ComposerDraft {
        if let draft = drafts[session] { return draft }
        let draft = ComposerDraft()
        draft.text = savedDrafts[session] ?? ""
        drafts[session] = draft
        return draft
    }

    /// Keeps what is written in the session composers for the next start.
    func saveDrafts() {
        let texts = drafts.reduce(into: [String: String]()) { into, each in
            if !each.value.text.isEmpty { into[each.key] = each.value.text }
        }
        guard texts != savedDrafts else { return }
        savedDrafts = texts
        cache.write(texts, "drafts")
    }

    var questions: [Question] { home.questions ?? [] }
    var chief: SessionRow? { home.chief.flatMap { id in home.sessions.first { $0.id == id } } }
    /// The badge: what stands still until the person does something.
    var needed: Int { questions.count + home.sessions.count { $0.state == .failed } }

    func session(_ id: String?) -> SessionRow? { home.sessions.first { $0.id == id } }
    func questions(in session: String) -> [Question] { questions.filter { $0.session == session } }

    /// Goals with steps left first, each group as Pi lists them: the newest worked on first.
    var goals: [DocumentRow] {
        let goals = documents.filter(\.isGoal)
        return goals.filter { $0.next != nil } + goals.filter { $0.next == nil }
    }

    /// Whose model is chosen: a session's, or the next one's started in a space (`nil`: in none).
    enum ModelTarget: Hashable {
        case session(String)
        case new(place: String?)
    }

    private(set) var machines: [Machine] = []
    /// The kinds of machine the person may add to this Pi.
    private(set) var machineKinds: [String] = []

    func loadMachines() async throws {
        let found = try await client.machines()
        (machines, machineKinds) = (found.machines, found.adds)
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

    /// The sessions of a space; `nil`: those in none. The chief is neither: it has a place of its own on Home.
    func sessions(in place: Place?) -> [SessionRow] {
        home.sessions.filter { $0.place?.id == place?.id && $0.id != home.chief }
    }

    func disconnect() {
        signedOut = true
        drafts = [:]
        savedDrafts = [:]
        cache.clear()
    }

    func refreshLayout() async {
        do {
            let next = try await client.layout()
            guard !signedOut, !Task.isCancelled, next.valid, next != layout else { return }
            layout = next
            cache.write(next, "layout")
        } catch PiError.noPlugin {
            // Older plugins have Home but no UI route.
            if !signedOut, !Task.isCancelled, layout != .standard {
                layout = .standard
                cache.write(layout, "layout")
            }
        } catch {
            // Offline or incompatible: keep the last known good layout.
        }
    }

    func follow() async {
        while !Task.isCancelled && !signedOut {
            await refresh()
            let working = home.sessions.contains { $0.state == .working }
            try? await Task.sleep(for: .seconds(working ? 3 : 10))
        }
    }

    func refresh() async {
        do {
            async let nextHome = client.home()
            async let nextDocuments = client.documents()
            let (home, documents) = try await (nextHome, nextDocuments)
            guard !signedOut, !Task.isCancelled else { return }
            if home != self.home {
                self.home = home
                cache.write(home, "home")
            }
            if documents != self.documents {
                self.documents = documents
                cache.write(documents, "documents")
            }
            error = nil
            loaded = true
            Notifier.saw(home, account: client.account)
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

    /// What it needs from the person, in the order lists show it.
    enum Group: String, CaseIterable, Identifiable {
        case needsYou = "Needs you", working = "Working", new = "New answers", earlier = "Earlier"
        var id: Self { self }
    }

    var group: Group {
        switch state {
        case .needsYou, .failed: .needsYou
        case .working: .working
        case .idle: unread ? .new : .earlier
        }
    }
}
