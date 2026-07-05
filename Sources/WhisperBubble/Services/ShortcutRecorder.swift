import AppKit
import Carbon

@MainActor
final class ShortcutRecorder {
    private var monitor: Any?
    private var pendingModifierCapture: DispatchWorkItem?
    private static let modifierOnlyCaptureDelay: TimeInterval = 0.35

    var isRecording: Bool {
        monitor != nil
    }

    func start(onCapture: @escaping (HotKeyShortcut) -> Void, onCancel: @escaping () -> Void) {
        stop()

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            if event.keyCode == UInt16(kVK_Escape) {
                self?.stop()
                onCancel()
                return nil
            }

            if event.type == .flagsChanged {
                self?.pendingModifierCapture?.cancel()
                guard let shortcut = HotKeyShortcut.from(event: event),
                      shortcut.isModifierOnly
                else {
                    return nil
                }

                let workItem = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.isRecording
                    else {
                        return
                    }
                    self.stop()
                    onCapture(shortcut)
                }
                self?.pendingModifierCapture = workItem
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + Self.modifierOnlyCaptureDelay,
                    execute: workItem
                )
                return nil
            }

            self?.pendingModifierCapture?.cancel()
            self?.pendingModifierCapture = nil

            guard let shortcut = HotKeyShortcut.from(event: event) else {
                NSSound.beep()
                return nil
            }

            self?.stop()
            onCapture(shortcut)
            return nil
        }
    }

    func stop() {
        pendingModifierCapture?.cancel()
        pendingModifierCapture = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
