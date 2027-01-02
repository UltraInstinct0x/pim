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
    /// The session widget sources last read from the plugin (and written to the App Group catalog for the widgets).
    private(set) var sources: [WidgetSource] = []
    @ObservationIgnored private var lastSourcesAt = Date.distantPast
    @ObservationIgnored private var sourcesSessionKey: Set<String> = []

    /// Each session's composer, kept while the app runs so a draft is still there after leaving the chat and coming
    /// back; the words typed are also kept on disk for the next start.
    @ObservationIgnored private var drafts: [String: ComposerDraft] = [:]
    @ObservationIgnored private var savedDrafts: [String: SavedDraft]
    /// What one kept draft holds, and how many are kept: the words and the quote each up to this many characters,
    /// never a pile.
    nonisolated static let draftLength = 10_000
    private static let draftCount = 40

    /// What one session's kept draft holds: the words typed and the quote waiting above them.
    nonisolated struct SavedDraft: Codable, Equatable, Sendable {
        var text: String
        var quote: ComposerQuote?

        var isEmpty: Bool { text.isEmpty && quote == nil }
    }

    /// Sessions that are archived (not gone): their drafts stay, a deleted session's don't.
    @ObservationIgnored private var archivedIds: Set<String> = []
    @ObservationIgnored private var lookedArchived = false

    init(client: PiClient) {
        self.client = client
        let cache = Cache(account: client.account)
        self.cache = cache
        let kept = cache.read(Home.self, "home")
        home = kept ?? Home()
        documents = cache.read([DocumentRow].self, "documents") ?? []
        if let kept = cache.read([String: SavedDraft].self, "drafts") {
            savedDrafts = kept
        } else {
            // A draft written before quotes had a chip of their own: its words only.
            savedDrafts = (cache.read([String: String].self, "drafts") ?? [:]).mapValues { SavedDraft(text: $0, quote: nil) }
        }
        loaded = kept != nil
        // Widgets at once have what the app opens with, before the first read lands; a snapshot a background look
        // left is newer than the cache and stays.
        if let kept { WidgetStore.shared.seed(kept, account: client.account) }
        if let saved = cache.read(HomeLayout.self, "layout"), saved.valid { layout = saved }
    }

    /// The composer of a session (a subagent's its own); the draft stays while the app runs.
    func draft(for session: String) -> ComposerDraft {
        if let draft = drafts[session] { return draft }
        let draft = ComposerDraft()
        if let kept = savedDrafts[session] {
            draft.text = String(kept.text.prefix(Self.draftLength))
            if let quote = kept.quote {
                let text = QuoteText.fitted(quote.text, limit: Self.draftLength)
                draft.quote = text.isEmpty ? nil : ComposerQuote(text: text, source: quote.source)
            }
        }
        drafts[session] = draft
        return draft
    }

    /// Keeps what is written in the session composers for the next start: the words only, capped, and only for
    /// sessions that still exist (in Home or Archived). Written for reading only while the device is unlocked.
    func saveDrafts() {
        var all = savedDrafts
        for (key, draft) in drafts {
            let text = String(draft.text.prefix(Self.draftLength))
            let quote = draft.quote.flatMap { quote -> ComposerQuote? in
                let kept = QuoteText.fitted(quote.text, limit: Self.draftLength)
                return kept.isEmpty ? nil : ComposerQuote(text: kept, source: quote.source)
            }
            let kept = SavedDraft(text: text, quote: quote)
            all[key] = kept.isEmpty ? nil : kept
        }
        if lookedArchived {
            let live = Set(home.sessions.map(\.id)).union(archivedIds)
            all = all.filter { live.contains($0.key.sessionPart) }
        }
        if all.count > Self.draftCount {
            // What Home lists first stays; the rest goes in order.
            let rank = Dictionary(home.sessions.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            let ordered = all.keys.sorted { a, b in
                let ra = rank[a.sessionPart] ?? Int.max
                let rb = rank[b.sessionPart] ?? Int.max
                return ra == rb ? a < b : ra < rb
            }
            all = Dictionary(uniqueKeysWithValues: ordered.prefix(Self.draftCount).map { ($0, all[$0]!) })
        }
        guard all != savedDrafts else { return }
        savedDrafts = all
        cache.write(all, "drafts", guarded: true)
    }

    /// The archived sessions, remembered so a draft for one is kept and a draft of a deleted session is dropped.
    func archivedSessions() async throws -> [ArchivedSession] {
        let found = try await client.archived()
        archivedIds = Set(found.map(\.id))
        lookedArchived = true
        saveDrafts()
        return found
    }

    var questions: [Question] { home.questions ?? [] }
    var chief: SessionRow? { home.chief.flatMap { id in home.sessions.first { $0.id == id } } }
    /// The badge: what stands still until the person does something.
    var needed: Int { home.needed }

    func session(_ id: String?) -> SessionRow? { home.sessions.first { $0.id == id } }
    func questions(in session: String) -> [Question] { questions.filter { $0.session == session } }

    /// Quotes a message into the session's composer: it waits there as a reference chip above the field (as Pi Roam's
    /// composer does with a quote) and is sent as a blockquote ahead of the reply. The quote is cut short when needed
    /// to keep the draft within the length the app keeps on disk. A second quote replaces the chip's words.
    func quote(_ markdown: String, source: String? = nil, for session: String) {
        let kept = QuoteText.fitted(markdown, limit: Self.draftLength)
        guard !kept.isEmpty, !session.isEmpty else { return }
        let draft = draft(for: session)
        draft.quote = ComposerQuote(text: kept, source: source)
        draft.quoteRequests += 1
    }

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
        archivedIds = []
        lookedArchived = false
        cache.clear()
        WidgetStore.shared.forget(client.account)
        SessionWidgetStore.shared.forget(host: client.account.id)
        WidgetSnapshotRenderer.shared.cancel(host: client.account.id)
        WidgetSnapshotStore.shared.forget(host: client.account.id)
        sources = []
        lastSourcesAt = .distantPast
        sourcesSessionKey = []
        Pictures.kept.removeAllObjects()
        Task { await ChatImageStore.shared.clear() }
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

    /// Reads the plugin's source catalog and leaves it for the widgets: at most every 30 seconds while the app
    /// follows, or now when forced (foreground, or the home session list changed). The last snapshot stays on error.
    func refreshSources(force: Bool = false) async {
        guard !signedOut, !Task.isCancelled else { return }
        let key = Set(home.sessions.map(\.id))
        let now = Date.now
        guard force || now.timeIntervalSince(lastSourcesAt) >= 30 || key != sourcesSessionKey else { return }
        lastSourcesAt = now
        sourcesSessionKey = key
        do {
            let next = try await client.sources()
            guard !signedOut, !Task.isCancelled else { return }
            sources = next
            SessionWidgetStore.shared.replaceSources(host: client.account.id, with: next)
            // Snapshots follow the catalog: stale ones go, and the renderer (foreground only) captures what changed.
            WidgetSnapshotStore.shared.keep(host: client.account.id, sources: next)
            WidgetSnapshotRenderer.shared.update(sources: next, client: client)
        } catch PiError.signedOut {
            signedOut = true
        } catch {
            // Offline, or an older plugin without the source routes: keep the catalog the widgets already have.
        }
    }

    /// Refreshes one session's sources (a session opening) and merges them into the host catalog.
    func refreshSources(in session: String) async {
        guard !signedOut, !Task.isCancelled else { return }
        do {
            let found = try await client.sources(session: session)
            guard !signedOut, !Task.isCancelled else { return }
            // Keep the other sessions from the app's list, or from the catalog the widgets already have when the app
            // has not read its full catalog yet this launch.
            let existing = sources.isEmpty ? SessionWidgetStore.shared.sources(host: client.account.id) : sources
            let merged = existing.filter { $0.session != session } + found
            sources = merged
            SessionWidgetStore.shared.replaceSources(host: client.account.id, with: merged)
            WidgetSnapshotStore.shared.keep(host: client.account.id, sources: merged)
            WidgetSnapshotRenderer.shared.update(sources: merged, client: client)
        } catch PiError.signedOut {
            signedOut = true
        } catch {
            // Keep the last snapshot; the catalog read on the next following pass fills it.
        }
    }

    func refresh() async {
        do {
            async let nextHome = client.home()
            async let nextDocuments = client.documents()
            let (home, documents) = try await (nextHome, nextDocuments)
            guard !signedOut, !Task.isCancelled else { return }
            let sessionsChanged = Set(home.sessions.map(\.id)) != Set(self.home.sessions.map(\.id))
            if home != self.home {
                self.home = home
                cache.write(home, "home")
                // The one write widgets see while the app is on screen.
                WidgetStore.shared.save(home, account: client.account)
            }
            if documents != self.documents {
                self.documents = documents
                cache.write(documents, "documents")
            }
            if !lookedArchived || sessionsChanged, let archived = try? await client.archived() {
                lookedArchived = true
                archivedIds = Set(archived.map(\.id))
            }
            saveDrafts()
            error = nil
            loaded = true
            Notifier.saw(home, account: client.account)
            await refreshSources()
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

nonisolated extension String {
    /// A draft's key without its subagent: `session` or `session/agent` names the session either way.
    var sessionPart: String {
        String(split(separator: "/").first ?? "")
    }
}
