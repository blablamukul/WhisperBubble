import Foundation
struct RewriteRequest: Equatable {
    let mode: DictationMode
    let spokenText: String
    let selectedText: String?
    let appName: String?
    let bundleIdentifier: String?
    var vocabularyHints: [String] = []
}

struct RewriteResponse: Equatable {
    let text: String
}

struct TranscriptRepairRequest: Equatable {
    let rawTranscript: String
    let languageCode: String?
    let commandWord: String
    let vocabularyHints: [String]
}

struct TranscriptRepairResponse: Equatable {
    let text: String
}

struct FormFieldCandidateDescriptor: Equatable {
    let id: Int
    let label: String
    let role: String
    let valuePreview: String?
    let frameDescription: String?
    let nearbyText: [String]
    let isSettable: Bool
}

struct FormFillRequest: Equatable {
    let rawTranscript: String
    let commandWord: String
    let visibleFields: [FormFieldCandidateDescriptor]
    let appName: String?
    let bundleIdentifier: String?
}

struct FormFillAssignment: Equatable {
    let fieldID: Int
    let label: String
    let value: String
}

struct FormFillPlan: Equatable {
    let fields: [FormFillAssignment]
}

struct ComputerUseControlDescriptor: Equatable {
    let id: Int
    let label: String
    let role: String
    let valuePreview: String?
    let frameDescription: String?
    let nearbyText: [String]
    let isSettable: Bool
    let actions: [String]
}

struct ComputerUseRequest: Equatable {
    let rawTranscript: String
    let commandWord: String
    let visibleControls: [ComputerUseControlDescriptor]
    let appName: String?
    let bundleIdentifier: String?
}

struct ComputerUseStep: Equatable {
    let action: String
    let controlID: Int
    let label: String
    let value: String
    let key: String
    let direction: String
}

struct ComputerUsePlan: Equatable {
    let steps: [ComputerUseStep]
}

struct ComputerUseGoalExtractionRequest: Equatable {
    let rawTranscript: String
    let commandWord: String
    let appName: String?
    let bundleIdentifier: String?
}

struct LastInsertRevisionRequest: Equatable {
    let instruction: String
    let previousText: String
    let forceRevision: Bool
    let commandWord: String
    let appName: String?
    let bundleIdentifier: String?
}

struct LastInsertRevisionResponse: Equatable {
    let shouldRevise: Bool
    let text: String
}

final class LLMService: @unchecked Sendable {
    private let settings: LLMSettings
    private let codexConfig: CodexProxyConfig

    init(settings: LLMSettings, codexConfig: CodexProxyConfig) {
        self.settings = settings
        self.codexConfig = codexConfig
    }

    func rewrite(_ request: RewriteRequest) async throws -> RewriteResponse {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .rewrite(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
                .rewrite(request)
        }
    }

    func repairTranscriptScript(_ request: TranscriptRepairRequest) async throws -> TranscriptRepairResponse {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .repairTranscriptScript(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
                .repairTranscriptScript(request)
        }
    }

    func planFormFill(_ request: FormFillRequest) async throws -> FormFillPlan {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .planFormFill(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .planFormFill(request)
        }
    }

