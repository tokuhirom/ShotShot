import AppKit
import Foundation
import SwiftUI

/// Actions that can be triggered by a global hotkey.
enum HotkeyAction: String, CaseIterable, Identifiable, Sendable {
    case capture
    case timerCapture
    case recording
    /// Scroll capture in the tracking mode. Named after the original scroll capture it
    /// replaced, so the shortcut users set for that one (stored under this raw value)
    /// carries over.
    case scrollCapture
    case scrollCaptureAuto

    var id: String { rawValue }

    /// Carbon hotkey ID. Must be unique and non-zero.
    var hotkeyID: UInt32 {
        switch self {
        case .capture: return 1
        case .timerCapture: return 2
        case .recording: return 3
        case .scrollCapture: return 4
        case .scrollCaptureAuto: return 5
        }
    }

    init?(hotkeyID: UInt32) {
        guard let action = Self.allCases.first(where: { $0.hotkeyID == hotkeyID }) else { return nil }
        self = action
    }

    var defaultHotkey: Hotkey {
        let controlShift = UInt32(NSEvent.ModifierFlags.control.rawValue | NSEvent.ModifierFlags.shift.rawValue)
        switch self {
        case .capture: return Hotkey(keyCode: 21, modifiers: controlShift)  // 4
        case .timerCapture: return Hotkey(keyCode: 23, modifiers: controlShift)  // 5
        case .recording: return Hotkey(keyCode: 22, modifiers: controlShift)  // 6
        case .scrollCapture: return Hotkey(keyCode: 26, modifiers: controlShift)  // 7
        case .scrollCaptureAuto: return Hotkey(keyCode: 28, modifiers: controlShift)  // 8
        }
    }

    var localizedName: String {
        switch self {
        case .capture: return NSLocalizedString("hotkey.action.capture", comment: "")
        case .timerCapture: return NSLocalizedString("hotkey.action.timer_capture", comment: "")
        case .recording: return NSLocalizedString("hotkey.action.recording", comment: "")
        case .scrollCapture: return NSLocalizedString("hotkey.action.scroll_tracking", comment: "")
        case .scrollCaptureAuto: return NSLocalizedString("hotkey.action.scroll_capture_auto", comment: "")
        }
    }

    /// UserDefaults keys. The capture hotkey keeps its original keys for backward compatibility.
    fileprivate var modifiersDefaultsKey: String {
        self == .capture ? "hotkeyModifiers" : "hotkey.\(rawValue).modifiers"
    }

    fileprivate var keyCodeDefaultsKey: String {
        self == .capture ? "hotkeyKeyCode" : "hotkey.\(rawValue).keyCode"
    }
}

/// A key combination. `modifiers` holds `NSEvent.ModifierFlags` raw values.
struct Hotkey: Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(modifiers)).intersection([.control, .shift, .option, .command])
    }

    /// e.g. "⌃⇧4"
    var displayString: String {
        let flags = modifierFlags
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        result += HotkeyManager.character(forKeyCode: keyCode) ?? "?"
        return result
    }
}

