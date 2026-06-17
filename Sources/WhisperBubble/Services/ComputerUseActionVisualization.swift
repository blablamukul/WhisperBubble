import AppKit
import SwiftUI

@MainActor
protocol ComputerUseActionVisualizing: AnyObject {
    func beginComputerUseVisualization()

    func visualizeComputerUseActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) async

    func hideComputerUseVisualization()
}

enum ComputerUseVisualSurfaceRouting {
    static func shouldShowNativeStatusPanel(
        adapter: ComputerUseAdapterIndicator?,
        appContext: AppContext?
    ) -> Bool {
        true
    }

    static func shouldUseNativeActionOverlay(
        adapter: ComputerUseAdapterIndicator?,
        appContext: AppContext?
    ) -> Bool {
        !isChromeAdapterBacked(adapter: adapter, appContext: appContext)
    }

    static func isChromeAdapterBacked(
        adapter: ComputerUseAdapterIndicator?,
        appContext: AppContext?
    ) -> Bool {
        adapter == .chromeExtension || isChromeApp(bundleIdentifier: appContext?.bundleIdentifier)
    }

    private static func isChromeApp(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == "com.google.Chrome"
            || bundleIdentifier == "com.google.Chrome.canary"
            || bundleIdentifier.contains("Chromium")
    }
}

enum ComputerUseVisualActionKind: String, Equatable {
    case click
    case textEntry
    case focus
    case scroll
    case drag
    case pointer
}

struct ComputerUseVisualEvent: Identifiable, Equatable {
    let id = UUID()
    let kind: ComputerUseVisualActionKind
    let actionName: String
    let label: String
    let textPreview: String
    let sourceFrame: CGRect?
    let targetFrame: CGRect?
    let targetPoint: CGPoint?

    func with(sourceFrame: CGRect?) -> ComputerUseVisualEvent {
        ComputerUseVisualEvent(
            kind: kind,
            actionName: actionName,
            label: label,
            textPreview: textPreview,
            sourceFrame: sourceFrame,
            targetFrame: targetFrame,
            targetPoint: targetPoint
        )
    }
}

@MainActor
final class ComputerUseActionOverlayModel: ObservableObject {
    @Published var desktopFrame: CGRect = .zero
    @Published var event: ComputerUseVisualEvent?
    @Published var sessionBubblePosition: CGPoint?
}

@MainActor
enum ComputerUseVisualTargetResolver {
    static func events(
        for actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation,
        sourceFrame: CGRect?
    ) -> [ComputerUseVisualEvent] {
        actions.indices.compactMap { index in
            let action = actions[index]
            let nextAction = actions.indices.contains(index + 1) ? actions[index + 1] : nil
            return event(for: action, nextAction: nextAction, observation: observation, sourceFrame: sourceFrame)
        }
    }

    private static func event(
        for action: ComputerUseAgentAction,
        nextAction: ComputerUseAgentAction?,
        observation: ComputerUseObservation,
        sourceFrame: CGRect?
    ) -> ComputerUseVisualEvent? {
        switch action.normalizedAction {
        case "wait", "observe", "screenshot", "navigate":
            return nil
        default:
            break
        }

        let target = targetDescriptor(for: action, observation: observation)
        let targetFrame = target?.frame
        let targetPoint = targetFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
            ?? coordinatePoint(for: action)

        guard targetFrame != nil || targetPoint != nil else {
            return nil
        }

        let textLike = target?.isTextLike == true
        let followedByTextEntry = nextAction?.elementID != 0
            && nextAction?.elementID == action.elementID
            && ["type", "set_value", "press_key"].contains(nextAction?.normalizedAction ?? "")
        let kind = visualKind(
            for: action,
            targetIsTextLike: textLike,
            followedByTextEntry: followedByTextEntry
        )

        return ComputerUseVisualEvent(
            kind: kind,
            actionName: action.normalizedAction,
            label: action.label.visualNonBlank ?? target?.label.visualNonBlank ?? action.previewLine,
            textPreview: action.primaryText.visualNonBlank ?? "",
            sourceFrame: sourceFrame,
            targetFrame: targetFrame,
            targetPoint: targetPoint
        )
    }

