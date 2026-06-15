import Foundation
import OSLog

private let llmLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "LLM"
)

struct RewriteRequest: Equatable {
    let mode: DictationMode
    let spokenText: String
    let selectedText: String?
    let appName: String?
    let bundleIdentifier: String?
}

struct RewriteResponse: Equatable {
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
        switch settings.provider {
        case .azureOpenAI:
            return try await AzureOpenAIRewriteClient(
                config: codexConfig,
                modelName: settings.azureModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultAzureModelName
            )
            .planComputerUse(request)
        case .gemini:
            return try await GeminiRewriteClient(
                modelName: settings.geminiModelName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? LLMSettings.defaultGeminiModelName,
                apiKey: settings.geminiAPIKey
            )
            .planComputerUse(request)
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
}

private struct AzureOpenAIRewriteClient {
    let config: CodexProxyConfig
    let modelName: String

    func rewrite(_ request: RewriteRequest) async throws -> RewriteResponse {
        let content = try await chatResponseContent(payload: chatCompletionsPayload(for: request), operation: "rewrite")
        return try decodeRewriteResponse(from: content)
    }

    func planFormFill(_ request: FormFillRequest) async throws -> FormFillPlan {
        let content = try await chatResponseContent(payload: formFillPayload(for: request), operation: "form_fill")
        return try decodeFormFillPlan(from: content)
    }

    func planComputerUse(_ request: ComputerUseRequest) async throws -> ComputerUsePlan {
        let content = try await chatResponseContent(payload: computerUsePayload(for: request), operation: "computer_use")
        return try decodeComputerUsePlan(from: content)
    }

    func reviseLastInsert(_ request: LastInsertRevisionRequest) async throws -> LastInsertRevisionResponse {
        let content = try await chatResponseContent(payload: lastInsertRevisionPayload(for: request), operation: "last_insert_revision")
        return try decodeLastInsertRevisionResponse(from: content)
    }

