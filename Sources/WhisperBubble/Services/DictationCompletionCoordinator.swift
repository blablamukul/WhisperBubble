import AppKit
@preconcurrency import ApplicationServices
import Foundation
import OSLog

private let dictationCompletionLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "DictationCompletion"
)

private enum CompletionBehavior {
    case insertImmediately
    case editBeforeInsert
}

private struct LastInsertionRecord: Equatable {
    let text: String
    let action: DictationAction
    let appContext: AppContext?
    let focusedFrame: CGRect?
    let createdAt: Date
}

@MainActor
protocol DictationCompletionCoordinatorDelegate: AnyObject {
    var mode: BubbleMode { get set }
    var editableTranscript: String { get set }
    var resultPresentation: ResultPresentation? { get set }
    var resultCopied: Bool { get set }
    var transcriptUpdateCandidate: String? { get set }
    var commandFeedback: DictationCommandFeedback? { get set }
    var dedicatedAskModeActive: Bool { get set }
    var voiceCommandsEnabled: Bool { get }
    var commandWord: String { get }
    var personalizationSettings: PersonalizationSettings { get }
    var computerUseRoutines: [ComputerUseRoutine] { get }
    var dictationMode: DictationMode { get }
    var llmSettings: LLMSettings { get }
    var historyEnabled: Bool { get }
    var completionCurrentTranscript: String { get }
    var completionAccessibilityBridge: AccessibilityBridge { get }
    var completionInsertionService: InsertionService { get }
    var completionPendingSelectedText: String? { get set }
    var completionPendingAppContext: AppContext? { get }
    var completionPendingFocusedFrame: CGRect? { get }
    var completionPendingFocusedTextElement: AXUIElement? { get }

    func completionCurrentConfig() -> CodexProxyConfig
    func completionCurrentLanguageCode() -> String?
    func completionRepairTranscriptScript(_ request: TranscriptRepairRequest) async throws -> TranscriptRepairResponse
    func completionSetTranscript(_ text: String, animated: Bool)
    func completionFail(_ message: String)
    func completionScheduleClose(after delay: TimeInterval)
    func completionResetRealtimeStreaming()
    func completionFinishRealtimeStreamingAfterCompletion(source: TranscriptionCompletionSource)
    func completionRunComputerUseRoutine(_ routine: ComputerUseRoutine) async
    func completionRunComputerUseInstruction(_ instruction: String) async
    func completionAnswerQuestion(_ question: String) async throws
    func completionRestorePendingTargetForEditableInsert() async
    func completionShowBubble()
    func completionRecordHistory(
        finalText: String,
        rawTranscript: String?,
        action: DictationAction,
        outcome: DictationHistoryOutcome,
        appContext: AppContext?
    )
}

@MainActor
final class DictationCompletionCoordinator {
    private weak var delegate: (any DictationCompletionCoordinatorDelegate)?
    private var isCompleting = false
    private var previewFallbackCompletedAt: Date?
    private var completionTask: Task<Void, Never>?
    private var completionBehavior: CompletionBehavior = .insertImmediately
    private var pendingEditableAction: DictationAction = .insert
    private var pendingHistoryRawTranscript: String?
    private var lastInsertion: LastInsertionRecord?

    init(delegate: any DictationCompletionCoordinatorDelegate) {
        self.delegate = delegate
    }

    func prepareForNewDictation(dedicatedAsk: Bool) {
        guard let delegate else { return }
        delegate.dedicatedAskModeActive = dedicatedAsk
        isCompleting = false
        completionBehavior = .insertImmediately
        delegate.resultPresentation = nil
        delegate.resultCopied = false
        delegate.transcriptUpdateCandidate = nil
        delegate.commandFeedback = nil
        previewFallbackCompletedAt = nil
    }

    func setEditBeforeInsert(_ shouldEdit: Bool) {
        completionBehavior = shouldEdit ? .editBeforeInsert : .insertImmediately
    }

    func cancelCompletionTask() {
        completionTask?.cancel()
        completionTask = nil
        isCompleting = false
    }

    func resetAfterClose() {
        pendingHistoryRawTranscript = nil
        previewFallbackCompletedAt = nil
        completionTask = nil
        isCompleting = false
        delegate?.dedicatedAskModeActive = false
    }

