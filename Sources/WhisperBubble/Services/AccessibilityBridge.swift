import AppKit
@preconcurrency import ApplicationServices
import OSLog

private let accessibilityLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "Accessibility"
)

@MainActor
final class AccessibilityBridge {
    private let formSnapshotMaxDepth = 22
    private let formSnapshotMaxVisited = 5_000
    private let formSnapshotTextLimit = 240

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
        let root = focusedWindow(in: appElement) ?? focusedElement() ?? appElement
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
            return candidate.isSettable
        }) else {
            return false
        }

        for assignment in mappedAssignments {
            guard let candidate = byID[assignment.fieldID],
                  AXUIElementSetAttributeValue(
                    candidate.element,
                    kAXValueAttribute as CFString,
                    assignment.value as CFTypeRef
                  ) == .success
            else {
                return false
            }
        }

        return true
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

    func hasFocusedTextTarget() -> Bool {
        guard let element = focusedElement() else { return false }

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

    func selectedTextUsingClipboardFallback() async -> String? {
        if let selectedText = selectedText() {
            return selectedText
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
        guard !text.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        postCommandV()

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

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            snapshot.restore(to: pasteboard)
        }
    }

    func moveToNextField() {
        Self.postTab()
    }

    func moveToPreviousField() {
        Self.postShiftTab()
    }

    func clearFocusedField() {
        guard hasFocusedTextTarget() else { return }

        if let element = focusedElement() {
            var isSettable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(
                element,
                kAXValueAttribute as CFString,
                &isSettable
            ) == .success,
               isSettable.boolValue,
               AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, "" as CFTypeRef) == .success {
                return
            }
        }

        postCommandA()
        Self.postDelete()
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
                pasteboard.clearContents()
                pasteboard.setString(value, forType: .string)
                self?.postCommandV()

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

    func activateApplication(processIdentifier: pid_t) {
        NSRunningApplication(processIdentifier: processIdentifier)?
            .activate(options: [.activateIgnoringOtherApps])
    }

    func copyToClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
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
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyDown?.flags = flags
        keyUp?.flags = flags
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }

    private var textEntryRoles: Set<String> {
        [
            kAXTextAreaRole as String,
            kAXTextFieldRole as String,
            kAXComboBoxRole as String
        ]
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

    private func scopedFormFields(_ fields: [AccessibleFormFieldCandidate]) -> [AccessibleFormFieldCandidate] {
        let pageFields = fields.filter(\.isInWebArea)
        if !pageFields.isEmpty {
            return pageFields
        }

        let nonChromeFields = fields.filter { !isLikelyBrowserLocationField($0) }
        let nonToolbarFields = nonChromeFields.filter { !$0.isInToolbar }
        return nonToolbarFields.isEmpty ? nonChromeFields : nonToolbarFields
    }

    private func isLikelyBrowserLocationField(_ candidate: AccessibleFormFieldCandidate) -> Bool {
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

private struct AccessibleTextCandidate {
    let text: String
    let frame: CGRect?
}

private struct PasteboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let items = pasteboard.pasteboardItems?.map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        } ?? []
        return PasteboardSnapshot(items: items)
    }

    func restore(to pasteboard: NSPasteboard) {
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
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
