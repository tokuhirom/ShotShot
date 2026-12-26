@preconcurrency import AVFoundation
import AppKit
import Foundation
@preconcurrency import ScreenCaptureKit

enum RecordingError: LocalizedError {
    case alreadyRecording
    case noDisplay
    case writerSetupFailed(String)
    case streamFailed(String)

    var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return NSLocalizedString("recording.error.already_recording", comment: "")
        case .noDisplay:
            return NSLocalizedString("recording.error.no_display", comment: "")
        case .writerSetupFailed(let msg):
            let format = NSLocalizedString("recording.error.writer_setup_failed_format", comment: "")
            return String.localizedStringWithFormat(format, msg)
        case .streamFailed(let msg):
            let format = NSLocalizedString("recording.error.stream_failed_format", comment: "")
            return String.localizedStringWithFormat(format, msg)
        }
    }
}

@MainActor
final class RecordingManager: NSObject {
    private var stream: SCStream?
    private var streamOutput: RecordingStreamOutput?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private(set) var isRecording = false
    private var indicatorWindow: RecordingIndicatorWindow?
    private var stopContinuation: CheckedContinuation<URL, Error>?
    private var tempFileURL: URL?
    /// Incremented per recording, so a pending auto-stop never stops a later recording.
    private var recordingGeneration = 0

    var recording: Bool { isRecording }

    /// Records `selection` until `stopRecording()` (or the indicator's stop button) and
    /// returns the temporary MP4.
    /// - Parameters:
    ///   - showsMouseClicks: Overrides the "show mouse clicks" setting when non-nil.
    ///   - autoStopAfter: Stops by itself after this many seconds of capture
    ///     (the Debug e2e automation uses this).
    func startRecording(
        selection: CaptureSelection,
        showsMouseClicks: Bool? = nil,
        autoStopAfter: TimeInterval? = nil
    ) async throws -> URL {
        guard !isRecording else { throw RecordingError.alreadyRecording }

        isRecording = true
        recordingGeneration += 1
        NSLog("[RecordingManager] Starting recording for rect: %@", String(describing: selection.rect))

        do {
            let url = try await beginRecording(
                selection: selection,
                showsMouseClicks: showsMouseClicks ?? AppSettings.shared.showMouseClicks,
                autoStopAfter: autoStopAfter
            )
            return url
        } catch {
            await cleanupOnError()
            throw error
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        NSLog("[RecordingManager] Stopping recording...")

        Task { @MainActor in
            await finalizeRecording()
        }
    }

    /// Creates the writer for a recording: an MP4 container (matching the .mp4 extension it is
    /// saved with), H.264 where possible, fed with BGRA pixel buffers.
    nonisolated static func makeAssetWriter(
        outputURL: URL,
        width: Int,
        height: Int
    ) throws -> RecordingWriter {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec(width: width, height: height),
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            // sRGB frames: BT.709 primaries and matrix, sRGB-like transfer.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]

        // Create format hint for BGRA input
        var formatDescription: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCVPixelFormatType_32BGRA,
            width: Int32(width),
            height: Int32(height),
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings, sourceFormatHint: formatDescription)
        input.expectsMediaDataInRealTime = false

        guard writer.canAdd(input) else {
            throw RecordingError.writerSetupFailed(
                NSLocalizedString("recording.error.cannot_add_input", comment: "")
            )
        }
        writer.add(input)

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        return RecordingWriter(writer: writer, input: input, adaptor: adaptor)
    }