    private static func visualKind(
        for action: ComputerUseAgentAction,
        targetIsTextLike: Bool,
        followedByTextEntry: Bool
    ) -> ComputerUseVisualActionKind {
        switch action.normalizedAction {
        case "type", "set_value", "select":
            return .textEntry
        case "focus":
            return targetIsTextLike ? .textEntry : .focus
        case "click", "double_click":
            return targetIsTextLike || followedByTextEntry ? .textEntry : .click
        case "scroll":
            return .scroll
        case "drag":
            return .drag
        default:
            return .pointer
        }
    }

    private static func targetDescriptor(
        for action: ComputerUseAgentAction,
        observation: ComputerUseObservation
    ) -> VisualTargetDescriptor? {
        guard action.elementID > 0 else { return nil }

        if let control = observation.controls.first(where: { $0.id == action.elementID }) {
            return VisualTargetDescriptor(
                label: control.label,
                role: control.role,
                isSettable: control.isSettable,
                frame: parseFrame(control.frameDescription)
            )
        }

        if let node = observation.nodes.first(where: { $0.id == action.elementID }) {
            return VisualTargetDescriptor(
                label: node.label.visualNonBlank ?? node.title.visualNonBlank ?? node.placeholder,
                role: node.role,
                isSettable: node.isSettable,
                frame: parseFrame(node.frameDescription)
            )
        }

        return nil
    }

    private static func parseFrame(_ frameDescription: String?) -> CGRect? {
        guard let frameDescription else { return nil }
        let pattern = #"x:\s*(-?\d+)\s+y:\s*(-?\d+)\s+w:\s*(\d+)\s+h:\s*(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(frameDescription.startIndex..<frameDescription.endIndex, in: frameDescription)
        guard let match = regex.firstMatch(in: frameDescription, range: range),
              let xRange = Range(match.range(at: 1), in: frameDescription),
              let yRange = Range(match.range(at: 2), in: frameDescription),
              let widthRange = Range(match.range(at: 3), in: frameDescription),
              let heightRange = Range(match.range(at: 4), in: frameDescription),
              let x = Double(frameDescription[xRange]),
              let y = Double(frameDescription[yRange]),
              let width = Double(frameDescription[widthRange]),
              let height = Double(frameDescription[heightRange]),
              width > 0,
              height > 0
        else {
            return nil
        }

        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func coordinatePoint(for action: ComputerUseAgentAction) -> CGPoint? {
        guard action.hasCoordinates else { return nil }
        let desktopFrame = NSScreen.computerUseDesktopFrame
        guard !desktopFrame.isNull else {
            return CGPoint(x: action.x, y: action.y)
        }

        // Coordinate computer-use actions are posted through CGEvent, whose
        // display coordinates match the screenshot/top-left axis. Overlay
        // windows use AppKit's bottom-left screen axis.
        return CGPoint(x: action.x, y: desktopFrame.maxY - action.y)
    }

    private struct VisualTargetDescriptor {
        let label: String
        let role: String
        let isSettable: Bool
        let frame: CGRect?

        var isTextLike: Bool {
            if isSettable { return true }
            let normalized = role.lowercased()
            return normalized.contains("text")
                || normalized.contains("field")
                || normalized.contains("search")
                || normalized.contains("combo")
                || normalized.contains("edit")
        }
    }
}

@MainActor
final class ComputerUseActionOverlayController {
    private let model = ComputerUseActionOverlayModel()
    private var window: NSPanel?
    private var sessionBubbleScreenPoint: CGPoint?

    func begin(sourceFrame: CGRect?) {
        let desktopFrame = NSScreen.computerUseDesktopFrame
        guard !desktopFrame.isNull, desktopFrame.width > 0, desktopFrame.height > 0 else { return }

        let window = ensureWindow(desktopFrame: desktopFrame)
        model.desktopFrame = desktopFrame
        window.setFrame(desktopFrame, display: true)
        window.orderFrontRegardless()

        let source = initialBubblePoint(sourceFrame: sourceFrame, desktopFrame: desktopFrame)
        sessionBubbleScreenPoint = source
        model.sessionBubblePosition = localPoint(source, in: desktopFrame)
    }

