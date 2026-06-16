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

            if model.tutorialVisible {
                tutorialView
                Divider()
                    .opacity(0.45)
            }

            if !model.setupDismissed && !model.tutorialVisible {
                setupChecklist
                Divider()
                    .opacity(0.45)
            }

            if !model.tutorialVisible {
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
                Button("Tutorial") {
                    model.showTutorial()
                }
                .buttonStyle(.bordered)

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
            } else {
                Button("Skip") {
                    model.dismissTutorial()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(.ultraThinMaterial)
        .onAppear {
            model.prepare()
        }
    }

    private var tutorialView: some View {
        let page = TutorialPage.pages[
            min(max(model.tutorialPageIndex, 0), TutorialPage.pages.count - 1)
        ]

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: page.iconName)
                    .font(.system(size: 20, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .background(.thinMaterial, in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(page.title)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(page.subtitle)
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(page.examples, id: \.self) { example in
                    HStack(spacing: 7) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(example)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.leading, 2)

            HStack(spacing: 8) {
                pageDots

                Spacer(minLength: 0)

                Button("Skip") {
                    model.dismissTutorial()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(model.tutorialPageIndex == TutorialPage.pages.count - 1 ? "Done" : "Next") {
                    model.advanceTutorial()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .transition(.opacity.combined(with: .scale(scale: 0.985)))
        .animation(.easeInOut(duration: 0.18), value: model.tutorialPageIndex)
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(TutorialPage.pages.indices, id: \.self) { index in
                Capsule(style: .continuous)
                    .fill(index == model.tutorialPageIndex ? Color.primary : Color.secondary.opacity(0.32))
                    .frame(width: index == model.tutorialPageIndex ? 16 : 5, height: 5)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.tutorialPageIndex)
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
            computerUseLLMControl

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

    private var computerUseLLMControl: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Computer Use")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { model.llmSettings.computerUseProvider },
                    set: { model.setComputerUseProvider($0) }
                )) {
                    ForEach(LLMProviderKind.allCases) { provider in
                        Text(provider.label).tag(provider)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            modelField(
                "CU Azure",
                value: Binding(
                    get: { model.llmSettings.azureComputerUseModelName },
                    set: { model.setAzureComputerUseModelName($0) }
                )
            )
            modelField(
                "CU Gemini",
                value: Binding(
                    get: { model.llmSettings.geminiComputerUseModelName },
                    set: { model.setGeminiComputerUseModelName($0) }
                )
            )
            computerUseThinkingControl
            computerUseFullAccessToggle
            HStack(spacing: 8) {
                healthRow("CU Test", state: model.computerUseLLMHealth)
                Button("Test CU") {
                    model.testComputerUseLLM()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var computerUseFullAccessToggle: some View {
        Toggle(
            isOn: Binding(
                get: { model.llmSettings.computerUseFullAccess },
                set: { model.setComputerUseFullAccess($0) }
            )
        ) {
            HStack {
                Text("Full Access")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.llmSettings.computerUseFullAccess ? "On" : "Ask")
                    .foregroundStyle(.primary)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .help("Skip most computer-use approval prompts; final sends and similar sensitive actions still ask.")
    }

    @ViewBuilder
    private var computerUseThinkingControl: some View {
        switch model.llmSettings.computerUseProvider {
        case .azureOpenAI:
            HStack(spacing: 8) {
                Text("Reason")
                    .foregroundStyle(.secondary)
                    .frame(width: 68, alignment: .leading)
                Picker("", selection: Binding(
                    get: { model.llmSettings.azureComputerUseReasoningEffort },
                    set: { model.setAzureComputerUseReasoningEffort($0) }
                )) {
                    ForEach(OpenAIReasoningEffort.allCases) { effort in
                        Text(effort.label).tag(effort)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        case .gemini:
            HStack(spacing: 8) {
                Text("Thinking")
                    .foregroundStyle(.secondary)
                    .frame(width: 68, alignment: .leading)
                Picker("", selection: Binding(
                    get: { model.llmSettings.geminiComputerUseThinkingLevel },
                    set: { model.setGeminiComputerUseThinkingLevel($0) }
                )) {
                    ForEach(GeminiThinkingLevel.allCases) { level in
                        Text(level.label).tag(level)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        }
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
            Button("Show Tutorial") {
                model.showTutorial()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func modelField(_ title: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
            TextField("Model", text: value)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
        }
    }

    private func apiKeyField(_ title: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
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
