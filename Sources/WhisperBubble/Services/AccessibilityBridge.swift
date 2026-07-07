import AppKit
@preconcurrency import ApplicationServices
import Carbon
import OSLog

private let accessibilityLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "Accessibility"
)

enum TextInsertionStrategy: Equatable {
    case accessibilityValue
    case pasteboard
}

struct TextInsertionResult: Equatable {
    enum Status: Equatable {
        case inserted(verified: Bool)
        case copiedInstead
        case failed
    }

    let status: Status
    let strategy: TextInsertionStrategy?
    let message: String

    var inserted: Bool {
        if case .inserted = status {
            return true
        }
        return false
    }

    var copiedInstead: Bool {
        status == .copiedInstead
    }

    static func inserted(strategy: TextInsertionStrategy, verified: Bool) -> TextInsertionResult {
        TextInsertionResult(status: .inserted(verified: verified), strategy: strategy, message: "Inserted")
    }

    static func copiedInstead(_ message: String) -> TextInsertionResult {
        TextInsertionResult(status: .copiedInstead, strategy: nil, message: message)
    }

    static func failed(_ message: String, strategy: TextInsertionStrategy? = nil) -> TextInsertionResult {
        TextInsertionResult(status: .failed, strategy: strategy, message: message)
    }
}

enum TextInsertionPlanner {
    static func strategies(
        canUseAccessibilityValue: Bool,
        secureEventInputEnabled: Bool
    ) -> [TextInsertionStrategy] {
        if canUseAccessibilityValue {
            return secureEventInputEnabled ? [.accessibilityValue] : [.accessibilityValue, .pasteboard]
        }
        return secureEventInputEnabled ? [] : [.pasteboard]
    }
}

@MainActor
final class AccessibilityBridge: ComputerUseObserving, ComputerUseActionExecuting {
    private let formSnapshotMaxDepth = 22
    private let formSnapshotMaxVisited = 5_000
    private let formSnapshotTextLimit = 240
    private let computerUseSnapshotMaxDepth = 24
    private let computerUseSnapshotMaxVisited = 7_000
    private let computerUseSnapshotTextLimit = 300
    private var computerUseTargetsByID: [Int: AccessibleComputerUseCandidate] = [:]

    var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    func promptForAccessibilityIfNeeded() {
        guard !isTrusted else { return }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func focusedElementFrame() -> CGRect? {
        guard let element = focusedElement() else { return nil }
        return frame(of: element)
    }

    func formFieldCandidates(limit: Int = 64) -> [AccessibleFormFieldCandidate] {
        guard let app = NSWorkspace.shared.frontmostApplication else { return [] }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        let root = focusedWindow(in: appElement) ?? appElement
        var fields: [AccessibleFormFieldCandidate] = []
        var textCandidates: [AccessibleTextCandidate] = []
        var visited = 0
        var visitedElements = Set<UInt>()
        var maxDepthSeen = 0
        var hitLimit = false

        collectFormSnapshot(
            from: root,
            depth: 0,
            isInWebArea: false,
            isInToolbar: false,
            visited: &visited,
            visitedElements: &visitedElements,
            maxDepthSeen: &maxDepthSeen,
            hitLimit: &hitLimit,
            fields: &fields,
            textCandidates: &textCandidates,
            fieldLimit: limit,
            textLimit: formSnapshotTextLimit
        )

        let scopedFields = scopedFormFields(fields)
        accessibilityLogger.notice(
            "Form AX snapshot fields=\(scopedFields.count, privacy: .public) rawFields=\(fields.count, privacy: .public) labels=\(textCandidates.count, privacy: .public) visited=\(visited, privacy: .public) maxDepth=\(maxDepthSeen, privacy: .public) hitLimit=\(hitLimit, privacy: .public)"
        )

        return scopedFields.map { candidate in
            AccessibleFormFieldCandidate(
                id: candidate.id,
                label: candidate.label,
                role: candidate.role,
                valuePreview: candidate.valuePreview,
                frame: candidate.frame,
                associatedLabels: associatedLabels(for: candidate, in: textCandidates),
                isSettable: candidate.isSettable,
                isInWebArea: candidate.isInWebArea,
                isInToolbar: candidate.isInToolbar,
                element: candidate.element
            )
        }
    }

    func applyMappedFormAssignments(
        _ assignments: [FormFillAssignment],
        candidates: [AccessibleFormFieldCandidate]
    ) -> Bool {
        let mappedAssignments = assignments.filter { $0.fieldID > 0 }
        guard !mappedAssignments.isEmpty,
              mappedAssignments.count == assignments.count
        else {
            return false
        }

        let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        guard mappedAssignments.allSatisfy({ assignment in
            guard let candidate = byID[assignment.fieldID] else { return false }
            return canSetFormValueDirectly(candidate)
        }) else {
            return false
        }

        for assignment in mappedAssignments {
            guard let candidate = byID[assignment.fieldID],
                  setTextValue(assignment.value, on: candidate.element)
            else {
                return false
            }
        }

        return true
    }

    func applyMappedFormAssignmentsWithActions(
        _ assignments: [FormFillAssignment],
        candidates: [AccessibleFormFieldCandidate]
    ) async -> Bool {
        let mappedAssignments = assignments.filter { $0.fieldID > 0 }
        guard !mappedAssignments.isEmpty,
              mappedAssignments.count == assignments.count
        else {
            return false
        }

        let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        for assignment in mappedAssignments {
            guard let candidate = byID[assignment.fieldID] else { return false }

            if canSetFormValueDirectly(candidate),
               setTextValue(assignment.value, on: candidate.element) {
                continue
            }

            let actionCandidate = computerUseCandidate(from: candidate)
            let didApply: Bool
            if candidate.role == "AXPopUpButton" || candidate.role == kAXComboBoxRole as String {
                didApply = await select(assignment.value, in: actionCandidate)
            } else if candidate.role == kAXCheckBoxRole as String {
                didApply = applyCheckboxValue(assignment.value, to: actionCandidate)
            } else if candidate.role == kAXRadioButtonRole as String {
                didApply = pressOrClick(actionCandidate)
            } else {
                didApply = await type(assignment.value, into: actionCandidate)
            }

            guard didApply else { return false }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }

        return true
    }

    func computerUseCandidates(
        limit: Int = 96,
        includeApplicationRoot: Bool = false
    ) -> [AccessibleComputerUseCandidate] {
        guard let app = NSWorkspace.shared.frontmostApplication else { return [] }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        let root = includeApplicationRoot
            ? appElement
            : (focusedWindow(in: appElement) ?? appElement)
        var controls: [AccessibleComputerUseCandidate] = []
        var textCandidates: [AccessibleTextCandidate] = []
        var visited = 0
        var visitedElements = Set<UInt>()
        var maxDepthSeen = 0
        var hitLimit = false

        collectComputerUseSnapshot(
            from: root,
            depth: 0,
            isInWebArea: false,
            isInToolbar: false,
            visited: &visited,
            visitedElements: &visitedElements,
            maxDepthSeen: &maxDepthSeen,
            hitLimit: &hitLimit,
            controls: &controls,
            textCandidates: &textCandidates,
            controlLimit: limit,
            textLimit: computerUseSnapshotTextLimit
        )

        let scopedControls = scopedComputerUseControls(controls)
        accessibilityLogger.notice(
            "Computer AX snapshot controls=\(scopedControls.count, privacy: .public) rawControls=\(controls.count, privacy: .public) labels=\(textCandidates.count, privacy: .public) visited=\(visited, privacy: .public) maxDepth=\(maxDepthSeen, privacy: .public) hitLimit=\(hitLimit, privacy: .public)"
        )

        return scopedControls.map { candidate in
            AccessibleComputerUseCandidate(
                id: candidate.id,
                label: candidate.label,
                role: candidate.role,
                valuePreview: candidate.valuePreview,
                frame: candidate.frame,
                eventFrame: candidate.eventFrame,
                associatedLabels: associatedLabels(for: candidate, in: textCandidates),
                isSettable: candidate.isSettable,
                actionNames: candidate.actionNames,
                isInWebArea: candidate.isInWebArea,
                isInToolbar: candidate.isInToolbar,
                element: candidate.element
            )
        }
    }

    func captureComputerUseObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseObservation {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            computerUseTargetsByID = [:]
            return ComputerUseObservation(
                turnIndex: 0,
                capturedAt: Date(),
                appName: nil,
                bundleIdentifier: nil,
                windowTitle: nil,
                focusedElementID: nil,
                controls: [],
                nodes: [],
                visibleText: [],
                screenshot: captureComputerUseScreenshot(),
                diff: .empty
            )
        }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        let root = focusedWindow(in: appElement) ?? appElement
        var controls: [AccessibleComputerUseCandidate] = []
        var textCandidates: [AccessibleTextCandidate] = []
        var nodes: [ComputerUseAccessibilityNode] = []
        var visited = 0
        var visitedElements = Set<UInt>()
        var maxDepthSeen = 0
        var hitLimit = false

        collectComputerUseObservationSnapshot(
            from: root,
            depth: 0,
            parentID: nil,
            path: "0",
            isInWebArea: false,
            isInToolbar: false,
            idRegistry: idRegistry,
            visited: &visited,
            visitedElements: &visitedElements,
            maxDepthSeen: &maxDepthSeen,
            hitLimit: &hitLimit,
            controls: &controls,
            textCandidates: &textCandidates,
            nodes: &nodes,
            controlLimit: 160,
            textLimit: computerUseSnapshotTextLimit
        )

        let executableControls = controls.filter(\.hasUsableFrame)
        computerUseTargetsByID = Dictionary(uniqueKeysWithValues: executableControls.map { ($0.id, $0) })
        let descriptors = executableControls.map(\.descriptor)
        let focusedElementID = nodes.first(where: \.isFocused)?.id
        let visibleText = compactVisibleText(nodes: nodes, textCandidates: textCandidates)
        let markCandidates = executableControls.map {
            ComputerUseScreenshotAnnotator.Candidate(id: $0.id, eventFrame: $0.eventFrame)
        }

        accessibilityLogger.notice(
            "Computer-use observation controls=\(executableControls.count, privacy: .public) nodes=\(nodes.count, privacy: .public) labels=\(textCandidates.count, privacy: .public) visited=\(visited, privacy: .public) maxDepth=\(maxDepthSeen, privacy: .public) hitLimit=\(hitLimit, privacy: .public)"
        )

        return ComputerUseObservation(
            turnIndex: 0,
            capturedAt: Date(),
            appName: app.localizedName,
            bundleIdentifier: app.bundleIdentifier,
            windowTitle: stringAttribute(kAXTitleAttribute, of: root),
            focusedElementID: focusedElementID,
            controls: descriptors,
            nodes: nodes,
            visibleText: visibleText,
            screenshot: captureComputerUseScreenshot(marking: markCandidates),
            diff: .empty
        )
    }

