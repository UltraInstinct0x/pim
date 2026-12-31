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
            HStack(spacing: 4) {
                Text(list?.chosen?.name ?? (list == nil ? "Model" : "Choose a model")).lineLimit(1)
                Image(systemName: "chevron.down").font(.pi(.caption2).weight(.semibold))
            }
            .font(.pi(.subheadline))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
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

/// The model at rest: one small button on the right of the composer, the provider's mark and the level of thinking.
/// A tap opens the same picker the full button does.
struct ModelMark: View {
    let target: SessionsModel.ModelTarget
    @Environment(SessionsModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var picks = false

    var body: some View {
        let list = model.models[target]
        let chosen = list?.chosen
        let provider = list?.providers.first { $0.id == list?.current?.provider }
        Button { picks = true } label: {
            HStack(spacing: 4) {
                ProviderMark(provider: provider)
                if let level = list?.current?.thinking, level != "off", chosen?.reasoning == true {
                    Image(systemName: "brain").font(.pi(.caption2)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model")
        .accessibilityValue(chosen?.name ?? "")
        .task(id: [AnyHashable(target), AnyHashable(phase)]) { if phase == .active { try? await model.loadModels(target) } }
        .sheet(isPresented: $picks) { ModelPicker(target: target) }
    }
}

/// A model maker's mark, short enough for a button: the common ones get an SF Symbol or their initials.
struct ProviderMark: View {
    let provider: SessionModelList.Provider?

    private static let marks: [String: String] = [
        "anthropic": "a.square.fill",
        "claude": "a.square.fill",
        "openai": "o.square.fill",
        "openai-codex": "o.square.fill",
        "google": "g.square.fill",
        "gemini": "g.square.fill",
        "xai": "x.square.fill",
        "grok": "x.square.fill",
        "deepseek": "d.square.fill",
        "mistral": "m.square.fill",
        "openrouter": "r.square.fill",
        "groq": "q.square.fill",
        "ollama": "l.square.fill",
    ]

    var body: some View {
        Group {
            if let provider, let symbol = mark(for: provider) {
                if symbol.hasPrefix("system:") {
                    Image(systemName: String(symbol.dropFirst(7)))
                        .font(.pi(.body).weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text(symbol)
                        .font(.pi(.subheadline).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "cpu").font(.pi(.body)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 24, height: 24)
    }

    /// `system:` a symbol; anything else the mark's letters.
    private func mark(for provider: SessionModelList.Provider) -> String? {
        let key = provider.id.lowercased()
        let name = provider.name.lowercased()
        for (needle, symbol) in Self.marks where key.contains(needle) || name.contains(needle) {
            return "system:\(symbol)"
        }
        let letters = provider.name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).prefix(2).compactMap(\.first)
        return letters.isEmpty ? nil : String(letters).uppercased()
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
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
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
                if isChosen { Image(systemName: "checkmark").foregroundStyle(Pixel.blue).fontWeight(.semibold) }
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
