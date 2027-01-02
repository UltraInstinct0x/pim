import Foundation

/// The addresses the app answers to when a widget is tapped.
nonisolated enum PimLink {
    static let scheme = "pim"

    enum Target: Equatable, Sendable {
        /// The app's Home.
        case home
        /// A session, on the host that has it.
        case session(host: String, id: String, name: String)
        /// A session widget's sheet, on the host that has it.
        case widget(host: String, session: String, id: String, name: String)
    }

    /// Where a valid address opens once the app's signed-in hosts are known.
    enum Destination: Equatable, Sendable {
        /// The app's Home, on the host it opens on.
        case home(host: String)
        /// A session, on a host the app is signed in to.
        case session(host: String, id: String, name: String)
        /// A session widget's sheet, on a host the app is signed in to.
        case widget(host: String, session: String, id: String, name: String)
    }

    /// The longest session name a link may carry; the app shows the session's own name once it is open.
    static let maxNameLength = 200

    static let home = URL(string: "\(scheme)://home")!

    /// Ids a link may name: a session's UUID, or a host's `legacy` or UUID. No path step, slash or other text.
    static func isToken(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 65...90, 97...122, 45, 95: true
            default: false
            }
        }
    }

    static func session(host: String, id: String, name: String) -> URL {
        guard isToken(host), isToken(id) else { return home }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "session"
        parts.queryItems = [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "name", value: String(name.prefix(maxNameLength))),
        ]
        return parts.url ?? home
    }

    /// A session widget's sheet: the host, the session it lives in, the widget, and its name for the header.
    static func widget(host: String, session: String, id: String, name: String = "") -> URL {
        guard isToken(host), isToken(session), isToken(id) else { return home }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "widget"
        parts.queryItems = [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "session", value: session),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "name", value: String(name.prefix(maxNameLength))),
        ]
        return parts.url ?? home
    }

    static func parse(_ url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        switch url.host()?.lowercased() {
        case "home":
            return .home
        case "session":
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let items = components.queryItems else { return nil }
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            guard let host = value("host"), isToken(host),
                  let id = value("id"), isToken(id) else { return nil }
            let asked = value("name").map { String($0.prefix(maxNameLength)) } ?? ""
            return .session(host: host, id: id, name: asked.isEmpty ? id : asked)
        case "widget":
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let items = components.queryItems else { return nil }
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            guard let host = value("host"), isToken(host),
                  let session = value("session"), isToken(session),
                  let id = value("id"), isToken(id) else { return nil }
            let asked = value("name").map { String($0.prefix(maxNameLength)) } ?? ""
            return .widget(host: host, session: session, id: id, name: asked.isEmpty ? id : asked)
        default:
            return nil
        }
    }

    /// Where `url` opens, when the host it needs is one of the app's signed-in hosts (`Account.id`). A Home link opens
    /// the first host, as the app does; a session link opens only on a host the app has.
    static func destination(for url: URL, hosts: [String]) -> Destination? {
        switch parse(url) {
        case .home:
            guard let first = hosts.first else { return nil }
            return .home(host: first)
        case .session(let host, let id, let name):
            guard hosts.contains(host) else { return nil }
            return .session(host: host, id: id, name: name)
        case .widget(let host, let session, let id, let name):
            guard hosts.contains(host) else { return nil }
            return .widget(host: host, session: session, id: id, name: name)
        case nil:
            return nil
        }
    }
}
