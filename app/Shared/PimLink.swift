import Foundation

/// The addresses the app answers to when a widget is tapped.
nonisolated enum PimLink {
    static let scheme = "pim"

    enum Target: Equatable, Sendable {
        /// The app's Home.
        case home
        /// A session, on the host that has it.
        case session(host: String, id: String, name: String)
    }

    static let home = URL(string: "\(scheme)://home")!

    static func session(host: String, id: String, name: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "session"
        parts.queryItems = [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "name", value: name),
        ]
        return parts.url ?? home
    }

    static func parse(_ url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        switch url.host()?.lowercased() {
        case "home":
            return .home
        case "session":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            guard let host = value("host"), !host.isEmpty, let id = value("id"), !id.isEmpty else { return nil }
            return .session(host: host, id: id, name: value("name") ?? id)
        default:
            return nil
        }
    }
}
