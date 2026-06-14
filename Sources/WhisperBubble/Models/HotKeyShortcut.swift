import AppKit
import Carbon
import Foundation

struct HotKeyShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyName: String

    static let `default` = HotKeyShortcut(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | optionKey),
        keyName: "Space"
    )

    var displayName: String {
        var parts: [String] = []
        if modifiers & UInt32(cmdKey) != 0 {
            parts.append("Command")
        }
        if modifiers & UInt32(controlKey) != 0 {
            parts.append("Control")
        }
        if modifiers & UInt32(optionKey) != 0 {
            parts.append("Option")
        }
        if modifiers & UInt32(shiftKey) != 0 {
            parts.append("Shift")
        }
        parts.append(keyName)
        return parts.joined(separator: " ")
    }

    var reviewModifierName: String {
        modifiers & UInt32(optionKey) == 0 ? "Option" : "Shift"
    }

    func isReviewModifierHeld(in releaseModifiers: UInt32) -> Bool {
        let reviewModifier = modifiers & UInt32(optionKey) == 0
            ? UInt32(optionKey)
            : UInt32(shiftKey)
        return releaseModifiers & reviewModifier != 0
    }

    static func from(event: NSEvent) -> HotKeyShortcut? {
        guard event.keyCode != UInt16(kVK_Escape) else { return nil }

        let modifiers = carbonModifiers(from: event.modifierFlags)
        guard modifiers != 0 else { return nil }

        return HotKeyShortcut(
            keyCode: UInt32(event.keyCode),
            modifiers: modifiers,
            keyName: keyName(for: event)
        )
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) {
            modifiers |= UInt32(cmdKey)
        }
        if flags.contains(.control) {
            modifiers |= UInt32(controlKey)
        }
        if flags.contains(.option) {
            modifiers |= UInt32(optionKey)
        }
        if flags.contains(.shift) {
            modifiers |= UInt32(shiftKey)
        }
        return modifiers
    }

    private static func keyName(for event: NSEvent) -> String {
        let code = Int(event.keyCode)
        if let functionName = functionKeyNames[code] {
            return functionName
        }

        switch code {
        case kVK_Space:
            return "Space"
        case kVK_Return:
            return "Return"
        case kVK_Tab:
            return "Tab"
        case kVK_Delete:
            return "Delete"
        case kVK_ForwardDelete:
            return "Forward Delete"
        case kVK_LeftArrow:
            return "Left Arrow"
        case kVK_RightArrow:
            return "Right Arrow"
        case kVK_UpArrow:
            return "Up Arrow"
        case kVK_DownArrow:
            return "Down Arrow"
        case kVK_Home:
            return "Home"
        case kVK_End:
            return "End"
        case kVK_PageUp:
            return "Page Up"
        case kVK_PageDown:
            return "Page Down"
        default:
            let characters = event.charactersIgnoringModifiers?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let characters, !characters.isEmpty {
                return characters.uppercased()
            }
            return "Key \(event.keyCode)"
        }
    }

    private static let functionKeyNames: [Int: String] = [
        kVK_F1: "F1",
        kVK_F2: "F2",
        kVK_F3: "F3",
        kVK_F4: "F4",
        kVK_F5: "F5",
        kVK_F6: "F6",
        kVK_F7: "F7",
        kVK_F8: "F8",
        kVK_F9: "F9",
        kVK_F10: "F10",
        kVK_F11: "F11",
        kVK_F12: "F12",
        kVK_F13: "F13",
        kVK_F14: "F14",
        kVK_F15: "F15",
        kVK_F16: "F16",
        kVK_F17: "F17",
        kVK_F18: "F18",
        kVK_F19: "F19",
        kVK_F20: "F20"
    ]
}

enum HotKeyShortcutStore {
    private static let keyCodeKey = "WhisperBubble.shortcut.keyCode"
    private static let modifiersKey = "WhisperBubble.shortcut.modifiers"
    private static let keyNameKey = "WhisperBubble.shortcut.keyName"

    static func load() -> HotKeyShortcut {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: keyCodeKey) != nil,
              defaults.object(forKey: modifiersKey) != nil
        else {
            return .default
        }

        let keyCode = UInt32(defaults.integer(forKey: keyCodeKey))
        let modifiers = UInt32(defaults.integer(forKey: modifiersKey))
        let keyName = defaults.string(forKey: keyNameKey) ?? "Key \(keyCode)"

        guard modifiers != 0 else { return .default }
        return HotKeyShortcut(keyCode: keyCode, modifiers: modifiers, keyName: keyName)
    }

    static func save(_ shortcut: HotKeyShortcut) {
        let defaults = UserDefaults.standard
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(Int(shortcut.modifiers), forKey: modifiersKey)
        defaults.set(shortcut.keyName, forKey: keyNameKey)
    }
}
