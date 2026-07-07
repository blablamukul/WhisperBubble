import AppKit
import Foundation
import OSLog

private let computerUseCoordinatorLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "ComputerUseCoordinator"
)

@MainActor
protocol ComputerUseCoordinatorDelegate: AnyObject {
    var llmSettings: LLMSettings { get }
    var commandWord: String { get }
    var computerUseAppContext: AppContext? { get set }
    var computerUseFocusedFrame: CGRect? { get set }
    var computerUseLevel: Double { get }
    var approvalRequest: ApprovalRequest? { get set }
    var computerUseStatus: ComputerUseStatus? { get set }
    var resultPresentation: ResultPresentation? { get set }
    var resultCopied: Bool { get set }
    var computerUseRoutines: [ComputerUseRoutine] { get set }
    var computerUseActionVisualizer: (any ComputerUseActionVisualizing)? { get }

    func currentCodexConfig() -> CodexProxyConfig
    func computerUseSetTranscript(_ text: String, animated: Bool)
    func computerUseSetMode(_ mode: BubbleMode)
    func computerUseShowBubble()
    func computerUseCancelCloseTimer()
    func computerUseScheduleClose(after delay: TimeInterval)
    func computerUseResetRealtimeStreaming()
    func computerUseStopAudio()
    func computerUseCancelCompletionTask()
    func computerUseBeginUserInitiatedActivity()
    func computerUseEndUserInitiatedActivity()
    func computerUseFail(_ message: String)
}

@MainActor
final class ComputerUseCoordinator {
    private struct PendingComputerUseApproval {
        let loop: ComputerUseAgentLoop
        let approval: PendingComputerUseAgentApproval
    }

    private struct PendingBrowserHostApproval {
        let loop: ComputerUseAgentLoop
        let approval: PendingComputerUseBrowserHostApproval
    }

    private weak var delegate: (any ComputerUseCoordinatorDelegate)?
    private let accessibilityBridge: AccessibilityBridge
    private let browserBridge: ComputerUseBrowserBridge
    private let computerUseBackend: ComputerUseBrowserAwareBackend
    private var activeComputerUseTask: Task<Void, Never>?
    private var activeComputerUseInstruction: String?
    private var activeComputerUseRoutineReplay = false
    private var pendingRoutineDraft: ComputerUseRoutineDraft?
    private var pendingComputerUseApproval: PendingComputerUseApproval?
    private var pendingBrowserHostApproval: PendingBrowserHostApproval?

    init(
        delegate: any ComputerUseCoordinatorDelegate,
        accessibilityBridge: AccessibilityBridge
    ) {
        self.delegate = delegate
        self.accessibilityBridge = accessibilityBridge
        let browserBridge = ComputerUseBrowserBridge(
            hostPolicyProvider: {
                ComputerUseBrowserHostPolicyStore.load()
            },
            fullAccessProvider: { [weak delegate] in
                delegate?.llmSettings.computerUseFullAccess ?? false
            }
        )
        self.browserBridge = browserBridge
        self.computerUseBackend = ComputerUseBrowserAwareBackend(
            accessibilityBackend: accessibilityBridge,
            browserBackend: browserBridge,
            nativeActionVisualizerProvider: { [weak delegate] in
                delegate?.computerUseActionVisualizer
            }
        )
    }

    func start() {
        browserBridge.start()
    }

    func shutdown() {
        activeComputerUseTask?.cancel()
        activeComputerUseTask = nil
        finishBrowserSession()
        pendingComputerUseApproval = nil
        pendingBrowserHostApproval = nil
        pendingRoutineDraft = nil
        delegate?.approvalRequest = nil
        delegate?.computerUseActionVisualizer?.hideComputerUseVisualization()
        browserBridge.stop()
    }

    func resetAfterClose() {
        activeComputerUseInstruction = nil
        activeComputerUseRoutineReplay = false
        pendingRoutineDraft = nil
        pendingComputerUseApproval = nil
        pendingBrowserHostApproval = nil
        delegate?.approvalRequest = nil
        delegate?.computerUseStatus = nil
        delegate?.resultPresentation = nil
        delegate?.resultCopied = false
        activeComputerUseTask = nil
    }

    func canSaveCurrentRoutine(mode: BubbleMode) -> Bool {
        pendingRoutineDraft != nil && mode == .resultCard
    }

    func saveCurrentRoutine() {
        guard let pendingRoutineDraft, let delegate else { return }
        _ = ComputerUseRoutineStore.shared.save(pendingRoutineDraft)
        delegate.computerUseRoutines = ComputerUseRoutineStore.shared.load()
        self.pendingRoutineDraft = nil
        delegate.resultCopied = false
    }

