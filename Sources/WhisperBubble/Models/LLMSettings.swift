import Foundation

enum LLMProviderKind: String, CaseIterable, Identifiable {
    case azureOpenAI
    case gemini

    var id: String { rawValue }

    var label: String {
        switch self {
        case .azureOpenAI:
            "Azure"
        case .gemini:
            "Gemini"
        }
    }
}

/// Provider selection for the computer-use agent only. Anthropic is a
/// computer-use-only provider: it never participates in dictation/rewrite
/// routing, so it lives in a separate enum instead of LLMProviderKind.
enum ComputerUseProviderKind: String, CaseIterable, Identifiable {
    case azureOpenAI
    case gemini
    case anthropic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .azureOpenAI:
            "Azure"
        case .gemini:
            "Gemini"
        case .anthropic:
            "Claude"
        }
    }

    init(_ provider: LLMProviderKind) {
        switch provider {
        case .azureOpenAI:
            self = .azureOpenAI
        case .gemini:
            self = .gemini
        }
    }
}

enum OpenAIReasoningEffort: String, CaseIterable, Identifiable {
    case none
    case minimal
    case low
    case medium
    case high
    case xhigh

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none:
            "None"
        case .minimal:
            "Minimal"
        case .low:
            "Low"
        case .medium:
            "Medium"
        case .high:
            "High"
        case .xhigh:
            "X-High"
        }
    }

    /// One step down, for routine computer-use turns. Floors at `low`:
    /// current computer-use models (gpt-5.5) reject `minimal`, and routine
    /// turns should keep some reasoning anyway.
    var lowered: OpenAIReasoningEffort {
        switch self {
        case .none, .minimal, .low:
            self
        case .medium:
            .low
        case .high:
            .medium
        case .xhigh:
            .high
        }
    }

    /// One step up, for recovery/verification computer-use turns.
    var raised: OpenAIReasoningEffort {
        switch self {
        case .none:
            .minimal
        case .minimal:
            .low
        case .low:
            .medium
        case .medium:
            .high
        case .high, .xhigh:
            self
        }
    }
}

enum GeminiThinkingLevel: String, CaseIterable, Identifiable {
    case minimal
    case low
    case medium
    case high

    var id: String { rawValue }

    var label: String {
        switch self {
        case .minimal:
            "Minimal"
        case .low:
            "Low"
        case .medium:
            "Medium"
        case .high:
            "High"
        }
    }

    /// One step down, for routine computer-use turns.
    var lowered: GeminiThinkingLevel {
        switch self {
        case .minimal:
            self
        case .low:
            .minimal
        case .medium:
            .low
        case .high:
            .medium
        }
    }

    /// One step up, for recovery/verification computer-use turns.
    var raised: GeminiThinkingLevel {
        switch self {
        case .minimal:
            .low
        case .low:
            .medium
        case .medium, .high:
            .high
        }
    }
}

struct LLMSettings: Equatable {
    var provider: LLMProviderKind
    var azureModelName: String
    var geminiModelName: String
    var computerUseProvider: ComputerUseProviderKind
    var azureComputerUseModelName: String
    var geminiComputerUseModelName: String
    var anthropicComputerUseModelName: String
    var azureComputerUseReasoningEffort: OpenAIReasoningEffort
    var geminiComputerUseThinkingLevel: GeminiThinkingLevel
    var computerUseFullAccess: Bool
    /// When true, providers with a trained computer-use tool interface use it
    /// instead of the generic JSON decision contract.
    var computerUseNativeTools: Bool
    var geminiAPIKey: String
    var anthropicAPIKey: String

