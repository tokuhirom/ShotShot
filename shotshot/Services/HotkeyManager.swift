import AppKit
import Carbon
import Foundation

@MainActor
final class HotkeyManager {
    private var eventHandler: EventHandlerRef?
    private var hotkeyRefs: [HotkeyAction: EventHotKeyRef] = [:]
    private static var sharedInstance: HotkeyManager?

    /// The manager created by AppDelegate, if any.
    static var current: HotkeyManager? { sharedInstance }

    var onHotkeyPressed: ((HotkeyAction) -> Void)?

    init() {
        HotkeyManager.sharedInstance = self
    }

    /// Registers a global hotkey for every action.
    /// - Returns: Actions whose hotkey could not be registered (e.g. already taken by another app).
    @discardableResult
    func register() -> [HotkeyAction] {
        installEventHandlerIfNeeded()

        let settings = AppSettings.shared
        var failed: [HotkeyAction] = []
        for action in HotkeyAction.allCases {
            let hotkey = settings.hotkey(for: action)
            let hotkeyID = EventHotKeyID(signature: OSType(0x5353_4854), id: action.hotkeyID) // "SSHT"
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                hotkey.keyCode,
                Self.carbonModifiers(from: hotkey.modifiers),
                hotkeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotkeyRefs[action] = ref
            } else {
                NSLog("[HotkeyManager] Failed to register %@ (%@): %d", action.rawValue, hotkey.displayString, status)
                failed.append(action)
            }
        }
        return failed
    }

    func unregister() {
        for ref in hotkeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotkeyRefs.removeAll()
        if let eventHandler = eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    /// Re-registers all hotkeys from the current settings.
    /// - Returns: Actions whose hotkey could not be registered.
    @discardableResult
    func reregister() -> [HotkeyAction] {
        unregister()
        return register()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handlerCallback: EventHandlerUPP = { _, event, _ in
            var hotkeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotkeyID
            )
            guard status == noErr else { return status }
            let id = hotkeyID.id
            Task { @MainActor in
                guard let action = HotkeyAction(hotkeyID: id) else { return }
                HotkeyManager.sharedInstance?.onHotkeyPressed?(action)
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

    /// Converts `NSEvent.ModifierFlags` raw values to the Carbon modifier mask `RegisterEventHotKey` takes.
    nonisolated static func carbonModifiers(from cocoaModifiers: UInt32) -> UInt32 {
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
