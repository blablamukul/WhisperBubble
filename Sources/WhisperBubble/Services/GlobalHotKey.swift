import Carbon
import Foundation

final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var eventTap: CFMachPort?
    private var eventTapRunLoopSource: CFRunLoopSource?
    private var modifierOnlyKeyCode: UInt32?
    private var modifierOnlyModifier: UInt32?
    private var modifierOnlyIsDown = false
    private let onPress: () -> Void
    private let onRelease: (UInt32) -> Void

    init(
        keyCode: UInt32,
        modifiers: UInt32,
        identifier: UInt32 = 1,
        onPress: @escaping () -> Void,
        onRelease: @escaping (UInt32) -> Void
    ) throws {
        self.onPress = onPress
        self.onRelease = onRelease

        if HotKeyShortcut.isModifierOnly(keyCode: keyCode, modifiers: modifiers) {
            try installModifierOnlyTap(keyCode: keyCode, modifier: modifiers)
            return
        }

        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData else { return noErr }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                let kind = GetEventKind(event)
                if kind == UInt32(kEventHotKeyPressed) {
                    hotKey.onPress()
                } else if kind == UInt32(kEventHotKeyReleased) {
                    hotKey.onRelease(UInt32(GetCurrentKeyModifiers()))
                }
                return noErr
            },
            eventTypes.count,
            &eventTypes,
            selfPointer,
            &eventHandler
        )
        guard handlerStatus == noErr else {
            throw GlobalHotKeyError.handlerRegistrationFailed(handlerStatus)
        }

        let hotKeyID = EventHotKeyID(signature: Self.fourCharCode("WBPT"), id: identifier)
        let hotKeyStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            OptionBits(0),
            &hotKeyRef
        )
        guard hotKeyStatus == noErr else {
            unregister()
            throw GlobalHotKeyError.hotKeyRegistrationFailed(hotKeyStatus)
        }
    }

    private func installModifierOnlyTap(keyCode: UInt32, modifier: UInt32) throws {
        modifierOnlyKeyCode = keyCode
        modifierOnlyModifier = modifier

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
            callback: { _, type, event, userData in
                guard type == .flagsChanged,
                      let userData
                else {
                    return Unmanaged.passUnretained(event)
                }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                hotKey.handleFlagsChanged(event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: selfPointer
        ) else {
            throw GlobalHotKeyError.eventTapUnavailable
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw GlobalHotKeyError.eventTapUnavailable
        }

        eventTap = tap
        eventTapRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handleFlagsChanged(_ event: CGEvent) {
        guard let modifierOnlyKeyCode,
              let modifierOnlyModifier,
              UInt32(event.getIntegerValueField(.keyboardEventKeycode)) == modifierOnlyKeyCode
        else {
            return
        }

        let currentModifiers = HotKeyShortcut.carbonModifiers(from: event.flags)
        let isDown = currentModifiers & modifierOnlyModifier != 0
        if isDown && !modifierOnlyIsDown {
            modifierOnlyIsDown = true
            onPress()
        } else if !isDown && modifierOnlyIsDown {
            modifierOnlyIsDown = false
            onRelease(currentModifiers)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        if let eventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapRunLoopSource, .commonModes)
        }
        if let eventTap {
            CFMachPortInvalidate(eventTap)
        }
        hotKeyRef = nil
        eventHandler = nil
        eventTap = nil
        eventTapRunLoopSource = nil
        modifierOnlyKeyCode = nil
        modifierOnlyModifier = nil
        modifierOnlyIsDown = false
    }

    deinit {
        unregister()
    }

    private static func fourCharCode(_ string: String) -> OSType {
        string.utf8.reduce(0) { ($0 << 8) + OSType($1) }
    }
}

enum GlobalHotKeyError: LocalizedError, Equatable {
    case handlerRegistrationFailed(OSStatus)
    case hotKeyRegistrationFailed(OSStatus)
    case eventTapUnavailable

    var errorDescription: String? {
        switch self {
        case .handlerRegistrationFailed(let status):
            return "Shortcut event handler unavailable (OSStatus \(status))."
        case .hotKeyRegistrationFailed(let status):
            if status == eventHotKeyExistsErr {
                return "Shortcut unavailable - in use by another app."
            }
            return "Shortcut unavailable (OSStatus \(status))."
        case .eventTapUnavailable:
            return "Modifier-only shortcut unavailable - enable Input Monitoring for WhisperBubble."
        }
    }
}
