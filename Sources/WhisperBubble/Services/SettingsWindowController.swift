import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private let model: WhisperBubbleModel
    private var window: NSWindow?

    init(model: WhisperBubbleModel) {
        self.model = model
    }

    func show() {
        let window = ensureWindow()
        if !window.isVisible {
            window.center()
        }
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
        window = nil
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }

        let hostingController = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: hostingController)
        window.title = "WhisperBubble Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 620, height: 620))
        window.minSize = NSSize(width: 520, height: 480)
        self.window = window
        return window
    }
}
