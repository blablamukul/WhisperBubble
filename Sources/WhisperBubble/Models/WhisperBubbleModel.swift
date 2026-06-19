import AppKit
@preconcurrency import ApplicationServices
import Combine
import Foundation
import OSLog

private let commandLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "Commands"
)

enum BubbleMode: Equatable {
    case idle
    case preparing
    case listening
    case finishing
    case editing
    case revising
    case inserted
    case replaced
    case advancedField
    case previousField
    case cleared
    case filledForm
    case observingApp
    case planningApp
    case actingApp
    case controllingApp
    case awaitingApproval
    case controlledApp
    case computerUseResult
    case blocked(String)
    case copied
    case copiedRevision
    case cancelled
    case dismissed
    case undone
    case failed(String)

    var label: String {
        switch self {
        case .idle:
            "Ready"
        case .preparing:
            "Warming up"
        case .listening:
            "Listening"
        case .finishing:
            "Polishing"
        case .editing:
            "Review"
        case .revising:
            "Revising"
        case .inserted:
            "Inserted"
        case .replaced:
            "Replaced"
        case .advancedField:
            "Next Field"
        case .previousField:
            "Previous Field"
        case .cleared:
            "Cleared"
        case .filledForm:
            "Filled Form"
        case .observingApp:
            "Observing"
        case .planningApp:
            "Planning"
        case .actingApp:
            "Acting"
        case .controllingApp:
            "Controlling"
        case .awaitingApproval:
            "Approve Action"
        case .controlledApp:
            "Controlled App"
        case .computerUseResult:
            "Result"
        case .blocked:
            "Blocked"
        case .copied:
            "Copied"
        case .copiedRevision:
            "Copied Revision"
        case .cancelled:
            "Cancelled"
        case .dismissed:
            "Cancelled"
        case .undone:
            "Undone"
        case .failed:
            "Could not complete"
        }
    }
}

extension BubbleMode {
    var isComputerUseStatusMode: Bool {
        switch self {
        case .observingApp, .planningApp, .actingApp, .controllingApp:
            return true
        default:
            return false
        }
    }
}

enum HealthState: Equatable {
    case checking(String)
    case ready(String)
    case warning(String)

    var label: String {
        switch self {
        case .checking(let label), .ready(let label), .warning(let label):
            label
        }
    }
}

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

struct ApprovalRequest: Equatable {
    let title: String
    let message: String
    let preview: String
    let risk: IntentRisk
    let confirmTitle: String
    let cancelTitle: String
}

struct ComputerUseStatus: Equatable {
    enum Stage: String, Equatable {
        case observing
        case planning
        case acting
        case stabilizing
        case awaitingApproval
        case resuming

        var title: String {
            switch self {
            case .observing:
                "Reading App"
            case .planning:
                "Planning Step"
            case .acting:
                "Taking Action"
            case .stabilizing:
                "Waiting for Page"
            case .awaitingApproval:
                "Waiting Approval"
            case .resuming:
                "Resuming"
            }
        }
    }

    let stage: Stage
    let turn: Int
    let maxTurns: Int
    let detail: String
    let appName: String
    let goalSummary: String
    let isFullAccess: Bool
    let adapter: ComputerUseAdapterIndicator?

    var turnText: String {
        "Step \(min(turn + 1, maxTurns)) of \(maxTurns)"
    }

    var accessText: String {
        isFullAccess ? "Full Access" : "Ask"
    }
}

private struct PendingComputerUseApproval {
    let loop: ComputerUseAgentLoop
    let approval: PendingComputerUseAgentApproval
}

private struct PendingBrowserHostApproval {
    let loop: ComputerUseAgentLoop
    let approval: PendingComputerUseBrowserHostApproval
}

@MainActor
final class WhisperBubbleModel: ObservableObject {
    @Published var mode: BubbleMode = .idle
    @Published var transcript: String = ""
    @Published private(set) var previewTranscript: String = ""
    @Published var editableTranscript: String = ""
    @Published var level: Double = 0
    @Published var shortcut: HotKeyShortcut = HotKeyShortcutStore.load()
    @Published var shortcutLabel: String = HotKeyShortcutStore.load().displayName
    @Published var isRecordingShortcut: Bool = false
    @Published var isAccessibilityTrusted: Bool = false
    @Published var isMicrophoneAuthorized: Bool = false
    @Published var dictationMode: DictationMode = DictationSettingsStore.loadMode()
    @Published var voiceCommandsEnabled: Bool = DictationSettingsStore.loadVoiceCommandsEnabled()
    @Published var commandWord: String = DictationSettingsStore.loadCommandWord()
    @Published var transcriptionLanguage: TranscriptionLanguage = DictationSettingsStore.loadLanguage()
    @Published var customLanguageCode: String = DictationSettingsStore.loadCustomLanguageCode()
    @Published var llmSettings: LLMSettings = LLMSettingsStore.load()
    @Published var llmTestHealth: HealthState = .warning("Not tested")
    @Published var proxyHealth: HealthState = .checking("Checking")
    @Published var focusHealth: HealthState = .checking("Checking")
    @Published var launchAtLoginEnabled: Bool = LaunchAtLoginService.isEnabled
    @Published var launchAtLoginStatus: String = LaunchAtLoginService.statusLabel
    @Published var setupDismissed: Bool = DictationSettingsStore.loadSetupDismissed()
    @Published var tutorialVisible: Bool = !DictationSettingsStore.loadTutorialDismissed()
    @Published var tutorialPageIndex: Int = 0
    @Published var approvalRequest: ApprovalRequest?
    @Published var computerUseLLMHealth: HealthState = .warning("Not tested")
    @Published var computerUseStatus: ComputerUseStatus?
    @Published var computerUseResult: ComputerUseResultPresentation?
    @Published var computerUseResultCopied: Bool = false

    let accessibilityBridge = AccessibilityBridge()
    private lazy var browserBridge = ComputerUseBrowserBridge(
        hostPolicyProvider: {
            ComputerUseBrowserHostPolicyStore.load()
        },
        fullAccessProvider: { [weak self] in
            self?.llmSettings.computerUseFullAccess ?? false
        }
    )
    private lazy var computerUseBackend = ComputerUseBrowserAwareBackend(
        accessibilityBackend: accessibilityBridge,
        browserBackend: browserBridge,
        nativeActionVisualizerProvider: { [weak self] in
            self?.computerUseActionVisualizer
        }
    )
    var onShortcutChanged: ((HotKeyShortcut) -> Void)?
    var onShortcutRecordingChanged: ((Bool) -> Void)?

    weak var bubblePresenter: BubblePresenting?
    weak var computerUseActionVisualizer: ComputerUseActionVisualizing?

