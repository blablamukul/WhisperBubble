import CoreGraphics
import Foundation
import OSLog

private let nativeComputerUseLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "ComputerUseNativeTools"
)

// MARK: - Provider selection

/// Chooses the computer-use provider implementation for one agent run.
/// Providers with a trained computer-use tool interface get a native adapter;
/// everything else stays on the generic JSON decision contract. The loop keeps
/// ownership of observation, risk, approval, execution, and traces either way.
enum ComputerUseProviderSelector {
    @MainActor
    static func makeProvider(
        settings: LLMSettings,
        codexConfig: CodexProxyConfig
    ) -> any ComputerUseAgentProvider {
        // Claude is native-only: there is no non-tool Anthropic path in the
        // generic JSON provider, so the toggle does not apply to it.
        if settings.computerUseProvider == .anthropic {
            return AnthropicNativeComputerUseProvider(settings: settings)
        }

        guard settings.computerUseNativeTools else {
            return GenericJSONComputerUseAgentProvider(settings: settings, codexConfig: codexConfig)
        }

        switch settings.computerUseProvider {
        case .anthropic:
            return AnthropicNativeComputerUseProvider(settings: settings)
        case .azureOpenAI:
            let model = settings.azureComputerUseModelName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard usesNativeOpenAIComputerUseTool(model) else {
                return GenericJSONComputerUseAgentProvider(settings: settings, codexConfig: codexConfig)
            }
            return OpenAINativeComputerUseProvider(settings: settings, codexConfig: codexConfig)
        case .gemini:
            let model = settings.geminiComputerUseModelName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard usesNativeGeminiComputerUseTool(model) else {
                return GenericJSONComputerUseAgentProvider(settings: settings, codexConfig: codexConfig)
            }
            return GeminiNativeComputerUseProvider(settings: settings)
        }
    }

    /// OpenAI's trained computer-use interface is only exposed by dedicated
    /// computer-use model deployments; regular GPT deployments keep the
    /// generic JSON contract.
    static func usesNativeOpenAIComputerUseTool(_ modelName: String) -> Bool {
        modelName.lowercased().contains("computer-use")
    }

    /// Computer use is a built-in tool from Gemini 3.5 Flash onward; the older
    /// dedicated preview model also supports it.
    static func usesNativeGeminiComputerUseTool(_ modelName: String) -> Bool {
        let name = modelName.lowercased()
        if name.contains("computer-use") {
            return true
        }
        guard let versionText = name.split(separator: "-").dropFirst().first,
              let version = Double(versionText)
        else {
            return false
        }
        return name.hasPrefix("gemini-") && version >= 3.5
    }
}

// MARK: - Shared native context

let computerUseNativeToolSystemPrompt = """
You control a macOS desktop for WhisperBubble, a voice assistant, using your computer tool.
The screenshot may contain small numbered badges at the top-left corner of interactive controls; each number is that control's element id in the accompanying context. Use the badges to ground your clicks precisely, and click inside the badged control, not on empty space.
The context text lists the user's goal, extracted goal_state constraints, prior turns, and interactive controls. Treat goal_state as the source of truth: before finishing, verify each constraint against the current screenshot and context.
The host app executes your actions, enforces risk approval, and re-observes after UI mutations. If a step is sensitive (send, submit, delete, pay, credentials), still take the action; the app pauses for user approval before executing it.
Never control the WhisperBubble app itself.
Keep steps small and verify outcomes: after an action, check the next screenshot for the intended change instead of assuming success.
For autocomplete, identity, or people-picker fields: typing alone does not assign a value. Commit the highlighted suggestion with the down-arrow key followed by return, then verify the field shows the resolved value (for example the person's full display name) and the dropdown has closed before saving.
When the task is complete, reply with a short plain-text summary of the outcome (no tool call). If the task produced information the user asked for, include the key facts in that summary.
If you are blocked and need the user's input, reply with a single direct question ending in a question mark (no tool call).
"""

enum ComputerUseNativeContextBuilder {
    /// Compact per-turn context shared by all native adapters. Native models
    /// act from the screenshot; this text carries the goal contract, trajectory
    /// memory, and the badge → control legend.
    static func contextText(for request: ComputerUseAgentProviderRequest) -> String {
        var payload: [String: Any] = [
            "goal": request.goal,
            "goal_state": request.goalState.dictionaryValue(observation: request.observation),
            "turn_index": request.turnIndex,
            "max_turns": request.maxTurns,
            "app": [
                "name": request.observation.appName ?? "",
                "window_title": request.observation.windowTitle ?? ""
            ]
        ]
        if let routinePrior = request.routinePrior {
            payload["routine_prior"] = routinePrior
        }
        if !request.turnHistory.isEmpty {
            payload["previous_turns"] = request.turnHistory
        }
        if let result = request.previousActionResult {
            payload["previous_action_result"] = result.summary
        }
        let legend = controlLegend(for: request.observation)
        if !legend.isEmpty {
            payload["controls"] = legend
        }
        return markdownJSON(payload)
    }

