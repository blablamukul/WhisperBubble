import AppKit
import Combine
import QuartzCore
import SwiftUI

@MainActor
protocol BubblePresenting: AnyObject {
    func show(near frame: CGRect?, level: Double)
    func update(level: Double)
    func hide()
}

@MainActor
final class BubbleWindowController: BubblePresenting, ComputerUseActionVisualizing {
    private let model: WhisperBubbleModel
    private var window: NSWindow?
    private var anchorFrame: CGRect?
    private var attachment: BubbleAttachment = .freeFloating
    private var cancellables: Set<AnyCancellable> = []
    private var lastAppliedSize: CGSize = .zero
    private var lastAppliedFrame: CGRect = .zero
    private var glassEffectView: NSView?
    private let computerUseOverlay = ComputerUseActionOverlayController()

    init(model: WhisperBubbleModel) {
        self.model = model
        bindModel()
    }

    func show(near frame: CGRect?, level: Double) {
        anchorFrame = frame
        let window = ensureWindow()
        let size = currentBubbleSize()
        attachment = preferredAttachment(for: size)
        let frame = positionFrame(for: size)
        lastAppliedSize = size
        lastAppliedFrame = frame
        window.setFrame(frame, display: true)
        updateGlassCorner()
        updateInteractivity(for: model.mode)
        window.orderFrontRegardless()
    }

    func update(level: Double) {
        // The bubble stays anchored; voice level is rendered only inside the view.
    }

    func hide() {
        window?.orderOut(nil)
    }

    func beginComputerUseVisualization() {
        let sourceFrame = lastAppliedFrame == .zero ? window?.frame : lastAppliedFrame
        computerUseOverlay.begin(sourceFrame: sourceFrame)
    }

    func visualizeComputerUseActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) async {
        let sourceFrame = lastAppliedFrame == .zero ? window?.frame : lastAppliedFrame
        await computerUseOverlay.visualize(
            actions: actions,
            observation: observation,
            sourceFrame: sourceFrame
        )
    }

    func hideComputerUseVisualization() {
        computerUseOverlay.hide()
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let root = BubbleView(model: model)
        let hosting = NSHostingView(rootView: root)
        let initialSize = currentBubbleSize()
        let window = BubblePanel(
            contentRect: CGRect(origin: .zero, size: initialSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        if #available(macOS 26.0, *) {
            // Real Liquid Glass for a custom floating panel: NSGlassEffectView is
            // wired into the window-server backdrop, so it refracts the desktop
            // behind the bubble instead of falling back to flat frost the way a
            // SwiftUI .glassEffect does inside a transparent borderless window.
            let glass = NSGlassEffectView(frame: CGRect(origin: .zero, size: initialSize))
            glass.autoresizingMask = [.width, .height]
            hosting.frame = glass.bounds
            hosting.autoresizingMask = [.width, .height]
            glass.contentView = hosting
            glass.cornerRadius = initialSize.height / 2
            window.contentView = glass
            self.glassEffectView = glass
        } else {
            window.contentView = hosting
        }

        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = !isInteractive(mode: model.mode)
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.window = window
        return window
    }

    private func updateGlassCorner() {
        if #available(macOS 26.0, *), let glass = glassEffectView as? NSGlassEffectView {
            glass.cornerRadius = currentBubbleMetrics().cornerRadius
        }
    }

    private func bindModel() {
        model.$previewTranscript
            .combineLatest(model.$mode)
            .sink { [weak self] _, _ in
                self?.resizeWindowIfNeeded(animated: true)
            }
            .store(in: &cancellables)

        model.$mode
            .sink { [weak self] mode in
                self?.updateInteractivity(for: mode)
            }
            .store(in: &cancellables)

        model.$computerUseResult
            .sink { [weak self] _ in
                self?.resizeWindowIfNeeded(animated: true)
            }
            .store(in: &cancellables)
    }

    private func resizeWindowIfNeeded(animated: Bool) {
        guard let window, window.isVisible else { return }
        let size = currentBubbleSize()
        guard abs(size.width - lastAppliedSize.width) > 0.5
            || abs(size.height - lastAppliedSize.height) > 0.5
        else {
            return
        }

        lastAppliedSize = size
        let frame = positionFrame(for: size)
        lastAppliedFrame = frame
        apply(frame: frame, to: window, animated: animated)
    }

    private func currentBubbleSize() -> CGSize {
        currentBubbleMetrics().size
    }

    private func currentBubbleMetrics() -> BubbleMetrics {
        BubbleLayout.metrics(
            transcript: model.previewTranscript,
            mode: model.mode,
            resultLayoutUnits: model.computerUseResult?.layoutUnits ?? 0,
            resultDisplaySize: model.computerUseResult?.displaySpec?.size
        )
    }

    private func updateInteractivity(for mode: BubbleMode) {
        guard let window else { return }
        let isInteractive = isInteractive(mode: mode)
        window.ignoresMouseEvents = !isInteractive

        if isInteractive {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func isInteractive(mode: BubbleMode) -> Bool {
        mode == .editing
            || mode == .awaitingApproval
            || mode == .computerUseResult
            || mode.isComputerUseStatusMode
    }

    private func positionFrame(for bubbleSize: CGSize) -> CGRect {
        let screen = bestScreen()
        let visible = screen.visibleFrame

        let proposedOrigin: CGPoint
        if let anchorFrame {
            let x = anchorFrame.midX - bubbleSize.width / 2
            let y: CGFloat
            switch attachment {
            case .aboveAnchor:
                y = anchorFrame.maxY + 10
            case .belowAnchor:
                y = anchorFrame.minY - bubbleSize.height - 10
            case .freeFloating:
                y = lastAppliedFrame == .zero ? anchorFrame.maxY + 10 : lastAppliedFrame.minY
            }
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

    private func preferredAttachment(for bubbleSize: CGSize) -> BubbleAttachment {
        guard let anchorFrame else {
            return .freeFloating
        }

        let visible = bestScreen().visibleFrame
        let aboveY = anchorFrame.maxY + 10
        let topInset: CGFloat = 12

        if aboveY + bubbleSize.height <= visible.maxY - topInset {
            return .aboveAnchor
        }

        return .belowAnchor
    }

    private func apply(frame: CGRect, to window: NSWindow, animated: Bool) {
        guard animated else {
            window.setFrame(frame, display: true)
            updateGlassCorner()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            context.allowsImplicitAnimation = true
            window.animator().setFrame(frame, display: true)
            updateGlassCorner()
        }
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

private final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private enum BubbleAttachment {
    case aboveAnchor
    case belowAnchor
    case freeFloating
}
