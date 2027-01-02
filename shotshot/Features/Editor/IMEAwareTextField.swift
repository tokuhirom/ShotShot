import AppKit
import SwiftUI

/// The text field of the text tool: an NSTextView (so input methods work) that draws the same
/// white outline as a committed text annotation, around its own glyphs.
///
/// The text starts `inset` points from the view's top-left corner (room for the outline, which
/// a view cannot draw outside its bounds); place the view that much up and to the left of where
/// the text goes. Its size follows the text: SwiftUI asks for it in `sizeThatFits`.
struct IMEAwareTextField: NSViewRepresentable {
    @Binding var text: String
    var displayText: Binding<String>  // Latest text, including uncommitted input
    var font: NSFont
    var textColor: NSColor
    var onCommit: () -> Void

    /// Distance from the view's top-left corner to the text's.
    static func inset(for font: NSFont) -> CGFloat {
        OutlinedTextView.outlineWidth(for: font) + 1
    }

    func makeNSView(context: Context) -> OutlinedTextView {
        let textView = OutlinedTextView()
        textView.isRichText = false
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        // SwiftUI sizes the view (sizeThatFits); AppKit must not resize it on its own.
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isFieldEditor = false
        textView.delegate = context.coordinator
        apply(to: textView)
        if !text.isEmpty {
            textView.string = text
        }
        return textView
    }

    func updateNSView(_ nsView: OutlinedTextView, context: Context) {
        context.coordinator.parent = self
        apply(to: nsView)

        // Take the focus once, when the field appears.
        if !context.coordinator.didFocus {
            context.coordinator.didFocus = true
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OutlinedTextView, context: Context) -> CGSize? {
        nsView.fittingTextSize()
    }

    private func apply(to textView: OutlinedTextView) {
        let inset = Self.inset(for: font)
        if textView.font != font { textView.font = font }
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.typingAttributes = [.font: font, .foregroundColor: textColor]
        textView.textContainerInset = NSSize(width: inset, height: inset)
        textView.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IMEAwareTextField
        var didFocus = false

        init(_ parent: IMEAwareTextField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.displayText.wrappedValue = textView.string
            textView.needsDisplay = true
        }

        func textDidEndEditing(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            parent.displayText.wrappedValue = textView.string
            parent.onCommit()
        }

        /// Esc commits the text (as clicking elsewhere does). While an input method is
        /// composing, Esc goes to it instead and never gets here.
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.cancelOperation(_:)), !textView.hasMarkedText() else {
                return false
            }
            textView.window?.makeFirstResponder(nil)
            return true
        }
    }
}

/// An NSTextView that draws a white outline around its text, like `TextTool` does.
final class OutlinedTextView: NSTextView {
    static func outlineWidth(for font: NSFont) -> CGFloat {
        font.pointSize * 0.08
    }

    /// The size the view needs: the laid-out text (at least one empty line, so the caret
    /// fits) plus the insets, and room for the caret after the last character.
    func fittingTextSize() -> CGSize {
        guard let layoutManager, let textContainer else { return CGSize(width: 100, height: 20) }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let lineHeight = layoutManager.defaultLineHeight(for: font ?? .systemFont(ofSize: 12))
        let inset = textContainerInset
        return CGSize(
            width: ceil(used.width) + inset.width * 2 + 2,
            height: ceil(max(used.height, lineHeight)) + inset.height * 2
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        if let font, !string.isEmpty {
            let width = Self.outlineWidth(for: font)
            let outline = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white])
            let origin = textContainerOrigin
            let size = CGSize(width: 100_000, height: 100_000)
            for (dx, dy) in [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)] as [(CGFloat, CGFloat)] {
                outline.draw(
                    with: CGRect(origin: CGPoint(x: origin.x + dx * width, y: origin.y + dy * width), size: size),
                    options: [.usesLineFragmentOrigin]
                )
            }
        }
        super.draw(dirtyRect)
    }
}
