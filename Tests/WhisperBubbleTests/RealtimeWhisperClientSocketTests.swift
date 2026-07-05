import Foundation
import XCTest
@testable import WhisperBubble

final class RealtimeWhisperClientSocketTests: XCTestCase {
    func testOpenThenReceiveFailureFailsConnectAndReportsSocketError() async throws {
        let socket = FakeRealtimeWebSocketTask(resumeEvent: .open)
        let client = makeClient(socket: socket)
        let errors = MessageRecorder()
        client.onError = { errors.append($0) }

        let connectTask = Task {
            try await client.connect()
        }

        await eventually {
            socket.sentTypes.contains("session.update")
        }
        socket.failReceive(TestSocketError("socket dropped before ready"))

        do {
            try await connectTask.value
            XCTFail("Expected connect to fail when the socket fails before the session is ready.")
        } catch {
            XCTAssertEqual(error.localizedDescription, "socket dropped before ready")
        }

        await eventually {
            errors.values == ["Realtime receive failed: socket dropped before ready"]
        }
    }

    func testCloseDuringHandshakeFailsConnectBeforeSessionUpdate() async throws {
        let socket = FakeRealtimeWebSocketTask(resumeEvent: .closeDuringHandshake)
        let client = makeClient(socket: socket)
        let errors = MessageRecorder()
        client.onError = { errors.append($0) }

        do {
            try await client.connect()
            XCTFail("Expected connect to fail when the websocket closes during handshake.")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Realtime websocket closed during handshake.")
        }

        XCTAssertTrue(socket.sentTypes.isEmpty)
        XCTAssertTrue(errors.values.isEmpty)
    }

    func testReceiveFailureAfterReadyReportsErrorWithoutFailingConnect() async throws {
        let socket = FakeRealtimeWebSocketTask(resumeEvent: .open)
        let client = makeClient(socket: socket)
        let errors = MessageRecorder()
        client.onError = { errors.append($0) }

        let connectTask = Task {
            try await client.connect()
        }

        await eventually {
            socket.sentTypes.contains("session.update")
        }
        try socket.deliverJSON(["type": "session.updated"])
        try await connectTask.value

        socket.failReceive(TestSocketError("socket dropped after ready"))

        await eventually {
            errors.values == ["Realtime receive failed: socket dropped after ready"]
        }
    }

    func testCloseAfterReadyReportsStreamError() async throws {
        let socket = FakeRealtimeWebSocketTask(resumeEvent: .open)
        let client = makeClient(socket: socket)
        let errors = MessageRecorder()
        client.onError = { errors.append($0) }

        let connectTask = Task {
            try await client.connect()
        }

        await eventually {
            socket.sentTypes.contains("session.update")
        }
        try socket.deliverJSON(["type": "session.updated"])
        try await connectTask.value

        socket.closeAfterReady()

        await eventually {
            errors.values == ["Realtime websocket closed."]
        }
    }

    private func makeClient(socket: FakeRealtimeWebSocketTask) -> RealtimeWhisperClient {
        RealtimeWhisperClient(
            config: CodexProxyConfig(
                baseURL: URL(string: "http://127.0.0.1:37373/openai/v1")!,
                apiKey: "test-key",
                transcriptionApiVersion: "2025-04-01-preview"
            ),
            languageCode: "en",
            webSocketTaskFactory: { request, eventHandler in
                socket.attach(request: request, eventHandler: eventHandler)
                return socket
            }
        )
    }

    private func eventually(
        timeoutNanoseconds: UInt64 = 1_000_000_000,
        _ condition: @escaping () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Condition was not met in time", file: file, line: line)
    }
}

private final class FakeRealtimeWebSocketTask: RealtimeWebSocketTasking, @unchecked Sendable {
    enum ResumeEvent {
        case open
        case closeDuringHandshake
    }

    private typealias ReceiveCompletion = @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void

    private let lock = NSLock()
    private let resumeEvent: ResumeEvent
    private weak var eventHandler: RealtimeWebSocketEventHandling?
    private var receiveCompletion: ReceiveCompletion?
    private var queuedResults: [Result<URLSessionWebSocketTask.Message, Error>] = []
    private var sentTextStorage: [String] = []

    init(resumeEvent: ResumeEvent) {
        self.resumeEvent = resumeEvent
    }

    var sentTypes: [String] {
        lock.lock()
        let texts = sentTextStorage
        lock.unlock()

        return texts.compactMap { text in
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                return nil
            }
            return object["type"] as? String
        }
    }

    func attach(request _: URLRequest, eventHandler: RealtimeWebSocketEventHandling) {
        lock.lock()
        self.eventHandler = eventHandler
        lock.unlock()
    }

    func resume() {
        lock.lock()
        let handler = eventHandler
        lock.unlock()

        switch resumeEvent {
        case .open:
            handler?.realtimeWebSocketDidOpen()
        case .closeDuringHandshake:
            handler?.realtimeWebSocketDidClose(closeCode: .goingAway, reason: nil)
        }
    }

    func receive(
        completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void
    ) {
        let queuedResult: Result<URLSessionWebSocketTask.Message, Error>?

        lock.lock()
        if queuedResults.isEmpty {
            receiveCompletion = completionHandler
            queuedResult = nil
        } else {
            queuedResult = queuedResults.removeFirst()
        }
        lock.unlock()

        if let queuedResult {
            completionHandler(queuedResult)
        }
    }

    func send(
        _ message: URLSessionWebSocketTask.Message,
        completionHandler: @escaping @Sendable (Error?) -> Void
    ) {
        if case .string(let text) = message {
            lock.lock()
            sentTextStorage.append(text)
            lock.unlock()
        }
        completionHandler(nil)
    }

    func sendPing(pongReceiveHandler: @escaping @Sendable (Error?) -> Void) {
        pongReceiveHandler(nil)
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {}

    func deliverJSON(_ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        let text = String(data: data, encoding: .utf8)!
        deliver(.success(.string(text)))
    }

    func failReceive(_ error: Error) {
        deliver(.failure(error))
    }

    func closeAfterReady() {
        lock.lock()
        let handler = eventHandler
        lock.unlock()

        handler?.realtimeWebSocketDidClose(closeCode: .goingAway, reason: nil)
    }

    private func deliver(_ result: Result<URLSessionWebSocketTask.Message, Error>) {
        let completion: ReceiveCompletion?

        lock.lock()
        if let receiveCompletion {
            completion = receiveCompletion
            self.receiveCompletion = nil
        } else {
            queuedResults.append(result)
            completion = nil
        }
        lock.unlock()

        completion?(result)
    }
}

private final class MessageRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var values: [String] {
        lock.lock()
        let snapshot = storage
        lock.unlock()
        return snapshot
    }

    func append(_ message: String) {
        lock.lock()
        storage.append(message)
        lock.unlock()
    }
}

private struct TestSocketError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}
