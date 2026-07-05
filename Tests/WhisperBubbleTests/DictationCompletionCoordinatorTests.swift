import XCTest
@preconcurrency import ApplicationServices
@testable import WhisperBubble

@MainActor
final class DictationCompletionCoordinatorTests: XCTestCase {
    func testLateRealtimeFinalAfterPreviewFallbackOffersFullTranscriptUpdate() async {
        let delegate = FakeDictationCompletionDelegate()
        let coordinator = DictationCompletionCoordinator(delegate: delegate)

        coordinator.prepareForNewDictation(dedicatedAsk: false)
        coordinator.complete(with: "short transcript", source: .previewFallback)

        await eventually {
            delegate.mode == .inserted
                && delegate.insertedTexts == ["short transcript"]
        }

        coordinator.complete(with: "short transcript with the missing ending", source: .realtimeFinal)

        await eventually {
            delegate.mode == .transcriptUpdateAvailable
                && delegate.transcriptUpdateCandidate == "short transcript with the missing ending"
        }

        XCTAssertEqual(delegate.transcripts.last, "short transcript with the missing ending")
        XCTAssertEqual(delegate.resetCount, 1)
        XCTAssertEqual(delegate.showBubbleCount, 1)
    }

    func testDedicatedAskUsesPersonalizedTranscript() async {
        let delegate = FakeDictationCompletionDelegate()
        delegate.personalizationSettings = PersonalizationSettings(
            replacements: [
                TextReplacementRule(trigger: "kts", replacement: "Kloud Tech Solutions")
            ]
        )
        let coordinator = DictationCompletionCoordinator(delegate: delegate)

        coordinator.prepareForNewDictation(dedicatedAsk: true)
        coordinator.complete(with: "what is kts", source: .realtimeFinal)

        await eventually {
            delegate.askedQuestions == ["what is Kloud Tech Solutions"]
                && delegate.dedicatedAskModeActive == false
        }

        XCTAssertEqual(delegate.resetCount, 1)
    }

    func testEnglishDevanagariTranscriptRepairsBeforeInsert() async {
        let delegate = FakeDictationCompletionDelegate()
        delegate.languageCode = "en"
        delegate.repairedTranscript = "WhisperBubble manual matrix text edit one"
        let coordinator = DictationCompletionCoordinator(delegate: delegate)

        coordinator.prepareForNewDictation(dedicatedAsk: false)
        coordinator.complete(with: "विस्पर बबल मैनुअल मैट्रिक्स टेक्स्ट एडिट वन", source: .realtimeFinal)

        await eventually {
            delegate.insertedTexts == ["WhisperBubble manual matrix text edit one"]
        }

        XCTAssertEqual(delegate.transcriptRepairRequests.map(\.rawTranscript), [
            "विस्पर बबल मैनुअल मैट्रिक्स टेक्स्ट एडिट वन"
        ])
    }

