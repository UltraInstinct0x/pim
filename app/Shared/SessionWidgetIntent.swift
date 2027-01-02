import AppIntents
import Foundation

/// One session widget source as the widget's Source picker sees it: options come straight from the App Group's
/// catalog, so choosing one in iOS's own Edit Widget sheet needs no network.
struct WidgetSourceEntity: AppEntity, Equatable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Source")
    static let defaultQuery = WidgetSourceQuery()

    /// The source's key: `<host>/<id>`.
    let id: String
    let title: String
    let session: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(session)")
    }

    init(_ source: WidgetSource) {
        id = source.key
        title = source.title
        session = source.sessionName
    }
}

/// The picker's options: the app's last catalog snapshot, never a request. `suggestedEntities` lists at most 20, and
/// with nothing stored yet the widget offers no source (the person adds one after Pim has read their Pi).
struct WidgetSourceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetSourceEntity] {
        let wanted = Set(identifiers)
        return SessionWidgetStore.shared.sources()
            .filter { wanted.contains($0.key) }
            .map(WidgetSourceEntity.init)
    }

    func suggestedEntities() async throws -> [WidgetSourceEntity] {
        Array(SessionWidgetStore.shared.sources().prefix(20)).map(WidgetSourceEntity.init)
    }

    func defaultResult() async -> WidgetSourceEntity? {
        SessionWidgetStore.shared.sources().first.map(WidgetSourceEntity.init)
    }
}

/// The configuration of a Session widget: which source it draws.
struct SessionWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Session widget"
    static let description = IntentDescription("A widget an agent made in a session, picked by source.")

    @Parameter(title: "Source")
    var source: WidgetSourceEntity?

    init() {}

    init(source: WidgetSourceEntity?) {
        self.source = source
    }
}
