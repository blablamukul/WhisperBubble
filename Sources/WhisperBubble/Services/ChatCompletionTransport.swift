import Foundation
import OSLog

let llmLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "LLM"
)

struct LLMHTTPDataResult {
    let data: Data
    let response: URLResponse
    let attemptCount: Int
}

struct LLMHTTPTransportError: LocalizedError {
    let underlying: Error
    let attemptCount: Int

    var errorDescription: String? {
        underlying.localizedDescription
    }
}

struct ChatCompletionTransportRequest {
    let provider: String
    let model: String
    let request: URLRequest
    let payload: [String: Any]
}

protocol ChatCompletionTransport {
    var provider: String { get }
    var model: String { get }

    func makeRequest(payload: [String: Any], operation: String) throws -> ChatCompletionTransportRequest
    func extractContent(from data: Data) throws -> String
}

struct AzureChatCompletionTransport: ChatCompletionTransport {
    let config: CodexProxyConfig
    let model: String

    var provider: String { "azure" }

    func makeRequest(payload: [String: Any], operation: String) throws -> ChatCompletionTransportRequest {
        let endpoint = config.baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = LLMRetryPolicy.timeoutInterval(operation: operation, default: 20)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let apiKey = config.apiKey, !apiKey.isEmpty {
            urlRequest.setValue(apiKey, forHTTPHeaderField: "api-key")
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        return ChatCompletionTransportRequest(
            provider: provider,
            model: model,
            request: urlRequest,
            payload: payload
        )
    }

    func extractContent(from data: Data) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = decodeMessageContent(message["content"])
        else {
            throw LLMServiceError.invalidResponse("Azure returned an unexpected chat response.")
        }

        return content
    }
}

struct GeminiChatCompletionTransport: ChatCompletionTransport {
    let model: String
    let configuredAPIKey: String

    var provider: String { "gemini" }

