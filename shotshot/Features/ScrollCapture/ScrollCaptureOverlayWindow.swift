import AppKit
import Foundation

/// Overlay shown during scroll capture: a dashed border around the selection and a badge with
/// the capture count and a Done button.
///
/// They are two windows. The border lets every mouse and scroll event through
/// (`ignoresMouseEvents`), so the user can scroll the app under the selection; a single window
/// over the selection used to swallow the scroll events, and nothing was ever captured. The
/// badge sits outside the selection and takes clicks.
@MainActor
final class ScrollCaptureOverlayWindow {
    let borderWindow: NSWindow
    let badgeWindow: NSWindow
    private let borderView: ScrollCaptureBorderView
    private let badgeView: ScrollCaptureBadgeView
    private var keyMonitor: Any?
    private var isDoneTriggered = false

    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?

    var windows: [NSWindow] { [borderWindow, badgeWindow] }

    /// - Parameters:
    ///   - selectionRect: the selection in screen coordinates (bottom-left origin).
    ///   - screenFrame: the frame of the screen the selection is on.
    init(selectionRect: CGRect, screenFrame: CGRect) {
        badgeView = ScrollCaptureBadgeView()
        let layout = Self.layout(
            selectionRect: selectionRect,
            screenFrame: screenFrame,
            badgeWidth: badgeView.preferredWidth
        )

        borderWindow = Self.makeOverlayWindow(frame: layout.borderFrame)
        borderWindow.ignoresMouseEvents = true
        borderView = ScrollCaptureBorderView(frame: NSRect(origin: .zero, size: layout.borderFrame.size))
        borderWindow.contentView = borderView

        badgeWindow = Self.makeOverlayWindow(frame: layout.badgeFrame)
        badgeWindow.ignoresMouseEvents = false
        badgeView.frame = NSRect(origin: .zero, size: layout.badgeFrame.size)
        badgeWindow.contentView = badgeView

        badgeView.onDone = { [weak self] in
            self?.handleDone()
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {  // Escape
                self?.onCancel?()
                return nil
            } else if event.keyCode == 36 {  // Enter
                self?.handleDone()
                return nil
            }
            return event
        }
    }

    struct Layout: Equatable, Sendable {
        /// Screen frame of the border window (bottom-left origin).
        var borderFrame: CGRect
        /// Screen frame of the badge window.
        var badgeFrame: CGRect
    }

    nonisolated static let borderLineWidth: CGFloat = 3
    nonisolated static let borderPadding: CGFloat = 4
    nonisolated static let badgeHeight: CGFloat = 32
    nonisolated static let badgeGap: CGFloat = 8

    /// Window frames for a selection in screen coordinates (bottom-left origin): the border sits
    /// just outside the selection, the badge below its bottom-left corner, or above it when there
    /// is no room below on the screen, or inside its bottom-left corner when there is room for
    /// neither (the only case where the badge covers part of the selection).
    nonisolated static func layout(selectionRect: CGRect, screenFrame: CGRect, badgeWidth: CGFloat) -> Layout {
        let outset = borderPadding + borderLineWidth
        let border = selectionRect.insetBy(dx: -outset, dy: -outset)
        let x = max(min(selectionRect.minX - borderPadding, screenFrame.maxX - badgeWidth), screenFrame.minX)
        let below = selectionRect.minY - outset - badgeGap - badgeHeight
        let above = selectionRect.maxY + outset + badgeGap
        let y: CGFloat
        if below >= screenFrame.minY {
            y = below
        } else if above + badgeHeight <= screenFrame.maxY {
            y = above
        } else {
            y = selectionRect.minY + borderPadding
        }
        return Layout(borderFrame: border, badgeFrame: CGRect(x: x, y: y, width: badgeWidth, height: badgeHeight))
    }

    private static func makeOverlayWindow(frame: CGRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        return window
    }

    private func handleDone() {
        guard !isDoneTriggered else { return }
        isDoneTriggered = true
        showProcessing()
        onDone?()
    }

    /// Finishes the capture as if Done were clicked.
    func finish() {
        handleDone()
    }

    func makeKeyAndOrderFront() {
        borderWindow.orderFront(nil)
        badgeWindow.makeKeyAndOrderFront(nil)
    }