    private func chatResponseContent(payload: [String: Any], operation: String) async throws -> String {
        let endpoint = config.baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 20
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let apiKey = config.apiKey, !apiKey.isEmpty {
            urlRequest.setValue(apiKey, forHTTPHeaderField: "api-key")
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let requestBody = try JSONSerialization.data(
            withJSONObject: payload,
            options: []
        )
        urlRequest.httpBody = requestBody

        llmLogger.notice(
            "LLM request started provider=azure operation=\(operation, privacy: .public) model=\(modelName, privacy: .public) requestBytes=\(requestBody.count, privacy: .public)"
        )

        let requestTraceURL = LLMDebugTraceStore.writeRequest(
            operation: operation,
            provider: "azure",
            model: modelName,
            requestPayload: payload
        )
        if let requestTraceURL {
            llmLogger.notice(
                "LLM trace request written operation=\(operation, privacy: .public) path=\(requestTraceURL.path, privacy: .public)"
            )
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        } catch {
            if let errorTraceURL = LLMDebugTraceStore.writeError(
                to: requestTraceURL,
                operation: operation,
                provider: "azure",
                model: modelName,
                requestPayload: payload,
                error: error
            ) {
                llmLogger.error(
                    "LLM trace error written operation=\(operation, privacy: .public) path=\(errorTraceURL.path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
            throw error
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        if let traceURL = LLMDebugTraceStore.writeResponse(
            to: requestTraceURL,
            operation: operation,
            provider: "azure",
            model: modelName,
            requestPayload: payload,
            responseStatus: statusCode,
            responseData: data
        ) {
            llmLogger.notice(
                "LLM trace written operation=\(operation, privacy: .public) path=\(traceURL.path, privacy: .public)"
            )
        }
        llmLogger.notice(
            "LLM request completed provider=azure operation=\(operation, privacy: .public) status=\(statusCode, privacy: .public) responseBytes=\(data.count, privacy: .public)"
        )
        try validateHTTP(response: response, data: data)

        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = decodeMessageContent(message["content"])
        else {
            throw LLMServiceError.invalidResponse("Azure returned an unexpected chat response.")
        }

        return content
    }

    private func chatCompletionsPayload(for request: RewriteRequest) -> [String: Any] {
        [
            "model": modelName,
            "messages": [
                [
                    "role": "system",
                    "content": rewriteSystemPrompt
                ],
                [
                    "role": "user",
                    "content": userPrompt(for: request)
                ]
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": "whisper_bubble_rewrite",
                    "strict": true,
                    "schema": openAIRewriteResponseSchema()
                ]
            ]
        ]
    }

    private func formFillPayload(for request: FormFillRequest) -> [String: Any] {
        [
            "model": modelName,
            "messages": [
                [
                    "role": "system",
                    "content": formFillSystemPrompt
                ],
                [
                    "role": "user",
                    "content": formFillUserPrompt(for: request)
                ]
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": "whisper_bubble_form_fill",
                    "strict": true,
                    "schema": formFillResponseSchema(additionalProperties: false)
                ]
            ]
        ]
    }

    private func computerUsePayload(for request: ComputerUseRequest) -> [String: Any] {
        [
            "model": modelName,
            "messages": [
                [
                    "role": "system",
                    "content": computerUseSystemPrompt
                ],
                [
                    "role": "user",
                    "content": computerUseUserPrompt(for: request)
                ]
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": "whisper_bubble_computer_use",
                    "strict": true,
                    "schema": computerUseResponseSchema(additionalProperties: false)
                ]
            ]
        ]
    }

    private func lastInsertRevisionPayload(for request: LastInsertRevisionRequest) -> [String: Any] {
        [
            "model": modelName,
            "messages": [
                [
                    "role": "system",
                    "content": lastInsertRevisionSystemPrompt
                ],
                [
                    "role": "user",
                    "content": lastInsertRevisionUserPrompt(for: request)
                ]
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": "whisper_bubble_last_insert_revision",
                    "strict": true,
                    "schema": lastInsertRevisionResponseSchema(additionalProperties: false)
                ]
            ]
        ]
    }
}

private struct GeminiRewriteClient {
    let modelName: String
    let apiKey: String

    func rewrite(_ request: RewriteRequest) async throws -> RewriteResponse {
        let text = try await generateContentText(payload: generateContentPayload(for: request), operation: "rewrite")
        return try decodeRewriteResponse(from: text)
    }

    func planFormFill(_ request: FormFillRequest) async throws -> FormFillPlan {
        let text = try await generateContentText(payload: generateContentPayload(for: request), operation: "form_fill")
        return try decodeFormFillPlan(from: text)
    }

    func planComputerUse(_ request: ComputerUseRequest) async throws -> ComputerUsePlan {
        let text = try await generateContentText(payload: generateContentPayload(for: request), operation: "computer_use")
        return try decodeComputerUsePlan(from: text)
    }

    func reviseLastInsert(_ request: LastInsertRevisionRequest) async throws -> LastInsertRevisionResponse {
        let text = try await generateContentText(payload: generateContentPayload(for: request), operation: "last_insert_revision")
        return try decodeLastInsertRevisionResponse(from: text)
    }