    init(
        provider: LLMProviderKind,
        azureModelName: String,
        geminiModelName: String,
        computerUseProvider: ComputerUseProviderKind,
        azureComputerUseModelName: String,
        geminiComputerUseModelName: String,
        anthropicComputerUseModelName: String = LLMSettings.defaultAnthropicComputerUseModelName,
        azureComputerUseReasoningEffort: OpenAIReasoningEffort,
        geminiComputerUseThinkingLevel: GeminiThinkingLevel,
        computerUseFullAccess: Bool,
        computerUseNativeTools: Bool = LLMSettings.defaultComputerUseNativeTools,
        geminiAPIKey: String,
        anthropicAPIKey: String = ""
    ) {
        self.provider = provider
        self.azureModelName = azureModelName
        self.geminiModelName = geminiModelName
        self.computerUseProvider = computerUseProvider
        self.azureComputerUseModelName = azureComputerUseModelName
        self.geminiComputerUseModelName = geminiComputerUseModelName
        self.anthropicComputerUseModelName = anthropicComputerUseModelName
        self.azureComputerUseReasoningEffort = azureComputerUseReasoningEffort
        self.geminiComputerUseThinkingLevel = geminiComputerUseThinkingLevel
        self.computerUseFullAccess = computerUseFullAccess
        self.computerUseNativeTools = computerUseNativeTools
        self.geminiAPIKey = geminiAPIKey
        self.anthropicAPIKey = anthropicAPIKey
    }

    static let defaultAzureModelName = "gpt-5.4-nano"
    static let defaultGeminiModelName = "gemini-3.1-flash-lite"
    static let defaultAzureComputerUseModelName = "gpt-5.5"
    static let defaultGeminiComputerUseModelName = "gemini-3.5-flash"
    static let defaultAnthropicComputerUseModelName = "claude-sonnet-5"
    static let defaultAzureComputerUseReasoningEffort: OpenAIReasoningEffort = .medium
    static let defaultGeminiComputerUseThinkingLevel: GeminiThinkingLevel = .medium
    static let defaultComputerUseFullAccess = false
    static let defaultComputerUseNativeTools = true
}

enum LLMSettingsStore {
    private static let providerKey = "WhisperBubble.llm.provider"
    private static let azureModelKey = "WhisperBubble.llm.azureModel"
    private static let geminiModelKey = "WhisperBubble.llm.geminiModel"
    private static let computerUseProviderKey = "WhisperBubble.llm.computerUse.provider"
    private static let azureComputerUseModelKey = "WhisperBubble.llm.computerUse.azureModel"
    private static let geminiComputerUseModelKey = "WhisperBubble.llm.computerUse.geminiModel"
    private static let azureComputerUseReasoningEffortKey = "WhisperBubble.llm.computerUse.azureReasoningEffort"
    private static let geminiComputerUseThinkingLevelKey = "WhisperBubble.llm.computerUse.geminiThinkingLevel"
    private static let computerUseFullAccessKey = "WhisperBubble.llm.computerUse.fullAccess"
    private static let anthropicComputerUseModelKey = "WhisperBubble.llm.computerUse.anthropicModel"
    private static let computerUseNativeToolsKey = "WhisperBubble.llm.computerUse.nativeTools"
    private static let geminiAPIKeyAccount = "gemini-api-key"
    private static let anthropicAPIKeyAccount = "anthropic-api-key"

