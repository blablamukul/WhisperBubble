import AppKit
import SwiftUI

@main
struct WhisperBubbleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("WhisperBubble", systemImage: "waveform") {
            MenuView(model: appDelegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = WhisperBubbleModel()

    private var hotKey: GlobalHotKey?
    private var bubbleWindow: BubbleWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let bubbleWindow = BubbleWindowController(model: model)
        self.bubbleWindow = bubbleWindow

        model.bubblePresenter = bubbleWindow
        model.computerUseActionVisualizer = bubbleWindow
        model.onShortcutChanged = { [weak self] shortcut in
            self?.registerHotKey(shortcut)
        }
        model.onShortcutRecordingChanged = { [weak self] isRecording in
            if isRecording {
                self?.hotKey?.unregister()
                self?.hotKey = nil
            } else {
                self?.registerHotKey(self?.model.shortcut ?? .default)
            }
        }
        model.accessibilityBridge.promptForAccessibilityIfNeeded()
        model.prepare()

        registerHotKey(model.shortcut)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey?.unregister()
        model.shutdown()
    }

    private func registerHotKey(_ shortcut: HotKeyShortcut) {
        hotKey?.unregister()
        hotKey = GlobalHotKey(
            keyCode: shortcut.keyCode,
            modifiers: shortcut.modifiers,
            onPress: { [weak model] in model?.beginPushToTalk() },
            onRelease: { [weak model] releaseModifiers in
                model?.endPushToTalk(releaseModifiers: releaseModifiers)
            }
        )
    }
}