    private let config = CodexProxyConfig.load()
    private let audioCapture = AudioCaptureService()
    private let shortcutRecorder = ShortcutRecorder()
    private var realtimeClient: RealtimeWhisperClient?
    private var realtimeAudioBuffer: RealtimeAudioBuffer?
    private var realtimeConnectionTask: Task<Void, Never>?
    private var isPushActive = false
    private var isCompleting = false
    private var finishTimer: Timer?
    private var closeTimer: Timer?
    private var completionTask: Task<Void, Never>?
    private var activeComputerUseTask: Task<Void, Never>?
    private var previewRevealTask: Task<Void, Never>?
    private var pendingSelectedText: String?
    private var pendingAppContext: AppContext?
    private var pendingFocusedFrame: CGRect?
    private var pendingFocusedTextElement: AXUIElement?
    private var completionBehavior: CompletionBehavior = .insertImmediately
    private var pendingEditableAction: DictationAction = .insert
    private var lastInsertion: LastInsertionRecord?
    private var pendingComputerUseApproval: PendingComputerUseApproval?
    private var pendingBrowserHostApproval: PendingBrowserHostApproval?

    func prepare() {
        isAccessibilityTrusted = accessibilityBridge.isTrusted
        browserBridge.start()
        refreshLaunchAtLoginStatus()
        refreshHealth()

        Task {
            let allowed = await AudioCaptureService.requestMicrophonePermission()
            await MainActor.run {
                self.isMicrophoneAuthorized = allowed
            }
        }
    }

    func refreshHealth() {
        isAccessibilityTrusted = accessibilityBridge.isTrusted
        focusHealth = focusedTextTargetHealth()
        proxyHealth = .checking("Checking")

        let config = config
        Task {
            let reachable = await ProxyHealthService.check(config: config)
            await MainActor.run {
                self.proxyHealth = reachable ? .ready("Reachable") : .warning("Offline")
            }
        }
    }

    func setLaunchAtLoginEnabled(_ isEnabled: Bool) {
        do {
            try LaunchAtLoginService.setEnabled(isEnabled)
            refreshLaunchAtLoginStatus()
        } catch {
            launchAtLoginEnabled = LaunchAtLoginService.isEnabled
            launchAtLoginStatus = error.localizedDescription
        }
    }

    func beginShortcutRecording() {
        isRecordingShortcut = true
        shortcutLabel = "Press keys..."
        onShortcutRecordingChanged?(true)

        shortcutRecorder.start(
            onCapture: { [weak self] shortcut in
                Task { @MainActor in
                    self?.setShortcut(shortcut)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.isRecordingShortcut = false
                    self?.shortcutLabel = self?.shortcut.displayName ?? HotKeyShortcut.default.displayName
                    self?.onShortcutRecordingChanged?(false)
                }
            }
        )
    }

    func cancelShortcutRecording() {
        shortcutRecorder.stop()
        isRecordingShortcut = false
        shortcutLabel = shortcut.displayName
        onShortcutRecordingChanged?(false)
    }

    private func setShortcut(_ newShortcut: HotKeyShortcut) {
        shortcut = newShortcut
        shortcutLabel = newShortcut.displayName
        isRecordingShortcut = false
        HotKeyShortcutStore.save(newShortcut)
        onShortcutChanged?(newShortcut)
        onShortcutRecordingChanged?(false)
    }

    func setDictationMode(_ newValue: DictationMode) {
        dictationMode = newValue
        DictationSettingsStore.saveMode(newValue)
    }

    func setVoiceCommandsEnabled(_ newValue: Bool) {
        voiceCommandsEnabled = newValue
        DictationSettingsStore.saveVoiceCommandsEnabled(newValue)
    }

    func setCommandWord(_ newValue: String) {
        commandWord = newValue
        DictationSettingsStore.saveCommandWord(newValue)
    }

    func setTranscriptionLanguage(_ newValue: TranscriptionLanguage) {
        transcriptionLanguage = newValue
        DictationSettingsStore.saveLanguage(newValue)
    }

    func setCustomLanguageCode(_ newValue: String) {
        customLanguageCode = newValue
        DictationSettingsStore.saveCustomLanguageCode(newValue)
    }

