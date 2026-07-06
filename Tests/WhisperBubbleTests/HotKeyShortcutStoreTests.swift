import AppKit
import Carbon
import XCTest
@testable import WhisperBubble

final class HotKeyShortcutStoreTests: XCTestCase {
    func testGlobalHotKeyEventsAreScopedToRegisteredIdentifier() {
        XCTAssertTrue(
            GlobalHotKey.shouldHandleHotKeyEvent(
                EventHotKeyID(signature: GlobalHotKey.eventSignature, id: 1),
                registeredIdentifier: 1
            )
        )
        XCTAssertFalse(
            GlobalHotKey.shouldHandleHotKeyEvent(
                EventHotKeyID(signature: GlobalHotKey.eventSignature, id: 2),
                registeredIdentifier: 1
            )
        )
        XCTAssertFalse(
            GlobalHotKey.shouldHandleHotKeyEvent(
                EventHotKeyID(signature: OSType(0x58585858), id: 1),
                registeredIdentifier: 1
            )
        )
    }

    func testGlobalHotKeyIgnoresSiblingEventsWithoutConsumingThem() {
        XCTAssertEqual(
            GlobalHotKey.eventHandlerStatus(
                for: EventHotKeyID(signature: GlobalHotKey.eventSignature, id: 1),
                registeredIdentifier: 1
            ),
            GlobalHotKey.handledStatus
        )
        XCTAssertEqual(
            GlobalHotKey.eventHandlerStatus(
                for: EventHotKeyID(signature: GlobalHotKey.eventSignature, id: 2),
                registeredIdentifier: 1
            ),
            GlobalHotKey.ignoredStatus
        )
        XCTAssertEqual(
            GlobalHotKey.eventHandlerStatus(
                for: EventHotKeyID(signature: OSType(0x58585858), id: 1),
                registeredIdentifier: 1
            ),
            GlobalHotKey.ignoredStatus
        )
    }

    func testModifierOnlyShortcutsDisplayWithoutDuplicatingModifierName() {
        let shortcut = HotKeyShortcut(
            keyCode: UInt32(kVK_RightCommand),
            modifiers: UInt32(cmdKey),
            keyName: "Right Command"
        )

        XCTAssertTrue(shortcut.isModifierOnly)
        XCTAssertEqual(shortcut.displayName, "Right Command")
    }

    func testCapturesRightCommandAsModifierOnlyShortcut() {
        let event = NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: UInt16(kVK_RightCommand)
        )

        let shortcut = event.flatMap(HotKeyShortcut.from(event:))
        XCTAssertEqual(shortcut?.keyCode, UInt32(kVK_RightCommand))
        XCTAssertEqual(shortcut?.modifiers, UInt32(cmdKey))
        XCTAssertEqual(shortcut?.displayName, "Right Command")
    }

    func testCapturesFunctionKeyAsModifierOnlyShortcut() {
        let event = NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: [.function],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: UInt16(kVK_Function)
        )

        let shortcut = event.flatMap(HotKeyShortcut.from(event:))
        XCTAssertEqual(shortcut?.keyCode, UInt32(kVK_Function))
        XCTAssertEqual(shortcut?.modifiers, HotKeyShortcut.functionModifier)
        XCTAssertEqual(shortcut?.displayName, "Fn")
    }

    func testAskShortcutStoreRoundTripsAndClearsOptionalShortcut() {
        defer {
            AskHotKeyShortcutStore.remove()
        }

        AskHotKeyShortcutStore.remove()
        XCTAssertNil(AskHotKeyShortcutStore.load())

        let shortcut = HotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_A),
            modifiers: UInt32(cmdKey | shiftKey),
            keyName: "A"
        )
        AskHotKeyShortcutStore.save(shortcut)

        XCTAssertEqual(AskHotKeyShortcutStore.load(), shortcut)

        AskHotKeyShortcutStore.remove()
        XCTAssertNil(AskHotKeyShortcutStore.load())
    }
}
