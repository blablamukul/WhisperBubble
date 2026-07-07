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
            return browserOnlyObservation(
                from: webObservation,
                capturedAt: accessibilityObservation.capturedAt,
                screenshot: accessibilityObservation.screenshot
            )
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

    func waitForComputerUseUIToSettle(maxWait: TimeInterval) async {
        if let sessionManager = browserBackend as? BrowserAutomationSessionManaging,
           sessionManager.browserAutomationSessionTab != nil,
           let bridge = browserBackend as? ComputerUseBrowserBridge {
            await bridge.waitForBrowserPageToSettle(maxWait: maxWait)
            return
        }
        await accessibilityBackend.waitForComputerUseUIToSettle(maxWait: maxWait)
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
        // Hardened autocomplete/identity pickers (FluentUI-style) show
        // suggestions on synthetic input but ignore synthetic commit events.
        // While a suggestion listbox is open, key presses go through real CG
        // key events so the commit is trusted input.
        let suggestionListboxOpen = webObservation.nodes.contains {
            $0.role.lowercased() == "listbox"
        }
        var results: [ComputerUseActionExecutionResult] = []

        for group in grouped(
            actions,
            webTargetIDs: webTargetIDs,
            routeKeyPressesNatively: suggestionListboxOpen
        ) {
            if group.usesBrowser {
                results.append(contentsOf: await executeBrowserActionGroup(
                    group.actions,
                    observation: observation,
                    webObservation: webObservation
                ))
            } else {
                if isChrome(observation.bundleIdentifier), observation.webSemantics != nil,
                   !group.actions.allSatisfy(Self.isScreenGrounded) {
                    // Stale AX-tree ids stay blocked in Chrome adapter
                    // workflows, but screenshot-grounded coordinate actions
                    // (native computer-use tool models act this way) execute
                    // through real mouse/keyboard events: the screenshot is a
                    // full-screen capture, so its coordinates are valid.
                    //
                    // An element id unknown to the whole observation is a
                    // stale DOM id from an earlier turn (the page re-rendered
                    // and the registry issued fresh ids); report it in the
                    // stale-target vocabulary so the loop re-observes instead
                    // of failing the run.
                    results.append(contentsOf: group.actions.map { action in
                        ComputerUseActionExecutionResult(
                            action: action,
                            succeeded: false,
                            message: Self.isStaleElementTarget(action, observation: observation)
                                ? "Chrome DOM target not found for element \(action.elementID); AX fallback blocked for Chrome adapter workflow."
                                : "AX action blocked for Chrome adapter workflow."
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
        webTargetIDs: Set<Int>,
        routeKeyPressesNatively: Bool = false
    ) -> [(usesBrowser: Bool, actions: [ComputerUseAgentAction])] {
        var groups: [(Bool, [ComputerUseAgentAction])] = []
        for action in actions {
            let usesBrowser = !(routeKeyPressesNatively && action.normalizedAction == "press_key")
                && ComputerUseBrowserActionRouter.usesBrowser(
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

    /// True when the action targets an element id that no part of the current
    /// observation knows about — a stale id from a previous turn.
    private static func isStaleElementTarget(
        _ action: ComputerUseAgentAction,
        observation: ComputerUseObservation
    ) -> Bool {
        guard action.elementID > 0 else { return false }
        if observation.controls.contains(where: { $0.id == action.elementID }) {
            return false
        }
        if observation.nodes.contains(where: { $0.id == action.elementID }) {
            return false
        }
        if observation.webSemantics?.nodes.contains(where: { $0.id == action.elementID }) == true {
            return false
        }
        return true
    }

    /// Actions grounded in the screenshot rather than the AX tree: coordinate
    /// clicks/drags, and typing into the currently focused field. These stay
    /// executable in Chrome adapter workflows because they cannot reference a
    /// stale Chrome AX id.
    private static func isScreenGrounded(_ action: ComputerUseAgentAction) -> Bool {
        // Real key events go to the OS-focused element regardless of the
        // action's element id, so key presses are always screen-groundable.
        if action.normalizedAction == "press_key" {
            return true
        }
        guard action.elementID == 0 else { return false }
        switch action.normalizedAction {
        case "click", "double_click":
            return action.hasCoordinates
        case "drag":
            return action.path.count >= 2 || action.hasCoordinates
        case "type", "set_value":
            return !action.primaryText.isEmpty
        default:
            return false
        }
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
        capturedAt: Date,
        screenshot: ComputerUseScreenshot?
    ) -> ComputerUseObservation {
        // The AX screenshot rides along even though controls come from the
        // DOM: native computer-use tool adapters require an image every turn.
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
            screenshot: screenshot,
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
