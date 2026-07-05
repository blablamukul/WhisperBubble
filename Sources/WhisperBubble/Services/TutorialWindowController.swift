import AppKit
import SwiftUI

@MainActor
final class TutorialWindowController {
    private let model: WhisperBubbleModel
    private var window: NSWindow?
    private var closeDelegate: TutorialWindowCloseDelegate?

    init(model: WhisperBubbleModel) {
        self.model = model
    }

    func show() {
        let window = ensureWindow()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        closeDelegate?.shouldNotifyClose = false
        window?.close()
        window = nil
        closeDelegate = nil
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }

        let hostingController = NSHostingController(rootView: TutorialView(model: model))
        let window = NSWindow(contentViewController: hostingController)
        window.title = "WhisperBubble Tutorial"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 420, height: 280))
        let closeDelegate = TutorialWindowCloseDelegate { [weak model] in
            model?.dismissTutorial()
        }
        window.delegate = closeDelegate
        self.closeDelegate = closeDelegate
        self.window = window
        return window
    }
}

@MainActor
private final class TutorialWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void
    var shouldNotifyClose = true

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        if shouldNotifyClose {
            onClose()
        }
    }
}
