import AppKit
import SwiftUI

@MainActor
protocol BubblePresenting: AnyObject {
    func show(near frame: CGRect?, level: Double)
    func update(level: Double)
    func hide()
}

@MainActor
final class BubbleWindowController: BubblePresenting {
    private let model: WhisperBubbleModel
    private var window: NSWindow?
    private var anchorFrame: CGRect?
    private let bubbleSize = CGSize(width: 252, height: 58)

    init(model: WhisperBubbleModel) {
        self.model = model
    }

    func show(near frame: CGRect?, level: Double) {
        anchorFrame = frame
        let window = ensureWindow()
        window.setFrame(positionFrame(), display: true)
        window.orderFrontRegardless()
    }

    func update(level: Double) {
        // The bubble stays anchored; voice level is rendered only inside the view.
    }

    func hide() {
        window?.orderOut(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let root = BubbleView(model: model)
        let hosting = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: bubbleSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.window = window
        return window
    }

    private func positionFrame() -> CGRect {
        let screen = bestScreen()
        let visible = screen.visibleFrame

        let proposedOrigin: CGPoint
        if let anchorFrame {
            let x = anchorFrame.midX - bubbleSize.width / 2
            let aboveY = anchorFrame.maxY + 10
            let belowY = anchorFrame.minY - bubbleSize.height - 10
            let y = aboveY + bubbleSize.height < visible.maxY ? aboveY : belowY
            proposedOrigin = CGPoint(x: x, y: y)
        } else {
            let mouse = NSEvent.mouseLocation
            proposedOrigin = CGPoint(
                x: mouse.x - bubbleSize.width / 2,
                y: mouse.y + 14
            )
        }

        let x = min(max(proposedOrigin.x, visible.minX + 12), visible.maxX - bubbleSize.width - 12)
        let y = min(max(proposedOrigin.y, visible.minY + 12), visible.maxY - bubbleSize.height - 12)
        return CGRect(origin: CGPoint(x: x, y: y), size: bubbleSize)
    }

    private func bestScreen() -> NSScreen {
        if let anchorFrame,
           let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorFrame) }) {
            return screen
        }

        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
