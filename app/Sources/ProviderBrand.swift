import Foundation

/// The brand marks Pim carries for model makers and providers: one asset per case, `ProviderLogo-<rawValue>` in the
/// asset catalog (monochrome vector, drawn as a template so it follows the text's colour in either canvas).
///
/// The glyphs come from LobeHub Icons (https://github.com/lobehub/lobe-icons, MIT) — see `NOTICE.md`; their names and
/// marks belong to their owners. A brand not listed here falls back to the maker's initials.
enum ProviderBrand: String, CaseIterable {
    case openai
    case anthropic
    case claude
    case gemini
    case google
    case googlecloud
    case xai
    case grok
    case deepseek
    case openrouter
    case opencode
    case mistral
    case ollama
    case groq
    case meta
    case qwen
    case kimi
    case moonshot
    case zai
    case minimax
    case cerebras
    case together
    case fireworks
    case cohere
    case perplexity
    case huggingface
    case nvidia
    case copilot
    case bedrock
    case azure
    case alibaba
    case antgroup
    case vercel

    var asset: String { "ProviderLogo-\(rawValue)" }
}

extension ProviderBrand {
    /// The maker of a model: its own mark when the id or name tells whose it is, so a Claude model served through
    /// OpenRouter or OpenCode Go shows Claude's mark, not the router's.
    ///
    /// Read from the id first (`anthropic/claude-opus-5`, `~anthropic/claude-fable-latest`, `x-ai/grok-4.7`,
    /// `claude-haiku-5-5`, `deepseek-v4.1-flash`), then from a router's display name (`Anthropic: Claude Opus 5`).
    static func forModel(_ model: SessionModelList.Model) -> ProviderBrand? {
        forModel(id: model.id, name: model.name)
    }

    static func forModel(id: String, name: String) -> ProviderBrand? {
        var bare = id.lowercased()
        // Router spellings: latest aliases ("~anthropic/…") and variants tagged after a colon ("…:batch", "…:tee").
        while bare.hasPrefix("~") { bare.removeFirst() }
        if let colon = bare.firstIndex(of: ":") { bare = String(bare[..<colon]) }
        if let slash = bare.firstIndex(of: "/") {
            let vendor = String(bare[..<slash])
            if let brand = forVendor(vendor) { return brand }
            bare = String(bare[bare.index(after: slash)...])
        }
        if let brand = keyword(bare) { return brand }
        let lowerName = name.lowercased()
        if let colon = lowerName.firstIndex(of: ":") {
            if let brand = forMaker(String(lowerName[..<colon])) { return brand }
        }
        return keyword(lowerName)
    }

    /// The mark of the provider that serves a model. The API sends provider ids that are workspace ids (UUIDs) for
    /// configured providers, so the name carries the brand; a slug-like id works when the name says nothing.
    static func forProvider(id: String, name: String) -> ProviderBrand? {
        forProviderText(name) ?? forProviderText(id)
    }

    private static func forVendor(_ vendor: String) -> ProviderBrand? {
        switch vendor {
        case "anthropic": .claude
        case "openai": .openai
        case "google": .gemini
        case "x-ai", "xai": .grok
        case "deepseek": .deepseek
        case "mistralai", "mistral": .mistral
        case "meta-llama", "meta": .meta
        case "qwen", "alibaba": .qwen
        case "moonshotai", "moonshot": .kimi
        case "minimax": .minimax
        case "z-ai", "zai", "zhipu": .zai
        case "perplexity": .perplexity
        case "cohere": .cohere
        case "nvidia": .nvidia
        case "openrouter": .openrouter
        case "opencode": .opencode
        case "cerebras": .cerebras
        case "together": .together
        case "fireworks": .fireworks
        case "huggingface": .huggingface
        default: nil
        }
    }

    /// A maker's name before the colon in a router's display name ("Anthropic: Claude Opus 5").
    private static func forMaker(_ maker: String) -> ProviderBrand? {
        let s = maker.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("anthropic") || s.contains("claude") { return .claude }
        if s.contains("xai") || s.contains("x.ai") || s.contains("x-ai") || s.contains("grok") { return .grok }
        if s.contains("google") || s.contains("gemini") { return .gemini }
        if s.contains("openai") || s.contains("chatgpt") || s.contains("gpt") { return .openai }
        if s.contains("meta") || s.contains("llama") { return .meta }
        if s.contains("moonshot") || s.contains("kimi") { return .kimi }
        if s.contains("alibaba") || s.contains("qwen") { return .qwen }
        return keyword(s)
    }

