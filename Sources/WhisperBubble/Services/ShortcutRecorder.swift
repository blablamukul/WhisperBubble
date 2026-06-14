import AppKit
import Carbon

@MainActor
final class ShortcutRecorder {
    private var monitor: Any?

    var isRecording: Bool {
        monitor != nil
    }

    func start(onCapture: @escaping (HotKeyShortcut) -> Void, onCancel: @escaping () -> Void) {
        stop()

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == UInt16(kVK_Escape) {
                self?.stop()
                onCancel()
                return nil
            }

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
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