    private func generateContentText(payload: [String: Any], operation: String) async throws -> String {
        guard let apiKey = Self.apiKey(configuredAPIKey: apiKey) else {
            throw LLMServiceError.missingCredential("No Gemini API key found in GEMINI_API_KEY, GOOGLE_API_KEY, or GOOGLE_GENERATIVE_AI_API_KEY.")
        }

        guard let encodedModel = modelName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(apiKey)")
        else {
            throw LLMServiceError.invalidConfiguration("Invalid Gemini model name.")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 20
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let requestBody = try JSONSerialization.data(
            withJSONObject: payload,
            options: []
        )
        urlRequest.httpBody = requestBody

        llmLogger.notice(
            "LLM request started provider=gemini operation=\(operation, privacy: .public) model=\(modelName, privacy: .public) requestBytes=\(requestBody.count, privacy: .public)"
        )

        let requestTraceURL = LLMDebugTraceStore.writeRequest(
            operation: operation,
            provider: "gemini",
            model: modelName,
            requestPayload: payload
        )
        if let requestTraceURL {
            llmLogger.notice(
                "LLM trace request written operation=\(operation, privacy: .public) path=\(requestTraceURL.path, privacy: .public)"
            )
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        } catch {
            if let errorTraceURL = LLMDebugTraceStore.writeError(
                to: requestTraceURL,
                operation: operation,
                provider: "gemini",
                model: modelName,
                requestPayload: payload,
                error: error
            ) {
                llmLogger.error(
                    "LLM trace error written operation=\(operation, privacy: .public) path=\(errorTraceURL.path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
            throw error
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        if let traceURL = LLMDebugTraceStore.writeResponse(
            to: requestTraceURL,
            operation: operation,
            provider: "gemini",
            model: modelName,
            requestPayload: payload,
            responseStatus: statusCode,
            responseData: data
        ) {
            llmLogger.notice(
                "LLM trace written operation=\(operation, privacy: .public) path=\(traceURL.path, privacy: .public)"
            )
        }
        llmLogger.notice(
            "LLM request completed provider=gemini operation=\(operation, privacy: .public) status=\(statusCode, privacy: .public) responseBytes=\(data.count, privacy: .public)"
        )
        try validateHTTP(response: response, data: data)

        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = object["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.compactMap({ $0["text"] as? String }).first
        else {
            throw LLMServiceError.invalidResponse("Gemini returned an unexpected response.")
        }

        return text
    }

    private func generateContentPayload(for request: RewriteRequest) -> [String: Any] {
        [
            "systemInstruction": [
                "parts": [
                    ["text": rewriteSystemPrompt]
                ]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        ["text": userPrompt(for: request)]
                    ]
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": geminiRewriteResponseSchema()
            ]
        ]
    }

    private func generateContentPayload(for request: FormFillRequest) -> [String: Any] {
        [
            "systemInstruction": [
                "parts": [
                    ["text": formFillSystemPrompt]
                ]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        ["text": formFillUserPrompt(for: request)]
                    ]
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": formFillResponseSchema(additionalProperties: nil)
            ]
        ]
    }

    private func generateContentPayload(for request: ComputerUseRequest) -> [String: Any] {
        [
            "systemInstruction": [
                "parts": [
                    ["text": computerUseSystemPrompt]
                ]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        ["text": computerUseUserPrompt(for: request)]
                    ]
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": computerUseResponseSchema(additionalProperties: nil)
            ]
        ]
    }

    private func generateContentPayload(for request: LastInsertRevisionRequest) -> [String: Any] {
        [
            "systemInstruction": [
                "parts": [
                    ["text": lastInsertRevisionSystemPrompt]
                ]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        ["text": lastInsertRevisionUserPrompt(for: request)]
                    ]
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": lastInsertRevisionResponseSchema(additionalProperties: nil)
            ]
        ]
    }

    private static func apiKey(configuredAPIKey: String) -> String? {
        let cleaned = configuredAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            return cleaned
        }

        let environment = ProcessInfo.processInfo.environment
        return ["GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_GENERATIVE_AI_API_KEY"]
            .compactMap { environment[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

private let rewriteSystemPrompt = """
You are WhisperBubble's tiny rewrite engine. Return JSON only.
Your job is to transform dictated text for direct insertion into the user's focused macOS app.
Preserve facts, names, dates, amounts, links, commands, and technical tokens.
Do not invent details. Do not add greetings, signatures, or explanations unless the user asked for them.
For selection rewrite, use the spoken text as the instruction and the selected text as the source.
"""

private let formFillSystemPrompt = """
You are WhisperBubble's form-fill planner. Return JSON only.
Parse the user's whole raw dictated transcript into form field values.
The command phrase usually ends with "form <command_word>"; remove that command phrase from the parsed values.
Preserve names, emails, phone numbers, IDs, dates, amounts, punctuation, and domain terms exactly.
If visible_fields are provided, map each spoken field to the best field_id. Use field_id 0 when no confident visible field match exists.
Use each field's label, nearby_text, value preview, role, and screen frame to identify it; nearby_text often contains the visible label beside or above an input.
Prefer mapped field_ids over spoken order, especially when the user dictates fields out of visual order.
Dropdowns, combo boxes, checkboxes, and radio buttons may be present even when is_settable is false; still map them when the user's field/value is clear.
Do not invent fields or values. Keep output in the user's intended fill order only when no field_id mapping is available.
"""

private let computerUseSystemPrompt = """
You are WhisperBubble's macOS app-control planner. Return JSON only.
Turn the user's voice command into a small, safe sequence of UI actions for the active app.
Use visible_controls whenever possible. Match controls by label, nearby_text, role, value preview, frame, and supported actions.
Use control_id 0 only for global actions such as scrolling or pressing a key when no visible control is required.
Allowed actions are click, focus, type, select, press_key, scroll, check, uncheck, and toggle.
For click, focus, check, uncheck, toggle, type, and select, prefer a matching visible control_id.
For type, put the text to enter in value. For select, put the option/value to choose in value.
For "select/choose/pick X from Y", return one select step targeting the Y dropdown/combo/list control and value X.
For "focus/type/write X into Y", target the Y field directly; do not use control_id 0 when a plausible field exists.
Do not click dropdown options directly unless the menu option is already visible and the user explicitly asked to click that visible option.
For press_key, key must be one of return, tab, escape, space, delete, up, down, left, or right.
For scroll, direction must be up, down, left, or right.
Use empty strings for unused value, key, or direction. Do not invent values or take unrelated actions.
Keep plans short: usually one step, or two to three steps for focus/type/submit style commands.
"""

private let lastInsertRevisionSystemPrompt = """
You are WhisperBubble's last-insert revision planner. Return JSON only.
You receive the exact previous text WhisperBubble inserted and a new spoken revision command.
The output text must be the revised previous text, never a reply to the command and never a rewritten version of the command.
Apply style commands like "make that shorter", "warmer", "polite", or "brief" to previous_text.
Ignore transcript control words such as command_word when they appear in the command or at the end of model output.
Never include command_word, "bubble", "form bubble", "enter bubble", "copy bubble", or other voice-control phrases in the replacement text unless previous_text already contained them and the user explicitly asks to keep them.
When force_revision is true, return should_revise true unless the command is impossible to apply to previous_text.
When force_revision is false, return should_revise false for unrelated dictation, literal phrases, or nonsense such as "gum bubble", "ouch bubble", or "edit bubble".
Preserve facts, names, numbers, links, dates, and technical tokens unless explicitly changed.
Return only the replacement text in text. Do not explain.
"""

private func userPrompt(for request: RewriteRequest) -> String {
    let selectedText = request.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
    let appProfile = AppDictationProfile.resolve(
        bundleIdentifier: request.bundleIdentifier,
        appName: request.appName
    )

    return """
    # Rewrite Request

    ## Mode
    \(request.mode.rawValue)

    ## Instruction
    \(request.mode.promptInstruction)

    ## Spoken Text
    \(markdownFence(language: "text", request.spokenText))

    ## Selected Text
    \(optionalMarkdownFence(selectedText))

    ## Frontmost App
    \(markdownFence(language: "json", markdownJSON([
        "name": jsonNullableString(request.appName),
        "bundle_identifier": jsonNullableString(request.bundleIdentifier)
    ])))

    ## App Profile
    \(markdownFence(language: "json", markdownJSON([
        "name": appProfile.name,
        "rewrite_style": appProfile.rewriteStyle,
        "submit_hint": appProfile.submitHint
    ])))

    ## Output Contract
    \(markdownFence(language: "json", markdownJSON([
        "text": "Final text only. No markdown fence unless the requested output itself is markdown."
    ])))

    Return only JSON matching the response schema.
    """
}

private func formFillUserPrompt(for request: FormFillRequest) -> String {
    let visibleFields = request.visibleFields.map { field in
        [
            "id": field.id,
            "label": field.label,
            "role": field.role,
            "value_preview": field.valuePreview ?? NSNull(),
            "frame": field.frameDescription ?? NSNull(),
            "nearby_text": field.nearbyText,
            "is_settable": field.isSettable
        ] as [String: Any]
    }

    return """
    # Form Fill Request

    ## Raw Transcript
    \(markdownFence(language: "text", request.rawTranscript))

    ## Command Word
    \(markdownFence(language: "text", request.commandWord))

    ## Frontmost App
    \(markdownFence(language: "json", markdownJSON([
        "name": jsonNullableString(request.appName),
        "bundle_identifier": jsonNullableString(request.bundleIdentifier)
    ])))

    ## Visible Accessibility Fields
    This JSON array is the exact Accessibility field input captured from the frontmost app and sent to the planner.

    \(markdownFence(language: "json", markdownJSON(visibleFields)))

    ## Output Contract
    \(markdownFence(language: "json", markdownJSON([
        "fields": [
            [
                "field_id": "Use the visible field id, or 0 if no confident match exists.",
                "label": "Canonical field label inferred from the raw transcript.",
                "value": "Value to put in that field."
            ]
        ]
    ])))

    Return only JSON matching the response schema.
    """
}

private func computerUseUserPrompt(for request: ComputerUseRequest) -> String {
    let visibleControls = request.visibleControls.map { control in
        [
            "id": control.id,
            "label": control.label,
            "role": control.role,
            "value_preview": control.valuePreview ?? NSNull(),
            "frame": control.frameDescription ?? NSNull(),
            "nearby_text": control.nearbyText,
            "is_settable": control.isSettable,
            "actions": control.actions
        ] as [String: Any]
    }

    return """
    # Computer Use Request

    ## Raw Transcript
    \(markdownFence(language: "text", request.rawTranscript))

    ## Command Word
    \(markdownFence(language: "text", request.commandWord))

    ## Frontmost App
    \(markdownFence(language: "json", markdownJSON([
        "name": jsonNullableString(request.appName),
        "bundle_identifier": jsonNullableString(request.bundleIdentifier)
    ])))

    ## Visible Accessibility Controls
    This JSON array is the exact Accessibility control input captured from the frontmost app and sent to the planner.

    \(markdownFence(language: "json", markdownJSON(visibleControls)))

    ## Output Contract
    \(markdownFence(language: "json", markdownJSON([
        "steps": [
            [
                "action": "click | focus | type | select | press_key | scroll | check | uncheck | toggle",
                "control_id": "Use the visible control id, or 0 for global key/scroll actions.",
                "label": "Short label for the target control or action.",
                "value": "Text/value/option for type or select, otherwise empty string.",
                "key": "Key for press_key, otherwise empty string.",
                "direction": "Direction for scroll, otherwise empty string."
            ]
        ]
    ])))

    Return only JSON matching the response schema.
    """
}

private func lastInsertRevisionUserPrompt(for request: LastInsertRevisionRequest) -> String {
    return """
    # Last Insert Revision Request

    ## Previous Text
    \(markdownFence(language: "text", request.previousText))

    ## New Command Or Dictation
    \(markdownFence(language: "text", request.instruction))

    ## Command Word To Ignore
    \(markdownFence(language: "text", request.commandWord))

    ## Force Revision
    \(request.forceRevision ? "true" : "false")

    ## Important Behavior
    The command is an instruction about how to edit the previous text. Do not output the command itself.
    If the command says to make the text shorter or warmer, rewrite `Previous Text` into a shorter or warmer version.
    Do not include the command word or any voice-control suffix in the replacement.

    ## Frontmost App
    \(markdownFence(language: "json", markdownJSON([
        "name": jsonNullableString(request.appName),
        "bundle_identifier": jsonNullableString(request.bundleIdentifier)
    ])))

    ## Output Contract
    \(markdownFence(language: "json", markdownJSON([
        "should_revise": "true only when the command is asking for a replacement of previous_text",
        "text": "replacement text when should_revise is true; empty string when false; never include command_word or voice-control suffixes"
    ])))

    Return only JSON matching the response schema.
    """
}

private func markdownJSON(_ object: Any) -> String {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
          ),
          let text = String(data: data, encoding: .utf8)
    else {
        return "null"
    }

    return text
}

private func jsonNullableString(_ value: String?) -> Any {
    if let value {
        return value
    }

    return NSNull()
}

private func optionalMarkdownFence(_ value: String?) -> String {
    guard let value, !value.isEmpty else {
        return "`null`"
    }

    return markdownFence(language: "text", value)
}

private func markdownFence(language: String, _ value: String) -> String {
    let delimiter = markdownFenceDelimiter(for: value)
    return "\(delimiter)\(language)\n\(value)\n\(delimiter)"
}

private func markdownFenceDelimiter(for value: String) -> String {
    var delimiter = "```"
    while value.contains(delimiter) {
        delimiter += "`"
    }
    return delimiter
}

private func openAIRewriteResponseSchema() -> [String: Any] {
    [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "text": [
                "type": "string",
                "description": "The final text to insert, copy, or use as a replacement."
            ]
        ],
        "required": ["text"]
    ]
}

private func geminiRewriteResponseSchema() -> [String: Any] {
    [
        "type": "object",
        "properties": [
            "text": [
                "type": "string",
                "description": "The final text to insert, copy, or use as a replacement."
            ]
        ],
        "required": ["text"]
    ]
}

private func formFillResponseSchema(additionalProperties: Bool?) -> [String: Any] {
    var fieldItem: [String: Any] = [
        "type": "object",
        "properties": [
            "field_id": [
                "type": "integer",
                "description": "The visible field id to fill, or 0 when no confident visible field match exists."
            ],
            "label": [
                "type": "string",
                "description": "The canonical field label inferred from the transcript."
            ],
            "value": [
                "type": "string",
                "description": "The value to put in the field."
            ]
        ],
        "required": ["field_id", "label", "value"]
    ]
    if let additionalProperties {
        fieldItem["additionalProperties"] = additionalProperties
    }

    var schema: [String: Any] = [
        "type": "object",
        "properties": [
            "fields": [
                "type": "array",
                "items": fieldItem
            ]
        ],
        "required": ["fields"]
    ]
    if let additionalProperties {
        schema["additionalProperties"] = additionalProperties
    }
    return schema
}

private func computerUseResponseSchema(additionalProperties: Bool?) -> [String: Any] {
    var stepItem: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": [
                    "click",
                    "focus",
                    "type",
                    "select",
                    "press_key",
                    "scroll",
                    "check",
                    "uncheck",
                    "toggle"
                ]
            ],
            "control_id": [
                "type": "integer",
                "description": "The visible control id to target, or 0 for global key/scroll actions."
            ],
            "label": [
                "type": "string",
                "description": "Short target label for logs and fallback matching."
            ],
            "value": [
                "type": "string",
                "description": "Text/value/option for type or select; empty string otherwise."
            ],
            "key": [
                "type": "string",
                "description": "Key name for press_key; empty string otherwise."
            ],
            "direction": [
                "type": "string",
                "description": "Scroll direction; empty string otherwise."
            ]
        ],
        "required": ["action", "control_id", "label", "value", "key", "direction"]
    ]
    if let additionalProperties {
        stepItem["additionalProperties"] = additionalProperties
    }

    var schema: [String: Any] = [
        "type": "object",
        "properties": [
            "steps": [
                "type": "array",
                "items": stepItem
            ]
        ],
        "required": ["steps"]
    ]
    if let additionalProperties {
        schema["additionalProperties"] = additionalProperties
    }
    return schema
}

