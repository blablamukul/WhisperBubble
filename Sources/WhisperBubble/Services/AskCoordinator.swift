import Foundation

protocol AskAnswering: Sendable {
    func answerStreaming(
        _ request: AskRequest,
        onToken: @Sendable @escaping (String) async -> Void
    ) async throws -> AskResponse
}

extension LLMService: AskAnswering {}

@MainActor
protocol AskCoordinatorDelegate: AnyObject {
    var commandWord: String { get }
    var llmSettings: LLMSettings { get }
    var askAppContext: AppContext? { get }
    var askSelectedText: String? { get }
    var askFocusedFrame: CGRect? { get }
    var askLevel: Double { get }
    var askMode: BubbleMode { get set }
    var resultPresentation: ResultPresentation? { get set }
    var resultCopied: Bool { get set }

    func askCurrentConfig() -> CodexProxyConfig
    func askSetTranscript(_ text: String, animated: Bool)
    func askShowBubble()
}

@MainActor
final class AskCoordinator {
    typealias AnswerServiceFactory = (LLMSettings, CodexProxyConfig) -> any AskAnswering
    typealias ContextProvider = @MainActor () async -> AskContext

    private weak var delegate: (any AskCoordinatorDelegate)?
    private let accessibilityBridge: AccessibilityBridge
    private let answerServiceFactory: AnswerServiceFactory
    private let contextProvider: ContextProvider?
    private let metricsStore: MetricsStore
    private var lastSuggestedAction: String?
    private var conversationTurns: [AskTurn] = []

    init(
        delegate: any AskCoordinatorDelegate,
        accessibilityBridge: AccessibilityBridge,
        answerServiceFactory: @escaping AnswerServiceFactory = { settings, config in
            LLMService(settings: settings, codexConfig: config)
        },
        contextProvider: ContextProvider? = nil,
        metricsStore: MetricsStore = .shared
    ) {
        self.delegate = delegate
        self.accessibilityBridge = accessibilityBridge
        self.answerServiceFactory = answerServiceFactory
        self.contextProvider = contextProvider
        self.metricsStore = metricsStore
    }

    func resetAfterClose() {
        lastSuggestedAction = nil
        conversationTurns = []
    }

    func canRunSuggestedAction(mode: BubbleMode) -> Bool {
        lastSuggestedAction?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && mode == .askAnswer
    }

    var suggestedActionInstruction: String {
        lastSuggestedAction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func resolvedComputerUseInstruction(_ instruction: String) -> String {
        let cleaned = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleaned.lowercased().split { $0.isWhitespace }.map(String.init)
        if cleaned.isEmpty || words == ["do", "it"] {
            return suggestedActionInstruction
        }
        return cleaned
    }

    func answerQuestion(_ question: String) async throws {
        guard let delegate else { return }
        let cleanedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedQuestion.isEmpty else {
            metricsStore.increment(MetricKey.askFailure)
            throw AskCoordinatorError.emptyQuestion
        }

        delegate.askMode = .askThinking
        delegate.askSetTranscript(cleanedQuestion, animated: true)
        delegate.askShowBubble()

        let startedAt = Date()
        let context = await captureAskContext()
        let previousTurns = conversationTurns
        let turnIndex = previousTurns.count + 1
        let askRequest = AskRequest(
            question: cleanedQuestion,
            commandWord: delegate.commandWord,
            context: context,
            previousTurns: previousTurns
        )
        let streamAccumulator = AskStreamAccumulator()
        let response: AskResponse
        let streamEndedWithPartialError: Bool
        do {
            response = try await answerServiceFactory(delegate.llmSettings, delegate.askCurrentConfig())
                .answerStreaming(askRequest) { [weak self, streamAccumulator] token in
                    let partialAnswer = streamAccumulator.append(token)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !partialAnswer.isEmpty else { return }
                    await MainActor.run {
                        guard let self,
                              let delegate = self.delegate,
                              delegate.askMode == .askThinking || delegate.askMode == .askAnswer
                        else {
                            return
                        }
                        self.presentAskAnswer(
                            answer: partialAnswer,
                            suggestedAction: "",
                            displaySpec: nil,
                            context: context,
                            turnIndex: turnIndex,
                            statusMessage: nil
                        )
                    }
                }
            streamEndedWithPartialError = false
        } catch {
            let partialAnswer = streamAccumulator.text
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !partialAnswer.isEmpty else {
                metricsStore.increment(MetricKey.askFailure)
                throw error
            }
            response = AskResponse(answer: partialAnswer, suggestedAction: "")
            streamEndedWithPartialError = true
        }
        let streamedFallback = streamAccumulator.text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = response.answer
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
            ?? streamedFallback
        guard !answer.isEmpty else {
            metricsStore.increment(MetricKey.askFailure)
            throw AskCoordinatorError.emptyAnswer
        }

        presentAskAnswer(
            answer: answer,
            suggestedAction: response.suggestedAction,
            displaySpec: Self.displaySpecIfItPreservesAnswer(response.displaySpec, answer: answer),
            context: context,
            turnIndex: turnIndex,
            statusMessage: streamEndedWithPartialError ? "Connection dropped; showing partial answer." : nil
        )
        conversationTurns = Array(
            (previousTurns + [AskTurn(question: cleanedQuestion, answer: answer)])
                .suffix(6)
        )
        if streamEndedWithPartialError {
            metricsStore.increment(MetricKey.askPartialStreamDrop)
        }
        metricsStore.record(
            MetricKey.askLatencyMilliseconds,
            value: Date().timeIntervalSince(startedAt) * 1000
        )
        delegate.askShowBubble()
    }

    private func presentAskAnswer(
        answer: String,
        suggestedAction: String,
        displaySpec: ResultDisplaySpec?,
        context: AskContext,
        turnIndex: Int,
        statusMessage: String?
    ) {
        guard let delegate else { return }
        let cleanedAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedSuggestedAction = suggestedAction.trimmingCharacters(in: .whitespacesAndNewlines)
        lastSuggestedAction = cleanedSuggestedAction.isEmpty ? nil : cleanedSuggestedAction

        var items: [ResultItem] = []
        if !cleanedSuggestedAction.isEmpty {
            items.append(ResultItem(label: "Suggested action", value: cleanedSuggestedAction))
        }
        if let statusMessage,
           !statusMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(ResultItem(label: "Status", value: statusMessage))
        }

        delegate.resultPresentation = ResultPresentation(
            kind: .answer,
            title: displaySpec?.title.nilIfEmpty ?? "Answer",
            subtitle: Self.followUpSubtitle(for: turnIndex),
            summary: cleanedAnswer,
            items: items,
            sourceAppName: context.appName,
            displaySpec: displaySpec
        )
        delegate.resultCopied = false
        delegate.askSetTranscript(cleanedAnswer, animated: true)
        delegate.askMode = .askAnswer
    }

