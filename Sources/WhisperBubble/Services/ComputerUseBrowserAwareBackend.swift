import Foundation

@MainActor
protocol ComputerUseApplicationActivating: AnyObject {
    func activateApplication(processIdentifier: pid_t)
    func activateApplication(bundleIdentifier: String)
}

extension AccessibilityBridge: ComputerUseApplicationActivating {}

@MainActor
final class ComputerUseBrowserAwareBackend: ComputerUseObserving, ComputerUseActionExecuting {
    private let accessibilityBackend: any ComputerUseObserving & ComputerUseActionExecuting
    private let browserBackend: any BrowserSemanticObserving & BrowserActionExecuting
    private let nativeActionVisualizerProvider: () -> (any ComputerUseActionVisualizing)?
    private var targetAppContext: AppContext?

    init(
        accessibilityBackend: any ComputerUseObserving & ComputerUseActionExecuting,
        browserBackend: any BrowserSemanticObserving & BrowserActionExecuting,
        nativeActionVisualizerProvider: @escaping () -> (any ComputerUseActionVisualizing)? = { nil }
    ) {
        self.accessibilityBackend = accessibilityBackend
        self.browserBackend = browserBackend
        self.nativeActionVisualizerProvider = nativeActionVisualizerProvider
    }

    func beginComputerUseSession(appContext: AppContext?) async {
        targetAppContext = appContext
        guard isChrome(appContext?.bundleIdentifier),
              let sessionManager = browserBackend as? BrowserAutomationSessionManaging
        else { return }

        nativeActionVisualizerProvider()?.hideComputerUseVisualization()
        _ = await sessionManager.beginBrowserAutomationSession()
    }

    func endComputerUseSession() {
        (browserBackend as? BrowserAutomationSessionManaging)?.endBrowserAutomationSession()
        targetAppContext = nil
    }

    func captureComputerUseObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseObservation {
        let sessionManager = browserBackend as? BrowserAutomationSessionManaging
        if let sessionManager,
           sessionManager.browserAutomationSessionTab != nil {
            await sessionManager.prepareBrowserAutomationSessionForObservation()
        } else {
            await restoreTargetApplicationIfNeeded()
        }

        let accessibilityObservation = await accessibilityBackend.captureComputerUseObservation(
            idRegistry: idRegistry,
            previousActionResult: previousActionResult
        )

        if let sessionManager,
           sessionManager.browserAutomationSessionTab != nil,
           let webObservation = await browserBackend.captureBrowserSemanticObservation(
            idRegistry: idRegistry,
            previousActionResult: previousActionResult
           ) {
            return browserOnlyObservation(from: webObservation, capturedAt: accessibilityObservation.capturedAt)
        }

        if isChrome(accessibilityObservation.bundleIdentifier),
           let sessionManager,
           sessionManager.browserAutomationSessionTab == nil {
            nativeActionVisualizerProvider()?.hideComputerUseVisualization()
            _ = await sessionManager.beginBrowserAutomationSession()
        }
        guard isChrome(accessibilityObservation.bundleIdentifier),
              let webObservation = await browserBackend.captureBrowserSemanticObservation(
                idRegistry: idRegistry,
                previousActionResult: previousActionResult
              )
        else {
            return accessibilityObservation
        }

        return accessibilityObservation.with(webSemantics: webObservation)
    }

