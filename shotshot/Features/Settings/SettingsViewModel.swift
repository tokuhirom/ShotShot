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

    var recordSystemAudio: Bool {
        didSet { settings.recordSystemAudio = recordSystemAudio }
    }

    var recordMicrophone: Bool {
        didSet { settings.recordMicrophone = recordMicrophone }
    }

    var showMouseClicks: Bool {
        didSet { settings.showMouseClicks = showMouseClicks }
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

    /// Editable hotkey rows, one per action, in display order.
    var hotkeyDrafts: [HotkeyDraft]

    var hotkeyStatus: String = ""
    var hotkeyStatusIsError: Bool = false

    init() {
        self.savePath = settings.savePath
        self.copyToClipboard = settings.copyToClipboard
        self.timerSeconds = settings.timerSeconds
        self.imageFormat = settings.imageFormat
        self.imageQuality = settings.imageQuality
        self.filenameTemplate = settings.filenameTemplate
        self.gifFrameRate = settings.gifFrameRate
        self.gifMaxWidth = settings.gifMaxWidth
        self.recordSystemAudio = settings.recordSystemAudio
        self.recordMicrophone = settings.recordMicrophone
        self.showMouseClicks = settings.showMouseClicks
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        self.hotkeyDrafts = HotkeyAction.allCases.map { HotkeyDraft(action: $0, hotkey: AppSettings.shared.hotkey(for: $0)) }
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

    func updateHotkeys() {
        let hotkeys: [HotkeyAction: Hotkey]
        switch Self.validate(hotkeyDrafts) {
        case .success(let validated):
            hotkeys = validated
        case .failure(let error):
            hotkeyStatus = error.localizedMessage
            hotkeyStatusIsError = true
            return
        }

        for (action, hotkey) in hotkeys {
            settings.setHotkey(hotkey, for: action)
        }

        let failed = HotkeyManager.current?.reregister() ?? []
        NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)

        if failed.isEmpty {
            hotkeyStatus = NSLocalizedString("settings.hotkey_updated", comment: "")
            hotkeyStatusIsError = false
        } else {
            let names = failed.map(\.localizedName).joined(separator: ", ")
            hotkeyStatus = String.localizedStringWithFormat(
                NSLocalizedString("settings.hotkey_register_failed_format", comment: ""),
                names
            )
            hotkeyStatusIsError = true
        }
    }

    /// Validates the edited rows: every key must be supported, every hotkey needs a modifier,
    /// and no two actions may share a combination.
    nonisolated static func validate(_ drafts: [HotkeyDraft]) -> Result<[HotkeyAction: Hotkey], HotkeyValidationError> {
        var result: [HotkeyAction: Hotkey] = [:]
        var seen: [Hotkey: HotkeyAction] = [:]
        for draft in drafts {
            guard let keyCode = HotkeyManager.keyCode(forCharacter: draft.key.trimmingCharacters(in: .whitespaces)) else {
                return .failure(.invalidKey(draft.action))
            }
            guard draft.modifiers != 0 else {
                return .failure(.missingModifier(draft.action))
            }
            let hotkey = Hotkey(keyCode: keyCode, modifiers: draft.modifiers)
            if let other = seen[hotkey] {
                return .failure(.duplicate(other, draft.action))
            }
            seen[hotkey] = draft.action
            result[draft.action] = hotkey
        }
        return .success(result)
    }
}

/// One editable row in the shortcut settings.
struct HotkeyDraft: Identifiable, Equatable, Sendable {
    let action: HotkeyAction
    var useControl: Bool
    var useShift: Bool
    var useOption: Bool
    var useCommand: Bool
    var key: String

    var id: HotkeyAction { action }

    init(action: HotkeyAction, useControl: Bool, useShift: Bool, useOption: Bool, useCommand: Bool, key: String) {
        self.action = action
        self.useControl = useControl
        self.useShift = useShift
        self.useOption = useOption
        self.useCommand = useCommand
        self.key = key
    }

    init(action: HotkeyAction, hotkey: Hotkey) {
        let flags = hotkey.modifierFlags
        self.init(
            action: action,
            useControl: flags.contains(.control),
            useShift: flags.contains(.shift),
            useOption: flags.contains(.option),
            useCommand: flags.contains(.command),
            key: HotkeyManager.character(forKeyCode: hotkey.keyCode) ?? ""
        )
    }

    /// `NSEvent.ModifierFlags` raw values.
    var modifiers: UInt32 {
        var flags: NSEvent.ModifierFlags = []
        if useControl { flags.insert(.control) }
        if useShift { flags.insert(.shift) }
        if useOption { flags.insert(.option) }
        if useCommand { flags.insert(.command) }
        return UInt32(flags.rawValue)
    }
}

enum HotkeyValidationError: Error, Equatable {
    case invalidKey(HotkeyAction)
    case missingModifier(HotkeyAction)
    case duplicate(HotkeyAction, HotkeyAction)

    var localizedMessage: String {
        switch self {
        case .invalidKey(let action):
            return String.localizedStringWithFormat(
                NSLocalizedString("settings.hotkey_invalid_format", comment: ""), action.localizedName)
        case .missingModifier(let action):
            return String.localizedStringWithFormat(
                NSLocalizedString("settings.hotkey_no_modifier_format", comment: ""), action.localizedName)
        case .duplicate(let first, let second):
            return String.localizedStringWithFormat(
                NSLocalizedString("settings.hotkey_duplicate_format", comment: ""), first.localizedName, second.localizedName)
        }
    }
}