    /// Brand words as model ids and plain provider names carry them.
    private static func keyword(_ text: String) -> ProviderBrand? {
        guard !text.isEmpty else { return nil }
        if text.contains("claude") { return .claude }
        if text.contains("anthropic") { return .anthropic }
        if text.contains("openrouter") { return .openrouter }
        if text.contains("opencode") { return .opencode }
        if text.contains("deepseek") { return .deepseek }
        if text.contains("gemini") || text.contains("gemma") || text.contains("nano-banana") { return .gemini }
        if text.contains("grok") { return .grok }
        if text.contains("gpt") || text.contains("openai") || text.contains("chatgpt") || text.contains("codex") {
            return .openai
        }
        if text.contains("llama") || text.contains("meta-") { return .meta }
        if text.contains("mistral") || text.contains("mixtral") || text.contains("codestral")
            || text.contains("magistral") || text.contains("devstral") || text.contains("pixtral") {
            return .mistral
        }
        if text.contains("qwen") || text.contains("qwq") { return .qwen }
        if text.contains("kimi") { return .kimi }
        if text.contains("moonshot") { return .moonshot }
        if text.contains("minimax") { return .minimax }
        if text.contains("glm") || text.contains("zhipu") || text.contains("z.ai") { return .zai }
        if text.contains("nemotron") || text.contains("nvidia") { return .nvidia }
        if text.contains("sonar") || text.contains("perplexity") { return .perplexity }
        if text.contains("command-r") || text.contains("cohere") { return .cohere }
        if text.contains("hugging") { return .huggingface }
        if tokens(text).contains(where: { ["o1", "o3", "o4", "o5"].contains($0) }) { return .openai }
        return nil
    }

    private static func forProviderText(_ text: String) -> ProviderBrand? {
        let s = text.lowercased()
        guard !s.isEmpty else { return nil }
        if s.contains("openrouter") || s.contains("open router") { return .openrouter }
        if s.contains("opencode") || s.contains("open code") { return .opencode }
        if s.contains("grok") { return .grok }
        if s.contains("xai") || s.contains("x.ai") || s.contains("x-ai") { return .xai }
        if s.contains("anthropic") { return .anthropic }
        if s.contains("claude") { return .claude }
        if s.contains("codex") || s.contains("openai") || s.contains("open ai") || s.contains("chatgpt") {
            return .openai
        }
        if s.contains("vertex") { return .googlecloud }
        if s.contains("google") || s.contains("gemini") { return .gemini }
        if s.contains("deepseek") { return .deepseek }
        if s.contains("mistral") { return .mistral }
        if s.contains("ollama") { return .ollama }
        if s.contains("groq") { return .groq }
        if s.contains("llama") || s.contains("meta") { return .meta }
        if s.contains("qwen") || s.contains("alibaba") { return .qwen }
        if s.contains("kimi") { return .kimi }
        if s.contains("moonshot") { return .moonshot }
        if s.contains("minimax") { return .minimax }
        if s.contains("z.ai") || s.contains("zai") || s.contains("z-ai") || s.contains("zhipu") { return .zai }
        if s.contains("cerebras") { return .cerebras }
        if s.contains("together") { return .together }
        if s.contains("fireworks") { return .fireworks }
        if s.contains("cohere") { return .cohere }
        if s.contains("perplexity") { return .perplexity }
        if s.contains("hugging") { return .huggingface }
        if s.contains("nvidia") { return .nvidia }
        if s.contains("copilot") || s.contains("github") { return .copilot }
        if s.contains("bedrock") || s.contains("amazon") { return .bedrock }
        if s.contains("azure") { return .azure }
        if s.contains("ant ling") || s.contains("ant-ling") || s.contains("antgroup") { return .antgroup }
        if s.contains("vercel") { return .vercel }
        return nil
    }

    private static func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
}
