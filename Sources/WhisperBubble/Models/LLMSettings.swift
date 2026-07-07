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
    var computerUseProvider: LLMProviderKind
    var azureComputerUseModelName: String
    var geminiComputerUseModelName: String
    var azureComputerUseReasoningEffort: OpenAIReasoningEffort
    var geminiComputerUseThinkingLevel: GeminiThinkingLevel
    var computerUseFullAccess: Bool
    var geminiAPIKey: String

    static let defaultAzureModelName = "gpt-5.4-nano"
    static let defaultGeminiModelName = "gemini-3.1-flash-lite"
    static let defaultAzureComputerUseModelName = "gpt-5.5"
    static let defaultGeminiComputerUseModelName = "gemini-3.5-flash"
    static let defaultAzureComputerUseReasoningEffort: OpenAIReasoningEffort = .medium
    static let defaultGeminiComputerUseThinkingLevel: GeminiThinkingLevel = .medium
    static let defaultComputerUseFullAccess = false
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
    private static let geminiAPIKeyAccount = "gemini-api-key"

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
        let computerUseProviderValue = defaults.string(forKey: computerUseProviderKey)
            ?? provider.rawValue
        let computerUseProvider = LLMProviderKind(rawValue: computerUseProviderValue) ?? provider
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

        return LLMSettings(
            provider: provider,
            azureModelName: azureModel,
            geminiModelName: geminiModel,
            computerUseProvider: computerUseProvider,
            azureComputerUseModelName: azureComputerUseModel,
            geminiComputerUseModelName: geminiComputerUseModel,
            azureComputerUseReasoningEffort: azureReasoningEffort,
            geminiComputerUseThinkingLevel: geminiThinkingLevel,
            computerUseFullAccess: computerUseFullAccess,
            geminiAPIKey: KeychainSecretStore.string(for: geminiAPIKeyAccount)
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
        KeychainSecretStore.setString(settings.geminiAPIKey, for: geminiAPIKeyAccount)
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
