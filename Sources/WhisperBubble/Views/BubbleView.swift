import AppKit
import SwiftUI

struct BubbleView: View {
    @ObservedObject var model: WhisperBubbleModel

    var body: some View {
        let targetSubtitle = subtitle
        let previewText = model.transcript.isEmpty ? targetSubtitle : model.previewTranscript
        let resultPresentation = model.resultPresentation
        let showsCommandFeedback = model.commandFeedback != nil && model.mode.showsLiveCommandFeedback
        let metrics = BubbleLayout.metrics(
            transcript: previewText,
            mode: model.mode,
            resultLayoutUnits: resultPresentation?.layoutUnits ?? 0,
            resultDisplaySize: resultPresentation?.displaySpec?.size,
            showsCommandFeedback: showsCommandFeedback
        )

        Group {
            if model.mode == .editing {
                editorContent(metrics: metrics)
            } else if model.mode == .transcriptUpdateAvailable {
                transcriptUpdateContent(metrics: metrics)
            } else if model.mode == .awaitingApproval {
                approvalContent(metrics: metrics)
            } else if let resultPresentation,
                      model.mode.isResultCardMode {
                resultContent(result: resultPresentation, metrics: metrics)
            } else if let computerUseStatus = model.computerUseStatus,
                      model.mode.isComputerUseStatusMode {
                computerUseContent(status: computerUseStatus, metrics: metrics)
            } else {
                statusContent(
                    previewText: previewText,
                    followsLatestTranscript: shouldFollowLatestTranscript,
                    metrics: metrics
                )
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .bubbleSurface(cornerRadius: metrics.cornerRadius)
        .contentShape(Rectangle())
        .onTapGesture {
            if case .failed = model.mode {
                model.dismissError()
            }
        }
        .animation(.easeInOut(duration: 0.16), value: model.mode)
        .animation(.interactiveSpring(response: 0.38, dampingFraction: 0.9, blendDuration: 0.16), value: metrics.size.height)
        .animation(.easeInOut(duration: 0.16), value: metrics.previewLineLimit)
    }

    private var shouldFollowLatestTranscript: Bool {
        !model.transcript.isEmpty && model.mode.prefersLatestTranscriptPreview
    }

    private func statusContent(
        previewText: String,
        followsLatestTranscript: Bool,
        metrics: BubbleMetrics
    ) -> some View {
        HStack(alignment: metrics.isExpanded ? .top : .center, spacing: 11) {
            SignalGlyph(
                level: model.level,
                mode: model.mode,
                isLocked: model.isHandsFreeListening
            )
                .frame(width: 28, height: 28)
                .padding(.top, metrics.isExpanded ? 2 : 0)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(previewText)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(metrics.previewLineLimit)
                    .truncationMode(followsLatestTranscript ? .head : .tail)
                    .frame(maxWidth: metrics.subtitleMaxWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let feedback = model.commandFeedback,
                   model.mode.showsLiveCommandFeedback {
                    CommandFeedbackPill(feedback: feedback)
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
    }

    private func computerUseContent(status: ComputerUseStatus, metrics: BubbleMetrics) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SignalGlyph(level: model.level, mode: model.mode)
                .frame(width: 28, height: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(status.stage.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(status.turnText)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)

                    if let adapter = status.adapter {
                        ChromeAdapterBadge(adapter: adapter)
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }

                    Spacer(minLength: 0)

                    Text(status.accessText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    iconButton("stop.fill", help: "Stop Computer Use") {
                        model.stopComputerUse()
                    }
                }

                Text(status.detail)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(maxWidth: metrics.subtitleMaxWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !status.goalSummary.isEmpty {
                    Text(status.goalSummary)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: metrics.subtitleMaxWidth, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
    }

    private func resultContent(
        result: ResultPresentation,
        metrics: BubbleMetrics
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                SignalGlyph(level: model.level, mode: model.mode)
                    .frame(
                        width: result.displaySpec?.isDashboard == true ? 30 : 26,
                        height: result.displaySpec?.isDashboard == true ? 30 : 26
                    )
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(result.displayTitle)
                        .font(.system(size: result.displaySpec?.isDashboard == true ? 16 : 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(result.displaySpec?.isDashboard == true ? 2 : 1)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(resultSubtitle(for: result))
                        .font(.system(size: result.displaySpec?.isDashboard == true ? 11 : 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if model.canRunSuggestedAskAction {
                    iconButton("play.fill", help: "Do It") {
                        model.runSuggestedAskAction()
                    }
                }

                if model.canSaveCurrentRoutine {
                    iconButton("square.and.arrow.down", help: "Save Routine") {
                        model.saveCurrentRoutine()
                    }
                }

                iconButton("doc.on.doc", help: "Copy Result") {
                    model.copyResult()
                }

                iconButton("xmark", help: "Dismiss") {
                    model.dismissResult()
                }
            }

            if let displaySpec = result.displaySpec {
                ScrollView {
                    ResultDisplaySpecView(spec: displaySpec)
                        .frame(maxWidth: metrics.subtitleMaxWidth, alignment: .leading)
                        .padding(.vertical, displaySpec.isDashboard ? 2 : 0)
                }
                .scrollIndicators(displaySpec.isDashboard ? .automatic : .hidden)
                .frame(
                    maxWidth: metrics.subtitleMaxWidth,
                    maxHeight: max(86, metrics.size.height - metrics.verticalPadding * 2 - (displaySpec.isDashboard ? 58 : 48)),
                    alignment: .topLeading
                )
            } else {
                genericResultBody(result: result, metrics: metrics)
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
    }

    @ViewBuilder
    private func genericResultBody(
        result: ResultPresentation,
        metrics: BubbleMetrics
    ) -> some View {
        Text(result.summary)
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(.secondary)
            .lineLimit(metrics.previewLineLimit)
            .truncationMode(.tail)
            .frame(maxWidth: metrics.subtitleMaxWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

        if !result.visibleItems.isEmpty {
            VStack(spacing: 5) {
                ForEach(Array(result.visibleItems.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        let label = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !label.isEmpty {
                            Text(label)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .frame(width: 86, alignment: .leading)
                        }

                        Text(item.value)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, 1)
        }
    }

    private func resultSubtitle(for result: ResultPresentation) -> String {
        if model.resultCopied {
            return "Copied"
        }
        return result.displaySubtitle ?? result.sourceAppName.map { "From \($0)" } ?? "Result"
    }

    private func editorContent(metrics: BubbleMetrics) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                SignalGlyph(level: model.level, mode: model.mode)
                    .frame(width: 24, height: 24)

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)

                iconButton("doc.on.doc", help: "Copy") {
                    model.copyEditableTranscript()
                }

                iconButton("xmark", help: "Cancel") {
                    model.cancelEditableTranscript()
                }

                iconButton("return", help: "Insert") {
                    model.acceptEditableTranscript()
                }
            }

            EditableTranscriptView(
                text: Binding(
                    get: { model.editableTranscript },
                    set: { model.editableTranscript = $0 }
                ),
                onCommit: { model.acceptEditableTranscript() },
                onSubmit: { model.acceptEditableTranscript(submit: true) },
                onCancel: { model.cancelEditableTranscript() },
                onCopy: { model.copyEditableTranscript() }
            )
            .frame(height: 104)
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
    }

    private func approvalContent(metrics: BubbleMetrics) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                SignalGlyph(level: model.level, mode: model.mode)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.approvalRequest?.title ?? title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(model.approvalRequest?.message ?? subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)
            }

            Text(model.approvalRequest?.preview ?? model.previewTranscript)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(model.approvalRequest?.cancelTitle ?? "Cancel") {
                    model.cancelPendingApproval()
                }
                .bubbleButtonStyle(prominent: false)
                .controlSize(.small)

                Spacer(minLength: 0)

                Button(model.approvalRequest?.confirmTitle ?? "Approve") {
                    model.approvePendingAction()
                }
                .bubbleButtonStyle(prominent: true)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
    }

    private func transcriptUpdateContent(metrics: BubbleMetrics) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SignalGlyph(level: model.level, mode: model.mode)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                iconButton("xmark", help: "Keep Current Transcript") {
                    model.dismissFullTranscriptUpdate()
                }

                iconButton("arrow.triangle.2.circlepath", help: "Update to Full Transcript") {
                    model.acceptFullTranscriptUpdate()
                }
            }

            Text(model.transcriptUpdateCandidate ?? model.previewTranscript)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, metrics.verticalPadding)
    }

    private func iconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .bubbleIconButtonStyle()
        .contentShape(Rectangle())
        .help(help)
    }

    private var title: String {
        switch model.mode {
        case .idle:
            "WhisperBubble"
        case .preparing:
            "Connecting"
        case .reconnecting:
            "Reconnecting"
        case .listening:
            "Listening"
        case .askListening:
            "Ask"
        case .offlineListening:
            "Listening Offline"
        case .finishing:
            "Finishing"
        case .offlineTranscribing:
            "Offline Transcript"
        case .editing:
            "Review"
        case .revising:
            "Revising"
        case .inserted:
            "Inserted"
        case .insertedOffline:
            "Inserted Offline"
        case .replaced:
            "Replaced"
        case .transcriptUpdateAvailable:
            "Update Available"
        case .advancedField:
            "Next Field"
        case .previousField:
            "Previous Field"
        case .cleared:
            "Cleared"
        case .filledForm:
            "Filled Form"
        case .observingApp:
            "Observing"
        case .planningApp:
            "Planning"
        case .actingApp:
            "Acting"
        case .controllingApp:
            "Controlling"
        case .awaitingApproval:
            "Approve Action"
        case .controlledApp:
            "Controlled App"
        case .resultCard:
            "Result"
        case .askThinking:
            "Asking"
        case .askAnswer:
            "Answer"
        case .blocked:
            "Blocked"
        case .copied:
            "Copied"
        case .copiedRevision:
            "Copied Revision"
        case .cancelled:
            "Cancelled"
        case .dismissed:
            "Cancelled"
        case .undone:
            "Undone"
        case .failed:
            "Could not complete"
        }
    }

    private var subtitle: String {
        if !model.transcript.isEmpty {
            return model.transcript
        }

        switch model.mode {
        case .idle:
            return model.shortcutLabel
        case .preparing:
            return "Preparing audio"
        case .reconnecting:
            return "Reconnecting..."
        case .listening:
            return "Speak normally"
        case .askListening:
            return "Ask a question"
        case .offlineListening:
            return "Realtime unavailable; keep speaking"
        case .finishing:
            return "Finalizing transcript"
        case .offlineTranscribing:
            return "Using on-device recognition"
        case .editing:
            return model.editableTranscript
        case .revising:
            return "Revising last insert"
        case .inserted:
            return "Done"
        case .insertedOffline:
            return "Offline transcript inserted"
        case .replaced:
            return "Last insert replaced"
        case .transcriptUpdateAvailable:
            return "A fuller transcript arrived"
        case .advancedField:
            return "Moved focus"
        case .previousField:
            return "Moved back"
        case .cleared:
            return "Field cleared"
        case .filledForm:
            return "Fields filled"
        case .observingApp:
            return "Reading the active app"
        case .planningApp:
            return "Choosing the next step"
        case .actingApp:
            return "Taking action"
        case .controllingApp:
            return "Taking action"
        case .awaitingApproval:
            return model.approvalRequest?.preview ?? "Review before continuing"
        case .controlledApp:
            return "Action complete"
        case .resultCard:
            return model.resultPresentation?.summary ?? "Result ready"
        case .askThinking:
            return "Thinking"
        case .askAnswer:
            return model.resultPresentation?.summary ?? "Answer ready"
        case .blocked(let message):
            return message
        case .copied:
            return "Ready to paste"
        case .copiedRevision:
            return "Revision on clipboard"
        case .cancelled:
            return "Kept on clipboard"
        case .dismissed:
            return "No insert"
        case .undone:
            return "Last insert undone"
        case .failed(let message):
            return message
        }
    }

}

private extension View {
    @ViewBuilder
    func bubbleButtonStyle(prominent: Bool) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func bubbleIconButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.borderless)
        }
    }
}

private extension BubbleMode {
    var prefersLatestTranscriptPreview: Bool {
        switch self {
        case .listening, .askListening, .offlineListening, .finishing, .offlineTranscribing:
            true
        default:
            false
        }
    }

    var showsLiveCommandFeedback: Bool {
        switch self {
        case .listening, .offlineListening:
            true
        default:
            false
        }
    }
}

private struct CommandFeedbackPill: View {
    let feedback: DictationCommandFeedback

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: feedback.systemImage)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 12, height: 12)

