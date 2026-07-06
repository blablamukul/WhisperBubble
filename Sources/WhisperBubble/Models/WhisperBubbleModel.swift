import AppKit
@preconcurrency import ApplicationServices
import Combine
import Foundation
import OSLog

enum TranscriptionCompletionSource {
    case realtimeFinal
    case previewFallback
    case offlineFallback
}

@MainActor
final class WhisperBubbleModel: ObservableObject {
    static let failureAutoDismissDelay: TimeInterval = 4.0

    @Published var mode: BubbleMode = .idle
    @Published var transcript: String = ""
    @Published private(set) var previewTranscript: String = ""
    @Published var editableTranscript: String = ""
    @Published var level: Double = 0
    @Published var shortcut: HotKeyShortcut = HotKeyShortcutStore.load()
    @Published var shortcutLabel: String = HotKeyShortcutStore.load().displayName
    @Published var shortcutHealth: HealthState = .checking("Registering")
    @Published var isRecordingShortcut: Bool = false
    @Published var askShortcut: HotKeyShortcut? = AskHotKeyShortcutStore.load()
    @Published var askShortcutLabel: String = AskHotKeyShortcutStore.load()?.displayName ?? "Not set"
    @Published var askShortcutHealth: HealthState = AskHotKeyShortcutStore.load() == nil
        ? .warning("Not set")
        : .checking("Registering")
    @Published var isRecordingAskShortcut: Bool = false
    @Published var isAccessibilityTrusted: Bool = false
    @Published var isMicrophoneAuthorized: Bool = false
    @Published var dictationMode: DictationMode = DictationSettingsStore.loadMode()
    @Published var voiceCommandsEnabled: Bool = DictationSettingsStore.loadVoiceCommandsEnabled()
    @Published var commandWord: String = DictationSettingsStore.loadCommandWord()
    @Published var transcriptionLanguage: TranscriptionLanguage = DictationSettingsStore.loadLanguage()
    @Published var customLanguageCode: String = DictationSettingsStore.loadCustomLanguageCode()
    @Published var soundCuesEnabled: Bool = DictationSettingsStore.loadSoundCuesEnabled()
    @Published var historyEnabled: Bool = DictationSettingsStore.loadHistoryEnabled()
    @Published var handsFreeSilenceDuration: Double = DictationSettingsStore.loadHandsFreeSilenceDuration()
    @Published var handsFreeSilenceThreshold: Double = DictationSettingsStore.loadHandsFreeSilenceThreshold()
    @Published var isHandsFreeListening: Bool = false
    @Published var historyEntries: [DictationHistoryEntry] = DictationHistoryStore.shared.loadEntries()
    @Published var computerUseRoutines: [ComputerUseRoutine] = ComputerUseRoutineStore.shared.load()
    @Published var personalizationSettings: PersonalizationSettings = PersonalizationSettingsStore.load()
    @Published var llmSettings: LLMSettings = LLMSettingsStore.load()
    @Published var llmTestHealth: HealthState = .warning("Not tested")
    @Published var proxyHealth: HealthState = .checking("Checking")
    @Published var focusHealth: HealthState = .checking("Checking")
    @Published var launchAtLoginEnabled: Bool = LaunchAtLoginService.isEnabled
    @Published var launchAtLoginStatus: String = LaunchAtLoginService.statusLabel
    @Published var prewarmConnectionEnabled: Bool = AdvancedSettingsStore.loadPrewarmEnabled()
    @Published var metricsOptOut: Bool = AdvancedSettingsStore.loadMetricsOptOut()
    @Published var setupDismissed: Bool = DictationSettingsStore.loadSetupDismissed()
    @Published var tutorialVisible: Bool = !DictationSettingsStore.loadTutorialDismissed()
    @Published var tutorialPageIndex: Int = 0
    @Published var approvalRequest: ApprovalRequest?
    @Published var computerUseLLMHealth: HealthState = .warning("Not tested")
    @Published var computerUseStatus: ComputerUseStatus?
    @Published var resultPresentation: ResultPresentation?
    @Published var resultCopied: Bool = false
    @Published var transcriptUpdateCandidate: String?
    @Published var commandFeedback: DictationCommandFeedback?

    let accessibilityBridge = AccessibilityBridge()
    lazy var insertionService = InsertionService(client: accessibilityBridge)
    lazy var dictationCompletionCoordinator = DictationCompletionCoordinator(delegate: self)
    lazy var computerUseCoordinator = ComputerUseCoordinator(
        delegate: self,
        accessibilityBridge: accessibilityBridge
    )
    lazy var currentSession = DictationSession(delegate: self)
    lazy var askCoordinator = AskCoordinator(
        delegate: self,
        accessibilityBridge: accessibilityBridge
    )
    var onShortcutChanged: ((HotKeyShortcut) -> Void)?
    var onAskShortcutChanged: ((HotKeyShortcut?) -> Void)?
    var onShortcutRecordingChanged: ((Bool) -> Void)?
    var onSettingsRequested: (() -> Void)?
    var onTutorialRequested: (() -> Void)?

