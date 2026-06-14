import SwiftUI

struct BubbleView: View {
    @ObservedObject var model: WhisperBubbleModel

    var body: some View {
        glassContainer {
            HStack(spacing: 11) {
                SignalGlyph(level: model.level, mode: model.mode)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 166, alignment: .leading)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 15)
            .frame(width: 252, height: 58)
            .background {
                glassBacking
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(.primary.opacity(edgeOpacity), lineWidth: 0.7)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(highlightOpacity),
                                .white.opacity(highlightOpacity * 0.18),
                                .clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                    .blendMode(.plusLighter)
            }
            .whisperGlass()
            .shadow(color: .black.opacity(0.14), radius: 15, x: 0, y: 8)
            .animation(.easeInOut(duration: 0.16), value: model.mode)
            .animation(.easeInOut(duration: 0.18), value: model.glassLiquidity)
        }
    }

    @ViewBuilder
    private var glassBacking: some View {
        if #available(macOS 26.0, *) {
            if frostOpacity > 0.001 {
                Capsule(style: .continuous)
                    .fill(.thinMaterial)
                    .opacity(frostOpacity)
            } else {
                Color.clear
            }
        } else {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        }
    }

    private var glassLiquidity: Double {
        GlassAppearanceStore.clamp(model.glassLiquidity)
    }

    private var frostOpacity: Double {
        pow(1 - glassLiquidity, 1.35) * 0.22
    }

    private var edgeOpacity: Double {
        0.04 + pow(1 - glassLiquidity, 1.2) * 0.06
    }

    private var highlightOpacity: Double {
        0.16 + pow(1 - glassLiquidity, 1.4) * 0.1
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
        case .failed:
            "Could not transcribe"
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

private struct SignalGlyph: View {
    let level: Double
    let mode: BubbleMode

    var body: some View {
        ZStack {
            glyphBackground
                .overlay {
                    Circle()
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 0.8)
                }
                .signalGlass()

            if mode == .listening {
                LevelBars(level: level)
                    .frame(width: 14, height: 15)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                Image(systemName: iconName)
                    .font(.system(size: 12, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isFailure ? .secondary : .primary)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeInOut(duration: 0.14), value: mode)
        .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.78), value: level)
    }

    @ViewBuilder
    private var glyphBackground: some View {
        if #available(macOS 26.0, *) {
            Circle()
                .fill(Color.clear)
        } else {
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
                    .fill(.white.opacity(0.88))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(.primary.opacity(0.13), lineWidth: 0.45)
                    }
                    .shadow(color: .black.opacity(0.14), radius: 0.8, x: 0, y: 0.4)
                    .shadow(color: .white.opacity(0.22), radius: 1.4, x: 0, y: 0)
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
    func whisperGlass() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                .regular,
                in: Capsule(style: .continuous)
            )
        } else {
            self
        }
    }

    @ViewBuilder
    func signalGlass() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                .regular,
                in: Circle()
            )
        } else {
            self
        }
    }
}