    /// Stream settings for a recording: 30 fps BGRA frames with the cursor, and optionally
    /// a circle drawn around the cursor on each click.
    nonisolated static func makeStreamConfiguration(
        sourceRect: CGRect,
        width: Int,
        height: Int,
        showsMouseClicks: Bool
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = width
        config.height = height
        config.scalesToFit = false
        config.showsCursor = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30) // 30fps
        config.pixelFormat = kCVPixelFormatType_32BGRA  // also required for showMouseClicks
        config.colorSpaceName = CGColorSpace.sRGB  // matches the BT.709 tags of the video track
        config.showMouseClicks = showsMouseClicks
        return config
    }

    /// H.264 for compatibility; HEVC only for sizes beyond H.264's 4096x2304 limit
    /// (e.g. full-width recordings on very wide displays).
    nonisolated static func codec(width: Int, height: Int) -> AVVideoCodecType {
        let fitsH264 = max(width, height) <= 4096 && min(width, height) <= 2304
        return fitsH264 ? .h264 : .hevc
    }

    // MARK: - Private

    private func beginRecording(
        selection: CaptureSelection,
        showsMouseClicks: Bool,
        autoStopAfter: TimeInterval?
    ) async throws -> URL {
        // Prepare temp file
        let tempDir = FileManager.default.temporaryDirectory
        let tempURL = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        self.tempFileURL = tempURL

        let adjustedSelection = adjustSelectionForRecording(selection)

        // AVAssetWriter configuration (use logical size, not physical pixels)
        let videoWidth = Int(adjustedSelection.rect.width)
        let videoHeight = Int(adjustedSelection.rect.height)
        let recordingWriter = try Self.makeAssetWriter(outputURL: tempURL, width: videoWidth, height: videoHeight)
        let writer = recordingWriter.writer
        let input = recordingWriter.input
        let adaptor = recordingWriter.adaptor

        self.assetWriter = writer
        self.videoInput = input

        if !writer.startWriting() {
            let error = writer.error ?? RecordingError.writerSetupFailed(
                NSLocalizedString("recording.error.start_writing_failed", comment: "")
            )
            NSLog("[RecordingManager] startWriting failed: %@", error.localizedDescription)
            throw error
        }
        NSLog("[RecordingManager] startWriting ok. status=%ld", writer.status.rawValue)

        // Show indicator first so we can exclude it from recording
        showIndicator(for: adjustedSelection)

        // SCStream configuration
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { $0.displayID == adjustedSelection.displayID }) else {
            throw RecordingError.noDisplay
        }

        // Exclude all of ShotShot's windows, including the indicator shown above
        let excludedWindows = content.ownWindows
        NSLog("[RecordingManager] Excluding %d own windows from recording", excludedWindows.count)

        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let config = Self.makeStreamConfiguration(
            sourceRect: adjustedSelection.rect,
            width: videoWidth,
            height: videoHeight,
            showsMouseClicks: showsMouseClicks
        )

        let scStream = SCStream(filter: filter, configuration: config, delegate: nil)

        let output = RecordingStreamOutput(writer: writer, videoInput: input, pixelBufferAdaptor: adaptor) { [weak self] error in
            NSLog("[RecordingManager] Stream output error: %@", error.localizedDescription)
            Task { @MainActor in
                self?.handleStreamError(error)
            }
        }

        try scStream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "com.shotshot.recording", qos: .userInitiated))

        self.stream = scStream
        self.streamOutput = output

        // Start capture
        try await scStream.startCapture()
        NSLog("[RecordingManager] SCStream capture started")

        if let autoStopAfter {
            let generation = recordingGeneration
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(autoStopAfter * 1_000_000_000))
                guard let self, self.recordingGeneration == generation else { return }
                self.stopRecording()
            }
        }

        // Wait for stop
        let resultURL: URL = try await withCheckedThrowingContinuation { continuation in
            self.stopContinuation = continuation
        }

        return resultURL
    }

    private func finalizeRecording() async {
        guard isRecording else { return }
        isRecording = false

        // Close indicator
        indicatorWindow?.close()
        indicatorWindow = nil

        // Stop SCStream
        if let stream = stream {
            do {
                try await stream.stopCapture()
                NSLog("[RecordingManager] SCStream capture stopped")
            } catch {
                NSLog("[RecordingManager] Error stopping stream: %@", error.localizedDescription)
            }
        }
        stream = nil
        streamOutput = nil

        // AVAssetWriter finalize
        if let writer = assetWriter, writer.status == .writing {
            videoInput?.markAsFinished()
            await writer.finishWriting()
            NSLog("[RecordingManager] AVAssetWriter finalized, status: %d", writer.status.rawValue)

            if writer.status == .completed, let url = tempFileURL {
                stopContinuation?.resume(returning: url)
            } else {
                let error = writer.error ?? RecordingError.writerSetupFailed(
                    NSLocalizedString("recording.error.writer_finalization_failed", comment: "")
                )
                stopContinuation?.resume(throwing: error)
            }
        } else {
            let error = RecordingError.writerSetupFailed(
                NSLocalizedString("recording.error.writer_not_writing", comment: "")
            )
            stopContinuation?.resume(throwing: error)
        }

        stopContinuation = nil
        assetWriter = nil
        videoInput = nil
        tempFileURL = nil
    }

    private func cleanupOnError() async {
        isRecording = false

        indicatorWindow?.close()
        indicatorWindow = nil

        if let stream = stream {
            try? await stream.stopCapture()
        }
        stream = nil
        streamOutput = nil

        if let writer = assetWriter, writer.status == .writing {
            videoInput?.markAsFinished()
            writer.cancelWriting()
        }
        assetWriter = nil
        videoInput = nil

        // Remove temp file
        if let url = tempFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        tempFileURL = nil
        stopContinuation = nil
    }

    private func showIndicator(for selection: CaptureSelection) {
        // Convert selection area to screen coordinates
        guard let screen = NSScreen.screens.first(where: { $0.displayID == selection.displayID }) ?? NSScreen.main else {
            return
        }

        // CaptureSelection.rect is in screen coordinates (top-left origin),
        // so convert to NSWindow coordinates (bottom-left origin)
        let screenFrame = screen.frame
        let selectionInScreen = NSRect(
            x: screenFrame.origin.x + selection.rect.origin.x,
            y: screenFrame.origin.y + screenFrame.height - selection.rect.origin.y - selection.rect.height,
            width: selection.rect.width,
            height: selection.rect.height
        )

        let indicator = RecordingIndicatorWindow(selectionRect: selectionInScreen, screenFrame: screen.frame)
        indicator.onStop = { [weak self] in
            self?.stopRecording()
        }
        indicator.makeKeyAndOrderFront()
        indicatorWindow = indicator
    }

    private func adjustSelectionForRecording(_ selection: CaptureSelection) -> CaptureSelection {
        let integralRect = selection.rect.integral
        let width = Int(integralRect.width)
        let height = Int(integralRect.height)

        // H.264/HEVC can require dimensions aligned to 16. Clamp down to nearest multiple of 16.
        let adjustedWidth = max((width / 16) * 16, 16)
        let adjustedHeight = max((height / 16) * 16, 16)

        let adjustedRect = CGRect(
            x: integralRect.origin.x,
            y: integralRect.origin.y,
            width: CGFloat(adjustedWidth),
            height: CGFloat(adjustedHeight)
        )

        if adjustedRect != selection.rect {
            NSLog("[RecordingManager] Adjusted selection rect for recording: %@ -> %@", NSStringFromRect(selection.rect), NSStringFromRect(adjustedRect))
        }

        return CaptureSelection(
            rect: adjustedRect,
            displayID: selection.displayID,
            scaleFactor: selection.scaleFactor
        )
    }

    private func handleStreamError(_ error: Error) {
        guard isRecording else { return }
        NSLog("[RecordingManager] Handling stream error, stopping recording")
        stopRecording()
    }
}

/// The AVFoundation objects that write one recording.
struct RecordingWriter {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
}
