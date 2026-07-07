import AppKit
import Foundation

extension WhisperBubbleModel {
    func prepare() {
        isAccessibilityTrusted = accessibilityBridge.isTrusted
        historyEntries = DictationHistoryStore.shared.loadEntries()
        computerUseRoutines = ComputerUseRoutineStore.shared.load()
        personalizationSettings = PersonalizationSettingsStore.load()
        computerUseCoordinator.start()
        refreshLaunchAtLoginStatus()
        refreshHealth()
        currentSession.ensurePrewarmed()

        Task {
            let allowed = await AudioCaptureService.requestMicrophonePermission()
            await MainActor.run {
                self.isMicrophoneAuthorized = allowed
            }
        }
    }

    func refreshHealth() {
        let config = configProvider.refreshIfNeeded()
        isAccessibilityTrusted = accessibilityBridge.isTrusted
        focusHealth = focusedTextTargetHealth()
        proxyHealth = .checking("Checking")
        currentSession.ensurePrewarmed()

        Task {
            let reachable = await ProxyHealthService.check(config: config)
            await MainActor.run {
                self.proxyHealth = reachable ? .ready("Reachable") : .warning("Offline")
            }
        }
    }

    func setLaunchAtLoginEnabled(_ isEnabled: Bool) {
        do {
            try LaunchAtLoginService.setEnabled(isEnabled)
            refreshLaunchAtLoginStatus()
        } catch {
            launchAtLoginEnabled = LaunchAtLoginService.isEnabled
            launchAtLoginStatus = error.localizedDescription
        }
    }

    func setPrewarmConnectionEnabled(_ enabled: Bool) {
        prewarmConnectionEnabled = enabled
        AdvancedSettingsStore.savePrewarmEnabled(enabled)
        if enabled {
            currentSession.ensurePrewarmed()
        } else {
            currentSession.clearPrewarm()
        }
    }

    func setMetricsOptOut(_ optOut: Bool) {
        metricsOptOut = optOut
        AdvancedSettingsStore.saveMetricsOptOut(optOut)
    }

    func beginShortcutRecording() {
        if isRecordingAskShortcut {
            isRecordingAskShortcut = false
            askShortcutLabel = askShortcut?.displayName ?? "Not set"
        }
        isRecordingShortcut = true
        shortcutLabel = "Press keys..."
        onShortcutRecordingChanged?(true)

        shortcutRecorder.start(
            onCapture: { [weak self] shortcut in
                Task { @MainActor in
                    self?.setShortcut(shortcut)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.isRecordingShortcut = false
                    self?.shortcutLabel = self?.shortcut.displayName ?? HotKeyShortcut.default.displayName
                    self?.onShortcutRecordingChanged?(false)
                }
            }
        )
    }

    func cancelShortcutRecording() {
        shortcutRecorder.stop()
        isRecordingShortcut = false
        shortcutLabel = shortcut.displayName
        onShortcutRecordingChanged?(false)
    }

    func beginAskShortcutRecording() {
        if isRecordingShortcut {
            isRecordingShortcut = false
            shortcutLabel = shortcut.displayName
        }
        isRecordingAskShortcut = true
        askShortcutLabel = "Press keys..."
        onShortcutRecordingChanged?(true)

        shortcutRecorder.start(
            onCapture: { [weak self] shortcut in
                Task { @MainActor in
                    self?.setAskShortcut(shortcut)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.isRecordingAskShortcut = false
                    self?.askShortcutLabel = self?.askShortcut?.displayName ?? "Not set"
                    self?.onShortcutRecordingChanged?(false)
                }
            }
        )
    }

    func cancelAskShortcutRecording() {
        shortcutRecorder.stop()
        isRecordingAskShortcut = false
        askShortcutLabel = askShortcut?.displayName ?? "Not set"
        onShortcutRecordingChanged?(false)
    }

    func clearAskShortcut() {
        if isRecordingAskShortcut {
            shortcutRecorder.stop()
            isRecordingAskShortcut = false
        }
        askShortcut = nil
        askShortcutLabel = "Not set"
        askShortcutHealth = .warning("Not set")
        AskHotKeyShortcutStore.remove()
        onAskShortcutChanged?(nil)
    }

