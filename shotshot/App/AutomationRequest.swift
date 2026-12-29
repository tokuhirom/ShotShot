#if DEBUG
import CoreGraphics
import Foundation

/// A capture driven by a `shotshot-debug://` URL instead of the interactive overlay,
/// used by the local end-to-end harness (`scripts/e2e/run.sh`). Debug builds only.
///
/// - `capture?rect=x,y,w,h&out=/abs/file.png` captures a region (screen points,
///   top-left origin of the display) and saves it in the format of `out`'s extension.
/// - `capture?window=<CGWindowID>&out=...[&shadow=0|1]` captures a window.
/// - `record?rect=...&duration=<s>&out=/abs/file.mp4[&gif=/abs/file.gif]`
/// - `scroll-capture?rect=...&duration=<s>&out=...[&mode=tracking]` (default: the original mode)
/// - `scroll-capture?mode=auto&rect=...&out=...[&duration=<s>]`: ShotShot scrolls the app
///   itself until the end of the page; `duration` is only a safety limit (default: none).
///
/// All accept `display=<CGDirectDisplayID>` (default: the main display). The app is
/// sandboxed, so output paths must be writable by it, e.g. under `~/Pictures`.
/// A `<out>.result.json` file reports the outcome (see `AutomationResult`).
struct AutomationRequest: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case captureRegion(rect: CGRect)
        case captureWindow(windowID: CGWindowID, includeShadow: Bool?)
        case record(rect: CGRect, duration: TimeInterval, gifOutput: URL?)
        case scrollCapture(rect: CGRect, duration: TimeInterval, tracking: Bool = false)
        case autoScrollCapture(rect: CGRect, duration: TimeInterval?)
    }

    let action: Action
    let output: URL
    let displayID: CGDirectDisplayID?

    /// Image format of `output`, for image-producing actions.
    var imageFormat: ImageFormat? {
        ImageFormat(fileExtension: output.pathExtension)
    }

    /// Where the result of this request is written.
    var resultURL: URL {
        Self.resultURL(for: output)
    }

    static func resultURL(for output: URL) -> URL {
        URL(fileURLWithPath: output.path + ".result.json")
    }

    static let defaultRecordDuration: TimeInterval = 3
    static let defaultScrollDuration: TimeInterval = 5
    /// Upper bound for `duration`, so a typo cannot leave a recording running.
    static let maxDuration: TimeInterval = 120

    /// Parses an automation URL. Returns nil when the URL carries none of the automation
    /// parameters (`out`, `rect`, `window`), i.e. it asks for the normal interactive flow.
    static func parse(_ url: URL) throws -> AutomationRequest? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var query: [String: String] = [:]
        for item in items {
            query[item.name] = item.value ?? ""
        }
        guard query["out"] != nil || query["rect"] != nil || query["window"] != nil else {
            return nil
        }

        guard let outPath = query["out"], outPath.hasPrefix("/") else {
            throw AutomationError.invalidParameter("out", "an absolute path is required")
        }
        let output = URL(fileURLWithPath: outPath)
        let displayID = try query["display"].map { try parseUInt32($0, name: "display") }

        let action: Action
        switch url.host {
        case "capture":
            try requireImageExtension(output)
            if let window = query["window"] {
                let windowID = try parseUInt32(window, name: "window")
                let shadow = try query["shadow"].map { try parseBool($0, name: "shadow") }
                action = .captureWindow(windowID: windowID, includeShadow: shadow)
            } else {
                action = .captureRegion(rect: try parseRect(query["rect"]))
            }
        case "record":
            guard output.pathExtension.lowercased() == "mp4" else {
                throw AutomationError.invalidParameter("out", "a .mp4 path is required")
            }
            var gifOutput: URL?
            if let gif = query["gif"] {
                guard gif.hasPrefix("/"), gif.lowercased().hasSuffix(".gif") else {
                    throw AutomationError.invalidParameter("gif", "an absolute .gif path is required")
                }
                gifOutput = URL(fileURLWithPath: gif)
            }
            action = .record(
                rect: try parseRect(query["rect"]),
                duration: try parseDuration(query["duration"], default: defaultRecordDuration),
                gifOutput: gifOutput
            )
        case "scroll-capture" where query["mode"] == "auto":
            try requireImageExtension(output)
            action = .autoScrollCapture(
                rect: try parseRect(query["rect"]),
                duration: try query["duration"].map { try parseDuration($0, default: maxDuration) }
            )
        case "scroll-capture":
            try requireImageExtension(output)
            action = .scrollCapture(
                rect: try parseRect(query["rect"]),
                duration: try parseDuration(query["duration"], default: defaultScrollDuration),
                tracking: try parseScrollMode(query["mode"])
            )
        default:
            throw AutomationError.unsupportedAction(url.host ?? "")
        }
        return AutomationRequest(action: action, output: output, displayID: displayID)
    }

    /// Parses `x,y,w,h` (points). Width and height must be positive.
    static func parseRect(_ value: String?) throws -> CGRect {
        guard let value else {
            throw AutomationError.invalidParameter("rect", "missing")
        }
        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
            .map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, let x = parts[0], let y = parts[1], let width = parts[2], let height = parts[3],
              [x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0 else {
            throw AutomationError.invalidParameter("rect", "expected x,y,w,h with w,h > 0, got \"\(value)\"")
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func parseDuration(_ value: String?, default defaultValue: TimeInterval) throws -> TimeInterval {
        guard let value else { return defaultValue }
        guard let seconds = Double(value), seconds > 0, seconds <= maxDuration else {
            throw AutomationError.invalidParameter("duration", "expected seconds in (0, \(Int(maxDuration))], got \"\(value)\"")
        }
        return seconds
    }

    /// Whether the scroll capture mode is `tracking`.
    private static func parseScrollMode(_ value: String?) throws -> Bool {
        switch value {
        case nil: return false
        case "tracking": return true
        case let value?: throw AutomationError.invalidParameter("mode", "expected tracking or auto, got \"\(value)\"")
        }
    }

    private static func parseUInt32(_ value: String, name: String) throws -> UInt32 {
        guard let number = UInt32(value) else {
            throw AutomationError.invalidParameter(name, "expected an unsigned integer, got \"\(value)\"")
        }
        return number
    }

    private static func parseBool(_ value: String, name: String) throws -> Bool {
        switch value.lowercased() {
        case "1", "true", "yes": return true
        case "0", "false", "no": return false
        default: throw AutomationError.invalidParameter(name, "expected 0 or 1, got \"\(value)\"")
        }
    }

    private static func requireImageExtension(_ output: URL) throws {
        guard ImageFormat(fileExtension: output.pathExtension) != nil else {
            throw AutomationError.invalidParameter("out", "expected a .png, .jpg or .heic path")
        }
    }
}

enum AutomationError: LocalizedError, Equatable {
    case invalidParameter(String, String)
    case unsupportedAction(String)
    /// The e2e harness reports the case as skipped when the message starts with
    /// `post-event-access-denied`.
    case postEventAccessDenied

    // Debug-only diagnostics for the e2e harness, not shown in the UI: not localized.
    var errorDescription: String? {
        switch self {
        case let .invalidParameter(name, reason):
            return "Invalid parameter '\(name)': \(reason)"
        case .unsupportedAction(let host):
            return "Unsupported automation action '\(host)'"
        case .postEventAccessDenied:
            return "post-event-access-denied: grant Accessibility to this build to let it post scroll events"
        }
    }
}

/// Outcome of an `AutomationRequest`, written as JSON next to its output.
struct AutomationResult: Codable, Equatable, Sendable {
    var ok: Bool
    var error: String?
    var output: String?
    /// Pixel size of the saved image or video.
    var pixelWidth: Int?
    var pixelHeight: Int?
    /// Pixels per point of the capture.
    var scale: Double?
    /// Number of frames captured during a scroll capture (before stitching).
    var scrollFrames: Int?
    /// Whether the tracking scroll capture could not place what was last on screen.
    var scrollIncomplete: Bool?
    var gifOutput: String?
    /// Time from receiving the request to writing the result.
    var elapsedSeconds: Double?

    static func failure(_ message: String, output: URL? = nil) -> AutomationResult {
        AutomationResult(ok: false, error: message, output: output?.path)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
#endif
