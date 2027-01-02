import Foundation

/// A sign-in on one Pi: its address and the token the device link gave.
nonisolated struct Account: Codable, Hashable, Sendable, Identifiable {
    let origin: URL
    let token: String
    private let signIn: UUID?

    init(origin: URL, token: String) {
        self.origin = origin
        self.token = token
        signIn = UUID()
    }

    // The original single account has no UUID. Keep its identity across launches.
    var id: String { signIn?.uuidString ?? "legacy" }
    var label: String { origin.absoluteString }

    static func decode(_ data: Data) throws -> [Account] {
        let decoder = JSONDecoder()
        if let old = try? decoder.decode(Account.self, from: data) { return [old] }
        return try decoder.decode([Account].self, from: data)
    }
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

/// A typed form another plugin's request asks for (see the plugin's `forms.ts`): howaboua.ask's prompts, a bot's
/// question, a routine or bot suggestion to confirm, or a Discord post to edit before it goes out.
nonisolated struct WaitingForm: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case ask, text, confirm, edit }

    struct Choice: Codable, Hashable, Sendable {
        let label: String
        let description: String?
    }

    struct Prompt: Codable, Hashable, Sendable {
        let title: String
        let body: String?
        let multiple: Bool
        let choices: [Choice]
    }

    struct Detail: Codable, Hashable, Sendable {
        let label: String?
        let text: String
        let code: Bool?
        var isCode: Bool { code == true }
    }

    let kind: Kind
    let canAnswer: Bool
    let submit: String
    let decline: String
    var handoff: Bool?
    var allowOther: Bool?
    var prompts: [Prompt]?
    var details: [Detail]?
    var text: String?
    var placeholder: String?

    var isHandoff: Bool { handoff == true }
    var allowsOther: Bool { allowOther == true }
    var shownPrompts: [Prompt] { prompts ?? [] }
    var shownDetails: [Detail] { details ?? [] }
}

/// What the app sends back for a form it drew, mapped by the plugin to the request type's own answer.
nonisolated enum FormAnswer: Equatable, Sendable {
    struct Response: Codable, Equatable, Sendable {
        var selections: [String]
        var other: String? = nil
        var comment: String? = nil
    }

    case ask([Response])
    case text(String)
    case confirm
    case edit(String)
}

extension FormAnswer: Encodable {
    private enum CodingKeys: String, CodingKey { case kind, responses, text }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .ask(let responses):
            try box.encode("ask", forKey: .kind)
            try box.encode(responses, forKey: .responses)
        case .text(let text):
            try box.encode("text", forKey: .kind)
            try box.encode(text, forKey: .text)
        case .confirm:
            try box.encode("confirm", forKey: .kind)
        case .edit(let text):
            try box.encode("edit", forKey: .kind)
            try box.encode(text, forKey: .text)
        }
    }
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
    /// Another plugin's request as a typed form; missing for a built-in question or one only Pi Roam can draw.
    var form: WaitingForm? = nil
}

/// A session's subagent; its id is its conversation's.
nonisolated struct Agent: Codable, Hashable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case working, failed, stopped, idle }
    let id: String
    let name: String
    let state: State
    let doing: Work?
    let touchedAt: Double

    /// Finished: stopped, failed, or idle after it did something. A working one (or one just started, with no activity
    /// reported yet) is not: that is what Archive all takes, as Pi Roam's page takes its done ones.
    var isFinished: Bool {
        switch state {
        case .working: false
        case .failed, .stopped: true
        case .idle: touchedAt > 0
        }
    }
}

/// What a session's agent list holds: its subagents not archived, the archived ones, and whether the person may
/// archive them. An older plugin sends neither `archived` nor `canArchive`: no archive actions are offered then.
nonisolated struct AgentList: Codable, Hashable, Sendable {
    var agents: [Agent] = []
    var archived: [Agent]? = nil
    var canArchive: Bool? = nil

    /// The archived subagents, none from an older plugin.
    var archivedAgents: [Agent] { archived ?? [] }
    /// Whether Archive and Restore are offered: the person's role in the session allows the archive, and the plugin
    /// has the routes.
    var canArchiveAgents: Bool { canArchive == true }
    /// The ones Archive all would archive: finished and not archived yet.
    var finished: [Agent] { agents.filter(\.isFinished) }
}

