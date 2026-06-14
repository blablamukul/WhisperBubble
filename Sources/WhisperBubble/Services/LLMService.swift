import Foundation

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
                    ?? LLMSettings.defaultGeminiModelName
            )
                .rewrite(request)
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
        let endpoint = config.baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 20
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let apiKey = config.apiKey, !apiKey.isEmpty {
            urlRequest.setValue(apiKey, forHTTPHeaderField: "api-key")
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        urlRequest.httpBody = try JSONSerialization.data(
            withJSONObject: chatCompletionsPayload(for: request),
            options: []
        )

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        try validateHTTP(response: response, data: data)

        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = decodeMessageContent(message["content"])
        else {
            throw LLMServiceError.invalidResponse("Azure returned an unexpected chat response.")
        }

        return try decodeRewriteResponse(from: content)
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
}

private struct GeminiRewriteClient {
    let modelName: String

    func rewrite(_ request: RewriteRequest) async throws -> RewriteResponse {
        guard let apiKey = Self.apiKey else {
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
        urlRequest.httpBody = try JSONSerialization.data(
            withJSONObject: generateContentPayload(for: request),
            options: []
        )

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        try validateHTTP(response: response, data: data)

        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = object["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.compactMap({ $0["text"] as? String }).first
        else {
            throw LLMServiceError.invalidResponse("Gemini returned an unexpected response.")
        }

        return try decodeRewriteResponse(from: text)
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

    private static var apiKey: String? {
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

private func userPrompt(for request: RewriteRequest) -> String {
    let selectedText = request.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
    let appProfile = AppDictationProfile.resolve(
        bundleIdentifier: request.bundleIdentifier,
        appName: request.appName
    )
    let payload: [String: Any] = [
        "mode": request.mode.rawValue,
        "instruction": request.mode.promptInstruction,
        "spoken_text": request.spokenText,
        "selected_text": selectedText ?? NSNull(),
        "frontmost_app": request.appName ?? NSNull(),
        "bundle_identifier": request.bundleIdentifier ?? NSNull(),
        "app_profile": [
            "name": appProfile.name,
            "rewrite_style": appProfile.rewriteStyle,
            "submit_hint": appProfile.submitHint
        ],
        "output_contract": [
            "text": "Final text only. No markdown fence unless the requested output itself is markdown."
        ]
    ]

    guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
          let text = String(data: data, encoding: .utf8)
    else {
        return request.spokenText
    }
    return text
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