    func makeRequest(payload: [String: Any], operation: String) throws -> ChatCompletionTransportRequest {
        guard let apiKey = geminiAPIKey(configuredAPIKey: configuredAPIKey) else {
            throw LLMServiceError.missingCredential("No Gemini API key found in GEMINI_API_KEY, GOOGLE_API_KEY, or GOOGLE_GENERATIVE_AI_API_KEY.")
        }

        guard let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(apiKey)")
        else {
            throw LLMServiceError.invalidConfiguration("Invalid Gemini model name.")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = LLMRetryPolicy.timeoutInterval(operation: operation, default: 20)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        return ChatCompletionTransportRequest(
            provider: provider,
            model: model,
            request: urlRequest,
            payload: payload
        )
    }

    func extractContent(from data: Data) throws -> String {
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
}

func performChatCompletionTransportRequest(
    transport: ChatCompletionTransport,
    payload: [String: Any],
    operation: String
) async throws -> String {
    let transportRequest = try transport.makeRequest(payload: payload, operation: operation)
    let requestBodyCount = transportRequest.request.httpBody?.count ?? 0

    llmLogger.notice(
        "LLM request started provider=\(transportRequest.provider, privacy: .public) operation=\(operation, privacy: .public) model=\(transportRequest.model, privacy: .public) requestBytes=\(requestBodyCount, privacy: .public)"
    )

    let requestTraceURL = LLMDebugTraceStore.writeRequest(
        operation: operation,
        provider: transportRequest.provider,
        model: transportRequest.model,
        requestPayload: transportRequest.payload
    )
    if let requestTraceURL {
        llmLogger.notice(
            "LLM trace request written operation=\(operation, privacy: .public) path=\(requestTraceURL.path, privacy: .public)"
        )
    }

    let result: LLMHTTPDataResult
    do {
        result = try await performLLMHTTPRequest(transportRequest.request, operation: operation)
    } catch {
        let attemptCount = (error as? LLMHTTPTransportError)?.attemptCount ?? 1
        if let errorTraceURL = LLMDebugTraceStore.writeError(
            to: requestTraceURL,
            operation: operation,
            provider: transportRequest.provider,
            model: transportRequest.model,
            requestPayload: transportRequest.payload,
            error: error,
            attemptCount: attemptCount
        ) {
            llmLogger.error(
                "LLM trace error written operation=\(operation, privacy: .public) path=\(errorTraceURL.path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
        }
        throw error
    }

    let data = result.data
    let response = result.response
    let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
    if let traceURL = LLMDebugTraceStore.writeResponse(
        to: requestTraceURL,
        operation: operation,
        provider: transportRequest.provider,
        model: transportRequest.model,
        requestPayload: transportRequest.payload,
        responseStatus: statusCode,
        responseData: data,
        attemptCount: result.attemptCount
    ) {
        llmLogger.notice(
            "LLM trace written operation=\(operation, privacy: .public) path=\(traceURL.path, privacy: .public)"
        )
    }
    llmLogger.notice(
        "LLM request completed provider=\(transportRequest.provider, privacy: .public) operation=\(operation, privacy: .public) status=\(statusCode, privacy: .public) responseBytes=\(data.count, privacy: .public)"
    )
    try validateHTTP(response: response, data: data)
    return try transport.extractContent(from: data)
}

func geminiAPIKey(configuredAPIKey: String) -> String? {
    let cleaned = configuredAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleaned.isEmpty {
        return cleaned
    }

    let environment = ProcessInfo.processInfo.environment
    return ["GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_GENERATIVE_AI_API_KEY"]
        .compactMap { environment[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty }
}

enum LLMRetryPolicy {
    static func maxAttempts(operation: String) -> Int {
        operation == "computer_use_agent" ? 1 : 2
    }

    /// Computer-use turns carry large observations plus a screenshot and run
    /// with visible reasoning effort; they need far more headroom than the
    /// short dictation-oriented calls.
    static func timeoutInterval(operation: String, default defaultInterval: TimeInterval) -> TimeInterval {
        switch operation {
        case "computer_use_agent":
            120
        case "computer_use", "computer_use_result_finalization":
            60
        default:
            defaultInterval
        }
    }

    static func shouldRetryStatus(_ status: Int) -> Bool {
        status == 429 || (500...599).contains(status)
    }

    static func shouldRetryURLErrorCode(_ code: Int) -> Bool {
        [
            NSURLErrorTimedOut,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorDNSLookupFailed,
            NSURLErrorNotConnectedToInternet,
            NSURLErrorInternationalRoamingOff,
            NSURLErrorCallIsActive,
            NSURLErrorDataNotAllowed
        ].contains(code)
    }
}

func performLLMHTTPRequest(
    _ request: URLRequest,
    operation: String
) async throws -> LLMHTTPDataResult {
    let maxAttempts = LLMRetryPolicy.maxAttempts(operation: operation)
    var attempt = 1

    while true {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if attempt < maxAttempts,
               shouldRetryLLMResponse(response) {
                await sleepBeforeLLMRetry(attempt: attempt)
                attempt += 1
                continue
            }
            return LLMHTTPDataResult(data: data, response: response, attemptCount: attempt)
        } catch {
            guard attempt < maxAttempts,
                  shouldRetryLLMError(error)
            else {
                throw LLMHTTPTransportError(underlying: error, attemptCount: attempt)
            }
            await sleepBeforeLLMRetry(attempt: attempt)
            attempt += 1
        }
    }
}

private func shouldRetryLLMResponse(_ response: URLResponse) -> Bool {
    guard let status = (response as? HTTPURLResponse)?.statusCode else {
        return false
    }
    return LLMRetryPolicy.shouldRetryStatus(status)
}

private func shouldRetryLLMError(_ error: Error) -> Bool {
    let nsError = error as NSError
    guard nsError.domain == NSURLErrorDomain else {
        return false
    }
    return LLMRetryPolicy.shouldRetryURLErrorCode(nsError.code)
}

private func sleepBeforeLLMRetry(attempt: Int) async {
    let jitterMilliseconds = UInt64(Int.random(in: 400...800))
    llmLogger.notice("LLM retry scheduled attempt=\(attempt + 1, privacy: .public) delayMs=\(jitterMilliseconds, privacy: .public)")
    try? await Task.sleep(nanoseconds: jitterMilliseconds * 1_000_000)
}
