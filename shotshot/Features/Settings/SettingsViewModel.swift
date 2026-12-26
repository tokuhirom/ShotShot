import AppKit
import Carbon
import Foundation
import ServiceManagement
import SwiftUI

extension Notification.Name {
    static let hotkeySettingsChanged = Notification.Name("hotkeySettingsChanged")
    static let timerSettingsChanged = Notification.Name("timerSettingsChanged")
}

@Observable
@MainActor
final class SettingsViewModel {
    private let settings = AppSettings.shared

    var savePath: String {
        didSet { settings.savePath = savePath }
    }

    var copyToClipboard: Bool {
        didSet { settings.copyToClipboard = copyToClipboard }
    }

    var launchAtLogin: Bool {
        didSet {
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                launchAtLogin = !launchAtLogin
            }
        }
    }

    var imageFormat: ImageFormat {
        didSet { settings.imageFormat = imageFormat }
    }

    /// Quality for JPEG and HEIC (0...1).
    var imageQuality: Double {
        didSet { settings.imageQuality = imageQuality }
    }

    var gifFrameRate: Int {
        didSet { settings.gifFrameRate = gifFrameRate }
    }

    var gifMaxWidth: Int {
        didSet { settings.gifMaxWidth = gifMaxWidth }
    }

    var filenameTemplate: String {
        didSet { settings.filenameTemplate = filenameTemplate }
    }

    /// Example filename for the current template and format.
    var filenamePreview: String {
        "\(ImageExporter.filename(template: filenameTemplate)).\(imageFormat.fileExtension)"
    }

    var timerSeconds: Int {
        didSet {
            settings.timerSeconds = timerSeconds
            NotificationCenter.default.post(name: .timerSettingsChanged, object: nil)
        }
    }

    var useControl: Bool = true
    var useShift: Bool = true
    var useOption: Bool = false
    var useCommand: Bool = false
    var hotkeyKey: String = "4"

    var hotkeyStatus: String = ""
    var hotkeyStatusIsError: Bool = false

    var currentHotkeyDisplay: String {
        var parts: [String] = []
        if useControl { parts.append("⌃") }
        if useShift { parts.append("⇧") }
        if useOption { parts.append("⌥") }
        if useCommand { parts.append("⌘") }
        parts.append(hotkeyKey.uppercased())
        return parts.joined()
    }

    init() {
        self.savePath = settings.savePath
        self.copyToClipboard = settings.copyToClipboard
        self.timerSeconds = settings.timerSeconds
        self.imageFormat = settings.imageFormat
        self.imageQuality = settings.imageQuality
        self.filenameTemplate = settings.filenameTemplate
        self.gifFrameRate = settings.gifFrameRate
        self.gifMaxWidth = settings.gifMaxWidth
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        let modifiers = settings.hotkeyModifiers
        self.useControl = modifiers & UInt32(NSEvent.ModifierFlags.control.rawValue) != 0
        self.useShift = modifiers & UInt32(NSEvent.ModifierFlags.shift.rawValue) != 0
        self.useOption = modifiers & UInt32(NSEvent.ModifierFlags.option.rawValue) != 0
        self.useCommand = modifiers & UInt32(NSEvent.ModifierFlags.command.rawValue) != 0

        if let keyCode = HotkeyManager.character(forKeyCode: settings.hotkeyKeyCode) {
            self.hotkeyKey = keyCode
        }
    }

    func selectSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            savePath = url.path
        }
    }

    func updateHotkey() {
        var modifiers: UInt32 = 0
        if useControl { modifiers |= UInt32(NSEvent.ModifierFlags.control.rawValue) }
        if useShift { modifiers |= UInt32(NSEvent.ModifierFlags.shift.rawValue) }
        if useOption { modifiers |= UInt32(NSEvent.ModifierFlags.option.rawValue) }
        if useCommand { modifiers |= UInt32(NSEvent.ModifierFlags.command.rawValue) }

        guard let keyCode = HotkeyManager.keyCode(forCharacter: hotkeyKey) else {
            hotkeyStatus = NSLocalizedString("settings.hotkey_invalid", comment: "")
            hotkeyStatusIsError = true
            return
        }

        settings.hotkeyModifiers = modifiers
        settings.hotkeyKeyCode = keyCode

        // Re-register hotkey immediately
        NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)

        hotkeyStatus = NSLocalizedString("settings.hotkey_updated", comment: "")
        hotkeyStatusIsError = false
    }
}