    func planComputerUse(_ request: ComputerUseRequest) async throws -> ComputerUsePlan {
        switch settings.computerUseProvider {
        case .anthropic:
            throw LLMServiceError.invalidConfiguration(
                "Claude computer use runs through the agent loop; legacy plan mode is unsupported."
            )
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureComputerUseModelName,
                computerUseReasoningEffort: settings.azureComputerUseReasoningEffort
            )
            .planComputerUse(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiComputerUseModelName,
                apiKey: settings.geminiAPIKey,
                computerUseThinkingLevel: settings.geminiComputerUseThinkingLevel
            )
            .planComputerUse(request)
        }
    }

    func nextComputerUseAgentDecision(_ request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision {
        switch settings.computerUseProvider {
        case .anthropic:
            return try await AnthropicComputerUseJSONClient(
                modelName: settings.anthropicComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAnthropicComputerUseModelName,
                apiKey: settings.anthropicAPIKey
            )
            .nextComputerUseAgentDecision(request)
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureComputerUseModelName,
                computerUseReasoningEffort: settings.azureComputerUseReasoningEffort
            )
            .nextComputerUseAgentDecision(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiComputerUseModelName,
                apiKey: settings.geminiAPIKey,
                computerUseThinkingLevel: settings.geminiComputerUseThinkingLevel
            )
            .nextComputerUseAgentDecision(request)
        }
    }

    func finalizeComputerUseResult(_ request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        switch settings.computerUseProvider {
        case .anthropic:
            return try await AnthropicComputerUseJSONClient(
                modelName: settings.anthropicComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAnthropicComputerUseModelName,
                apiKey: settings.anthropicAPIKey
            )
            .finalizeComputerUseResult(request)
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureComputerUseModelName,
                computerUseReasoningEffort: settings.azureComputerUseReasoningEffort
            )
            .finalizeComputerUseResult(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiComputerUseModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiComputerUseModelName,
                apiKey: settings.geminiAPIKey,
                computerUseThinkingLevel: settings.geminiComputerUseThinkingLevel
            )
            .finalizeComputerUseResult(request)
        }
    }

    func extractComputerUseGoalState(_ request: ComputerUseGoalExtractionRequest) async throws -> ComputerUseGoalState {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .extractComputerUseGoalState(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .extractComputerUseGoalState(request)
        }
    }

    func routeIntent(_ request: IntentRouteRequest) async throws -> IntentDecision {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .routeIntent(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .routeIntent(request)
        }
    }

    func reviseLastInsert(_ request: LastInsertRevisionRequest) async throws -> LastInsertRevisionResponse {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .reviseLastInsert(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .reviseLastInsert(request)
        }
    }

    func answer(_ request: AskRequest) async throws -> AskResponse {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .answer(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .answer(request)
        }
    }

    func answerStreaming(
        _ request: AskRequest,
        onToken: @Sendable @escaping (String) async -> Void
    ) async throws -> AskResponse {
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .answerStreaming(request, onToken: onToken)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .answerStreaming(request, onToken: onToken)
        }
    }

    func test() async throws -> String {
        let response = try await rewrite(
            RewriteRequest(
                mode: .polished,
                spokenText: "quick test please rewrite this as a short friendly sentence",
                selectedText: nil,
                appName: "WhisperBubble",
                bundleIdentifier: "com.mukul.WhisperBubble"
            )
        )
        return response.text
    }

    func testComputerUseAgent() async throws -> String {
        let observation = ComputerUseObservation(
            turnIndex: 0,
            capturedAt: Date(),
            appName: "WhisperBubble",
            bundleIdentifier: "com.mukul.WhisperBubble",
            windowTitle: "Health Check",
            focusedElementID: 1,
            controls: [
                ComputerUseControlDescriptor(
                    id: 1,
                    label: "Cancel",
                    role: "AXButton",
                    valuePreview: nil,
                    frameDescription: "x:0 y:0 w:80 h:28",
                    nearbyText: ["Health Check"],
                    isSettable: false,
                    actions: ["AXPress"]
                )
            ],
            nodes: [
                ComputerUseAccessibilityNode(
                    id: 1,
                    parentID: nil,
                    depth: 0,
                    role: "AXButton",
                    label: "Cancel",
                    title: "Cancel",
                    placeholder: "",
                    valuePreview: nil,
                    frameDescription: "x:0 y:0 w:80 h:28",
                    isFocused: true,
                    isSelected: false,
                    isHidden: false,
                    isSettable: false,
                    actions: ["AXPress"]
                )
            ],
            visibleText: ["Cancel", "Health Check"],
            screenshot: nil,
            diff: .empty
        )
        let decision = try await nextComputerUseAgentDecision(
            ComputerUseAgentProviderRequest(
                goal: "press cancel computer bubble",
                commandWord: "bubble",
                turnIndex: 0,
                maxTurns: 1,
                appContext: AppContext(
                    name: "WhisperBubble",
                    bundleIdentifier: "com.mukul.WhisperBubble",
                    processIdentifier: nil
                ),
                observation: observation,
                previousActionResult: nil
            )
        )

        switch decision.kind {
        case .actions:
            return "CU \(decision.actions.first?.previewLine ?? "OK")"
        case .done:
            return decision.summary.nilIfEmpty ?? "CU OK"
        case .askUser:
            return decision.question.nilIfEmpty ?? "CU OK"
        case .failed:
            return decision.reason.nilIfEmpty ?? decision.summary.nilIfEmpty ?? "CU reachable"
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
