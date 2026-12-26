import Foundation

/// A sign-in on one Pi: its address and the token the device link gave.
nonisolated struct Account: Codable, Hashable, Sendable {
    let origin: URL
    let token: String
}

nonisolated struct Place: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
}

/// What a run does: the tools it uses now (none: it thinks), since when, and how many subagents work beside it.
nonisolated struct Work: Codable, Hashable, Sendable {
    let tools: [String]
    let since: Double
    var agents: Int?

    var words: String {
        guard let tool = tools.first else { return "Thinking" }
        let what = switch tool {
        case "bash": "Running a command"
        case "read": "Reading"
        case "edit", "write": "Editing files"
        default: "Using its tools"
        }
        return tools.count > 1 ? "\(what) and \(tools.count - 1) more" : what
    }

    var started: Date? { since > 0 ? Date(timeIntervalSince1970: since / 1000) : nil }
}

/// A question or another request waiting for the person.
nonisolated struct Question: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let session: String?
    let place: String
    let question: String
    let why: String
    let choices: [String]?
    let answerable: Bool
    let at: Double
}

/// A session's subagent; its id is its conversation's.
nonisolated struct Agent: Codable, Hashable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case working, failed, stopped, idle }
    let id: String
    let name: String
    let state: State
    let doing: Work?
    let touchedAt: Double
}

nonisolated struct SessionRow: Codable, Hashable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case idle, working, needsYou = "needs-you", failed }
    let id: String
    let name: String
    let place: Place?
    let touchedAt: Double
    let state: State
    let unread: Bool
    /// Missing in what an older version of the app or the plugin kept.
    var pinned: Bool?

    /// What it does now, while it works.
    var work: Work?

    var isPinned: Bool { pinned == true }
    var touched: Date { Date(timeIntervalSince1970: touchedAt / 1000) }
}

nonisolated struct ArchivedSession: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let parent: String
    let archivedAt: Double
}

/// The model a session's agent runs on, as Pi's own choice of one.
nonisolated struct ModelChoice: Codable, Hashable, Sendable {
    var provider: String
    var model: String
    var thinking: String
}

nonisolated struct SessionModelList: Codable, Sendable {
    struct Model: Codable, Hashable, Identifiable, Sendable {
        let id: String
        let name: String
        let reasoning: Bool
    }
    struct Provider: Codable, Identifiable, Sendable {
        let id: String
        let name: String
        let models: [Model]
    }
    var current: ModelChoice?
    let providers: [Provider]

    /// The model in use, as people name it.
    var chosen: Model? {
        guard let current else { return nil }
        return providers.first { $0.id == current.provider }?.models.first { $0.id == current.model }
    }
}

nonisolated struct Home: Codable, Equatable, Sendable {
    var places: [Place] = []
    var sessions: [SessionRow] = []
    var questions: [Question]?
    /// The session that hands work to the others, if the person made one.
    var chief: String?
}

nonisolated struct Step: Codable, Hashable, Sendable {
    let tool: String
    let detail: String
}

/// One thing on a session's screen, as the plugin's `Item`.
nonisolated struct Item: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case input, answer, steps }
    let kind: Kind
    let id: String
    var author: String?
    var mine: Bool?
    var text: String?
    var at: Double?
    var steps: [Step]?
    var files: [SentFile]?
}

/// A file on a machine of Pi's, attached to a message.
nonisolated struct SentFile: Codable, Hashable, Sendable {
    let machine: String
    let path: String
    let name: String
    /// Whether the agent was given what is in it; not known while it is sent.
    var opened: Bool?

    var isImage: Bool { ["png", "jpg", "jpeg", "gif", "webp"].contains((name as NSString).pathExtension.lowercased()) }
}

nonisolated struct Transcript: Codable, Equatable, Sendable {
    /// What this is a read of: the next read waits until one of them changes.
    struct Versions: Codable, Equatable, Sendable {
        let items: String
        let live: String
    }
    let id: String
    let name: String
    let versions: Versions
    var more: Bool
    /// `nil` on the wire: the ones the last read had.
    var items: [Item]?
    let working: Bool
    let writing: String
    let failure: String
}

/// An open step: its line in its document, and its words.
nonisolated struct OpenStep: Codable, Hashable, Sendable {
    let line: Int
    let text: String
}

