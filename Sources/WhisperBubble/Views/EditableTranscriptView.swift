import AppKit
import Carbon
import SwiftUI

struct EditableTranscriptView: NSViewRepresentable {
    @Binding var text: String
    let onCommit: () -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void
    let onCopy: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = TranscriptTextView()
        textView.delegate = context.coordinator
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.string = text
        textView.onCommit = onCommit
        textView.onSubmit = onSubmit
        textView.onCancel = onCancel
        textView.onCopyAll = onCopy

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        context.coordinator.textView = textView

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
            textView.selectAll(nil)
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        textView.onCommit = onCommit
        textView.onSubmit = onSubmit
        textView.onCancel = onCancel
        textView.onCopyAll = onCopy

        if textView.string != text {
            textView.string = text
        }

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EditableTranscriptView
        fileprivate weak var textView: TranscriptTextView?

        init(_ parent: EditableTranscriptView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

fileprivate final class TranscriptTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCopyAll: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case UInt16(kVK_Return):
            if event.modifierFlags.contains(.command) {
                onSubmit?()
            } else if event.modifierFlags.intersection([.shift, .option]).isEmpty {
                onCommit?()
            } else {
                super.keyDown(with: event)
            }
        case UInt16(kVK_Escape):
            onCancel?()
        default:
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers?.lowercased() == "c",
               selectedRange().length == 0 {
                onCopyAll?()
                return
            }
            super.keyDown(with: event)
        }
    }
}