    func visualize(
        actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation,
        sourceFrame: CGRect?
    ) async {
        if sessionBubbleScreenPoint == nil {
            begin(sourceFrame: sourceFrame)
        }

        let events = ComputerUseVisualTargetResolver.events(
            for: actions,
            observation: observation,
            sourceFrame: sourceFrameForCurrentBubble(fallback: sourceFrame)
        )
        guard !events.isEmpty else { return }

        let desktopFrame = NSScreen.computerUseDesktopFrame
        guard !desktopFrame.isNull, desktopFrame.width > 0, desktopFrame.height > 0 else { return }

        let window = ensureWindow(desktopFrame: desktopFrame)
        model.desktopFrame = desktopFrame
        window.setFrame(desktopFrame, display: true)
        window.orderFrontRegardless()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for event in events {
            if Task.isCancelled { break }
            let source = sourceFrameForCurrentBubble(fallback: event.sourceFrame)
            let event = event.with(sourceFrame: source)
            model.event = event
            model.sessionBubblePosition = nil
            let duration: UInt64 = reduceMotion ? 140_000_000 : duration(for: event)
            try? await Task.sleep(nanoseconds: duration)
            let destination = destinationPoint(for: event, desktopFrame: desktopFrame)
            sessionBubbleScreenPoint = destination
            model.sessionBubblePosition = localPoint(destination, in: desktopFrame)
        }

        model.event = nil
    }

    func hide() {
        model.event = nil
        model.sessionBubblePosition = nil
        sessionBubbleScreenPoint = nil
        window?.orderOut(nil)
    }

    private func ensureWindow(desktopFrame: CGRect) -> NSPanel {
        if let window { return window }

        let hostingView = NSHostingView(rootView: ComputerUseActionOverlayView(model: model))
        hostingView.frame = CGRect(origin: .zero, size: desktopFrame.size)
        hostingView.autoresizingMask = [.width, .height]

        let panel = NSPanel(
            contentRect: desktopFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hostingView
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.window = panel
        return panel
    }

    private func duration(for event: ComputerUseVisualEvent) -> UInt64 {
        switch event.kind {
        case .textEntry:
            return event.textPreview.isEmpty ? 1_050_000_000 : 1_240_000_000
        case .click:
            return 1_020_000_000
        case .focus, .pointer:
            return 940_000_000
        case .scroll, .drag:
            return 980_000_000
        }
    }

    private func initialBubblePoint(sourceFrame: CGRect?, desktopFrame: CGRect) -> CGPoint {
        if let sourceFrame,
           sourceFrame != .zero {
            return clamp(
                CGPoint(x: sourceFrame.midX, y: sourceFrame.midY),
                to: desktopFrame,
                inset: 28
            )
        }

        return clamp(NSEvent.mouseLocation, to: desktopFrame, inset: 28)
    }

    private func sourceFrameForCurrentBubble(fallback: CGRect?) -> CGRect? {
        if let sessionBubbleScreenPoint {
            return CGRect(
                x: sessionBubbleScreenPoint.x - 16,
                y: sessionBubbleScreenPoint.y - 16,
                width: 32,
                height: 32
            )
        }
        return fallback
    }

    private func destinationPoint(
        for event: ComputerUseVisualEvent,
        desktopFrame: CGRect
    ) -> CGPoint {
        let targetFrame = event.targetFrame
        let targetPoint = event.targetPoint
            ?? targetFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
            ?? sessionBubbleScreenPoint
            ?? initialBubblePoint(sourceFrame: event.sourceFrame, desktopFrame: desktopFrame)

        let destination: CGPoint
        switch event.kind {
        case .textEntry:
            if let targetFrame {
                destination = CGPoint(x: targetFrame.midX, y: targetFrame.maxY + 42)
            } else {
                destination = CGPoint(x: targetPoint.x, y: targetPoint.y + 42)
            }
        case .click, .focus, .pointer:
            destination = CGPoint(x: targetPoint.x - 36, y: targetPoint.y + 36)
        case .scroll, .drag:
            destination = CGPoint(x: targetPoint.x - 42, y: targetPoint.y + 42)
        }

        return clamp(destination, to: desktopFrame, inset: 28)
    }

    private func localPoint(_ point: CGPoint, in desktopFrame: CGRect) -> CGPoint {
        CGPoint(
            x: point.x - desktopFrame.minX,
            y: desktopFrame.maxY - point.y
        )
    }

    private func clamp(_ point: CGPoint, to frame: CGRect, inset: CGFloat) -> CGPoint {
        CGPoint(
            x: min(max(point.x, frame.minX + inset), frame.maxX - inset),
            y: min(max(point.y, frame.minY + inset), frame.maxY - inset)
        )
    }
}

struct ComputerUseActionOverlayView: View {
    @ObservedObject var model: ComputerUseActionOverlayModel

