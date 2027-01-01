import SwiftUI

/// The way to this host's apps and pages; the screen is pushed like any other screen of Pim.
struct AppsButton: View {
    @Environment(\.open) private var open

    var body: some View {
        Button("Apps", systemImage: "square.grid.3x3") { open(.apps) }
    }
}

struct RoamAppEntry: Identifiable {
    let id: String
    let title: String
    let path: String

    init?(_ row: [String: String]) {
        guard let id = row["id"], (1...256).contains(id.utf8.count),
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              let title = row["title"], !title.isEmpty, title.count <= 256,
              let path = row["path"], path == "/?app=" + id else { return nil }
        self.id = id
        self.title = title
        self.path = path
    }
}

/// The listed Roam apps of this host, as a two-column grid of tiles like Pi's own Home: a tile opens the app's page.
struct AppsView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.open) private var open
    @Environment(\.scenePhase) private var phase
    @State private var entries: [RoamAppEntry]?
    @State private var generation = UUID()
    @State private var timedOut = false

    private static let columns = [GridItem(spacing: 14), GridItem()]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if PiPage.works {
                    apps
                    openPiRoam
                } else {
                    Text("Pi Roam apps require iOS 26.2 or later.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .onCanvas()
        .navigationTitle("Apps")
        .navigationSubtitle(model.label)
        .toolbar {
            if PiPage.works {
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") { reload() }
                }
            }
        }
        .background {
            if PiPage.works {
                catalog(generation).id(generation)
            }
        }
        .onChange(of: phase) { _, phase in if phase == .active { reload() } }
    }

    @ViewBuilder private var apps: some View {
        if let entries {
            if entries.isEmpty {
                Text("No listed apps.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Self.columns, spacing: 14) {
                    ForEach(entries) { tile($0) }
                }
            }
        } else if timedOut {
            Notice(text: "Can’t load Apps. Check this host’s connection and update the Pim plugin, or open Pi Roam.")
        } else {
            ProgressView("Loading apps…")
                .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    /// A tile as Pi's Home draws one: the app's mark above its name in a bordered card.
    private func tile(_ entry: RoamAppEntry) -> some View {
        Button { open(.page(path: entry.path)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Glyph(entry.id, size: 40)
                Spacer(minLength: 18)
                Text(entry.title)
                    .font(.pi(.title3).weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.title)
    }

    /// The whole of Pi Roam, as a session's menu opens it.
    private var openPiRoam: some View {
        Button { open(.page(path: "/")) } label: {
            HStack(spacing: 10) {
                Label("Open Pi Roam", systemImage: "macwindow")
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.pi(.caption).weight(.semibold))
            }
            .font(.pi(.subheadline))
            .foregroundStyle(.secondary)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func reload() {
        entries = nil
        timedOut = false
        generation = UUID()
    }

    private func catalog(_ request: UUID) -> some View {
        PiPage.Page(account: model.client.account, path: "/?app=khosla.ios.catalog") { apps in
            guard request == generation else { return }
            entries = apps
        }
        .frame(width: 1, height: 1)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, request == generation { timedOut = true }
        }
    }
}
