import SwiftUI

/// The message box's model button: which model answers here, and the way to another.
struct ModelButton: View {
    let target: SessionsModel.ModelTarget
    let compact: Bool
    @Environment(SessionsModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var picks = false

    var body: some View {
        let list = model.models[target]
        let name = list?.chosen?.name ?? (list == nil ? "Model" : "Choose a model")
        Button { picks = true } label: {
            HStack(spacing: 5) {
                ProviderMark(provider: list?.provider, model: list?.chosen)
                if !compact {
                    Text(name).lineLimit(1)
                    if let hint = list?.thinkingHint {
                        Text("· \(hint)")
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
            .font(.pi(.subheadline))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model")
        .accessibilityValue([list?.chosen?.name, list?.thinkingHint].compactMap { $0 }.joined(separator: ", "))
        // Read again on coming back: it may have been changed on the Mac. A failure shows in the picker.
        .task(id: [AnyHashable(target), AnyHashable(phase)]) { if phase == .active { try? await model.loadModels(target) } }
        .sheet(isPresented: $picks) { ModelPicker(target: target) }
    }
}

/// A model maker's mark, small enough for the composer's resting button and the picker's rows: the model's own maker
/// logo when the model is known (so a Claude model on OpenRouter shows Claude's mark), else the provider's, and the
/// maker's initials (or a generic chip) when Pim has no logo for either.
struct ProviderMark: View {
    let provider: SessionModelList.Provider?
    var model: SessionModelList.Model?
    var side: CGFloat = 24

    var body: some View {
        Group {
            if let brand {
                Image(brand.asset)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .padding(side * 0.17)
            } else if let initials {
                Text(initials)
                    .font(side < 24 ? .pi(.caption2).weight(.bold) : .pi(.caption).weight(.bold))
            } else {
                Image(systemName: "cpu")
                    .font(.pi(.caption))
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: side, height: side)
        .background(.fill.tertiary, in: .rect(cornerRadius: side * 0.29))
        .accessibilityHidden(true)
    }

    /// Whose mark it is: the model's maker first, then the provider's.
    private var brand: ProviderBrand? {
        if let model, let made = ProviderBrand.forModel(model) { return made }
        guard let provider else { return nil }
        return ProviderBrand.forProvider(id: provider.id, name: provider.name)
    }

    /// Up to two letters of the maker's name: "A" for Anthropic, "OC" for OpenAI Codex.
    private var initials: String? {
        guard let provider else { return nil }
        let name = provider.name.isEmpty ? provider.id : provider.name
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.prefix(2).compactMap { $0.first }
        guard !letters.isEmpty else { return nil }
        return String(letters).uppercased()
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
                            Section {
                                ForEach(models) { line($0, provider, list) }
                            } header: {
                                HStack(spacing: 6) {
                                    ProviderMark(provider: provider, side: 18)
                                    Text(provider.name)
                                }
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            }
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
            HStack(spacing: 10) {
                ProviderMark(provider: provider, model: option, side: 22)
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
