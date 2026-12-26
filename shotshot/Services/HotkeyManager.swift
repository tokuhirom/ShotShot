import AppKit
import Carbon
import Foundation

@MainActor
final class HotkeyManager {
    private var eventHandler: EventHandlerRef?
    private var hotkeyRef: EventHotKeyRef?
    private static var sharedInstance: HotkeyManager?

    var onHotkeyPressed: (() -> Void)?

    init() {
        HotkeyManager.sharedInstance = self
    }

    func register() {
        let settings = AppSettings.shared

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handlerCallback: EventHandlerUPP = { _, _, _ in
            Task { @MainActor in
                HotkeyManager.sharedInstance?.onHotkeyPressed?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handlerCallback,
            1,
            &eventType,
            nil,
            &eventHandler
        )

        let hotkeyID = EventHotKeyID(signature: OSType(0x5353_4854), id: 1) // "SSHT"

        let modifiers = carbonModifiers(from: settings.hotkeyModifiers)

        RegisterEventHotKey(
            settings.hotkeyKeyCode,
            modifiers,
            hotkeyID,
            GetApplicationEventTarget(),
            0,
            &hotkeyRef
        )
    }

    func unregister() {
        if let hotkeyRef = hotkeyRef {
            UnregisterEventHotKey(hotkeyRef)
            self.hotkeyRef = nil
        }
        if let eventHandler = eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    func reregister() {
        unregister()
        register()
    }

    // MARK: - Key code mapping

    /// Virtual key codes (kVK_*) for the keys that can be used as the capture hotkey.
    private nonisolated static let keyCodeToCharacter: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K",
        45: "N", 46: "M"
    ]

    private nonisolated static let characterToKeyCode: [String: UInt32] = Dictionary(
        uniqueKeysWithValues: keyCodeToCharacter.map { ($1, $0) }
    )

    /// Returns the uppercase character for a virtual key code, or nil if unsupported.
    nonisolated static func character(forKeyCode keyCode: UInt32) -> String? {
        keyCodeToCharacter[keyCode]
    }

    /// Returns the virtual key code for a character (case-insensitive), or nil if unsupported.
    nonisolated static func keyCode(forCharacter character: String) -> UInt32? {
        characterToKeyCode[character.uppercased()]
    }

    private func carbonModifiers(from cocoaModifiers: UInt32) -> UInt32 {
        var result: UInt32 = 0

        if cocoaModifiers & UInt32(NSEvent.ModifierFlags.control.rawValue) != 0 {
            result |= UInt32(controlKey)
        }
        if cocoaModifiers & UInt32(NSEvent.ModifierFlags.shift.rawValue) != 0 {
            result |= UInt32(shiftKey)
        }
        if cocoaModifiers & UInt32(NSEvent.ModifierFlags.option.rawValue) != 0 {
            result |= UInt32(optionKey)
        }
        if cocoaModifiers & UInt32(NSEvent.ModifierFlags.command.rawValue) != 0 {
            result |= UInt32(cmdKey)
        }

        return result
    }
}