    weak var bubblePresenter: BubblePresenting?
    weak var computerUseActionVisualizer: ComputerUseActionVisualizing?

    let configProvider = CodexProxyConfigProvider()
    var config: CodexProxyConfig {
        configProvider.current()
    }
    let shortcutRecorder = ShortcutRecorder()
    var dedicatedAskModeActive = false
    private var activityAssertion: NSObjectProtocol?
    var closeTimer: Timer?
    private var previewRevealTask: Task<Void, Never>?
    var pendingSelectedText: String?
    var pendingAppContext: AppContext?
    var pendingFocusedFrame: CGRect?
    var pendingFocusedTextElement: AXUIElement?

    func beginPushToTalk() {
        beginPushToTalk(dedicatedAsk: false, locked: false)
    }

    func beginAskPushToTalk() {
        beginPushToTalk(dedicatedAsk: true, locked: false)
    }

    func beginLockedPushToTalk() {
        if mode == .finishing || mode == .cancelled {
            cancelActiveOperation()
        }
        beginPushToTalk(dedicatedAsk: false, locked: true)
    }

    func stopHandsFreeDictation() {
        guard isHandsFreeListening else { return }
        isHandsFreeListening = false
        endPushToTalk(releaseModifiers: 0)
    }

    private func beginPushToTalk(dedicatedAsk: Bool, locked: Bool) {
        guard !currentSession.isActive else { return }
        configProvider.refreshIfNeeded()
        dictationCompletionCoordinator.prepareForNewDictation(dedicatedAsk: dedicatedAsk)
        isHandsFreeListening = locked
        closeTimer?.invalidate()
        currentSession.resetStreaming()
        beginUserInitiatedActivity()

        isAccessibilityTrusted = accessibilityBridge.isTrusted
        setTranscript("", animated: false)
        editableTranscript = ""
        level = 0
        mode = .preparing

        let targetFrame = accessibilityBridge.focusedElementFrame()
        pendingFocusedFrame = targetFrame
        pendingFocusedTextElement = accessibilityBridge.focusedTextElement()
        pendingSelectedText = accessibilityBridge.selectedText()
        pendingAppContext = accessibilityBridge.frontmostAppContext()
        focusHealth = focusedTextTargetHealth()
        bubblePresenter?.show(near: targetFrame, level: level)

        guard isAccessibilityTrusted else {
            fail("Accessibility grant needs refresh.")
            accessibilityBridge.promptForAccessibilityIfNeeded()
            return
        }

        do {
            try currentSession.begin(dedicatedAsk: dedicatedAsk, locked: locked)
            playSoundCue(named: "Tink")
        } catch {
            fail(error.localizedDescription)
            return
        }
    }

    func endPushToTalk(releaseModifiers: UInt32 = 0) {
        guard currentSession.isActive else { return }
        isHandsFreeListening = false
        playSoundCue(named: "Pop")
        dictationCompletionCoordinator.setEditBeforeInsert(
            !dedicatedAskModeActive && shortcut.isReviewModifierHeld(in: releaseModifiers)
        )
        mode = .finishing
        currentSession.end()
    }

    func shutdown() {
        shortcutRecorder.stop()
        currentSession.shutdown()
        dictationCompletionCoordinator.cancelCompletionTask()
        computerUseCoordinator.shutdown()
        previewRevealTask?.cancel()
        previewRevealTask = nil
        editableTranscript = ""
        approvalRequest = nil
        computerUseActionVisualizer?.hideComputerUseVisualization()
    }

    func cancelActiveOperation() {
        switch mode {
        case .listening, .askListening, .offlineListening, .preparing, .reconnecting, .finishing, .offlineTranscribing,
             .askThinking:
            closeTimer?.invalidate()
            currentSession.cancel()
            dictationCompletionCoordinator.cancelCompletionTask()
            endUserInitiatedActivity()
            dedicatedAskModeActive = false
            isHandsFreeListening = false
            setTranscript("", animated: false)
            mode = .cancelled
            bubblePresenter?.show(near: pendingFocusedFrame, level: level)
            scheduleClose(after: 0.9)
        case .observingApp, .planningApp, .actingApp, .controllingApp, .awaitingApproval:
            stopComputerUse()
        case .editing:
            cancelEditableTranscript()
        case .transcriptUpdateAvailable:
            dismissFullTranscriptUpdate()
        case .failed:
            dismissError()
        default:
            break
        }
    }

    func appendTranscriptDelta(_ delta: String) {
        transcript.append(delta)
        retargetPreviewTranscript(to: transcript)
        updateLiveCommandFeedback()
    }

