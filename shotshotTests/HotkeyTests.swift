import AppKit
import Carbon.HIToolbox
import Testing
@testable import ShotShot

struct HotkeyValidationTests {
    private static func draft(
        _ action: HotkeyAction,
        _ key: String,
        control: Bool = true,
        shift: Bool = true,
        option: Bool = false,
        command: Bool = false
    ) -> HotkeyDraft {
        HotkeyDraft(action: action, useControl: control, useShift: shift, useOption: option, useCommand: command, key: key)
    }

    private static var defaults: [HotkeyDraft] {
        HotkeyAction.allCases.map { HotkeyDraft(action: $0, hotkey: $0.defaultHotkey) }
    }

    @Test func defaultShortcutsAreValidAndDistinct() throws {
        let hotkeys = try Self.validResult(Self.defaults)
        #expect(hotkeys.count == HotkeyAction.allCases.count)
        #expect(Set(hotkeys.values).count == HotkeyAction.allCases.count)
        #expect(HotkeyAction.allCases.map { $0.defaultHotkey.displayString } == ["⌃⇧4", "⌃⇧5", "⌃⇧6", "⌃⇧7", "⌃⇧8"])
    }

    @Test func hotkeyIDsAreUniqueAndRoundTrip() {
        #expect(Set(HotkeyAction.allCases.map(\.hotkeyID)).count == HotkeyAction.allCases.count)
        for action in HotkeyAction.allCases {
            #expect(action.hotkeyID != 0)
            #expect(HotkeyAction(hotkeyID: action.hotkeyID) == action)
        }
    }

    /// The tracking scroll capture took over the original scroll capture's action, so the
    /// shortcut users customized for that one (stored under its raw value) carries over.
    @Test func scrollCaptureActionsKeepTheirStoredIdentity() {
        #expect(HotkeyAction.scrollCapture.rawValue == "scrollCapture")
        #expect(HotkeyAction.scrollCapture.hotkeyID == 4)
        #expect(HotkeyAction.scrollCaptureAuto.hotkeyID == 5)
        #expect(HotkeyAction.scrollCaptureAuto.defaultHotkey.displayString == "⌃⇧8")
    }

    @Test func everyActionHasALocalizedName() {
        for action in HotkeyAction.allCases {
            #expect(!action.localizedName.hasPrefix("hotkey.action."))
        }
    }

    @Test func draftsRoundTripThroughHotkeys() throws {
        let hotkeys = try Self.validResult(Self.defaults)
        for action in HotkeyAction.allCases {
            #expect(hotkeys[action] == action.defaultHotkey)
        }
    }

    @Test func keysAreCaseInsensitiveAndTrimmed() throws {
        var drafts = Self.defaults
        drafts[0] = Self.draft(.capture, " a ")
        let hotkeys = try Self.validResult(drafts)
        #expect(hotkeys[.capture]?.displayString == "⌃⇧A")
    }

    @Test(arguments: ["", "AB", "?", "é"])
    func unsupportedKeysAreRejected(key: String) {
        var drafts = Self.defaults
        drafts[1] = Self.draft(.timerCapture, key)
        #expect(Self.error(drafts) == .invalidKey(.timerCapture))
    }

    @Test func aShortcutNeedsAModifier() {
        var drafts = Self.defaults
        drafts[2] = Self.draft(.recording, "R", control: false, shift: false)
        #expect(Self.error(drafts) == .missingModifier(.recording))
    }

    @Test func anySingleModifierIsEnough() throws {
        var drafts = Self.defaults
        drafts[3] = Self.draft(.scrollCapture, "S", control: false, shift: false, command: true)
        let hotkeys = try Self.validResult(drafts)
        #expect(hotkeys[.scrollCapture]?.displayString == "⌘S")
    }

    @Test func duplicatesNameBothActions() {
        var drafts = Self.defaults
        drafts[3] = Self.draft(.scrollCapture, "4")  // same as capture's ⌃⇧4
        #expect(Self.error(drafts) == .duplicate(.capture, .scrollCapture))
    }

    @Test func theTwoScrollCapturesCannotShareAShortcut() {
        var drafts = Self.defaults
        drafts[4] = Self.draft(.scrollCaptureAuto, "7")  // same as tracking's ⌃⇧7
        #expect(Self.error(drafts) == .duplicate(.scrollCapture, .scrollCaptureAuto))
    }

    @Test func sameKeyWithDifferentModifiersIsNotADuplicate() throws {
        var drafts = Self.defaults
        drafts[3] = Self.draft(.scrollCapture, "4", option: true)  // ⌃⌥⇧4
        _ = try Self.validResult(drafts)
    }

    @Test func errorMessagesNameTheActions() {
        let message = HotkeyValidationError.duplicate(.capture, .scrollCapture).localizedMessage
        #expect(message.contains(HotkeyAction.capture.localizedName))
        #expect(message.contains(HotkeyAction.scrollCapture.localizedName))
    }

    private static func validResult(_ drafts: [HotkeyDraft]) throws -> [HotkeyAction: Hotkey] {
        try SettingsViewModel.validate(drafts).get()
    }

    private static func error(_ drafts: [HotkeyDraft]) -> HotkeyValidationError? {
        if case .failure(let error) = SettingsViewModel.validate(drafts) { return error }
        return nil
    }
}

struct HotkeyKeyMapTests {
    @Test func everySupportedCharacterMapsBack() {
        for character in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init) {
            let keyCode = HotkeyManager.keyCode(forCharacter: character)
            #expect(keyCode != nil, "no key code for \(character)")
            if let keyCode {
                #expect(HotkeyManager.character(forKeyCode: keyCode) == character)
            }
        }
    }

    @Test func keyCodesMatchCarbonConstants() {
        #expect(HotkeyManager.keyCode(forCharacter: "4") == UInt32(kVK_ANSI_4))
        #expect(HotkeyManager.keyCode(forCharacter: "A") == UInt32(kVK_ANSI_A))
        #expect(HotkeyManager.keyCode(forCharacter: "Z") == UInt32(kVK_ANSI_Z))
    }

    @Test func modifiersConvertToCarbonMasks() {
        func cocoa(_ flags: NSEvent.ModifierFlags) -> UInt32 { UInt32(flags.rawValue) }

        #expect(HotkeyManager.carbonModifiers(from: cocoa([.control, .shift])) == UInt32(controlKey | shiftKey))
        #expect(HotkeyManager.carbonModifiers(from: cocoa(.option)) == UInt32(optionKey))
        #expect(HotkeyManager.carbonModifiers(from: cocoa(.command)) == UInt32(cmdKey))
        #expect(HotkeyManager.carbonModifiers(from: cocoa([.control, .option, .shift, .command]))
            == UInt32(controlKey | optionKey | shiftKey | cmdKey))
        #expect(HotkeyManager.carbonModifiers(from: 0) == 0)
    }
}