    var body: some View {
        ZStack {
            if let sessionBubblePosition = model.sessionBubblePosition,
               model.event == nil {
                ComputerUseActionAmbientBubbleView(point: sessionBubblePosition)
                    .transition(.opacity.combined(with: .scale(scale: 0.82)))
            }

            if let event = model.event {
                ComputerUseActionOverlayEventView(
                    event: event,
                    desktopFrame: model.desktopFrame,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                )
                .id(event.id)
                .transition(.opacity)
            }
        }
        .frame(width: model.desktopFrame.width, height: model.desktopFrame.height)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.12), value: model.event?.id)
        .animation(.easeOut(duration: 0.18), value: model.sessionBubblePosition)
    }
}

private struct ComputerUseActionAmbientBubbleView: View {
    let point: CGPoint

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let time = context.date.timeIntervalSinceReferenceDate
            let offset = reduced
                ? .zero
                : CGSize(
                    width: cos(time * 1.1) * 9 + sin(time * 0.72) * 4,
                    height: sin(time * 1.35) * 7 + cos(time * 0.58) * 3
                )

            ComputerUseGlassActorView(
                kind: .pointer,
                width: 32,
                height: 32,
                cornerRadius: 16,
                morphProgress: 0,
                isPressed: false,
                isActive: true
            )
                .opacity(0.95)
                .position(x: point.x + offset.width, y: point.y + offset.height)
        }
    }
}

private struct ComputerUseActionOverlayEventView: View {
    let event: ComputerUseVisualEvent
    let desktopFrame: CGRect
    let reduceMotion: Bool

    @State private var arrived = false
    @State private var clicked = false
    @State private var typingPulse = false
    @State private var travelProgress = 0.0
    @State private var morphProgress = 0.0

    var body: some View {
        let targetRect = localTargetRect
        let source = localSourcePoint
        let focus = localTargetPoint
        let compactDestination = glassDestinationPoint(targetRect: targetRect, targetPoint: focus)
        let bubblePosition = reduceMotion
            ? compactDestination
            : curvedTravelPoint(from: source, to: compactDestination, progress: travelProgress)
        let compactSize = glassCompactSize
        let compactFrame = CGRect(
            x: bubblePosition.x - compactSize.width / 2,
            y: bubblePosition.y - compactSize.height / 2,
            width: compactSize.width,
            height: compactSize.height
        )
        let wrapperFrame = glassWrapperFrame(targetRect: targetRect, targetPoint: focus)
        let actorFrame = event.kind == .textEntry
            ? interpolatedFrame(from: compactFrame, to: wrapperFrame, progress: morphProgress)
            : compactFrame
        let actorRadius = event.kind == .textEntry
            ? interpolatedValue(from: min(compactFrame.width, compactFrame.height) / 2, to: wrapperCornerRadius(for: wrapperFrame), progress: morphProgress)
            : min(actorFrame.width, actorFrame.height) / 2

        ZStack {
            glassWake(from: source, to: bubblePosition)

            ComputerUseGlassActorView(
                kind: event.kind,
                width: actorFrame.width,
                height: actorFrame.height,
                cornerRadius: actorRadius,
                morphProgress: morphProgress,
                isPressed: clicked,
                isActive: typingPulse || arrived
            )
            .position(x: actorFrame.midX, y: actorFrame.midY)
        }
        .frame(width: desktopFrame.width, height: desktopFrame.height)
        .onAppear {
            guard !reduceMotion else {
                arrived = true
                clicked = true
                typingPulse = true
                travelProgress = 1
                morphProgress = 1
                return
            }

            withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.82)) {
                travelProgress = 1
            }
            withAnimation(.interpolatingSpring(stiffness: 132, damping: 15).delay(0.16)) {
                arrived = true
            }

