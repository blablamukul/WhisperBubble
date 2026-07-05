import Foundation

protocol RealtimeWebSocketTasking: AnyObject, Sendable {
    func resume()
    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
    func send(
        _ message: URLSessionWebSocketTask.Message,
        completionHandler: @escaping @Sendable (Error?) -> Void
    )
    func sendPing(pongReceiveHandler: @escaping @Sendable (Error?) -> Void)
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

extension URLSessionWebSocketTask: RealtimeWebSocketTasking {}

protocol RealtimeWebSocketEventHandling: AnyObject, Sendable {
    func realtimeWebSocketDidOpen()
    func realtimeWebSocketDidClose(closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

typealias RealtimeWebSocketTaskFactory = @Sendable (
    URLRequest,
    RealtimeWebSocketEventHandling
) -> any RealtimeWebSocketTasking

final class RealtimeWhisperClient: NSObject, RealtimeAudioStreaming, @unchecked Sendable {
    var onDelta: ((String) -> Void)?
    var onCompleted: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let config: CodexProxyConfig
    private let languageCode: String?
    private let webSocketTaskFactory: RealtimeWebSocketTaskFactory?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    private var task: (any RealtimeWebSocketTasking)?
    private let sendQueue = DispatchQueue(label: "WhisperBubble.realtime.send")
    private var isConnected = false
    private var isReady = false
    private var openContinuation: RealtimeContinuationBox?
    private var readyContinuation: RealtimeContinuationBox?

    init(
        config: CodexProxyConfig,
        languageCode: String?,
        webSocketTaskFactory: RealtimeWebSocketTaskFactory? = nil
    ) {
        self.config = config
        self.languageCode = languageCode
        self.webSocketTaskFactory = webSocketTaskFactory
    }

    func connect() async throws {
        var request = URLRequest(url: config.realtimeURL)
        request.timeoutInterval = 15
        if let apiKey = config.apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "api-key")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("whisper-bubble-macos", forHTTPHeaderField: "OpenAI-Safety-Identifier")

        let task = webSocketTaskFactory?(request, self) ?? session.webSocketTask(with: request)
        self.task = task
        isConnected = true
        isReady = false
        receiveLoop()
        try await withCheckedThrowingContinuation { continuation in
            openContinuation = RealtimeContinuationBox(continuation)
            task.resume()
        }

        try await withCheckedThrowingContinuation { continuation in
            readyContinuation = RealtimeContinuationBox(continuation)
            sendSessionUpdate()
        }
    }

    func sendAudio(_ audio: Data) {
        guard isConnected else { return }
        let payload: [String: Any] = [
            "type": "input_audio_buffer.append",
            "audio": audio.base64EncodedString()
        ]
        send(payload)
    }

    func commit() {
        guard isConnected else { return }
        send(["type": "input_audio_buffer.commit"])
    }

    func ping() {
        guard isConnected, let task else { return }
        task.sendPing { [weak self] error in
            if let error {
                self?.onError?("Realtime ping failed: \(error.localizedDescription)")
            }
        }
    }

    func disconnect() {
        isConnected = false
        isReady = false
        openContinuation?.resume(throwing: RealtimeWhisperError.server("Realtime connection closed."))
        openContinuation = nil
        readyContinuation?.resume(throwing: RealtimeWhisperError.server("Realtime session closed."))
        readyContinuation = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func sendSessionUpdate() {
        send(Self.sessionUpdatePayload(languageCode: languageCode))
    }

    static func sessionUpdatePayload(languageCode: String?) -> [String: Any] {
        var transcription: [String: Any] = [
            "model": "gpt-realtime-whisper",
            "delay": "low"
        ]
        if let languageCode, !languageCode.isEmpty {
            transcription["language"] = languageCode
        }

        return [
            "type": "session.update",
            "session": [
                "type": "transcription",
                "audio": [
                    "input": [
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24000
                        ],
                        "transcription": transcription,
                        "turn_detection": NSNull()
                    ]
                ]
            ]
        ]
    }

    private func send(_ payload: [String: Any]) {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8)
        else { return }

        sendQueue.async { [weak self] in
            task.send(.string(text)) { [weak self] error in
                if let error {
                    self?.onError?("Realtime send failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func receiveLoop() {
        task?.receive { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let message):
                self.handle(message)
                if self.isConnected {
                    self.receiveLoop()
                }
            case .failure(let error):
                self.openContinuation?.resume(throwing: error)
                self.openContinuation = nil
                self.readyContinuation?.resume(throwing: error)
                self.readyContinuation = nil
                if self.isConnected {
                    self.onError?("Realtime receive failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data?
        switch message {
        case .string(let text):
            data = text.data(using: .utf8)
        case .data(let messageData):
            data = messageData
        @unknown default:
            data = nil
        }

        guard let data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String
        else {
            return
        }

        switch type {
        case "session.updated":
            isReady = true
            readyContinuation?.resume()
            readyContinuation = nil
        case "conversation.item.input_audio_transcription.delta":
            if let delta = object["delta"] as? String {
                onDelta?(delta)
            }
        case "conversation.item.input_audio_transcription.completed":
            if let transcript = object["transcript"] as? String {
                onCompleted?(transcript)
            }
        case "error":
            let error = object["error"] as? [String: Any]
            let message = error?["message"] as? String ?? "Realtime API returned an error."
            readyContinuation?.resume(throwing: RealtimeWhisperError.server(message))
            readyContinuation = nil
            onError?(message)
        default:
            break
        }
    }
}

extension RealtimeWhisperClient: URLSessionWebSocketDelegate {
    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        realtimeWebSocketDidOpen()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        realtimeWebSocketDidClose(closeCode: closeCode, reason: reason)
    }
}

extension RealtimeWhisperClient: RealtimeWebSocketEventHandling {
    func realtimeWebSocketDidOpen() {
        openContinuation?.resume()
        openContinuation = nil
    }

    func realtimeWebSocketDidClose(closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let wasReady = isReady
        isConnected = false
        isReady = false
        openContinuation?.resume(throwing: RealtimeWhisperError.server("Realtime websocket closed during handshake."))
        openContinuation = nil
        readyContinuation?.resume(throwing: RealtimeWhisperError.server("Realtime websocket closed before session was ready."))
        readyContinuation = nil
        if wasReady {
            onError?("Realtime websocket closed.")
        }
    }
}

private enum RealtimeWhisperError: LocalizedError {
    case server(String)

    var errorDescription: String? {
        switch self {
        case .server(let message):
            message
        }
    }
}

final class RealtimeContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()

        continuation?.resume()
    }

    func resume(throwing error: Error) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()

        continuation?.resume(throwing: error)
    }
}