    func complete(with text: String, source: TranscriptionCompletionSource = .realtimeFinal) {
        guard !isCompleting else {
            if source == .realtimeFinal {
                handleLateRealtimeCompletion(text)
            }
            return
        }
        isCompleting = true
        completionTask?.cancel()
        if source == .previewFallback {
            previewFallbackCompletedAt = Date()
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.completeDictation(with: text, source: source)
        }
        completionTask = task
    }

    func acceptFullTranscriptUpdate() {
        guard let delegate else { return }
        guard let updatedText = delegate.transcriptUpdateCandidate?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !updatedText.isEmpty
        else {
            dismissFullTranscriptUpdate()
            return
        }

        Task { [weak self] in
            guard let self, let delegate = self.delegate else { return }
            if let lastInsertion, canSafelyReplace(lastInsertion) {
                await delegate.completionRestorePendingTargetForEditableInsert()
                delegate.completionAccessibilityBridge.undoLastAction()
                try? await Task.sleep(nanoseconds: 120_000_000)
                let result = await delegate.completionInsertionService.insert(
                    updatedText,
                    preferredElement: delegate.completionPendingFocusedTextElement
                )
                delegate.transcriptUpdateCandidate = nil
                delegate.completionSetTranscript(updatedText, animated: true)
                if result.inserted {
                    recordLastInsertion(updatedText, action: .insert)
                    delegate.mode = .replaced
                } else if result.copiedInstead {
                    delegate.mode = .copiedRevision
                } else {
                    delegate.mode = .failed(result.message)
                }
            } else {
                delegate.completionAccessibilityBridge.copyToClipboard(updatedText)
                delegate.transcriptUpdateCandidate = nil
                delegate.completionSetTranscript(updatedText, animated: true)
                delegate.mode = .copiedRevision
            }
            delegate.completionScheduleClose(after: 0.8)
        }
    }

    func dismissFullTranscriptUpdate() {
        delegate?.transcriptUpdateCandidate = nil
        delegate?.mode = .inserted
        delegate?.completionScheduleClose(after: 0.8)
    }

    func acceptEditableTranscript(submit: Bool = false) {
        guard let delegate else { return }
        let text = delegate.editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            cancelEditableTranscript()
            return
        }