    func setTranscript(_ newValue: String, animated: Bool) {
        transcript = newValue

        guard animated else {
            previewRevealTask?.cancel()
            previewRevealTask = nil
            previewTranscript = newValue
            return
        }

        retargetPreviewTranscript(to: newValue)
    }

    private func retargetPreviewTranscript(to target: String) {
        previewRevealTask?.cancel()

        guard !target.isEmpty else {
            previewTranscript = ""
            previewRevealTask = nil
            return
        }

        if !target.hasPrefix(previewTranscript) {
            previewTranscript = String(target.prefix(commonPrefixLength(previewTranscript, target)))
        }

        if previewTranscript.isEmpty {
            previewTranscript = String(target.prefix(1))
        }

        previewRevealTask = Task { @MainActor in
            while self.previewTranscript != target, !Task.isCancelled {
                let remaining = target.count - self.previewTranscript.count
                guard remaining > 0 else { break }

                let step = remaining > 140 ? 3 : remaining > 70 ? 2 : 1
                self.previewTranscript = String(target.prefix(self.previewTranscript.count + step))
                try? await Task.sleep(nanoseconds: remaining > 70 ? 6_000_000 : 9_000_000)
            }

            if !Task.isCancelled {
                self.previewTranscript = target
            }
        }
    }

    private func commonPrefixLength(_ lhs: String, _ rhs: String) -> Int {
        var count = 0
        var leftIndex = lhs.startIndex
        var rightIndex = rhs.startIndex

        while leftIndex < lhs.endIndex, rightIndex < rhs.endIndex {
            guard lhs[leftIndex] == rhs[rightIndex] else { break }
            count += 1
            leftIndex = lhs.index(after: leftIndex)
            rightIndex = rhs.index(after: rightIndex)
        }

        return count
    }

    func complete(with text: String, source: TranscriptionCompletionSource = .realtimeFinal) {
        dictationCompletionCoordinator.complete(with: text, source: source)
    }

    func fail(_ message: String, closeDelay: TimeInterval? = WhisperBubbleModel.failureAutoDismissDelay) {
        let friendlyMessage = Self.friendlyErrorMessage(message)
        currentSession.cancel()
        endUserInitiatedActivity()
        dedicatedAskModeActive = false
        recordHistory(
            finalText: transcript,
            rawTranscript: nil,
            action: .insert,
            outcome: .failed
        )
        mode = .failed(friendlyMessage)
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
        if let closeDelay {
            scheduleClose(after: closeDelay)
        }
    }

    func dismissError() {
        guard case .failed = mode else { return }
        closeTimer?.invalidate()
        bubblePresenter?.hide()
        resetAfterClose()
    }

    func acceptFullTranscriptUpdate() {
        dictationCompletionCoordinator.acceptFullTranscriptUpdate()
    }

    func dismissFullTranscriptUpdate() {
        dictationCompletionCoordinator.dismissFullTranscriptUpdate()
    }

