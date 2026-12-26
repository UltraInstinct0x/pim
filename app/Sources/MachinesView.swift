import SwiftUI

/// The machines agents may work on, and adding more: a server over SSH, a Vakna box, or a new one that Pi sets up.
struct MachinesView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var adds: Add?
    @State private var error: String?
    /// Called with the session that sets a machine up.
    let onStarted: (String) -> Void

    enum Add: String, Identifiable { case ssh, vakna; var id: Self { self } }

    /// What Pi is asked when it should make one.
    enum Provider: String, CaseIterable, Identifiable {
        case hetzner = "Hetzner", exe = "exe.dev", vakna = "Vakna", other = "Somewhere else"
        var id: Self { self }

        var ask: String {
            let how = switch self {
            case .hetzner: "Use Hetzner Cloud, with its `hcloud` command on this machine."
            case .exe: "Use exe.dev, over `ssh exe.dev`."
            case .vakna: "Use Vakna, with its `vakna` command on this machine."
            case .other: "Ask me where first."
            }
            return """
            Set up a new virtual machine for my agents to work on. \(how)

            First check whether the tool is installed and signed in; if it isn't, tell me exactly what I have to do. Then \
            ask me for the size and place, with your recommendation and its price, and wait for my yes before you make \
            anything that costs money. Let it take the SSH key this machine already uses, and nothing broader. When it \
            is up, check that you can sign in, and tell me its name, address, user and port so that I can add it in Pim.
            """
        }
    }

    var body: some View {
        Form {
            if let error { Notice(text: error) }
            Section {
                ForEach(model.machines) { machine in
                    HStack {
                        Label(machine.name, systemImage: "desktopcomputer")
                        Spacer()
                        Text(machine.ready ? (machine.usable ? "Ready" : "Not yours to use") : "Offline")
                            .foregroundStyle(machine.ready ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    }
                }
            } footer: {
                Text("Agents run their commands on these. Pi itself stays on your computer and directs them, so keep that awake.")
            }
            if !model.machineKinds.isEmpty {
                Section("Add one you have") {
                    if model.machineKinds.contains("ssh") { Button("Server over SSH", systemImage: "network") { adds = .ssh } }
                    if model.machineKinds.contains("vakna") { Button("Vakna box", systemImage: "shippingbox") { adds = .vakna } }
                }
            }
            Section {
                ForEach(Provider.allCases) { provider in
                    Button(provider.rawValue, systemImage: "plus.circle") { start(provider) }
                }
            } header: { Text("Have Pi create one") } footer: {
                Text("Starts a session that checks your account, asks you what to make and what it costs, and waits for your yes.")
            }
        }
        .onCanvas()
        .navigationTitle("Machines")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $adds, onDismiss: { Task { await load() } }) { kind in
            switch kind {
            case .ssh: AddServerView()
            case .vakna: AddVaknaView()
            }
        }
    }

    private func load() async {
        do { try await model.loadMachines(); error = nil } catch { self.error = error.localizedDescription }
    }

    private func start(_ provider: Provider) {
        Task {
            do {
                let id = try await model.client.start(in: nil, text: provider.ask, requestId: UUID().uuidString)
                onStarted(id)
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// A server's address, then its key's fingerprint to compare, then it is added.
struct AddServerView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var user = "root"
    @State private var port = ""
    @State private var found: HostKeys?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Address", "203.0.113.7 or box.example.com", $host).keyboardType(.URL)
                    field("User", "root", $user)
                    field("Port", "22", $port).keyboardType(.numberPad)
                    field("Name", "Build server", $name)
                } footer: {
                    Text("Pi signs in with the SSH keys already on your computer. If `ssh` works there without a password, it works here.")
                }
                if let found {
                    Section {
                        ForEach(found.fingerprints, id: \.self) { Text($0).font(.footnote.monospaced()).textSelection(.enabled) }
                    } header: { Text("Is this your server?") } footer: {
                        Text("Compare it with the fingerprint your provider shows. If they differ, don’t add it: something may be in between.")
                    }
                }
                if let error { Notice(text: error) }
            }
            .onChange(of: "\(host)|\(port)|\(user)") { found = nil }
            .navigationTitle("Server over SSH")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(found == nil ? "Check" : "Trust and add") { found == nil ? check() : add() }.disabled(host.isEmpty)
                    }
                }
            }
        }
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: text).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private var address: ServerAddress {
        ServerAddress(host: host.trimmingCharacters(in: .whitespaces), user: user.trimmingCharacters(in: .whitespaces), port: Int(port))
    }

    private func check() { run { found = try await model.client.scan(address) } }

    private func add() {
        run {
            guard let found else { return }
            try await model.client.addServer(address, name: name.isEmpty ? host : name, keys: found.keys)
            dismiss()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            busy = true
            defer { busy = false }
            do { error = nil; try await work() } catch { self.error = error.localizedDescription }
        }
    }
}

struct AddVaknaView: View {
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var box = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Box name or ID", text: $box).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("One you already have. Using a paused box can start its billing again.") }
                if let error { Notice(text: error) }
            }
            .navigationTitle("Vakna box")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Add") {
                            Task {
                                busy = true
                                defer { busy = false }
                                do { try await model.client.addVakna(box); dismiss() } catch { self.error = error.localizedDescription }
                            }
                        }
                        .disabled(box.isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Where a session's agent works, and moving it.
struct LocationSheet: View {
    let session: SessionRow
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var machine = ""
    @State private var folder = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Machine", selection: $machine) {
                        ForEach(model.machines.filter { $0.usable || $0.id == machine }) { Text($0.name).tag($0.id) }
                    }
                    LabeledContent("Folder") {
                        TextField("/home/you/project", text: $folder, axis: .vertical)
                            .multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                } footer: { Text("The folder has to be there already. It applies from the agent’s next step.") }
                if let error { Notice(text: error) }
            }
            .disabled(!loaded)
            .navigationTitle("Works on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { do { try await model.client.move(session.id, to: machine, folder: folder); dismiss() } catch { self.error = error.localizedDescription } }
                    }
                    .disabled(machine.isEmpty || folder.isEmpty)
                }
            }
            .task {
                do {
                    try await model.loadMachines()
                    if let at = try await model.client.location(of: session.id) { (machine, folder) = (at.machine, at.folder) }
                    loaded = true
                } catch { self.error = error.localizedDescription }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
