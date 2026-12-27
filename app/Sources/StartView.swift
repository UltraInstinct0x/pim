import SwiftUI

/// "What do you want to do?": where it is done, and the message that starts a session there.
struct StartView: View {
    @State var place: Place?
    @Environment(SessionsModel.self) private var model
    @Environment(Router.self) private var router
    /// Made for a message whose files didn't land yet.
    @State private var waiting: (place: String?, id: String)?

    private var target: SessionsModel.ModelTarget { .new(place: place?.id) }

    var body: some View {
        VStack(spacing: 22) {
            Mark(size: 56)
            Text("What do you want to do?").font(.pi(.title2).weight(.semibold))
            Menu {
                Picker("Work in", selection: $place) {
                    Text("Without a project").tag(Place?.none)
                    ForEach(model.home.places) { Text($0.name).tag(Optional($0)) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("Work \(Text(place.map { "in \($0.name)" } ?? "without a project").foregroundStyle(Theme.text).fontWeight(.semibold))")
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.muted)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .onTapGesture { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        .safeAreaInset(edge: .top, spacing: 0) { TopBar { Color.clear } end: { EmptyView() } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(draft: "start", prompt: "Message Pi…") { text, files, requestId, _ in
                let id = try await start(text, files, requestId)
                waiting = nil
                model.started(in: place?.id)
                await Notifier.askOnce()
                Task { await model.refresh() }
                router.show(.session(id: id, name: text.split(separator: "\n").first.map(String.init) ?? "New session"))
            } footer: {
                ModelButton(target: target).id(target)
            }
        }
    }

    /// Files land in the session they are for, so with some it is made first and written to once they are there. When
    /// one doesn't land, trying again goes on in the session made.
    private func start(_ text: String, _ files: [Attachment], _ requestId: String) async throws -> String {
        let client = model.client
        if files.isEmpty { return try await client.start(in: place?.id, text: text, requestId: requestId, model: model.picked[target]) }
        let id: String
        if let waiting, waiting.place == place?.id {
            id = waiting.id
        } else {
            let line = text.split(separator: "\n").first.map(String.init) ?? files[0].name
            let name = line.count > 60 ? line.prefix(59) + "…" : line
            id = try await client.start(in: place?.id, name: name, text: nil, requestId: requestId, model: model.picked[target])
            waiting = (place?.id, id)
        }
        try await client.send(text, files: files.upload(to: id, client), to: id, requestId: requestId)
        return id
    }
}