    /// Badge legend: element id → short description for the controls that are
    /// marked on the screenshot.
    static func controlLegend(for observation: ComputerUseObservation, limit: Int = 48) -> [String] {
        var lines: [String] = []
        for control in observation.controls.prefix(limit) {
            let label = control.label.isEmpty
                ? control.nearbyText.first ?? control.role
                : control.label
            lines.append("[\(control.id)] \(control.role) \(label)".trimmingCharacters(in: .whitespaces))
        }
        if let webNodes = observation.webSemantics?.nodes, lines.count < limit {
            for node in webNodes.prefix(limit - lines.count) {
                let name = [node.accessibleName, node.label, node.textPreview, node.placeholder]
                    .first { !$0.isEmpty } ?? node.tag
                lines.append("[\(node.id)] \(node.role) \(name)".trimmingCharacters(in: .whitespaces))
            }
        }
        return lines
    }

    /// Terminal turns from native models arrive as plain text. Some models
    /// still emit the generic JSON contract; honor it when they do.
    static func decision(fromFinalText text: String) -> ComputerUseAgentDecision {
        let cleaned = strippedJSONFence(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("{"),
           let decoded = try? ComputerUseAgentDecision.decodeJSON(cleaned) {
            return decoded
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ComputerUseAgentDecision(
                kind: .failed,
                actions: [],
                summary: "",
                question: "",
                reason: "The provider returned an empty response."
            )
        }
        if trimmed.hasSuffix("?") {
            return ComputerUseAgentDecision(
                kind: .askUser,
                actions: [],
                summary: trimmed,
                question: trimmed,
                reason: ""
            )
        }
        return ComputerUseAgentDecision(
            kind: .done,
            actions: [],
            summary: trimmed,
            question: "",
            reason: "",
            resultKind: trimmed.count > 140 || trimmed.contains("\n") ? .answer : .confirmation
        )
    }

    static func strippedJSONFence(_ text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.hasPrefix("```") else { return cleaned }
        cleaned = cleaned
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Native HTTP plumbing

@MainActor
private func performNativeComputerUseRequest(
    _ urlRequest: URLRequest,
    payload: [String: Any],
    operation: String,
    provider: String,
    model: String
) async throws -> [String: Any] {
    var request = urlRequest
    request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")

    let traceURL = LLMDebugTraceStore.writeRequest(
        operation: operation,
        provider: provider,
        model: model,
        requestPayload: payload
    )
    nativeComputerUseLogger.notice(
        "Native CU request provider=\(provider, privacy: .public) model=\(model, privacy: .public) bytes=\(request.httpBody?.count ?? 0, privacy: .public)"
    )

    let result: LLMHTTPDataResult
    do {
        result = try await performLLMHTTPRequest(request, operation: operation)
    } catch {
        _ = LLMDebugTraceStore.writeError(
            to: traceURL,
            operation: operation,
            provider: provider,
            model: model,
            requestPayload: payload,
            error: error,
            attemptCount: (error as? LLMHTTPTransportError)?.attemptCount ?? 1
        )
        throw error
    }

    let statusCode = (result.response as? HTTPURLResponse)?.statusCode ?? -1
    _ = LLMDebugTraceStore.writeResponse(
        to: traceURL,
        operation: operation,
        provider: provider,
        model: model,
        requestPayload: payload,
        responseStatus: statusCode,
        responseData: result.data,
        attemptCount: result.attemptCount
    )
    try validateHTTP(response: result.response, data: result.data)
    guard let object = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] else {
        throw LLMServiceError.invalidResponse("\(provider) returned an unexpected computer-use response.")
    }
    return object
}

// MARK: - OpenAI native adapter

/// Responses API adapter using OpenAI's trained `computer_use_preview` tool.
/// Grounding lives in the model; the loop still owns risk, approval, and
/// execution. Server-side state chains through `previous_response_id`, which
/// the loop already stores and periodically re-anchors.
@MainActor
final class OpenAINativeComputerUseProvider: ComputerUseAgentProvider {
    private let settings: LLMSettings
    private let codexConfig: CodexProxyConfig
    private var lastComputerCallID: String?
    private var pendingSafetyCheckJSON: [[String: Any]] = []

    init(settings: LLMSettings, codexConfig: CodexProxyConfig) {
        self.settings = settings
        self.codexConfig = codexConfig
    }

    private var modelName: String {
        settings.azureComputerUseModelName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? LLMSettings.defaultAzureComputerUseModelName : settings.azureComputerUseModelName
    }

    func nextStep(for request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision {
        let payload = Self.requestPayload(
            for: request,
            modelName: modelName,
            lastComputerCallID: lastComputerCallID,
            acknowledgedSafetyChecks: pendingSafetyCheckJSON
        )

        var urlRequest = URLRequest(url: codexConfig.baseURL.appendingPathComponent("responses"))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 120
        if let apiKey = codexConfig.apiKey, !apiKey.isEmpty {
            urlRequest.setValue(apiKey, forHTTPHeaderField: "api-key")
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let object = try await performNativeComputerUseRequest(
            urlRequest,
            payload: payload,
            operation: "computer_use_agent",
            provider: "openai-native",
            model: modelName
        )

        let parsed = Self.parseResponse(object)
        lastComputerCallID = parsed.computerCallID
        pendingSafetyCheckJSON = parsed.pendingSafetyChecks
        return parsed.decision
    }

    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        try await AzureOpenAIRewriteClient(
            config: codexConfig,
            modelName: settings.azureModelName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ? LLMSettings.defaultAzureModelName : settings.azureModelName
        )
        .finalizeComputerUseResult(request)
    }

    struct ParsedResponse {
        let decision: ComputerUseAgentDecision
        let computerCallID: String?
        let pendingSafetyChecks: [[String: Any]]
    }

    nonisolated static func requestPayload(
        for request: ComputerUseAgentProviderRequest,
        modelName: String,
        lastComputerCallID: String?,
        acknowledgedSafetyChecks: [[String: Any]]
    ) -> [String: Any] {
        let screenshot = request.observation.screenshot
        var payload: [String: Any] = [
            "model": modelName,
            "instructions": computerUseNativeToolSystemPrompt,
            "store": true,
            "truncation": "auto",
            "tools": [[
                "type": "computer_use_preview",
                "display_width": screenshot?.width ?? 1470,
                "display_height": screenshot?.height ?? 956,
                "environment": "mac"
            ]]
        ]

        let contextText = ComputerUseNativeContextBuilder.contextText(for: request)
        let screenshotURL = screenshot?.base64Data.flatMap { data -> String? in
            data.isEmpty ? nil : "data:\(screenshot?.mimeType ?? "image/png");base64,\(data)"
        }

        // A computer_call_output is only valid while continuing the previous
        // response chain with the screenshot the call acted on. On chain
        // re-anchors (previousResponseID nil) or missing screenshots, start a
        // fresh user turn instead.
        if let previousResponseID = request.previousResponseID,
           let lastComputerCallID,
           let screenshotURL {
            payload["previous_response_id"] = previousResponseID
            var callOutput: [String: Any] = [
                "type": "computer_call_output",
                "call_id": lastComputerCallID,
                "output": [
                    "type": "computer_screenshot",
                    "image_url": screenshotURL
                ]
            ]
            if !acknowledgedSafetyChecks.isEmpty {
                callOutput["acknowledged_safety_checks"] = acknowledgedSafetyChecks
            }
            payload["input"] = [
                callOutput,
                [
                    "role": "user",
                    "content": [["type": "input_text", "text": contextText]]
                ]
            ]
        } else {
            var content: [[String: Any]] = [["type": "input_text", "text": contextText]]
            if let screenshotURL {
                content.append(["type": "input_image", "image_url": screenshotURL])
            }
            payload["input"] = [["role": "user", "content": content]]
        }
        return payload
    }

    nonisolated static func parseResponse(_ object: [String: Any]) -> ParsedResponse {
        let responseID = (object["id"] as? String)?.nilIfBlankNative
        let output = object["output"] as? [[String: Any]] ?? []

        var messageText = ""
        for item in output where (item["type"] as? String) == "message" {
            let contents = item["content"] as? [[String: Any]] ?? []
            for content in contents where (content["type"] as? String) == "output_text" {
                messageText += (content["text"] as? String) ?? ""
            }
        }

        if let call = output.first(where: { ($0["type"] as? String) == "computer_call" }) {
            let callID = (call["call_id"] as? String) ?? (call["id"] as? String)
            let pendingChecks = call["pending_safety_checks"] as? [[String: Any]] ?? []
            let action = call["action"] as? [String: Any] ?? [:]
            let mapped = ComputerUseNativeActionMapper.fromOpenAI(action)
            var decision = ComputerUseAgentDecision(
                kind: .actions,
                actions: mapped.map { [$0] } ?? [ComputerUseAgentAction(action: "observe")],
                summary: "",
                question: "",
                reason: Self.reasonText(pendingChecks: pendingChecks, messageText: messageText)
            )
            decision.providerResponseID = responseID
            return ParsedResponse(
                decision: decision,
                computerCallID: callID,
                pendingSafetyChecks: pendingChecks
            )
        }

        var decision = ComputerUseNativeContextBuilder.decision(fromFinalText: messageText)
        decision.providerResponseID = responseID
        return ParsedResponse(decision: decision, computerCallID: nil, pendingSafetyChecks: [])
    }

    private nonisolated static func reasonText(pendingChecks: [[String: Any]], messageText: String) -> String {
        let checkMessages = pendingChecks.compactMap { $0["message"] as? String }
        guard !checkMessages.isEmpty else { return messageText }
        // "Confirm" pushes the app's risk policy to pause for approval.
        return "Confirm before proceeding: \(checkMessages.joined(separator: " ")) \(messageText)"
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Anthropic native adapter

/// Anthropic Messages API adapter using the trained `computer_20250124` tool.
/// Anthropic has no server-side response chaining, so the adapter keeps the
/// running message transcript for the loop's lifetime and trims old
/// screenshots to bound payload growth.
@MainActor
final class AnthropicNativeComputerUseProvider: ComputerUseAgentProvider {
    private let settings: LLMSettings
    private var messages: [[String: Any]] = []
    private var lastToolUseID: String?

    init(settings: LLMSettings) {
        self.settings = settings
    }

    private var modelName: String {
        settings.anthropicComputerUseModelName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? LLMSettings.defaultAnthropicComputerUseModelName : settings.anthropicComputerUseModelName
    }

    func nextStep(for request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision {
        let apiKey = settings.anthropicAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw LLMServiceError.missingCredential("No Anthropic API key is configured for computer use.")
        }

        messages.append(Self.userTurnMessage(
            for: request,
            respondingToToolUseID: lastToolUseID
        ))
        messages = Self.trimmedTranscript(messages)

        let payload: [String: Any] = [
            "model": modelName,
            "max_tokens": 2048,
            "system": computerUseNativeToolSystemPrompt,
            "tools": [[
                "type": "computer_20250124",
                "name": "computer",
                "display_width_px": request.observation.screenshot?.width ?? 1470,
                "display_height_px": request.observation.screenshot?.height ?? 956
            ]],
            "messages": messages
        ]

        var urlRequest = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 120
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        urlRequest.setValue("computer-use-2025-01-24", forHTTPHeaderField: "anthropic-beta")

        let object: [String: Any]
        do {
            object = try await performNativeComputerUseRequest(
                urlRequest,
                payload: payload,
                operation: "computer_use_agent",
                provider: "anthropic-native",
                model: modelName
            )
        } catch {
            // The failed user turn must not linger in the transcript; the loop
            // retries with a fresh observation.
            if !messages.isEmpty {
                messages.removeLast()
            }
            throw error
        }

        let parsed = Self.parseResponse(object)
        messages.append(parsed.assistantMessage)
        lastToolUseID = parsed.toolUseID
        return parsed.decision
    }

    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        try await AnthropicComputerUseJSONClient(
            modelName: modelName,
            apiKey: settings.anthropicAPIKey
        )
        .finalizeComputerUseResult(request)
    }

    struct ParsedResponse {
        let decision: ComputerUseAgentDecision
        let assistantMessage: [String: Any]
        let toolUseID: String?
    }

    nonisolated static func userTurnMessage(
        for request: ComputerUseAgentProviderRequest,
        respondingToToolUseID: String?
    ) -> [String: Any] {
        let contextText = ComputerUseNativeContextBuilder.contextText(for: request)
        var imageBlock: [String: Any]?
        if let screenshot = request.observation.screenshot,
           let data = screenshot.base64Data,
           !data.isEmpty {
            imageBlock = [
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": screenshot.mimeType,
                    "data": data
                ]
            ]
        }

        if let toolUseID = respondingToToolUseID {
            var resultContent: [[String: Any]] = []
            if let imageBlock {
                resultContent.append(imageBlock)
            }
            resultContent.append([
                "type": "text",
                "text": request.previousActionResult?.summary ?? "Action executed."
            ])
            return [
                "role": "user",
                "content": [
                    [
                        "type": "tool_result",
                        "tool_use_id": toolUseID,
                        "content": resultContent
                    ],
                    ["type": "text", "text": contextText]
                ]
            ]
        }

        var content: [[String: Any]] = [["type": "text", "text": contextText]]
        if let imageBlock {
            content.append(imageBlock)
        }
        return ["role": "user", "content": content]
    }

    nonisolated static func parseResponse(_ object: [String: Any]) -> ParsedResponse {
        let contentBlocks = object["content"] as? [[String: Any]] ?? []
        var text = ""
        var toolUse: [String: Any]?
        var keptBlocks: [[String: Any]] = []

        for block in contentBlocks {
            switch block["type"] as? String {
            case "text":
                text += (block["text"] as? String) ?? ""
                keptBlocks.append(block)
            case "tool_use":
                // Only the first tool_use is executed and answered with a
                // tool_result, so only the first is kept in the transcript.
                if toolUse == nil {
                    toolUse = block
                    keptBlocks.append(block)
                }
            default:
                break
            }
        }

        let assistantMessage: [String: Any] = [
            "role": "assistant",
            "content": keptBlocks.isEmpty ? [["type": "text", "text": " "]] : keptBlocks
        ]

        if let toolUse,
           (toolUse["name"] as? String) == "computer",
           let input = toolUse["input"] as? [String: Any] {
            let mapped = ComputerUseNativeActionMapper.fromAnthropic(input)
            let decision = ComputerUseAgentDecision(
                kind: .actions,
                actions: mapped.map { [$0] } ?? [ComputerUseAgentAction(action: "observe")],
                summary: "",
                question: "",
                reason: text.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            return ParsedResponse(
                decision: decision,
                assistantMessage: assistantMessage,
                toolUseID: toolUse["id"] as? String
            )
        }

        return ParsedResponse(
            decision: ComputerUseNativeContextBuilder.decision(fromFinalText: text),
            assistantMessage: assistantMessage,
            toolUseID: nil
        )
    }

    /// Keeps the transcript bounded: at most the last `maxImages` screenshots
    /// stay inline; older ones become placeholders, and very old exchanges are
    /// dropped entirely.
    nonisolated static func trimmedTranscript(
        _ messages: [[String: Any]],
        maxImages: Int = 3,
        maxMessages: Int = 16
    ) -> [[String: Any]] {
        var trimmed = messages
        if trimmed.count > maxMessages {
            // Never split a tool_use / tool_result pair: keep an even suffix
            // boundary by dropping from the front down to maxMessages, then
            // dropping one more if the first kept message answers a dropped
            // tool_use.
            trimmed = Array(trimmed.suffix(maxMessages))
            if let first = trimmed.first,
               (first["role"] as? String) == "user",
               let content = first["content"] as? [[String: Any]],
               content.contains(where: { ($0["type"] as? String) == "tool_result" }) {
                trimmed = Array(trimmed.dropFirst())
            }
        }

        var imagesSeen = 0
        for index in stride(from: trimmed.count - 1, through: 0, by: -1) {
            guard var content = trimmed[index]["content"] as? [[String: Any]] else { continue }
            var changed = false
            for blockIndex in stride(from: content.count - 1, through: 0, by: -1) {
                var block = content[blockIndex]
                if (block["type"] as? String) == "image" {
                    imagesSeen += 1
                    if imagesSeen > maxImages {
                        content[blockIndex] = ["type": "text", "text": "[screenshot omitted]"]
                        changed = true
                    }
                } else if (block["type"] as? String) == "tool_result",
                          var nested = block["content"] as? [[String: Any]] {
                    var nestedChanged = false
                    for nestedIndex in stride(from: nested.count - 1, through: 0, by: -1) {
                        if (nested[nestedIndex]["type"] as? String) == "image" {
                            imagesSeen += 1
                            if imagesSeen > maxImages {
                                nested[nestedIndex] = ["type": "text", "text": "[screenshot omitted]"]
                                nestedChanged = true
                            }
                        }
                    }
                    if nestedChanged {
                        block["content"] = nested
                        content[blockIndex] = block
                        changed = true
                    }
                }
            }
            if changed {
                trimmed[index]["content"] = content
            }
        }
        return trimmed
    }

    nonisolated static func textContent(from object: [String: Any]) -> String {
        let contentBlocks = object["content"] as? [[String: Any]] ?? []
        return contentBlocks
            .filter { ($0["type"] as? String) == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
    }
}

// MARK: - Gemini native adapter

/// Gemini interactions API adapter using the built-in `computer_use` tool
/// (Gemini 3.5 Flash and the 2.5 computer-use preview). Coordinates arrive on
/// a normalized 0–999 grid and are denormalized to screenshot pixel space so
/// the loop's coordinate-scale handling applies unchanged. Server-side state
/// chains through `previous_interaction_id` via the loop's stored response id.
@MainActor
final class GeminiNativeComputerUseProvider: ComputerUseAgentProvider {
    private let settings: LLMSettings
    private var lastFunctionCallID: String?
    private var lastFunctionCallName: String?
    private var safetyAcknowledgementPending = false

    init(settings: LLMSettings) {
        self.settings = settings
    }

    private var modelName: String {
        settings.geminiComputerUseModelName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? LLMSettings.defaultGeminiComputerUseModelName : settings.geminiComputerUseModelName
    }

    func nextStep(for request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision {
        guard let apiKey = geminiAPIKey(configuredAPIKey: settings.geminiAPIKey) else {
            throw LLMServiceError.missingCredential(
                "No Gemini API key found in GEMINI_API_KEY, GOOGLE_API_KEY, or GOOGLE_GENERATIVE_AI_API_KEY."
            )
        }

        let payload = Self.requestPayload(
            for: request,
            modelName: modelName,
            lastFunctionCallID: lastFunctionCallID,
            lastFunctionCallName: lastFunctionCallName,
            safetyAcknowledged: safetyAcknowledgementPending
        )

        var urlRequest = URLRequest(
            url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
        )
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 120
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        let object = try await performNativeComputerUseRequest(
            urlRequest,
            payload: payload,
            operation: "computer_use_agent",
            provider: "gemini-native",
            model: modelName
        )

        let parsed = Self.parseResponse(object, screenshot: request.observation.screenshot)
        lastFunctionCallID = parsed.functionCallID
        lastFunctionCallName = parsed.functionCallName
        safetyAcknowledgementPending = parsed.requiresConfirmation
        return parsed.decision
    }

    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        try await GeminiRewriteClient(
            modelName: modelName,
            apiKey: settings.geminiAPIKey,
            computerUseThinkingLevel: settings.geminiComputerUseThinkingLevel
        )
        .finalizeComputerUseResult(request)
    }

    struct ParsedResponse {
        let decision: ComputerUseAgentDecision
        let functionCallID: String?
        let functionCallName: String?
        let requiresConfirmation: Bool
    }

    nonisolated static func requestPayload(
        for request: ComputerUseAgentProviderRequest,
        modelName: String,
        lastFunctionCallID: String?,
        lastFunctionCallName: String?,
        safetyAcknowledged: Bool
    ) -> [String: Any] {
        // Browser affordances (navigate, go_back) only exist in the browser
        // environment; use it whenever the Chrome adapter is observing.
        let environment = request.observation.webSemantics != nil ? "browser" : "desktop"
        var tool: [String: Any] = [
            "type": "computer_use",
            "environment": environment,
            // Actions the local executor cannot dispatch faithfully.
            "excluded_predefined_functions": [
                "triple_click", "middle_click", "right_click",
                "mouse_down", "mouse_up", "move", "key_down", "key_up"
            ]
        ]
        if environment == "browser" {
            tool["enable_prompt_injection_detection"] = true
        }

        var payload: [String: Any] = [
            "model": modelName,
            "tools": [tool]
        ]

        let contextText = "\(computerUseNativeToolSystemPrompt)\n\n\(ComputerUseNativeContextBuilder.contextText(for: request))"
        var imagePart: [String: Any]?
        if let screenshot = request.observation.screenshot,
           let data = screenshot.base64Data,
           !data.isEmpty {
            imagePart = [
                "type": "image",
                "data": data,
                "mime_type": screenshot.mimeType
            ]
        }

        if let previousInteractionID = request.previousResponseID,
           let lastFunctionCallID,
           let lastFunctionCallName {
            payload["previous_interaction_id"] = previousInteractionID
            var resultInfo: [String: Any] = [
                "outcome": request.previousActionResult?.summary ?? "executed",
                "context": contextText
            ]
            if safetyAcknowledged {
                resultInfo["safety_acknowledgement"] = true
            }
            var resultParts: [[String: Any]] = [[
                "type": "text",
                "text": markdownJSON(resultInfo)
            ]]
            if let imagePart {
                resultParts.append(imagePart)
            }
            payload["input"] = [[
                "type": "function_result",
                "name": lastFunctionCallName,
                "call_id": lastFunctionCallID,
                "result": resultParts
            ]]
        } else {
            var parts: [[String: Any]] = [["type": "text", "text": contextText]]
            if let imagePart {
                parts.append(imagePart)
            }
            payload["input"] = parts
        }
        return payload
    }

    nonisolated static func parseResponse(
        _ object: [String: Any],
        screenshot: ComputerUseScreenshot?
    ) -> ParsedResponse {
        let interactionID = (object["id"] as? String)?.nilIfBlankNative
        let steps = (object["steps"] as? [[String: Any]])
            ?? (object["outputs"] as? [[String: Any]])
            ?? (object["output"] as? [[String: Any]])
            ?? []

        var text = ""
        var functionCall: [String: Any]?
        for step in steps {
            switch step["type"] as? String {
            case "function_call":
                if functionCall == nil {
                    functionCall = step
                }
            case "model_output", "text", "message":
                if let stepText = step["text"] as? String {
                    text += stepText
                } else if let contents = step["content"] as? [[String: Any]] {
                    text += contents.compactMap { $0["text"] as? String }.joined()
                }
            default:
                break
            }
        }

        if let functionCall,
           let name = functionCall["name"] as? String {
            let arguments = (functionCall["arguments"] as? [String: Any])
                ?? (functionCall["args"] as? [String: Any])
                ?? [:]
            let safetyDecision = arguments["safety_decision"] as? [String: Any]
            let requiresConfirmation = (safetyDecision?["decision"] as? String) == "require_confirmation"
            let explanation = (safetyDecision?["explanation"] as? String) ?? ""
            let intent = (arguments["intent"] as? String) ?? ""

            let actions = ComputerUseNativeActionMapper.fromGemini(
                name: name,
                arguments: arguments,
                screenshotWidth: Double(screenshot?.width ?? 0),
                screenshotHeight: Double(screenshot?.height ?? 0)
            )
            var reason = intent.isEmpty ? text : intent
            if requiresConfirmation {
                reason = "Confirm before proceeding: \(explanation) \(reason)"
                    .trimmingCharacters(in: .whitespaces)
            }
            var decision = ComputerUseAgentDecision(
                kind: .actions,
                actions: actions.isEmpty ? [ComputerUseAgentAction(action: "observe")] : actions,
                summary: "",
                question: "",
                reason: reason
            )
            decision.providerResponseID = interactionID
            return ParsedResponse(
                decision: decision,
                functionCallID: (functionCall["id"] as? String) ?? (functionCall["call_id"] as? String),
                functionCallName: name,
                requiresConfirmation: requiresConfirmation
            )
        }

        var decision = ComputerUseNativeContextBuilder.decision(fromFinalText: text)
        decision.providerResponseID = interactionID
        return ParsedResponse(
            decision: decision,
            functionCallID: nil,
            functionCallName: nil,
            requiresConfirmation: false
        )
    }
}

// MARK: - Anthropic generic JSON client

/// Non-tool Anthropic Messages client for the paths LLMService still owns:
/// the settings health check and result finalization. Uses the same generic
/// JSON decision contract as the other providers.
@MainActor
struct AnthropicComputerUseJSONClient {
    let modelName: String
    let apiKey: String

    func nextComputerUseAgentDecision(
        _ request: ComputerUseAgentProviderRequest
    ) async throws -> ComputerUseAgentDecision {
        let text = try await messageText(
            system: computerUseAgentSystemPrompt,
            userText: ComputerUseAgentPromptBuilder.userPrompt(
                for: request,
                includeScreenshotData: false
            ),
            screenshot: request.observation.screenshot,
            operation: "computer_use_agent",
            timeout: 120
        )
        return try ComputerUseAgentDecision.decodeJSON(
            ComputerUseNativeContextBuilder.strippedJSONFence(text)
        )
    }

    func finalizeComputerUseResult(
        _ request: ComputerUseResultFinalizationRequest
    ) async throws -> ResultDisplaySpec? {
        let text = try await messageText(
            system: computerUseResultFinalizationSystemPrompt,
            userText: ComputerUseAgentPromptBuilder.finalizationUserPrompt(for: request),
            screenshot: nil,
            operation: "computer_use_result_finalization",
            timeout: 60
        )
        return try decodeComputerUseResultFinalization(
            from: ComputerUseNativeContextBuilder.strippedJSONFence(text)
        )
    }

    private func messageText(
        system: String,
        userText: String,
        screenshot: ComputerUseScreenshot?,
        operation: String,
        timeout: TimeInterval
    ) async throws -> String {
        let cleanedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedKey.isEmpty else {
            throw LLMServiceError.missingCredential("No Anthropic API key is configured for computer use.")
        }

        var content: [[String: Any]] = [["type": "text", "text": userText]]
        if let screenshot,
           let data = screenshot.base64Data,
           !data.isEmpty {
            content.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": screenshot.mimeType,
                    "data": data
                ]
            ])
        }
        let payload: [String: Any] = [
            "model": modelName,
            "max_tokens": 2048,
            "system": system,
            "messages": [["role": "user", "content": content]]
        ]

        var urlRequest = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeout
        urlRequest.setValue(cleanedKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let object = try await performNativeComputerUseRequest(
            urlRequest,
            payload: payload,
            operation: operation,
            provider: "anthropic",
            model: modelName
        )
        return AnthropicNativeComputerUseProvider.textContent(from: object)
    }
}

// MARK: - Action mapping

/// Translates each provider's native computer-use action vocabulary into the
/// app's provider-neutral `ComputerUseAgentAction`. Coordinates stay in
/// screenshot pixel space; the loop divides by the screenshot's coordinate
/// scale before execution.
enum ComputerUseNativeActionMapper {
    static func fromOpenAI(_ action: [String: Any]) -> ComputerUseAgentAction? {
        let type = (action["type"] as? String ?? "").lowercased()
        switch type {
        case "click":
            return ComputerUseAgentAction(
                action: "click",
                x: doubleValue(action["x"]),
                y: doubleValue(action["y"])
            )
        case "double_click":
            return ComputerUseAgentAction(
                action: "double_click",
                x: doubleValue(action["x"]),
                y: doubleValue(action["y"])
            )
        case "scroll":
            return ComputerUseAgentAction(
                action: "scroll",
                x: doubleValue(action["x"]),
                y: doubleValue(action["y"]),
                dx: doubleValue(action["scroll_x"]) / 8,
                dy: doubleValue(action["scroll_y"]) / 8
            )
        case "type":
            return ComputerUseAgentAction(action: "type", text: (action["text"] as? String) ?? "")
        case "keypress":
            let keys = (action["keys"] as? [String]) ?? []
            guard !keys.isEmpty else { return nil }
            return ComputerUseAgentAction(
                action: "press_key",
                key: normalizedKeyCombo(keys.joined(separator: "+"))
            )
        case "wait":
            return ComputerUseAgentAction(action: "wait", seconds: 1)
        case "screenshot":
            return ComputerUseAgentAction(action: "screenshot")
        case "drag":
            let path = ((action["path"] as? [[String: Any]]) ?? []).map {
                ComputerUsePoint(x: doubleValue($0["x"]), y: doubleValue($0["y"]))
            }
            guard path.count >= 2 else { return nil }
            return ComputerUseAgentAction(action: "drag", path: path)
        case "move":
            // Cursor moves have no observable effect worth spending a turn on.
            return nil
        default:
            return nil
        }
    }

    static func fromAnthropic(_ input: [String: Any]) -> ComputerUseAgentAction? {
        let action = (input["action"] as? String ?? "").lowercased()
        let coordinate = (input["coordinate"] as? [Any]) ?? []
        let x = coordinate.count >= 2 ? doubleValue(coordinate[0]) : 0
        let y = coordinate.count >= 2 ? doubleValue(coordinate[1]) : 0

        switch action {
        case "left_click", "right_click", "middle_click":
            return ComputerUseAgentAction(action: "click", x: x, y: y)
        case "double_click", "triple_click":
            return ComputerUseAgentAction(action: "double_click", x: x, y: y)
        case "left_click_drag":
            let start = (input["start_coordinate"] as? [Any]) ?? []
            guard start.count >= 2, coordinate.count >= 2 else { return nil }
            return ComputerUseAgentAction(
                action: "drag",
                path: [
                    ComputerUsePoint(x: doubleValue(start[0]), y: doubleValue(start[1])),
                    ComputerUsePoint(x: x, y: y)
                ]
            )
        case "type":
            return ComputerUseAgentAction(action: "type", text: (input["text"] as? String) ?? "")
        case "key":
            let key = (input["text"] as? String) ?? (input["key"] as? String) ?? ""
            guard !key.isEmpty else { return nil }
            return ComputerUseAgentAction(action: "press_key", key: normalizedKeyCombo(key))
        case "scroll":
            let direction = ((input["scroll_direction"] as? String) ?? "down").lowercased()
            return ComputerUseAgentAction(action: "scroll", direction: direction, x: x, y: y)
        case "wait":
            return ComputerUseAgentAction(
                action: "wait",
                seconds: max(0.2, min(doubleValue(input["duration"]), 5))
            )
        case "screenshot":
            return ComputerUseAgentAction(action: "screenshot")
        case "cursor_position", "mouse_move", "hold_key", "left_mouse_down", "left_mouse_up":
            return nil
        default:
            return nil
        }
    }

    /// Gemini coordinates are normalized to a 0–999 grid over the screenshot.
    static func fromGemini(
        name: String,
        arguments: [String: Any],
        screenshotWidth: Double,
        screenshotHeight: Double
    ) -> [ComputerUseAgentAction] {
        func denormX(_ value: Any?) -> Double {
            screenshotWidth > 0 ? doubleValue(value) / 1000 * screenshotWidth : doubleValue(value)
        }
        func denormY(_ value: Any?) -> Double {
            screenshotHeight > 0 ? doubleValue(value) / 1000 * screenshotHeight : doubleValue(value)
        }

        switch name.lowercased() {
        case "click", "click_at":
            return [ComputerUseAgentAction(
                action: "click",
                x: denormX(arguments["x"]),
                y: denormY(arguments["y"])
            )]
        case "double_click":
            return [ComputerUseAgentAction(
                action: "double_click",
                x: denormX(arguments["x"]),
                y: denormY(arguments["y"])
            )]
        case "type", "type_text_at":
            var actions: [ComputerUseAgentAction] = []
            if name.lowercased() == "type_text_at" {
                actions.append(ComputerUseAgentAction(
                    action: "click",
                    x: denormX(arguments["x"]),
                    y: denormY(arguments["y"])
                ))
            }
            actions.append(ComputerUseAgentAction(
                action: "type",
                text: (arguments["text"] as? String) ?? ""
            ))
            if boolValue(arguments["press_enter"]) {
                actions.append(ComputerUseAgentAction(action: "press_key", key: "return"))
            }
            return actions
        case "press_key":
            let key = (arguments["key"] as? String) ?? ""
            guard !key.isEmpty else { return [] }
            return [ComputerUseAgentAction(action: "press_key", key: normalizedKeyCombo(key))]
        case "hotkey", "key_combination":
            let keys: String
            if let list = arguments["keys"] as? [String] {
                keys = list.joined(separator: "+")
            } else {
                keys = (arguments["keys"] as? String) ?? ""
            }
            guard !keys.isEmpty else { return [] }
            return [ComputerUseAgentAction(action: "press_key", key: normalizedKeyCombo(keys))]
        case "scroll", "scroll_at", "scroll_document":
            let direction = ((arguments["direction"] as? String) ?? "down").lowercased()
            let rawMagnitude = doubleValue(
                arguments["magnitude_in_pixels"] ?? arguments["magnitude"]
            )
            let magnitude = rawMagnitude > 0
                ? (direction == "left" || direction == "right"
                    ? denormX(rawMagnitude)
                    : denormY(rawMagnitude))
                : 0
            var action = ComputerUseAgentAction(
                action: "scroll",
                direction: direction,
                x: denormX(arguments["x"]),
                y: denormY(arguments["y"])
            )
            // Executor line units approximate ~10px per line.
            switch direction {
            case "down": action.dy = magnitude / 10
            case "up": action.dy = -magnitude / 10
            case "right": action.dx = magnitude / 10
            case "left": action.dx = -magnitude / 10
            default: break
            }
            return [action]
        case "drag_and_drop":
            let startX = arguments["start_x"] ?? arguments["x"]
            let startY = arguments["start_y"] ?? arguments["y"]
            let endX = arguments["end_x"] ?? arguments["destination_x"]
            let endY = arguments["end_y"] ?? arguments["destination_y"]
            return [ComputerUseAgentAction(
                action: "drag",
                path: [
                    ComputerUsePoint(x: denormX(startX), y: denormY(startY)),
                    ComputerUsePoint(x: denormX(endX), y: denormY(endY))
                ]
            )]
        case "navigate":
            return [ComputerUseAgentAction(
                action: "navigate",
                text: (arguments["url"] as? String) ?? ""
            )]
        case "go_back":
            return [ComputerUseAgentAction(action: "press_key", key: "cmd+[")]
        case "go_forward":
            return [ComputerUseAgentAction(action: "press_key", key: "cmd+]")]
        case "wait", "wait_5_seconds":
            let seconds = doubleValue(arguments["seconds"])
            return [ComputerUseAgentAction(
                action: "wait",
                seconds: seconds > 0 ? min(seconds, 5) : 1
            )]
        case "take_screenshot", "screenshot":
            return [ComputerUseAgentAction(action: "screenshot")]
        case "open_web_browser", "search":
            return [ComputerUseAgentAction(action: "observe")]
        case "hover_at":
            return []
        default:
            return []
        }
    }

    /// Lowercases and canonicalizes provider key names ("Return", "ctrl+s",
    /// ["CTRL","C"]) into the executor's combo syntax.
    static func normalizedKeyCombo(_ combo: String) -> String {
        let parts = combo
            .split(separator: "+")
            .map { part -> String in
                let cleaned = part.trimmingCharacters(in: .whitespaces).lowercased()
                switch cleaned {
                case "enter":
                    return "return"
                case "esc":
                    return "escape"
                case "backspace":
                    return "delete"
                case "arrowup", "arrow_up":
                    return "up"
                case "arrowdown", "arrow_down":
                    return "down"
                case "arrowleft", "arrow_left":
                    return "left"
                case "arrowright", "arrow_right":
                    return "right"
                case "super", "meta", "win", "command":
                    return "cmd"
                case "control":
                    return "ctrl"
                case "option":
                    return "alt"
                default:
                    return cleaned
                }
            }
        return parts.joined(separator: "+")
    }

    private static func doubleValue(_ value: Any?) -> Double {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) ?? 0 }
        return 0
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String { return string.lowercased() == "true" }
        return false
    }
}

private extension String {
    var nilIfBlankNative: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
