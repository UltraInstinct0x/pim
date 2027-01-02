import Foundation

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

/// Why a transcript picture couldn't be loaded, told apart so the app shows a fitting fallback (a gone picture, one
/// this sign-in may not see, one this app can't show, or one worth trying again).
nonisolated enum ImageLoadError: Error, Equatable, Sendable {
    case missing
    case denied
    case unsupported(String)
    case retryable(String)
}

/// Fetches a media body (a picture) without following redirects, without cookies or a shared cache, and with a byte
/// cap enforced as chunks arrive (never buffering an endless body). The bearer token is added by `PiClient` alone.
private nonisolated final class MediaDownloader: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private var buffer = Data()
    private var http: HTTPURLResponse?
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var finished = false
    private var cancelled = false
    private var redirectRefused = false
    private var tooLarge = false

    init(limit: Int) {
        self.limit = limit
        super.init()
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                begin(request, continuation)
            }
        } onCancel: {
            cancel()
        }
    }

    private func begin(_ request: URLRequest, _ continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        self.session = session
        self.task = task
        lock.unlock()
        task.resume()
    }

    private func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<(Data, HTTPURLResponse), Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        self.task = nil
        lock.unlock()
        session?.invalidateAndCancel()
        continuation?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        redirectRefused = true
        lock.unlock()
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let response = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(ImageLoadError.retryable("Pi’s answer wasn’t valid.")))
            return
        }
        lock.lock()
        http = response
        let status = response.statusCode
        if (300..<400).contains(status) { redirectRefused = true }
        if response.expectedContentLength > Int64(limit) {
            tooLarge = true
            lock.unlock()
            completionHandler(.cancel)
            finish(.failure(ImageLoadError.unsupported("The picture is too large.")))
            return
        }
        lock.unlock()
        if (300..<400).contains(status) {
            completionHandler(.cancel)
            finish(.failure(ImageLoadError.denied))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        if buffer.count + data.count > limit {
            tooLarge = true
            lock.unlock()
            dataTask.cancel()
            finish(.failure(ImageLoadError.unsupported("The picture is too large.")))
            return
        }
        buffer.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cancelled = self.cancelled
        let redirectRefused = self.redirectRefused
        let tooLarge = self.tooLarge
        let http = self.http
        let data = self.buffer
        lock.unlock()
        if let error {
            if redirectRefused {
                finish(.failure(ImageLoadError.denied))
            } else if tooLarge {
                finish(.failure(ImageLoadError.unsupported("The picture is too large.")))
            } else if cancelled || (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(ImageLoadError.retryable(error.localizedDescription)))
            }
            return
        }
        if redirectRefused {
            finish(.failure(ImageLoadError.denied))
            return
        }
        guard let http else {
            finish(.failure(ImageLoadError.retryable("Pi’s answer wasn’t valid.")))
            return
        }
        finish(.success((data, http)))
    }
}

