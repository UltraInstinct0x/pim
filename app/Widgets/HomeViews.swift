import SwiftUI
import WidgetKit

/// One widget's content, by the family it is placed in.
struct HomeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HomeEntry

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemMedium: MediumHomeView(snapshot: snapshot)
                default: SmallHomeView(snapshot: snapshot)
                }
            } else {
                EmptyHomeView()
            }
        }
        .widgetURL(PimLink.home)
    }
}

/// The mark, which Pi this is, and when the app last read it.
struct WidgetHeader: View {
    let snapshot: HostSnapshot

    var body: some View {
        HStack(spacing: 6) {
            AppMark(size: 18)
            Text(snapshot.shortLabel)
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(snapshot.saved, style: .relative)
                .font(.pi(.caption2))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

/// The whole state in two lines: how many wait on the person, how many work.
struct SmallHomeView: View {
    let snapshot: HostSnapshot

    var body: some View {
        let home = snapshot.home
        VStack(alignment: .leading, spacing: 5) {
            WidgetHeader(snapshot: snapshot)
            Spacer(minLength: 0)
            if home.needed > 0 {
                CountLine(kind: .waiting, text: "\(home.needed) \(home.needed == 1 ? "needs" : "need") you")
            }
            if home.working > 0 {
                CountLine(kind: .working, text: "\(home.working) working")
            }
            if home.needed == 0 && home.working == 0 {
                Text("Nothing needs you")
                    .font(.pi(.title3).weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One count, with the mark the app gives it: the question mark for what waits on the person, the spinner for what
/// works.
struct CountLine: View {
    enum Kind { case waiting, working }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            switch kind {
            case .waiting:
                Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange).font(.pi(.body))
            case .working:
                ProgressView().controlSize(.small)
            }
            Text(text)
                .font(.pi(.body).weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// What waits on the person, then what works; each row opens its session.
struct MediumHomeView: View {
    let snapshot: HostSnapshot

    /// What waits on the person first, then what works; when neither, the ones touched last, newest first.
    private var rows: [SessionRow] {
        let active = snapshot.home.active
        let sessions = snapshot.home.sessions.sorted { $0.touchedAt > $1.touchedAt }
        return Array((active.isEmpty ? sessions : active).prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            WidgetHeader(snapshot: snapshot)
            Text(snapshot.home.summary)
                .font(.pi(.subheadline).weight(.medium))
                .lineLimit(1)
            ForEach(rows) { session in
                Link(destination: PimLink.session(host: snapshot.id, id: session.id, name: session.name)) {
                    SessionRowLine(session: session)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A session's line: the app's own state mark, its name, and how long ago it was touched.
struct SessionRowLine: View {
    let session: SessionRow

    var body: some View {
        HStack(spacing: 7) {
            StateMark(session: session, pins: false)
            Text(session.place.map { "\($0.name) · \(session.name)" } ?? session.name)
                .font(.pi(.subheadline))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(session.touched, style: .relative)
                .font(.pi(.caption2))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

/// Before the app has left a Home to read: nothing is signed in yet, or this build has no App Group for a free Apple
/// account.
struct EmptyHomeView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppMark(size: 22)
            Text("Open Pim").font(.pi(.headline))
            Text("What needs you shows here once Pim has read your Pi.")
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