/// One of a session's subagent threads as the Threads sheet lists it: its conversation, its run's state and what
/// the plugin adds for the sheet (a fork, its own model, why it failed). An older plugin sends none of those last
/// three; the sheet hides what they would show.
nonisolated struct AgentThread: Codable, Hashable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case working, failed, stopped, idle }
    /// The sheet's groups, in the order Pi Roam's page shows them: what needs the reader first.
    enum Group: String, Sendable { case failed, running, done }

    let conversation: String
    let name: String
    let state: State
    let doing: Work?
    let touchedAt: Double
    var forked: Bool? = nil
    var model: ModelChoice? = nil
    var failedReason: String? = nil

    var id: String { conversation }

    /// Idle before its worker first reported it: still starting, counted among the running ones as Pi Roam's page does.
    var isStarting: Bool { state == .idle && touchedAt == 0 }
    /// Running or starting: what the capsule counts as working.
    var isWorking: Bool { state == .working || isStarting }
    /// Finished: failed, stopped, or idle after it did something. Never a working one nor one still starting.
    var isFinished: Bool {
        switch state {
        case .working: false
        case .failed, .stopped: true
        case .idle: touchedAt > 0
        }
    }

    var group: Group {
        switch state {
        case .failed: .failed
        case .working: .running
        case .stopped: .done
        case .idle: touchedAt == 0 ? .running : .done
        }
    }

    /// Its model's id where it differs from the main conversation's, else nil (the common model is not repeated).
    func modelLabel(main: ModelChoice?) -> String? {
        guard let model else { return nil }
        if let main, main.provider == model.provider, main.model == model.model { return nil }
        return model.model
    }

}

nonisolated extension AgentThread {
    /// The thread an older plugin's agent list row describes: no fork, model or failed reason.
    init(agent: Agent) {
        self.init(
            conversation: agent.id,
            name: agent.name,
            state: State(rawValue: agent.state.rawValue) ?? .idle,
            doing: agent.doing,
            touchedAt: agent.touchedAt,
            forked: nil,
            model: nil,
            failedReason: nil
        )
    }
}

/// A session's threads for the Threads sheet: its main conversation with the model it runs on, the subagent
/// threads not archived, the archived ones, and whether the person may archive them. An older plugin's agent list
/// fills the same shape without the extra fields (`init(legacy:)`).
nonisolated struct ThreadList: Codable, Hashable, Sendable {
    var main: String? = nil
    var mainModel: ModelChoice? = nil
    var threads: [AgentThread] = []
    var archived: [AgentThread]? = nil
    var canArchive: Bool? = nil

    /// The archived threads, none from an older plugin.
    var archivedThreads: [AgentThread] { archived ?? [] }
    /// Whether Archive and Restore are offered: the person's role in the session allows the archive, and the plugin
    /// has the routes.
    var canArchiveThreads: Bool { canArchive == true }
    /// The ones Archive all would archive: finished and not archived yet.
    var finished: [AgentThread] { threads.filter(\.isFinished) }
    var working: [AgentThread] { threads.filter(\.isWorking) }
    var failed: [AgentThread] { threads.filter { $0.state == .failed } }

    /// "3 threads · 1 working · 1 failed": the capsule's words; parts with nothing to count are left out.
    var summary: String {
        var parts = ["\(threads.count) thread\(threads.count == 1 ? "" : "s")"]
        let workingCount = working.count
        let failedCount = failed.count
        if workingCount > 0 { parts.append("\(workingCount) working") }
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        return parts.joined(separator: " · ")
    }
}

nonisolated extension ThreadList {
    /// What an older plugin's `/agents` answer holds, in the sheet's shape: no main model, fork, model or failed
    /// reason, and no archive actions when it has no archive flag.
    init(legacy: AgentList) {
        self.init()
        threads = legacy.agents.map(AgentThread.init(agent:))
        archived = legacy.archived.map { $0.map(AgentThread.init(agent:)) }
        canArchive = legacy.canArchive
    }
}

