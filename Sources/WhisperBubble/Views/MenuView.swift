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

            if !model.setupDismissed {
                setupChecklist
                Divider()
                    .opacity(0.45)
            }

            VStack(spacing: 8) {
                shortcutEditor
                modeControl
                languageControl
                voiceCommandToggle
                commandWordControl
                Divider()
                    .opacity(0.45)
                llmControl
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
        .frame(width: 360)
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

    private var modeControl: some View {
        HStack {
            Text("Mode")
                .foregroundStyle(.secondary)
            Spacer()
            Picker("", selection: Binding(
                get: { model.dictationMode },
                set: { model.setDictationMode($0) }
            )) {
                ForEach(DictationMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 150)
        }
        .font(.system(size: 12, design: .rounded))
    }

    private var languageControl: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Language")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { model.transcriptionLanguage },
                    set: { model.setTranscriptionLanguage($0) }
                )) {
                    ForEach(TranscriptionLanguage.allCases) { language in
                        Text(language.label).tag(language)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            if model.transcriptionLanguage == .custom {
                TextField(
                    "Language code",
                    text: Binding(
                        get: { model.customLanguageCode },
                        set: { model.setCustomLanguageCode($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
            }
        }
        .font(.system(size: 12, design: .rounded))
    }

    private var voiceCommandToggle: some View {
        Toggle(
            isOn: Binding(
                get: { model.voiceCommandsEnabled },
                set: { model.setVoiceCommandsEnabled($0) }
            )
        ) {
            HStack {
                Text("Voice Commands")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.voiceCommandsEnabled ? "On" : "Off")
                    .foregroundStyle(.primary)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.system(size: 12, design: .rounded))
    }

    private var commandWordControl: some View {
        HStack(spacing: 8) {
            Text("Command Word")
                .foregroundStyle(.secondary)
            Spacer()
            TextField(
                DictationSettingsStore.defaultCommandWord,
                text: Binding(
                    get: { model.commandWord },
                    set: { model.setCommandWord($0) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: 150)
            .disabled(!model.voiceCommandsEnabled)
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

    private var llmControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LLM")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { model.llmSettings.provider },
                    set: { model.setLLMProvider($0) }
                )) {
                    ForEach(LLMProviderKind.allCases) { provider in
                        Text(provider.label).tag(provider)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            modelField(
                "Azure",
                value: Binding(
                    get: { model.llmSettings.azureModelName },
                    set: { model.setAzureModelName($0) }
                )
            )
            modelField(
                "Gemini",
                value: Binding(
                    get: { model.llmSettings.geminiModelName },
                    set: { model.setGeminiModelName($0) }
                )
            )
            apiKeyField(
                "API Key",
                value: Binding(
                    get: { model.llmSettings.geminiAPIKey },
                    set: { model.setGeminiAPIKey($0) }
                )
            )

            HStack(spacing: 8) {
                healthRow("Test", state: model.llmTestHealth)
                Button("Test LLM") {
                    model.testLLM()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .font(.system(size: 12, design: .rounded))
    }

    private var setupChecklist: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Setup")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Spacer()
                Button("Done") {
                    model.dismissSetupChecklist()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            setupRow("Mic", isReady: model.isMicrophoneAuthorized)
            setupRow("Access", isReady: model.isAccessibilityTrusted)
            setupRow("Proxy", isReady: {
                if case .ready = model.proxyHealth { return true }
                return false
            }())
            setupRow("Focus", isReady: {
                if case .ready = model.focusHealth { return true }
                return false
            }())
            setupRow("Shortcut", isReady: !model.shortcutLabel.isEmpty)
        }
    }

    private func modelField(_ title: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            TextField("Model", text: value)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
        }
    }

    private func apiKeyField(_ title: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            SecureField("Gemini key", text: value)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
            Button("Clear") {
                value.wrappedValue = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(value.wrappedValue.isEmpty)
        }
    }

    private func setupRow(_ title: String, isReady: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "circle")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isReady ? .green : .secondary)
                .frame(width: 14)
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(isReady ? "Ready" : "Needed")
                .foregroundStyle(.primary)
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
