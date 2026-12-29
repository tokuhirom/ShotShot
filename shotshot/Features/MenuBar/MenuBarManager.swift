import AppKit
import SwiftUI

@MainActor
final class MenuBarManager {
    private var statusItem: NSStatusItem?
    private let onCapture: () -> Void
    private let onTimerCapture: () -> Void
    private let onScrollCapture: () -> Void
    private let onScrollTracking: () -> Void
    private let onScrollAutoScroll: () -> Void
    private let onRecording: () -> Void
    private let onStopRecording: () -> Void
    private let onSettings: () -> Void
    private let onQuit: () -> Void
    private var recordMenuItem: NSMenuItem?
    private var hotkeyMenuItems: [HotkeyAction: NSMenuItem] = [:]
    private var timerMenuItem: NSMenuItem?
    private var isRecordingActive: Bool = false

    init(
        onCapture: @escaping () -> Void,
        onTimerCapture: @escaping () -> Void,
        onScrollCapture: @escaping () -> Void,
        onScrollTracking: @escaping () -> Void,
        onScrollAutoScroll: @escaping () -> Void,
        onRecording: @escaping () -> Void,
        onStopRecording: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.onCapture = onCapture
        self.onTimerCapture = onTimerCapture
        self.onScrollCapture = onScrollCapture
        self.onScrollTracking = onScrollTracking
        self.onScrollAutoScroll = onScrollAutoScroll
        self.onRecording = onRecording
        self.onStopRecording = onStopRecording
        self.onSettings = onSettings
        self.onQuit = onQuit
        setupStatusItem()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            button.image = NSImage(
                systemSymbolName: "camera.viewfinder",
                accessibilityDescription: NSLocalizedString("app.name", comment: "")
            )
            button.image?.isTemplate = true
        }

        let menu = NSMenu()

