import SwiftUI

struct BubbleView: View {
    @ObservedObject var model: WhisperBubbleModel
    @Namespace private var glassNamespace

    var body: some View {
        let targetSubtitle = subtitle
        let previewText = model.transcript.isEmpty ? targetSubtitle : model.previewTranscript
        let metrics = BubbleLayout.metrics(transcript: previewText, mode: model.mode)

        glassContainer {
            HStack(alignment: metrics.isExpanded ? .top : .center, spacing: 11) {
                SignalGlyph(level: model.level, mode: model.mode)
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
                        .truncationMode(.tail)
                        .frame(maxWidth: metrics.subtitleMaxWidth, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.vertical, metrics.verticalPadding)
            .frame(width: metrics.size.width, height: metrics.size.height)
            .bubbleSurface(namespace: glassNamespace)
            .animation(.easeInOut(duration: 0.16), value: model.mode)
            .animation(.interactiveSpring(response: 0.38, dampingFraction: 0.9, blendDuration: 0.16), value: metrics.size.height)
            .animation(.easeInOut(duration: 0.16), value: metrics.previewLineLimit)
        }
    }

    private var title: String {
        switch model.mode {
        case .idle:
            "WhisperBubble"
        case .preparing:
            "Connecting"
        case .listening:
            "Listening"
        case .finishing:
            "Finishing"
        case .inserted:
            "Inserted"
        case .copied:
            "Copied"
        case .cancelled:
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
        case .listening:
            return "Speak normally"
        case .finishing:
            return "Finalizing transcript"
        case .inserted:
            return "Done"
        case .copied:
            return "Ready to paste"
        case .cancelled:
            return "Kept on clipboard"
        case .undone:
            return "Last insert undone"
        case .failed(let message):
            return message
        }
    }

    @ViewBuilder
    private func glassContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                content()
            }
        } else {
            content()
        }
    }

}

struct BubbleMetrics: Equatable {
    let size: CGSize
    let previewLineLimit: Int
    let subtitleMaxWidth: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat

    var isExpanded: Bool {
        previewLineLimit > 1
    }
}

enum BubbleLayout {
    static func metrics(transcript: String, mode: BubbleMode) -> BubbleMetrics {
        let preview = previewSizingText(transcript: transcript, mode: mode)
        let lineLimit = lineLimit(for: preview)
        let size = size(for: lineLimit)
        let horizontalPadding: CGFloat = lineLimit > 1 ? 17 : 15
        let verticalPadding: CGFloat = lineLimit > 1 ? 13 : 0

        return BubbleMetrics(
            size: size,
            previewLineLimit: lineLimit,
            subtitleMaxWidth: size.width - horizontalPadding * 2 - 28 - 11 - 8,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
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

    var body: some View {
        ZStack {
            fallbackGlyphBackground

            if mode == .listening {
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
        case .listening:
            "waveform"
        case .finishing:
            "text.alignleft"
        case .inserted:
            "checkmark"
        case .copied:
            "doc.on.clipboard"
        case .cancelled:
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
    @ViewBuilder
    func bubbleSurface(namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                .regular,
                in: Capsule(style: .continuous)
            )
            .glassEffectID("dictation-bubble", in: namespace)
        } else {
            self.background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            }
        }
    }
}