    /// Event-driven-ish settle detection: polls a cheap AX fingerprint until
    /// two consecutive samples match, replacing fixed sleeps at re-observation
    /// boundaries. Animations, layout, and focus churn keep the fingerprint
    /// changing; a stable sample means the UI is worth observing.
    func waitForComputerUseUIToSettle(maxWait: TimeInterval) async {
        // Give the previous action's effect a beat to start.
        try? await Task.sleep(nanoseconds: 120_000_000)
        let deadline = Date().addingTimeInterval(max(0.1, maxWait))
        var previous = computerUseSettleFingerprint()
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 90_000_000)
            let current = computerUseSettleFingerprint()
            if current == previous {
                return
            }
            previous = current
        }
    }

    private func computerUseSettleFingerprint() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "no-app" }
        var parts = ["\(app.processIdentifier)"]
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        if let window = focusedWindow(in: appElement) {
            parts.append(stringAttribute(kAXTitleAttribute, of: window) ?? "")
        }
        if let element = focusedElement() {
            parts.append(stringAttribute(kAXRoleAttribute, of: element) ?? "")
            parts.append(stringAttribute(kAXValueAttribute, of: element) ?? "")
            if let frame = eventFrame(of: element) {
                parts.append("\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))")
            }
        }
        return parts.joined(separator: "|")
    }

    func executeComputerUseActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) async -> ComputerUseActionExecutionBatch {
        guard !actions.isEmpty else {
            return ComputerUseActionExecutionBatch(results: [])
        }

        let candidates = Array(computerUseTargetsByID.values)
        var results: [ComputerUseActionExecutionResult] = []
        for action in actions {
            let didPerform = await performComputerUseAgentAction(action, candidates: candidates)
            results.append(
                ComputerUseActionExecutionResult(
                    action: action,
                    succeeded: didPerform,
                    message: didPerform ? "OK" : "Action failed: \(action.previewLine)"
                )
            )
            guard didPerform else { break }
            try? await Task.sleep(nanoseconds: 140_000_000)
        }

        return ComputerUseActionExecutionBatch(results: results)
    }

    func performComputerUsePlan(
        _ steps: [ComputerUseStep],
        candidates: [AccessibleComputerUseCandidate]
    ) async -> ComputerUseExecutionResult {
        guard !steps.isEmpty else {
            return ComputerUseExecutionResult(attemptedSteps: 0, completedSteps: 0, failedStep: nil)
        }

        var completedSteps = 0
        for step in steps {
            let didPerform = await performComputerUseStep(step, candidates: candidates)
            guard didPerform else {
                return ComputerUseExecutionResult(
                    attemptedSteps: steps.count,
                    completedSteps: completedSteps,
                    failedStep: step
                )
            }
            completedSteps += 1
            try? await Task.sleep(nanoseconds: 140_000_000)
        }

        return ComputerUseExecutionResult(
            attemptedSteps: steps.count,
            completedSteps: completedSteps,
            failedStep: nil
        )
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?

        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionAX = positionValue,
              let sizeAX = sizeValue
        else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionAX as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeAX as! AXValue, .cgSize, &size)

        let desktopFrame = NSScreen.screens.reduce(CGRect.null) { partial, screen in
            partial.union(screen.frame)
        }
        let convertedY = desktopFrame.maxY - point.y - size.height
        return CGRect(x: point.x, y: convertedY, width: size.width, height: size.height)
    }

    private func eventFrame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?

        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionAX = positionValue,
              let sizeAX = sizeValue
        else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionAX as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeAX as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    func hasFocusedTextTarget() -> Bool {
        guard let element = focusedElement() else { return false }
        return isTextTarget(element)
    }

    func focusedTextElement() -> AXUIElement? {
        guard let element = focusedElement(),
              isTextTarget(element)
        else {
            return nil
        }
        return element
    }

    func restoreFocus(to element: AXUIElement?) -> Bool {
        guard let element,
              isTextTarget(element)
        else {
            return false
        }

        return focus(element)
    }

    private func isTextTarget(_ element: AXUIElement) -> Bool {
        if let role = role(of: element),
           textEntryRoles.contains(role) {
            return true
        }

        var isSettable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(
            element,
            kAXValueAttribute as CFString,
            &isSettable
        ) == .success else {
            return false
        }
        return isSettable.boolValue
    }

    func focusedElementRole() -> String? {
        guard let element = focusedElement() else { return nil }
        return role(of: element)
    }

    func selectedText() -> String? {
        guard let element = focusedElement() else { return nil }
        var selectedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selectedValue
        ) == .success,
              let selectedText = selectedValue as? String
        else {
            return nil
        }

        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selectedText
    }

    var secureEventInputActive: Bool {
        Self.isSecureEventInputEnabled
    }

    func selectedTextUsingClipboardFallback() async -> String? {
        if let selectedText = selectedText() {
            return selectedText
        }
        guard !Self.isSecureEventInputEnabled else {
            return nil
        }

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        pasteboard.clearContents()
        postCommandC()

        try? await Task.sleep(nanoseconds: 180_000_000)

        let copiedText = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        snapshot.restore(to: pasteboard)

        return copiedText?.isEmpty == false ? copiedText : nil
    }

    func frontmostAppContext() -> AppContext {
        let app = NSWorkspace.shared.frontmostApplication
        return AppContext(
            name: app?.localizedName,
            bundleIdentifier: app?.bundleIdentifier,
            processIdentifier: app?.processIdentifier
        )
    }

    func insert(_ text: String, submit: Bool = false, advanceField: Bool = false) {
        Task {
            _ = await insertText(text, submit: submit, advanceField: advanceField)
        }
    }

    func insertText(
        _ text: String,
        submit: Bool = false,
        advanceField: Bool = false,
        preferredElement: AXUIElement? = nil
    ) async -> TextInsertionResult {
        guard !text.isEmpty else {
            return .failed("No text to insert.")
        }

        let target = preferredElement.flatMap { isTextTarget($0) ? $0 : nil }
            ?? focusedTextElement()
        let canUseAXValue = target.map(canInsertWithAccessibilityValue) ?? false
        let secureInput = Self.isSecureEventInputEnabled
        let strategies = TextInsertionPlanner.strategies(
            canUseAccessibilityValue: canUseAXValue,
            secureEventInputEnabled: secureInput
        )

        for strategy in strategies {
            switch strategy {
            case .accessibilityValue:
                guard let target,
                      insertWithAccessibilityValue(text, on: target)
                else {
                    continue
                }
                if submit || advanceField {
                    guard !secureInput else {
                        MetricsStore.shared.increment(MetricKey.secureInputHit)
                        MetricsStore.shared.increment(MetricKey.insertStrategyAccessibility)
                        MetricsStore.shared.increment(MetricKey.insertVerifyPass)
                        return .inserted(strategy: .accessibilityValue, verified: true)
                    }
                    postDeferredFollowUpKeys(submit: submit, advanceField: advanceField)
                }
                MetricsStore.shared.increment(MetricKey.insertStrategyAccessibility)
                MetricsStore.shared.increment(MetricKey.insertVerifyPass)
                return .inserted(strategy: .accessibilityValue, verified: true)
            case .pasteboard:
                let pasteResult = await pasteUsingPasteboard(text, submit: submit, advanceField: advanceField)
                if pasteResult.inserted {
                    return pasteResult
                }
                if let target,
                   canUseAXValue,
                   insertWithAccessibilityValue(text, on: target) {
                    MetricsStore.shared.increment(MetricKey.insertStrategyAccessibility)
                    MetricsStore.shared.increment(MetricKey.insertVerifyPass)
                    return .inserted(strategy: .accessibilityValue, verified: true)
                }
            }
        }

        copyToClipboard(text)
        if secureInput {
            MetricsStore.shared.increment(MetricKey.secureInputHit)
            return .copiedInstead("Secure field - copied instead")
        }
        MetricsStore.shared.increment(MetricKey.insertVerifyFail)
        return .failed("Insert may not have landed - text is on your clipboard")
    }

    private func pasteUsingPasteboard(
        _ text: String,
        submit: Bool,
        advanceField: Bool
    ) async -> TextInsertionResult {
        guard !Self.isSecureEventInputEnabled else {
            copyToClipboard(text)
            MetricsStore.shared.increment(MetricKey.secureInputHit)
            return .copiedInstead("Secure field - copied instead")
        }

        let target = focusedTextElement()
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)

        writeTransientText(text, to: pasteboard)
        postCommandV()
        postDeferredFollowUpKeys(submit: submit, advanceField: advanceField)

        try? await Task.sleep(nanoseconds: 220_000_000)
        let verified = target.flatMap { verifyInsertedText(text, in: $0) }
        snapshot.restore(to: pasteboard)

        if let verified {
            MetricsStore.shared.increment(MetricKey.insertStrategyPasteboard)
            MetricsStore.shared.increment(verified ? MetricKey.insertVerifyPass : MetricKey.insertVerifyFail)
            return verified
                ? .inserted(strategy: .pasteboard, verified: true)
                : .failed("Paste verification failed.", strategy: .pasteboard)
        }
        MetricsStore.shared.increment(MetricKey.insertStrategyPasteboard)
        return .inserted(strategy: .pasteboard, verified: false)
    }

    func moveToNextField() {
        Self.postTab()
    }

    func moveToPreviousField() {
        Self.postShiftTab()
    }

    func clearFocusedField(preferredElement: AXUIElement? = nil) {
        let target = preferredElement.flatMap { isTextTarget($0) ? $0 : nil }
            ?? focusedTextElement()
        guard let target else { return }

        var isSettable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(
            target,
            kAXValueAttribute as CFString,
            &isSettable
        ) == .success,
           isSettable.boolValue,
           AXUIElementSetAttributeValue(target, kAXValueAttribute as CFString, "" as CFTypeRef) == .success {
            return
        }

        _ = focus(target)

        postCommandA()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            Self.postDelete()
        }
    }

    func fillFormFields(_ values: [String]) {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        let stepDelay: TimeInterval = 0.2

        for (index, value) in cleaned.enumerated() {
            let baseDelay = stepDelay * TimeInterval(index)
            DispatchQueue.main.asyncAfter(deadline: .now() + baseDelay) { [weak self] in
                guard let self else { return }
                self.writeTransientText(value, to: pasteboard)
                self.postCommandV()

                if index < cleaned.count - 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                        Self.postTab()
                    }
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + stepDelay * TimeInterval(cleaned.count) + 0.35) {
            snapshot.restore(to: pasteboard)
        }
    }

    private func performComputerUseStep(
        _ step: ComputerUseStep,
        candidates: [AccessibleComputerUseCandidate]
    ) async -> Bool {
        let target = targetCandidate(for: step, candidates: candidates)

        switch step.action {
        case "click":
            guard let target else { return false }
            return pressOrClick(target)
        case "focus":
            guard let target else { return false }
            return focus(target) || clickCenter(of: target)
        case "type":
            guard !step.value.isEmpty else { return false }
            if let target {
                return await type(step.value, into: target)
            }
            return false
        case "select":
            guard let target else { return false }
            return await select(step.value, in: target)
        case "press_key":
            return postNamedKey(step.key)
        case "scroll":
            return postScroll(direction: step.direction)
        case "check":
            guard let target else { return false }
            if boolValue(of: target.element) == true { return true }
            return pressOrClick(target)
        case "uncheck":
            guard let target else { return false }
            if boolValue(of: target.element) == false { return true }
            return pressOrClick(target)
        case "toggle":
            guard let target else { return false }
            return pressOrClick(target)
        default:
            return false
        }
    }

    private func performComputerUseAgentAction(
        _ action: ComputerUseAgentAction,
        candidates: [AccessibleComputerUseCandidate]
    ) async -> Bool {
        let target = targetCandidate(for: action, candidates: candidates)

        switch action.normalizedAction {
        case "click":
            if let target {
                return pressOrClick(target)
            }
            return clickCoordinate(action)
        case "double_click":
            if let target,
               target.actionNames.contains(kAXPressAction as String),
               AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success {
                try? await Task.sleep(nanoseconds: 80_000_000)
                _ = AXUIElementPerformAction(target.element, kAXPressAction as CFString)
                return true
            }
            if let point = point(for: action, target: target) {
                Self.postMouseClick(at: point, clickCount: 2)
                return true
            }
            return false
        case "focus":
            if let target {
                return focus(target) || clickCenter(of: target)
            }
            return clickCoordinate(action)
        case "type":
            guard !action.primaryText.isEmpty else { return false }
            if let target {
                return await type(action.primaryText, into: target)
            }
            insert(action.primaryText)
            try? await Task.sleep(nanoseconds: 420_000_000)
            return true
        case "set_value":
            guard let target,
                  !action.primaryText.isEmpty
            else {
                return false
            }
            // An AX value write can report success while the app ignores it;
            // read the value back and fall through to user-style typing when
            // it did not stick, instead of spending a provider turn on it.
            if !target.isInWebArea,
               target.isSettable,
               setTextValue(action.primaryText, on: target.element),
               valueAppliedOrUnreadable(action.primaryText, on: target.element) {
                return true
            }
            return await type(action.primaryText, into: target)
        case "select":
            guard let target else { return false }
            return await select(action.primaryText, in: target)
        case "press_key":
            if let target,
               focus(target) || clickCenter(of: target) {
                try? await Task.sleep(nanoseconds: 90_000_000)
            }
            return postNamedKey(action.key)
        case "scroll":
            if action.dx != 0 || action.dy != 0 {
                return postScroll(dx: action.dx, dy: action.dy)
            }
            return postScroll(direction: action.direction)
        case "wait":
            let seconds = max(0.05, min(action.seconds == 0 ? 0.4 : action.seconds, 10))
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return true
        case "drag":
            let path = action.path.map { CGPoint(x: $0.x, y: $0.y) }
            if path.count >= 2 {
                return Self.postMouseDrag(path: path)
            }
            guard let point = point(for: action, target: target) else { return false }
            return Self.postMouseDrag(path: [
                point,
                CGPoint(x: point.x + action.dx, y: point.y + action.dy)
            ])
        case "screenshot", "observe":
            return true
        default:
            return false
        }
    }

    private func type(_ value: String, into target: AccessibleComputerUseCandidate) async -> Bool {
        // Web-rendered fields frequently accept the AX value write while the
        // app's own state ignores or duplicates it (React-style inputs), so
        // drive them like a user: focus, select-all, then paste-replace.
        if !target.isInWebArea,
           target.isSettable,
           setTextValue(value, on: target.element),
           valueAppliedOrUnreadable(value, on: target.element) {
            return true
        }

        guard focus(target) || clickCenter(of: target) else { return false }
        if target.isInWebArea {
            // Chromium-backed fields double-apply AX text writes (both the
            // value change and the synthesized input event land, producing
            // "happy birthdayhappy birthday"), so select-all + paste is the
            // only write path that applies exactly once.
            try? await Task.sleep(nanoseconds: 90_000_000)
            postCommandA()
            try? await Task.sleep(nanoseconds: 60_000_000)
            _ = await pasteUsingPasteboard(value, submit: false, advanceField: false)
            try? await Task.sleep(nanoseconds: 120_000_000)
        } else {
            insert(value)
            try? await Task.sleep(nanoseconds: 180_000_000)
            // Local repair: when the readable value shows the insert missed,
            // retry once with select-all + paste-replace before reporting a
            // failure back to the provider.
            if canReadValue(from: target.element),
               !elementValueMatches(target.element, expected: value) {
                postCommandA()
                try? await Task.sleep(nanoseconds: 60_000_000)
                _ = await pasteUsingPasteboard(value, submit: false, advanceField: false)
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }

        guard canReadValue(from: target.element) else {
            return true
        }
        return elementValueMatches(target.element, expected: value)
    }

    /// True when the element either reflects the expected value or cannot be
    /// read back at all (unreadable values are treated as applied, matching
    /// the existing insert-verification behavior).
    private func valueAppliedOrUnreadable(_ expected: String, on element: AXUIElement) -> Bool {
        guard canReadValue(from: element) else { return true }
        return elementValueMatches(element, expected: expected)
    }

    private func select(_ value: String, in target: AccessibleComputerUseCandidate) async -> Bool {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return showMenuOrPress(target) || focus(target) || clickCenter(of: target)
        }

        if target.isSettable,
           (target.role == kAXComboBoxRole as String || textEntryRoles.contains(target.role)),
           setTextValue(value, on: target.element) {
            return true
        }

        guard showMenuOrPress(target) || focus(target) else { return false }
        try? await Task.sleep(nanoseconds: 180_000_000)

        let optionCandidates = computerUseCandidates(limit: 128, includeApplicationRoot: true)
        if let option = bestComputerUseCandidate(
            for: value,
            candidates: optionCandidates,
            excluding: []
        ) {
            _ = pressOrClick(option)
            try? await Task.sleep(nanoseconds: 180_000_000)
            if elementValueMatches(target.element, expected: value) {
                return true
            }
        }

        guard showMenuOrPress(target) || focus(target) || clickCenter(of: target) else { return false }
        try? await Task.sleep(nanoseconds: 90_000_000)
        await Self.postUnicodeText(value)
        try? await Task.sleep(nanoseconds: 90_000_000)
        Self.postReturn()
        try? await Task.sleep(nanoseconds: 180_000_000)
        return elementValueMatches(target.element, expected: value)
    }

    private func applyCheckboxValue(_ value: String, to target: AccessibleComputerUseCandidate) -> Bool {
        guard let desiredValue = boolIntent(from: value) else {
            return pressOrClick(target)
        }

        if boolValue(of: target.element) == desiredValue {
            return true
        }

        return pressOrClick(target)
    }

    private func showMenuOrPress(_ target: AccessibleComputerUseCandidate) -> Bool {
        if target.actionNames.contains(kAXShowMenuAction as String),
           AXUIElementPerformAction(target.element, kAXShowMenuAction as CFString) == .success {
            return true
        }

        return pressOrClick(target)
    }

    private func pressOrClick(_ target: AccessibleComputerUseCandidate) -> Bool {
        // Web-rendered targets (Electron apps such as Teams/Slack, browser AX
        // trees) often accept AXPress and report success without dispatching a
        // real DOM click. Use a genuine mouse click for those; keep semantic
        // AXPress for native controls.
        if target.isInWebArea, clickCenter(of: target) {
            return true
        }

        if target.actionNames.contains(kAXPressAction as String),
           AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success {
            return true
        }

        if AXUIElementPerformAction(target.element, kAXPressAction as CFString) == .success {
            return true
        }

        return clickCenter(of: target)
    }

    private func clickCenter(of target: AccessibleComputerUseCandidate) -> Bool {
        guard let eventFrame = target.eventFrame,
              eventFrame.width > 0,
              eventFrame.height > 0
        else {
            return false
        }

        Self.postMouseClick(at: CGPoint(x: eventFrame.midX, y: eventFrame.midY))
        return true
    }

    private func focus(_ target: AccessibleComputerUseCandidate) -> Bool {
        focus(target.element)
    }

    private func focus(_ element: AXUIElement) -> Bool {
        if AXUIElementSetAttributeValue(
            element,
            kAXFocusedAttribute as CFString,
            kCFBooleanTrue
        ) == .success {
            return true
        }

        let system = AXUIElementCreateSystemWide()
        return AXUIElementSetAttributeValue(
            system,
            kAXFocusedUIElementAttribute as CFString,
            element
        ) == .success
    }

    private func postNamedKey(_ key: String) -> Bool {
        switch key {
        case "return", "enter":
            Self.postReturn()
        case "tab":
            Self.postTab()
        case "escape", "esc":
            Self.postKey(keyCode: 53, flags: [])
        case "space":
            Self.postKey(keyCode: 49, flags: [])
        case "delete", "backspace":
            Self.postDelete()
        case "up":
            Self.postKey(keyCode: 126, flags: [])
        case "down":
            Self.postKey(keyCode: 125, flags: [])
        case "left":
            Self.postKey(keyCode: 123, flags: [])
        case "right":
            Self.postKey(keyCode: 124, flags: [])
        case "home":
            Self.postKey(keyCode: 115, flags: [])
        case "end":
            Self.postKey(keyCode: 119, flags: [])
        case "pageup", "page_up":
            Self.postKey(keyCode: 116, flags: [])
        case "pagedown", "page_down":
            Self.postKey(keyCode: 121, flags: [])
        default:
            return postKeyCombo(key)
        }
        return true
    }

    /// Native computer-use tool adapters emit key combos ("cmd+c",
    /// "ctrl+shift+t") and single characters that the named-key table does not
    /// cover; dispatch them as one modified key event.
    private func postKeyCombo(_ combo: String) -> Bool {
        let parts = combo
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard !parts.isEmpty else { return false }

        var flags: CGEventFlags = []
        var baseKey: String?
        for part in parts {
            switch part {
            case "cmd", "command", "meta", "super":
                flags.insert(.maskCommand)
            case "ctrl", "control":
                flags.insert(.maskControl)
            case "alt", "option", "opt":
                flags.insert(.maskAlternate)
            case "shift":
                flags.insert(.maskShift)
            default:
                baseKey = part
            }
        }

        guard let baseKey, let keyCode = Self.comboKeyCode(for: baseKey) else {
            return false
        }
        Self.postKey(keyCode: keyCode, flags: flags)
        return true
    }

    private static func comboKeyCode(for key: String) -> CGKeyCode? {
        let named: [String: CGKeyCode] = [
            "return": 36, "enter": 36, "tab": 48, "space": 49, "escape": 53,
            "esc": 53, "delete": 51, "backspace": 51, "up": 126, "down": 125,
            "left": 123, "right": 124, "home": 115, "end": 119,
            "pageup": 116, "page_up": 116, "pagedown": 121, "page_down": 121
        ]
        if let code = named[key] {
            return code
        }

        // ANSI layout keycodes for single characters.
        let characters: [String: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
            "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
            "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22,
            "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
            "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37,
            "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
            "n": 45, "m": 46, ".": 47, "`": 50
        ]
        return characters[key]
    }

    private func postScroll(direction: String) -> Bool {
        let amount: Int32 = 7
        let vertical: Int32
        let horizontal: Int32

        switch direction {
        case "up":
            vertical = amount
            horizontal = 0
        case "down":
            vertical = -amount
            horizontal = 0
        case "left":
            vertical = 0
            horizontal = amount
        case "right":
            vertical = 0
            horizontal = -amount
        default:
            return false
        }

        let source = CGEventSource(stateID: .combinedSessionState)
        let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .line,
            wheelCount: 2,
            wheel1: vertical,
            wheel2: horizontal,
            wheel3: 0
        )
        event?.post(tap: .cghidEventTap)
        return event != nil
    }

    private func postScroll(dx: Double, dy: Double) -> Bool {
        let vertical = Int32(max(-40, min(40, -dy.rounded())))
        let horizontal = Int32(max(-40, min(40, -dx.rounded())))
        guard vertical != 0 || horizontal != 0 else { return false }

        let source = CGEventSource(stateID: .combinedSessionState)
        let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .line,
            wheelCount: 2,
            wheel1: vertical,
            wheel2: horizontal,
            wheel3: 0
        )
        event?.post(tap: .cghidEventTap)
        return event != nil
    }

    func activateApplication(processIdentifier: pid_t) {
        activate(NSRunningApplication(processIdentifier: processIdentifier))
    }

    func activateApplication(bundleIdentifier: String) {
        let cleaned = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        activate(NSRunningApplication.runningApplications(withBundleIdentifier: cleaned).first)
    }

    private func activate(_ application: NSRunningApplication?) {
        guard let application else { return }

        application.unhide()
        if #available(macOS 14.0, *) {
            application.activate(options: [])
        } else {
            application.activate(options: [.activateIgnoringOtherApps])
        }
    }

    func copyToClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        writeTransientText(text, to: pasteboard)
    }

    private func writeTransientText(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: .transient)
        item.setString(Bundle.main.bundleIdentifier ?? "com.mukul.WhisperBubble", forType: .sourceBundleIdentifier)
        pasteboard.writeObjects([item])
    }

    private func postDeferredFollowUpKeys(submit: Bool, advanceField: Bool) {
        if submit {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                Self.postReturn()
            }
        }

        if advanceField {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                Self.postTab()
            }
        }
    }

    func undoLastAction() {
        postCommandZ()
    }

    private func postCommandV() {
        Self.postKey(keyCode: 9, flags: .maskCommand)
    }

    private func postCommandC() {
        Self.postKey(keyCode: 8, flags: .maskCommand)
    }

    private func postCommandZ() {
        Self.postKey(keyCode: 6, flags: .maskCommand)
    }

    private func postCommandA() {
        Self.postKey(keyCode: 0, flags: .maskCommand)
    }

    private static func postReturn() {
        postKey(keyCode: 36, flags: [])
    }

    private static func postTab() {
        postKey(keyCode: 48, flags: [])
    }

    private static func postShiftTab() {
        postKey(keyCode: 48, flags: .maskShift)
    }

    private static func postDelete() {
        postKey(keyCode: 51, flags: [])
    }

    private static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard !isSecureEventInputEnabled else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyDown?.flags = flags
        keyUp?.flags = flags
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }

    private static var isSecureEventInputEnabled: Bool {
        IsSecureEventInputEnabled()
    }

    private static func postUnicodeText(_ text: String) async {
        let source = CGEventSource(stateID: .combinedSessionState)
        for character in text {
            var utf16 = Array(String(character).utf16)
            guard !utf16.isEmpty else { continue }

            utf16.withUnsafeMutableBufferPointer { buffer in
                guard let baseAddress = buffer.baseAddress else { return }
                let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
                let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
                keyDown?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: baseAddress)
                keyUp?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: baseAddress)
                keyDown?.post(tap: .cghidEventTap)
                keyUp?.post(tap: .cghidEventTap)
            }

            try? await Task.sleep(nanoseconds: 18_000_000)
        }
    }

    private static func postMouseClick(at point: CGPoint, clickCount: Int = 1) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let move = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        )
        move?.post(tap: .cghidEventTap)

        for index in 1...max(1, clickCount) {
            let down = CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseDown,
                mouseCursorPosition: point,
                mouseButton: .left
            )
            let up = CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseUp,
                mouseCursorPosition: point,
                mouseButton: .left
            )
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }

    private static func postMouseDrag(path: [CGPoint]) -> Bool {
        guard let first = path.first,
              let last = path.last,
              path.count >= 2
        else {
            return false
        }

        let source = CGEventSource(stateID: .combinedSessionState)
        CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: first,
            mouseButton: .left
        )?.post(tap: .cghidEventTap)
        CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: first,
            mouseButton: .left
        )?.post(tap: .cghidEventTap)

        for point in path.dropFirst().dropLast() {
            CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseDragged,
                mouseCursorPosition: point,
                mouseButton: .left
            )?.post(tap: .cghidEventTap)
        }

        CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: last,
            mouseButton: .left
        )?.post(tap: .cghidEventTap)
        return true
    }

    private var textEntryRoles: Set<String> {
        [
            kAXTextAreaRole as String,
            kAXTextFieldRole as String,
            kAXComboBoxRole as String
        ]
    }

    private func canSetFormValueDirectly(_ candidate: AccessibleFormFieldCandidate) -> Bool {
        candidate.isSettable
            && textEntryRoles.contains(candidate.role)
            && candidate.role != "AXPopUpButton"
    }

    private func canInsertWithAccessibilityValue(_ element: AXUIElement) -> Bool {
        guard isTextTarget(element) else { return false }

        var isSettable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(
            element,
            kAXValueAttribute as CFString,
            &isSettable
        ) == .success
            && isSettable.boolValue
            && canReadValue(from: element)
    }

    private func insertWithAccessibilityValue(_ insertedText: String, on element: AXUIElement) -> Bool {
        let currentValue = stringAttribute(kAXValueAttribute, of: element) ?? ""
        let selectedRange = selectedTextRange(of: element)
            ?? CFRange(location: currentValue.utf16.count, length: 0)

        guard selectedRange.location >= 0,
              selectedRange.length >= 0,
              selectedRange.location <= currentValue.utf16.count,
              selectedRange.location + selectedRange.length <= currentValue.utf16.count,
              let replacementRange = Range(
                NSRange(location: selectedRange.location, length: selectedRange.length),
                in: currentValue
              )
        else {
            return false
        }

        var newValue = currentValue
        newValue.replaceSubrange(replacementRange, with: insertedText)
        guard setTextValue(newValue, on: element) else {
            return false
        }

        var caretRange = CFRange(
            location: selectedRange.location + insertedText.utf16.count,
            length: 0
        )
        if let axRange = AXValueCreate(.cfRange, &caretRange) {
            AXUIElementSetAttributeValue(
                element,
                kAXSelectedTextRangeAttribute as CFString,
                axRange
            )
        }
        return true
    }

    private func setTextValue(_ value: String, on element: AXUIElement) -> Bool {
        guard AXUIElementSetAttributeValue(
            element,
            kAXValueAttribute as CFString,
            value as CFTypeRef
        ) == .success else {
            return false
        }

        return elementValueMatches(element, expected: value)
    }

    private func canReadValue(from element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(
            element,
            kAXValueAttribute as CFString,
            &value
        ) == .success
    }

    private func selectedTextRange(of element: AXUIElement) -> CFRange? {
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeValue
        ) == .success,
              let rangeValue,
              CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else {
            return nil
        }

        let axValue = rangeValue as! AXValue
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range) else {
            return nil
        }
        return range
    }

    private func verifyInsertedText(_ text: String, in element: AXUIElement) -> Bool? {
        guard let actual = stringAttribute(kAXValueAttribute, of: element) else {
            return nil
        }
        let normalizedActual = normalizedValuePhrase(actual)
        let normalizedInserted = normalizedValuePhrase(text)
        guard !normalizedInserted.isEmpty else { return false }
        return normalizedActual.hasSuffix(normalizedInserted)
            || normalizedActual.contains(normalizedInserted)
    }

    private func elementValueMatches(_ element: AXUIElement, expected: String) -> Bool {
        guard let actual = stringAttribute(kAXValueAttribute, of: element) else {
            return false
        }

        return normalizedValuePhrase(actual).matchesValue(normalizedValuePhrase(expected))
    }

    private func normalizedValuePhrase(_ text: String) -> String {
        let scalars = text.lowercased().unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(separator: " ")
            .joined(separator: " ")
    }

    private func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success,
              let focused = focusedValue
        else {
            return nil
        }

        return (focused as! AXUIElement)
    }

    private func focusedWindow(in appElement: AXUIElement) -> AXUIElement? {
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedWindowAttribute as CFString,
            &windowValue
        ) == .success,
              let windowValue
        else {
            return nil
        }
        return (windowValue as! AXUIElement)
    }

    private func role(of element: AXUIElement) -> String? {
        var roleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &roleValue
        ) == .success,
              let roleValue
        else {
            return nil
        }
        return roleValue as? String
    }

    private func collectFormSnapshot(
        from element: AXUIElement,
        depth: Int,
        isInWebArea: Bool,
        isInToolbar: Bool,
        visited: inout Int,
        visitedElements: inout Set<UInt>,
        maxDepthSeen: inout Int,
        hitLimit: inout Bool,
        fields: inout [AccessibleFormFieldCandidate],
        textCandidates: inout [AccessibleTextCandidate],
        fieldLimit: Int,
        textLimit: Int
    ) {
        guard depth <= formSnapshotMaxDepth else {
            hitLimit = true
            return
        }
        guard visited < formSnapshotMaxVisited else {
            hitLimit = true
            return
        }

        let elementID = CFHash(element)
        guard !visitedElements.contains(elementID) else { return }
        visitedElements.insert(elementID)
        visited += 1
        maxDepthSeen = max(maxDepthSeen, depth)

        let elementRole = role(of: element)
        let currentIsInWebArea = isInWebArea || elementRole == "AXWebArea"
        let currentIsInToolbar = isInToolbar || elementRole == kAXToolbarRole as String

        if fields.count < fieldLimit, isFormField(element), let role = elementRole {
            let candidateID = fields.count + 1
            let label = label(for: element)
            let valuePreview = stringAttribute(kAXValueAttribute, of: element)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty
            var isSettable = DarwinBoolean(false)
            _ = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &isSettable)

            fields.append(
                AccessibleFormFieldCandidate(
                    id: candidateID,
                    label: label.nilIfEmpty ?? role,
                    role: role,
                    valuePreview: valuePreview,
                    frame: frame(of: element),
                    associatedLabels: [],
                    isSettable: isSettable.boolValue,
                    isInWebArea: currentIsInWebArea,
                    isInToolbar: currentIsInToolbar,
                    element: element
                )
            )
        } else if textCandidates.count < textLimit,
                  let text = standaloneLabelText(for: element) {
            textCandidates.append(
                AccessibleTextCandidate(
                    text: text,
                    frame: frame(of: element)
                )
            )
        }

        for child in childElements(of: element) {
            collectFormSnapshot(
                from: child,
                depth: depth + 1,
                isInWebArea: currentIsInWebArea,
                isInToolbar: currentIsInToolbar,
                visited: &visited,
                visitedElements: &visitedElements,
                maxDepthSeen: &maxDepthSeen,
                hitLimit: &hitLimit,
                fields: &fields,
                textCandidates: &textCandidates,
                fieldLimit: fieldLimit,
                textLimit: textLimit
            )
        }
    }

    private func collectComputerUseSnapshot(
        from element: AXUIElement,
        depth: Int,
        isInWebArea: Bool,
        isInToolbar: Bool,
        visited: inout Int,
        visitedElements: inout Set<UInt>,
        maxDepthSeen: inout Int,
        hitLimit: inout Bool,
        controls: inout [AccessibleComputerUseCandidate],
        textCandidates: inout [AccessibleTextCandidate],
        controlLimit: Int,
        textLimit: Int
    ) {
        guard depth <= computerUseSnapshotMaxDepth else {
            hitLimit = true
            return
        }
        guard visited < computerUseSnapshotMaxVisited else {
            hitLimit = true
            return
        }

        let elementID = CFHash(element)
        guard !visitedElements.contains(elementID) else { return }
        visitedElements.insert(elementID)
        visited += 1
        maxDepthSeen = max(maxDepthSeen, depth)

        let elementRole = role(of: element)
        let currentIsInWebArea = isInWebArea || elementRole == "AXWebArea"
        let currentIsInToolbar = isInToolbar || elementRole == kAXToolbarRole as String

        var isSettable = DarwinBoolean(false)
        _ = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &isSettable)
        if isComputerUseControl(element),
           let role = elementRole,
           controls.count < controlLimit || isPriorityComputerUseControl(
            role: role,
            isSettable: isSettable.boolValue,
            actions: actionNames(of: element)
           ) {
            let candidateID = controls.count + 1
            let valuePreview = stringAttribute(kAXValueAttribute, of: element)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty
            let candidateLabel = label(for: element).nilIfEmpty
                ?? valuePreview
                ?? role

            controls.append(
                AccessibleComputerUseCandidate(
                    id: candidateID,
                    label: candidateLabel,
                    role: role,
                    valuePreview: valuePreview,
                    frame: frame(of: element),
                    eventFrame: eventFrame(of: element),
                    associatedLabels: [],
                    isSettable: isSettable.boolValue,
                    actionNames: actionNames(of: element),
                    isInWebArea: currentIsInWebArea,
                    isInToolbar: currentIsInToolbar,
                    element: element
                )
            )
        } else if textCandidates.count < textLimit,
                  let text = standaloneLabelText(for: element) {
            textCandidates.append(
                AccessibleTextCandidate(
                    text: text,
                    frame: frame(of: element)
                )
            )
        }

        for child in childElements(of: element) {
            collectComputerUseSnapshot(
                from: child,
                depth: depth + 1,
                isInWebArea: currentIsInWebArea,
                isInToolbar: currentIsInToolbar,
                visited: &visited,
                visitedElements: &visitedElements,
                maxDepthSeen: &maxDepthSeen,
                hitLimit: &hitLimit,
                controls: &controls,
                textCandidates: &textCandidates,
                controlLimit: controlLimit,
                textLimit: textLimit
            )
        }
    }

    private func collectComputerUseObservationSnapshot(
        from element: AXUIElement,
        depth: Int,
        parentID: Int?,
        path: String,
        isInWebArea: Bool,
        isInToolbar: Bool,
        idRegistry: ComputerUseElementIDRegistry,
        visited: inout Int,
        visitedElements: inout Set<UInt>,
        maxDepthSeen: inout Int,
        hitLimit: inout Bool,
        controls: inout [AccessibleComputerUseCandidate],
        textCandidates: inout [AccessibleTextCandidate],
        nodes: inout [ComputerUseAccessibilityNode],
        controlLimit: Int,
        textLimit: Int
    ) {
        guard depth <= computerUseSnapshotMaxDepth else {
            hitLimit = true
            return
        }
        guard visited < computerUseSnapshotMaxVisited else {
            hitLimit = true
            return
        }

        let elementHash = CFHash(element)
        guard !visitedElements.contains(elementHash) else { return }
        visitedElements.insert(elementHash)
        visited += 1
        maxDepthSeen = max(maxDepthSeen, depth)

        let elementRole = role(of: element) ?? "AXUnknown"
        let currentIsInWebArea = isInWebArea || elementRole == "AXWebArea"
        let currentIsInToolbar = isInToolbar || elementRole == kAXToolbarRole as String
        let title = stringAttribute(kAXTitleAttribute, of: element)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let placeholder = stringAttribute(kAXPlaceholderValueAttribute, of: element)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let valuePreview = stringAttribute(kAXValueAttribute, of: element)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty?
            .limited(to: 180)
        let frame = frame(of: element)
        let frameDescription = frame.map {
            "x:\(Int($0.minX)) y:\(Int($0.minY)) w:\(Int($0.width)) h:\(Int($0.height))"
        }
        let label = label(for: element).nilIfEmpty
            ?? valuePreview
            ?? elementRole
        var isSettable = DarwinBoolean(false)
        _ = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &isSettable)
        let actions = actionNames(of: element)
        let nodeID = idRegistry.stableID(
            for: computerUseStableFingerprint(
                role: elementRole,
                label: label,
                title: title,
                placeholder: placeholder,
                frameDescription: frameDescription,
                path: path
            )
        )
        let isFocused = boolAttribute(kAXFocusedAttribute, of: element) ?? false
        let isSelected = boolAttribute(kAXSelectedAttribute, of: element) ?? false
        let isHidden = boolAttribute(kAXHiddenAttribute, of: element) ?? false

        nodes.append(
            ComputerUseAccessibilityNode(
                id: nodeID,
                parentID: parentID,
                depth: depth,
                role: elementRole,
                label: label,
                title: title,
                placeholder: placeholder,
                valuePreview: valuePreview,
                frameDescription: frameDescription,
                isFocused: isFocused,
                isSelected: isSelected,
                isHidden: isHidden,
                isSettable: isSettable.boolValue,
                actions: actions
            )
        )

        if isComputerUseControl(element),
           controls.count < controlLimit || isPriorityComputerUseControl(
            role: elementRole,
            isSettable: isSettable.boolValue,
            actions: actions
           ) {
            controls.append(
                AccessibleComputerUseCandidate(
                    id: nodeID,
                    label: label,
                    role: elementRole,
                    valuePreview: valuePreview,
                    frame: frame,
                    eventFrame: eventFrame(of: element),
                    associatedLabels: [],
                    isSettable: isSettable.boolValue,
                    actionNames: actions,
                    isInWebArea: currentIsInWebArea,
                    isInToolbar: currentIsInToolbar,
                    element: element
                )
            )
        } else if textCandidates.count < textLimit,
                  let text = standaloneLabelText(for: element) {
            textCandidates.append(
                AccessibleTextCandidate(
                    text: text,
                    frame: frame
                )
            )
        }

        let children = childElements(of: element)
        for (index, child) in children.enumerated() {
            collectComputerUseObservationSnapshot(
                from: child,
                depth: depth + 1,
                parentID: nodeID,
                path: "\(path).\(index)",
                isInWebArea: currentIsInWebArea,
                isInToolbar: currentIsInToolbar,
                idRegistry: idRegistry,
                visited: &visited,
                visitedElements: &visitedElements,
                maxDepthSeen: &maxDepthSeen,
                hitLimit: &hitLimit,
                controls: &controls,
                textCandidates: &textCandidates,
                nodes: &nodes,
                controlLimit: controlLimit,
                textLimit: textLimit
            )
        }
    }

    private func scopedFormFields(_ fields: [AccessibleFormFieldCandidate]) -> [AccessibleFormFieldCandidate] {
        let visibleFields = fields.filter { $0.hasUsableFrame }
        let pageFields = visibleFields.filter(\.isInWebArea)
        if !pageFields.isEmpty {
            return pageFields
        }

        let nonChromeFields = visibleFields.filter { !isLikelyBrowserLocationField($0) }
        let nonToolbarFields = nonChromeFields.filter { !$0.isInToolbar }
        return nonToolbarFields.isEmpty ? nonChromeFields : nonToolbarFields
    }

    private func scopedComputerUseControls(_ controls: [AccessibleComputerUseCandidate]) -> [AccessibleComputerUseCandidate] {
        let visibleControls = controls.filter { $0.hasUsableFrame }
        let pageControls = visibleControls.filter(\.isInWebArea)
        if !pageControls.isEmpty {
            return pageControls
        }

        let nonChromeControls = visibleControls.filter { !isLikelyBrowserLocationControl($0) }
        let nonToolbarControls = nonChromeControls.filter { !$0.isInToolbar }
        return nonToolbarControls.isEmpty ? nonChromeControls : nonToolbarControls
    }

    private func isLikelyBrowserLocationField(_ candidate: AccessibleFormFieldCandidate) -> Bool {
        guard candidate.role == kAXTextFieldRole as String else { return false }
        let label = candidate.label.lowercased()
        return label.contains("address and search bar")
            || label.contains("address bar")
            || label.contains("search or enter address")
    }

    private func isLikelyBrowserLocationControl(_ candidate: AccessibleComputerUseCandidate) -> Bool {
        guard candidate.role == kAXTextFieldRole as String else { return false }
        let label = candidate.label.lowercased()
        return label.contains("address and search bar")
            || label.contains("address bar")
            || label.contains("search or enter address")
    }

    private func standaloneLabelText(for element: AXUIElement) -> String? {
        guard let role = role(of: element),
              role == kAXStaticTextRole as String
        else {
            return nil
        }

        let text = [
            stringAttribute(kAXValueAttribute, of: element),
            stringAttribute(kAXTitleAttribute, of: element),
            stringAttribute(kAXDescriptionAttribute, of: element)
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        .first

        guard let text,
              text.count <= 80,
              !text.contains("\n")
        else {
            return nil
        }

        return text
    }

    private func associatedLabels(
        for candidate: AccessibleFormFieldCandidate,
        in labels: [AccessibleTextCandidate]
    ) -> [String] {
        guard let fieldFrame = candidate.frame else { return [] }

        var seen = Set<String>()
        return labels.compactMap { label -> (text: String, distance: CGFloat)? in
            guard let labelFrame = label.frame,
                  let distance = labelDistance(from: labelFrame, to: fieldFrame)
            else {
                return nil
            }

            let normalized = label.text.lowercased()
            guard normalized != candidate.label.lowercased(),
                  !seen.contains(normalized)
            else {
                return nil
            }
            seen.insert(normalized)
            return (label.text, distance)
        }
        .sorted { $0.distance < $1.distance }
        .prefix(4)
        .map(\.text)
    }

    private func associatedLabels(
        for candidate: AccessibleComputerUseCandidate,
        in labels: [AccessibleTextCandidate]
    ) -> [String] {
        guard let controlFrame = candidate.frame else { return [] }

        var seen = Set<String>()
        return labels.compactMap { label -> (text: String, distance: CGFloat)? in
            guard let labelFrame = label.frame,
                  let distance = labelDistance(from: labelFrame, to: controlFrame)
            else {
                return nil
            }

            let normalized = label.text.lowercased()
            guard normalized != candidate.label.lowercased(),
                  !seen.contains(normalized)
            else {
                return nil
            }
            seen.insert(normalized)
            return (label.text, distance)
        }
        .sorted { $0.distance < $1.distance }
        .prefix(5)
        .map(\.text)
    }

    private func labelDistance(from labelFrame: CGRect, to fieldFrame: CGRect) -> CGFloat? {
        let verticalCenterDelta = abs(labelFrame.midY - fieldFrame.midY)
        let leftGap = fieldFrame.minX - labelFrame.maxX
        let leftAligned = leftGap >= -12
            && leftGap <= 260
            && verticalCenterDelta <= max(fieldFrame.height, labelFrame.height) * 1.35

        let aboveGap = labelFrame.minY - fieldFrame.maxY
        let horizontalCenterDelta = abs(labelFrame.midX - fieldFrame.midX)
        let aboveAligned = aboveGap >= -8
            && aboveGap <= 72
            && horizontalCenterDelta <= max(fieldFrame.width, labelFrame.width)

        if leftAligned {
            return leftGap + verticalCenterDelta
        }
        if aboveAligned {
            return aboveGap + horizontalCenterDelta * 0.1
        }
        return nil
    }

    private func isFormField(_ element: AXUIElement) -> Bool {
        guard let role = role(of: element) else { return false }
        if textEntryRoles.contains(role) {
            return true
        }

        if formControlRoles.contains(role) {
            return true
        }

        var isSettable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(
            element,
            kAXValueAttribute as CFString,
            &isSettable
        ) == .success else {
            return false
        }

        return isSettable.boolValue && role.lowercased().contains("field")
    }

    private var formControlRoles: Set<String> {
        [
            "AXPopUpButton",
            kAXCheckBoxRole as String,
            kAXRadioButtonRole as String
        ]
    }

    private func isComputerUseControl(_ element: AXUIElement) -> Bool {
        guard let role = role(of: element) else { return false }
        if isFormField(element) {
            return true
        }

        if computerUseControlRoles.contains(role) {
            return true
        }

        let names = actionNames(of: element)
        if names.contains(kAXPressAction as String) {
            return true
        }

        var isSettable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(
            element,
            kAXValueAttribute as CFString,
            &isSettable
        ) == .success else {
            return false
        }

        let lowercasedRole = role.lowercased()
        return isSettable.boolValue
            && !lowercasedRole.contains("window")
            && !lowercasedRole.contains("group")
    }

    private func isPriorityComputerUseControl(
        role: String,
        isSettable: Bool,
        actions: [String]
    ) -> Bool {
        if actions.contains(kAXPressAction as String) {
            return false
        }

        let lowercasedRole = role.lowercased()
        guard isSettable,
              !lowercasedRole.contains("window"),
              !lowercasedRole.contains("group")
        else {
            return false
        }

        return lowercasedRole.contains("text")
            || lowercasedRole.contains("field")
            || lowercasedRole.contains("search")
            || lowercasedRole.contains("combo")
    }

    private var computerUseControlRoles: Set<String> {
        [
            kAXButtonRole as String,
            kAXCheckBoxRole as String,
            kAXRadioButtonRole as String,
            kAXComboBoxRole as String,
            "AXPopUpButton",
            "AXMenuButton",
            "AXMenuItem",
            "AXLink",
            "AXRow",
            "AXCell",
            "AXList",
            "AXOutline",
            "AXDisclosureTriangle",
            "AXSlider",
            "AXIncrementor"
        ]
    }

    private func actionNames(of element: AXUIElement) -> [String] {
        var namesValue: CFArray?
        guard AXUIElementCopyActionNames(element, &namesValue) == .success,
              let namesValue
        else {
            return []
        }

        return (namesValue as? [String]) ?? []
    }

    private func targetCandidate(
        for step: ComputerUseStep,
        candidates: [AccessibleComputerUseCandidate]
    ) -> AccessibleComputerUseCandidate? {
        if step.controlID > 0,
           let candidate = candidates.first(where: { $0.id == step.controlID }) {
            return candidate
        }

        if let byLabel = bestComputerUseCandidate(
            for: step.label,
            candidates: candidates,
            excluding: []
        ) {
            return byLabel
        }

        if step.action == "select",
           let byValue = bestComputerUseCandidate(
            for: step.value,
            candidates: candidates,
            excluding: []
           ) {
            return byValue
        }

        return nil
    }

    private func targetCandidate(
        for action: ComputerUseAgentAction,
        candidates: [AccessibleComputerUseCandidate]
    ) -> AccessibleComputerUseCandidate? {
        if action.elementID > 0,
           let candidate = candidates.first(where: { $0.id == action.elementID }) {
            return candidate
        }

        if let byLabel = bestComputerUseCandidate(
            for: action.label,
            candidates: candidates,
            excluding: []
        ) {
            return byLabel
        }

        if action.normalizedAction == "select",
           let byValue = bestComputerUseCandidate(
            for: action.primaryText,
            candidates: candidates,
            excluding: []
           ) {
            return byValue
        }

        return nil
    }

    private func point(
        for action: ComputerUseAgentAction,
        target: AccessibleComputerUseCandidate?
    ) -> CGPoint? {
        if action.hasCoordinates {
            return CGPoint(x: action.x, y: action.y)
        }

        guard let eventFrame = target?.eventFrame,
              eventFrame.width > 0,
              eventFrame.height > 0
        else {
            return nil
        }
        return CGPoint(x: eventFrame.midX, y: eventFrame.midY)
    }

    private func clickCoordinate(_ action: ComputerUseAgentAction) -> Bool {
        guard let point = point(for: action, target: nil) else {
            return false
        }
        Self.postMouseClick(at: point)
        return true
    }

    private func bestComputerUseCandidate(
        for targetText: String,
        candidates: [AccessibleComputerUseCandidate],
        excluding usedIDs: Set<Int>
    ) -> AccessibleComputerUseCandidate? {
        let scored = candidates
            .filter { !usedIDs.contains($0.id) }
            .map { candidate in
                (candidate: candidate, score: computerUseLabelScore(targetText, candidate: candidate))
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

    private func computerUseLabelScore(
        _ targetText: String,
        candidate: AccessibleComputerUseCandidate
    ) -> Double {
        let requestedTokens = normalizedControlTokens(targetText)
        let candidateText = ([candidate.label, candidate.role] + candidate.associatedLabels)
            .joined(separator: " ")
        let candidateTokens = normalizedControlTokens(candidateText)
        guard !requestedTokens.isEmpty, !candidateTokens.isEmpty else { return 0 }

        let overlap = requestedTokens.intersection(candidateTokens).count
        var score = Double(overlap) / Double(requestedTokens.count)

        let requestedPhrase = normalizedControlPhrase(targetText)
        let candidatePhrase = normalizedControlPhrase(candidateText)
        if !requestedPhrase.isEmpty,
           !candidatePhrase.isEmpty,
           (candidatePhrase.contains(requestedPhrase) || requestedPhrase.contains(candidatePhrase)) {
            score = max(score, 0.95)
        }

        if let firstNearby = candidate.associatedLabels.first,
           normalizedControlTokens(firstNearby).isSuperset(of: requestedTokens) {
            score += 0.25
        } else if candidate.associatedLabels.contains(where: {
            normalizedControlTokens($0).isSuperset(of: requestedTokens)
        }) {
            score += 0.08
        }

        if normalizedControlTokens(candidate.label).isSuperset(of: requestedTokens) {
            score += 0.12
        }

        return score
    }

    private func normalizedControlTokens(_ text: String) -> Set<String> {
        let stopwords: Set<String> = [
            "button", "field", "text", "input", "value", "required",
            "optional", "select", "choose", "click", "press", "open",
            "type", "axbutton", "axtextfield", "axtextarea", "axcombobox",
            "axpopupbutton", "axmenuitem", "axrow", "axcell", "menu", "item"
        ]

        return Set(
            normalizedControlPhrase(text)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count > 1 && !stopwords.contains($0) }
        )
    }

    private func normalizedControlPhrase(_ text: String) -> String {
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

    private func boolValue(of element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXValueAttribute as CFString,
            &value
        ) == .success,
              let value
        else {
            return nil
        }

        if let bool = value as? Bool {
            return bool
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? String {
            switch string.lowercased() {
            case "true", "yes", "1", "on", "checked":
                return true
            case "false", "no", "0", "off", "unchecked":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private func boolIntent(from value: String) -> Bool? {
        switch normalizedControlPhrase(value) {
        case "true", "yes", "y", "1", "on", "checked", "check", "accept", "agree", "enable", "enabled":
            return true
        case "false", "no", "n", "0", "off", "unchecked", "uncheck", "decline", "disable", "disabled":
            return false
        default:
            return nil
        }
    }

    private func computerUseCandidate(from candidate: AccessibleFormFieldCandidate) -> AccessibleComputerUseCandidate {
        AccessibleComputerUseCandidate(
            id: candidate.id,
            label: candidate.label,
            role: candidate.role,
            valuePreview: candidate.valuePreview,
            frame: candidate.frame,
            eventFrame: eventFrame(of: candidate.element),
            associatedLabels: candidate.associatedLabels,
            isSettable: candidate.isSettable,
            actionNames: actionNames(of: candidate.element),
            isInWebArea: candidate.isInWebArea,
            isInToolbar: candidate.isInToolbar,
            element: candidate.element
        )
    }

    private func childElements(of element: AXUIElement) -> [AXUIElement] {
        let attributes = [
            kAXChildrenAttribute as String,
            kAXContentsAttribute as String,
            kAXVisibleChildrenAttribute as String,
            kAXRowsAttribute as String,
            kAXColumnsAttribute as String
        ]

        var seen = Set<UInt>()
        return attributes.flatMap { attribute -> [AXUIElement] in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(
                element,
                attribute as CFString,
                &value
            ) == .success,
                  let value
            else {
                return []
            }

            let elements: [AXUIElement]
            if let array = value as? [AXUIElement] {
                elements = array
            } else if CFGetTypeID(value) == AXUIElementGetTypeID() {
                elements = [value as! AXUIElement]
            } else {
                elements = []
            }

            return elements.filter { child in
                let childID = CFHash(child)
                guard !seen.contains(childID) else { return false }
                seen.insert(childID)
                return true
            }
        }
    }

    private func label(for element: AXUIElement) -> String {
        [
            stringAttribute(kAXTitleAttribute, of: element),
            stringAttribute(kAXDescriptionAttribute, of: element),
            stringAttribute(kAXPlaceholderValueAttribute, of: element),
            stringAttribute(kAXHelpAttribute, of: element),
            stringAttribute(kAXIdentifierAttribute, of: element)
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        .first ?? ""
    }

    private func stringAttribute(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            attribute as CFString,
            &value
        ) == .success,
              let value
        else {
            return nil
        }
        return value as? String
    }

    private func boolAttribute(_ attribute: String, of element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            attribute as CFString,
            &value
        ) == .success,
              let value
        else {
            return nil
        }

        if let bool = value as? Bool {
            return bool
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private func computerUseStableFingerprint(
        role: String,
        label: String,
        title: String,
        placeholder: String,
        frameDescription: String?,
        path: String
    ) -> String {
        [
            role,
            normalizedControlPhrase(label),
            normalizedControlPhrase(title),
            normalizedControlPhrase(placeholder),
            frameDescription ?? "",
            path
        ]
        .joined(separator: "|")
    }

    private func compactVisibleText(
        nodes: [ComputerUseAccessibilityNode],
        textCandidates: [AccessibleTextCandidate]
    ) -> [String] {
        var seen = Set<String>()
        var values: [String] = []

        func append(_ text: String?) {
            guard let text = text?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty?
                .limited(to: 160)
            else {
                return
            }
            let normalized = text.lowercased()
            guard !seen.contains(normalized) else { return }
            seen.insert(normalized)
            values.append(text)
        }

        for node in nodes.prefix(240) where !node.isHidden {
            append(node.label)
            append(node.title)
            append(node.placeholder)
            append(node.valuePreview)
        }
        for candidate in textCandidates.prefix(120) {
            append(candidate.text)
        }
        return values
    }

    private func captureComputerUseScreenshot(
        marking markCandidates: [ComputerUseScreenshotAnnotator.Candidate] = []
    ) -> ComputerUseScreenshot? {
        let displayID = CGMainDisplayID()
        guard let capturedImage = CGDisplayCreateImage(displayID) else {
            return nil
        }

        // Downscale the Retina capture to screen-point resolution (capped at
        // 1728px on the longest side) so screenshot pixel coordinates match
        // the screen-point space that coordinate actions execute in. Any
        // residual scale is recorded so the loop can map provider coordinates
        // back to points before execution.
        let displayBounds = CGDisplayBounds(displayID)
        var targetWidth = max(displayBounds.width, 1)
        var targetHeight = max(displayBounds.height, 1)
        let maxLongestSide: CGFloat = 1728
        let longestSide = max(targetWidth, targetHeight)
        if longestSide > maxLongestSide {
            let shrink = maxLongestSide / longestSide
            targetWidth *= shrink
            targetHeight *= shrink
        }
        let coordinateScale = Double(targetWidth / max(displayBounds.width, 1))

        var image = Self.downscaledImage(
            capturedImage,
            width: Int(targetWidth.rounded()),
            height: Int(targetHeight.rounded())
        ) ?? capturedImage

        // Set-of-marks: numbered badges at interactive controls let providers
        // ground clicks by element id instead of raw pixel guessing.
        if !markCandidates.isEmpty {
            let marks = ComputerUseScreenshotAnnotator.marks(
                for: markCandidates,
                displayBounds: displayBounds,
                coordinateScale: coordinateScale,
                imageWidth: image.width,
                imageHeight: image.height
            )
            if let annotated = ComputerUseScreenshotAnnotator.annotate(image, marks: marks) {
                image = annotated
            }
        }

        let representation = NSBitmapImageRep(cgImage: image)
        let data = representation.representation(
            using: .jpeg,
            properties: [.compressionFactor: 0.58]
        ) ?? representation.representation(using: .png, properties: [:])

        guard let data else { return nil }
        let fileExtension = data.starts(with: [0xFF, 0xD8]) ? "jpg" : "png"
        let mimeType = fileExtension == "jpg" ? "image/jpeg" : "image/png"
        let url = ComputerUseTraceStore.writeScreenshot(
            data: data,
            fileExtension: fileExtension
        )
        let base64Data = data.count <= 1_200_000 ? data.base64EncodedString() : nil

        return ComputerUseScreenshot(
            path: url?.path,
            mimeType: mimeType,
            base64Data: base64Data,
            width: image.width,
            height: image.height,
            coordinateScale: coordinateScale
        )
    }

    private static func downscaledImage(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0,
              width < image.width || height < image.height
        else {
            return image
        }
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

struct AppContext: Equatable {
    let name: String?
    let bundleIdentifier: String?
    let processIdentifier: pid_t?
}

struct AccessibleFormFieldCandidate {
    let id: Int
    let label: String
    let role: String
    let valuePreview: String?
    let frame: CGRect?
    let associatedLabels: [String]
    let isSettable: Bool
    fileprivate let isInWebArea: Bool
    fileprivate let isInToolbar: Bool
    fileprivate let element: AXUIElement

    var hasUsableFrame: Bool {
        guard let frame else { return true }
        return frame.width > 0 && frame.height > 0
    }

    var descriptor: FormFieldCandidateDescriptor {
        FormFieldCandidateDescriptor(
            id: id,
            label: label,
            role: role,
            valuePreview: valuePreview,
            frameDescription: frame.map {
                "x:\(Int($0.minX)) y:\(Int($0.minY)) w:\(Int($0.width)) h:\(Int($0.height))"
            },
            nearbyText: associatedLabels,
            isSettable: isSettable
        )
    }
}

struct AccessibleComputerUseCandidate {
    let id: Int
    let label: String
    let role: String
    let valuePreview: String?
    let frame: CGRect?
    fileprivate let eventFrame: CGRect?
    let associatedLabels: [String]
    let isSettable: Bool
    let actionNames: [String]
    fileprivate let isInWebArea: Bool
    fileprivate let isInToolbar: Bool
    fileprivate let element: AXUIElement

    var hasUsableFrame: Bool {
        guard let frame else { return true }
        return frame.width > 0 && frame.height > 0
    }

    var descriptor: ComputerUseControlDescriptor {
        ComputerUseControlDescriptor(
            id: id,
            label: label,
            role: role,
            valuePreview: valuePreview,
            frameDescription: frame.map {
                "x:\(Int($0.minX)) y:\(Int($0.minY)) w:\(Int($0.width)) h:\(Int($0.height))"
            },
            nearbyText: associatedLabels,
            isSettable: isSettable,
            actions: actionNames
        )
    }
}

struct ComputerUseExecutionResult {
    let attemptedSteps: Int
    let completedSteps: Int
    let failedStep: ComputerUseStep?
}

private struct AccessibleTextCandidate {
    let text: String
    let frame: CGRect?
}

struct PasteboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]?

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        guard shouldCaptureContents(from: pasteboard) else {
            return PasteboardSnapshot(items: nil)
        }
        let items = pasteboard.pasteboardItems?.map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        } ?? []
        return PasteboardSnapshot(items: items)
    }

    func restore(to pasteboard: NSPasteboard) {
        guard let items else {
            pasteboard.clearContents()
            return
        }
        pasteboard.clearContents()
        let restoredItems = items.map { itemData in
            let item = NSPasteboardItem()
            for (type, data) in itemData {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }

    private static func shouldCaptureContents(from pasteboard: NSPasteboard) -> Bool {
        if #available(macOS 15.4, *) {
            switch pasteboard.accessBehavior {
            case .alwaysAllow:
                return true
            case .alwaysDeny, .ask, .default:
                return false
            @unknown default:
                return false
            }
        }
        return true
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }

    func limited(to limit: Int) -> String {
        guard count > limit else { return self }
        return String(prefix(limit))
    }

    func matchesValue(_ expected: String) -> Bool {
        guard !isEmpty, !expected.isEmpty else { return false }
        return self == expected
            || contains(expected)
            || expected.contains(self)
    }
}

private extension NSPasteboard.PasteboardType {
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let sourceBundleIdentifier = NSPasteboard.PasteboardType("org.nspasteboard.source")
}