        let captureItem = NSMenuItem(title: NSLocalizedString("menu.capture", comment: ""), action: #selector(captureAction), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)
        hotkeyMenuItems[.capture] = captureItem

        let timerSeconds = AppSettings.shared.timerSeconds
        let timerTitle = String.localizedStringWithFormat(
            NSLocalizedString("menu.timer_capture_format", comment: ""),
            timerSeconds
        )
        let timerCaptureItem = NSMenuItem(title: timerTitle, action: #selector(timerCaptureAction), keyEquivalent: "")
        timerCaptureItem.target = self
        menu.addItem(timerCaptureItem)
        hotkeyMenuItems[.timerCapture] = timerCaptureItem
        self.timerMenuItem = timerCaptureItem

        // Same order as the default shortcuts (⌃⇧4, 5, 6, 7) and the Shortcuts settings.
        let recordItem = NSMenuItem(title: NSLocalizedString("menu.record_start", comment: ""), action: #selector(recordAction), keyEquivalent: "")
        recordItem.target = self
        menu.addItem(recordItem)
        hotkeyMenuItems[.recording] = recordItem
        self.recordMenuItem = recordItem

        let scrollCaptureItem = NSMenuItem(title: NSLocalizedString("menu.scroll_capture", comment: ""), action: #selector(scrollCaptureAction), keyEquivalent: "")
        scrollCaptureItem.target = self
        menu.addItem(scrollCaptureItem)
        hotkeyMenuItems[.scrollCapture] = scrollCaptureItem

        // An alternative to try next to the one above (issue #131), so without a shortcut.
        let scrollTrackingItem = NSMenuItem(title: NSLocalizedString("menu.scroll_tracking", comment: ""), action: #selector(scrollTrackingAction), keyEquivalent: "")
        scrollTrackingItem.target = self
        menu.addItem(scrollTrackingItem)

        let scrollAutoScrollItem = NSMenuItem(
            title: NSLocalizedString("menu.scroll_capture_auto", comment: ""),
            action: #selector(scrollAutoScrollAction),
            keyEquivalent: ""
        )
        scrollAutoScrollItem.target = self
        menu.addItem(scrollAutoScrollItem)

        menu.addItem(NSMenuItem.separator())

        let openFolderItem = NSMenuItem(title: NSLocalizedString("menu.open_save_folder", comment: ""), action: #selector(openSaveFolderAction), keyEquivalent: "")
        openFolderItem.target = self
        menu.addItem(openFolderItem)

        menu.addItem(NSMenuItem.separator())

        let aboutItem = NSMenuItem(title: NSLocalizedString("menu.about", comment: ""), action: #selector(aboutAction), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let settingsItem = NSMenuItem(title: NSLocalizedString("menu.settings", comment: ""), action: #selector(settingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: NSLocalizedString("menu.quit", comment: ""), action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        updateHotkeys()
    }

    @objc private func captureAction() {
        onCapture()
    }

    @objc private func timerCaptureAction() {
        onTimerCapture()
    }

    @objc private func scrollCaptureAction() {
        onScrollCapture()
    }

    @objc private func scrollTrackingAction() {
        onScrollTracking()
    }

    @objc private func scrollAutoScrollAction() {
        onScrollAutoScroll()
    }

    @objc private func recordAction() {
        if isRecordingActive {
            onStopRecording()
        } else {
            onRecording()
        }
    }

    func updateRecordingState(isRecording: Bool) {
        isRecordingActive = isRecording
        if isRecording {
            recordMenuItem?.title = NSLocalizedString("menu.record_stop", comment: "")
        } else {
            recordMenuItem?.title = NSLocalizedString("menu.record_start", comment: "")
        }
    }

    /// Shows the configured global hotkeys as the menu items' key equivalents.
    func updateHotkeys() {
        let settings = AppSettings.shared
        for (action, item) in hotkeyMenuItems {
            let hotkey = settings.hotkey(for: action)
            guard let character = HotkeyManager.character(forKeyCode: hotkey.keyCode) else {
                item.keyEquivalent = ""
                item.keyEquivalentModifierMask = []
                continue
            }
            // Key equivalents must be lowercase; an uppercase letter would imply Shift.
            item.keyEquivalent = character.lowercased()
            item.keyEquivalentModifierMask = hotkey.modifierFlags
        }
    }

    func updateTimerSeconds(_ seconds: Int) {
        let title = String.localizedStringWithFormat(
            NSLocalizedString("menu.timer_capture_format", comment: ""),
            seconds
        )
        timerMenuItem?.title = title
    }

    @objc private func openSaveFolderAction() {
        let savePath = AppSettings.shared.savePath
        do {
            let url = try Self.prepareSaveFolder(at: savePath)
            guard NSWorkspace.shared.open(url) else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: savePath])
            }
        } catch {
            NSLog("[MenuBarManager] Could not open the save folder %@: %@", savePath, error.localizedDescription)
            showOpenSaveFolderError(path: savePath, error: error)
        }
    }

    /// Creates the save folder if needed. Throws when it can't be created (e.g. a path the
    /// sandbox doesn't allow), which used to fail silently.
    nonisolated static func prepareSaveFolder(at path: String) throws -> URL {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func showOpenSaveFolderError(path: String, error: Error) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("menu.open_save_folder_failed.title", comment: "")
        alert.informativeText = String.localizedStringWithFormat(
            NSLocalizedString("menu.open_save_folder_failed.message_format", comment: ""),
            path,
            error.localizedDescription
        )
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("menu.open_save_folder_failed.choose", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("common.cancel", comment: ""))
        if alert.runModal() == .alertFirstButtonReturn {
            onSettings()
        }
    }

    @objc private func aboutAction() {
        // A menu bar app is not active when its menu is used; bring the panel to the front.
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: AppVersion.display, .version: ""])
    }

    @objc private func settingsAction() {
        onSettings()
    }

    @objc private func quitAction() {
        onQuit()
    }
}