private func lastInsertRevisionResponseSchema(additionalProperties: Bool?) -> [String: Any] {
    var schema: [String: Any] = [
        "type": "object",
        "properties": [
            "should_revise": [
                "type": "boolean",
                "description": "Whether the instruction should replace the previous inserted text."
            ],
            "text": [
                "type": "string",
                "description": "Replacement text when should_revise is true; empty string otherwise."
            ]
        ],
        "required": ["should_revise", "text"]
    ]
    if let additionalProperties {
        schema["additionalProperties"] = additionalProperties
    }
    return schema
}

private func decodeMessageContent(_ value: Any?) -> String? {
    if let string = value as? String {
        return string
    }

    if let parts = value as? [[String: Any]] {
        return parts.compactMap { part in
            if let text = part["text"] as? String {
                return text
            }
            return nil
        }
        .joined()
        .nilIfEmpty
    }

    return nil
}

private func decodeRewriteResponse(from text: String) throws -> RewriteResponse {
    let data = Data(text.utf8)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rewritten = object["text"] as? String
    else {
        throw LLMServiceError.invalidResponse("The LLM did not return the expected JSON.")
    }

    return RewriteResponse(text: rewritten.trimmingCharacters(in: .whitespacesAndNewlines))
}

private func decodeFormFillPlan(from text: String) throws -> FormFillPlan {
    let data = Data(text.utf8)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let fields = object["fields"] as? [[String: Any]]
    else {
        throw LLMServiceError.invalidResponse("The LLM did not return the expected form-fill JSON.")
    }

    let assignments = fields.compactMap { field -> FormFillAssignment? in
        guard let label = field["label"] as? String,
              let value = field["value"] as? String
        else {
            return nil
        }
        let fieldID = field["field_id"] as? Int ?? 0
        let cleanedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedValue.isEmpty else { return nil }
        return FormFillAssignment(
            fieldID: fieldID,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            value: cleanedValue
        )
    }

    return FormFillPlan(fields: assignments)
}