/// A Markdown document in Pi; one with checkboxes is a goal.
nonisolated struct DocumentRow: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let workspace: String
    let session: String?
    let name: String
    let place: Place?
    let done: Int
    let total: Int
    let next: OpenStep?

    var isGoal: Bool { total > 0 }
}

nonisolated struct DocumentText: Codable, Equatable, Sendable {
    let markdown: String
    let writable: Bool
    let done: Int
    let total: Int
}

nonisolated enum PiError: LocalizedError, Equatable {
    case notALink, linkUsed, signedOut, noPlugin
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .notALink: "That isn’t a Pi sign-in link."
        case .linkUsed: "This link was used or has expired. Make a new one in Pi."
        case .signedOut: "This sign-in ended. Sign in again."
        case .noPlugin: "This Pi doesn’t have the iOS app plugin."
        case .refused(let why): why
        }
    }
}

/// The plugin's routes, asked as one person.
nonisolated struct PiClient: Sendable {
    let account: Account

    private static let linkPath = "/_pi-roam/sign-in/link/"

    /// Trades a device link's one-time token for a sign-in.
    static func redeem(link: String) async throws -> Account {
        guard let url = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.path == linkPath, let token = url.fragment, !token.isEmpty,
              let scheme = url.scheme, let host = url.host, scheme == "https" || scheme == "http",
              let origin = URL(string: "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")")
        else { throw PiError.notALink }
        var request = URLRequest(url: origin.appending(path: linkPath))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Roam (iPhone; CPU iPhone OS 26_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(["token": token])
        let (data, response) = try await URLSession.shared.data(for: request)
        struct SignedIn: Decodable { let token: String }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let signedIn = try? JSONDecoder().decode(SignedIn.self, from: data)
        else { throw PiError.linkUsed }
        return Account(origin: origin, token: signedIn.token)
    }

    func home() async throws -> Home { try await ask("GET", "home") }

    /// The session's screen; with `seen`, once something differs from it (or after a while, unchanged).
    func session(_ id: String, agent: String? = nil, seen: Transcript.Versions? = nil) async throws -> Transcript {
        var query = seen.map { [URLQueryItem(name: "items", value: $0.items), URLQueryItem(name: "live", value: $0.live)] }
        ?? []
        if let agent { query.append(URLQueryItem(name: "agent", value: agent)) }
        return try await ask("GET", "sessions/\(id)", query: query)
    }

    func agents(of id: String) async throws -> [Agent] {
        struct Agents: Decodable { let agents: [Agent] }
        let found: Agents = try await ask("GET", "sessions/\(id)/agents")
        return found.agents
    }

    func answer(_ question: Question, _ text: String) async throws {
        let _: Nothing = try await ask("POST", "questions/\(question.id)/answer", ["text": text])
    }

    func decline(_ question: Question) async throws {
        let _: Nothing = try await ask("POST", "questions/\(question.id)/decline", [String: String]())
    }

    /// Makes the chief, or lets the one there is into more spaces.
    func setChief(spaces: [String]) async throws {
        let _: Nothing = try await ask("POST", "chief", ["spaces": spaces])
    }

    func documents() async throws -> [DocumentRow] {
        struct Documents: Decodable { let documents: [DocumentRow] }
        let found: Documents = try await ask("GET", "documents")
        return found.documents
    }

    func document(_ id: String, in workspace: String) async throws -> DocumentText {
        try await ask("GET", "documents/\(workspace)/\(id)")
    }

    func setStep(_ step: OpenStep, done: Bool, document id: String, in workspace: String) async throws {
        struct Body: Encodable { let line: Int; let text: String; let done: Bool }
        let _: Nothing = try await ask("POST", "documents/\(workspace)/\(id)/step", Body(line: step.line, text: step.text, done: done))
    }

    func makeSpace(_ name: String) async throws {
        let _: Nothing = try await ask("POST", "spaces", ["name": name])
    }

    func rename(session id: String, to name: String) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/name", ["name": name])
    }

    func rename(space id: String, to name: String) async throws {
        let _: Nothing = try await ask("POST", "spaces/\(id)/name", ["name": name])
    }

    func pin(_ id: String, _ pinned: Bool) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/pin", ["pinned": pinned])
    }

    /// Moves a session to a space; `nil`: to none.
    func move(_ id: String, to place: String?) async throws {
        var body: [String: String] = [:]
        body["place"] = place
        let _: Nothing = try await ask("POST", "sessions/\(id)/move", body)
    }

    func models(for id: String) async throws -> SessionModelList { try await ask("GET", "sessions/\(id)/models") }

    /// The models a new session in a space may start on.
    func models(in place: String?) async throws -> SessionModelList {
        try await ask("GET", "models", query: place.map { [URLQueryItem(name: "place", value: $0)] } ?? [])
    }

    func setModel(_ choice: ModelChoice, for id: String) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/model", choice)
    }

    func archived() async throws -> [ArchivedSession] {
        struct Archived: Decodable { let sessions: [ArchivedSession] }
        let found: Archived = try await ask("GET", "archived")
        return found.sessions
    }

    func restore(_ session: ArchivedSession) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(session.id)/restore", ["parent": session.parent])
    }

    func archive(_ id: String) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/archive", [String: String]())
    }

    /// Starts a session; without `text` it waits for its first message, under `name`.
    func start(in place: String?, name: String? = nil, text: String?, requestId: String, model: ModelChoice? = nil) async throws -> String {
        struct Made: Decodable { let id: String }
        struct Body: Encodable { let place: String?; let name: String?; let text: String?; let requestId: String; let model: ModelChoice? }
        let made: Made = try await ask("POST", "sessions", Body(place: place, name: name, text: text, requestId: requestId, model: model))
        return made.id
    }

    /// `after`: once the run under way ended, not into it. `agent`: to that subagent.
    func send(
        _ text: String, files: [SentFile] = [], to id: String, agent: String? = nil, after: Bool = false, requestId: String
    ) async throws {
        struct Body: Encodable { let text: String; let files: [SentFile]; let requestId: String; let agent: String?; let after: Bool }
        let _: Nothing = try await ask("POST", "sessions/\(id)/messages", Body(text: text, files: files, requestId: requestId, agent: agent, after: after))
    }

    /// Lands a file where session `id`'s agent works, for the next message.
    func upload(_ data: Data, name: String, to id: String) async throws -> SentFile {
        struct Slot: Decodable { let url: String; let file: SentFile }
        let slot: Slot = try await ask("POST", "sessions/\(id)/files", ["name": name])
        guard let url = URL(string: slot.url, relativeTo: account.origin) else { throw PiError.refused("The file couldn’t be sent.") }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 60
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.upload(for: request, from: data)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PiError.refused("\(name) couldn’t be sent.") }
        return slot.file
    }

    /// A sent file's bytes, over Pi's own download route.
    func download(_ file: SentFile, from id: String) async throws -> Data {
        var url = account.origin.appending(path: "x/pi.files/download/\(id)/\(file.machine)")
        for part in file.path.split(separator: "/") { url.append(path: String(part)) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PiError.refused("The file is gone.") }
        return data
    }

    func stop(_ id: String, agent: String? = nil) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/stop", agent.map { ["agent": $0] } ?? [:])
    }

    func markRead(_ id: String, at: Double) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/read", ["at": Int(at)])
    }

    /// Ends this sign-in on the server; offline, it stays in Pi's list of sign-ins until ended there.
    func signOut() async {
        var request = URLRequest(url: account.origin.appending(path: "/_pi-roam/sign-out"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: request)
    }

    private struct Nothing: Decodable {}
    private struct Refusal: Decodable { let error: String }

    private func ask<Answer: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = []) async throws -> Answer {
        try await ask(method, path, Optional<String>.none, query: query)
    }

    private func ask<Answer: Decodable>(_ method: String, _ path: String, _ body: (some Encodable)?, query: [URLQueryItem] = []) async throws -> Answer {
        var url = account.origin.appending(path: "x/khosla.ios/\(path)")
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try JSONDecoder().decode(Answer.self, from: data)
        case 401: throw PiError.signedOut
        case 404: throw PiError.noPlugin
        case let status:
            let why = try? JSONDecoder().decode(Refusal.self, from: data).error
            throw PiError.refused(why ?? "Pi answered with an error (\(status)).")
        }
    }
}
