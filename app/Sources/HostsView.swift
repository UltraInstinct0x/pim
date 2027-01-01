import SwiftUI

/// The overview stays live for every Pi. The other tabs operate on one Pi at a time.
struct HostsView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionsModel.self) private var current
    @State private var adding = false
    let show: (String, Route?) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.hosts, id: \.id) { host in
                    HostSection(selected: host === current, primary: host === model.hosts.first) {
                        show(host.id, $0)
                    }
                    .environment(host)
                }
            }
            .navigationTitle("Hosts")
            .toolbar {
                Button("Add host", systemImage: "plus") { adding = true }
            }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    SignInView(onAdded: { adding = false })
                        .navigationTitle("Add host")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Cancel") { adding = false } }
                }
            }
            .refreshable {
                await withTaskGroup(of: Void.self) { group in
                    for host in model.hosts {
                        group.addTask { await host.refresh() }
                        group.addTask { await host.refreshLayout() }
                    }
                }
            }
        }
    }
}

private struct HostSection: View {
    @Environment(SessionsModel.self) private var host
    @State private var expanded = false
    let selected: Bool
    let primary: Bool
    let open: (Route?) -> Void

    private var sessions: [SessionRow] {
        SessionRow.Group.allCases.flatMap { group in host.home.sessions.filter { $0.group == group } }
    }

    var body: some View {
        Section {
            Button { open(nil) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(host.label).fontWeight(.semibold)
                        if host.loaded {
                            Text("\(host.home.sessions.count) sessions · \(host.needed) need you")
                                .font(.pi(.subheadline)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if selected { Image(systemName: "checkmark").accessibilityLabel("Selected") }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            if let error = host.error {
                Notice(text: error)
            } else if !host.loaded {
                ProgressView()
            }
            let rows = sessions
            ForEach(rows.prefix(expanded ? rows.count : 4)) { session in
                SessionLine(session: session)
                    .environment(\.open, OpenRoute { open($0) })
            }
            if rows.count > 4 {
                Button(expanded ? "Show fewer" : "Show all sessions") { expanded.toggle() }
            }
            AppsButton()
                .environment(\.open, OpenRoute { open($0) })
        } footer: {
            if primary { Text("Ask Pi in Siri and Shortcuts uses this host.") }
        }
    }
}
