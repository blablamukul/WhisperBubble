import AppKit
@preconcurrency import ApplicationServices

@MainActor
final class AccessibilityBridge {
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
            bundleIdentifier: app?.bundleIdentifier
        )
    }

    func insert(_ text: String, submit: Bool = false) {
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

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            snapshot.restore(to: pasteboard)
        }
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

    private static func postReturn() {
        postKey(keyCode: 36, flags: [])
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
}

struct AppContext: Equatable {
    let name: String?
    let bundleIdentifier: String?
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