            if event.kind == .textEntry {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.54) {
                    withAnimation(.interpolatingSpring(stiffness: 138, damping: 17)) {
                        morphProgress = 1
                        typingPulse = true
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.70) {
                    withAnimation(.interpolatingSpring(stiffness: 320, damping: 18)) {
                        clicked = true
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.84) {
                    withAnimation(.interpolatingSpring(stiffness: 260, damping: 16)) {
                        clicked = false
                        typingPulse = true
                    }
                }
            }
        }
    }

    private func glassWake(from start: CGPoint, to end: CGPoint) -> some View {
        Path { path in
            path.move(to: start)
            let control = CGPoint(
                x: (start.x + end.x) / 2,
                y: min(start.y, end.y) - 42
            )
            path.addQuadCurve(to: end, control: control)
        }
        .stroke(
            Color.white.opacity(arrived ? 0.035 : 0.10),
            style: StrokeStyle(lineWidth: event.kind == .textEntry ? 18 : 13, lineCap: .round, lineJoin: .round)
        )
        .blur(radius: 10)
        .opacity(travelProgress < 0.98 ? 0.68 : 0.18)
    }

    private var localTargetRect: CGRect {
        if let targetFrame = event.targetFrame {
            return localFrame(targetFrame)
        }

        let point = localTargetPoint
        return CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36)
    }

    private var localTargetPoint: CGPoint {
        if let targetPoint = event.targetPoint {
            return localPoint(targetPoint)
        }

        if let targetFrame = event.targetFrame {
            return CGPoint(x: localFrame(targetFrame).midX, y: localFrame(targetFrame).midY)
        }

        return CGPoint(x: desktopFrame.width / 2, y: desktopFrame.height / 2)
    }

    private var localSourcePoint: CGPoint {
        if let sourceFrame = event.sourceFrame {
            let source = CGPoint(x: sourceFrame.midX, y: sourceFrame.midY)
            return localPoint(source)
        }

        let target = localTargetPoint
        return CGPoint(x: max(28, target.x - 120), y: max(28, target.y - 96))
    }

    private var glassCompactSize: CGSize {
        switch event.kind {
        case .textEntry:
            return CGSize(width: 36, height: 36)
        case .scroll, .drag:
            return CGSize(width: 34, height: 48)
        case .click, .focus, .pointer:
            return CGSize(width: 34, height: 34)
        }
    }

    private func glassDestinationPoint(targetRect: CGRect, targetPoint: CGPoint) -> CGPoint {
        let destination: CGPoint
        switch event.kind {
        case .textEntry:
            destination = CGPoint(x: targetRect.midX, y: targetRect.midY)
        case .scroll, .drag:
            destination = CGPoint(x: targetPoint.x, y: targetPoint.y - 6)
        case .click, .focus, .pointer:
            destination = targetPoint
        }

        return CGPoint(
            x: min(max(destination.x, 24), desktopFrame.width - 24),
            y: min(max(destination.y, 24), desktopFrame.height - 24)
        )
    }

    private func glassWrapperFrame(targetRect: CGRect, targetPoint: CGPoint) -> CGRect {
        switch event.kind {
        case .textEntry:
            let expanded = targetRect.insetBy(dx: -10, dy: -8)
            let width = max(expanded.width, 54)
            let height = max(expanded.height, 38)
            return boundedFrame(CGRect(
                x: expanded.midX - width / 2,
                y: expanded.midY - height / 2,
                width: width,
                height: height
            ))
        case .scroll, .drag:
            return boundedFrame(CGRect(x: targetPoint.x - 18, y: targetPoint.y - 26, width: 36, height: 52))
        case .click, .focus, .pointer:
            return boundedFrame(CGRect(x: targetPoint.x - 18, y: targetPoint.y - 18, width: 36, height: 36))
        }
    }

    private func wrapperCornerRadius(for frame: CGRect) -> CGFloat {
        min(max(frame.height / 2, 16), 28)
    }

    private func interpolatedFrame(from start: CGRect, to end: CGRect, progress: Double) -> CGRect {
        CGRect(
            x: interpolatedValue(from: start.minX, to: end.minX, progress: progress),
            y: interpolatedValue(from: start.minY, to: end.minY, progress: progress),
            width: interpolatedValue(from: start.width, to: end.width, progress: progress),
            height: interpolatedValue(from: start.height, to: end.height, progress: progress)
        )
    }

    private func interpolatedValue(from start: CGFloat, to end: CGFloat, progress: Double) -> CGFloat {
        start + (end - start) * CGFloat(min(max(progress, 0), 1))
    }

    private func boundedFrame(_ frame: CGRect) -> CGRect {
        CGRect(
            x: min(max(frame.minX, 8), desktopFrame.width - frame.width - 8),
            y: min(max(frame.minY, 8), desktopFrame.height - frame.height - 8),
            width: frame.width,
            height: frame.height
        )
    }

    private func localFrame(_ frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX - desktopFrame.minX,
            y: desktopFrame.maxY - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }

    private func localPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: point.x - desktopFrame.minX,
            y: desktopFrame.maxY - point.y
        )
    }

    private func curvedTravelPoint(
        from source: CGPoint,
        to destination: CGPoint,
        progress: Double
    ) -> CGPoint {
        let t = min(max(progress, 0), 1)
        let distance = hypot(destination.x - source.x, destination.y - source.y)
        let lift = min(max(distance * 0.18, 42), 128)
        let side = destination.x >= source.x ? 1.0 : -1.0
        let control = CGPoint(
            x: (source.x + destination.x) / 2 + CGFloat(side) * min(max(distance * 0.08, 18), 76),
            y: min(source.y, destination.y) - lift
        )
        let oneMinusT = 1 - t
        return CGPoint(
            x: oneMinusT * oneMinusT * source.x + 2 * oneMinusT * t * control.x + t * t * destination.x,
            y: oneMinusT * oneMinusT * source.y + 2 * oneMinusT * t * control.y + t * t * destination.y
        )
    }
}