/// Somebody else writing in the session's chat who is not one of its subagent threads: another session's agent (a
/// chief, a bot) or a conversation that is no thread the session lists. Built from the loaded transcript alone.
nonisolated struct OtherAgent: Identifiable, Hashable, Sendable {
    enum Target: Hashable, Sendable {
        case session(id: String)
        case conversation(session: String, conversation: String)
    }
    let id: String
    let name: String
    let preview: String
    let at: Double
    let target: Target
}

nonisolated enum OtherAgents {
    /// The other senders in `items` (oldest first), newest first: each other session's agent once, and each
    /// conversation not among `threads` (active or archived) once, with its latest message as its preview.
    static func derive(items: [Item], session: String, threads: [AgentThread]) -> [OtherAgent] {
        let known = Set(threads.map(\.conversation))
        var found: [String: (agent: OtherAgent, order: Int)] = [:]
        for (index, item) in items.enumerated() {
            guard item.kind == .input, item.mine != true, !item.isPluginThing else { continue }
            let target: OtherAgent.Target
            let key: String
            switch item.authorKind {
            case .agent:
                guard let from = item.session, !from.isEmpty, from != session else { continue }
                key = "session:\(from)"
                target = .session(id: from)
            case .conversation, .subagent:
                guard let conversation = item.conversation, !conversation.isEmpty, !known.contains(conversation) else { continue }
                key = "conversation:\(conversation)"
                target = .conversation(session: session, conversation: conversation)
            case .person, .plugin, nil:
                continue
            }
            found[key] = (
                OtherAgent(
                    id: key,
                    name: item.senderName,
                    preview: ThreadPreview.text(item.text ?? ""),
                    at: item.at ?? 0,
                    target: target
                ),
                index
            )
        }
        return found.values.sorted { a, b in
            if a.agent.at != b.agent.at { return a.agent.at > b.agent.at }
            return a.order > b.order
        }.map { $0.agent }
    }
}

