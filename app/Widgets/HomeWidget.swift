import SwiftUI
import WidgetKit

@main
struct PimWidgets: WidgetBundle {
    var body: some Widget {
        HomeWidget()
        SessionWidget()
    }
}

/// What the person sees at a glance: what waits on them and what is running, from the last Home the app read.
struct HomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HomeWidget", provider: HomeTimeline()) { entry in
            HomeWidgetView(entry: entry)
                .containerBackground(for: .widget) { Look.canvas }
        }
        .configurationDisplayName("Home")
        .description("What needs you and what is working, as Pim last saw it.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// The app's last read of a Pi's Home, for one widget.
nonisolated struct HomeEntry: TimelineEntry {
    let date: Date
    let snapshot: HostSnapshot?
}

/// Reads what the app left in the App Group. The app reloads the timelines whenever it reads a changed Home, so one
/// entry stands until then; the times in it stay current on their own (`Text(date, style: .relative)`).
nonisolated struct HomeTimeline: TimelineProvider {
    func placeholder(in context: Context) -> HomeEntry {
        HomeEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeEntry) -> Void) {
        // The gallery previews with invented sessions; a real widget with nothing read yet says to open Pim.
        let snapshot = WidgetStore.shared.primary ?? (context.isPreview ? .sample : nil)
        completion(HomeEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeEntry>) -> Void) {
        let snapshot = WidgetStore.shared.primary
        completion(Timeline(entries: [HomeEntry(date: .now, snapshot: snapshot)], policy: .never))
    }
}

nonisolated extension HostSnapshot {
    /// For the gallery and the placeholder: invented sessions, so a widget always has something to show.
    static let sample: HostSnapshot = {
        let now = Date.now.timeIntervalSince1970 * 1000
        return HostSnapshot(
            id: "sample",
            label: "pim.local",
            savedAt: now,
            home: Home(
                sessions: [
                    SessionRow(id: "sample-1", name: "Plan the garden", place: nil, touchedAt: now - 4 * 60_000, state: .needsYou, unread: true),
                    SessionRow(id: "sample-2", name: "Read the lease", place: nil, touchedAt: now - 20 * 60_000, state: .failed, unread: false),
                    SessionRow(id: "sample-3", name: "Sort the photos", place: Place(id: "sample-place", name: "Home"), touchedAt: now - 2 * 60_000, state: .working, unread: false),
                ],
                questions: [
                    Question(id: "sample-q", session: "sample-1", place: "Garden", question: "Which bed first?", why: "Two ways to split the work.", choices: nil, answerable: true, at: now),
                ]
            )
        )
    }()
}