private struct ComputerUseGlassActorView: View {
    let kind: ComputerUseVisualActionKind
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let morphProgress: Double
    let isPressed: Bool
    let isActive: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let compactness = min(width, height) / max(width, height)
        let pressScaleX = isPressed ? 1.08 : 1
        let pressScaleY = isPressed ? 0.90 : 1

        ZStack {
            ComputerUseNativeGlassSurface(cornerRadius: cornerRadius)
                .clipShape(shape)

            shape
                .fill(Color.white.opacity(kind == .textEntry ? 0.022 : 0.030))

            shape
                .stroke(Color.white.opacity(0.30), lineWidth: 0.75)
                .blendMode(.plusLighter)

            shape
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.56),
                            Color.white.opacity(0.18),
                            Color.white.opacity(0.03)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
                .padding(1)

            ComputerUseGlassBubbleOptics(
                cornerRadius: cornerRadius,
                compactness: compactness,
                isPressed: isPressed,
                isActive: isActive
            )
            .clipShape(shape)

            if kind == .textEntry {
                ComputerUseGlassTextInterior(
                    cornerRadius: max(8, cornerRadius - 8),
                    isActive: isActive,
                    morphProgress: morphProgress
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }

            if kind == .click || kind == .focus || kind == .pointer {
                ComputerUseGlassClickInterior(isPressed: isPressed)
            }

            if kind == .scroll || kind == .drag {
                ComputerUseGlassMotionInterior(kind: kind, isActive: isActive)
            }
        }
        .frame(width: width, height: height)
        .scaleEffect(x: pressScaleX, y: pressScaleY)
        .shadow(color: .black.opacity(0.17), radius: 16, x: 0, y: 10)
        .shadow(color: Color.white.opacity(0.10), radius: 5, x: -1, y: -1)
        .animation(.interpolatingSpring(stiffness: 260, damping: 22), value: isPressed)
    }
}

private struct ComputerUseGlassBubbleOptics: View {
    let cornerRadius: CGFloat
    let compactness: CGFloat
    let isPressed: Bool
    let isActive: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let minSide = min(size.width, size.height)
            let highlightWidth = max(minSide * 0.20, 8)
            let highlightHeight = max(minSide * 0.08, 3)
            let lensSize = max(minSide * 0.16, 5)