/// What a thread row shows of the thread's latest report or message in the session's chat: stored words as one
/// plain line, Markdown markers stripped and cut at 120 characters, drawn as plain text, never Markdown or HTML.
nonisolated enum ThreadPreview {
    static let limit = 120

    static func text(_ raw: String) -> String {
        var kept: [String] = []
        for line in raw.split(whereSeparator: \.isNewline) {
            var text = String(line).trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") || text.hasPrefix("~~~") { continue }
            // Strip a line's heading, list or quote markers, however many nest.
            while true {
                let next = text.replacingOccurrences(
                    of: #"^(?:#{1,6}\s+|[-*+]\s+|\d+[.)]\s+|>\s*)"#,
                    with: "",
                    options: .regularExpression
                )
                if next == text { break }
                text = next.trimmingCharacters(in: .whitespaces)
            }
            if !text.isEmpty { kept.append(text) }
        }
        let joined = kept.joined(separator: " ")
        let spaced = joined.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard spaced.count > limit else { return spaced }
        return String(spaced.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The thread's latest report or message in the loaded chat (`authorKind` subagent or conversation).
    static func lastItem(for conversation: String, in items: [Item]) -> Item? {
        items.last { item in
            item.kind == .input && item.mine != true && !item.isPluginThing
                && item.conversation == conversation
                && (item.authorKind == .subagent || item.authorKind == .conversation)
        }
    }
}

/// Time as a thread row writes it: how long a run has been going ("0:42", "1:05:12").
nonisolated enum ThreadCopy {
    static func elapsed(since: Double, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince1970 - since / 1000))
        let minutes = seconds / 60
        let rest = seconds % 60
        if minutes >= 60 {
            let hours = minutes / 60
            return "\(hours):\(String(format: "%02d", minutes % 60)):\(String(format: "%02d", rest))"
        }
        return "\(minutes):\(String(format: "%02d", rest))"
    }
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

/// A bot a Pi knows, as the jobs list names it: its session and name.
nonisolated struct BotSummary: Codable, Hashable, Identifiable, Sendable {
    let session: String
    let name: String
    var id: String { session }
}

/// A job a bot took on, as the bots plugin lists it: its state, what it says and when it last moved. Jobs in the
/// plugin's own states: working, sleeping until a time, waiting for a person, or ended (done or failed).
nonisolated struct BotJob: Codable, Hashable, Identifiable, Sendable {
    enum State: String, Codable, CaseIterable, Sendable {
        case working, sleeping, waiting, done, failed

        var word: String {
            switch self {
            case .working: "Working"
            case .sleeping: "Sleeping"
            case .waiting: "Waiting"
            case .done: "Done"
            case .failed: "Failed"
            }
        }

        var isEnded: Bool { self == .done || self == .failed }
    }

    /// How the list groups them: what waits on the person first, then what works, what sleeps and what ended.
    enum Group: String, CaseIterable, Identifiable, Sendable {
        case waiting, working, sleeping, ended
        var id: Self { self }
        var title: String {
            switch self {
            case .waiting: "Waiting"
            case .working: "Working"
            case .sleeping: "Sleeping"
            case .ended: "Ended"
            }
        }
    }

    let id: String
    let bot: String
    /// Missing when the plugin sent no name for it; the list falls back to the bot's entry.
    var botName: String?
    let title: String
    let state: State
    var note: String?
    /// The result, the reason, the question or what it sleeps for.
    var says: String?
    var until: Double?
    /// The chat it was taken on in, when that isn't its bot's own.
    var from: String?
    /// The Inbox request waiting for the answer, when one is.
    var request: String?
    /// Its own idea, taken on while people were away.
    var own: Bool?
    /// Its own idea, while people use the project, so it does not go on yet.
    var paused: Bool?
    var made: Double?
    let updatedAt: Double

    var isPaused: Bool { paused == true }

    var group: Group {
        switch state {
        case .waiting: .waiting
        case .working: .working
        case .sleeping: .sleeping
        case .done, .failed: .ended
        }
    }

    /// The question a waiting job asks, when it has the words for it.
    var waitingQuestion: String? {
        guard state == .waiting, let says, !says.isEmpty else { return nil }
        return says
    }

    var updated: Date { Date(timeIntervalSince1970: updatedAt / 1000) }

    /// Whether it is this session's: its bot is the session, or it was taken on in the session's chat.
    func belongs(to session: String) -> Bool { bot == session || from == session }
}

/// One group of jobs as the list draws them.
nonisolated struct BotJobSection: Identifiable, Equatable, Sendable {
    let group: BotJob.Group
    let jobs: [BotJob]
    var id: BotJob.Group { group }
}

/// What `GET bots/jobs` answers: the bots' jobs, the bots they belong to, and whether the bots plugin answered.
nonisolated struct BotJobs: Codable, Equatable, Sendable {
    /// False when the bots plugin is not installed or not running on the Pi.
    var available = true
    var bots: [BotSummary] = []
    var free: [String] = []
    var jobs: [BotJob] = []

    private enum CodingKeys: String, CodingKey { case available, bots, free, jobs }

    init() {}

    /// Decodes each list and job on its own: one broken job is left out, never the whole page.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        available = try fields.decodeIfPresent(Bool.self, forKey: .available) ?? true
        bots = (try? fields.decodeIfPresent([Lenient<BotSummary>].self, forKey: .bots))?.compactMap(\.value) ?? []
        free = (try? fields.decodeIfPresent([String].self, forKey: .free)) ?? []
        jobs = (try? fields.decodeIfPresent([Lenient<BotJob>].self, forKey: .jobs))?.compactMap(\.value) ?? []
    }

    func botName(_ session: String) -> String {
        bots.first { $0.session == session }?.name ?? "Bot"
    }

    /// A job's bot name: the one it carried when non-empty, else the list's entry for its bot.
    func botName(of job: BotJob) -> String {
        if let name = job.botName, !name.isEmpty { return name }
        return botName(job.bot)
    }

    /// Jobs in the plugin's groups (waiting, working, sleeping, ended), newest updated first inside each, empty groups
    /// left out; with `session`, only its bot's jobs and those it took on in its chat.
    func sections(only session: String? = nil) -> [BotJobSection] {
        let shown = session.map { id in jobs.filter { $0.belongs(to: id) } } ?? jobs
        return BotJob.Group.allCases.compactMap { group in
            let found = shown.filter { $0.group == group }.sorted { $0.updatedAt > $1.updatedAt }
            return found.isEmpty ? nil : BotJobSection(group: group, jobs: found)
        }
    }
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

    /// The maker of the model in use, where the list has it.
    var provider: Provider? {
        guard let current else { return nil }
        return providers.first { $0.id == current.provider }
    }

    /// A short word for how hard the model in use thinks; `nil` when it does not think.
    var thinkingHint: String? {
        guard let current, chosen?.reasoning == true, !current.thinking.isEmpty, current.thinking != "off" else { return nil }
        return switch current.thinking {
        case "minimal": "min"
        case "medium": "med"
        case "xhigh": "x-high"
        default: current.thinking
        }
    }
}