    func close() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
    }

    func updateCaptureCount(_ count: Int) {
        badgeView.updateCaptureCount(count)
    }

    /// Shows a brief flash over the selection to indicate a capture.
    func showCaptureFlash() {
        borderView.showFlash()
    }

    /// Shows the processing state (hides the border, shows a message).
    func showProcessing() {
        borderView.isHidden = true
        badgeView.showProcessing()
    }
}

/// Dashed border around the selection. It is in a window that ignores mouse events.
@MainActor
final class ScrollCaptureBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let inset = ScrollCaptureOverlayWindow.borderLineWidth / 2
        context.setStrokeColor(NSColor.systemBlue.cgColor)
        context.setLineWidth(ScrollCaptureOverlayWindow.borderLineWidth)
        context.setLineDash(phase: 0, lengths: [8, 4])
        context.stroke(bounds.insetBy(dx: inset, dy: inset))
    }

    func showFlash() {
        let outset = ScrollCaptureOverlayWindow.borderPadding + ScrollCaptureOverlayWindow.borderLineWidth
        let flashView = NSView(frame: bounds.insetBy(dx: outset, dy: outset))
        flashView.wantsLayer = true
        flashView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.3).cgColor
        addSubview(flashView)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            flashView.animator().alphaValue = 0
        } completionHandler: {
            flashView.removeFromSuperview()
        }
    }
}

/// Badge with the capture count, a Done button and a hint.
@MainActor
final class ScrollCaptureBadgeView: NSView {
    private let countLabel: NSTextField
    private let doneButton: NSButton
    private let hintLabel: NSTextField
    private var isDoneClicked = false

    var onDone: (() -> Void)?

    init() {
        countLabel = NSTextField(labelWithString: "")
        countLabel.font = NSFont.boldSystemFont(ofSize: 13)
        countLabel.textColor = .white

        doneButton = NSButton(frame: .zero)
        doneButton.title = NSLocalizedString("scroll.done", comment: "")
        doneButton.bezelStyle = .rounded
        doneButton.setButtonType(.momentaryPushIn)
        doneButton.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        doneButton.setAccessibilityIdentifier("scrollCapture.done")

        hintLabel = NSTextField(labelWithString: NSLocalizedString("scroll.hint", comment: ""))
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = NSColor.white.withAlphaComponent(0.8)

        super.init(frame: .zero)
        wantsLayer = true
        addSubview(countLabel)
        addSubview(doneButton)
        addSubview(hintLabel)
        doneButton.target = self
        doneButton.action = #selector(doneClicked)
        updateCaptureCount(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Width that fits the count (room for three digits), the Done button and the hint.
    var preferredWidth: CGFloat {
        let format = NSLocalizedString("scroll.capture_count_format", comment: "")
        let widestCount = NSTextField(labelWithString: String.localizedStringWithFormat(format, 999))
        widestCount.font = countLabel.font
        widestCount.sizeToFit()
        doneButton.sizeToFit()
        hintLabel.sizeToFit()
        return 10 + widestCount.frame.width + 12 + doneButton.frame.width + 16 + 12 + hintLabel.frame.width + 14
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        countLabel.sizeToFit()
        countLabel.frame.origin = CGPoint(x: 10, y: (height - countLabel.frame.height) / 2)

        doneButton.sizeToFit()
        doneButton.frame = NSRect(
            x: countLabel.frame.maxX + 12,
            y: (height - doneButton.frame.height) / 2,
            width: doneButton.frame.width + 16,
            height: doneButton.frame.height
        )

        hintLabel.sizeToFit()
        hintLabel.frame.origin = CGPoint(x: doneButton.frame.maxX + 12, y: (height - hintLabel.frame.height) / 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor(calibratedRed: 0.15, green: 0.15, blue: 0.18, alpha: 0.95).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.3).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }

    func updateCaptureCount(_ count: Int) {
        let format = NSLocalizedString("scroll.capture_count_format", comment: "")
        countLabel.stringValue = String.localizedStringWithFormat(format, count)
        needsLayout = true
    }

    @objc private func doneClicked() {
        guard !isDoneClicked else { return }
        isDoneClicked = true
        onDone?()
    }

    func showProcessing() {
        doneButton.isEnabled = false
        countLabel.stringValue = NSLocalizedString("scroll.processing", comment: "")
        hintLabel.stringValue = ""
        needsLayout = true
    }
}
