import SwiftUI

struct MenuView: View {
    @ObservedObject var model: WhisperBubbleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 32, height: 32)
                    .background(.thinMaterial, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("WhisperBubble")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)

                    Text("Hold to dictate")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 8) {
                shortcutEditor
                transparencyControl
                Divider()
                    .opacity(0.45)
                healthRow("Proxy", state: model.proxyHealth)
                healthRow(
                    "Mic",
                    state: model.isMicrophoneAuthorized ? .ready("Allowed") : .warning("Needs permission")
                )
                healthRow(
                    "Access",
                    state: model.isAccessibilityTrusted ? .ready("Allowed") : .warning("Needs permission")
                )
                healthRow("Focus", state: model.focusHealth)
                statusRow("Model", value: "gpt-realtime-whisper")
                launchAtLoginToggle
            }

            HStack(spacing: 8) {
                Button("Refresh") {
                    model.prepare()
                    model.accessibilityBridge.promptForAccessibilityIfNeeded()
                }
                .buttonStyle(.borderedProminent)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(.ultraThinMaterial)
        .onAppear {
            model.prepare()
        }
    }

    private var shortcutEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Shortcut")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.shortcutLabel)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Button(model.isRecordingShortcut ? "Press shortcut..." : "Change Shortcut") {
                if model.isRecordingShortcut {
                    model.cancelShortcutRecording()
                } else {
                    model.beginShortcutRecording()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: 12, design: .rounded))
    }

    private var launchAtLoginToggle: some View {
        Toggle(
            isOn: Binding(
                get: { model.launchAtLoginEnabled },
                set: { model.setLaunchAtLoginEnabled($0) }
            )
        ) {
            HStack {
                Text("Launch at Login")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.launchAtLoginStatus)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.system(size: 12, design: .rounded))
    }

    private var transparencyControl: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Glass")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(round(model.glassLiquidity * 100)))% liquid")
                    .foregroundStyle(.primary)
                    .monospacedDigit()
            }

            Slider(
                value: Binding(
                    get: { model.glassLiquidity },
                    set: { model.setGlassLiquidity($0) }
                ),
                in: 0...1,
                step: 0.05
            )
            .controlSize(.small)

            HStack {
                Text("Frosted")
                Spacer()
                Text("Pure")
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.tertiary)
        }
        .font(.system(size: 12, design: .rounded))
    }

    private func healthRow(_ title: String, state: HealthState) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(healthColor(for: state))
                .frame(width: 7, height: 7)
                .shadow(color: healthColor(for: state).opacity(0.28), radius: 2, x: 0, y: 0)

            Text(title)
                .foregroundStyle(.secondary)

            Spacer()

            Text(state.label)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .font(.system(size: 12, design: .rounded))
    }

    private func healthColor(for state: HealthState) -> Color {
        switch state {
        case .checking:
            .secondary
        case .ready:
            .green
        case .warning:
            .orange
        }
    }

    private func statusRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .font(.system(size: 12, design: .rounded))
    }
}