nonisolated struct Home: Codable, Equatable, Sendable {
    var places: [Place] = []
    var sessions: [SessionRow] = []
    var questions: [Question]?
    /// The session that hands work to the others, if the person made one.
    var chief: String?
}

/// One picture of a transcript item, answer, step detail or generated row, as the plugin's `TranscriptImage`.
/// References only: the bytes come from the plugin's image route (entry parts) or Pi's files route (generated files).
nonisolated struct TranscriptImage: Codable, Hashable, Identifiable, Sendable {
    enum Source: Hashable, Sendable {
        case entry(entry: Int, message: Int, part: Int)
        case file(machine: String, path: String)
    }

    let id: String
    let mime: String
    var width: Int?
    var height: Int?
    var name: String?
    var alt: String?
    var source: Source

    private enum CodingKeys: String, CodingKey { case id, mime, width, height, name, alt, source }

    private struct RawSource: Codable {
        var kind: String
        var entry: Int?
        var message: Int?
        var part: Int?
        var machine: String?
        var path: String?

        init(kind: String, entry: Int? = nil, message: Int? = nil, part: Int? = nil, machine: String? = nil, path: String? = nil) {
            self.kind = kind
            self.entry = entry
            self.message = message
            self.part = part
            self.machine = machine
            self.path = path
        }
    }

    init(id: String, mime: String, width: Int? = nil, height: Int? = nil, name: String? = nil, alt: String? = nil, source: Source) {
        self.id = id
        self.mime = mime
        self.width = width
        self.height = height
        self.name = name
        self.alt = alt
        self.source = source
    }

    /// Decodes one picture, refusing a source or id this app doesn't know; a malformed picture is dropped by `Lenient`
    /// on its own, never taking the item around it off the screen.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let id = try fields.decode(String.self, forKey: .id)
        let mime = try fields.decode(String.self, forKey: .mime)
        guard !id.isEmpty, id.count <= 100, !mime.isEmpty, mime.count <= 100 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad picture id or type"))
        }
        self.id = id
        self.mime = mime
        if let value = try? fields.decode(Int.self, forKey: .width), value > 0, value <= 100_000 { width = value }
        if let value = try? fields.decode(Int.self, forKey: .height), value > 0, value <= 100_000 { height = value }
        name = try? fields.decodeIfPresent(String.self, forKey: .name)
        alt = try? fields.decodeIfPresent(String.self, forKey: .alt)
        let raw = try fields.decode(RawSource.self, forKey: .source)
        switch raw.kind {
        case "entry":
            guard let entry = raw.entry, entry >= 1, let message = raw.message, message >= 0,
                  let part = raw.part, part >= 0 else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad entry picture ref"))
            }
            source = .entry(entry: entry, message: message, part: part)
        case "file":
            guard let machine = raw.machine, !machine.isEmpty, let path = raw.path, !path.isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad file picture ref"))
            }
            source = .file(machine: machine, path: path)
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown picture source"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(mime, forKey: .mime)
        try fields.encodeIfPresent(width, forKey: .width)
        try fields.encodeIfPresent(height, forKey: .height)
        try fields.encodeIfPresent(name, forKey: .name)
        try fields.encodeIfPresent(alt, forKey: .alt)
        switch source {
        case let .entry(entry, message, part):
            try fields.encode(RawSource(kind: "entry", entry: entry, message: message, part: part, machine: nil, path: nil), forKey: .source)
        case let .file(machine, path):
            try fields.encode(RawSource(kind: "file", entry: nil, message: nil, part: nil, machine: machine, path: path), forKey: .source)
        }
    }
}