            ZStack {
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(isActive ? 0.20 : 0.14),
                                Color.white.opacity(0)
                            ],
                            center: .center,
                            startRadius: 1,
                            endRadius: max(size.width, size.height) * 0.46
                        )
                    )
                    .frame(width: size.width * 1.18, height: size.height * 1.08)
                    .offset(x: -size.width * 0.16, y: -size.height * 0.22)
                    .blendMode(.plusLighter)

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isActive ? 0.62 : 0.48))
                    .frame(width: highlightWidth, height: highlightHeight)
                    .rotationEffect(.degrees(-28))
                    .blur(radius: 0.35)
                    .offset(
                        x: -size.width * 0.22,
                        y: -size.height * (compactness > 0.86 ? 0.23 : 0.30)
                    )
                    .opacity(compactness > 0.36 ? 1 : 0.76)

                Circle()
                    .fill(Color.white.opacity(0.32))
                    .frame(width: lensSize, height: lensSize)
                    .blur(radius: 0.25)
                    .offset(
                        x: size.width * (compactness > 0.86 ? 0.18 : -0.40),
                        y: size.height * (compactness > 0.86 ? 0.12 : -0.22)
                    )
                    .opacity(compactness > 0.42 ? 1 : 0.36)

                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.black.opacity(0.08), lineWidth: isPressed ? 1.1 : 0.7)
                    .blur(radius: isPressed ? 0.5 : 1.1)
                    .offset(y: isPressed ? 1.2 : 0)
                    .blendMode(.multiply)
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

private struct ComputerUseGlassTextInterior: View {
    let cornerRadius: CGFloat
    let isActive: Bool
    let morphProgress: Double

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.11), lineWidth: 0.8)

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isActive ? 0.58 : 0.22))
                    .frame(width: 1.6, height: max(16, height - 16))
                    .padding(.leading, min(max(width * 0.075, 8), 18))
                    .blur(radius: 0.15)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0),
                                Color.white.opacity(0.20),
                                Color.white.opacity(0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(26, width * 0.26), height: max(2, height * 0.12))
                    .offset(x: isActive ? width * 0.58 : width * 0.16)
                    .opacity(morphProgress > 0.72 ? 1 : 0)
            }
        }
    }
}

private struct ComputerUseGlassClickInterior: View {
    let isPressed: Bool

    var body: some View {
        GeometryReader { proxy in
            let minSide = min(proxy.size.width, proxy.size.height)

            ZStack {
                Ellipse()
                    .fill(Color.black.opacity(isPressed ? 0.13 : 0))
                    .frame(width: minSide * 0.50, height: minSide * 0.34)
                    .blur(radius: 3)
                    .offset(y: minSide * 0.10)
                    .blendMode(.multiply)

                Ellipse()
                    .stroke(Color.white.opacity(isPressed ? 0.30 : 0), lineWidth: 0.8)
                    .frame(width: minSide * 0.54, height: minSide * 0.40)
                    .blur(radius: 0.5)
                    .offset(y: minSide * 0.08)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

private struct ComputerUseGlassMotionInterior: View {
    let kind: ComputerUseVisualActionKind
    let isActive: Bool

    var body: some View {
        VStack(spacing: 5) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(isActive ? 0.52 : 0.34))
                .frame(width: 2, height: 10)
                .offset(y: kind == .scroll ? -2 : 0)

            Capsule(style: .continuous)
                .fill(Color.white.opacity(isActive ? 0.34 : 0.22))
                .frame(width: 2, height: 8)
                .offset(y: kind == .scroll ? 2 : 0)
        }
        .rotationEffect(.degrees(kind == .drag ? -32 : 0))
        .blur(radius: 0.15)
    }
}

private struct ComputerUseNativeGlassSurface: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.cornerRadius = cornerRadius
            return view
        }

        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 26.0, *),
           let glass = view as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            return
        }

        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
    }
}

private extension NSScreen {
    static var computerUseDesktopFrame: CGRect {
        screens.reduce(CGRect.null) { partial, screen in
            partial.union(screen.frame)
        }
    }
}

private extension String {
    var visualNonBlank: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