    func updateShortcutRegistrationStatus(_ error: Error?) {
        if let error {
            shortcutHealth = .warning(Self.shortStatus(error.localizedDescription))
        } else {
            shortcutHealth = .ready("Ready")
        }
    }

    func updateAskShortcutRegistrationStatus(_ error: Error?) {
        guard askShortcut != nil else {
            askShortcutHealth = .warning("Not set")
            return
        }

        if let error {
            askShortcutHealth = .warning(Self.shortStatus(error.localizedDescription))
        } else {
            askShortcutHealth = .ready("Ready")
        }
    }

    func setDictationMode(_ newValue: DictationMode) {
        dictationMode = newValue
        DictationSettingsStore.saveMode(newValue)
    }

    func setVoiceCommandsEnabled(_ newValue: Bool) {
        voiceCommandsEnabled = newValue
        DictationSettingsStore.saveVoiceCommandsEnabled(newValue)
    }

    func setCommandWord(_ newValue: String) {
        commandWord = newValue
        DictationSettingsStore.saveCommandWord(newValue)
    }

    func setTranscriptionLanguage(_ newValue: TranscriptionLanguage) {
        transcriptionLanguage = newValue
        DictationSettingsStore.saveLanguage(newValue)
        currentSession.ensurePrewarmed()
    }

    func setCustomLanguageCode(_ newValue: String) {
        customLanguageCode = newValue
        DictationSettingsStore.saveCustomLanguageCode(newValue)
        currentSession.ensurePrewarmed()
    }

    func setSoundCuesEnabled(_ newValue: Bool) {
        soundCuesEnabled = newValue
        DictationSettingsStore.saveSoundCuesEnabled(newValue)
    }

    func setHandsFreeSilenceDuration(_ newValue: Double) {
        handsFreeSilenceDuration = max(1.0, min(8.0, newValue))
        DictationSettingsStore.saveHandsFreeSilenceDuration(handsFreeSilenceDuration)
    }

    func setHandsFreeSilenceThreshold(_ newValue: Double) {
        handsFreeSilenceThreshold = max(0.005, min(0.2, newValue))
        DictationSettingsStore.saveHandsFreeSilenceThreshold(handsFreeSilenceThreshold)
    }

    func setHistoryEnabled(_ newValue: Bool) {
        historyEnabled = newValue
        DictationSettingsStore.saveHistoryEnabled(newValue)
    }

    func clearHistory() {
        DictationHistoryStore.shared.clear()
        historyEntries = []
    }

    var canSaveCurrentRoutine: Bool {
        computerUseCoordinator.canSaveCurrentRoutine(mode: mode)
    }

    func saveCurrentRoutine() {
        computerUseCoordinator.saveCurrentRoutine()
    }

    func renameRoutine(_ routine: ComputerUseRoutine, to name: String) {
        ComputerUseRoutineStore.shared.rename(id: routine.id, to: name)
        computerUseRoutines = ComputerUseRoutineStore.shared.load()
    }

    func deleteRoutine(_ routine: ComputerUseRoutine) {
        ComputerUseRoutineStore.shared.delete(id: routine.id)
        computerUseRoutines = ComputerUseRoutineStore.shared.load()
    }

    func copyHistoryEntry(_ entry: DictationHistoryEntry) {
        accessibilityBridge.copyToClipboard(entry.finalText)
    }