/// One tool call, in words. What only newer plugins say is optional.
nonisolated struct Step: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case command, search, read, edit, write, script, web, other }
    enum State: String, Codable, Sendable { case running, done, failed }
    let tool: String
    let detail: String
    var id: String?
    var entry: Int?
    var kind: Kind?
    var verb: String?
    var object: String?
    var state: State?
    var added: Int?
    var removed: Int?
    /// How many ordinary pictures its result carries (shown in the step's detail).
    var imageCount: Int?

    var sort: Kind { kind ?? .other }
}

nonisolated struct StepDetail: Decodable, Sendable {
    let input: String
    let output: String
    let diff: String
    let failed: Bool
    let cut: Bool
    /// Ordinary tool pictures of this call's result (never generated files, which the steps item features).
    let images: [TranscriptImage]?

    private enum CodingKeys: String, CodingKey { case input, output, diff, failed, cut, images }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        input = try fields.decode(String.self, forKey: .input)
        output = try fields.decode(String.self, forKey: .output)
        diff = try fields.decode(String.self, forKey: .diff)
        failed = try fields.decode(Bool.self, forKey: .failed)
        cut = try fields.decode(Bool.self, forKey: .cut)
        let decoded = (try? fields.decodeIfPresent([Lenient<TranscriptImage>].self, forKey: .images))?.compactMap(\.value)
        images = decoded.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// A machine agents may work on.
nonisolated struct Machine: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let usable: Bool
    let ready: Bool
}

nonisolated struct ServerAddress: Encodable, Sendable {
    let host: String
    let user: String
    let port: Int?
}

nonisolated struct HostKeys: Decodable, Sendable {
    let keys: [String]
    let fingerprints: [String]
}

nonisolated struct Location: Codable, Sendable {
    let machine: String
    let folder: String
}

/// One thing on a session's screen, as the plugin's `Item`.
nonisolated struct Item: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case input, answer, steps, widget, notice }
    let kind: Kind
    let id: String
    var author: String?
    var mine: Bool?
    /// Who sent an input: the person, another session's agent, a subagent's report, a sibling conversation's message, or
    /// a plugin's code. Anyone but the person: the chat draws their message on the left, under a sender line.
    var authorKind: AuthorKind?
    /// A subagent's report or a sibling conversation's message: the conversation whose transcript it is.
    var conversation: String?
    /// Another session's agent: the session it wrote from.
    var session: String?
    /// How the run a subagent's report ends in.
    var outcome: Outcome?
    /// Said by the bots plugin: kept out of the chat; the plugin has a screen of its own for it.
    var plugin: Bool?
    var text: String?
    var at: Double?
    var steps: [Step]?
    var files: [SentFile]?
    /// Pictures in an answer or input's own content, drawn below its words.
    var images: [TranscriptImage]?
    /// Generated pictures a steps item features below its summary, even while the steps are folded.
    var featuredImages: [TranscriptImage]?
    /// A widget's send (`.widget`): the widget it came from, its name then, the version its frame showed, and the value.
    var widget: String?
    var name: String?
    var version: Int?
    var json: String?
    /// A notice (`.notice`): what its icon stands for, a small heading, what it holds unfolded, and its tone.
    var icon: String?
    var title: String?
    var detail: String?
    var tone: String?

    /// Said by the bots plugin. The app leaves it out of the chat.
    var isPluginThing: Bool { kind == .input && plugin == true }
}