    func runRoutine(_ routine: ComputerUseRoutine) async {
        guard let delegate else { return }
        ComputerUseRoutineStore.shared.markRun(id: routine.id)
        delegate.computerUseRoutines = ComputerUseRoutineStore.shared.load()
        if let bundleIdentifier = routine.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleIdentifier.isEmpty {
            accessibilityBridge.activateApplication(bundleIdentifier: bundleIdentifier)
            try? await Task.sleep(nanoseconds: 180_000_000)
            delegate.computerUseAppContext = accessibilityBridge.frontmostAppContext()
            delegate.computerUseFocusedFrame = accessibilityBridge.focusedElementFrame()
        }
        await runInstruction(routine.goal, routinePrior: routine.promptHint)
    }

    func runInstruction(_ instruction: String, routinePrior: String? = nil) async {
        guard let delegate else { return }
        let resolvedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedInstruction.isEmpty else {
            delegate.computerUseFail("No action to perform.")
            return
        }

        if performLocalShortcut(resolvedInstruction) {
            delegate.computerUseResetRealtimeStreaming()
            delegate.computerUseScheduleClose(after: 1.1)
            return
        }

        delegate.computerUseCancelCloseTimer()
        delegate.computerUseBeginUserInitiatedActivity()
        delegate.resultPresentation = nil
        delegate.resultCopied = false
        pendingRoutineDraft = nil
        activeComputerUseInstruction = resolvedInstruction
        activeComputerUseRoutineReplay = routinePrior?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        delegate.computerUseSetMode(.observingApp)
        delegate.computerUseSetTranscript(resolvedInstruction, animated: true)

        computerUseCoordinatorLogger.notice(
            "Computer-use agent starting transcriptChars=\(resolvedInstruction.count, privacy: .public)"
        )
        let goalState = await computerUseGoalState(for: resolvedInstruction)
        let loopConfiguration = ComputerUseLoopConfiguration.agentRun(
            fullAccess: delegate.llmSettings.computerUseFullAccess
        )
        delegate.computerUseStatus = ComputerUseStatus(
            stage: .observing,
            turn: 0,
            maxTurns: loopConfiguration.maxTurns,
            detail: "Starting with \(delegate.computerUseAppContext?.name ?? "active app")",
            appName: delegate.computerUseAppContext?.name ?? "Active app",
            goalSummary: goalState.summaryLine,
            isFullAccess: delegate.llmSettings.computerUseFullAccess,
            adapter: nil
        )
        updateVisualSurfaces(adapter: nil)
        if ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
            adapter: nil,
            appContext: delegate.computerUseAppContext
        ) {
            delegate.computerUseActionVisualizer?.beginComputerUseVisualization()
        }
        await computerUseBackend.beginComputerUseSession(appContext: delegate.computerUseAppContext)
        let loop = ComputerUseAgentLoop(
            provider: ComputerUseProviderSelector.makeProvider(
                settings: delegate.llmSettings,
                codexConfig: delegate.currentCodexConfig()
            ),
            observer: computerUseBackend,
            executor: computerUseBackend,
            configuration: loopConfiguration
        )
        let result = await loop.start(
            input: ComputerUseAgentInput(
                rawTranscript: resolvedInstruction,
                commandWord: delegate.commandWord,
                appContext: delegate.computerUseAppContext,
                goalState: goalState,
                routinePrior: routinePrior
            ),
            eventHandler: { [weak self] event in
                self?.applyLoopEvent(event)
            }
        )
        if Task.isCancelled {
            finishBrowserSession()
            activeComputerUseTask = nil
            return
        }
        activeComputerUseTask = nil
        if handleLoopResult(result, loop: loop) {
            delegate.computerUseResetRealtimeStreaming()
            delegate.computerUseScheduleClose(after: 1.1)
        }
    }

    func approvePendingAction() {
        guard let delegate else { return }
        if let pendingBrowserHostApproval {
            let loop = pendingBrowserHostApproval.loop
            let approval = pendingBrowserHostApproval.approval
            ComputerUseBrowserHostPolicyStore.allow(approval.host)
            self.pendingBrowserHostApproval = nil
            delegate.approvalRequest = nil
            delegate.computerUseSetMode(.controllingApp)
            updateStatus(
                stage: .resuming,
                turn: nil,
                detail: "Reading \(approval.host)",
                adapter: .chromeExtension
            )
            updateVisualSurfaces(adapter: .chromeExtension)
            activeComputerUseTask = Task { [weak self] in
                guard let self else { return }
                let result = await loop.resumeAfterBrowserHostApproval(
                    approval,
                    eventHandler: { [weak self] event in
                        self?.applyLoopEvent(event)
                    }
                )
                if self.handleLoopResult(result, loop: loop) {
                    self.delegate?.computerUseScheduleClose(after: 1.1)
                }
                self.activeComputerUseTask = nil
            }
            return
        }

        guard let pendingComputerUseApproval else { return }
        let loop = pendingComputerUseApproval.loop
        let approval = pendingComputerUseApproval.approval
        self.pendingComputerUseApproval = nil
        delegate.approvalRequest = nil
        delegate.computerUseSetMode(.controllingApp)
        updateStatus(
            stage: .resuming,
            turn: nil,
            detail: "Returning to \(delegate.computerUseAppContext?.name ?? "the app")",
            adapter: delegate.computerUseStatus?.adapter
        )
        updateVisualSurfaces(adapter: delegate.computerUseStatus?.adapter)
        activeComputerUseTask = Task { [weak self] in
            guard let self else { return }
            await self.restorePendingTarget(for: approval)
            let result = await loop.resumeAfterApproval(
                approval,
                eventHandler: { [weak self] event in
                    self?.applyLoopEvent(event)
                }
            )
            if Task.isCancelled {
                self.finishBrowserSession()
                self.activeComputerUseTask = nil
                return
            }
            self.activeComputerUseTask = nil
            if self.handleLoopResult(result, loop: loop) {
                self.delegate?.computerUseScheduleClose(after: 1.1)
            }
        }
    }

    func cancelPendingApproval() {
        guard let delegate else { return }
        finishBrowserSession()
        pendingComputerUseApproval = nil
        if let pendingBrowserHostApproval {
            ComputerUseBrowserHostPolicyStore.block(pendingBrowserHostApproval.approval.host)
        }
        pendingBrowserHostApproval = nil
        delegate.approvalRequest = nil
        delegate.computerUseStatus = nil
        delegate.resultPresentation = nil
        delegate.computerUseSetTranscript("", animated: false)
        delegate.computerUseSetMode(.dismissed)
        delegate.computerUseScheduleClose(after: 0.8)
    }

    func stopComputerUse() {
        guard let delegate else { return }
        finishBrowserSession()
        activeComputerUseTask?.cancel()
        activeComputerUseTask = nil
        delegate.computerUseCancelCompletionTask()
        pendingComputerUseApproval = nil
        delegate.approvalRequest = nil
        delegate.computerUseStatus = nil
        delegate.resultPresentation = nil
        delegate.computerUseStopAudio()
        delegate.computerUseResetRealtimeStreaming()
        delegate.computerUseSetTranscript("Computer use stopped", animated: true)
        delegate.computerUseSetMode(.cancelled)
        delegate.computerUseShowBubble()
        delegate.computerUseScheduleClose(after: 1.2)
    }

    private func computerUseGoalState(for transcript: String) async -> ComputerUseGoalState {
        guard let delegate else { return ComputerUseGoalState(rawTranscript: transcript) }
        let fallback = ComputerUseGoalState(rawTranscript: transcript)
        do {
            let extracted = try await LLMService(
                settings: delegate.llmSettings,
                codexConfig: delegate.currentCodexConfig()
            )
            .extractComputerUseGoalState(
                ComputerUseGoalExtractionRequest(
                    rawTranscript: transcript,
                    commandWord: delegate.commandWord,
                    appName: delegate.computerUseAppContext?.name,
                    bundleIdentifier: delegate.computerUseAppContext?.bundleIdentifier
                )
            )
            computerUseCoordinatorLogger.notice(
                "Computer-use goal extracted task=\(extracted.taskType, privacy: .public) constraints=\(extracted.constraints.count, privacy: .public)"
            )
            return extracted.constraints.isEmpty ? fallback : extracted
        } catch {
            computerUseCoordinatorLogger.error(
                "Computer-use goal extraction failed, using local fallback: \(error.localizedDescription, privacy: .public)"
            )
            return fallback
        }
    }

    private func performLocalShortcut(_ instruction: String) -> Bool {
        guard let delegate,
              let url = ComputerUseLocalShortcut.navigationURL(from: instruction)
        else {
            return false
        }
        NSWorkspace.shared.open(url)
        delegate.computerUseSetTranscript(
            "Open \(url.host(percentEncoded: false) ?? url.absoluteString)",
            animated: true
        )
        delegate.computerUseSetMode(.controlledApp)
        computerUseCoordinatorLogger.notice(
            "Computer use handled local URL navigation url=\(url.absoluteString, privacy: .public)"
        )
        return true
    }

    private func restorePendingTarget(for approval: PendingComputerUseAgentApproval) async {
        guard let delegate else { return }
        if let bundleIdentifier = approval.observation.bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleIdentifier.isEmpty,
           bundleIdentifier != Bundle.main.bundleIdentifier {
            accessibilityBridge.activateApplication(bundleIdentifier: bundleIdentifier)
            try? await Task.sleep(nanoseconds: 180_000_000)
            return
        }

        guard let processIdentifier = delegate.computerUseAppContext?.processIdentifier else { return }
        accessibilityBridge.activateApplication(processIdentifier: processIdentifier)
        try? await Task.sleep(nanoseconds: 180_000_000)
    }

    private func applyLoopEvent(_ event: ComputerUseLoopEvent) {
        guard let delegate else { return }
        switch event {
        case .observing(let turn, let adapter):
            delegate.computerUseSetMode(.observingApp)
            let detail = "Reading \(delegate.computerUseAppContext?.name ?? "active app")"
            updateStatus(stage: .observing, turn: turn, detail: detail, adapter: adapter)
            delegate.computerUseSetTranscript(detail, animated: false)
            updateVisualSurfaces(adapter: adapter)
        case .planning(let turn, let adapter):
            delegate.computerUseSetMode(.planningApp)
            let detail = "Choosing the next step"
            updateStatus(stage: .planning, turn: turn, detail: detail, adapter: adapter)
            delegate.computerUseSetTranscript(detail, animated: false)
            updateVisualSurfaces(adapter: adapter)
        case .acting(_, let actions, let adapter):
            delegate.computerUseSetMode(.actingApp)
            let detail = actions.map(\.previewLine).joined(separator: "\n")
            updateStatus(stage: .acting, turn: nil, detail: detail, adapter: adapter)
            delegate.computerUseSetTranscript(detail, animated: true)
            updateVisualSurfaces(adapter: adapter)
        case .stabilizing(let turn, let adapter):
            delegate.computerUseSetMode(.controllingApp)
            let detail = "Waiting for the page to settle"
            updateStatus(stage: .stabilizing, turn: turn, detail: detail, adapter: adapter)
            delegate.computerUseSetTranscript(detail, animated: false)
            updateVisualSurfaces(adapter: adapter)
        case .awaitingApproval(let turn, let preview, let adapter):
            updateStatus(stage: .awaitingApproval, turn: turn, detail: preview, adapter: adapter)
            delegate.computerUseSetTranscript(preview, animated: true)
            delegate.computerUseSetMode(.awaitingApproval)
            updateVisualSurfaces(adapter: adapter)
        }
    }

    private func updateStatus(
        stage: ComputerUseStatus.Stage,
        turn: Int?,
        detail: String,
        adapter: ComputerUseAdapterIndicator?
    ) {
        guard let delegate else { return }
        let current = delegate.computerUseStatus
        delegate.computerUseStatus = ComputerUseStatus(
            stage: stage,
            turn: turn ?? current?.turn ?? 0,
            maxTurns: current?.maxTurns ?? ComputerUseLoopConfiguration.default.maxTurns,
            detail: detail,
            appName: delegate.computerUseAppContext?.name ?? current?.appName ?? "Active app",
            goalSummary: current?.goalSummary ?? "",
            isFullAccess: delegate.llmSettings.computerUseFullAccess,
            adapter: adapter
        )
    }

    @discardableResult
    private func handleLoopResult(
        _ result: ComputerUseLoopResult,
        loop: ComputerUseAgentLoop
    ) -> Bool {
        guard let delegate else { return false }
        switch result.outcome {
        case .done:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "done")
            if result.turnCount > 0 {
                MetricsStore.shared.record(MetricKey.computerUseTurns, value: Double(result.turnCount))
                if activeComputerUseRoutineReplay {
                    MetricsStore.shared.record(MetricKey.computerUseRoutineTurns, value: Double(result.turnCount))
                }
            }
            finishBrowserSession()
            let presentation = result.resultPresentation ?? ResultPresentation.fromAgentDecision(
                preferredKind: .none,
                title: "",
                summary: result.summary,
                items: [],
                displaySpec: nil,
                goal: "",
                appName: delegate.computerUseAppContext?.name
            )
            delegate.computerUseSetTranscript(presentation.summary, animated: true)
            delegate.resultPresentation = presentation
            delegate.resultCopied = false
            pendingRoutineDraft = ComputerUseRoutineDraft(
                suggestedName: ComputerUseRoutineMatcher.suggestedName(
                    from: delegate.computerUseStatus?.goalSummary.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                        ?? presentation.displayTitle
                ),
                goal: activeComputerUseInstruction ?? presentation.displayTitle,
                appName: delegate.computerUseAppContext?.name,
                bundleIdentifier: delegate.computerUseAppContext?.bundleIdentifier,
                planTrace: result.routineTrace,
                successfulTurnCount: result.turnCount == 0 ? nil : result.turnCount
            )
            delegate.computerUseSetMode(.resultCard)
            delegate.computerUseShowBubble()
            delegate.computerUseStatus = nil
            activeComputerUseInstruction = nil
            activeComputerUseRoutineReplay = false
            return false
        case .approvalRequired:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "approval_required")
            guard let approval = result.approval else {
                finishBrowserSession()
                delegate.computerUseFail("Approval was required, but no action was available.")
                return false
            }

            pendingComputerUseApproval = PendingComputerUseApproval(loop: loop, approval: approval)
            delegate.approvalRequest = ApprovalRequest(
                title: "Approve Action",
                message: "WhisperBubble wants to continue controlling \(delegate.computerUseAppContext?.name ?? "the active app").",
                preview: approval.preview,
                risk: approval.risk,
                confirmTitle: "Approve",
                cancelTitle: "Cancel"
            )
            delegate.computerUseSetMode(.awaitingApproval)
            updateVisualSurfaces(adapter: delegate.computerUseStatus?.adapter)
            delegate.computerUseResetRealtimeStreaming()
            return false
        case .browserHostApprovalRequired:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "browser_host_approval_required")
            guard let approval = result.browserHostApproval else {
                finishBrowserSession()
                delegate.computerUseFail("Website approval was required, but no host was available.")
                return false
            }

            pendingBrowserHostApproval = PendingBrowserHostApproval(loop: loop, approval: approval)
            delegate.approvalRequest = ApprovalRequest(
                title: "Approve Website Access",
                message: "WhisperBubble wants to read and control page elements in Chrome for \(approval.host).",
                preview: approval.preview,
                risk: .medium,
                confirmTitle: "Allow",
                cancelTitle: "Block"
            )
            delegate.computerUseSetMode(.awaitingApproval)
            updateVisualSurfaces(adapter: .chromeExtension)
            delegate.computerUseResetRealtimeStreaming()
            return false
        case .askUser:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "ask_user")
            finishBrowserSession()
            delegate.computerUseStatus = nil
            block(result.question ?? result.summary)
            return false
        case .failed:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "failed")
            finishBrowserSession()
            delegate.computerUseStatus = nil
            delegate.computerUseFail(result.failureReason ?? result.summary)
            return false
        case .blocked, .maxTurnsReached:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "blocked")
            finishBrowserSession()
            delegate.computerUseStatus = nil
            block(result.failureReason ?? result.summary)
            return false
        case .cancelled:
            MetricsStore.shared.increment(MetricKey.computerUseOutcomePrefix + "cancelled")
            finishBrowserSession()
            delegate.computerUseStatus = nil
            delegate.computerUseSetMode(.cancelled)
            delegate.computerUseScheduleClose(after: 0.8)
            return false
        }
    }

    private func block(_ message: String) {
        guard let delegate else { return }
        finishBrowserSession()
        delegate.computerUseStopAudio()
        delegate.computerUseResetRealtimeStreaming()
        pendingComputerUseApproval = nil
        pendingBrowserHostApproval = nil
        delegate.approvalRequest = nil
        delegate.computerUseStatus = nil
        delegate.computerUseSetTranscript(message, animated: true)
        delegate.computerUseSetMode(.blocked(message))
        delegate.computerUseShowBubble()
        delegate.computerUseScheduleClose(after: 3.2)
    }

    private func finishBrowserSession() {
        delegate?.computerUseActionVisualizer?.hideComputerUseVisualization()
        computerUseBackend.endComputerUseSession()
        delegate?.computerUseEndUserInitiatedActivity()
    }

    private func updateVisualSurfaces(adapter: ComputerUseAdapterIndicator?) {
        guard let delegate else { return }
        if ComputerUseVisualSurfaceRouting.shouldShowNativeStatusPanel(
            adapter: adapter,
            appContext: delegate.computerUseAppContext
        ) {
            delegate.computerUseShowBubble()
        }

        if !ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
            adapter: adapter,
            appContext: delegate.computerUseAppContext
        ) {
            delegate.computerUseActionVisualizer?.hideComputerUseVisualization()
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
