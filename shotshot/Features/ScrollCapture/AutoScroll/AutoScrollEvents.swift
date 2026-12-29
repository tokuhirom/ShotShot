import AppKit
import CoreGraphics
import Foundation

/// Posts the scroll-wheel events with which ShotShot scrolls the app under an auto-scroll
/// capture, and handles the permission they need.
///
/// Posting events needs the user's approval (System Settings › Privacy & Security ›
/// Accessibility). The app sandbox allows it once approved: no entitlement is involved, and
/// `CGPreflightPostEventAccess` / `CGRequestPostEventAccess` check and request it.
@MainActor
enum AutoScrollEvents {
    /// System Settings › Privacy & Security › Accessibility.
    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    /// Whether ShotShot may post events.
    static var hasPostAccess: Bool {
        CGPreflightPostEventAccess()
    }

    /// Asks for the permission. The system may show its own prompt, and lists ShotShot in the
    /// Accessibility settings either way; it returns before the user answers.
    @discardableResult
    static func requestPostAccess() -> Bool {
        CGRequestPostEventAccess()
    }

    /// The mouse pointer, in global display coordinates (top-left origin of the main display).
    static var pointerLocation: CGPoint? {
        CGEvent(source: nil)?.location
    }

    /// Moves the pointer to `point` (global display coordinates) and tells the app under it,
    /// so scroll events land on the view at that point.
    static func movePointer(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    /// Moves the pointer back without telling any app (the capture is over).
    static func restorePointer(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
    }

    /// Largest scroll per event, in points. A step is split into several events, as a trackpad
    /// gesture is; some apps ignore or clamp single huge deltas.
    static let maxPointsPerEvent = 40
    static let delayBetweenEvents: Duration = .milliseconds(8)

    /// Scrolls the content under `point` towards the end of the document by `points`.
    static func scroll(by points: Int, at point: CGPoint) async {
        var remaining = points
        while remaining > 0 {
            let chunk = min(remaining, maxPointsPerEvent)
            remaining -= chunk
            // Pixel units are points; negative values move the content up (towards the end).
            guard let event = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 1,
                wheel1: -Int32(chunk),
                wheel2: 0,
                wheel3: 0
            ) else { continue }
            event.location = point
            event.post(tap: .cghidEventTap)
            if remaining > 0 {
                try? await Task.sleep(for: delayBetweenEvents)
            }
        }
    }

    /// Explains that auto-scroll needs the Accessibility permission, and offers to open its
    /// settings.
    static func showPermissionAlert() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("autoscroll.permission.title", comment: "")
        alert.informativeText = NSLocalizedString("autoscroll.permission.message", comment: "")
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("permission.open_system_settings", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("common.cancel", comment: ""))
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(accessibilitySettingsURL)
        }
    }
}