nonisolated extension Item {
    /// Who sent an input, as the plugin learned it from the harness (never from the words).
    enum AuthorKind: String, Codable, Sendable {
        case person, agent, subagent, conversation, plugin
    }

    /// How the run a subagent's report ends in.
    enum Outcome: String, Codable, Sendable {
        case answered, failed, stopped
    }

    /// The mark of who sent it: a robot for an agent's, another session's or a conversation's; shapes for a plugin's;
    /// none for a person's.
    var senderIcon: String? {
        switch authorKind {
        case .agent, .subagent, .conversation: "cpu"
        case .plugin: "square.grid.2x2"
        case .person, nil: nil
        }
    }

    /// The sender's name, with a word for one the plugin gave no name.
    var senderName: String {
        if let author, !author.isEmpty { return author }
        return switch authorKind {
        case .plugin: "Plugin"
        case .agent, .subagent, .conversation: "Agent"
        case .person, nil: "Someone"
        }
    }
}

nonisolated extension Item.Outcome {
    /// How the run ended, in a word: answered, failed, or stopped.
    var word: String {
        switch self {
        case .answered: "answered"
        case .failed: "failed"
        case .stopped: "stopped"
        }
    }
}

nonisolated extension Item {
    private enum CodingKeys: String, CodingKey {
        case kind, id, author, mine, authorKind, conversation, session, outcome, plugin, text, at, steps, files
        case images, featuredImages
        case widget, name, version, json
        case icon, title, detail, tone
    }

    /// Decodes the fields one by one, leaving out an author kind or an outcome this version doesn't know: a newer
    /// plugin's sender must not take its message off the screen.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        kind = try fields.decode(Kind.self, forKey: .kind)
        id = try fields.decode(String.self, forKey: .id)
        author = try fields.decodeIfPresent(String.self, forKey: .author)
        mine = try fields.decodeIfPresent(Bool.self, forKey: .mine)
        authorKind = (try? fields.decodeIfPresent(AuthorKind.self, forKey: .authorKind)) ?? nil
        conversation = try fields.decodeIfPresent(String.self, forKey: .conversation)
        session = try fields.decodeIfPresent(String.self, forKey: .session)
        outcome = (try? fields.decodeIfPresent(Outcome.self, forKey: .outcome)) ?? nil
        plugin = try fields.decodeIfPresent(Bool.self, forKey: .plugin)
        text = try fields.decodeIfPresent(String.self, forKey: .text)
        at = try fields.decodeIfPresent(Double.self, forKey: .at)
        steps = try fields.decodeIfPresent([Step].self, forKey: .steps)
        files = try fields.decodeIfPresent([SentFile].self, forKey: .files)
        let decodedImages = (try? fields.decodeIfPresent([Lenient<TranscriptImage>].self, forKey: .images))?.compactMap(\.value)
        images = decodedImages.flatMap { $0.isEmpty ? nil : $0 }
        let decodedFeatured = (try? fields.decodeIfPresent([Lenient<TranscriptImage>].self, forKey: .featuredImages))?.compactMap(\.value)
        featuredImages = decodedFeatured.flatMap { $0.isEmpty ? nil : $0 }
        widget = try fields.decodeIfPresent(String.self, forKey: .widget)
        name = try fields.decodeIfPresent(String.self, forKey: .name)
        version = try fields.decodeIfPresent(Int.self, forKey: .version)
        json = try fields.decodeIfPresent(String.self, forKey: .json)
        icon = try fields.decodeIfPresent(String.self, forKey: .icon)
        title = try fields.decodeIfPresent(String.self, forKey: .title)
        detail = try fields.decodeIfPresent(String.self, forKey: .detail)
        tone = try fields.decodeIfPresent(String.self, forKey: .tone)
    }
}

/// A widget in a session, as the plugin lists it: its name, its newest version, the errors that version reported,
/// and whether it is an iOS Home Screen source (with the manifest's title and families when it is).
nonisolated struct WidgetRow: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let version: Int
    let errors: Int
    var eligible: Bool?
    var title: String?
    var families: [String]?

    var isEligible: Bool { eligible ?? false }
}