        let action = submit ? DictationAction.insertAndSubmit : pendingEditableAction
        Task { [weak self] in
            guard let self, let delegate = self.delegate else { return }
            await delegate.completionRestorePendingTargetForEditableInsert()
            delegate.completionSetTranscript(text, animated: true)
            _ = await perform(action, with: text)
            delegate.completionScheduleClose(after: 0.8)
        }
    }

    func copyEditableTranscript() {
        guard let delegate else { return }
        let text = delegate.editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            cancelEditableTranscript()
            return
        }

        delegate.completionAccessibilityBridge.copyToClipboard(text)
        delegate.completionSetTranscript(text, animated: true)
        delegate.mode = .copied
        delegate.completionRecordHistory(
            finalText: text,
            rawTranscript: pendingHistoryRawTranscript,
            action: .copyOnly,
            outcome: .copied,
            appContext: nil
        )
        pendingHistoryRawTranscript = nil
        delegate.completionScheduleClose(after: 0.8)
    }

    func cancelEditableTranscript() {
        delegate?.editableTranscript = ""
        delegate?.completionSetTranscript("", animated: false)
        delegate?.mode = .dismissed
        delegate?.completionScheduleClose(after: 0.8)
    }

    private func completeDictation(with text: String, source: TranscriptionCompletionSource) async {
        guard let delegate else { return }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanText.isEmpty else {
            delegate.completionFail("No speech detected.")
            return
        }

        let repairedText = await repairTranscriptScriptIfNeeded(cleanText)
        let routedText = TranscriptPersonalization.applyReplacements(
            to: repairedText,
            commandWord: delegate.commandWord,
            rules: delegate.personalizationSettings.replacements
        )

        delegate.resultPresentation = nil
        delegate.resultCopied = false
        delegate.commandFeedback = nil

        do {
            if delegate.dedicatedAskModeActive {
                delegate.dedicatedAskModeActive = false
                try await delegate.completionAnswerQuestion(routedText)
                delegate.completionResetRealtimeStreaming()
                return
            }

            if delegate.voiceCommandsEnabled,
               let routine = ComputerUseRoutineMatcher.match(
                transcript: routedText,
                commandWord: delegate.commandWord,
                routines: delegate.computerUseRoutines
               ) {
                await delegate.completionRunComputerUseRoutine(routine)
                return
            }

            let intentFormCandidates = IntentRouter.shouldCaptureFields(
                transcript: routedText,
                commandsEnabled: delegate.voiceCommandsEnabled,
                commandWord: delegate.commandWord
            ) ? delegate.completionAccessibilityBridge.formFieldCandidates() : []
            let intentControlCandidates = IntentRouter.shouldCaptureControls(
                transcript: routedText,
                commandsEnabled: delegate.voiceCommandsEnabled,
                commandWord: delegate.commandWord
            ) ? delegate.completionAccessibilityBridge.computerUseCandidates() : []
            let route = await IntentRouter.route(
                IntentRouteRequest(
                    transcript: routedText,
                    commandWord: delegate.commandWord,
                    selectedText: delegate.completionPendingSelectedText,
                    lastInsertText: lastInsertion?.text,
                    focusedRole: delegate.completionAccessibilityBridge.focusedElementRole(),
                    visibleFields: intentFormCandidates.map(\.descriptor),
                    visibleControls: intentControlCandidates.map(\.descriptor),
                    appName: delegate.completionPendingAppContext?.name,
                    bundleIdentifier: delegate.completionPendingAppContext?.bundleIdentifier,
                    voiceSnippets: delegate.personalizationSettings.snippets
                ),
                commandsEnabled: delegate.voiceCommandsEnabled,
                llmService: LLMService(
                    settings: delegate.llmSettings,
                    codexConfig: delegate.completionCurrentConfig()
                )
            )
            let command = route.command

            if command.action == .undoLastInsert {
                delegate.completionAccessibilityBridge.undoLastAction()
                delegate.completionSetTranscript("", animated: false)
                delegate.mode = .undone
                delegate.completionResetRealtimeStreaming()
                delegate.completionScheduleClose(after: 0.8)
                return
            }

            if command.action == .cancelToClipboard, command.text.isEmpty {
                delegate.completionSetTranscript("", animated: false)
                delegate.mode = .cancelled
                delegate.completionResetRealtimeStreaming()
                delegate.completionScheduleClose(after: 0.8)
                return
            }

            if shouldAttemptLastInsertionRevision(for: command) {
                let didRevise = try await reviseLastInsertion(
                    with: command.text,
                    forceRevision: command.wantsLastInsertRevision,
                    finalAction: command.action
                )
                if didRevise {
                    delegate.completionResetRealtimeStreaming()
                    delegate.completionScheduleClose(after: 0.8)
                    return
                }
            }

            if command.action == .fillFormFields {
                let candidates = intentFormCandidates.isEmpty
                    ? delegate.completionAccessibilityBridge.formFieldCandidates()
                    : intentFormCandidates
                dictationCompletionLogger.notice("Form fill calling LLM transcriptChars=\(command.text.count, privacy: .public) candidates=\(candidates.count, privacy: .public)")
                let plan = try await LLMService(
                    settings: delegate.llmSettings,
                    codexConfig: delegate.completionCurrentConfig()
                )
                .planFormFill(
                    FormFillRequest(
                        rawTranscript: command.text,
                        commandWord: delegate.commandWord,
                        visibleFields: candidates.map(\.descriptor),
                        appName: delegate.completionPendingAppContext?.name,
                        bundleIdentifier: delegate.completionPendingAppContext?.bundleIdentifier
                    )
                )
                dictationCompletionLogger.notice("Form fill LLM returned assignments=\(plan.fields.count, privacy: .public)")

                guard !plan.fields.isEmpty else {
                    delegate.completionFail("No form fields found.")
                    return
                }
                let preview = plan.fields
                    .map { "\($0.label): \($0.value)" }
                    .joined(separator: "\n")
                delegate.completionSetTranscript(preview, animated: true)
                guard await performFormFill(plan.fields, candidates: candidates) else {
                    return
                }
                delegate.completionResetRealtimeStreaming()
                delegate.completionScheduleClose(after: 1.1)
                return
            }

            if command.action == .controlApp {
                await delegate.completionRunComputerUseInstruction(command.text)
                return
            }

            if command.action == .askQuestion {
                try await delegate.completionAnswerQuestion(command.text)
                delegate.completionResetRealtimeStreaming()
                return
            }

            if command.action.allowsEmptyText, command.text.isEmpty {
                delegate.completionSetTranscript("", animated: false)
                _ = await perform(command.action, with: "")
                delegate.completionResetRealtimeStreaming()
                delegate.completionScheduleClose(after: 0.8)
                return
            }

            let effectiveMode = try await effectiveMode(for: command)
            let outputText = try await transformedText(for: command.text, mode: effectiveMode)
            guard !outputText.isEmpty else {
                delegate.completionFail("No text to use.")
                return
            }

            delegate.completionSetTranscript(outputText, animated: true)
            pendingHistoryRawTranscript = command.text
            if shouldEditBeforeInsert(for: command.action) {
                presentEditableTranscript(outputText, action: command.action)
                delegate.completionResetRealtimeStreaming()
                return
            }
            let didHandleAction = await perform(command.action, with: outputText)
            if source == .offlineFallback, delegate.mode == .inserted {
                delegate.mode = .insertedOffline
            }
            guard didHandleAction else {
                delegate.completionResetRealtimeStreaming()
                delegate.completionScheduleClose(after: 4.0)
                return
            }
        } catch {
            delegate.completionFail(error.localizedDescription)
            return
        }

        delegate.completionFinishRealtimeStreamingAfterCompletion(source: source)
        delegate.completionScheduleClose(after: source == .previewFallback ? 2.8 : 0.8)
    }

    private func repairTranscriptScriptIfNeeded(_ text: String) async -> String {
        guard let delegate else { return text }
        let languageCode = delegate.completionCurrentLanguageCode()
        guard TranscriptScriptRepair.shouldRepair(text, languageCode: languageCode) else {
            return text
        }

        do {
            dictationCompletionLogger.notice(
                "Transcript script repair requested language=\(languageCode ?? "", privacy: .public) inputChars=\(text.count, privacy: .public)"
            )
            let response = try await delegate.completionRepairTranscriptScript(
                TranscriptRepairRequest(
                    rawTranscript: text,
                    languageCode: languageCode,
                    commandWord: delegate.commandWord,
                    vocabularyHints: delegate.personalizationSettings.vocabulary.map(\.value)
                )
            )
            let repaired = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !repaired.isEmpty else { return text }
            dictationCompletionLogger.notice(
                "Transcript script repair completed outputChars=\(repaired.count, privacy: .public) changed=\((repaired != text), privacy: .public)"
            )
            return repaired
        } catch {
            dictationCompletionLogger.error(
                "Transcript script repair failed: \(error.localizedDescription, privacy: .public)"
            )
            return text
        }
    }

    private func handleLateRealtimeCompletion(_ text: String) {
        guard let delegate else { return }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty,
              let previewFallbackCompletedAt,
              Date().timeIntervalSince(previewFallbackCompletedAt) <= 2.5,
              cleanText != lastInsertion?.text,
              let lastInsertion,
              lastInsertion.action == .insert,
              canSafelyReplace(lastInsertion)
        else {
            return
        }

        delegate.completionResetRealtimeStreaming()
        delegate.transcriptUpdateCandidate = cleanText
        delegate.completionSetTranscript(cleanText, animated: true)
        delegate.mode = .transcriptUpdateAvailable
        delegate.completionShowBubble()
    }

    private func shouldEditBeforeInsert(for action: DictationAction) -> Bool {
        guard completionBehavior == .editBeforeInsert else { return false }
        switch action {
        case .insert, .insertAndSubmit, .insertAndAdvanceField:
            return true
        case .moveToNextField, .moveToPreviousField, .clearField, .fillFormFields,
             .controlApp, .askQuestion, .copyOnly, .cancelToClipboard, .undoLastInsert:
            return false
        }
    }

    private func presentEditableTranscript(_ text: String, action: DictationAction) {
        delegate?.editableTranscript = text
        pendingEditableAction = action
        delegate?.mode = .editing
    }

    private func shouldAttemptLastInsertionRevision(for command: DictationCommandResult) -> Bool {
        guard let delegate,
              !hasPendingSelectedText,
              lastInsertion != nil,
              command.requestedMode == nil,
              !command.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return false
        }

        _ = delegate
        return command.wantsLastInsertRevision || command.allowsLastInsertRevisionFallback
    }

    private func reviseLastInsertion(
        with instruction: String,
        forceRevision: Bool,
        finalAction: DictationAction
    ) async throws -> Bool {
        guard let delegate else { return false }
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedInstruction = DictationCommandParser.sanitizeRevisionInstruction(
            trimmedInstruction,
            commandWord: delegate.commandWord
        )
        guard !sanitizedInstruction.isEmpty else {
            throw DictationCompletionError.missingRevisionInstruction
        }
        guard let lastInsertion, !lastInsertion.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DictationCompletionError.missingLastInsertion
        }

        delegate.mode = .revising
        dictationCompletionLogger.notice(
            "Last insert revision requested force=\(forceRevision, privacy: .public) action=\(finalAction.statusLabel, privacy: .public) instructionChars=\(sanitizedInstruction.count, privacy: .public) rawInstructionChars=\(trimmedInstruction.count, privacy: .public) sourceChars=\(lastInsertion.text.count, privacy: .public)"
        )

        let revision = try await revisedLastInsertionText(
            source: lastInsertion.text,
            instruction: sanitizedInstruction,
            forceRevision: forceRevision
        )

        guard revision.shouldRevise else {
            dictationCompletionLogger.notice("Last insert revision planner declined fallback instruction")
            if forceRevision {
                throw DictationCompletionError.emptyRevision
            }
            return false
        }

        let revisedText = DictationCommandParser.removeTrailingCommandWord(
            from: revision.text,
            commandWord: delegate.commandWord
        )
        guard !revisedText.isEmpty else {
            throw DictationCompletionError.emptyRevision
        }
        if revisedText == lastInsertion.text {
            dictationCompletionLogger.notice("Last insert revision returned unchanged text")
            if forceRevision {
                throw DictationCompletionError.unchangedRevision
            }
            return false
        }

        delegate.completionSetTranscript(revisedText, animated: true)
        dictationCompletionLogger.notice(
            "Last insert revision produced outputChars=\(revisedText.count, privacy: .public) unchanged=\((revisedText == lastInsertion.text), privacy: .public)"
        )

        if finalAction == .copyOnly {
            delegate.completionAccessibilityBridge.copyToClipboard(revisedText)
            delegate.mode = .copiedRevision
        } else if canSafelyReplace(lastInsertion) {
            delegate.completionAccessibilityBridge.undoLastAction()
            try? await Task.sleep(nanoseconds: 120_000_000)
            let result = await delegate.completionInsertionService.insert(
                revisedText,
                submit: finalAction == .insertAndSubmit,
                advanceField: finalAction == .insertAndAdvanceField,
                preferredElement: delegate.completionPendingFocusedTextElement
            )
            if result.inserted {
                recordLastInsertion(revisedText, action: finalAction)
                delegate.mode = .replaced
            } else if result.copiedInstead {
                delegate.completionAccessibilityBridge.copyToClipboard(revisedText)
                delegate.mode = .copiedRevision
            } else {
                delegate.mode = .failed(result.message)
            }
        } else {
            delegate.completionAccessibilityBridge.copyToClipboard(revisedText)
            delegate.mode = .copiedRevision
        }
        return true
    }

    private func revisedLastInsertionText(
        source: String,
        instruction: String,
        forceRevision: Bool
    ) async throws -> LastInsertRevisionResponse {
        guard let delegate else {
            throw DictationCompletionError.missingLastInsertion
        }

        if let localRevision = localReplacementRevision(source: source, instruction: instruction) {
            dictationCompletionLogger.notice("Last insert revision used local replacement")
            return LastInsertRevisionResponse(
                shouldRevise: true,
                text: localRevision.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        dictationCompletionLogger.notice("Last insert revision calling LLM")
        let response = try await LLMService(
            settings: delegate.llmSettings,
            codexConfig: delegate.completionCurrentConfig()
        )
        .reviseLastInsert(
            LastInsertRevisionRequest(
                instruction: instruction,
                previousText: source,
                forceRevision: forceRevision,
                commandWord: delegate.commandWord,
                appName: delegate.completionPendingAppContext?.name,
                bundleIdentifier: delegate.completionPendingAppContext?.bundleIdentifier
            )
        )
        dictationCompletionLogger.notice(
            "Last insert revision LLM returned shouldRevise=\(response.shouldRevise, privacy: .public) outputChars=\(response.text.count, privacy: .public) unchanged=\((response.text == source), privacy: .public)"
        )
        return response
    }

    private func localReplacementRevision(source: String, instruction: String) -> String? {
        let patterns = [
            #"(?i)^\s*(?:replace|change)\s+(.+?)\s+(?:with|to)\s+(.+?)\s*$"#,
            #"(?i)^\s*fix\s+(.+?)\s+(?:to|as)\s+(.+?)\s*$"#
        ]

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(instruction.startIndex..<instruction.endIndex, in: instruction)
            guard let match = regex.firstMatch(in: instruction, range: range),
                  match.numberOfRanges == 3,
                  let oldRange = Range(match.range(at: 1), in: instruction),
                  let newRange = Range(match.range(at: 2), in: instruction)
            else {
                continue
            }

            let oldValue = String(instruction[oldRange]).trimmingCharacters(in: .punctuationCharacters)
            let newValue = String(instruction[newRange]).trimmingCharacters(in: .punctuationCharacters)
            guard !oldValue.isEmpty, !newValue.isEmpty else { continue }

            if let sourceRange = source.range(of: oldValue, options: [.caseInsensitive, .diacriticInsensitive]) {
                var revised = source
                revised.replaceSubrange(sourceRange, with: newValue)
                return revised
            }
        }

        return nil
    }

    private func canSafelyReplace(_ record: LastInsertionRecord) -> Bool {
        guard let delegate,
              record.action == .insert,
              Date().timeIntervalSince(record.createdAt) <= 120,
              sameApp(record.appContext, delegate.completionPendingAppContext),
              sameFrame(
                record.focusedFrame,
                delegate.completionPendingFocusedFrame ?? delegate.completionAccessibilityBridge.focusedElementFrame()
              )
        else {
            return false
        }

        return true
    }

    private func sameApp(_ lhs: AppContext?, _ rhs: AppContext?) -> Bool {
        if let lhsPID = lhs?.processIdentifier, let rhsPID = rhs?.processIdentifier {
            return lhsPID == rhsPID
        }
        guard let lhsBundle = lhs?.bundleIdentifier, let rhsBundle = rhs?.bundleIdentifier else {
            return false
        }
        return lhsBundle == rhsBundle
    }

    private func sameFrame(_ lhs: CGRect?, _ rhs: CGRect?) -> Bool {
        guard let lhs, let rhs else { return true }
        let tolerance: CGFloat = 4
        return abs(lhs.minX - rhs.minX) <= tolerance
            && abs(lhs.minY - rhs.minY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }

    @discardableResult
    private func perform(_ action: DictationAction, with text: String) async -> Bool {
        guard let delegate else { return false }
        switch action {
        case .insert:
            return await performTextInsert(text, action: action)
        case .insertAndSubmit:
            return await performTextInsert(text, action: action, submit: true)
        case .insertAndAdvanceField:
            if text.isEmpty {
                delegate.completionAccessibilityBridge.moveToNextField()
            } else {
                guard await performTextInsert(text, action: action, advanceField: true) else {
                    return false
                }
            }
            delegate.mode = .advancedField
            return true
        case .moveToNextField:
            delegate.completionAccessibilityBridge.moveToNextField()
            delegate.mode = .advancedField
            return true
        case .moveToPreviousField:
            delegate.completionAccessibilityBridge.moveToPreviousField()
            delegate.mode = .previousField
            return true
        case .clearField:
            delegate.completionAccessibilityBridge.clearFocusedField(
                preferredElement: delegate.completionPendingFocusedTextElement
            )
            delegate.mode = .cleared
            return true
        case .fillFormFields:
            delegate.mode = .filledForm
            return true
        case .controlApp:
            delegate.mode = .controlledApp
            return true
        case .askQuestion:
            do {
                try await delegate.completionAnswerQuestion(text)
                return true
            } catch {
                delegate.completionFail(error.localizedDescription)
                return false
            }
        case .copyOnly:
            delegate.completionAccessibilityBridge.copyToClipboard(text)
            delegate.mode = .copied
            delegate.completionRecordHistory(
                finalText: text,
                rawTranscript: nil,
                action: action,
                outcome: .copied,
                appContext: nil
            )
            return true
        case .cancelToClipboard:
            delegate.completionAccessibilityBridge.copyToClipboard(text)
            delegate.mode = .cancelled
            delegate.completionRecordHistory(
                finalText: text,
                rawTranscript: nil,
                action: action,
                outcome: .cancelled,
                appContext: nil
            )
            return true
        case .undoLastInsert:
            delegate.completionAccessibilityBridge.undoLastAction()
            delegate.mode = .undone
            return true
        }
    }

    private func performTextInsert(
        _ text: String,
        action: DictationAction,
        submit: Bool = false,
        advanceField: Bool = false
    ) async -> Bool {
        guard let delegate else { return false }
        let result = await delegate.completionInsertionService.insert(
            text,
            submit: submit,
            advanceField: advanceField,
            preferredElement: delegate.completionPendingFocusedTextElement
        )

        if result.inserted {
            delegate.mode = .inserted
            recordLastInsertion(text, action: action)
            delegate.completionRecordHistory(
                finalText: text,
                rawTranscript: pendingHistoryRawTranscript,
                action: action,
                outcome: .inserted,
                appContext: nil
            )
            pendingHistoryRawTranscript = nil
            return true
        }

        if result.copiedInstead {
            delegate.mode = .copied
            delegate.completionRecordHistory(
                finalText: text,
                rawTranscript: pendingHistoryRawTranscript,
                action: action,
                outcome: .copied,
                appContext: nil
            )
            pendingHistoryRawTranscript = nil
            return true
        }

        delegate.mode = .failed(result.message)
        delegate.completionRecordHistory(
            finalText: text,
            rawTranscript: pendingHistoryRawTranscript,
            action: action,
            outcome: .failed,
            appContext: nil
        )
        pendingHistoryRawTranscript = nil
        return false
    }

    private func performFormFill(
        _ fields: [FormFillAssignment],
        candidates: [AccessibleFormFieldCandidate]
    ) async -> Bool {
        guard let delegate else { return false }
        let resolvedFields = FormFillResolver.resolve(
            fields,
            candidates: candidates.map(FormFillCandidate.init)
        )
        let mappedCount = resolvedFields.filter { $0.fieldID > 0 }.count
        dictationCompletionLogger.notice(
            "Form fill resolved mappedFields=\(mappedCount, privacy: .public) assignments=\(resolvedFields.count, privacy: .public) candidates=\(candidates.count, privacy: .public)"
        )

        if delegate.completionAccessibilityBridge.applyMappedFormAssignments(resolvedFields, candidates: candidates) {
            dictationCompletionLogger.notice("Form fill applied mapped AX assignments count=\(resolvedFields.count, privacy: .public)")
            delegate.mode = .filledForm
            recordFormFillHistory(resolvedFields)
            return true
        }

        if await delegate.completionAccessibilityBridge.applyMappedFormAssignmentsWithActions(resolvedFields, candidates: candidates) {
            dictationCompletionLogger.notice("Form fill applied AX action assignments count=\(resolvedFields.count, privacy: .public)")
            delegate.mode = .filledForm
            recordFormFillHistory(resolvedFields)
            return true
        }

        guard delegate.completionAccessibilityBridge.hasFocusedTextTarget()
            || delegate.completionAccessibilityBridge.restoreFocus(to: delegate.completionPendingFocusedTextElement)
        else {
            dictationCompletionLogger.notice("Form fill declined tab-order fallback because no focused text field is available")
            delegate.completionFail("Focus the first field or use visible field labels.")
            return false
        }

        dictationCompletionLogger.notice(
            "Form fill fell back to tab order assignments=\(resolvedFields.count, privacy: .public) candidates=\(candidates.count, privacy: .public)"
        )
        delegate.completionAccessibilityBridge.fillFormFields(resolvedFields.map(\.value))
        delegate.mode = .filledForm
        recordFormFillHistory(resolvedFields)
        return true
    }

    private func recordFormFillHistory(_ fields: [FormFillAssignment]) {
        delegate?.completionRecordHistory(
            finalText: fields.map { "\($0.label): \($0.value)" }.joined(separator: "\n"),
            rawTranscript: nil,
            action: .fillFormFields,
            outcome: .inserted,
            appContext: nil
        )
    }

    private func recordLastInsertion(_ text: String, action: DictationAction) {
        guard let delegate else { return }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        lastInsertion = LastInsertionRecord(
            text: cleaned,
            action: action,
            appContext: delegate.completionPendingAppContext,
            focusedFrame: delegate.completionPendingFocusedFrame,
            createdAt: Date()
        )
    }

    private func effectiveMode(for command: DictationCommandResult) async throws -> DictationMode {
        guard let delegate else { return .raw }
        if let requestedMode = command.requestedMode {
            return requestedMode
        }

        if command.action != .insert {
            return .raw
        }

        if let override = currentAppProfileOverride() {
            if override.neverRewrite {
                return .raw
            }
            if let defaultMode = override.defaultMode, delegate.dictationMode == .automatic {
                return defaultMode
            }
        }

        switch delegate.dictationMode {
        case .automatic:
            return command.wantsSelectionRewrite ? .rewriteSelection : .raw
        case .rewriteSelection:
            return command.wantsSelectionRewrite || hasPendingSelectedText ? .rewriteSelection : .raw
        default:
            return delegate.dictationMode
        }
    }

    private func currentAppProfileOverride() -> AppDictationProfileOverride? {
        guard let delegate,
              let bundle = delegate.completionPendingAppContext?.bundleIdentifier?.lowercased(),
              !bundle.isEmpty
        else {
            return nil
        }
        return delegate.personalizationSettings.appProfiles.first {
            $0.bundleIdentifier.lowercased() == bundle
        }
    }

    private var hasPendingSelectedText: Bool {
        guard let pendingSelectedText = delegate?.completionPendingSelectedText else { return false }
        return !pendingSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func transformedText(for text: String, mode rewriteMode: DictationMode) async throws -> String {
        guard let delegate else { return "" }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rewriteMode.needsRewrite else {
            return trimmed
        }

        let selectedText = await selectedTextForRewrite(mode: rewriteMode)
        if rewriteMode == .rewriteSelection, selectedText?.isEmpty ?? true {
            throw DictationCompletionError.missingSelection
        }

        delegate.mode = .finishing
        let response = try await LLMService(
            settings: delegate.llmSettings,
            codexConfig: delegate.completionCurrentConfig()
        )
        .rewrite(
            RewriteRequest(
                mode: rewriteMode,
                spokenText: trimmed,
                selectedText: selectedText,
                appName: delegate.completionPendingAppContext?.name,
                bundleIdentifier: delegate.completionPendingAppContext?.bundleIdentifier,
                vocabularyHints: delegate.personalizationSettings.vocabulary.map(\.value)
            )
        )

        return DictationCommandParser.removeTrailingCommandWord(
            from: response.text.trimmingCharacters(in: .whitespacesAndNewlines),
            commandWord: delegate.commandWord
        )
    }

    private func selectedTextForRewrite(mode rewriteMode: DictationMode) async -> String? {
        guard let delegate else { return nil }
        let existing = delegate.completionPendingSelectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing, !existing.isEmpty {
            return existing
        }

        guard rewriteMode == .rewriteSelection else {
            return existing
        }

        let fallback = await delegate.completionAccessibilityBridge.selectedTextUsingClipboardFallback()
        delegate.completionPendingSelectedText = fallback
        return fallback?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension DictationAction {
    var allowsEmptyText: Bool {
        switch self {
        case .insertAndAdvanceField, .moveToNextField, .moveToPreviousField, .clearField:
            true
        case .insert, .insertAndSubmit, .fillFormFields, .controlApp, .askQuestion, .copyOnly, .cancelToClipboard, .undoLastInsert:
            false
        }
    }
}

private enum DictationCompletionError: LocalizedError {
    case missingSelection
    case missingLastInsertion
    case missingRevisionInstruction
    case emptyRevision
    case unchangedRevision

    var errorDescription: String? {
        switch self {
        case .missingSelection:
            "No selected text found."
        case .missingLastInsertion:
            "No recent insert to revise."
        case .missingRevisionInstruction:
            "No revision instruction found."
        case .emptyRevision:
            "The revision was empty."
        case .unchangedRevision:
            "The revision did not change the previous text."
        }
    }
}