            Text(feedback.title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

private struct ChromeAdapterBadge: View {
    let adapter: ComputerUseAdapterIndicator

    var body: some View {
        HStack(spacing: 4) {
            ChromeAdapterMark()
                .frame(width: 14, height: 14)

            Text(adapter.title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .help(adapter.accessibilityLabel)
        .accessibilityLabel(adapter.accessibilityLabel)
    }
}

private struct ChromeAdapterMark: View {
    var body: some View {
        Group {
            if let icon = Self.chromeIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "app.connected.to.app.below.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
        }
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private static let chromeIcon: NSImage? = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        return icon
    }()
}

struct BubbleMetrics: Equatable {
    let size: CGSize
    let previewLineLimit: Int
    let subtitleMaxWidth: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let cornerRadius: CGFloat

    var isExpanded: Bool {
        previewLineLimit > 1 || size.height > 80
    }
}

enum BubbleLayout {
    static func metrics(
        transcript: String,
        mode: BubbleMode,
        resultLayoutUnits: Int = 0,
        resultDisplaySize: ResultDisplaySize? = nil,
        showsCommandFeedback: Bool = false
    ) -> BubbleMetrics {
        if mode == .editing {
            let horizontalPadding: CGFloat = 16
            return BubbleMetrics(
                size: CGSize(width: 430, height: 176),
                previewLineLimit: 4,
                subtitleMaxWidth: 430 - horizontalPadding * 2,
                horizontalPadding: horizontalPadding,
                verticalPadding: 13,
                cornerRadius: 26
            )
        }

        if mode == .awaitingApproval {
            let horizontalPadding: CGFloat = 16
            return BubbleMetrics(
                size: CGSize(width: 360, height: 158),
                previewLineLimit: 3,
                subtitleMaxWidth: 360 - horizontalPadding * 2,
                horizontalPadding: horizontalPadding,
                verticalPadding: 13,
                cornerRadius: 26
            )
        }

        if mode == .transcriptUpdateAvailable {
            let horizontalPadding: CGFloat = 16
            return BubbleMetrics(
                size: CGSize(width: 430, height: 126),
                previewLineLimit: 3,
                subtitleMaxWidth: 430 - horizontalPadding * 2,
                horizontalPadding: horizontalPadding,
                verticalPadding: 13,
                cornerRadius: 26
            )
        }

        if mode.isResultCardMode {
            let displaySize = resultDisplaySize ?? .compact
            let width: CGFloat
            let maxHeight: CGFloat
            let minHeight: CGFloat
            let unitHeight: CGFloat
            switch displaySize {
            case .compact:
                width = 460
                minHeight = 150
                maxHeight = 286
                unitHeight = 10
            case .standard:
                width = 580
                minHeight = 280
                maxHeight = 520
                unitHeight = 11
            case .large:
                width = 660
                minHeight = 340
                maxHeight = 620
                unitHeight = 11.5
            }

            let horizontalPadding: CGFloat = displaySize == .compact ? 16 : 18
            let lineLimit = min(max(lineLimit(for: transcript), 2), 5)
            let contentUnits = max(resultLayoutUnits, 2)
            let unitCap: Int
            switch displaySize {
            case .compact:
                unitCap = 18
            case .standard:
                unitCap = 36
            case .large:
                unitCap = 48
            }
            let height = CGFloat(112 + (lineLimit - 2) * 14) + CGFloat(min(contentUnits, unitCap)) * unitHeight
            return BubbleMetrics(
                size: CGSize(width: width, height: min(max(height, minHeight), maxHeight)),
                previewLineLimit: lineLimit,
                subtitleMaxWidth: width - horizontalPadding * 2,
                horizontalPadding: horizontalPadding,
                verticalPadding: 14,
                cornerRadius: 26
            )
        }

        if mode.isComputerUseStatusMode {
            let horizontalPadding: CGFloat = 16
            return BubbleMetrics(
                size: CGSize(width: 420, height: 112),
                previewLineLimit: 3,
                subtitleMaxWidth: 420 - horizontalPadding * 2 - 28 - 12,
                horizontalPadding: horizontalPadding,
                verticalPadding: 13,
                cornerRadius: 26
            )
        }

        let preview = previewSizingText(transcript: transcript, mode: mode)
        let lineLimit = lineLimit(for: preview)
        let baseSize = size(for: lineLimit)
        let showsFeedback = showsCommandFeedback && mode.showsLiveCommandFeedback
        let size = showsFeedback
            ? CGSize(width: max(baseSize.width, 292), height: baseSize.height + 26)
            : baseSize
        let horizontalPadding: CGFloat = lineLimit > 1 || showsFeedback ? 17 : 15
        let verticalPadding: CGFloat = lineLimit > 1 || showsFeedback ? 13 : 0
        let cornerRadius: CGFloat = lineLimit > 1 || showsFeedback ? 24 : size.height / 2

        return BubbleMetrics(
            size: size,
            previewLineLimit: lineLimit,
            subtitleMaxWidth: size.width - horizontalPadding * 2 - 28 - 11 - 8,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            cornerRadius: cornerRadius
        )
    }

    private static func previewSizingText(transcript: String, mode: BubbleMode) -> String {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }

        if case .failed(let message) = mode {
            return message
        }
        if case .blocked(let message) = mode {
            return message
        }

        return ""
    }

    private static func lineLimit(for text: String) -> Int {
        let count = text.count
        guard count > 54 || text.contains("\n") else {
            return 1
        }

        if count <= 118 {
            return 2
        }

        if count <= 190 {
            return 3
        }

        return 4
    }

    private static func size(for lineLimit: Int) -> CGSize {
        switch lineLimit {
        case 1:
            CGSize(width: 252, height: 58)
        case 2:
            CGSize(width: 252, height: 78)
        case 3:
            CGSize(width: 252, height: 102)
        default:
            CGSize(width: 252, height: 124)
        }
    }
}

private struct SignalGlyph: View {
    let level: Double
    let mode: BubbleMode
    var isLocked: Bool = false

    var body: some View {
        ZStack {
            fallbackGlyphBackground

            if isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)
                    .transition(.scale(scale: 0.96))
            } else if mode == .listening || mode == .offlineListening {
                LevelBars(level: level)
                    .frame(width: 14, height: 15)
                    .transition(.scale(scale: 0.96))
            } else {
                Image(systemName: iconName)
                    .font(.system(size: 12, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isFailure ? .secondary : .primary)
                    .transition(.scale(scale: 0.96))
            }
        }
        .animation(.easeInOut(duration: 0.14), value: mode)
        .animation(.easeInOut(duration: 0.14), value: isLocked)
        .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.78), value: level)
    }

