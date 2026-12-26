import AppKit
import SwiftUI

// IME-aware text view
struct IMEAwareTextField: NSViewRepresentable {
    @Binding var text: String
    var displayText: Binding<String>  // Display text (for outline)
    var font: NSFont
    var textColor: NSColor
    var onCommit: () -> Void

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        textView.isRichText = false
        textView.font = font
        textView.textColor = textColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width, .height]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 10000, height: 10000)
        textView.isFieldEditor = false
        textView.delegate = context.coordinator
        return textView
    }

    func updateNSView(_ nsView: NSTextView, context: Context) {
        // Set initial text (first time only)
        if context.coordinator.isFirstUpdate && !text.isEmpty {
            nsView.string = text
            context.coordinator.isFirstUpdate = false
        }
        nsView.font = font
        nsView.textColor = textColor

        // Set focus on first display
        DispatchQueue.main.async {
            if nsView.window?.firstResponder != nsView {
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IMEAwareTextField
        var isFirstUpdate = true

        init(_ parent: IMEAwareTextField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Always update display text (for outline rendering)
            parent.displayText.wrappedValue = textView.string
        }

        func textDidEndEditing(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Update actual text only on commit
            parent.text = textView.string
            parent.displayText.wrappedValue = textView.string
            parent.onCommit()
        }
    }
}