    func finishRealtimeStreamingAfterCompletion(source: TranscriptionCompletionSource) {
        guard source == .previewFallback else {
            currentSession.resetStreaming()
            return
        }

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await MainActor.run {
                guard let self,
                      self.mode != .transcriptUpdateAvailable
                else {
                    return
                }
                self.currentSession.resetStreaming()
            }
        }
    }

    func scheduleClose(after delay: TimeInterval = 0.8) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.bubblePresenter?.hide()
                self?.resetAfterClose()
            }
        }
    }

    func beginUserInitiatedActivity() {
        guard activityAssertion == nil else { return }
        activityAssertion = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "WhisperBubble dictation or computer-use run"
        )
    }

    func endUserInitiatedActivity() {
        guard let activityAssertion else { return }
        ProcessInfo.processInfo.endActivity(activityAssertion)
        self.activityAssertion = nil
    }

    private func playSoundCue(named name: String) {
        guard soundCuesEnabled else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func resetAfterClose() {
        currentSession.resetStreaming()
        endUserInitiatedActivity()
        mode = .idle
        setTranscript("", animated: false)
        editableTranscript = ""
        level = 0
        pendingSelectedText = nil
        pendingAppContext = nil
        pendingFocusedFrame = nil
        pendingFocusedTextElement = nil
        dictationCompletionCoordinator.resetAfterClose()
        askCoordinator.resetAfterClose()
        computerUseCoordinator.resetAfterClose()
        dedicatedAskModeActive = false
        isHandsFreeListening = false
        approvalRequest = nil
        computerUseStatus = nil
        resultPresentation = nil
        resultCopied = false
        transcriptUpdateCandidate = nil
        commandFeedback = nil
        currentSession.ensurePrewarmed()
    }

    private func updateLiveCommandFeedback() {
        guard mode == .listening || mode == .offlineListening else {
            commandFeedback = nil
            return
        }

        commandFeedback = DictationCommandParser.incrementalFeedback(
            for: transcript,
            commandsEnabled: voiceCommandsEnabled,
            commandWord: commandWord,
            voiceSnippets: personalizationSettings.snippets
        )
    }

    func acceptEditableTranscript(submit: Bool = false) {
        dictationCompletionCoordinator.acceptEditableTranscript(submit: submit)
    }

    func copyEditableTranscript() {
        dictationCompletionCoordinator.copyEditableTranscript()
    }

    func copyResult() {
        guard let result = resultPresentation else { return }
        let text = result.copyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        accessibilityBridge.copyToClipboard(text)
        resultCopied = true
    }

    func dismissResult() {
        closeTimer?.invalidate()
        askCoordinator.resetAfterClose()
        bubblePresenter?.hide()
        resetAfterClose()
    }

    var canRunSuggestedAskAction: Bool {
        askCoordinator.canRunSuggestedAction(mode: mode)
    }

    func runSuggestedAskAction() {
        guard canRunSuggestedAskAction else { return }
        let instruction = askCoordinator.suggestedActionInstruction
        Task {
            await runComputerUseInstruction(instruction)
        }
    }

    func cancelEditableTranscript() {
        dictationCompletionCoordinator.cancelEditableTranscript()
    }

    func approvePendingAction() {
        computerUseCoordinator.approvePendingAction()
    }

    func cancelPendingApproval() {
        computerUseCoordinator.cancelPendingApproval()
    }

    func stopComputerUse() {
        computerUseCoordinator.stopComputerUse()
    }

    func restorePendingTargetForEditableInsert() async {
        guard let processIdentifier = pendingAppContext?.processIdentifier else { return }
        accessibilityBridge.activateApplication(processIdentifier: processIdentifier)
        try? await Task.sleep(nanoseconds: 140_000_000)
    }

    func runComputerUseRoutine(_ routine: ComputerUseRoutine) async {
        await computerUseCoordinator.runRoutine(routine)
    }

    func runComputerUseInstruction(_ instruction: String, routinePrior: String? = nil) async {
        let resolvedInstruction = resolvedComputerUseInstruction(instruction)
        await computerUseCoordinator.runInstruction(resolvedInstruction, routinePrior: routinePrior)
    }

    private func resolvedComputerUseInstruction(_ instruction: String) -> String {
        askCoordinator.resolvedComputerUseInstruction(instruction)
    }

    func answerQuestion(_ question: String) async throws {
        try await askCoordinator.answerQuestion(question)
    }

    func recordHistory(
        finalText: String,
        rawTranscript: String?,
        action: DictationAction,
        outcome: DictationHistoryOutcome,
        appContext: AppContext? = nil
    ) {
        let cleaned = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard historyEnabled,
              !cleaned.isEmpty,
              !accessibilityBridge.secureEventInputActive
        else {
            return
        }

        let raw = rawTranscript?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let context = appContext ?? pendingAppContext
        historyEntries = DictationHistoryStore.shared.append(
            DictationHistoryEntry(
                finalText: cleaned,
                rawTranscript: raw == cleaned ? nil : raw,
                targetAppName: context?.name,
                targetBundleIdentifier: context?.bundleIdentifier,
                actionLabel: action.statusLabel,
                outcome: outcome
            )
        )
    }

    func currentLanguageCode() -> String? {
        transcriptionLanguage.languageCode(customCode: customLanguageCode)
    }

    static func friendlyErrorMessage(_ message: String) -> String {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()
        if lower.contains("accessibility") || lower.contains("not trusted") {
            return "Accessibility permission is needed."
        }
        if lower.contains("microphone") || lower.contains("input device") || lower.contains("no input") {
            return "No microphone is available."
        }
        if lower.contains("timed out") || lower.contains("timeout") {
            return "Connection timed out. Check the Codex proxy and try again."
        }
        if lower.contains("not connected to the internet")
            || lower.contains("not connected to internet")
            || lower.contains("cannot find host")
            || lower.contains("could not find host")
            || lower.contains("dns")
        {
            return "Network is unavailable. Check your connection and Codex proxy."
        }
        if lower.contains("nsurlerrordomain")
            || lower.contains("cannot connect")
            || lower.contains("could not connect")
            || lower.contains("connection refused")
            || lower.contains("network connection lost")
            || lower.contains("socket dropped")
            || lower.contains("websocket closed")
            || lower.contains("realtime receive failed")
            || lower.contains("realtime send failed")
            || lower.contains("realtime ping failed")
        {
            return "Realtime proxy is offline. Start it and try again."
        }
        return cleaned.isEmpty ? "Could not complete." : cleaned
    }

}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
