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
    private var lastActivationMode: BubbleMode?
    private var hostingView: NSHostingView<BubbleView>?
    private var glassEffectView: NSView?
    private var windowSurface: BubbleWindowSurface = .swiftUISurface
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
        updateGlassCorner(animated: false)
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

        let initialSize = currentBubbleSize()
        let window = BubblePanel(
            contentRect: CGRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        installSurface(in: window, size: initialSize)

        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = !BubbleWindowInteractivity.policy(for: model.mode).acceptsMouseEvents
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.window = window
        return window
    }

    private func ensureHostingView(size: CGSize) -> NSHostingView<BubbleView> {
        if let hostingView {
            hostingView.frame = CGRect(origin: .zero, size: size)
            return hostingView
        }

        let hosting = NSHostingView(rootView: BubbleView(model: model))
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        hostingView = hosting
        return hosting
    }

    private func installSurface(in window: NSWindow, size: CGSize) {
        let hosting = ensureHostingView(size: size)
        let nextSurface = desiredWindowSurface()
        windowSurface = nextSurface

        switch nextSurface {
        case .windowGlass:
            if #available(macOS 26.0, *) {
                let glass = (glassEffectView as? NSGlassEffectView)
                    ?? NSGlassEffectView(frame: CGRect(origin: .zero, size: size))
                glass.frame = CGRect(origin: .zero, size: size)
                glass.autoresizingMask = [.width, .height]
                hosting.frame = glass.bounds
                glass.contentView = hosting
                glass.cornerRadius = currentBubbleMetrics().cornerRadius
                window.contentView = glass
                glassEffectView = glass
            } else {
                glassEffectView = nil
                window.contentView = hosting
            }
        case .swiftUISurface:
            if #available(macOS 26.0, *), let glass = glassEffectView as? NSGlassEffectView {
                glass.contentView = nil
            }
            glassEffectView = nil
            hosting.frame = CGRect(origin: .zero, size: size)
            window.contentView = hosting
        }
    }

    private func desiredWindowSurface() -> BubbleWindowSurface {
        let supportsWindowGlass: Bool
        if #available(macOS 26.0, *) {
            supportsWindowGlass = true
        } else {
            supportsWindowGlass = false
        }
        return BubbleSurfacePolicy.windowSurface(
            supportsWindowGlass: supportsWindowGlass,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        )
    }

    private func refreshSurfaceForAccessibilityChange() {
        guard let window else { return }
        let nextSurface = desiredWindowSurface()
        guard nextSurface != windowSurface else { return }

        let size = lastAppliedSize == .zero ? currentBubbleSize() : lastAppliedSize
        installSurface(in: window, size: size)
        updateGlassCorner(animated: false)
        window.displayIfNeeded()
    }

    private func updateGlassCorner(animated: Bool) {
        if #available(macOS 26.0, *), let glass = glassEffectView as? NSGlassEffectView {
            let cornerRadius = currentBubbleMetrics().cornerRadius
            if animated {
                glass.animator().cornerRadius = cornerRadius
            } else {
                glass.cornerRadius = cornerRadius
            }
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

        model.$resultPresentation
            .sink { [weak self] _ in
                self?.resizeWindowIfNeeded(animated: true)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(
            for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        )
        .sink { [weak self] _ in
            Task { @MainActor in
                self?.refreshSurfaceForAccessibilityChange()
            }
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
            resultLayoutUnits: model.resultPresentation?.layoutUnits ?? 0,
            resultDisplaySize: model.resultPresentation?.displaySpec?.size
        )
    }

    private func updateInteractivity(for mode: BubbleMode) {
        guard let window else { return }
        let policy = BubbleWindowInteractivity.policy(for: mode)
        window.ignoresMouseEvents = !policy.acceptsMouseEvents

        if policy.activatesApp {
            guard lastActivationMode != mode else { return }
            lastActivationMode = mode
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            lastActivationMode = nil
        }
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
            updateGlassCorner(animated: false)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            context.allowsImplicitAnimation = true
            window.animator().setFrame(frame, display: true)
            updateGlassCorner(animated: true)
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
