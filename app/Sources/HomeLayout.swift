import Foundation

/// Version 1 names existing SwiftUI components. A host cannot supply code or change another host’s UI.
nonisolated struct HomeLayout: Codable, Equatable, Sendable {
    struct Section: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case needsYou, working, newAnswers, spaces, nextUp, notice, page }
        let kind: Kind
        var title: String?
        var limit: Int?
        var path: String?
    }

    let version: Int
    let sections: [Section]

    static let standard = HomeLayout(version: 1, sections: [
        Section(kind: .needsYou), Section(kind: .working), Section(kind: .newAnswers),
        Section(kind: .spaces), Section(kind: .nextUp),
    ])

    var valid: Bool {
        guard version == 1, (1...24).contains(sections.count) else { return false }
        var seen = Set<Section.Kind>()
        for section in sections {
            if let limit = section.limit, !(1...50).contains(limit) { return false }
            if let title = section.title, title.isEmpty || title.count > 200 { return false }
            switch section.kind {
            case .page:
                guard section.title != nil, let path = section.path, path.count <= 1024,
                      path.hasPrefix("/at/"), !path.contains("\\"), let address = URLComponents(string: path),
                      address.host == nil, !address.path.split(separator: "/").contains("..") else { return false }
            case .notice:
                guard section.title != nil else { return false }
            default:
                guard seen.insert(section.kind).inserted else { return false }
            }
        }
        return seen.contains(.needsYou) && seen.contains(.spaces)
    }
}
