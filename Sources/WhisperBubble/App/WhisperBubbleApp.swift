import AppKit
import Carbon
import SwiftUI

@main
struct WhisperBubbleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: appDelegate.model)
        } label: {
            MenuBarExtraLabel(model: appDelegate.model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: appDelegate.model)
        }

        Window("History", id: "history") {
            HistoryView(model: appDelegate.model)
        }
        .defaultSize(width: 560, height: 460)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = WhisperBubbleModel()

    private var pushHotKey: GlobalHotKey?
    private var askHotKey: GlobalHotKey?
    private var bubbleWindow: BubbleWindowController?
    private var settingsWindow: SettingsWindowController?
    private var tutorialWindow: TutorialWindowController?
    private var escapeMonitors: [Any] = []
    private var lastShortcutReleaseAt: Date?
    private var shortcutIsDown = false
    private var pendingAskHoldTask: Task<Void, Never>?
    private var suppressNextShortcutRelease = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let bubbleWindow = BubbleWindowController(model: model)
        self.bubbleWindow = bubbleWindow

        model.bubblePresenter = bubbleWindow
        model.computerUseActionVisualizer = bubbleWindow
        model.onShortcutChanged = { [weak self] shortcut in
            self?.registerPushHotKey(shortcut)
        }
        model.onAskShortcutChanged = { [weak self] shortcut in
            self?.registerAskHotKey(shortcut)
        }
        model.onShortcutRecordingChanged = { [weak self] isRecording in
            if isRecording {
                self?.unregisterHotKeys()
            } else {
                self?.registerHotKeys()
            }
        }
        model.onSettingsRequested = { [weak self] in
            self?.showSettingsWindow()
        }
        model.onTutorialRequested = { [weak self] in
            self?.showTutorialWindow()
        }
        model.accessibilityBridge.promptForAccessibilityIfNeeded()
        model.prepare()
        installEscapeCancelMonitor()

        registerHotKeys()
        if model.tutorialVisible {
            showTutorialWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        unregisterHotKeys()
        pendingAskHoldTask?.cancel()
        for monitor in escapeMonitors {
            NSEvent.removeMonitor(monitor)
        }
        escapeMonitors = []
        settingsWindow?.close()
        settingsWindow = nil
        tutorialWindow?.close()
        tutorialWindow = nil
        model.shutdown()
    }

    private func installEscapeCancelMonitor() {
        let handler: (NSEvent) -> Void = { [weak model] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return }
            Task { @MainActor in
                model?.cancelActiveOperation()
            }
        }
        if let localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            if event.keyCode == UInt16(kVK_Escape) {
                Task { @MainActor in
                    self.model.cancelActiveOperation()
                }
                return nil
            }
            return event
        }) {
            escapeMonitors.append(localMonitor)
        }
        if let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler) {
            escapeMonitors.append(globalMonitor)
        }
    }

    private func unregisterHotKeys() {
        pushHotKey?.unregister()
        askHotKey?.unregister()
        pushHotKey = nil
        askHotKey = nil
    }

    private func registerHotKeys() {
        registerPushHotKey(model.shortcut)
        registerAskHotKey(model.askShortcut)
    }

    private func registerPushHotKey(_ shortcut: HotKeyShortcut) {
        pushHotKey?.unregister()
        do {
            pushHotKey = try GlobalHotKey(
                keyCode: shortcut.keyCode,
                modifiers: shortcut.modifiers,
                identifier: 1,
                onPress: { [weak self] in self?.handleShortcutPress() },
                onRelease: { [weak self] releaseModifiers in
                    self?.handleShortcutRelease(releaseModifiers: releaseModifiers)
                }
            )
            model.updateShortcutRegistrationStatus(nil)
        } catch {
            pushHotKey = nil
            MetricsStore.shared.increment(MetricKey.hotkeyRegistrationFailure)
            model.updateShortcutRegistrationStatus(error)
        }
    }

    private func registerAskHotKey(_ shortcut: HotKeyShortcut?) {
        askHotKey?.unregister()
        guard let shortcut else {
            askHotKey = nil
            model.updateAskShortcutRegistrationStatus(nil)
            return
        }

        do {
            askHotKey = try GlobalHotKey(
                keyCode: shortcut.keyCode,
                modifiers: shortcut.modifiers,
                identifier: 2,
                onPress: { [weak self] in self?.handleAskShortcutPress() },
                onRelease: { [weak self] _ in
                    self?.handleAskShortcutRelease()
                }
            )
            model.updateAskShortcutRegistrationStatus(nil)
        } catch {
            askHotKey = nil
            MetricsStore.shared.increment(MetricKey.hotkeyRegistrationFailure)
            model.updateAskShortcutRegistrationStatus(error)
        }
    }

    private func handleShortcutPress() {
        let now = Date()
        shortcutIsDown = true

        if model.isHandsFreeListening {
            suppressNextShortcutRelease = true
            pendingAskHoldTask?.cancel()
            pendingAskHoldTask = nil
            model.stopHandsFreeDictation()
            return
        }

        switch ShortcutGesturePolicy.pressIntent(now: now, lastReleaseAt: lastShortcutReleaseAt) {
        case .pushToTalk:
            model.beginPushToTalk()
        case .doubleTapCandidate:
            pendingAskHoldTask?.cancel()
            pendingAskHoldTask = Task { [weak self] in
                try? await Task.sleep(
                    nanoseconds: UInt64(ShortcutGesturePolicy.askHoldDelay * 1_000_000_000)
                )
                await MainActor.run {
                    guard let self,
                          self.shortcutIsDown,
                          self.pendingAskHoldTask != nil
                    else {
                        return
                    }
                    self.pendingAskHoldTask = nil
                    self.lastShortcutReleaseAt = nil
                    self.model.beginAskPushToTalk()
                }
            }
        }
    }

    private func handleShortcutRelease(releaseModifiers: UInt32) {
        shortcutIsDown = false

        if suppressNextShortcutRelease {
            suppressNextShortcutRelease = false
            lastShortcutReleaseAt = Date()
            return
        }

        if let pendingAskHoldTask {
            pendingAskHoldTask.cancel()
            self.pendingAskHoldTask = nil
            lastShortcutReleaseAt = nil
            model.beginLockedPushToTalk()
            return
        }

        model.endPushToTalk(releaseModifiers: releaseModifiers)
        lastShortcutReleaseAt = Date()
    }

    private func handleAskShortcutPress() {
        pendingAskHoldTask?.cancel()
        pendingAskHoldTask = nil
        shortcutIsDown = false
        lastShortcutReleaseAt = nil
        model.beginAskPushToTalk()
    }

    private func handleAskShortcutRelease() {
        model.endPushToTalk(releaseModifiers: 0)
    }

    private func showTutorialWindow() {
        if tutorialWindow == nil {
            tutorialWindow = TutorialWindowController(model: model)
        }
        tutorialWindow?.show()
    }

    private func showSettingsWindow() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(model: model)
        }
        settingsWindow?.show()
    }
}

private struct MenuBarExtraLabel: View {
    @ObservedObject var model: WhisperBubbleModel

    var body: some View {
        Label("WhisperBubble", systemImage: model.mode.menuBarSystemImage)
    }
}

private extension BubbleMode {
    var menuBarSystemImage: String {
        switch self {
        case .preparing, .reconnecting, .listening, .askListening, .offlineListening,
             .finishing, .offlineTranscribing, .askThinking:
            "waveform.circle.fill"
        default:
            "waveform"
        }
    }
}