@Observable
@MainActor
final class AppSettings {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    /// Whether the process is hosting unit tests.
    nonisolated static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// True when a UI test launched the Debug app (`--ui-testing`). Always false in Release.
    nonisolated static var isUITesting: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--ui-testing")
        #else
        return false
        #endif
    }

    /// Suite used instead of the app's real defaults while hosting unit tests, so tests never
    /// change the developer's own settings.
    nonisolated static let testDefaultsSuiteName = "com.shotshot.app.unit-tests"

    /// Suite used by the app when launched by UI tests; cleared on every launch.
    nonisolated static let uiTestDefaultsSuiteName = "com.shotshot.app.ui-tests"

    private enum Keys {
        static let savePath = "savePath"
        static let savePathBookmark = "savePathBookmark"
        static let copyToClipboard = "copyToClipboard"
        static let defaultAnnotationColor = "defaultAnnotationColor"
        static let timerSeconds = "timerSeconds"
        static let windowCaptureIncludesShadow = "windowCaptureIncludesShadow"
        // Editor settings
        static let selectedTool = "selectedTool"
        static let selectedColorRed = "selectedColorRed"
        static let selectedColorGreen = "selectedColorGreen"
        static let selectedColorBlue = "selectedColorBlue"
        static let selectedColorAlpha = "selectedColorAlpha"
        static let lineWidth = "lineWidth"
        static let fontSize = "fontSize"
        static let useRoundedCorners = "useRoundedCorners"
        static let mosaicType = "mosaicType"
        static let imageFormat = "imageFormat"
        static let imageQuality = "imageQuality"
        static let filenameTemplate = "filenameTemplate"
        static let gifFrameRate = "gifFrameRate"
        static let gifMaxWidth = "gifMaxWidth"
    }

    // Default values
    private static let defaultSkitchPink = NSColor(red: 0.98, green: 0.22, blue: 0.53, alpha: 1.0)

    var savePath: String = "" {
        didSet { defaults.set(savePath, forKey: Keys.savePath) }
    }

    /// The save folder the sandbox currently lets us write to through a security-scoped bookmark.
    private var accessedSaveFolder: URL?

    /// Sets the save folder chosen in an open panel. The sandbox grants access to a picked folder
    /// only until the app quits, so a security-scoped bookmark is stored and resolved on launch.
    func setSaveFolder(_ url: URL) {
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(bookmark, forKey: Keys.savePathBookmark)
        } catch {
            NSLog("[AppSettings] Could not create a bookmark for %@: %@", url.path, error.localizedDescription)
            defaults.removeObject(forKey: Keys.savePathBookmark)
        }
        savePath = url.path
        startAccessingSaveFolder(url)
    }

    /// Default save folder: ~/Pictures/ShotShot, which the sandbox lets the app write to
    /// (com.apple.security.assets.pictures.read-write) and users can find.
    nonisolated static var defaultSavePath: String {
        (realHomeDirectory as NSString).appendingPathComponent("Pictures/ShotShot")
    }

    /// The user's home folder. Inside the sandbox NSHomeDirectory() is the app's container.
    nonisolated static var realHomeDirectory: String {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return String(cString: directory)
        }
        return NSHomeDirectory()
    }

    /// Earlier defaults: Application Support in the home folder (before the app was sandboxed,
    /// unwritable now) and in the container (hidden from users).
    nonisolated static var legacyDefaultSavePaths: [String] {
        var paths = [(realHomeDirectory as NSString).appendingPathComponent("Library/Application Support/ShotShot/Screenshots")]
        if let appSupport = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first {
            paths.append((appSupport as NSString).appendingPathComponent("ShotShot/Screenshots"))
        }
        return paths
    }

    /// The save folder to use at launch: the stored one, unless it is an old default, or it has
    /// no bookmark and can't be written to (e.g. a path stored before the app was sandboxed).
    nonisolated static func usableSavePath(
        stored: String,
        hasBookmark: Bool,
        legacyDefaults: [String],
        defaultPath: String,
        isWritable: (String) -> Bool
    ) -> String {
        let normalized = URL(fileURLWithPath: stored).standardizedFileURL.path
        let legacy = legacyDefaults.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        if legacy.contains(normalized) { return defaultPath }
        if hasBookmark || isWritable(stored) { return stored }
        return defaultPath
    }

    /// Whether the app can create files in `path`, creating the folder if needed.
    nonisolated static func canWrite(to path: String) -> Bool {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            let probe = (path as NSString).appendingPathComponent(".shotshot-write-test-\(UUID().uuidString)")
            guard fileManager.createFile(atPath: probe, contents: Data()) else { return false }
            try? fileManager.removeItem(atPath: probe)
            return true
        } catch {
            return false
        }
    }

    private func migrateUnusableSavePath() {
        let usable = Self.usableSavePath(
            stored: savePath,
            hasBookmark: accessedSaveFolder != nil,
            legacyDefaults: Self.legacyDefaultSavePaths,
            defaultPath: Self.defaultSavePath,
            isWritable: Self.canWrite(to:)
        )
        guard usable != savePath else { return }
        NSLog("[AppSettings] Save folder %@ is not usable; switching to %@", savePath, usable)
        defaults.removeObject(forKey: Keys.savePathBookmark)
        savePath = usable
    }

    /// Resolves the stored bookmark for the save folder, if any, and starts accessing it.
    private func restoreSaveFolderAccess() {
        guard let bookmark = defaults.data(forKey: Keys.savePathBookmark) else { return }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            NSLog("[AppSettings] Could not resolve the save folder bookmark")
            return
        }
        guard url.standardizedFileURL.path == URL(fileURLWithPath: savePath).standardizedFileURL.path else {
            // The path was changed without a bookmark (e.g. reset to the default): drop the old one.
            defaults.removeObject(forKey: Keys.savePathBookmark)
            return
        }
        startAccessingSaveFolder(url)
        if isStale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: Keys.savePathBookmark)
        }
    }

    private func startAccessingSaveFolder(_ url: URL) {
        accessedSaveFolder?.stopAccessingSecurityScopedResource()
        accessedSaveFolder = url.startAccessingSecurityScopedResource() ? url : nil
    }

    private(set) var hotkeys: [HotkeyAction: Hotkey] = [:]

    func hotkey(for action: HotkeyAction) -> Hotkey {
        hotkeys[action] ?? action.defaultHotkey
    }

    func setHotkey(_ hotkey: Hotkey, for action: HotkeyAction) {
        hotkeys[action] = hotkey
        defaults.set(hotkey.modifiers, forKey: action.modifiersDefaultsKey)
        defaults.set(hotkey.keyCode, forKey: action.keyCodeDefaultsKey)
    }

    var copyToClipboard: Bool = true {
        didSet { defaults.set(copyToClipboard, forKey: Keys.copyToClipboard) }
    }

    var timerSeconds: Int = 3 {
        didSet { defaults.set(timerSeconds, forKey: Keys.timerSeconds) }
    }

    /// Whether clicking a window to capture it keeps the window's drop shadow. Off by default:
    /// the shadow is a transparent margin that most apps show as white padding.
    var windowCaptureIncludesShadow: Bool = false {
        didSet { defaults.set(windowCaptureIncludesShadow, forKey: Keys.windowCaptureIncludesShadow) }
    }

    // MARK: - Editor Settings

    var selectedToolName: String = "select" {
        didSet { defaults.set(selectedToolName, forKey: Keys.selectedTool) }
    }

    var selectedColor: NSColor = defaultSkitchPink {
        didSet {
            let color = selectedColor.usingColorSpace(.deviceRGB) ?? selectedColor
            defaults.set(color.redComponent, forKey: Keys.selectedColorRed)
            defaults.set(color.greenComponent, forKey: Keys.selectedColorGreen)
            defaults.set(color.blueComponent, forKey: Keys.selectedColorBlue)
            defaults.set(color.alphaComponent, forKey: Keys.selectedColorAlpha)
        }
    }

    var lineWidth: CGFloat = 3.0 {
        didSet { defaults.set(lineWidth, forKey: Keys.lineWidth) }
    }

    var fontSize: CGFloat = 32.0 {
        didSet { defaults.set(fontSize, forKey: Keys.fontSize) }
    }

    var useRoundedCorners: Bool = true {
        didSet { defaults.set(useRoundedCorners, forKey: Keys.useRoundedCorners) }
    }

    // MARK: - Output Settings

    var imageFormat: ImageFormat = .png {
        didSet { defaults.set(imageFormat.rawValue, forKey: Keys.imageFormat) }
    }

    /// Quality for JPEG and HEIC (0...1).
    var imageQuality: Double = 0.9 {
        didSet { defaults.set(imageQuality, forKey: Keys.imageQuality) }
    }

    var filenameTemplate: String = ImageExporter.defaultFilenameTemplate {
        didSet { defaults.set(filenameTemplate, forKey: Keys.filenameTemplate) }
    }

    /// Frame rates offered for GIF export.
    static let gifFrameRates = [5, 10, 15, 20]
    /// Maximum GIF widths offered, in pixels; 0 keeps the recorded size.
    static let gifMaxWidths = [320, 480, 640, 800, 1024, 0]

    var gifFrameRate: Int = 10 {
        didSet { defaults.set(gifFrameRate, forKey: Keys.gifFrameRate) }
    }

    /// Maximum GIF width in pixels; 0 keeps the recorded size.
    var gifMaxWidth: Int = 640 {
        didSet { defaults.set(gifMaxWidth, forKey: Keys.gifMaxWidth) }
    }

    /// A new filename (without extension) from the configured template.
    func makeFilename(date: Date = Date()) -> String {
        ImageExporter.filename(template: filenameTemplate, date: date)
    }

    var mosaicType: MosaicType = .pixelateFine {
        didSet { defaults.set(mosaicType.rawValue, forKey: Keys.mosaicType) }
    }

    private init() {
        let suiteName = Self.isRunningTests ? Self.testDefaultsSuiteName
            : Self.isUITesting ? Self.uiTestDefaultsSuiteName : nil
        if let suiteName, let testDefaults = UserDefaults(suiteName: suiteName) {
            testDefaults.removePersistentDomain(forName: suiteName)
            self.defaults = testDefaults
        } else {
            self.defaults = .standard
        }

        // Load existing settings (assign directly to avoid didSet until initial values are set)
        let storedSavePath = defaults.string(forKey: Keys.savePath) ?? Self.defaultSavePath
        let storedClipboard = defaults.object(forKey: Keys.copyToClipboard) as? Bool ?? true
        let storedTimerSeconds = defaults.integer(forKey: Keys.timerSeconds)

        self.savePath = storedSavePath
        for action in HotkeyAction.allCases {
            // Check presence explicitly: key code 0 ("A") is a valid key.
            if defaults.object(forKey: action.keyCodeDefaultsKey) != nil,
               defaults.object(forKey: action.modifiersDefaultsKey) != nil {
                self.hotkeys[action] = Hotkey(
                    keyCode: UInt32(defaults.integer(forKey: action.keyCodeDefaultsKey)),
                    modifiers: UInt32(defaults.integer(forKey: action.modifiersDefaultsKey))
                )
            }
        }
        self.copyToClipboard = storedClipboard
        self.timerSeconds = storedTimerSeconds > 0 ? storedTimerSeconds : 3
        self.windowCaptureIncludesShadow = defaults.object(forKey: Keys.windowCaptureIncludesShadow) as? Bool ?? false

        // Load editor settings
        self.selectedToolName = defaults.string(forKey: Keys.selectedTool) ?? "select"

        // Load color (default: Skitch Pink)
        if defaults.object(forKey: Keys.selectedColorRed) != nil {
            let red = CGFloat(defaults.double(forKey: Keys.selectedColorRed))
            let green = CGFloat(defaults.double(forKey: Keys.selectedColorGreen))
            let blue = CGFloat(defaults.double(forKey: Keys.selectedColorBlue))
            let alpha = CGFloat(defaults.double(forKey: Keys.selectedColorAlpha))
            self.selectedColor = NSColor(red: red, green: green, blue: blue, alpha: alpha)
        } else {
            self.selectedColor = Self.defaultSkitchPink
        }

        // Load line width (default: 3.0)
        let storedLineWidth = defaults.double(forKey: Keys.lineWidth)
        self.lineWidth = storedLineWidth > 0 ? storedLineWidth : 3.0

        // Load font size (default: 32.0)
        let storedFontSize = defaults.double(forKey: Keys.fontSize)
        self.fontSize = storedFontSize > 0 ? storedFontSize : 32.0

        // Load rounded-corner setting (default: true)
        if defaults.object(forKey: Keys.useRoundedCorners) != nil {
            self.useRoundedCorners = defaults.bool(forKey: Keys.useRoundedCorners)
        } else {
            self.useRoundedCorners = true
        }

        // Load mosaic type (default: pixelateFine)
        if let storedMosaicType = defaults.string(forKey: Keys.mosaicType),
           let mosaicType = MosaicType(rawValue: storedMosaicType) {
            self.mosaicType = mosaicType
        } else {
            self.mosaicType = .pixelateFine
        }

        // Load output settings
        self.imageFormat = defaults.string(forKey: Keys.imageFormat).flatMap(ImageFormat.init(rawValue:)) ?? .png
        let storedQuality = defaults.double(forKey: Keys.imageQuality)
        self.imageQuality = storedQuality > 0 ? min(storedQuality, 1) : 0.9
        self.filenameTemplate = defaults.string(forKey: Keys.filenameTemplate) ?? ImageExporter.defaultFilenameTemplate

        let storedFrameRate = defaults.integer(forKey: Keys.gifFrameRate)
        self.gifFrameRate = Self.gifFrameRates.contains(storedFrameRate) ? storedFrameRate : 10
        if let storedWidth = defaults.object(forKey: Keys.gifMaxWidth) as? Int, Self.gifMaxWidths.contains(storedWidth) {
            self.gifMaxWidth = storedWidth
        } else {
            self.gifMaxWidth = 640
        }
        restoreSaveFolderAccess()
        migrateUnusableSavePath()
    }
}