    func executeComputerUseActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) async -> ComputerUseActionExecutionBatch {
        let actions = ComputerUseBrowserNavigationRewriter.rewrite(actions, observation: observation)
        guard let webObservation = observation.webSemantics,
              webObservation.status == .connected,
              (!webObservation.nodes.isEmpty || actions.contains(where: Self.canRunWithoutDOMTarget))
        else {
            if isChrome(observation.bundleIdentifier) {
                return ComputerUseActionExecutionBatch(results: actions.map {
                    ComputerUseActionExecutionResult(
                        action: $0,
                        succeeded: false,
                        message: "Chrome DOM adapter is unavailable; AX fallback blocked for Chrome adapter workflow."
                    )
                })
            }
            await restoreTargetApplicationIfNeeded()
            await nativeActionVisualizerProvider()?.visualizeComputerUseActions(
                actions,
                observation: observation
            )
            return await accessibilityBackend.executeComputerUseActions(actions, observation: observation)
        }

        let webTargetIDs = Set(webObservation.nodes.map(\.id))
        var results: [ComputerUseActionExecutionResult] = []

        for group in grouped(actions, webTargetIDs: webTargetIDs) {
            if group.usesBrowser {
                results.append(contentsOf: await executeBrowserActionGroup(
                    group.actions,
                    observation: observation,
                    webObservation: webObservation
                ))
            } else {
                if isChrome(observation.bundleIdentifier), observation.webSemantics != nil {
                    results.append(contentsOf: group.actions.map {
                        ComputerUseActionExecutionResult(
                            action: $0,
                            succeeded: false,
                            message: "AX action blocked for Chrome adapter workflow."
                        )
                    })
                    break
                }
                await restoreTargetApplicationIfNeeded()
                await nativeActionVisualizerProvider()?.visualizeComputerUseActions(
                    group.actions,
                    observation: observation
                )
                let batch = await accessibilityBackend.executeComputerUseActions(
                    group.actions,
                    observation: observation
                )
                results.append(contentsOf: batch.results)
            }
            if results.contains(where: { !$0.succeeded }) {
                break
            }
        }

        return ComputerUseActionExecutionBatch(results: results)
    }

    private func restoreTargetApplicationIfNeeded() async {
        guard let targetAppContext,
              !isChrome(targetAppContext.bundleIdentifier),
              !isWhisperBubble(targetAppContext.bundleIdentifier),
              let activator = accessibilityBackend as? ComputerUseApplicationActivating
        else {
            return
        }

        if let processIdentifier = targetAppContext.processIdentifier {
            activator.activateApplication(processIdentifier: processIdentifier)
            try? await Task.sleep(nanoseconds: 180_000_000)
            return
        }

        if let bundleIdentifier = targetAppContext.bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleIdentifier.isEmpty {
            activator.activateApplication(bundleIdentifier: bundleIdentifier)
            try? await Task.sleep(nanoseconds: 180_000_000)
        }
    }

    private func grouped(
        _ actions: [ComputerUseAgentAction],
        webTargetIDs: Set<Int>
    ) -> [(usesBrowser: Bool, actions: [ComputerUseAgentAction])] {
        var groups: [(Bool, [ComputerUseAgentAction])] = []
        for action in actions {
            let usesBrowser = ComputerUseBrowserActionRouter.usesBrowser(
                action,
                webTargetIDs: webTargetIDs
            )
            if let last = groups.last,
               last.0 == usesBrowser {
                groups[groups.count - 1].1.append(action)
            } else {
                groups.append((usesBrowser, [action]))
            }
        }
        return groups.map { (usesBrowser: $0.0, actions: $0.1) }
    }

    private func executeBrowserActionGroup(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation,
        webObservation: ComputerUseWebSemanticObservation
    ) async -> [ComputerUseActionExecutionResult] {
        var pendingActions = actions
        var results: [ComputerUseActionExecutionResult] = []

        while !pendingActions.isEmpty {
            let browserBatch = await browserBackend.executeBrowserSemanticActions(
                pendingActions,
                observation: webObservation
            )

            guard let failedIndex = browserBatch.results.firstIndex(where: { !$0.succeeded }) else {
                results.append(contentsOf: browserBatch.results)
                let completedCount = browserBatch.results.count
                if completedCount >= pendingActions.count {
                    return results
                }
                if completedCount == 0 {
                    results.append(contentsOf: blockedFallbackResults(
                        originalActions: pendingActions,
                        browserFailure: ComputerUseActionExecutionResult(
                            action: pendingActions[0],
                            succeeded: false,
                            message: "Chrome DOM returned no action result"
                        )
                    ))
                    return results
                }
                pendingActions = Array(pendingActions.dropFirst(completedCount))
                continue
            }

            results.append(contentsOf: browserBatch.results.prefix(failedIndex))
            let failedAction = pendingActions[failedIndex]
            let browserFailure = browserBatch.results[failedIndex]
            if Self.shouldUseNativeTextInsertionFallback(
                for: failedAction,
                browserFailure: browserFailure
            ) {
                let fallbackBatch = await accessibilityBackend.executeComputerUseActions(
                    [Self.nativeTextInsertionFallbackAction(for: failedAction)],
                    observation: observation
                )
                results.append(contentsOf: fallbackBatch.results)
                if !fallbackBatch.results.isEmpty,
                   fallbackBatch.results.allSatisfy(\.succeeded) {
                    pendingActions = Array(pendingActions.dropFirst(failedIndex + 1))
                    continue
                }
            }

            results.append(contentsOf: blockedFallbackResults(
                originalActions: Array(pendingActions.dropFirst(failedIndex)),
                browserFailure: browserFailure
            ))
            return results
        }

        return results
    }

    private static func canRunWithoutDOMTarget(_ action: ComputerUseAgentAction) -> Bool {
        switch action.normalizedAction {
        case "navigate", "press_key", "scroll", "wait", "observe", "screenshot":
            return true
        default:
            return false
        }
    }

    private static func shouldUseNativeTextInsertionFallback(
        for action: ComputerUseAgentAction,
        browserFailure: ComputerUseActionExecutionResult
    ) -> Bool {
        guard ["type", "set_value"].contains(action.normalizedAction),
              !action.primaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return false
        }

        let message = browserFailure.message.lowercased()
        return message.contains("text insertion")
            || message.contains("inserttext")
            || message.contains("editable target")
    }

    private static func nativeTextInsertionFallbackAction(
        for action: ComputerUseAgentAction
    ) -> ComputerUseAgentAction {
        ComputerUseAgentAction(
            action: "type",
            elementID: 0,
            label: action.label,
            text: action.primaryText,
            seconds: action.seconds
        )
    }

    private func blockedFallbackResults(
        originalActions: [ComputerUseAgentAction],
        browserFailure: ComputerUseActionExecutionResult
    ) -> [ComputerUseActionExecutionResult] {
        originalActions.map { originalAction in
            ComputerUseActionExecutionResult(
                action: originalAction,
                succeeded: false,
                message: "Chrome DOM failed: \(browserFailure.message); AX fallback blocked for Chrome adapter workflow."
            )
        }
    }

    private func browserOnlyObservation(
        from webObservation: ComputerUseWebSemanticObservation,
        capturedAt: Date
    ) -> ComputerUseObservation {
        ComputerUseObservation(
            turnIndex: 0,
            capturedAt: capturedAt,
            appName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            windowTitle: webObservation.page.title,
            focusedElementID: webObservation.activeElementID,
            controls: [],
            nodes: [],
            visibleText: webObservation.visibleText,
            webSemantics: webObservation,
            screenshot: nil,
            diff: .empty
        )
    }

    private func isChrome(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == "com.google.Chrome"
            || bundleIdentifier == "com.google.Chrome.canary"
            || bundleIdentifier.contains("Chromium")
    }

    private func isWhisperBubble(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        if bundleIdentifier == "com.mukul.WhisperBubble" {
            return true
        }
        return Bundle.main.bundleIdentifier.map { $0 == bundleIdentifier } ?? false
    }
}
