import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: WhisperBubbleModel

    @State private var hostPolicy = ComputerUseBrowserHostPolicyStore.load()
    @State private var allowedHost = ""
    @State private var blockedHost = ""
    @State private var metricsSnapshot = MetricsStore.shared.currentSnapshot()
    @State private var vocabularyTerm = ""
    @State private var replacementTrigger = ""
    @State private var replacementValue = ""
    @State private var snippetTrigger = ""
    @State private var snippetExpansion = ""
    @State private var appProfileBundle = ""
    @State private var appProfileMode: DictationMode = .automatic
    @State private var appProfileRewriteHint = ""
    @State private var appProfileNeverRewrite = false

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            dictationTab
                .tabItem { Label("Dictation", systemImage: "waveform") }

            providersTab
                .tabItem { Label("Providers", systemImage: "cloud") }

            computerUseTab
                .tabItem { Label("Computer Use", systemImage: "cursorarrow.click") }

            advancedTab
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 560, height: 470)
        .padding(18)
        .onAppear {
            hostPolicy = ComputerUseBrowserHostPolicyStore.load()
            metricsSnapshot = MetricsStore.shared.currentSnapshot()
        }
    }

    private var generalTab: some View {
        Form {
            Section("Shortcut") {
                HStack {
                    Text("Push to Talk")
                    Spacer()
                    Text(model.shortcutLabel)
                        .foregroundStyle(.secondary)
                }

                Button(model.isRecordingShortcut ? "Press Shortcut..." : "Change Shortcut") {
                    if model.isRecordingShortcut {
                        model.cancelShortcutRecording()
                    } else {
                        model.beginShortcutRecording()
                    }
                }

                Divider()

                HStack {
                    Text("Ask Mode")
                    Spacer()
                    Text(model.askShortcutLabel)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button(model.isRecordingAskShortcut ? "Press Shortcut..." : "Change Ask Shortcut") {
                        if model.isRecordingAskShortcut {
                            model.cancelAskShortcutRecording()
                        } else {
                            model.beginAskShortcutRecording()
                        }
                    }

                    Button("Clear") {
                        model.clearAskShortcut()
                    }
                    .disabled(model.askShortcut == nil && !model.isRecordingAskShortcut)
                }

                Text(model.askShortcutHealth.label)
                    .foregroundStyle(.secondary)
            }

            Section("Startup") {
                Toggle("Launch at Login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLoginEnabled($0) }
                ))
                Text(model.launchAtLoginStatus)
                    .foregroundStyle(.secondary)
            }

            Section("Feedback") {
                Toggle("Sound Cues", isOn: Binding(
                    get: { model.soundCuesEnabled },
                    set: { model.setSoundCuesEnabled($0) }
                ))

                Button("Show Tutorial") {
                    model.showTutorial()
                }
            }

            Section("Hands-Free") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Silence Stop")
                        Spacer()
                        Text("\(model.handsFreeSilenceDuration, specifier: "%.1f")s")
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { model.handsFreeSilenceDuration },
                            set: { model.setHandsFreeSilenceDuration($0) }
                        ),
                        in: 1.0...8.0,
                        step: 0.5
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Silence Level")
                        Spacer()
                        Text("\(model.handsFreeSilenceThreshold, specifier: "%.3f")")
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { model.handsFreeSilenceThreshold },
                            set: { model.setHandsFreeSilenceThreshold($0) }
                        ),
                        in: 0.005...0.2,
                        step: 0.005
                    )
                }
            }
        }
        .formStyle(.grouped)
        .scenePadding()
    }

    private var dictationTab: some View {
        Form {
            Section("Mode") {
                Picker("Default Mode", selection: Binding(
                    get: { model.dictationMode },
                    set: { model.setDictationMode($0) }
                )) {
                    ForEach(DictationMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

            Section("Language") {
                Picker("Transcription", selection: Binding(
                    get: { model.transcriptionLanguage },
                    set: { model.setTranscriptionLanguage($0) }
                )) {
                    ForEach(TranscriptionLanguage.allCases) { language in
                        Text(language.label).tag(language)
                    }
                }

                if model.transcriptionLanguage == .custom {
                    TextField("Language Code", text: Binding(
                        get: { model.customLanguageCode },
                        set: { model.setCustomLanguageCode($0) }
                    ))
                }
            }

            Section("Voice Commands") {
                Toggle("Enabled", isOn: Binding(
                    get: { model.voiceCommandsEnabled },
                    set: { model.setVoiceCommandsEnabled($0) }
                ))
                TextField(
                    DictationSettingsStore.defaultCommandWord,
                    text: Binding(
                        get: { model.commandWord },
                        set: { model.setCommandWord($0) }
                    )
                )
                .disabled(!model.voiceCommandsEnabled)
            }

            Section("History") {
                Toggle("Save Dictation History", isOn: Binding(
                    get: { model.historyEnabled },
                    set: { model.setHistoryEnabled($0) }
                ))
                Text("Secure field captures are never stored.")
                    .foregroundStyle(.secondary)
            }

            Section("Vocabulary") {
                HStack {
                    TextField("Names, jargon, product terms", text: $vocabularyTerm)
                    Button("Add") {
                        model.addVocabularyTerm(vocabularyTerm)
                        vocabularyTerm = ""
                    }
                    .disabled(vocabularyTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                vocabularyList(model.personalizationSettings.vocabulary)
            }

            Section("Replacements") {
                HStack {
                    TextField("Trigger", text: $replacementTrigger)
                    TextField("Replacement", text: $replacementValue)
                    Button("Add") {
                        model.addReplacement(trigger: replacementTrigger, replacement: replacementValue)
                        replacementTrigger = ""
                        replacementValue = ""
                    }
                    .disabled(replacementTrigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || replacementValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                replacementList(model.personalizationSettings.replacements)
            }

            Section("Snippets") {
                HStack {
                    TextField("Trigger phrase", text: $snippetTrigger)
                    TextField("Expansion", text: $snippetExpansion)
                    Button("Add") {
                        model.addSnippet(trigger: snippetTrigger, expansion: snippetExpansion)
                        snippetTrigger = ""
                        snippetExpansion = ""
                    }
                    .disabled(snippetTrigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || snippetExpansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                snippetList(model.personalizationSettings.snippets)
            }

            Section("App Profiles") {
                TextField("Bundle ID", text: $appProfileBundle)
                Picker("Default Mode", selection: $appProfileMode) {
                    ForEach(DictationMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                TextField("Rewrite Hint", text: $appProfileRewriteHint)
                Toggle("Never Rewrite", isOn: $appProfileNeverRewrite)
                Button("Save Profile") {
                    model.addAppProfileOverride(
                        bundleIdentifier: appProfileBundle,
                        defaultMode: appProfileMode == .automatic ? nil : appProfileMode,
                        rewriteStyleHint: appProfileRewriteHint,
                        neverRewrite: appProfileNeverRewrite
                    )
                    appProfileBundle = ""
                    appProfileMode = .automatic
                    appProfileRewriteHint = ""
                    appProfileNeverRewrite = false
                }
                .disabled(appProfileBundle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                appProfileList(model.personalizationSettings.appProfiles)
            }
        }
        .formStyle(.grouped)
        .scenePadding()
    }

    private var providersTab: some View {
        Form {
            Section("LLM") {
                Picker("Provider", selection: Binding(
                    get: { model.llmSettings.provider },
                    set: { model.setLLMProvider($0) }
                )) {
                    ForEach(LLMProviderKind.allCases) { provider in
                        Text(provider.label).tag(provider)
                    }
                }

                modelField(
                    "Azure Model",
                    value: Binding(
                        get: { model.llmSettings.azureModelName },
                        set: { model.setAzureModelName($0) }
                    )
                )
                modelField(
                    "Gemini Model",
                    value: Binding(
                        get: { model.llmSettings.geminiModelName },
                        set: { model.setGeminiModelName($0) }
                    )
                )
                apiKeyField(
                    "Gemini API Key",
                    value: Binding(
                        get: { model.llmSettings.geminiAPIKey },
                        set: { model.setGeminiAPIKey($0) }
                    )
                )

                HStack {
                    healthRow("Test", state: model.llmTestHealth)
                    Button("Test LLM") {
                        model.testLLM()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scenePadding()
    }

    private var computerUseTab: some View {
        Form {
            Section("Provider") {
                Picker("Provider", selection: Binding(
                    get: { model.llmSettings.computerUseProvider },
                    set: { model.setComputerUseProvider($0) }
                )) {
                    ForEach(ComputerUseProviderKind.allCases) { provider in
                        Text(provider.label).tag(provider)
                    }
                }

                modelField(
                    "Azure Model",
                    value: Binding(
                        get: { model.llmSettings.azureComputerUseModelName },
                        set: { model.setAzureComputerUseModelName($0) }
                    )
                )
                modelField(
                    "Gemini Model",
                    value: Binding(
                        get: { model.llmSettings.geminiComputerUseModelName },
                        set: { model.setGeminiComputerUseModelName($0) }
                    )
                )
                modelField(
                    "Claude Model",
                    value: Binding(
                        get: { model.llmSettings.anthropicComputerUseModelName },
                        set: { model.setAnthropicComputerUseModelName($0) }
                    )
                )
                apiKeyField(
                    "Claude API Key",
                    value: Binding(
                        get: { model.llmSettings.anthropicAPIKey },
                        set: { model.setAnthropicAPIKey($0) }
                    )
                )
                computerUseThinkingControl
                Toggle("Native Computer-Use Tools", isOn: Binding(
                    get: { model.llmSettings.computerUseNativeTools },
                    set: { model.setComputerUseNativeTools($0) }
                ))
                Toggle("Full Access", isOn: Binding(
                    get: { model.llmSettings.computerUseFullAccess },
                    set: { model.setComputerUseFullAccess($0) }
                ))

                HStack {
                    healthRow("CU Test", state: model.computerUseLLMHealth)
                    Button("Test CU") {
                        model.testComputerUseLLM()
                    }
                }
            }

            Section("Chrome Hosts") {
                hostEntryRow(
                    title: "Allowed",
                    placeholder: "example.com",
                    text: $allowedHost,
                    actionTitle: "Allow"
                ) {
                    ComputerUseBrowserHostPolicyStore.allow(allowedHost)
                    allowedHost = ""
                    reloadHostPolicy()
                }

                hostList(hostPolicy.allowedHosts.sorted(), remove: { host in
                    ComputerUseBrowserHostPolicyStore.removeAllowed(host)
                    reloadHostPolicy()
                })

                hostEntryRow(
                    title: "Blocked",
                    placeholder: "example.com",
                    text: $blockedHost,
                    actionTitle: "Block"
                ) {
                    ComputerUseBrowserHostPolicyStore.block(blockedHost)
                    blockedHost = ""
                    reloadHostPolicy()
                }

                hostList(hostPolicy.blockedHosts.sorted(), remove: { host in
                    ComputerUseBrowserHostPolicyStore.removeBlocked(host)
                    reloadHostPolicy()
                })
            }

            Section("Routines") {
                if model.computerUseRoutines.isEmpty {
                    Text("No saved routines")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.computerUseRoutines) { routine in
                        HStack(spacing: 8) {
                            TextField(
                                "Routine",
                                text: Binding(
                                    get: { routine.name },
                                    set: { model.renameRoutine(routine, to: $0) }
                                )
                            )

                            Text(routine.successfulTurnCount.map { "\($0) turns" } ?? "Ready")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                                .frame(width: 58, alignment: .trailing)

                            Button {
                                model.deleteRoutine(routine)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete Routine")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scenePadding()
    }

    private var advancedTab: some View {
        Form {
            Section("Runtime") {
                Toggle("Prewarm Realtime", isOn: Binding(
                    get: { model.prewarmConnectionEnabled },
                    set: { model.setPrewarmConnectionEnabled($0) }
                ))
                Toggle("Metrics Opt Out", isOn: Binding(
                    get: { model.metricsOptOut },
                    set: { model.setMetricsOptOut($0) }
                ))
            }

            Section("Traces") {
                HStack {
                    Text(tracesURL.path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        reveal(tracesURL)
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .buttonStyle(.borderless)
                    .help("Reveal Traces")
                }
            }

            Section("Metrics") {
                metricRow("Realtime Retries", value: metricsSnapshot.counter(MetricKey.realtimeRetry))
                metricRow("Realtime Failures", value: metricsSnapshot.counter(MetricKey.realtimeConnectFailure))
                metricRow("Offline Fallbacks", value: metricsSnapshot.counter(MetricKey.fallbackTranscriberUse))
                metricRow("Fallback Timers", value: metricsSnapshot.counter(MetricKey.fallbackTimerFire))
                metricRow("Secure Fields", value: metricsSnapshot.counter(MetricKey.secureInputHit))
                metricRow("AX Inserts", value: metricsSnapshot.counter(MetricKey.insertStrategyAccessibility))
                metricRow("Paste Inserts", value: metricsSnapshot.counter(MetricKey.insertStrategyPasteboard))
                metricRow("Insert Verify Pass", value: metricsSnapshot.counter(MetricKey.insertVerifyPass))
                metricRow("Insert Verify Fail", value: metricsSnapshot.counter(MetricKey.insertVerifyFail))
                metricRow("Hotkey Failures", value: metricsSnapshot.counter(MetricKey.hotkeyRegistrationFailure))
                metricRow("CU Done", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "done"))
                metricRow("CU Approval", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "approval_required"))
                metricRow("CU Host Approval", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "browser_host_approval_required"))
                metricRow("CU Ask User", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "ask_user"))
                metricRow("CU Failed", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "failed"))
                metricRow("CU Blocked", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "blocked"))
                metricRow("CU Cancelled", value: metricsSnapshot.counter(MetricKey.computerUseOutcomePrefix + "cancelled"))
                if let averageConnect = metricsSnapshot.histogramAverage(MetricKey.realtimeConnectMilliseconds) {
                    metricRow("Avg Connect", value: "\(Int(averageConnect.rounded())) ms")
                }
                if let averageTurns = metricsSnapshot.histogramAverage(MetricKey.computerUseTurns) {
                    metricRow("Avg CU Turns", value: String(format: "%.1f", averageTurns))
                }
                if let averageRoutineTurns = metricsSnapshot.histogramAverage(MetricKey.computerUseRoutineTurns) {
                    metricRow("Avg Routine Turns", value: String(format: "%.1f", averageRoutineTurns))
                }
                metricRow("Ask Samples", value: metricsSnapshot.histogramCount(MetricKey.askLatencyMilliseconds))
                metricRow("Ask Failures", value: metricsSnapshot.counter(MetricKey.askFailure))
                metricRow("Ask Partial Drops", value: metricsSnapshot.counter(MetricKey.askPartialStreamDrop))
                if let averageAskLatency = metricsSnapshot.histogramAverage(MetricKey.askLatencyMilliseconds) {
                    metricRow("Avg Ask Latency", value: "\(Int(averageAskLatency.rounded())) ms")
                }
                Button("Refresh Metrics") {
                    metricsSnapshot = MetricsStore.shared.currentSnapshot()
                }
            }

            Section("Health") {
                Button("Refresh") {
                    model.prepare()
                    model.accessibilityBridge.promptForAccessibilityIfNeeded()
                }
            }
        }
        .formStyle(.grouped)
        .scenePadding()
    }

    @ViewBuilder
    private var computerUseThinkingControl: some View {
        switch model.llmSettings.computerUseProvider {
        case .azureOpenAI:
            Picker("Reasoning", selection: Binding(
                get: { model.llmSettings.azureComputerUseReasoningEffort },
                set: { model.setAzureComputerUseReasoningEffort($0) }
            )) {
                ForEach(OpenAIReasoningEffort.allCases) { effort in
                    Text(effort.label).tag(effort)
                }
            }
        case .gemini:
            Picker("Thinking", selection: Binding(
                get: { model.llmSettings.geminiComputerUseThinkingLevel },
                set: { model.setGeminiComputerUseThinkingLevel($0) }
            )) {
                ForEach(GeminiThinkingLevel.allCases) { level in
                    Text(level.label).tag(level)
                }
            }
        case .anthropic:
            EmptyView()
        }
    }

    private func modelField(_ title: String, value: Binding<String>) -> some View {
        TextField(title, text: value)
    }

    private func apiKeyField(_ title: String, value: Binding<String>) -> some View {
        HStack {
            SecureField(title, text: value)
            Button {
                value.wrappedValue = ""
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.borderless)
            .disabled(value.wrappedValue.isEmpty)
            .help("Clear")
        }
    }

    private func healthRow(_ title: String, state: HealthState) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(healthColor(for: state))
                .frame(width: 7, height: 7)
            Text(title)
            Spacer()
            Text(state.label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func metricRow(_ title: String, value: Int) -> some View {
        metricRow(title, value: "\(value)")
    }

    private func metricRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func hostEntryRow(
        title: String,
        placeholder: String,
        text: Binding<String>,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            TextField(placeholder, text: text)
            Button(actionTitle, action: action)
                .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func hostList(_ hosts: [String], remove: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if hosts.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(hosts, id: \.self) { host in
                    HStack {
                        Text(host)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        Button {
                            remove(host)
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
            }
        }
    }

    private func vocabularyList(_ terms: [PersonalVocabularyTerm]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if terms.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(terms) { term in
                    HStack {
                        TextField("Term", text: Binding(
                            get: { currentVocabularyTerm(term).value },
                            set: { model.updateVocabularyTerm(term, value: $0) }
                        ))
                        Spacer()
                        Button {
                            model.removeVocabularyTerm(term)
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
            }
        }
    }

    private func replacementList(_ rules: [TextReplacementRule]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if rules.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rules) { rule in
                    HStack {
                        TextField("Trigger", text: Binding(
                            get: { currentReplacement(rule).trigger },
                            set: {
                                let current = currentReplacement(rule)
                                model.updateReplacement(rule, trigger: $0, replacement: current.replacement)
                            }
                        ))
                        TextField("Replacement", text: Binding(
                            get: { currentReplacement(rule).replacement },
                            set: {
                                let current = currentReplacement(rule)
                                model.updateReplacement(rule, trigger: current.trigger, replacement: $0)
                            }
                        ))
                        Button {
                            model.removeReplacement(rule)
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
            }
        }
    }

    private func snippetList(_ snippets: [VoiceSnippet]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if snippets.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(snippets) { snippet in
                    HStack {
                        TextField("Trigger phrase", text: Binding(
                            get: { currentSnippet(snippet).trigger },
                            set: {
                                let current = currentSnippet(snippet)
                                model.updateSnippet(snippet, trigger: $0, expansion: current.expansion)
                            }
                        ))
                        TextField("Expansion", text: Binding(
                            get: { currentSnippet(snippet).expansion },
                            set: {
                                let current = currentSnippet(snippet)
                                model.updateSnippet(snippet, trigger: current.trigger, expansion: $0)
                            }
                        ))
                        Button {
                            model.removeSnippet(snippet)
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
            }
        }
    }

    private func appProfileList(_ profiles: [AppDictationProfileOverride]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if profiles.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(profiles) { profile in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("Bundle ID", text: Binding(
                                get: { currentAppProfile(profile).bundleIdentifier },
                                set: {
                                    let current = currentAppProfile(profile)
                                    model.updateAppProfileOverride(
                                        profile,
                                        bundleIdentifier: $0,
                                        defaultMode: current.defaultMode,
                                        rewriteStyleHint: current.rewriteStyleHint,
                                        neverRewrite: current.neverRewrite
                                    )
                                }
                            ))
                            Button {
                                model.removeAppProfileOverride(profile)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove")
                        }

                        HStack {
                            Picker("Mode", selection: Binding(
                                get: { currentAppProfile(profile).defaultMode ?? .automatic },
                                set: {
                                    let current = currentAppProfile(profile)
                                    model.updateAppProfileOverride(
                                        profile,
                                        bundleIdentifier: current.bundleIdentifier,
                                        defaultMode: $0 == .automatic ? nil : $0,
                                        rewriteStyleHint: current.rewriteStyleHint,
                                        neverRewrite: current.neverRewrite
                                    )
                                }
                            )) {
                                ForEach(DictationMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }

                            Toggle("Never Rewrite", isOn: Binding(
                                get: { currentAppProfile(profile).neverRewrite },
                                set: {
                                    let current = currentAppProfile(profile)
                                    model.updateAppProfileOverride(
                                        profile,
                                        bundleIdentifier: current.bundleIdentifier,
                                        defaultMode: current.defaultMode,
                                        rewriteStyleHint: current.rewriteStyleHint,
                                        neverRewrite: $0
                                    )
                                }
                            ))
                        }

                        TextField("Rewrite Hint", text: Binding(
                            get: { currentAppProfile(profile).rewriteStyleHint },
                            set: {
                                let current = currentAppProfile(profile)
                                model.updateAppProfileOverride(
                                    profile,
                                    bundleIdentifier: current.bundleIdentifier,
                                    defaultMode: current.defaultMode,
                                    rewriteStyleHint: $0,
                                    neverRewrite: current.neverRewrite
                                )
                            }
                        ))
                    }
                }
            }
        }
    }

    private func currentVocabularyTerm(_ term: PersonalVocabularyTerm) -> PersonalVocabularyTerm {
        model.personalizationSettings.vocabulary.first { $0.id == term.id } ?? term
    }

    private func currentReplacement(_ rule: TextReplacementRule) -> TextReplacementRule {
        model.personalizationSettings.replacements.first { $0.id == rule.id } ?? rule
    }

    private func currentSnippet(_ snippet: VoiceSnippet) -> VoiceSnippet {
        model.personalizationSettings.snippets.first { $0.id == snippet.id } ?? snippet
    }

    private func currentAppProfile(_ profile: AppDictationProfileOverride) -> AppDictationProfileOverride {
        model.personalizationSettings.appProfiles.first { $0.id == profile.id } ?? profile
    }

    private func reloadHostPolicy() {
        hostPolicy = ComputerUseBrowserHostPolicyStore.load()
    }

    private var tracesURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("LLMTraces", isDirectory: true)
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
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
}