    private func captureAskContext() async -> AskContext {
        if let contextProvider {
            return await contextProvider()
        }

        let observation = await accessibilityBridge.captureComputerUseObservation(
            idRegistry: ComputerUseElementIDRegistry(),
            previousActionResult: nil
        )
        let capturedWhisperBubble = observation.bundleIdentifier == Bundle.main.bundleIdentifier
        let visibleText = capturedWhisperBubble
            ? []
            : Self.cappedVisibleText(
                observation.visibleText + (observation.webSemantics?.visibleText ?? []),
                maxCharacters: 4_096
            )

        return AskContext(
            appName: delegate?.askAppContext?.name ?? observation.appName,
            bundleIdentifier: delegate?.askAppContext?.bundleIdentifier ?? observation.bundleIdentifier,
            windowTitle: capturedWhisperBubble ? nil : observation.windowTitle,
            selectedText: delegate?.askSelectedText,
            visibleText: visibleText
        )
    }

    static func followUpSubtitle(for turnIndex: Int) -> String? {
        guard turnIndex > 1 else { return nil }
        switch turnIndex {
        case 2:
            return "2nd question"
        case 3:
            return "3rd question"
        default:
            return "\(turnIndex)th question"
        }
    }

    static func cappedVisibleText(_ fragments: [String], maxCharacters: Int) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var usedCharacters = 0

        for fragment in fragments {
            let cleaned = fragment
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !seen.contains(cleaned) else { continue }

            let remaining = maxCharacters - usedCharacters
            guard remaining > 0 else { break }
            let capped = cleaned.count > remaining
                ? String(cleaned.prefix(remaining))
                : cleaned
            result.append(capped)
            seen.insert(cleaned)
            usedCharacters += capped.count
        }

        return result
    }

    private static func displaySpecIfItPreservesAnswer(
        _ displaySpec: ResultDisplaySpec?,
        answer: String
    ) -> ResultDisplaySpec? {
        guard let displaySpec else { return nil }
        let cleanedAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanedAnswer.count >= 140 else { return displaySpec }
        guard displaySpecContainsAnswerText(displaySpec, answer: cleanedAnswer) else {
            return nil
        }
        return displaySpec
    }

    private static func displaySpecContainsAnswerText(
        _ displaySpec: ResultDisplaySpec,
        answer: String
    ) -> Bool {
        let normalizedAnswer = normalizedComparableText(answer)
        guard normalizedAnswer.count >= 80 else { return true }
        let requiredPrefix = String(normalizedAnswer.prefix(min(80, normalizedAnswer.count)))

        return displaySpec.blocks.contains { block in
            switch block.type {
            case .text, .callout, .quote, .section, .sourceNote:
                return normalizedComparableText(block.text).contains(requiredPrefix)
            default:
                return false
            }
        }
    }

    private static func normalizedComparableText(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

private final class AskStreamAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""

    func append(_ token: String) -> String {
        lock.lock()
        value += token
        let snapshot = value
        lock.unlock()
        return snapshot
    }

    var text: String {
        lock.lock()
        let snapshot = value
        lock.unlock()
        return snapshot
    }
}

private enum AskCoordinatorError: LocalizedError {
    case emptyQuestion
    case emptyAnswer

    var errorDescription: String? {
        switch self {
        case .emptyQuestion:
            "No question to answer."
        case .emptyAnswer:
            "The answer was empty."
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
