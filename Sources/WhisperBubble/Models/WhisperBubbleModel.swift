import AppKit
import Combine
import Foundation

enum BubbleMode: Equatable {
    case idle
    case preparing
    case listening
    case finishing
    case inserted
    case copied
    case cancelled
    case undone
    case failed(String)

    var label: String {
        switch self {
        case .idle:
            "Ready"
        case .preparing:
            "Warming up"
        case .listening:
            "Listening"
        case .finishing:
            "Polishing"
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
}

enum HealthState: Equatable {
    case checking(String)
    case ready(String)
    case warning(String)

    var label: String {
        switch self {
        case .checking(let label), .ready(let label), .warning(let label):
            label
        }
    }
}

@MainActor
final class WhisperBubbleModel: ObservableObject {
    @Published var mode: BubbleMode = .idle
    @Published var transcript: String = ""
    @Published private(set) var previewTranscript: String = ""
    @Published var level: Double = 0
    @Published var shortcut: HotKeyShortcut = HotKeyShortcutStore.load()
    @Published var shortcutLabel: String = HotKeyShortcutStore.load().displayName
    @Published var isRecordingShortcut: Bool = false
    @Published var isAccessibilityTrusted: Bool = false
    @Published var isMicrophoneAuthorized: Bool = false
    @Published var dictationMode: DictationMode = DictationSettingsStore.loadMode()
    @Published var voiceCommandsEnabled: Bool = DictationSettingsStore.loadVoiceCommandsEnabled()
    @Published var commandWord: String = DictationSettingsStore.loadCommandWord()
    @Published var transcriptionLanguage: TranscriptionLanguage = DictationSettingsStore.loadLanguage()
    @Published var customLanguageCode: String = DictationSettingsStore.loadCustomLanguageCode()
    @Published var llmSettings: LLMSettings = LLMSettingsStore.load()
    @Published var llmTestHealth: HealthState = .warning("Not tested")
    @Published var proxyHealth: HealthState = .checking("Checking")
    @Published var focusHealth: HealthState = .checking("Checking")
    @Published var launchAtLoginEnabled: Bool = LaunchAtLoginService.isEnabled
    @Published var launchAtLoginStatus: String = LaunchAtLoginService.statusLabel
    @Published var setupDismissed: Bool = DictationSettingsStore.loadSetupDismissed()

    let accessibilityBridge = AccessibilityBridge()
    var onShortcutChanged: ((HotKeyShortcut) -> Void)?
    var onShortcutRecordingChanged: ((Bool) -> Void)?

    weak var bubblePresenter: BubblePresenting?

    private let config = CodexProxyConfig.load()
    private let audioCapture = AudioCaptureService()
    private let shortcutRecorder = ShortcutRecorder()
    private var realtimeClient: RealtimeWhisperClient?
    private var isPushActive = false
    private var isCompleting = false
    private var finishTimer: Timer?
    private var closeTimer: Timer?
    private var previewRevealTask: Task<Void, Never>?
    private var pendingSelectedText: String?
    private var pendingAppContext: AppContext?

    func prepare() {
        isAccessibilityTrusted = accessibilityBridge.isTrusted
        refreshLaunchAtLoginStatus()
        refreshHealth()

        Task {
            let allowed = await AudioCaptureService.requestMicrophonePermission()
            await MainActor.run {
                self.isMicrophoneAuthorized = allowed
            }
        }
    }

    func refreshHealth() {
        isAccessibilityTrusted = accessibilityBridge.isTrusted
        focusHealth = focusedTextTargetHealth()
        proxyHealth = .checking("Checking")

        let config = config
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

    func beginShortcutRecording() {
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

    private func setShortcut(_ newShortcut: HotKeyShortcut) {
        shortcut = newShortcut
        shortcutLabel = newShortcut.displayName
        isRecordingShortcut = false
        HotKeyShortcutStore.save(newShortcut)
        onShortcutChanged?(newShortcut)
        onShortcutRecordingChanged?(false)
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
    }

    func setCustomLanguageCode(_ newValue: String) {
        customLanguageCode = newValue
        DictationSettingsStore.saveCustomLanguageCode(newValue)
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

    func dismissSetupChecklist() {
        setupDismissed = true
        DictationSettingsStore.saveSetupDismissed(true)
    }

    private func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = LaunchAtLoginService.isEnabled
        launchAtLoginStatus = LaunchAtLoginService.statusLabel
    }

    private func focusedTextTargetHealth() -> HealthState {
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

    func beginPushToTalk() {
        guard !isPushActive else { return }
        isPushActive = true
        finishTimer?.invalidate()
        closeTimer?.invalidate()

        isAccessibilityTrusted = accessibilityBridge.isTrusted
        setTranscript("", animated: false)
        level = 0
        mode = .preparing
        isCompleting = false

        let targetFrame = accessibilityBridge.focusedElementFrame()
        pendingSelectedText = accessibilityBridge.selectedText()
        pendingAppContext = accessibilityBridge.frontmostAppContext()
        focusHealth = focusedTextTargetHealth()
        bubblePresenter?.show(near: targetFrame, level: level)

        guard isAccessibilityTrusted else {
            fail("Accessibility grant needs refresh.")
            accessibilityBridge.promptForAccessibilityIfNeeded()
            return
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                let client = RealtimeWhisperClient(
                    config: config,
                    languageCode: currentLanguageCode()
                )
                realtimeClient = client

                client.onDelta = { [weak self] delta in
                    Task { @MainActor in
                        self?.appendTranscriptDelta(delta)
                    }
                }

                client.onCompleted = { [weak self] text in
                    Task { @MainActor in
                        self?.complete(with: text)
                    }
                }

                client.onError = { [weak self] message in
                    Task { @MainActor in
                        self?.fail(message)
                    }
                }

                try await client.connect()
                try audioCapture.start(
                    onChunk: { [weak client] data in
                        client?.sendAudio(data)
                    },
                    onLevel: { [weak self] newLevel in
                        Task { @MainActor in
                            self?.level = newLevel
                            self?.bubblePresenter?.update(level: newLevel)
                        }
                    }
                )

                await MainActor.run {
                    self.mode = .listening
                }
            } catch {
                await MainActor.run {
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    func endPushToTalk() {
        guard isPushActive else { return }
        isPushActive = false
        audioCapture.stop()
        mode = .finishing
        realtimeClient?.commit()

        finishTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.complete(with: self?.transcript ?? "")
            }
        }
    }

    func shutdown() {
        shortcutRecorder.stop()
        audioCapture.stop()
        realtimeClient?.disconnect()
        previewRevealTask?.cancel()
        previewRevealTask = nil
    }

    private func appendTranscriptDelta(_ delta: String) {
        transcript.append(delta)
        retargetPreviewTranscript(to: transcript)
    }

    private func setTranscript(_ newValue: String, animated: Bool) {
        transcript = newValue

        guard animated else {
            previewRevealTask?.cancel()
            previewRevealTask = nil
            previewTranscript = newValue
            return
        }

        retargetPreviewTranscript(to: newValue)
    }

    private func retargetPreviewTranscript(to target: String) {
        previewRevealTask?.cancel()

        guard !target.isEmpty else {
            previewTranscript = ""
            previewRevealTask = nil
            return
        }

        if !target.hasPrefix(previewTranscript) {
            previewTranscript = String(target.prefix(commonPrefixLength(previewTranscript, target)))
        }

        if previewTranscript.isEmpty {
            previewTranscript = String(target.prefix(1))
        }

        previewRevealTask = Task { @MainActor in
            while self.previewTranscript != target, !Task.isCancelled {
                let remaining = target.count - self.previewTranscript.count
                guard remaining > 0 else { break }

                let step = remaining > 140 ? 3 : remaining > 70 ? 2 : 1
                self.previewTranscript = String(target.prefix(self.previewTranscript.count + step))
                try? await Task.sleep(nanoseconds: remaining > 70 ? 6_000_000 : 9_000_000)
            }

            if !Task.isCancelled {
                self.previewTranscript = target
            }
        }
    }

    private func commonPrefixLength(_ lhs: String, _ rhs: String) -> Int {
        var count = 0
        var leftIndex = lhs.startIndex
        var rightIndex = rhs.startIndex

        while leftIndex < lhs.endIndex, rightIndex < rhs.endIndex {
            guard lhs[leftIndex] == rhs[rightIndex] else { break }
            count += 1
            leftIndex = lhs.index(after: leftIndex)
            rightIndex = rhs.index(after: rightIndex)
        }

        return count
    }

    private func complete(with text: String) {
        guard !isCompleting else { return }
        isCompleting = true
        finishTimer?.invalidate()
        Task {
            await completeDictation(with: text)
        }
    }

    private func completeDictation(with text: String) async {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanText.isEmpty else {
            fail("No speech detected.")
            return
        }

        do {
            let command = DictationCommandParser.parse(
                cleanText,
                commandsEnabled: voiceCommandsEnabled,
                commandWord: commandWord
            )

            if command.action == .undoLastInsert {
                accessibilityBridge.undoLastAction()
                setTranscript("", animated: false)
                mode = .undone
                realtimeClient?.disconnect()
                realtimeClient = nil
                scheduleClose()
                return
            }

            if command.action == .cancelToClipboard, command.text.isEmpty {
                setTranscript("", animated: false)
                mode = .cancelled
                realtimeClient?.disconnect()
                realtimeClient = nil
                scheduleClose()
                return
            }

            let effectiveMode = try await effectiveMode(for: command)
            let outputText = try await transformedText(for: command.text, mode: effectiveMode)
            guard !outputText.isEmpty else {
                fail("No text to use.")
                return
            }

            setTranscript(outputText, animated: true)
            perform(command.action, with: outputText)
        } catch {
            fail(error.localizedDescription)
            return
        }

        realtimeClient?.disconnect()
        realtimeClient = nil
        scheduleClose()
    }

    private func fail(_ message: String) {
        audioCapture.stop()
        realtimeClient?.disconnect()
        realtimeClient = nil
        isPushActive = false
        mode = .failed(message)
        scheduleClose(after: 2.2)
    }

    private func scheduleClose(after delay: TimeInterval = 0.8) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.bubblePresenter?.hide()
                self?.mode = .idle
                self?.setTranscript("", animated: false)
                self?.level = 0
                self?.pendingSelectedText = nil
                self?.pendingAppContext = nil
            }
        }
    }

    private func effectiveMode(for command: DictationCommandResult) async throws -> DictationMode {
        if let requestedMode = command.requestedMode {
            return requestedMode
        }

        if command.action != .insert {
            return .raw
        }

        switch dictationMode {
        case .automatic:
            return command.wantsSelectionRewrite ? .rewriteSelection : .raw
        case .rewriteSelection:
            return command.wantsSelectionRewrite || hasPendingSelectedText ? .rewriteSelection : .raw
        default:
            return dictationMode
        }
    }

    private var hasPendingSelectedText: Bool {
        guard let pendingSelectedText else { return false }
        return !pendingSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func transformedText(for text: String, mode rewriteMode: DictationMode) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rewriteMode.needsRewrite else {
            return trimmed
        }

        let selectedText = await selectedTextForRewrite(mode: rewriteMode)
        if rewriteMode == .rewriteSelection, selectedText?.isEmpty ?? true {
            throw WhisperBubbleModelError.missingSelection
        }

        mode = .finishing
        let response = try await LLMService(settings: llmSettings, codexConfig: config)
            .rewrite(
                RewriteRequest(
                    mode: rewriteMode,
                    spokenText: trimmed,
                    selectedText: selectedText,
                    appName: pendingAppContext?.name,
                    bundleIdentifier: pendingAppContext?.bundleIdentifier
                )
            )

        return response.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func selectedTextForRewrite(mode rewriteMode: DictationMode) async -> String? {
        let existing = pendingSelectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing, !existing.isEmpty {
            return existing
        }

        guard rewriteMode == .rewriteSelection else {
            return existing
        }

        let fallback = await accessibilityBridge.selectedTextUsingClipboardFallback()
        pendingSelectedText = fallback
        return fallback?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func perform(_ action: DictationAction, with text: String) {
        switch action {
        case .insert:
            accessibilityBridge.insert(text)
            mode = .inserted
        case .insertAndSubmit:
            accessibilityBridge.insert(text, submit: true)
            mode = .inserted
        case .copyOnly:
            accessibilityBridge.copyToClipboard(text)
            mode = .copied
        case .cancelToClipboard:
            accessibilityBridge.copyToClipboard(text)
            mode = .cancelled
        case .undoLastInsert:
            accessibilityBridge.undoLastAction()
            mode = .undone
        }
    }

    private func currentLanguageCode() -> String? {
        transcriptionLanguage.languageCode(customCode: customLanguageCode)
    }

    private static func shortStatus(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > 28 else { return normalized.isEmpty ? "OK" : normalized }
        return String(normalized.prefix(25)) + "..."
    }
}

private enum WhisperBubbleModelError: LocalizedError {
    case missingSelection

    var errorDescription: String? {
        switch self {
        case .missingSelection:
            "No selected text found."
        }
    }
}
