import Foundation

@MainActor
final class ComputerUseBrowserAwareBackend: ComputerUseObserving, ComputerUseActionExecuting {
    private let accessibilityBackend: any ComputerUseObserving & ComputerUseActionExecuting
    private let browserBackend: any BrowserSemanticObserving & BrowserActionExecuting

    init(
        accessibilityBackend: any ComputerUseObserving & ComputerUseActionExecuting,
        browserBackend: any BrowserSemanticObserving & BrowserActionExecuting
    ) {
        self.accessibilityBackend = accessibilityBackend
        self.browserBackend = browserBackend
    }

    func captureComputerUseObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseObservation {
        let accessibilityObservation = await accessibilityBackend.captureComputerUseObservation(
            idRegistry: idRegistry,
            previousActionResult: previousActionResult
        )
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
        guard let webObservation = observation.webSemantics,
              webObservation.status == .connected,
              !webObservation.nodes.isEmpty
        else {
            return await accessibilityBackend.executeComputerUseActions(actions, observation: observation)
        }

        let webTargetIDs = Set(webObservation.nodes.map(\.id))
        var results: [ComputerUseActionExecutionResult] = []

        for group in grouped(actions, webTargetIDs: webTargetIDs) {
            if group.usesBrowser {
                let browserBatch = await browserBackend.executeBrowserSemanticActions(
                    group.actions,
                    observation: webObservation
                )
                if let failedIndex = browserBatch.results.firstIndex(where: { !$0.succeeded }) {
                    results.append(contentsOf: browserBatch.results.prefix(failedIndex))
                    let remainingActions = Array(group.actions.dropFirst(failedIndex))
                    let fallbackBatch = await accessibilityBackend.executeComputerUseActions(
                        remainingActions.map { accessibilityFallbackAction($0, webObservation: webObservation) },
                        observation: observation
                    )
                    results.append(contentsOf: mergedFallbackResults(
                        originalActions: remainingActions,
                        browserFailure: browserBatch.results[failedIndex],
                        fallbackBatch: fallbackBatch
                    ))
                } else {
                    results.append(contentsOf: browserBatch.results)
                }
            } else {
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

    private func grouped(
        _ actions: [ComputerUseAgentAction],
        webTargetIDs: Set<Int>
    ) -> [(usesBrowser: Bool, actions: [ComputerUseAgentAction])] {
        var groups: [(Bool, [ComputerUseAgentAction])] = []
        for action in actions {
            let usesBrowser = shouldUseBrowser(action, webTargetIDs: webTargetIDs)
            if let last = groups.last,
               last.0 == usesBrowser {
                groups[groups.count - 1].1.append(action)
            } else {
                groups.append((usesBrowser, [action]))
            }
        }
        return groups.map { (usesBrowser: $0.0, actions: $0.1) }
    }

    private func shouldUseBrowser(
        _ action: ComputerUseAgentAction,
        webTargetIDs: Set<Int>
    ) -> Bool {
        if action.elementID > 0 {
            return webTargetIDs.contains(action.elementID)
        }
        switch action.normalizedAction {
        case "wait", "observe", "screenshot":
            return true
        default:
            return false
        }
    }

    private func accessibilityFallbackAction(
        _ action: ComputerUseAgentAction,
        webObservation: ComputerUseWebSemanticObservation
    ) -> ComputerUseAgentAction {
        guard let node = webObservation.nodes.first(where: { $0.id == action.elementID }) else {
            return action
        }

        var fallback = action
        fallback.elementID = 0
        if cleaned(fallback.label) == nil {
            fallback.label = cleaned(node.accessibleName)
                ?? cleaned(node.label)
                ?? cleaned(node.placeholder)
                ?? cleaned(node.textPreview)
                ?? node.role
        }
        return fallback
    }

    private func mergedFallbackResults(
        originalActions: [ComputerUseAgentAction],
        browserFailure: ComputerUseActionExecutionResult,
        fallbackBatch: ComputerUseActionExecutionBatch
    ) -> [ComputerUseActionExecutionResult] {
        originalActions.enumerated().map { index, originalAction in
            guard index < fallbackBatch.results.count else {
                return ComputerUseActionExecutionResult(
                    action: originalAction,
                    succeeded: false,
                    message: "Chrome DOM failed: \(browserFailure.message); AX fallback did not return a result."
                )
            }
            let fallbackResult = fallbackBatch.results[index]
            return ComputerUseActionExecutionResult(
                action: originalAction,
                succeeded: fallbackResult.succeeded,
                message: fallbackResult.succeeded
                    ? "Chrome DOM failed: \(browserFailure.message); AX fallback OK."
                    : "Chrome DOM failed: \(browserFailure.message); AX fallback failed: \(fallbackResult.message)"
            )
        }
    }

    private func isChrome(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == "com.google.Chrome"
            || bundleIdentifier == "com.google.Chrome.canary"
            || bundleIdentifier.contains("Chromium")
    }

    private func cleaned(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
