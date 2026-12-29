#if DEBUG
@preconcurrency import AVFoundation
import AppKit
import Foundation

/// Runs `AutomationRequest`s for the local end-to-end harness (`scripts/e2e/run.sh`):
/// the real capture, recording and scroll capture code paths with a preselected area,
/// saving straight to the requested file instead of opening the editor or a save panel.
/// Debug builds only.
@MainActor
final class AutomationRunner {
    private let captureManager: CaptureManager
    private let recordingManager: RecordingManager
    private let scrollCaptureManager: ScrollCaptureManager
    private let scrollTrackingManager: ScrollTrackingManager
    private let autoScrollCaptureManager: AutoScrollCaptureManager

    init(
        captureManager: CaptureManager,
        recordingManager: RecordingManager,
        scrollCaptureManager: ScrollCaptureManager,
        scrollTrackingManager: ScrollTrackingManager,
        autoScrollCaptureManager: AutoScrollCaptureManager
    ) {
        self.autoScrollCaptureManager = autoScrollCaptureManager
        self.captureManager = captureManager
        self.recordingManager = recordingManager
        self.scrollCaptureManager = scrollCaptureManager
        self.scrollTrackingManager = scrollTrackingManager
    }

    /// Handles `url` if it is an automation request. Returns false for ordinary URLs,
    /// which then go through the normal interactive flow.
    func handle(_ url: URL) -> Bool {
        let request: AutomationRequest
        do {
            guard let parsed = try AutomationRequest.parse(url) else { return false }
            request = parsed
        } catch {
            NSLog("[Automation] Rejected %@: %@", url.absoluteString, error.localizedDescription)
            // Report the error where the harness waits for it, when `out` is usable.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let out = items.first(where: { $0.name == "out" })?.value, out.hasPrefix("/") {
                let output = URL(fileURLWithPath: out)
                Self.write(.failure(error.localizedDescription, output: output), to: AutomationRequest.resultURL(for: output))
            }
            return true
        }

        NSLog("[Automation] Running %@", url.absoluteString)
        Task { await run(request) }
        return true
    }

    private func run(_ request: AutomationRequest) async {
        let start = Date()
        try? FileManager.default.removeItem(at: request.resultURL)
        var result: AutomationResult
        do {
            result = try await perform(request)
        } catch {
            NSLog("[Automation] Failed: %@", error.localizedDescription)
            result = .failure(error.localizedDescription, output: request.output)
        }
        result.elapsedSeconds = Date().timeIntervalSince(start)
        Self.write(result, to: request.resultURL)
    }

    private func perform(_ request: AutomationRequest) async throws -> AutomationResult {
        try FileManager.default.createDirectory(
            at: request.output.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: request.output)

        switch request.action {
        case .captureRegion(let rect):
            let selection = try selection(rect: rect, request: request)
            let screenshot = try await captureManager.capture(selection: selection)
            return try save(screenshot, request: request)

        case let .captureWindow(windowID, includeShadow):
            // The display only labels the result; WindowCapture finds the window itself.
            let selection = try selection(rect: .zero, request: request, windowID: windowID)
            let screenshot = try await captureManager.capture(selection: selection, includeShadow: includeShadow)
            return try save(screenshot, request: request)

        case let .record(rect, duration, gifOutput):
            let selection = try selection(rect: rect, request: request)
            let tempURL = try await recordingManager.startRecording(
                selection: selection,
                autoStopAfter: duration
            )
            defer { try? FileManager.default.removeItem(at: tempURL) }
            if let gifOutput {
                try? FileManager.default.removeItem(at: gifOutput)
                let settings = AppSettings.shared
                try await VideoExporter.convertMP4ToGIF(
                    source: tempURL,
                    destination: gifOutput,
                    fps: settings.gifFrameRate,
                    maxWidth: CGFloat(settings.gifMaxWidth)
                )
            }
            try FileManager.default.moveItem(at: tempURL, to: request.output)
            let size = try await Self.videoPixelSize(request.output)
            return AutomationResult(
                ok: true,
                output: request.output.path,
                pixelWidth: size.map { Int($0.width) },
                pixelHeight: size.map { Int($0.height) },
                scale: Double(selection.scaleFactor),
                gifOutput: gifOutput?.path
            )

        case let .scrollCapture(rect, duration, tracking):
            let selection = try selection(rect: rect, request: request)
            if tracking {
                let capture = try await scrollTrackingManager.capture(preselected: selection, autoFinishAfter: duration)
                var result = try save(capture.screenshot, request: request)
                result.scrollFrames = capture.frameCount
                result.scrollIncomplete = capture.isIncomplete
                return result
            }
            let screenshot = try await scrollCaptureManager.startScrollCapture(
                preselected: selection,
                autoFinishAfter: duration
            )
            var result = try save(screenshot, request: request)
            result.scrollFrames = scrollCaptureManager.lastFrameCount
            return result

        case let .autoScrollCapture(rect, duration):
            let selection = try selection(rect: rect, request: request)
            let screenshot: Screenshot
            do {
                screenshot = try await autoScrollCaptureManager.startAutoScrollCapture(
                    preselected: selection,
                    autoFinishAfter: duration,
                    requestPermission: false
                )
            } catch AutoScrollCaptureError.postEventAccessDenied {
                throw AutomationError.postEventAccessDenied
            }
            var result = try save(screenshot, request: request)
            result.scrollFrames = autoScrollCaptureManager.lastFrameCount
            return result
        }
    }

    private func selection(rect: CGRect, request: AutomationRequest, windowID: CGWindowID? = nil) throws -> CaptureSelection {
        guard let selection = CaptureSelection.make(rect: rect, displayID: request.displayID, windowID: windowID) else {
            throw CaptureError.noDisplayFound
        }
        return selection
    }

    private func save(_ screenshot: Screenshot, request: AutomationRequest) throws -> AutomationResult {
        guard let format = request.imageFormat else {
            throw AutomationError.invalidParameter("out", "expected a .png, .jpg or .heic path")
        }
        try ImageExporter.write(screenshot, to: request.output, format: format, quality: AppSettings.shared.imageQuality)
        let cgImage = screenshot.cgImage
        return AutomationResult(
            ok: true,
            output: request.output.path,
            pixelWidth: cgImage?.width,
            pixelHeight: cgImage?.height,
            scale: Double(screenshot.scaleFactor)
        )
    }

    nonisolated private static func videoPixelSize(_ url: URL) async throws -> CGSize? {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        return try await track.load(.naturalSize)
    }

    private static func write(_ result: AutomationResult, to url: URL) {
        do {
            // Write to a temporary file first, so the harness never reads a partial result.
            let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
            try result.encoded().write(to: temp)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: temp, to: url)
            NSLog("[Automation] Result (ok=%d) written to %@", result.ok ? 1 : 0, url.path)
        } catch {
            NSLog("[Automation] Failed to write result to %@: %@", url.path, error.localizedDescription)
        }
    }
}
#endif