    func testDoItCommandForwardsEmptyInstructionForAskSuggestedActionResolution() async {
        let delegate = FakeDictationCompletionDelegate()
        let coordinator = DictationCompletionCoordinator(delegate: delegate)

        coordinator.prepareForNewDictation(dedicatedAsk: false)
        coordinator.complete(with: "do it bubble", source: .realtimeFinal)

        await eventually {
            delegate.computerUseInstructions == [""]
        }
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

@MainActor
private final class FakeDictationCompletionDelegate: DictationCompletionCoordinatorDelegate {
    var mode: BubbleMode = .idle
    var editableTranscript = ""
    var resultPresentation: ResultPresentation?
    var resultCopied = false
    var transcriptUpdateCandidate: String?
    var commandFeedback: DictationCommandFeedback?
    var dedicatedAskModeActive = false
    var voiceCommandsEnabled = true
    var commandWord = "bubble"
    var personalizationSettings = PersonalizationSettings.empty
    var computerUseRoutines: [ComputerUseRoutine] = []
    var dictationMode: DictationMode = .automatic
    var languageCode: String? = "en"
    var repairedTranscript: String?
    var llmSettings = LLMSettings(
        provider: .azureOpenAI,
        azureModelName: LLMSettings.defaultAzureModelName,
        geminiModelName: LLMSettings.defaultGeminiModelName,
        computerUseProvider: .azureOpenAI,
        azureComputerUseModelName: LLMSettings.defaultAzureComputerUseModelName,
        geminiComputerUseModelName: LLMSettings.defaultGeminiComputerUseModelName,
        azureComputerUseReasoningEffort: LLMSettings.defaultAzureComputerUseReasoningEffort,
        geminiComputerUseThinkingLevel: LLMSettings.defaultGeminiComputerUseThinkingLevel,
        computerUseFullAccess: LLMSettings.defaultComputerUseFullAccess,
        geminiAPIKey: ""
    )
    var historyEnabled = true
    var completionCurrentTranscript: String { transcripts.last ?? "" }
    let completionAccessibilityBridge = AccessibilityBridge()
    let completionInsertionService: InsertionService
    var completionPendingSelectedText: String?
    var completionPendingAppContext: AppContext? = AppContext(
        name: "TextEdit",
        bundleIdentifier: "com.apple.TextEdit",
        processIdentifier: 4242
    )
    var completionPendingFocusedFrame: CGRect? = CGRect(x: 40, y: 50, width: 320, height: 44)
    var completionPendingFocusedTextElement: AXUIElement?
    private let insertionClient: RecordingTextInsertionClient
    private(set) var transcripts: [String] = []
    private(set) var insertedTexts: [String] = []
    private(set) var resetCount = 0
    private(set) var showBubbleCount = 0
    private(set) var closeDelays: [TimeInterval] = []
    private(set) var failures: [String] = []
    private(set) var history: [(text: String, outcome: DictationHistoryOutcome)] = []
    private(set) var computerUseInstructions: [String] = []
    private(set) var askedQuestions: [String] = []
    private(set) var transcriptRepairRequests: [TranscriptRepairRequest] = []

    init() {
        let insertionClient = RecordingTextInsertionClient()
        self.insertionClient = insertionClient
        self.completionInsertionService = InsertionService(client: insertionClient)
        insertionClient.onInsert = { [weak self] text in
            self?.insertedTexts.append(text)
        }
    }

    func completionCurrentConfig() -> CodexProxyConfig {
        CodexProxyConfig(
            baseURL: URL(string: "http://127.0.0.1:37373/openai/v1")!,
            apiKey: nil,
            transcriptionApiVersion: "2025-04-01-preview"
        )
    }

    func completionCurrentLanguageCode() -> String? {
        languageCode
    }

    func completionRepairTranscriptScript(_ request: TranscriptRepairRequest) async throws -> TranscriptRepairResponse {
        transcriptRepairRequests.append(request)
        return TranscriptRepairResponse(text: repairedTranscript ?? request.rawTranscript)
    }

    func completionSetTranscript(_ text: String, animated: Bool) {
        transcripts.append(text)
    }

    func completionFail(_ message: String) {
        failures.append(message)
        mode = .failed(message)
    }

    func completionScheduleClose(after delay: TimeInterval) {
        closeDelays.append(delay)
    }

    func completionResetRealtimeStreaming() {
        resetCount += 1
    }

    func completionFinishRealtimeStreamingAfterCompletion(source: TranscriptionCompletionSource) {}

    func completionRunComputerUseRoutine(_ routine: ComputerUseRoutine) async {}

    func completionRunComputerUseInstruction(_ instruction: String) async {
        computerUseInstructions.append(instruction)
    }

    func completionAnswerQuestion(_ question: String) async throws {
        askedQuestions.append(question)
    }

    func completionRestorePendingTargetForEditableInsert() async {}

    func completionShowBubble() {
        showBubbleCount += 1
    }

    func completionRecordHistory(
        finalText: String,
        rawTranscript: String?,
        action: DictationAction,
        outcome: DictationHistoryOutcome,
        appContext: AppContext?
    ) {
        history.append((finalText, outcome))
    }
}

@MainActor
private final class RecordingTextInsertionClient: TextInsertionClient {
    var onInsert: ((String) -> Void)?

    func insertText(
        _ text: String,
        submit: Bool,
        advanceField: Bool,
        preferredElement: AXUIElement?
    ) async -> TextInsertionResult {
        onInsert?(text)
        return .inserted(strategy: .accessibilityValue, verified: true)
    }
}