/// A version of a widget and the one-time address of its sandboxed frame, relative to the Pi's origin.
nonisolated struct WidgetFrame: Codable, Equatable, Sendable {
    let version: Int
    let url: String
    /// The widget's newest version and how many errors that version reported: absent from an older plugin.
    var newestVersion: Int?
    var errors: Int?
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
    /// What the tool under way last printed.
    var tail: String?
    let failure: String

    private enum CodingKeys: String, CodingKey { case id, name, versions, more, items, working, writing, tail, failure }

    /// Decodes the fields, but each item on its own: a kind this app doesn't know (a newer plugin's) or a broken item is
    /// left out instead of failing the whole read and leaving the session's screen empty.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        versions = try fields.decode(Versions.self, forKey: .versions)
        more = try fields.decode(Bool.self, forKey: .more)
        items = try fields.decodeIfPresent([Lenient<Item>].self, forKey: .items).map { $0.compactMap(\.value) }
        working = try fields.decode(Bool.self, forKey: .working)
        writing = try fields.decode(String.self, forKey: .writing)
        tail = try fields.decodeIfPresent(String.self, forKey: .tail)
        failure = try fields.decode(String.self, forKey: .failure)
    }
}

/// One item of a list, kept only when it decodes: a kind or shape this app does not know is skipped, not fatal.
private nonisolated struct Lenient<Wrapped: Decodable>: Decodable {
    let value: Wrapped?

    init(from decoder: Decoder) throws { value = try? Wrapped(from: decoder) }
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

/// A session's own document as its things sheet lists it: the document row plus the first lines of its text.
nonisolated struct SessionThingDocument: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let workspace: String
    let session: String?
    let name: String
    let preview: String
    let done: Int
    let total: Int
    let next: OpenStep?

    var isGoal: Bool { total > 0 }

    /// The same document as the rest of the app's lists and `DocumentScreen` take it.
    var row: DocumentRow {
        DocumentRow(id: id, workspace: workspace, session: session, name: name, place: nil, done: done, total: total, next: next)
    }
}

/// A question asked in a session, waiting for an answer or settled.
nonisolated struct SessionThingQuestion: Codable, Hashable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable {
        case open, answered, declined, expired, closed

        var word: String {
            switch self {
            case .open: "Open"
            case .answered: "Answered"
            case .declined: "Declined"
            case .expired: "Expired"
            case .closed: "Closed"
            }
        }

        var isOpen: Bool { self == .open }
    }

    let id: String
    let session: String?
    let place: String
    let question: String
    let why: String
    let choices: [String]?
    let answerable: Bool
    let at: Double
    let status: Status
    var form: WaitingForm?
    var answer: String?
    var answeredAt: Double?

    /// The same question as Home's and a session's cards take it, for answering an open one in place.
    var asking: Question {
        Question(
            id: id, session: session, place: place, question: question, why: why, choices: choices,
            answerable: answerable, at: at, form: form
        )
    }
}

/// A widget a session holds, as its things sheet lists it.
nonisolated struct SessionThingWidget: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let version: Int
    let errors: Int
}

/// All of a session's things: its documents, questions and widgets, as the plugin lists them.
nonisolated struct SessionThings: Codable, Equatable, Sendable {
    var session: String = ""
    var documents: [SessionThingDocument] = []
    var questions: [SessionThingQuestion] = []
    var widgets: [SessionThingWidget] = []

    private enum CodingKeys: String, CodingKey { case session, documents, questions, widgets }

    init() {}

    /// Decodes each array and item on its own: one unknown thing is left out, never the rest of the sheet.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        session = try fields.decodeIfPresent(String.self, forKey: .session) ?? ""
        documents = (try? fields.decodeIfPresent([Lenient<SessionThingDocument>].self, forKey: .documents))?.compactMap(\.value) ?? []
        questions = (try? fields.decodeIfPresent([Lenient<SessionThingQuestion>].self, forKey: .questions))?.compactMap(\.value) ?? []
        widgets = (try? fields.decodeIfPresent([Lenient<SessionThingWidget>].self, forKey: .widgets))?.compactMap(\.value) ?? []
    }
}