    func reinsertHistoryEntry(_ entry: DictationHistoryEntry) {
        Task {
            if let bundleIdentifier = entry.targetBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
               !bundleIdentifier.isEmpty {
                accessibilityBridge.activateApplication(bundleIdentifier: bundleIdentifier)
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
            let result = await insertionService.insert(entry.finalText)
            if result.inserted {
                recordHistory(
                    finalText: entry.finalText,
                    rawTranscript: entry.rawTranscript,
                    action: .insert,
                    outcome: .inserted,
                    appContext: accessibilityBridge.frontmostAppContext()
                )
            } else if result.copiedInstead {
                recordHistory(
                    finalText: entry.finalText,
                    rawTranscript: entry.rawTranscript,
                    action: .copyOnly,
                    outcome: .copied,
                    appContext: accessibilityBridge.frontmostAppContext()
                )
            } else {
                transcript = entry.finalText
                pendingFocusedFrame = accessibilityBridge.focusedElementFrame()
                fail(result.message)
            }
        }
    }

    func addVocabularyTerm(_ value: String) {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        personalizationSettings.vocabulary.append(PersonalVocabularyTerm(value: cleaned))
        savePersonalization()
    }

    func removeVocabularyTerm(_ term: PersonalVocabularyTerm) {
        personalizationSettings.vocabulary.removeAll { $0.id == term.id }
        savePersonalization()
    }

    func updateVocabularyTerm(_ term: PersonalVocabularyTerm, value: String) {
        personalizationSettings.updateVocabularyTerm(term, value: value)
        savePersonalization()
    }

    func addReplacement(trigger: String, replacement: String) {
        let cleanedTrigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedReplacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTrigger.isEmpty, !cleanedReplacement.isEmpty else { return }
        personalizationSettings.replacements.append(
            TextReplacementRule(trigger: cleanedTrigger, replacement: cleanedReplacement)
        )
        savePersonalization()
    }

    func removeReplacement(_ rule: TextReplacementRule) {
        personalizationSettings.replacements.removeAll { $0.id == rule.id }
        savePersonalization()
    }

    func updateReplacement(_ rule: TextReplacementRule, trigger: String, replacement: String) {
        personalizationSettings.updateReplacement(rule, trigger: trigger, replacement: replacement)
        savePersonalization()
    }

    func addSnippet(trigger: String, expansion: String) {
        let cleanedTrigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedExpansion = expansion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTrigger.isEmpty, !cleanedExpansion.isEmpty else { return }
        personalizationSettings.snippets.append(
            VoiceSnippet(trigger: cleanedTrigger, expansion: cleanedExpansion)
        )
        savePersonalization()
    }

    func removeSnippet(_ snippet: VoiceSnippet) {
        personalizationSettings.snippets.removeAll { $0.id == snippet.id }
        savePersonalization()
    }

    func updateSnippet(_ snippet: VoiceSnippet, trigger: String, expansion: String) {
        personalizationSettings.updateSnippet(snippet, trigger: trigger, expansion: expansion)
        savePersonalization()
    }

    func addAppProfileOverride(
        bundleIdentifier: String,
        defaultMode: DictationMode?,
        rewriteStyleHint: String,
        neverRewrite: Bool
    ) {
        let cleanedBundle = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedBundle.isEmpty else { return }
        personalizationSettings.appProfiles.removeAll {
            $0.bundleIdentifier.caseInsensitiveCompare(cleanedBundle) == .orderedSame
        }
        personalizationSettings.appProfiles.append(
            AppDictationProfileOverride(
                bundleIdentifier: cleanedBundle,
                defaultMode: defaultMode,
                rewriteStyleHint: rewriteStyleHint.trimmingCharacters(in: .whitespacesAndNewlines),
                neverRewrite: neverRewrite
            )
        )
        savePersonalization()
    }

    func removeAppProfileOverride(_ override: AppDictationProfileOverride) {
        personalizationSettings.appProfiles.removeAll { $0.id == override.id }
        savePersonalization()
    }

    func updateAppProfileOverride(
        _ override: AppDictationProfileOverride,
        bundleIdentifier: String,
        defaultMode: DictationMode?,
        rewriteStyleHint: String,
        neverRewrite: Bool
    ) {
        personalizationSettings.updateAppProfileOverride(
            override,
            bundleIdentifier: bundleIdentifier,
            defaultMode: defaultMode,
            rewriteStyleHint: rewriteStyleHint,
            neverRewrite: neverRewrite
        )
        savePersonalization()
    }

    func setLLMProvider(_ newValue: LLMProviderKind) {
        llmSettings.provider = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func setAzureModelName(_ newValue: String) {
        llmSettings.azureModelName = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func setGeminiModelName(_ newValue: String) {
        llmSettings.geminiModelName = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func setComputerUseProvider(_ newValue: ComputerUseProviderKind) {
        llmSettings.computerUseProvider = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setAnthropicComputerUseModelName(_ newValue: String) {
        llmSettings.anthropicComputerUseModelName = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setAnthropicAPIKey(_ newValue: String) {
        llmSettings.anthropicAPIKey = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setComputerUseNativeTools(_ newValue: Bool) {
        llmSettings.computerUseNativeTools = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setAzureComputerUseModelName(_ newValue: String) {
        llmSettings.azureComputerUseModelName = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setGeminiComputerUseModelName(_ newValue: String) {
        llmSettings.geminiComputerUseModelName = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setAzureComputerUseReasoningEffort(_ newValue: OpenAIReasoningEffort) {
        llmSettings.azureComputerUseReasoningEffort = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setGeminiComputerUseThinkingLevel(_ newValue: GeminiThinkingLevel) {
        llmSettings.geminiComputerUseThinkingLevel = newValue
        LLMSettingsStore.save(llmSettings)
        computerUseLLMHealth = .warning("Not tested")
    }

    func setComputerUseFullAccess(_ newValue: Bool) {
        llmSettings.computerUseFullAccess = newValue
        LLMSettingsStore.save(llmSettings)
    }

    func setGeminiAPIKey(_ newValue: String) {
        llmSettings.geminiAPIKey = newValue
        LLMSettingsStore.save(llmSettings)
        llmTestHealth = .warning("Not tested")
    }

    func testLLM() {
        llmTestHealth = .checking("Testing")
        let service = LLMService(settings: llmSettings, codexConfig: config)
        Task {
            do {
                let result = try await service.test()
                await MainActor.run {
                    self.llmTestHealth = .ready(Self.shortStatus(result))
                }
            } catch {
                await MainActor.run {
                    self.llmTestHealth = .warning(Self.shortStatus(error.localizedDescription))
                }
            }
        }
    }

    func testComputerUseLLM() {
        computerUseLLMHealth = .checking("Testing")
        let service = LLMService(settings: llmSettings, codexConfig: config)
        Task {
            do {
                let result = try await service.testComputerUseAgent()
                await MainActor.run {
                    self.computerUseLLMHealth = .ready(Self.shortStatus(result))
                }
            } catch {
                await MainActor.run {
                    self.computerUseLLMHealth = .warning(Self.shortStatus(error.localizedDescription))
                }
            }
        }
    }

    func dismissSetupChecklist() {
        setupDismissed = true
        DictationSettingsStore.saveSetupDismissed(true)
    }

    func advanceTutorial() {
        guard tutorialPageIndex < TutorialPage.pages.count - 1 else {
            dismissTutorial()
            return
        }
        tutorialPageIndex += 1
    }

    func dismissTutorial() {
        tutorialVisible = false
        tutorialPageIndex = 0
        DictationSettingsStore.saveTutorialDismissed(true)
    }

    func showSettings() {
        onSettingsRequested?()
    }

    func showTutorial() {
        tutorialPageIndex = 0
        tutorialVisible = true
        onTutorialRequested?()
    }

    private func setShortcut(_ newShortcut: HotKeyShortcut) {
        shortcut = newShortcut
        shortcutLabel = newShortcut.displayName
        shortcutHealth = .checking("Registering")
        isRecordingShortcut = false
        HotKeyShortcutStore.save(newShortcut)
        onShortcutChanged?(newShortcut)
        onShortcutRecordingChanged?(false)
    }

    private func setAskShortcut(_ newShortcut: HotKeyShortcut) {
        askShortcut = newShortcut
        askShortcutLabel = newShortcut.displayName
        askShortcutHealth = .checking("Registering")
        isRecordingAskShortcut = false
        AskHotKeyShortcutStore.save(newShortcut)
        onAskShortcutChanged?(newShortcut)
        onShortcutRecordingChanged?(false)
    }

    private func savePersonalization() {
        PersonalizationSettingsStore.save(personalizationSettings)
    }

    private func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = LaunchAtLoginService.isEnabled
        launchAtLoginStatus = LaunchAtLoginService.statusLabel
    }

    func focusedTextTargetHealth() -> HealthState {
        guard isAccessibilityTrusted else {
            return .warning("Needs permission")
        }

        if accessibilityBridge.frontmostAppContext().bundleIdentifier == "com.mukul.WhisperBubble" {
            return .checking("Use shortcut")
        }

        return accessibilityBridge.hasFocusedTextTarget()
            ? .ready("Detected")
            : .warning("No text field")
    }

    private static func shortStatus(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > 28 else { return normalized.isEmpty ? "OK" : normalized }
        return String(normalized.prefix(25)) + "..."
    }
}