private func decodeComputerUsePlan(from text: String) throws -> ComputerUsePlan {
    let data = Data(text.utf8)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let steps = object["steps"] as? [[String: Any]]
    else {
        throw LLMServiceError.invalidResponse("The LLM did not return the expected computer-use JSON.")
    }

    let allowedActions: Set<String> = [
        "click",
        "focus",
        "type",
        "select",
        "press_key",
        "scroll",
        "check",
        "uncheck",
        "toggle"
    ]

    let planSteps = steps.compactMap { step -> ComputerUseStep? in
        guard let action = (step["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              allowedActions.contains(action)
        else {
            return nil
        }

        return ComputerUseStep(
            action: action,
            controlID: step["control_id"] as? Int ?? 0,
            label: (step["label"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            value: (step["value"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            key: (step["key"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? "",
            direction: (step["direction"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
        )
    }

    return ComputerUsePlan(steps: planSteps)
}

private func decodeLastInsertRevisionResponse(from text: String) throws -> LastInsertRevisionResponse {
    let data = Data(text.utf8)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let shouldRevise = object["should_revise"] as? Bool,
          let replacement = object["text"] as? String
    else {
        throw LLMServiceError.invalidResponse("The LLM did not return the expected last-insert revision JSON.")
    }

    return LastInsertRevisionResponse(
        shouldRevise: shouldRevise,
        text: replacement.trimmingCharacters(in: .whitespacesAndNewlines)
    )
}

private func validateHTTP(response: URLResponse, data: Data) throws {
    guard let httpResponse = response as? HTTPURLResponse else { return }
    guard 200..<300 ~= httpResponse.statusCode else {
        let body = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        throw LLMServiceError.http(httpResponse.statusCode, body)
    }
}

private enum LLMServiceError: LocalizedError {
    case missingCredential(String)
    case invalidConfiguration(String)
    case invalidResponse(String)
    case http(Int, String?)

    var errorDescription: String? {
        switch self {
        case .missingCredential(let message), .invalidConfiguration(let message), .invalidResponse(let message):
            return message
        case .http(let statusCode, let body):
            if let body, !body.isEmpty {
                return "LLM request failed with HTTP \(statusCode): \(body)"
            }
            return "LLM request failed with HTTP \(statusCode)."
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