/// The plugin's routes, asked as one person.
nonisolated struct PiClient: Sendable {
    let account: Account

    // Authentication is per request. Cookies would otherwise be shared across ports on the same host.
    private static let http: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private static let linkPath = "/_pi-roam/sign-in/link/"

    /// Check the host before spending a one-time link.
    static func deviceLink(_ link: String) throws -> (origin: URL, token: String) {
        guard let url = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.path == linkPath, let token = url.fragment, !token.isEmpty,
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), !host.isEmpty else { throw PiError.notALink }
        var address = URLComponents()
        address.scheme = scheme
        address.host = host
        if url.port != (scheme == "https" ? 443 : 80) { address.port = url.port }
        guard let origin = address.url else { throw PiError.notALink }
        return (origin, token)
    }

    static func redeem(origin: URL, token: String) async throws -> Account {
        var request = URLRequest(url: origin.appending(path: linkPath))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Roam (iPhone; CPU iPhone OS 26_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(["token": token])
        let (data, response) = try await Self.http.data(for: request)
        struct SignedIn: Decodable { let token: String }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let signedIn = try? JSONDecoder().decode(SignedIn.self, from: data)
        else { throw PiError.linkUsed }
        return Account(origin: origin, token: signedIn.token)
    }

    func layout() async throws -> HomeLayout { try await ask("GET", "ui") }

    func home() async throws -> Home { try await ask("GET", "home") }

    /// The session's screen; with `seen`, once something differs from it (or after a while, unchanged).
    func session(_ id: String, agent: String? = nil, seen: Transcript.Versions? = nil) async throws -> Transcript {
        var query = seen.map { [URLQueryItem(name: "items", value: $0.items), URLQueryItem(name: "live", value: $0.live)] }
        ?? []
        if let agent { query.append(URLQueryItem(name: "agent", value: agent)) }
        return try await ask("GET", "sessions/\(id)", query: query)
    }

    /// Why reading a subagent's thread failed: the route's 404 is `PiError.noPlugin`, but here it is the thread not
    /// being there to read, not this Pi lacking the plugin.
    static func threadFailure(_ error: Error) -> String {
        guard case PiError.noPlugin = error else { return error.localizedDescription }
        return "This thread couldn’t be read. It may no longer be in Pi."
    }

    /// The widgets living in session `id`, with the newest version and the errors it reported.
    func widgets(in id: String) async throws -> [WidgetRow] {
        struct Widgets: Decodable { let widgets: [WidgetRow] }
        let found: Widgets = try await ask("GET", "sessions/\(id)/widgets")
        return found.widgets
    }

    /// The session widget sources the plugin resolves: the catalog across sessions (at most 30), or only
    /// `session`'s, or only the widgets named by `ids` (the background refresh's bounded read).
    func sources(session: String? = nil, ids: [String]? = nil) async throws -> [WidgetSource] {
        struct Answer: Decodable { let sources: [WidgetSourcePayload] }
        var query: [URLQueryItem] = []
        if let session { query.append(URLQueryItem(name: "session", value: session)) }
        if let ids { query.append(URLQueryItem(name: "ids", value: ids.joined(separator: ","))) }
        let found: Answer = try await ask("GET", "widgets/sources", query: query)
        return found.sources.map { $0.source(host: account.id) }
    }

    /// One widget's resolved source, or nil when it is not iOS-eligible (its state has no valid manifest).
    func source(_ widget: String, in session: String) async throws -> WidgetSource? {
        struct Answer: Decodable { let source: WidgetSourcePayload? }
        let found: Answer = try await ask("GET", "sessions/\(session)/widgets/\(widget)/source")
        return found.source?.source(host: account.id)
    }

    /// A version of widget `widget`'s one-time address (the newest when `version` is `nil`): the widget route that
    /// serves it into its sandboxed frame, good once and for a minute.
    func widgetFrame(_ widget: String, in id: String, version: Int? = nil) async throws -> WidgetFrame {
        var query: [URLQueryItem] = []
        if let version { query.append(URLQueryItem(name: "version", value: String(version))) }
        return try await ask("GET", "sessions/\(id)/widgets/\(widget)/frame", query: query)
    }

    /// A version of widget `widget`'s signed host page address (the newest when `version` is `nil`): the page that
    /// shows the widget in its sandboxed frame and relays its bridge to the app. A one-time address, good for a minute.
    func widgetView(_ widget: String, in id: String, version: Int? = nil) async throws -> WidgetFrame {
        var query: [URLQueryItem] = []
        if let version { query.append(URLQueryItem(name: "version", value: String(version))) }
        return try await ask("GET", "sessions/\(id)/widgets/\(widget)/view-url", query: query)
    }

    /// Delivers a widget frame's value (`pi.send`) to the agent of session `id`.
    func widgetSend(
        _ widget: String, in id: String, version: Int, json: String, requestId: String
    ) async throws {
        struct Body: Encodable { let version: Int; let json: String; let requestId: String }
        let _: Nothing = try await ask(
            "POST", "sessions/\(id)/widgets/\(widget)/send",
            Body(version: version, json: json, requestId: requestId)
        )
    }

    /// The widget's state as Pi answered it, JSON text: `{ "value": {…}, "revision": n }`.
    func widgetStateJSON(_ widget: String, in id: String) async throws -> String {
        let data = try await request("GET", "sessions/\(id)/widgets/\(widget)/state", body: nil)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["value"] is [String: Any], object["revision"] is NSNumber,
              let text = String(data: data, encoding: .utf8) else {
            throw PiError.refused("Pi’s answer for the widget’s state wasn’t valid.")
        }
        return text
    }

    /// Applies a widget frame's change (`pi.state.change`'s ops, already JSON) and answers the revision that holds it.
    func widgetChange(_ widget: String, in id: String, ops: Data) async throws -> Int {
        struct Changed: Decodable { let revision: Int }
        let array = try JSONSerialization.jsonObject(with: ops, options: [.fragmentsAllowed])
        guard array is [Any] else { throw PiError.refused("The widget’s change wasn’t valid.") }
        let body = try JSONSerialization.data(withJSONObject: ["ops": array])
        let data = try await request("POST", "sessions/\(id)/widgets/\(widget)/state", body: body)
        return try JSONDecoder().decode(Changed.self, from: data).revision
    }

    func step(_ call: String, entry: Int, in id: String, agent: String?) async throws -> StepDetail {
        var query = [URLQueryItem(name: "call", value: call)]
        if let agent { query.append(URLQueryItem(name: "agent", value: agent)) }
        return try await ask("GET", "sessions/\(id)/steps/\(entry)", query: query)
    }

    /// The machines there are, and the kinds the person may add.
    func machines() async throws -> (machines: [Machine], adds: [String]) {
        struct Machines: Decodable { let machines: [Machine]; let adds: [String] }
        let found: Machines = try await ask("GET", "machines")
        return (found.machines, found.adds)
    }

    func scan(_ address: ServerAddress) async throws -> HostKeys { try await ask("POST", "machines/scan", address) }

    func addServer(_ address: ServerAddress, name: String, keys: [String]) async throws {
        struct Body: Encodable { let name: String; let host: String; let user: String; let port: Int?; let keys: [String] }
        let _: Nothing = try await ask("POST", "machines", Body(name: name, host: address.host, user: address.user, port: address.port, keys: keys))
    }

    func addVakna(_ box: String) async throws {
        let _: Nothing = try await ask("POST", "machines", ["name": box, "box": box])
    }

    func location(of id: String) async throws -> Location? {
        struct Found: Decodable { let location: Location? }
        let found: Found = try await ask("GET", "sessions/\(id)/location")
        return found.location
    }

    func move(_ id: String, to machine: String, folder: String) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/location", ["machine": machine, "folder": folder])
    }

    /// Session `id`'s subagents: those not archived, the archived ones, and whether the person may archive them.
    func agents(of id: String) async throws -> AgentList {
        try await ask("GET", "sessions/\(id)/agents")
    }

    /// Session `id`'s threads for the Threads sheet: its main model, the active and archived subagent threads
    /// (each with its fork, model and failure reason when the plugin sends them) and whether the person may archive
    /// them. An older plugin has no `/threads` route: its `/agents` list fills the same shape without the extras.
    func threads(of id: String) async throws -> ThreadList {
        do {
            return try await ask("GET", "sessions/\(id)/threads")
        } catch PiError.noPlugin {
            return ThreadList(legacy: try await agents(of: id))
        }
    }

    /// Archives subagent `agent` of session `id`, or restores it (`archived: false`).
    func archive(agent: String, of id: String, archived: Bool) async throws {
        struct Body: Encodable { let archived: Bool }
        let _: Nothing = try await ask("POST", "sessions/\(id)/agents/\(agent)/archive", Body(archived: archived))
    }

    /// Archives every finished subagent (done or failed) of session `id`, in one call.
    func archiveAllAgents(of id: String) async throws {
        let _: Nothing = try await ask("POST", "sessions/\(id)/agents/archive-all", [String: String]())
    }

    func answer(_ question: Question, _ text: String) async throws {
        let _: Nothing = try await ask("POST", "questions/\(question.id)/answer", ["text": text])
    }

    /// Answers a custom request with the form it drew: the plugin maps it to the request type's own answer.
    func answer(_ question: Question, form: FormAnswer) async throws {
        struct Body: Encodable { let form: FormAnswer }
        let _: Nothing = try await ask("POST", "questions/\(question.id)/answer", Body(form: form))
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

    /// A session's own things: its documents (with a preview), its questions (open or settled) and its widgets.
    func things(of session: String) async throws -> SessionThings {
        try await ask("GET", "sessions/\(session)/things")
    }

    /// What the bots took on, from the bots plugin's own jobs; `available` is false when the plugin isn't there.
    func botJobs() async throws -> BotJobs {
        try await ask("GET", "bots/jobs")
    }

    /// Cancels job `id` through the bots plugin, which checks the person may write to its bot.
    func cancelBotJob(_ id: String) async throws {
        let _: Nothing = try await ask("POST", "bots/jobs/\(id)/cancel", [String: String]())
    }

    func renameDocument(_ document: String, in workspace: String, to name: String) async throws {
        let _: Nothing = try await ask("POST", "documents/\(workspace)/\(document)/name", ["name": name])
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
    func start(in place: String?, name: String? = nil, text: String?, requestId: String, model: ModelChoice? = nil, machine: String? = nil) async throws -> String {
        struct Made: Decodable { let id: String }
        struct Body: Encodable { let place: String?; let name: String?; let text: String?; let requestId: String; let model: ModelChoice?; let location: At? }
        /// A folder of its own on that machine.
        struct At: Encodable { var kind = "scratch"; let machine: String }
        let made: Made = try await ask("POST", "sessions", Body(place: place, name: name, text: text, requestId: requestId, model: model, location: machine.map { At(machine: $0) }))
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
        guard let url = URL(string: slot.url, relativeTo: account.origin),
              url.scheme == account.origin.scheme, url.host() == account.origin.host(), url.port == account.origin.port
        else { throw PiError.refused("The file couldn’t be sent.") }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 60
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await Self.http.upload(for: request, from: data)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PiError.refused("\(name) couldn’t be sent.") }
        return slot.file
    }

    /// A sent file's bytes, over Pi's own download route (redirects refused, bytes capped).
    func download(_ file: SentFile, from id: String) async throws -> Data {
        guard let url = Self.fileURL(origin: account.origin, id: id, machine: file.machine, path: file.path) else {
            throw PiError.refused("The file’s address isn’t valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await Self.mediaData(request, maxBytes: 50 * 1024 * 1024)
        switch response.statusCode {
        case 200: return data
        case 401: throw PiError.signedOut
        case 403: throw PiError.refused("You can’t open this file.")
        default: throw PiError.refused("The file is gone.")
        }
    }

    /// A transcript picture's bytes: an entry part through Pim's checked image route, or a generated file through Pi's
    /// files download route (Files checks as the caller). Only raster types pass, with no redirects followed.
    func image(_ image: TranscriptImage, in session: String, agent: String? = nil) async throws -> Data {
        guard ImageRules.allowedMime(image.mime),
              let url = Self.imageURL(origin: account.origin, session: session, agent: agent, image: image)
        else { throw ImageLoadError.unsupported("This picture’s address isn’t valid.") }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.mediaData(request, maxBytes: ImageRules.transferLimit)
        switch response.statusCode {
        case 200:
            let type = ImageRules.contentType(response.value(forHTTPHeaderField: "Content-Type"))
            guard let type, ImageRules.allowedMime(type), type == image.mime.lowercased() else {
                throw ImageLoadError.unsupported("Pi sent an unexpected picture type.")
            }
            return data
        case 401: throw PiError.signedOut
        case 403: throw ImageLoadError.denied
        case 300..<400: throw ImageLoadError.denied
        case 400, 404, 410: throw ImageLoadError.missing
        case 413: throw ImageLoadError.unsupported("The picture is too large.")
        case 408, 429, 500..<600: throw ImageLoadError.retryable("Pi could not send the picture (\(response.statusCode)).")
        default: throw ImageLoadError.retryable("Pi answered with an error (\(response.statusCode)).")
        }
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
        _ = try? await Self.http.data(for: request)
    }

    private struct Nothing: Decodable {}
    private struct Refusal: Decodable { let error: String }

    /// One media fetch through `MediaDownloader`: no redirects, no cookies, a capped body.
    private static func mediaData(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let downloader = MediaDownloader(limit: maxBytes)
        return try await downloader.fetch(request)
    }

    private func ask<Answer: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = []) async throws -> Answer {
        try await ask(method, path, Optional<String>.none, query: query)
    }

    /// A path component a route may carry: no empty part, no `.` or `..`, no separator or control character.
    private static func isRouteComponent(_ part: String) -> Bool {
        !part.isEmpty && part != "." && part != ".." && !part.contains("/") && !part.contains("\\")
            && !part.unicodeScalars.contains { $0.value < 0x20 }
    }

    /// The URL of a plugin route under `/x/khosla.ios/`, each part one component: `..` and other path steps are
    /// refused here, never resolved against the origin, and a percent sign is encoded as text.
    static func route(origin: URL, path: String) -> URL? {
        let parts = ["x", "khosla.ios"] + path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return url(origin: origin, parts: parts)
    }

    /// The URL of a transcript picture: Pim's image route for an entry part, Pi's files download route for a file.
    static func imageURL(origin: URL, session: String, agent: String?, image: TranscriptImage) -> URL? {
        switch image.source {
        case let .entry(entry, _, _):
            guard entry >= 1, isRouteComponent(image.id) else { return nil }
            guard let base = route(origin: origin, path: "sessions/\(session)/images/\(entry)/\(image.id)") else { return nil }
            guard let agent, !agent.isEmpty else { return base }
            guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
            parts.queryItems = [URLQueryItem(name: "agent", value: agent)]
            return parts.url
        case let .file(machine, path):
            return fileURL(origin: origin, id: session, machine: machine, path: path)
        }
    }

    /// The URL of a sent file's download, each part one component.
    static func fileURL(origin: URL, id: String, machine: String, path: String) -> URL? {
        let parts = ["x", "pi.files", "download", id, machine]
            + path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return url(origin: origin, parts: parts)
    }

    private static func url(origin: URL, parts: [String]) -> URL? {
        guard parts.allSatisfy(isRouteComponent) else { return nil }
        var url = origin
        for part in parts { url.append(component: part) }
        return url
    }

    private func ask<Answer: Decodable>(_ method: String, _ path: String, _ body: (some Encodable)?, query: [URLQueryItem] = []) async throws -> Answer {
        let encoded = try body.map { try JSONEncoder().encode($0) }
        let data = try await request(method, path, body: encoded, query: query)
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    /// A route's answer body, with Pi's refusals as the errors the app shows.
    private func request(_ method: String, _ path: String, body: Data?, query: [URLQueryItem] = []) async throws -> Data {
        guard let base = Self.route(origin: account.origin, path: path) else {
            throw PiError.refused("The address isn’t valid.")
        }
        var url = base
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await Self.http.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 401: throw PiError.signedOut
        case 404: throw PiError.noPlugin
        case let status:
            let why = try? JSONDecoder().decode(Refusal.self, from: data).error
            throw PiError.refused(why ?? "Pi answered with an error (\(status)).")
        }
    }
}
