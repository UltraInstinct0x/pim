import SwiftUI

/// The message box's model button: which model answers here, and the way to another.
struct ModelButton: View {
    let target: SessionsModel.ModelTarget
    @Environment(SessionsModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var picks = false

    var body: some View {
        let list = model.models[target]
        Button { picks = true } label: {
            HStack(spacing: 6) {
                Text(list?.chosen?.name ?? (list == nil ? "Model" : "Choose a model")).lineLimit(1)
                if let list, list.chosen?.reasoning == true, let level = list.current?.thinking, level != "off" { Text(level).foregroundStyle(Theme.muted) }
            }
            .font(.pi(.subheadline))
            .padding(.horizontal, 2)
            .frame(minHeight: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model")
        .accessibilityValue(list?.chosen?.name ?? "")
        // Read again on coming back: it may have been changed on the Mac. A failure shows in the picker.
        .task(id: [AnyHashable(target), AnyHashable(phase)]) { if phase == .active { try? await model.loadModels(target) } }
        .sheet(isPresented: $picks) { ModelPicker(target: target) }
    }
}

/// The models Pi offers a session, and how hard the chosen one thinks.
struct ModelPicker: View {
    let target: SessionsModel.ModelTarget
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var error: String?

    private static let levels = ["off", "minimal", "low", "medium", "high", "xhigh", "max"]

    private var list: SessionModelList? { model.models[target] }

    var body: some View {
        NavigationStack {
            List {
                if let error { Notice(text: error) }
                if let list {
                    if let choice = list.current, list.chosen?.reasoning == true, search.isEmpty {
                        Section {
                            Picker("Thinking", selection: thinking(choice)) {
                                ForEach(Self.levels, id: \.self) { Text($0 == "xhigh" ? "Extra high" : $0.capitalized).tag($0) }
                            }
                        } footer: {
                            Text("More thinking takes longer and costs more.")
                        }
                    }
                    ForEach(list.providers) { provider in
                        let models = provider.models.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
                        if !models.isEmpty {
                            Section(provider.name) { ForEach(models) { line($0, provider, list) } }
                        }
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .onCanvas()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .sheetLook()
        .sensoryFeedback(.selection, trigger: list?.current)
        .task {
            do {
                try await model.loadModels(target)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func line(_ option: SessionModelList.Model, _ provider: SessionModelList.Provider, _ list: SessionModelList) -> some View {
        let isChosen = list.current?.provider == provider.id && list.current?.model == option.id
        return Button {
            choose(ModelChoice(provider: provider.id, model: option.id, thinking: list.current?.thinking ?? "medium"))
        } label: {
            HStack {
                Text(option.name)
                Spacer()
                if isChosen { Image(systemName: "checkmark").foregroundStyle(Theme.primary).fontWeight(.semibold) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func thinking(_ choice: ModelChoice) -> Binding<String> {
        Binding { choice.thinking } set: { level in
            var next = choice
            next.thinking = level
            choose(next)
        }
    }

    private func choose(_ choice: ModelChoice) {
        error = nil
        Task {
            do {
                try await model.choose(choice, for: target)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
