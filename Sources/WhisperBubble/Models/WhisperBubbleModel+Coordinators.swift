import AppKit
@preconcurrency import ApplicationServices
import Foundation

extension WhisperBubbleModel: DictationCompletionCoordinatorDelegate {
    var completionCurrentTranscript: String {
        transcript
    }

    var completionAccessibilityBridge: AccessibilityBridge {
        accessibilityBridge
    }

    var completionInsertionService: InsertionService {
        insertionService
    }

    var completionPendingSelectedText: String? {
        get { pendingSelectedText }
        set { pendingSelectedText = newValue }
    }

    var completionPendingAppContext: AppContext? {
        pendingAppContext
    }

    var completionPendingFocusedFrame: CGRect? {
        pendingFocusedFrame
    }

    var completionPendingFocusedTextElement: AXUIElement? {
        pendingFocusedTextElement
    }

    func completionCurrentConfig() -> CodexProxyConfig {
        config
    }

    func completionCurrentLanguageCode() -> String? {
        currentLanguageCode()
    }

    func completionRepairTranscriptScript(_ request: TranscriptRepairRequest) async throws -> TranscriptRepairResponse {
        try await LLMService(settings: llmSettings, codexConfig: completionCurrentConfig())
            .repairTranscriptScript(request)
    }

    func completionSetTranscript(_ text: String, animated: Bool) {
        setTranscript(text, animated: animated)
    }

    func completionFail(_ message: String) {
        fail(message)
    }

    func completionScheduleClose(after delay: TimeInterval) {
        scheduleClose(after: delay)
    }

    func completionResetRealtimeStreaming() {
        currentSession.resetStreaming()
    }

    func completionFinishRealtimeStreamingAfterCompletion(source: TranscriptionCompletionSource) {
        finishRealtimeStreamingAfterCompletion(source: source)
    }

    func completionRunComputerUseRoutine(_ routine: ComputerUseRoutine) async {
        await runComputerUseRoutine(routine)
    }

    func completionRunComputerUseInstruction(_ instruction: String) async {
        await runComputerUseInstruction(instruction)
    }

    func completionAnswerQuestion(_ question: String) async throws {
        try await answerQuestion(question)
    }

    func completionRestorePendingTargetForEditableInsert() async {
        await restorePendingTargetForEditableInsert()
    }

    func completionShowBubble() {
        closeTimer?.invalidate()
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
    }

    func completionRecordHistory(
        finalText: String,
        rawTranscript: String?,
        action: DictationAction,
        outcome: DictationHistoryOutcome,
        appContext: AppContext?
    ) {
        recordHistory(
            finalText: finalText,
            rawTranscript: rawTranscript,
            action: action,
            outcome: outcome,
            appContext: appContext
        )
    }
}

extension WhisperBubbleModel: RealtimeSessionCoordinatorDelegate, RealtimeSessionTranscriptProviding {
    func realtimeCurrentConfig() -> CodexProxyConfig {
        configProvider.refreshIfNeeded()
    }

    func realtimeCurrentLanguageCode() -> String? {
        currentLanguageCode()
    }

    func realtimeSetMode(_ mode: BubbleMode) {
        self.mode = mode
    }

    func realtimeDidUpdateLevel(_ level: Double) {
        self.level = level
        bubblePresenter?.update(level: level)
    }

    func realtimeDidReceiveDelta(_ delta: String) {
        appendTranscriptDelta(delta)
    }

    func realtimeDidComplete(_ text: String, source: TranscriptionCompletionSource) {
        complete(with: text, source: source)
    }

    func realtimeDidFail(_ message: String) {
        fail(message)
    }

    func realtimeDidChangeHandsFreeListening(_ isListening: Bool) {
        isHandsFreeListening = isListening
    }

    func realtimeShouldStopHandsFreeDictation() {
        stopHandsFreeDictation()
    }

    func realtimeCurrentTranscript() -> String {
        transcript
    }
}

extension WhisperBubbleModel: AskCoordinatorDelegate {
    var askAppContext: AppContext? {
        pendingAppContext
    }

    var askSelectedText: String? {
        pendingSelectedText
    }

    var askFocusedFrame: CGRect? {
        pendingFocusedFrame
    }

    var askLevel: Double {
        level
    }

    var askMode: BubbleMode {
        get { mode }
        set { mode = newValue }
    }

    func askCurrentConfig() -> CodexProxyConfig {
        config
    }

    func askSetTranscript(_ text: String, animated: Bool) {
        setTranscript(text, animated: animated)
    }

    func askShowBubble() {
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
    }
}

extension WhisperBubbleModel: ComputerUseCoordinatorDelegate {
    var computerUseAppContext: AppContext? {
        get { pendingAppContext }
        set { pendingAppContext = newValue }
    }

    var computerUseFocusedFrame: CGRect? {
        get { pendingFocusedFrame }
        set { pendingFocusedFrame = newValue }
    }

    var computerUseLevel: Double {
        level
    }

    func currentCodexConfig() -> CodexProxyConfig {
        config
    }

    func computerUseSetTranscript(_ text: String, animated: Bool) {
        setTranscript(text, animated: animated)
    }

    func computerUseSetMode(_ mode: BubbleMode) {
        self.mode = mode
    }

    func computerUseShowBubble() {
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
    }

    func computerUseCancelCloseTimer() {
        closeTimer?.invalidate()
    }

    func computerUseScheduleClose(after delay: TimeInterval) {
        scheduleClose(after: delay)
    }

    func computerUseResetRealtimeStreaming() {
        currentSession.cancel()
    }

    func computerUseStopAudio() {
        currentSession.stopAudio()
    }

    func computerUseCancelCompletionTask() {
        dictationCompletionCoordinator.cancelCompletionTask()
    }

    func computerUseBeginUserInitiatedActivity() {
        beginUserInitiatedActivity()
    }

    func computerUseEndUserInitiatedActivity() {
        endUserInitiatedActivity()
    }

    func computerUseFail(_ message: String) {
        fail(message)
    }
}
