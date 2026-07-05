import Foundation
import XCTest
@testable import WhisperBubble

@MainActor
final class AskCoordinatorTests: XCTestCase {
    func testStreamsPartialThenFinalAnswerAndSuggestedAction() async throws {
        let delegate = FakeAskDelegate()
        let answerer = FakeAskAnswerer(
            outcomes: [
                .success(
                    tokens: ["Hel", "lo"],
                    response: AskResponse(answer: "Hello final", suggestedAction: "open zoom link")
                )
            ]
        )
        let coordinator = makeCoordinator(delegate: delegate, answerer: answerer)

        try await coordinator.answerQuestion("  What is this?  ")

        XCTAssertEqual(delegate.askMode, .askAnswer)
        XCTAssertEqual(delegate.transcripts, ["What is this?", "Hel", "Hello", "Hello final"])
        XCTAssertEqual(delegate.resultPresentation?.kind, .answer)
        XCTAssertEqual(delegate.resultPresentation?.summary, "Hello final")
        XCTAssertEqual(delegate.resultPresentation?.items, [
            ResultItem(label: "Suggested action", value: "open zoom link")
        ])
        XCTAssertTrue(coordinator.canRunSuggestedAction(mode: .askAnswer))
        XCTAssertEqual(coordinator.resolvedComputerUseInstruction("do it"), "open zoom link")
        XCTAssertEqual(answerer.requests.first?.context.visibleText, ["selected error"])
    }

    func testPartialAnswerSurvivesStreamingError() async throws {
        let delegate = FakeAskDelegate()
        let answerer = FakeAskAnswerer(
            outcomes: [
                .failureAfterTokens(tokens: ["Partial answer"], error: TestAskError.streamDropped)
            ]
        )
        let coordinator = makeCoordinator(delegate: delegate, answerer: answerer)

        try await coordinator.answerQuestion("Explain this")

        XCTAssertEqual(delegate.askMode, .askAnswer)
        XCTAssertEqual(delegate.resultPresentation?.summary, "Partial answer")
        XCTAssertEqual(delegate.resultPresentation?.items, [
            ResultItem(label: "Status", value: "Connection dropped; showing partial answer.")
        ])
        XCTAssertFalse(coordinator.canRunSuggestedAction(mode: .askAnswer))
    }

