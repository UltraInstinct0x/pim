import SwiftUI

struct AppsButton: View {
    @State private var presented = false

    var body: some View {
        Button("Apps", systemImage: "square.grid.3x3") { presented = true }
            .sheet(isPresented: $presented) { AppsView() }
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

private struct AppsView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var entries: [RoamAppEntry]?
    @State private var generation = UUID()
    @State private var timedOut = false
    private struct Page: Identifiable { let id: String }
    @State private var page: Page?

    var body: some View {
        NavigationStack {
            List {
                if PiPage.works {
                    Button("Open Pi Roam", systemImage: "macwindow") { page = Page(id: "/") }
                    Section("Apps on this host") {
                        if let entries {
                            if entries.isEmpty { Text("No listed apps.") }
                            ForEach(entries) { entry in
                                Button(entry.title) { page = Page(id: entry.path) }
                            }
                        } else if timedOut {
                            Text("Can’t load Apps. Check this host’s connection and update the Pim plugin, or open Pi Roam.")
                        } else {
                            ProgressView("Loading apps…")
                        }
                    }
                } else {
                    Text("Pi Roam apps require iOS 26.2 or later.")
                }
            }
            .navigationTitle("Apps")
            .navigationSubtitle(model.label)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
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
            .fullScreenCover(item: $page) { PiPage(path: $0.id) }
        }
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
