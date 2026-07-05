import Foundation
import XCTest
@testable import WhisperBubble

@MainActor
final class RealtimeSessionCoordinatorTests: XCTestCase {
    func testReleaseBeforeConnectSendsBufferedAudioAndPendingCommitAfterAttach() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        let client = FakeRealtimeClient()
        let coordinator = makeCoordinator(delegate: delegate, audio: audio, clients: [client])

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x01, 0x02]))
        coordinator.end()

        await eventually {
            client.events == [.connect, .audio(Data([0x01, 0x02])), .commit]
        }
        XCTAssertEqual(delegate.modes.last, .finishing)
    }

    func testFirstConnectFailureRetriesAndKeepsBufferedAudio() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        let first = FakeRealtimeClient(connectResult: .failure(TestError.connectFailed))
        let second = FakeRealtimeClient()
        let coordinator = makeCoordinator(delegate: delegate, audio: audio, clients: [first, second])

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x0A]))

        await eventually {
            delegate.modes.contains(.reconnecting)
                && second.events.contains(.audio(Data([0x0A])))
        }
        XCTAssertTrue(first.events.contains(.disconnect))
    }

    func testSecondConnectFailureFallsBackAfterRelease() async {
        let audio = FakeAudioCapture()
        let fallback = FakeFallbackTranscriber(result: .success("offline words"))
        let delegate = FakeRealtimeDelegate()
        let first = FakeRealtimeClient(connectResult: .failure(TestError.connectFailed))
        let second = FakeRealtimeClient(connectResult: .failure(TestError.connectFailed))
        let coordinator = makeCoordinator(
            delegate: delegate,
            audio: audio,
            fallback: fallback,
            clients: [first, second]
        )

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x0B, 0x0C]))

        await eventually { delegate.modes.last == .offlineListening }
        coordinator.end()

        await eventually {
            delegate.completions == [Completion(text: "offline words", source: .offlineFallback)]
        }
        XCTAssertEqual(fallback.audio, Data([0x0B, 0x0C]))
    }

    func testStreamErrorAfterAttachUsesRetainedAudioForFallbackOnRelease() async {
        let audio = FakeAudioCapture()
        let fallback = FakeFallbackTranscriber(result: .success("retained fallback"))
        let delegate = FakeRealtimeDelegate()
        let client = FakeRealtimeClient()
        let coordinator = makeCoordinator(
            delegate: delegate,
            audio: audio,
            fallback: fallback,
            clients: [client]
        )

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x01]))
        await eventually { client.events.contains(.audio(Data([0x01]))) }

        client.onError?("socket dropped")
        await eventually { delegate.modes.last == .offlineListening }

        audio.emitChunk(Data([0x02]))
        coordinator.end()

        await eventually {
            delegate.completions == [Completion(text: "retained fallback", source: .offlineFallback)]
        }
        XCTAssertEqual(fallback.audio, Data([0x01, 0x02]))
    }

    func testEmptyPreviewFallbackDoesNotBlockLateRealtimeFinal() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        let client = FakeRealtimeClient()
        let coordinator = makeCoordinator(
            delegate: delegate,
            audio: audio,
            clients: [client],
            completionFallbackDelayOverride: 0.01
        )

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x21]))
        await eventually { client.events.contains(.audio(Data([0x21]))) }

        coordinator.end()

        try? await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertTrue(delegate.completions.isEmpty)

        client.onCompleted?("full transcript")

        await eventually {
            delegate.completions == [Completion(text: "full transcript", source: .realtimeFinal)]
        }
    }

    func testHandsFreeStopsOnlyAfterDeltaAndSustainedLowLevel() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        delegate.handsFreeSilenceDuration = 0
        delegate.handsFreeSilenceThreshold = 0.1
        let client = FakeRealtimeClient()
        let coordinator = makeCoordinator(delegate: delegate, audio: audio, clients: [client])

        try? coordinator.begin(dedicatedAsk: false, locked: true)
        audio.emitLevel(0.0)
        XCTAssertEqual(delegate.stopHandsFreeCount, 0)

        await eventually { client.events.contains(.connect) }
        client.onDelta?("hello")
        audio.emitLevel(0.0)
        audio.emitLevel(0.0)

        await eventually { delegate.stopHandsFreeCount == 1 }
    }

    func testNormalPushToTalkIgnoresHandsFreeSilenceDetector() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        delegate.handsFreeSilenceDuration = 0
        delegate.handsFreeSilenceThreshold = 0.1
        let client = FakeRealtimeClient()
        let coordinator = makeCoordinator(delegate: delegate, audio: audio, clients: [client])

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        await eventually { client.events.contains(.connect) }

        client.onDelta?("hello")
        audio.emitLevel(0.0)
        audio.emitLevel(0.0)

        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(delegate.stopHandsFreeCount, 0)
    }

    func testPrewarmedMatchingClientIsConsumedWithoutColdConnect() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        delegate.prewarmConnectionEnabled = true
        let warmed = FakeRealtimeClient()
        let cold = FakeRealtimeClient()
        let coordinator = makeCoordinator(delegate: delegate, audio: audio, clients: [warmed, cold])

        coordinator.ensurePrewarmed()
        await eventually { warmed.events.contains(.connect) }

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x44]))

        await eventually { warmed.events.contains(.audio(Data([0x44]))) }
        XCTAssertFalse(cold.events.contains(.connect))
    }

    func testPrewarmIdentityMismatchDisconnectsWarmClientAndUsesColdConnect() async {
        let audio = FakeAudioCapture()
        let delegate = FakeRealtimeDelegate()
        delegate.prewarmConnectionEnabled = true
        let warmed = FakeRealtimeClient()
        let cold = FakeRealtimeClient()
        let coordinator = makeCoordinator(delegate: delegate, audio: audio, clients: [warmed, cold])

        coordinator.ensurePrewarmed()
        await eventually { warmed.events.contains(.connect) }

        delegate.languageCode = "hi"
        try? coordinator.begin(dedicatedAsk: false, locked: false)
        audio.emitChunk(Data([0x55]))

        await eventually {
            warmed.events.contains(.disconnect)
                && cold.events.contains(.connect)
                && cold.events.contains(.audio(Data([0x55])))
        }
    }

    func testCancelStopsAudioDisconnectsAndSuppressesLaterFallbackCompletion() async {
        let audio = FakeAudioCapture()
        let fallback = FakeFallbackTranscriber(result: .success("should not arrive"))
        let delegate = FakeRealtimeDelegate()
        let client = FakeRealtimeClient()
        let coordinator = makeCoordinator(
            delegate: delegate,
            audio: audio,
            fallback: fallback,
            clients: [client]
        )

        try? coordinator.begin(dedicatedAsk: false, locked: false)
        await eventually { client.events.contains(.connect) }

        coordinator.cancel()
        client.onCompleted?("late")

        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(audio.didStop)
        XCTAssertTrue(client.events.contains(.disconnect))
        XCTAssertTrue(delegate.completions.isEmpty)
    }

    private func makeCoordinator(
        delegate: FakeRealtimeDelegate,
        audio: FakeAudioCapture,
        fallback: FakeFallbackTranscriber = FakeFallbackTranscriber(result: .success("fallback")),
        clients: [FakeRealtimeClient],
        completionFallbackDelayOverride: TimeInterval? = nil
    ) -> RealtimeSessionCoordinator {
        var remaining = clients
        return RealtimeSessionCoordinator(
            delegate: delegate,
            audioCapture: audio,
            fallbackTranscriptionService: fallback,
            clientFactory: { _, _ in
                guard !remaining.isEmpty else {
                    return FakeRealtimeClient()
                }
                return remaining.removeFirst()
            },
            retryDelayNanoseconds: 0,
            completionFallbackDelayOverride: completionFallbackDelayOverride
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

private struct Completion: Equatable {
    let text: String
    let source: TranscriptionCompletionSource
}

private final class FakeRealtimeDelegate: RealtimeSessionCoordinatorDelegate, RealtimeSessionTranscriptProviding {
    var prewarmConnectionEnabled = false
    var handsFreeSilenceDuration = 2.5
    var handsFreeSilenceThreshold = 0.05
    var languageCode: String? = "en"
    var transcript = ""
    var modes: [BubbleMode] = []
    var completions: [Completion] = []
    var failures: [String] = []
    var handsFreeChanges: [Bool] = []
    var stopHandsFreeCount = 0

    func realtimeCurrentConfig() -> CodexProxyConfig {
        CodexProxyConfig(
            baseURL: URL(string: "http://127.0.0.1:37373/openai/v1")!,
            apiKey: nil,
            transcriptionApiVersion: "2025-04-01-preview"
        )
    }

    func realtimeCurrentLanguageCode() -> String? {
        languageCode
    }

    func realtimeSetMode(_ mode: BubbleMode) {
        modes.append(mode)
    }

    func realtimeDidUpdateLevel(_ level: Double) {}

    func realtimeDidReceiveDelta(_ delta: String) {
        transcript += delta
    }

    func realtimeDidComplete(_ text: String, source: TranscriptionCompletionSource) {
        completions.append(Completion(text: text, source: source))
    }

    func realtimeDidFail(_ message: String) {
        failures.append(message)
    }

    func realtimeDidChangeHandsFreeListening(_ isListening: Bool) {
        handsFreeChanges.append(isListening)
    }

    func realtimeShouldStopHandsFreeDictation() {
        stopHandsFreeCount += 1
    }

    func realtimeCurrentTranscript() -> String {
        transcript
    }
}

private final class FakeAudioCapture: AudioCapturing, @unchecked Sendable {
    private var onChunk: ((Data) -> Void)?
    private var onLevel: ((Double) -> Void)?
    private(set) var didStart = false
    private(set) var didStop = false

    func start(
        onChunk: @escaping (Data) -> Void,
        onLevel: @escaping (Double) -> Void,
        onError: ((Error) -> Void)?
    ) throws {
        self.onChunk = onChunk
        self.onLevel = onLevel
        didStart = true
    }

    func stop() {
        didStop = true
    }

    func emitChunk(_ data: Data) {
        onChunk?(data)
    }

    func emitLevel(_ level: Double) {
        onLevel?(level)
    }
}

private final class FakeFallbackTranscriber: FallbackTranscribing, @unchecked Sendable {
    private let result: Result<String, Error>
    private(set) var audio = Data()

    init(result: Result<String, Error>) {
        self.result = result
    }

    func transcribe(pcm16Mono24k audio: Data, languageCode: String?) async throws -> String {
        self.audio = audio
        return try result.get()
    }
}

private final class FakeRealtimeClient: RealtimeSessionClient, @unchecked Sendable {
    enum Event: Equatable {
        case connect
        case audio(Data)
        case commit
        case disconnect
        case ping
    }

    private let lock = NSLock()
    private let connectResult: Result<Void, Error>
    var onDelta: ((String) -> Void)?
    var onCompleted: ((String) -> Void)?
    var onError: ((String) -> Void)?
    private var recordedEvents: [Event] = []

    init(connectResult: Result<Void, Error> = .success(())) {
        self.connectResult = connectResult
    }

    var events: [Event] {
        lock.lock()
        let snapshot = recordedEvents
        lock.unlock()
        return snapshot
    }

    func connect() async throws {
        record(.connect)
        return try connectResult.get()
    }

    func sendAudio(_ audio: Data) {
        record(.audio(audio))
    }

    func commit() {
        record(.commit)
    }

    func disconnect() {
        record(.disconnect)
    }

    func ping() {
        record(.ping)
    }

    private func record(_ event: Event) {
        lock.lock()
        recordedEvents.append(event)
        lock.unlock()
    }
}

private enum TestError: LocalizedError {
    case connectFailed

    var errorDescription: String? {
        "connect failed"
    }
}