    static func load() -> LLMSettings {
        let defaults = UserDefaults.standard
        let providerValue = defaults.string(forKey: providerKey) ?? LLMProviderKind.azureOpenAI.rawValue
        let provider = LLMProviderKind(rawValue: providerValue) ?? .azureOpenAI
        let azureModel = defaults.string(forKey: azureModelKey)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            ?? LLMSettings.defaultAzureModelName
        let geminiModel = defaults.string(forKey: geminiModelKey)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            ?? LLMSettings.defaultGeminiModelName
        // Stored values predating ComputerUseProviderKind share LLMProviderKind
        // raw values, so old defaults decode unchanged.
        let computerUseProviderValue = defaults.string(forKey: computerUseProviderKey)
            ?? provider.rawValue
        let computerUseProvider = ComputerUseProviderKind(rawValue: computerUseProviderValue)
            ?? ComputerUseProviderKind(provider)
        let azureComputerUseModel = defaults.string(forKey: azureComputerUseModelKey)
            .flatMap { sanitizedAzureComputerUseModel($0) }
            ?? LLMSettings.defaultAzureComputerUseModelName
        let geminiComputerUseModel = defaults.string(forKey: geminiComputerUseModelKey)
            .flatMap { sanitizedGeminiComputerUseModel($0) }
            ?? LLMSettings.defaultGeminiComputerUseModelName
        let azureReasoningEffort = defaults.string(forKey: azureComputerUseReasoningEffortKey)
            .flatMap(OpenAIReasoningEffort.init(rawValue:))
            ?? LLMSettings.defaultAzureComputerUseReasoningEffort
        let geminiThinkingLevel = defaults.string(forKey: geminiComputerUseThinkingLevelKey)
            .flatMap(GeminiThinkingLevel.init(rawValue:))
            ?? LLMSettings.defaultGeminiComputerUseThinkingLevel
        let computerUseFullAccess = defaults.object(forKey: computerUseFullAccessKey) == nil
            ? LLMSettings.defaultComputerUseFullAccess
            : defaults.bool(forKey: computerUseFullAccessKey)
        let anthropicComputerUseModel = defaults.string(forKey: anthropicComputerUseModelKey)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            ?? LLMSettings.defaultAnthropicComputerUseModelName
        let computerUseNativeTools = defaults.object(forKey: computerUseNativeToolsKey) == nil
            ? LLMSettings.defaultComputerUseNativeTools
            : defaults.bool(forKey: computerUseNativeToolsKey)

        return LLMSettings(
            provider: provider,
            azureModelName: azureModel,
            geminiModelName: geminiModel,
            computerUseProvider: computerUseProvider,
            azureComputerUseModelName: azureComputerUseModel,
            geminiComputerUseModelName: geminiComputerUseModel,
            anthropicComputerUseModelName: anthropicComputerUseModel,
            azureComputerUseReasoningEffort: azureReasoningEffort,
            geminiComputerUseThinkingLevel: geminiThinkingLevel,
            computerUseFullAccess: computerUseFullAccess,
            computerUseNativeTools: computerUseNativeTools,
            geminiAPIKey: KeychainSecretStore.string(for: geminiAPIKeyAccount),
            anthropicAPIKey: KeychainSecretStore.string(for: anthropicAPIKeyAccount)
        )
    }

    static func save(_ settings: LLMSettings) {
        let defaults = UserDefaults.standard
        defaults.set(settings.provider.rawValue, forKey: providerKey)
        defaults.set(settings.azureModelName, forKey: azureModelKey)
        defaults.set(settings.geminiModelName, forKey: geminiModelKey)
        defaults.set(settings.computerUseProvider.rawValue, forKey: computerUseProviderKey)
        defaults.set(
            sanitizedAzureComputerUseModel(settings.azureComputerUseModelName)
                ?? LLMSettings.defaultAzureComputerUseModelName,
            forKey: azureComputerUseModelKey
        )
        defaults.set(
            sanitizedGeminiComputerUseModel(settings.geminiComputerUseModelName)
                ?? LLMSettings.defaultGeminiComputerUseModelName,
            forKey: geminiComputerUseModelKey
        )
        defaults.set(settings.azureComputerUseReasoningEffort.rawValue, forKey: azureComputerUseReasoningEffortKey)
        defaults.set(settings.geminiComputerUseThinkingLevel.rawValue, forKey: geminiComputerUseThinkingLevelKey)
        defaults.set(settings.computerUseFullAccess, forKey: computerUseFullAccessKey)
        defaults.set(
            settings.anthropicComputerUseModelName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty
                ?? LLMSettings.defaultAnthropicComputerUseModelName,
            forKey: anthropicComputerUseModelKey
        )
        defaults.set(settings.computerUseNativeTools, forKey: computerUseNativeToolsKey)
        KeychainSecretStore.setString(settings.geminiAPIKey, for: geminiAPIKeyAccount)
        KeychainSecretStore.setString(settings.anthropicAPIKey, for: anthropicAPIKeyAccount)
    }

    private static func sanitizedAzureComputerUseModel(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned == "gpt-5.5-2026-04-24" {
            return LLMSettings.defaultAzureComputerUseModelName
        }
        return cleaned
    }

    private static func sanitizedGeminiComputerUseModel(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let lowercased = cleaned.lowercased()
        if lowercased.hasPrefix("gemini-2.") || lowercased == "gemini-3.1-flash-lite" {
            return LLMSettings.defaultGeminiComputerUseModelName
        }
        return cleaned
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
