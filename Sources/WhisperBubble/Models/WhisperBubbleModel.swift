import AppKit
import Combine
import Foundation

enum BubbleMode: Equatable {
    case idle
    case preparing
    case listening
    case finishing
    case inserted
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
        case .failed:
            "Could not transcribe"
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
    @Published var level: Double = 0
    @Published var shortcut: HotKeyShortcut = HotKeyShortcutStore.load()
    @Published var shortcutLabel: String = HotKeyShortcutStore.load().displayName
    @Published var isRecordingShortcut: Bool = false
    @Published var isAccessibilityTrusted: Bool = false
    @Published var isMicrophoneAuthorized: Bool = false
    @Published private(set) var glassLiquidity: Double = GlassAppearanceStore.load()
    @Published var proxyHealth: HealthState = .checking("Checking")
    @Published var focusHealth: HealthState = .checking("Checking")
    @Published var launchAtLoginEnabled: Bool = LaunchAtLoginService.isEnabled
    @Published var launchAtLoginStatus: String = LaunchAtLoginService.statusLabel

    let accessibilityBridge = AccessibilityBridge()
    var onShortcutChanged: ((HotKeyShortcut) -> Void)?
    var onShortcutRecordingChanged: ((Bool) -> Void)?

    weak var bubblePresenter: BubblePresenting?

    private let config = CodexProxyConfig.load()
    private let audioCapture = AudioCaptureService()
    private let shortcutRecorder = ShortcutRecorder()
    private var realtimeClient: RealtimeWhisperClient?
    private var isPushActive = false
    private var finishTimer: Timer?
    private var closeTimer: Timer?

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

    func setGlassLiquidity(_ newValue: Double) {
        let clamped = GlassAppearanceStore.clamp(newValue)
        glassLiquidity = clamped
        GlassAppearanceStore.save(clamped)
    }

    private func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = LaunchAtLoginService.isEnabled
        launchAtLoginStatus = LaunchAtLoginService.statusLabel
    }

    private func focusedTextTargetHealth() -> HealthState {
        guard isAccessibilityTrusted else {
            return .warning("Needs permission")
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
        transcript = ""
        level = 0
        mode = .preparing

        let targetFrame = accessibilityBridge.focusedElementFrame()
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
                let client = RealtimeWhisperClient(config: config)
                realtimeClient = client

                client.onDelta = { [weak self] delta in
                    Task { @MainActor in
                        self?.transcript.append(delta)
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
    }

    private func complete(with text: String) {
        finishTimer?.invalidate()
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanText.isEmpty else {
            fail("No speech detected.")
            return
        }

        transcript = cleanText
        accessibilityBridge.insert(cleanText)
        mode = .inserted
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
                self?.transcript = ""
                self?.level = 0
            }
        }
    }
}

enum GlassAppearanceStore {
    private static let liquidityKey = "WhisperBubble.glassLiquidity"
    static let defaultLiquidity = 0.82

    static func load() -> Double {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: liquidityKey) != nil else {
            return defaultLiquidity
        }
        return clamp(defaults.double(forKey: liquidityKey))
    }

    static func save(_ value: Double) {
        UserDefaults.standard.set(clamp(value), forKey: liquidityKey)
    }

    static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