    func testMetricsRecordPartialDropAndFullFailure() async throws {
        let originalOptOut = AdvancedSettingsStore.loadMetricsOptOut()
        AdvancedSettingsStore.saveMetricsOptOut(false)
        defer {
            AdvancedSettingsStore.saveMetricsOptOut(originalOptOut)
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperBubbleAskMetricsTests-\(UUID().uuidString)", isDirectory: true)
        let metricsStore = MetricsStore(fileURL: directory.appendingPathComponent("metrics.json"))
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let partialDelegate = FakeAskDelegate()
        let partialAnswerer = FakeAskAnswerer(
            outcomes: [
                .failureAfterTokens(tokens: ["Partial answer"], error: TestAskError.streamDropped)
            ]
        )
        let partialCoordinator = makeCoordinator(
            delegate: partialDelegate,
            answerer: partialAnswerer,
            metricsStore: metricsStore
        )

        try await partialCoordinator.answerQuestion("Explain this")

        var snapshot = metricsStore.currentSnapshot()
        XCTAssertEqual(snapshot.counter(MetricKey.askPartialStreamDrop), 1)
        XCTAssertEqual(snapshot.counter(MetricKey.askFailure), 0)
        XCTAssertEqual(snapshot.histogramCount(MetricKey.askLatencyMilliseconds), 1)

        let failureDelegate = FakeAskDelegate()
        let failureAnswerer = FakeAskAnswerer(
            outcomes: [
                .failureAfterTokens(tokens: [], error: TestAskError.streamDropped)
            ]
        )
        let failureCoordinator = makeCoordinator(
            delegate: failureDelegate,
            answerer: failureAnswerer,
            metricsStore: metricsStore
        )

        do {
            try await failureCoordinator.answerQuestion("Explain this")
            XCTFail("Expected Ask failure without a partial answer.")
        } catch {
            XCTAssertEqual(error.localizedDescription, TestAskError.streamDropped.localizedDescription)
        }

        snapshot = metricsStore.currentSnapshot()
        XCTAssertEqual(snapshot.counter(MetricKey.askPartialStreamDrop), 1)
        XCTAssertEqual(snapshot.counter(MetricKey.askFailure), 1)
        XCTAssertEqual(snapshot.histogramCount(MetricKey.askLatencyMilliseconds), 1)
    }

    func testFollowUpIncludesPreviousTurnAndSubtitle() async throws {
        let delegate = FakeAskDelegate()
        let answerer = FakeAskAnswerer(
            outcomes: [
                .success(tokens: [], response: AskResponse(answer: "Herman Melville", suggestedAction: "")),
                .success(tokens: [], response: AskResponse(answer: "1851", suggestedAction: ""))
            ]
        )
        let coordinator = makeCoordinator(delegate: delegate, answerer: answerer)

        try await coordinator.answerQuestion("Who wrote Moby Dick?")
        try await coordinator.answerQuestion("When was it published?")

        XCTAssertEqual(answerer.requests.count, 2)
        XCTAssertEqual(
            answerer.requests[1].previousTurns,
            [AskTurn(question: "Who wrote Moby Dick?", answer: "Herman Melville")]
        )
        XCTAssertEqual(delegate.resultPresentation?.summary, "1851")
        XCTAssertEqual(delegate.resultPresentation?.subtitle, "2nd question")
    }

    func testLongAnswerIgnoresSparseEnrichmentDisplaySpec() async throws {
        let delegate = FakeAskDelegate()
        let streamedAnswer = """
        Latency is the time it takes for a single unit of data to travel from its source to its destination, often measured as delay or response time. Throughput is the total amount of data that can be processed or transferred over a network or system within a specific period, representing the capacity or speed of the system under load.
        """
        let sparseSpec = ResultDisplaySpec(
            version: 1,
            surface: "result_card",
            title: "Latency vs. Throughput",
            subtitle: "Key Performance Metrics",
            tone: .neutral,
            size: .standard,
            source: "Networking Fundamentals",
            timestamp: "2023-10-27T10:00:00Z",
            blocks: [
                ResultDisplayBlock(
                    type: .keyValueList,
                    title: "Core Definitions",
                    text: "",
                    value: "",
                    label: "",
                    caption: "",
                    status: "",
                    home: "",
                    homeScore: "",
                    away: "",
                    awayScore: "",
                    tone: .neutral,
                    items: [
                        ResultDisplayItem(
                            label: "Latency",
                            value: "Time per unit",
                            detail: "",
                            tone: .blue,
                            title: "",
                            subtitle: "",
                            caption: "",
                            rank: "",
                            badges: []
                        ),
                        ResultDisplayItem(
                            label: "Throughput",
                            value: "Volume over time",
                            detail: "",
                            tone: .green,
                            title: "",
                            subtitle: "",
                            caption: "",
                            rank: "",
                            badges: []
                        )
                    ],
                    headers: [],
                    rows: []
                )
            ]
        )
        let answerer = FakeAskAnswerer(
            outcomes: [
                .success(
                    tokens: ["Latency is the time it takes"],
                    response: AskResponse(
                        answer: streamedAnswer,
                        suggestedAction: "",
                        displaySpec: sparseSpec
                    )
                )
            ]
        )
        let coordinator = makeCoordinator(delegate: delegate, answerer: answerer)

        try await coordinator.answerQuestion("What is the difference between latency and throughput?")

        XCTAssertEqual(delegate.resultPresentation?.summary, streamedAnswer)
        XCTAssertNil(delegate.resultPresentation?.displaySpec)
        XCTAssertEqual(delegate.resultPresentation?.displayTitle, "Answer")
    }

    private func makeCoordinator(
        delegate: FakeAskDelegate,
        answerer: FakeAskAnswerer,
        metricsStore: MetricsStore = MetricsStore(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("WhisperBubbleAskCoordinatorTests-\(UUID().uuidString).json")
        )
    ) -> AskCoordinator {
        AskCoordinator(
            delegate: delegate,
            accessibilityBridge: AccessibilityBridge(),
            answerServiceFactory: { _, _ in answerer },
            contextProvider: {
                AskContext(
                    appName: "TextEdit",
                    bundleIdentifier: "com.apple.TextEdit",
                    windowTitle: "Notes",
                    selectedText: "selected text",
                    visibleText: ["selected error"]
                )
            },
            metricsStore: metricsStore
        )
    }
}

@MainActor
private final class FakeAskDelegate: AskCoordinatorDelegate {
    var commandWord = "bubble"
    var llmSettings = LLMSettings(
        provider: .azureOpenAI,
        azureModelName: LLMSettings.defaultAzureModelName,
        geminiModelName: LLMSettings.defaultGeminiModelName,
        computerUseProvider: .azureOpenAI,
        azureComputerUseModelName: LLMSettings.defaultAzureComputerUseModelName,
        geminiComputerUseModelName: LLMSettings.defaultGeminiComputerUseModelName,
        azureComputerUseReasoningEffort: LLMSettings.defaultAzureComputerUseReasoningEffort,
        geminiComputerUseThinkingLevel: LLMSettings.defaultGeminiComputerUseThinkingLevel,
        computerUseFullAccess: false,
        geminiAPIKey: ""
    )
    var askAppContext: AppContext?
    var askSelectedText: String?
    var askFocusedFrame: CGRect?
    var askLevel: Double = 0
    var askMode: BubbleMode = .idle
    var resultPresentation: ResultPresentation?
    var resultCopied = false
    var transcripts: [String] = []
    var showCount = 0

    func askCurrentConfig() -> CodexProxyConfig {
        CodexProxyConfig(
            baseURL: URL(string: "http://127.0.0.1:37373/openai/v1")!,
            apiKey: nil,
            transcriptionApiVersion: "2025-04-01-preview"
        )
    }

    func askSetTranscript(_ text: String, animated _: Bool) {
        transcripts.append(text)
    }

    func askShowBubble() {
        showCount += 1
    }
}

private final class FakeAskAnswerer: AskAnswering, @unchecked Sendable {
    enum Outcome {
        case success(tokens: [String], response: AskResponse)
        case failureAfterTokens(tokens: [String], error: Error)
    }

    private let lock = NSLock()
    private var outcomes: [Outcome]
    private var requestStorage: [AskRequest] = []

    init(outcomes: [Outcome]) {
        self.outcomes = outcomes
    }

    var requests: [AskRequest] {
        lock.withLock {
            requestStorage
        }
    }

    func answerStreaming(
        _ request: AskRequest,
        onToken: @Sendable @escaping (String) async -> Void
    ) async throws -> AskResponse {
        let outcome = lock.withLock {
            requestStorage.append(request)
            return outcomes.isEmpty
                ? .success(tokens: [], response: AskResponse(answer: "", suggestedAction: ""))
                : outcomes.removeFirst()
        }

        switch outcome {
        case .success(let tokens, let response):
            for token in tokens {
                await onToken(token)
            }
            return response
        case .failureAfterTokens(let tokens, let error):
            for token in tokens {
                await onToken(token)
            }
            throw error
        }
    }
}

private enum TestAskError: LocalizedError {
    case streamDropped

    var errorDescription: String? {
        "stream dropped"
    }
}