    @ViewBuilder
    private var fallbackGlyphBackground: some View {
        if #unavailable(macOS 26.0) {
            Circle()
                .fill(.thinMaterial)
        }
    }

    private var iconName: String {
        switch mode {
        case .preparing:
            "circle.dotted"
        case .reconnecting:
            "arrow.triangle.2.circlepath"
        case .listening, .askListening, .offlineListening:
            "waveform"
        case .finishing, .offlineTranscribing:
            "text.alignleft"
        case .editing:
            "text.cursor"
        case .revising:
            "wand.and.sparkles"
        case .inserted, .insertedOffline:
            "checkmark"
        case .replaced, .transcriptUpdateAvailable:
            "arrow.triangle.2.circlepath"
        case .advancedField:
            "arrow.forward.to.line"
        case .previousField:
            "arrow.backward.to.line"
        case .cleared:
            "delete.left"
        case .filledForm:
            "list.bullet.rectangle.portrait"
        case .observingApp:
            "eye"
        case .planningApp:
            "point.topleft.down.curvedto.point.bottomright.up"
        case .actingApp:
            "cursorarrow.click.2"
        case .controllingApp:
            "cursorarrow.click.2"
        case .awaitingApproval:
            "checkmark.shield"
        case .controlledApp:
            "cursorarrow.rays"
        case .resultCard:
            "text.bubble"
        case .askThinking:
            "sparkles"
        case .askAnswer:
            "text.bubble"
        case .blocked:
            "hand.raised"
        case .copied:
            "doc.on.clipboard"
        case .copiedRevision:
            "doc.on.clipboard"
        case .cancelled:
            "xmark"
        case .dismissed:
            "xmark"
        case .undone:
            "arrow.uturn.backward"
        case .failed:
            "exclamationmark"
        case .idle:
            "mic"
        }
    }

    private var isFailure: Bool {
        if case .failed = mode {
            return true
        }
        if case .blocked = mode {
            return true
        }
        return false
    }
}

private struct LevelBars: View {
    let level: Double

    private let resting: [CGFloat] = [4, 8, 5]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(resting.indices, id: \.self) { index in
                Capsule(style: .continuous)
                    .fill(.primary)
                    .frame(width: 2, height: height(for: index))
            }
        }
        .accessibilityHidden(true)
    }

    private func height(for index: Int) -> CGFloat {
        let input = CGFloat(max(0, min(level, 1)))
        let weights: [CGFloat] = [0.55, 1.0, 0.72]
        return resting[index] + input * 9 * weights[index]
    }
}

private extension View {
    func bubbleSurface(cornerRadius: CGFloat) -> some View {
        modifier(BubbleSurfaceModifier(cornerRadius: cornerRadius))
    }
}

private struct BubbleSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                        }
                }
        } else if #available(macOS 26.0, *) {
            // Glass is supplied at the window level by NSGlassEffectView; the
            // SwiftUI content stays fully transparent on top of it.
            content
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
        }
    }
}
