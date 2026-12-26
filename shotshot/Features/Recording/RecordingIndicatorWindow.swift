import AppKit
import Foundation

/// The red border around the area being recorded, plus a REC badge with a stop button.
///
/// They are two windows: the border lets every click through (`ignoresMouseEvents`), so the
/// recorded apps stay usable and ScreenCaptureKit sees clicks on them (for "Show mouse
/// clicks"); only the small badge window takes clicks.
@MainActor
final class RecordingIndicatorWindow {
    let borderWindow: NSWindow
    let badgeWindow: NSWindow
    private let indicatorView: RecordingIndicatorView
    private var elapsedSeconds: Int = 0
    private var timer: Timer?
    private var keyMonitor: Any?
    var onStop: (() -> Void)?

    /// Both windows, e.g. to exclude them from captures.
    var windows: [NSWindow] { [borderWindow, badgeWindow] }

    init(selectionRect: CGRect, screenFrame: CGRect) {
        let layout = Self.layout(selectionRect: selectionRect, screenFrame: screenFrame)

        borderWindow = Self.makeOverlayWindow(frame: layout.borderFrame)
        borderWindow.ignoresMouseEvents = true
        borderWindow.contentView = RecordingBorderView(frame: NSRect(origin: .zero, size: layout.borderFrame.size))

        indicatorView = RecordingIndicatorView(frame: NSRect(origin: .zero, size: layout.badgeFrame.size))
        badgeWindow = Self.makeOverlayWindow(frame: layout.badgeFrame)
        badgeWindow.ignoresMouseEvents = false
        badgeWindow.contentView = indicatorView

        indicatorView.onStop = { [weak self] in
            self?.onStop?()
        }

        // Stop with Escape key
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.onStop?()
                return nil
            }
            return event
        }

        startTimer()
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
    nonisolated static let badgeWidth: CGFloat = 150  // REC + time + stop button

    /// Window frames for a selection in screen coordinates (bottom-left origin): the border sits
    /// just outside the selection, the badge above its top-left corner, or below it when there
    /// is no room above on the screen, or inside its top-left corner when there is room for neither.
    nonisolated static func layout(selectionRect: CGRect, screenFrame: CGRect) -> Layout {
        let outset = borderPadding + borderLineWidth
        let border = selectionRect.insetBy(dx: -outset, dy: -outset)
        let x = min(max(selectionRect.minX - borderPadding, screenFrame.minX), screenFrame.maxX - badgeWidth)
        let above = selectionRect.maxY + outset + badgeGap
        let below = selectionRect.minY - outset - badgeGap - badgeHeight
        let y: CGFloat
        if above + badgeHeight <= screenFrame.maxY {
            y = above
        } else if below >= screenFrame.minY {
            y = below
        } else {
            y = selectionRect.maxY - borderPadding - badgeHeight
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

    func makeKeyAndOrderFront() {
        borderWindow.orderFront(nil)
        badgeWindow.makeKeyAndOrderFront(nil)
    }

    func close() {
        stopTimer()
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func startTimer() {
        elapsedSeconds = 0
        indicatorView.updateTime(formatTime(0))
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.elapsedSeconds += 1
                self.indicatorView.updateTime(self.formatTime(self.elapsedSeconds))
            }
        }
    }

    private func formatTime(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }
}

/// Draws the red border; it fills its window, which sits just outside the selection.
@MainActor
final class RecordingBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let lineWidth = RecordingIndicatorWindow.borderLineWidth
        let path = NSBezierPath(rect: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
        path.lineWidth = lineWidth
        NSColor.systemRed.setStroke()
        path.stroke()
    }
}

/// The REC badge: label, elapsed time and a stop button on a red rounded rectangle.
@MainActor
final class RecordingIndicatorView: NSView {
    private let stopButton: NSButton
    private let timeLabel: NSTextField
    private let recLabel: NSTextField
    var onStop: (() -> Void)?

    override init(frame frameRect: NSRect) {
        // REC label
        recLabel = NSTextField(labelWithString: NSLocalizedString("recording.indicator.rec", comment: ""))
        recLabel.font = NSFont.boldSystemFont(ofSize: 13)
        recLabel.textColor = .white
        recLabel.backgroundColor = .clear
        recLabel.isBezeled = false
        recLabel.isEditable = false

        // Time label
        timeLabel = NSTextField(labelWithString: "0:00")
        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        timeLabel.textColor = .white
        timeLabel.backgroundColor = .clear
        timeLabel.isBezeled = false
        timeLabel.isEditable = false

        // Stop button
        stopButton = NSButton(frame: .zero)
        stopButton.bezelStyle = .circular
        stopButton.image = NSImage(
            systemSymbolName: "stop.fill",
            accessibilityDescription: NSLocalizedString("recording.indicator.stop_accessibility", comment: "")
        )
        stopButton.imagePosition = .imageOnly
        stopButton.isBordered = false
        stopButton.contentTintColor = .white

        super.init(frame: frameRect)

        addSubview(recLabel)
        addSubview(timeLabel)
        addSubview(stopButton)

        stopButton.target = self
        stopButton.action = #selector(stopClicked)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let height = bounds.height

        recLabel.sizeToFit()
        recLabel.frame.origin = CGPoint(x: 8, y: (height - recLabel.frame.height) / 2)

        timeLabel.sizeToFit()
        timeLabel.frame.origin = CGPoint(x: recLabel.frame.maxX + 8, y: (height - timeLabel.frame.height) / 2)

        let btnSize: CGFloat = 22
        stopButton.frame = NSRect(x: timeLabel.frame.maxX + 10, y: (height - btnSize) / 2, width: btnSize, height: btnSize)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let badgeRect = NSRect(x: 0, y: 0, width: min(stopButton.frame.maxX + 8, bounds.width), height: bounds.height)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6).fill()
    }

    func updateTime(_ time: String) {
        timeLabel.stringValue = time
        timeLabel.sizeToFit()
        needsLayout = true
        needsDisplay = true
    }

    @objc private func stopClicked() {
        onStop?()
    }
}
