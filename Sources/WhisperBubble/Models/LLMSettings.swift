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

struct LLMSettings: Equatable {
    var provider: LLMProviderKind
    var azureModelName: String
    var geminiModelName: String
    var geminiAPIKey: String

    static let defaultAzureModelName = "gpt-5.4-nano"
    static let defaultGeminiModelName = "gemini-3.1-flash-lite"
}

enum LLMSettingsStore {
    private static let providerKey = "WhisperBubble.llm.provider"
    private static let azureModelKey = "WhisperBubble.llm.azureModel"
    private static let geminiModelKey = "WhisperBubble.llm.geminiModel"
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

        return LLMSettings(
            provider: provider,
            azureModelName: azureModel,
            geminiModelName: geminiModel,
            geminiAPIKey: KeychainSecretStore.string(for: geminiAPIKeyAccount)
        )
    }

    static func save(_ settings: LLMSettings) {
        let defaults = UserDefaults.standard
        defaults.set(settings.provider.rawValue, forKey: providerKey)
        defaults.set(settings.azureModelName, forKey: azureModelKey)
        defaults.set(settings.geminiModelName, forKey: geminiModelKey)
        KeychainSecretStore.setString(settings.geminiAPIKey, for: geminiAPIKeyAccount)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