    func setLLMProvider(_ newValue: LLMProviderKind) {
        llmSettings.provider = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func setAzureModelName(_ newValue: String) {
        llmSettings.azureModelName = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func setGeminiModelName(_ newValue: String) {
        llmSettings.geminiModelName = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func setComputerUseProvider(_ newValue: LLMProviderKind) {
        llmSettings.computerUseProvider = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setAzureComputerUseModelName(_ newValue: String) {
        llmSettings.azureComputerUseModelName = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setGeminiComputerUseModelName(_ newValue: String) {
        llmSettings.geminiComputerUseModelName = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setAzureComputerUseReasoningEffort(_ newValue: OpenAIReasoningEffort) {
        llmSettings.azureComputerUseReasoningEffort = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setGeminiComputerUseThinkingLevel(_ newValue: GeminiThinkingLevel) {
        llmSettings.geminiComputerUseThinkingLevel = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setComputerUseFullAccess(_ newValue: Bool) {
        llmSettings.computerUseFullAccess = newValue
        LLMSettingsStore.save(llmSettings)
    }

    func setGeminiAPIKey(_ newValue: String) {
        llmSettings.geminiAPIKey = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func testLLM() {
        llmTestHealth = .checking("Testing")
        let service = LLMService(settings: llmSettings, codexConfig: config)
        Task {
            do {
                let result = try await service.test()
                await MainActor.run {
                    self.llmTestHealth = .ready(Self.shortStatus(result))
                }
            } catch {
                await MainActor.run {
                    self.llmTestHealth = .warning(Self.shortStatus(error.localizedDescription))
                }
            }
        }
    }

    func testComputerUseLLM() {
        computerUseLLMHealth = .checking("Testing")
        let service = LLMService(settings: llmSettings, codexConfig: config)
        Task {
            do {
                let result = try await service.testComputerUseAgent()
                await MainActor.run {
                    self.computerUseLLMHealth = .ready(Self.shortStatus(result))
                }
            } catch {
                await MainActor.run {
                    self.computerUseLLMHealth = .warning(Self.shortStatus(error.localizedDescription))
                }
            }
        }
    }

    func dismissSetupChecklist() {
        setupDismissed = true
        DictationSettingsStore.saveSetupDismissed(true)
    }

    func advanceTutorial() {
        guard tutorialPageIndex < TutorialPage.pages.count - 1 else {
            dismissTutorial()
            return
        }
        tutorialPageIndex += 1
    }

    func dismissTutorial() {
        tutorialVisible = false
        tutorialPageIndex = 0
        DictationSettingsStore.saveTutorialDismissed(true)
    }

    func showTutorial() {
        tutorialPageIndex = 0
        tutorialVisible = true
    }

    private func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = LaunchAtLoginService.isEnabled
        launchAtLoginStatus = LaunchAtLoginService.statusLabel
    }

    private func focusedTextTargetHealth() -> HealthState {
        guard isAccessibilityTrusted else {
            return .warning("Needs permission")
        }

        if accessibilityBridge.frontmostAppContext().bundleIdentifier == "com.mukul.WhisperBubble" {
            return .checking("Use shortcut")
        }

        return accessibilityBridge.hasFocusedTextTarget()
            ? .ready("Detected")
            : .warning("No text field")
    }

    func beginPushToTalk() {
        guard !isPushActive else { return }
        isPushActive = true
        finishTimer?.invalidate()
        closeTimer?.invalidate()
        resetRealtimeStreaming()

        isAccessibilityTrusted = accessibilityBridge.isTrusted
        setTranscript("", animated: false)
        editableTranscript = ""
        level = 0
        mode = .preparing
        isCompleting = false
        completionBehavior = .insertImmediately
        computerUseResult = nil
        computerUseResultCopied = false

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

        let audioBuffer = RealtimeAudioBuffer()
        let client = RealtimeWhisperClient(
            config: config,
            languageCode: currentLanguageCode()
        )
        realtimeAudioBuffer = audioBuffer
        realtimeClient = client

        client.onDelta = { [weak self] delta in
            Task { @MainActor in
                self?.appendTranscriptDelta(delta)
            }
        }

        client.onCompleted = { [weak self] text in
            Task { @MainActor in
                self?.complete(with: text)
            }
        }

        client.onError = { [weak self] message in
            Task { @MainActor in
                self?.fail(message)
            }
        }

        do {
            try audioCapture.start(
                onChunk: { [weak audioBuffer] data in
                    audioBuffer?.append(data)
                },
                onLevel: { [weak self] newLevel in
                    Task { @MainActor in
                        self?.level = newLevel
                        self?.bubblePresenter?.update(level: newLevel)
                    }
                }
            )
            mode = .listening
        } catch {
            fail(error.localizedDescription)
            return
        }

        realtimeConnectionTask = Task { [weak self, audioBuffer, client] in
            do {
                try await client.connect()
                let attachResult = await MainActor.run { () -> RealtimeAudioBuffer.AttachResult in
                    guard let self,
                          self.realtimeAudioBuffer === audioBuffer,
                          self.realtimeClient === client
                    else {
                        return .closed
                    }

                    let result = audioBuffer.attach(client)
                    if result.didAttach {
                        self.mode = self.isPushActive ? .listening : .finishing
                        if result.didSendCommit {
                            self.scheduleTranscriptCompletionFallback()
                        }
                    }
                    self.realtimeConnectionTask = nil
                    return result
                }

                if !attachResult.didAttach {
                    client.disconnect()
                }
            } catch {
                await MainActor.run {
                    guard let self,
                          self.realtimeAudioBuffer === audioBuffer,
                          self.realtimeClient === client
                    else {
                        return
                    }
                    self.realtimeConnectionTask = nil
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    func endPushToTalk(releaseModifiers: UInt32 = 0) {
        guard isPushActive else { return }
        isPushActive = false
        audioCapture.stop()
        completionBehavior = shortcut.isReviewModifierHeld(in: releaseModifiers)
            ? .editBeforeInsert
            : .insertImmediately
        mode = .finishing
        if realtimeAudioBuffer?.requestCommit() == true {
            scheduleTranscriptCompletionFallback()
        }
    }

    func shutdown() {
        shortcutRecorder.stop()
        audioCapture.stop()
        resetRealtimeStreaming()
        completionTask?.cancel()
        completionTask = nil
        activeComputerUseTask?.cancel()
        activeComputerUseTask = nil
        finishComputerUseBrowserSession()
        previewRevealTask?.cancel()
        previewRevealTask = nil
        editableTranscript = ""
        approvalRequest = nil
        pendingComputerUseApproval = nil
        pendingBrowserHostApproval = nil
        computerUseActionVisualizer?.hideComputerUseVisualization()
        browserBridge.stop()
    }

    private func appendTranscriptDelta(_ delta: String) {
        transcript.append(delta)
        retargetPreviewTranscript(to: transcript)
    }

    private func setTranscript(_ newValue: String, animated: Bool) {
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

    private func complete(with text: String) {
        guard !isCompleting else { return }
        isCompleting = true
        finishTimer?.invalidate()
        completionTask?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.completeDictation(with: text)
        }
        completionTask = task
    }

    private func completeDictation(with text: String) async {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanText.isEmpty else {
            fail("No speech detected.")
            return
        }

        computerUseResult = nil
        computerUseResultCopied = false

        do {
            let intentFormCandidates = IntentRouter.shouldCaptureFields(
                transcript: cleanText,
                commandsEnabled: voiceCommandsEnabled,
                commandWord: commandWord
            ) ? accessibilityBridge.formFieldCandidates() : []
            let intentControlCandidates = IntentRouter.shouldCaptureControls(
                transcript: cleanText,
                commandsEnabled: voiceCommandsEnabled,
                commandWord: commandWord
            ) ? accessibilityBridge.computerUseCandidates() : []
            let route = await IntentRouter.route(
                IntentRouteRequest(
                    transcript: cleanText,
                    commandWord: commandWord,
                    selectedText: pendingSelectedText,
                    lastInsertText: lastInsertion?.text,
                    focusedRole: accessibilityBridge.focusedElementRole(),
                    visibleFields: intentFormCandidates.map(\.descriptor),
                    visibleControls: intentControlCandidates.map(\.descriptor),
                    appName: pendingAppContext?.name,
                    bundleIdentifier: pendingAppContext?.bundleIdentifier
                ),
                commandsEnabled: voiceCommandsEnabled,
                llmService: LLMService(settings: llmSettings, codexConfig: config)
            )
            let command = route.command

            if command.action == .undoLastInsert {
                accessibilityBridge.undoLastAction()
                setTranscript("", animated: false)
                mode = .undone
                resetRealtimeStreaming()
                scheduleClose()
                return
            }

            if command.action == .cancelToClipboard, command.text.isEmpty {
                setTranscript("", animated: false)
                mode = .cancelled
                resetRealtimeStreaming()
                scheduleClose()
                return
            }

            if shouldAttemptLastInsertionRevision(for: command) {
                let didRevise = try await reviseLastInsertion(
                    with: command.text,
                    forceRevision: command.wantsLastInsertRevision,
                    finalAction: command.action
                )
                if didRevise {
                    resetRealtimeStreaming()
                    scheduleClose()
                    return
                }
            }

            if command.action == .fillFormFields {
                let candidates = intentFormCandidates.isEmpty
                    ? accessibilityBridge.formFieldCandidates()
                    : intentFormCandidates
                commandLogger.notice("Form fill calling LLM transcriptChars=\(command.text.count, privacy: .public) candidates=\(candidates.count, privacy: .public)")
                let plan = try await LLMService(settings: llmSettings, codexConfig: config)
                    .planFormFill(
                        FormFillRequest(
                            rawTranscript: command.text,
                            commandWord: commandWord,
                            visibleFields: candidates.map(\.descriptor),
                            appName: pendingAppContext?.name,
                            bundleIdentifier: pendingAppContext?.bundleIdentifier
                        )
                    )
                commandLogger.notice("Form fill LLM returned assignments=\(plan.fields.count, privacy: .public)")

                guard !plan.fields.isEmpty else {
                    fail("No form fields found.")
                    return
                }
                let preview = plan.fields
                    .map { "\($0.label): \($0.value)" }
                    .joined(separator: "\n")
                setTranscript(preview, animated: true)
                guard await performFormFill(plan.fields, candidates: candidates) else {
                    return
                }
                resetRealtimeStreaming()
                scheduleClose(after: 1.1)
                return
            }

            if command.action == .controlApp {
                if performLocalComputerUseShortcut(command.text) {
                    resetRealtimeStreaming()
                    scheduleClose(after: 1.1)
                    return
                }

                commandLogger.notice("Computer-use agent starting transcriptChars=\(command.text.count, privacy: .public)")
                let goalState = await computerUseGoalState(for: command.text)
                let loopConfiguration = ComputerUseLoopConfiguration.agentRun(
                    fullAccess: llmSettings.computerUseFullAccess
                )
                computerUseStatus = ComputerUseStatus(
                    stage: .observing,
                    turn: 0,
                    maxTurns: loopConfiguration.maxTurns,
                    detail: "Starting with \(pendingAppContext?.name ?? "active app")",
                    appName: pendingAppContext?.name ?? "Active app",
                    goalSummary: goalState.summaryLine,
                    isFullAccess: llmSettings.computerUseFullAccess,
                    adapter: nil
                )
                updateComputerUseVisualSurfaces(adapter: nil)
                if ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
                    adapter: nil,
                    appContext: pendingAppContext
                ) {
                    computerUseActionVisualizer?.beginComputerUseVisualization()
                }
                await computerUseBackend.beginComputerUseSession(appContext: pendingAppContext)
                activeComputerUseTask = completionTask
                let loop = ComputerUseAgentLoop(
                    provider: GenericJSONComputerUseAgentProvider(settings: llmSettings, codexConfig: config),
                    observer: computerUseBackend,
                    executor: computerUseBackend,
                    configuration: loopConfiguration
                )
                let result = await loop.start(
                    input: ComputerUseAgentInput(
                        rawTranscript: command.text,
                        commandWord: commandWord,
                        appContext: pendingAppContext,
                        goalState: goalState
                    ),
                    eventHandler: { [weak self] event in
                        self?.applyComputerUseLoopEvent(event)
                    }
                )
                if Task.isCancelled {
                    finishComputerUseBrowserSession()
                    activeComputerUseTask = nil
                    return
                }
                activeComputerUseTask = nil
                if handleComputerUseLoopResult(result, loop: loop) {
                    resetRealtimeStreaming()
                    scheduleClose(after: 1.1)
                }
                return
            }

            if command.action.allowsEmptyText, command.text.isEmpty {
                setTranscript("", animated: false)
                perform(command.action, with: "")
                resetRealtimeStreaming()
                scheduleClose()
                return
            }

            let effectiveMode = try await effectiveMode(for: command)
            let outputText = try await transformedText(for: command.text, mode: effectiveMode)
            guard !outputText.isEmpty else {
                fail("No text to use.")
                return
            }

            setTranscript(outputText, animated: true)
            if shouldEditBeforeInsert(for: command.action) {
                presentEditableTranscript(outputText, action: command.action)
                resetRealtimeStreaming()
                return
            }
            perform(command.action, with: outputText)
        } catch {
            fail(error.localizedDescription)
            return
        }

        resetRealtimeStreaming()
        scheduleClose()
    }

    private func fail(_ message: String, closeDelay: TimeInterval = 2.2) {
        finishTimer?.invalidate()
        audioCapture.stop()
        resetRealtimeStreaming()
        isPushActive = false
        activeComputerUseTask = nil
        mode = .failed(message)
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
        scheduleClose(after: closeDelay)
    }

    private func scheduleTranscriptCompletionFallback() {
        finishTimer?.invalidate()
        finishTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.complete(with: self?.transcript ?? "")
            }
        }
    }

    private func resetRealtimeStreaming() {
        realtimeAudioBuffer?.close()
        realtimeAudioBuffer = nil
        realtimeConnectionTask?.cancel()
        realtimeConnectionTask = nil
        realtimeClient?.disconnect()
        realtimeClient = nil
    }

    private func scheduleClose(after delay: TimeInterval = 0.8) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.bubblePresenter?.hide()
                self?.resetAfterClose()
            }
        }
    }

    private func resetAfterClose() {
        resetRealtimeStreaming()
        mode = .idle
        setTranscript("", animated: false)
        editableTranscript = ""
        level = 0
        pendingSelectedText = nil
        pendingAppContext = nil
        pendingFocusedFrame = nil
        pendingFocusedTextElement = nil
        approvalRequest = nil
        pendingComputerUseApproval = nil
        pendingBrowserHostApproval = nil
        computerUseStatus = nil
        computerUseResult = nil
        computerUseResultCopied = false
        activeComputerUseTask = nil
        completionTask = nil
    }

    private func computerUseGoalState(for transcript: String) async -> ComputerUseGoalState {
        let fallback = ComputerUseGoalState(rawTranscript: transcript)
        do {
            let extracted = try await LLMService(settings: llmSettings, codexConfig: config)
                .extractComputerUseGoalState(
                    ComputerUseGoalExtractionRequest(
                        rawTranscript: transcript,
                        commandWord: commandWord,
                        appName: pendingAppContext?.name,
                        bundleIdentifier: pendingAppContext?.bundleIdentifier
                    )
                )
            commandLogger.notice(
                "Computer-use goal extracted task=\(extracted.taskType, privacy: .public) constraints=\(extracted.constraints.count, privacy: .public)"
            )
            return extracted.constraints.isEmpty ? fallback : extracted
        } catch {
            commandLogger.error(
                "Computer-use goal extraction failed, using local fallback: \(error.localizedDescription, privacy: .public)"
            )
            return fallback
        }
    }

    private func effectiveMode(for command: DictationCommandResult) async throws -> DictationMode {
        if let requestedMode = command.requestedMode {
            return requestedMode
        }

        if command.action != .insert {
            return .raw
        }

        switch dictationMode {
        case .automatic:
            return command.wantsSelectionRewrite ? .rewriteSelection : .raw
        case .rewriteSelection:
            return command.wantsSelectionRewrite || hasPendingSelectedText ? .rewriteSelection : .raw
        default:
            return dictationMode
        }
    }

    private var hasPendingSelectedText: Bool {
        guard let pendingSelectedText else { return false }
        return !pendingSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func transformedText(for text: String, mode rewriteMode: DictationMode) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rewriteMode.needsRewrite else {
            return trimmed
        }

        let selectedText = await selectedTextForRewrite(mode: rewriteMode)
        if rewriteMode == .rewriteSelection, selectedText?.isEmpty ?? true {
            throw WhisperBubbleModelError.missingSelection
        }

        mode = .finishing
        let response = try await LLMService(settings: llmSettings, codexConfig: config)
            .rewrite(
                RewriteRequest(
                    mode: rewriteMode,
                    spokenText: trimmed,
                    selectedText: selectedText,
                    appName: pendingAppContext?.name,
                    bundleIdentifier: pendingAppContext?.bundleIdentifier
                )
            )

        return DictationCommandParser.removeTrailingCommandWord(
            from: response.text.trimmingCharacters(in: .whitespacesAndNewlines),
            commandWord: commandWord
        )
    }

    private func selectedTextForRewrite(mode rewriteMode: DictationMode) async -> String? {
        let existing = pendingSelectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing, !existing.isEmpty {
            return existing
        }

        guard rewriteMode == .rewriteSelection else {
            return existing
        }

        let fallback = await accessibilityBridge.selectedTextUsingClipboardFallback()
        pendingSelectedText = fallback
        return fallback?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func acceptEditableTranscript(submit: Bool = false) {
        let text = editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            cancelEditableTranscript()
            return
        }

        let action = submit ? .insertAndSubmit : pendingEditableAction
        Task {
            await restorePendingTargetForEditableInsert()
            setTranscript(text, animated: true)
            perform(action, with: text)
            scheduleClose()
        }
    }

    func copyEditableTranscript() {
        let text = editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            cancelEditableTranscript()
            return
        }

        accessibilityBridge.copyToClipboard(text)
        setTranscript(text, animated: true)
        mode = .copied
        scheduleClose()
    }

    func copyComputerUseResult() {
        guard let result = computerUseResult else { return }
        let text = result.copyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        accessibilityBridge.copyToClipboard(text)
        computerUseResultCopied = true
    }

    func dismissComputerUseResult() {
        closeTimer?.invalidate()
        bubblePresenter?.hide()
        resetAfterClose()
    }

    func cancelEditableTranscript() {
        editableTranscript = ""
        setTranscript("", animated: false)
        mode = .dismissed
        scheduleClose()
    }

    func approvePendingAction() {
        if let pendingBrowserHostApproval {
            let loop = pendingBrowserHostApproval.loop
            let approval = pendingBrowserHostApproval.approval
            ComputerUseBrowserHostPolicyStore.allow(approval.host)
            self.pendingBrowserHostApproval = nil
            approvalRequest = nil
            mode = .controllingApp
            updateComputerUseStatus(
                stage: .resuming,
                turn: nil,
                detail: "Reading \(approval.host)",
                adapter: .chromeExtension
            )
            updateComputerUseVisualSurfaces(adapter: .chromeExtension)
            Task {
                let result = await loop.resumeAfterBrowserHostApproval(
                    approval,
                    eventHandler: { [weak self] event in
                        self?.applyComputerUseLoopEvent(event)
                    }
                )
                if self.handleComputerUseLoopResult(result, loop: loop) {
                    self.scheduleClose(after: 1.1)
                }
            }
            return
        }

        guard let pendingComputerUseApproval else { return }
        let loop = pendingComputerUseApproval.loop
        let approval = pendingComputerUseApproval.approval
        self.pendingComputerUseApproval = nil
        approvalRequest = nil
        mode = .controllingApp
        updateComputerUseStatus(
            stage: .resuming,
            turn: nil,
            detail: "Returning to \(pendingAppContext?.name ?? "the app")",
            adapter: computerUseStatus?.adapter
        )
        updateComputerUseVisualSurfaces(adapter: computerUseStatus?.adapter)
        let task = Task { [weak self] in
            guard let self else { return }
            await restorePendingTargetForComputerUseApproval(approval)
            let result = await loop.resumeAfterApproval(
                approval,
                eventHandler: { [weak self] event in
                    self?.applyComputerUseLoopEvent(event)
                }
            )
            if Task.isCancelled {
                self.finishComputerUseBrowserSession()
                self.activeComputerUseTask = nil
                return
            }
            self.activeComputerUseTask = nil
            if self.handleComputerUseLoopResult(result, loop: loop) {
                self.scheduleClose(after: 1.1)
            }
        }
        activeComputerUseTask = task
    }

    func cancelPendingApproval() {
        finishComputerUseBrowserSession()
        pendingComputerUseApproval = nil
        if let pendingBrowserHostApproval {
            ComputerUseBrowserHostPolicyStore.block(pendingBrowserHostApproval.approval.host)
        }
        pendingBrowserHostApproval = nil
        approvalRequest = nil
        computerUseStatus = nil
        computerUseResult = nil
        setTranscript("", animated: false)
        mode = .dismissed
        scheduleClose()
    }

    func stopComputerUse() {
        finishComputerUseBrowserSession()
        activeComputerUseTask?.cancel()
        activeComputerUseTask = nil
        completionTask?.cancel()
        completionTask = nil
        pendingComputerUseApproval = nil
        approvalRequest = nil
        computerUseStatus = nil
        computerUseResult = nil
        audioCapture.stop()
        resetRealtimeStreaming()
        isPushActive = false
        setTranscript("Computer use stopped", animated: true)
        mode = .cancelled
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
        scheduleClose(after: 1.2)
    }

    private func restorePendingTargetForComputerUseApproval(_ approval: PendingComputerUseAgentApproval) async {
        if let bundleIdentifier = approval.observation.bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleIdentifier.isEmpty,
           bundleIdentifier != Bundle.main.bundleIdentifier {
            accessibilityBridge.activateApplication(bundleIdentifier: bundleIdentifier)
            try? await Task.sleep(nanoseconds: 180_000_000)
            return
        }

        guard let processIdentifier = pendingAppContext?.processIdentifier else { return }
        accessibilityBridge.activateApplication(processIdentifier: processIdentifier)
        try? await Task.sleep(nanoseconds: 180_000_000)
    }

    private func shouldEditBeforeInsert(for action: DictationAction) -> Bool {
        guard completionBehavior == .editBeforeInsert else { return false }
        switch action {
        case .insert, .insertAndSubmit, .insertAndAdvanceField:
            return true
        case .moveToNextField, .moveToPreviousField, .clearField, .fillFormFields,
             .controlApp, .copyOnly, .cancelToClipboard, .undoLastInsert:
            return false
        }
    }

    private func presentEditableTranscript(_ text: String, action: DictationAction) {
        pendingEditableAction = action
        editableTranscript = text
        mode = .editing
    }

    private func restorePendingTargetForEditableInsert() async {
        guard let processIdentifier = pendingAppContext?.processIdentifier else { return }
        accessibilityBridge.activateApplication(processIdentifier: processIdentifier)
        try? await Task.sleep(nanoseconds: 140_000_000)
    }

    private func shouldAttemptLastInsertionRevision(for command: DictationCommandResult) -> Bool {
        guard !hasPendingSelectedText,
              lastInsertion != nil,
              command.requestedMode == nil,
              !command.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return false
        }

        return command.wantsLastInsertRevision || command.allowsLastInsertRevisionFallback
    }

    private func reviseLastInsertion(
        with instruction: String,
        forceRevision: Bool,
        finalAction: DictationAction
    ) async throws -> Bool {
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedInstruction = DictationCommandParser.sanitizeRevisionInstruction(
            trimmedInstruction,
            commandWord: commandWord
        )
        guard !sanitizedInstruction.isEmpty else {
            throw WhisperBubbleModelError.missingRevisionInstruction
        }
        guard let lastInsertion, !lastInsertion.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WhisperBubbleModelError.missingLastInsertion
        }

        mode = .revising
        commandLogger.notice(
            "Last insert revision requested force=\(forceRevision, privacy: .public) action=\(finalAction.statusLabel, privacy: .public) instructionChars=\(sanitizedInstruction.count, privacy: .public) rawInstructionChars=\(trimmedInstruction.count, privacy: .public) sourceChars=\(lastInsertion.text.count, privacy: .public)"
        )

        let revision = try await revisedLastInsertionText(
            source: lastInsertion.text,
            instruction: sanitizedInstruction,
            forceRevision: forceRevision
        )

        guard revision.shouldRevise else {
            commandLogger.notice("Last insert revision planner declined fallback instruction")
            if forceRevision {
                throw WhisperBubbleModelError.emptyRevision
            }
            return false
        }

        let revisedText = DictationCommandParser.removeTrailingCommandWord(
            from: revision.text,
            commandWord: commandWord
        )
        guard !revisedText.isEmpty else {
            throw WhisperBubbleModelError.emptyRevision
        }
        if revisedText == lastInsertion.text {
            commandLogger.notice("Last insert revision returned unchanged text")
            if forceRevision {
                throw WhisperBubbleModelError.unchangedRevision
            }
            return false
        }

        setTranscript(revisedText, animated: true)
        commandLogger.notice(
            "Last insert revision produced outputChars=\(revisedText.count, privacy: .public) unchanged=\((revisedText == lastInsertion.text), privacy: .public)"
        )

        if finalAction == .copyOnly {
            accessibilityBridge.copyToClipboard(revisedText)
            mode = .copiedRevision
        } else if canSafelyReplace(lastInsertion) {
            accessibilityBridge.undoLastAction()
            try? await Task.sleep(nanoseconds: 120_000_000)
            accessibilityBridge.insert(
                revisedText,
                submit: finalAction == .insertAndSubmit,
                advanceField: finalAction == .insertAndAdvanceField
            )
            recordLastInsertion(revisedText, action: finalAction)
            mode = .replaced
        } else {
            accessibilityBridge.copyToClipboard(revisedText)
            mode = .copiedRevision
        }
        return true
    }

    private func revisedLastInsertionText(
        source: String,
        instruction: String,
        forceRevision: Bool
    ) async throws -> LastInsertRevisionResponse {
        if let localRevision = localReplacementRevision(source: source, instruction: instruction) {
            commandLogger.notice("Last insert revision used local replacement")
            return LastInsertRevisionResponse(
                shouldRevise: true,
                text: localRevision.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        commandLogger.notice("Last insert revision calling LLM")
        let response = try await LLMService(settings: llmSettings, codexConfig: config)
            .reviseLastInsert(
                LastInsertRevisionRequest(
                    instruction: instruction,
                    previousText: source,
                    forceRevision: forceRevision,
                    commandWord: commandWord,
                    appName: pendingAppContext?.name,
                    bundleIdentifier: pendingAppContext?.bundleIdentifier
                )
            )
        commandLogger.notice(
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
        guard record.action == .insert,
              Date().timeIntervalSince(record.createdAt) <= 120,
              sameApp(record.appContext, pendingAppContext),
              sameFrame(record.focusedFrame, pendingFocusedFrame ?? accessibilityBridge.focusedElementFrame())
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

    private func perform(_ action: DictationAction, with text: String) {
        switch action {
        case .insert:
            accessibilityBridge.insert(text)
            mode = .inserted
            recordLastInsertion(text, action: action)
        case .insertAndSubmit:
            accessibilityBridge.insert(text, submit: true)
            mode = .inserted
            recordLastInsertion(text, action: action)
        case .insertAndAdvanceField:
            if text.isEmpty {
                accessibilityBridge.moveToNextField()
            } else {
                accessibilityBridge.insert(text, advanceField: true)
                recordLastInsertion(text, action: action)
            }
            mode = .advancedField
        case .moveToNextField:
            accessibilityBridge.moveToNextField()
            mode = .advancedField
        case .moveToPreviousField:
            accessibilityBridge.moveToPreviousField()
            mode = .previousField
        case .clearField:
            accessibilityBridge.clearFocusedField(preferredElement: pendingFocusedTextElement)
            mode = .cleared
        case .fillFormFields:
            mode = .filledForm
        case .controlApp:
            mode = .controlledApp
        case .copyOnly:
            accessibilityBridge.copyToClipboard(text)
            mode = .copied
        case .cancelToClipboard:
            accessibilityBridge.copyToClipboard(text)
            mode = .cancelled
        case .undoLastInsert:
            accessibilityBridge.undoLastAction()
            mode = .undone
        }
    }

    private func performLocalComputerUseShortcut(_ instruction: String) -> Bool {
        guard let url = ComputerUseLocalShortcut.navigationURL(from: instruction) else { return false }
        NSWorkspace.shared.open(url)
        setTranscript("Open \(url.host(percentEncoded: false) ?? url.absoluteString)", animated: true)
        mode = .controlledApp
        commandLogger.notice("Computer use handled local URL navigation url=\(url.absoluteString, privacy: .public)")
        return true
    }

    private func applyComputerUseLoopEvent(_ event: ComputerUseLoopEvent) {
        switch event {
        case .observing(let turn, let adapter):
            mode = .observingApp
            let detail = "Reading \(pendingAppContext?.name ?? "active app")"
            updateComputerUseStatus(stage: .observing, turn: turn, detail: detail, adapter: adapter)
            setTranscript(detail, animated: false)
            updateComputerUseVisualSurfaces(adapter: adapter)
        case .planning(let turn, let adapter):
            mode = .planningApp
            let detail = "Choosing the next step"
            updateComputerUseStatus(stage: .planning, turn: turn, detail: detail, adapter: adapter)
            setTranscript(detail, animated: false)
            updateComputerUseVisualSurfaces(adapter: adapter)
        case .acting(_, let actions, let adapter):
            mode = .actingApp
            let detail = actions.map(\.previewLine).joined(separator: "\n")
            updateComputerUseStatus(stage: .acting, turn: nil, detail: detail, adapter: adapter)
            setTranscript(detail, animated: true)
            updateComputerUseVisualSurfaces(adapter: adapter)
        case .stabilizing(let turn, let adapter):
            mode = .controllingApp
            let detail = "Waiting for the page to settle"
            updateComputerUseStatus(stage: .stabilizing, turn: turn, detail: detail, adapter: adapter)
            setTranscript(detail, animated: false)
            updateComputerUseVisualSurfaces(adapter: adapter)
        case .awaitingApproval(let turn, let preview, let adapter):
            updateComputerUseStatus(stage: .awaitingApproval, turn: turn, detail: preview, adapter: adapter)
            setTranscript(preview, animated: true)
            mode = .awaitingApproval
            updateComputerUseVisualSurfaces(adapter: adapter)
        }
    }

    private func updateComputerUseStatus(
        stage: ComputerUseStatus.Stage,
        turn: Int?,
        detail: String,
        adapter: ComputerUseAdapterIndicator?
    ) {
        let current = computerUseStatus
        computerUseStatus = ComputerUseStatus(
            stage: stage,
            turn: turn ?? current?.turn ?? 0,
            maxTurns: current?.maxTurns ?? ComputerUseLoopConfiguration.default.maxTurns,
            detail: detail,
            appName: pendingAppContext?.name ?? current?.appName ?? "Active app",
            goalSummary: current?.goalSummary ?? "",
            isFullAccess: llmSettings.computerUseFullAccess,
            adapter: adapter
        )
    }

    @discardableResult
    private func handleComputerUseLoopResult(
        _ result: ComputerUseLoopResult,
        loop: ComputerUseAgentLoop
    ) -> Bool {
        switch result.outcome {
        case .done:
            finishComputerUseBrowserSession()
            let presentation = result.resultPresentation ?? ComputerUseResultPresentation.fromAgentDecision(
                preferredKind: .none,
                title: "",
                summary: result.summary,
                items: [],
                displaySpec: nil,
                goal: "",
                appName: pendingAppContext?.name
            )
            setTranscript(presentation.summary, animated: true)
            if presentation.isPersistent {
                computerUseResult = presentation
                computerUseResultCopied = false
                mode = .computerUseResult
                bubblePresenter?.show(near: pendingFocusedFrame, level: level)
            } else {
                computerUseResult = nil
                computerUseResultCopied = false
                mode = .controlledApp
            }
            computerUseStatus = nil
            return !presentation.isPersistent
        case .approvalRequired:
            guard let approval = result.approval else {
                finishComputerUseBrowserSession()
                fail("Approval was required, but no action was available.")
                return false
            }

            pendingComputerUseApproval = PendingComputerUseApproval(
                loop: loop,
                approval: approval
            )
            approvalRequest = ApprovalRequest(
                title: "Approve Action",
                message: "WhisperBubble wants to continue controlling \(pendingAppContext?.name ?? "the active app").",
                preview: approval.preview,
                risk: approval.risk,
                confirmTitle: "Approve",
                cancelTitle: "Cancel"
            )
            mode = .awaitingApproval
            updateComputerUseVisualSurfaces(adapter: computerUseStatus?.adapter)
            resetRealtimeStreaming()
            return false
        case .browserHostApprovalRequired:
            guard let approval = result.browserHostApproval else {
                finishComputerUseBrowserSession()
                fail("Website approval was required, but no host was available.")
                return false
            }

            pendingBrowserHostApproval = PendingBrowserHostApproval(
                loop: loop,
                approval: approval
            )
            approvalRequest = ApprovalRequest(
                title: "Approve Website Access",
                message: "WhisperBubble wants to read and control page elements in Chrome for \(approval.host).",
                preview: approval.preview,
                risk: .medium,
                confirmTitle: "Allow",
                cancelTitle: "Block"
            )
            mode = .awaitingApproval
            updateComputerUseVisualSurfaces(adapter: .chromeExtension)
            resetRealtimeStreaming()
            return false
        case .askUser:
            finishComputerUseBrowserSession()
            computerUseStatus = nil
            blockComputerUse(result.question ?? result.summary)
            return false
        case .failed:
            finishComputerUseBrowserSession()
            computerUseStatus = nil
            fail(result.failureReason ?? result.summary, closeDelay: 4.2)
            return false
        case .blocked, .maxTurnsReached:
            finishComputerUseBrowserSession()
            computerUseStatus = nil
            blockComputerUse(result.failureReason ?? result.summary)
            return false
        case .cancelled:
            finishComputerUseBrowserSession()
            computerUseStatus = nil
            mode = .cancelled
            scheduleClose()
            return false
        }
    }

    private func blockComputerUse(_ message: String) {
        finishComputerUseBrowserSession()
        audioCapture.stop()
        resetRealtimeStreaming()
        isPushActive = false
        pendingComputerUseApproval = nil
        pendingBrowserHostApproval = nil
        approvalRequest = nil
        computerUseStatus = nil
        setTranscript(message, animated: true)
        mode = .blocked(message)
        bubblePresenter?.show(near: pendingFocusedFrame, level: level)
        scheduleClose(after: 3.2)
    }

    private func finishComputerUseBrowserSession() {
        computerUseActionVisualizer?.hideComputerUseVisualization()
        computerUseBackend.endComputerUseSession()
    }

    private func updateComputerUseVisualSurfaces(adapter: ComputerUseAdapterIndicator?) {
        if ComputerUseVisualSurfaceRouting.shouldShowNativeStatusPanel(
            adapter: adapter,
            appContext: pendingAppContext
        ) {
            bubblePresenter?.show(near: pendingFocusedFrame, level: level)
        }

        if !ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
            adapter: adapter,
            appContext: pendingAppContext
        ) {
            computerUseActionVisualizer?.hideComputerUseVisualization()
        }
    }

    private func executePreparedComputerUse(
        _ prepared: PreparedComputerUseAction,
        candidates: [AccessibleComputerUseCandidate]
    ) async -> Bool {
        let result = await accessibilityBridge.performComputerUsePlan(
            prepared.steps,
            candidates: candidates
        )
        commandLogger.notice(
            "Computer use executed completed=\(result.completedSteps, privacy: .public) attempted=\(result.attemptedSteps, privacy: .public) failedAction=\(result.failedStep?.action ?? "", privacy: .public)"
        )

        guard result.failedStep == nil else {
            fail("Could not complete app action.")
            return false
        }

        mode = .controlledApp
        return true
    }

    private func performFormFill(
        _ fields: [FormFillAssignment],
        candidates: [AccessibleFormFieldCandidate]
    ) async -> Bool {
        let resolvedFields = resolveFormAssignments(fields, candidates: candidates)
        let mappedCount = resolvedFields.filter { $0.fieldID > 0 }.count
        commandLogger.notice(
            "Form fill resolved mappedFields=\(mappedCount, privacy: .public) assignments=\(resolvedFields.count, privacy: .public) candidates=\(candidates.count, privacy: .public)"
        )

        if accessibilityBridge.applyMappedFormAssignments(resolvedFields, candidates: candidates) {
            commandLogger.notice("Form fill applied mapped AX assignments count=\(resolvedFields.count, privacy: .public)")
            mode = .filledForm
            return true
        }

        if await accessibilityBridge.applyMappedFormAssignmentsWithActions(resolvedFields, candidates: candidates) {
            commandLogger.notice("Form fill applied AX action assignments count=\(resolvedFields.count, privacy: .public)")
            mode = .filledForm
            return true
        }

        guard accessibilityBridge.hasFocusedTextTarget()
            || accessibilityBridge.restoreFocus(to: pendingFocusedTextElement)
        else {
            commandLogger.notice("Form fill declined tab-order fallback because no focused text field is available")
            fail("Focus the first field or use visible field labels.")
            return false
        }

        commandLogger.notice(
            "Form fill fell back to tab order assignments=\(resolvedFields.count, privacy: .public) candidates=\(candidates.count, privacy: .public)"
        )
        accessibilityBridge.fillFormFields(resolvedFields.map(\.value))
        mode = .filledForm
        return true
    }

    private func resolveFormAssignments(
        _ fields: [FormFillAssignment],
        candidates: [AccessibleFormFieldCandidate]
    ) -> [FormFillAssignment] {
        let candidateByID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        var usedIDs = Set<Int>()

        return fields.map { assignment in
            if let candidate = candidateByID[assignment.fieldID],
               canFillFormCandidate(candidate),
               !usedIDs.contains(candidate.id) {
                usedIDs.insert(candidate.id)
                return assignment
            }

            if let candidate = bestCandidate(for: assignment.label, candidates: candidates, excluding: usedIDs),
               canFillFormCandidate(candidate) {
                usedIDs.insert(candidate.id)
                return FormFillAssignment(
                    fieldID: candidate.id,
                    label: assignment.label,
                    value: assignment.value
                )
            }

            return FormFillAssignment(
                fieldID: 0,
                label: assignment.label,
                value: assignment.value
            )
        }
    }

    private func canFillFormCandidate(_ candidate: AccessibleFormFieldCandidate) -> Bool {
        candidate.isSettable
            || candidate.role == "AXPopUpButton"
            || candidate.role == "AXComboBox"
            || candidate.role == "AXCheckBox"
            || candidate.role == "AXRadioButton"
    }

    private func bestCandidate(
        for assignmentLabel: String,
        candidates: [AccessibleFormFieldCandidate],
        excluding usedIDs: Set<Int>
    ) -> AccessibleFormFieldCandidate? {
        let scored = candidates
            .filter { !usedIDs.contains($0.id) }
            .map { candidate in
                (candidate: candidate, score: formLabelScore(assignmentLabel, candidate: candidate))
            }
            .filter { $0.score >= 0.55 }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.candidate.id < rhs.candidate.id
                }
                return lhs.score > rhs.score
            }

        guard let best = scored.first else { return nil }
        if scored.count > 1, scored[1].score == best.score {
            return nil
        }
        return best.candidate
    }

    private func formLabelScore(_ assignmentLabel: String, candidate: AccessibleFormFieldCandidate) -> Double {
        let requestedTokens = normalizedFieldTokens(assignmentLabel)
        let candidateText = ([candidate.label] + candidate.associatedLabels).joined(separator: " ")
        let candidateTokens = normalizedFieldTokens(candidateText)
        guard !requestedTokens.isEmpty, !candidateTokens.isEmpty else { return 0 }

        let overlap = requestedTokens.intersection(candidateTokens).count
        var score = Double(overlap) / Double(requestedTokens.count)

        let requestedPhrase = normalizedFieldPhrase(assignmentLabel)
        let candidatePhrase = normalizedFieldPhrase(candidateText)
        if !requestedPhrase.isEmpty,
           !candidatePhrase.isEmpty,
           (candidatePhrase.contains(requestedPhrase) || requestedPhrase.contains(candidatePhrase)) {
            score = max(score, 0.95)
        }

        if let firstNearby = candidate.associatedLabels.first,
           normalizedFieldTokens(firstNearby).isSuperset(of: requestedTokens) {
            score += 0.25
        } else if candidate.associatedLabels.contains(where: {
            normalizedFieldTokens($0).isSuperset(of: requestedTokens)
        }) {
            score += 0.08
        }

        if candidate.role == "AXPopUpButton" || candidate.role == "AXComboBox" {
            let valueTokens = normalizedFieldTokens(candidate.valuePreview ?? "")
            if !valueTokens.isDisjoint(with: requestedTokens) {
                score += 0.12
            }
        }

        return score
    }

    private func normalizedFieldTokens(_ text: String) -> Set<String> {
        let stopwords: Set<String> = [
            "field", "text", "input", "value", "required", "optional",
            "enter", "type", "axtextfield", "axtextarea", "axcombobox",
            "axpopupbutton", "dropdown", "drop", "down", "combo", "box"
        ]

        return Set(
            normalizedFieldPhrase(text)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count > 1 && !stopwords.contains($0) }
        )
    }

    private func normalizedFieldPhrase(_ text: String) -> String {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "e-mail", with: "email")
            .replacingOccurrences(of: "e mail", with: "email")
        let scalars = normalized.unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(separator: " ")
            .joined(separator: " ")
    }

    private func recordLastInsertion(_ text: String, action: DictationAction) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        lastInsertion = LastInsertionRecord(
            text: cleaned,
            action: action,
            appContext: pendingAppContext,
            focusedFrame: pendingFocusedFrame,
            createdAt: Date()
        )
    }

    private func currentLanguageCode() -> String? {
        transcriptionLanguage.languageCode(customCode: customLanguageCode)
    }

    private static func shortStatus(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > 28 else { return normalized.isEmpty ? "OK" : normalized }
        return String(normalized.prefix(25)) + "..."
    }

}

private extension DictationAction {
    var allowsEmptyText: Bool {
        switch self {
        case .insertAndAdvanceField, .moveToNextField, .moveToPreviousField, .clearField:
            true
        case .insert, .insertAndSubmit, .fillFormFields, .controlApp, .copyOnly, .cancelToClipboard, .undoLastInsert:
            false
        }
    }
}

private enum WhisperBubbleModelError: LocalizedError {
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
