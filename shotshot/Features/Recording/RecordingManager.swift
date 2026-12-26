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

/// What a recording captures besides the screen.
struct RecordingOptions: Equatable, Sendable {
    /// Record the system's audio output (other apps; ShotShot's own sounds are excluded).
    var recordsSystemAudio = false
    /// Record the default microphone.
    var recordsMicrophone = false
    /// Draw a circle around the cursor on clicks (ScreenCaptureKit's `showMouseClicks`).
    var showsMouseClicks = false
}

@MainActor
final class RecordingManager: NSObject {
    private var stream: SCStream?
    private var streamOutput: RecordingStreamOutput?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInputs: [AVAssetWriterInput] = []
    private(set) var isRecording = false
    private var indicatorWindow: RecordingIndicatorWindow?
    private var stopContinuation: CheckedContinuation<URL, Error>?
    private var tempFileURL: URL?

    var recording: Bool { isRecording }

    func startRecording(selection: CaptureSelection) async throws -> URL {
        guard !isRecording else { throw RecordingError.alreadyRecording }

        isRecording = true
        NSLog("[RecordingManager] Starting recording for rect: %@", String(describing: selection.rect))

        do {
            let url = try await beginRecording(selection: selection)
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
    /// saved with), H.264 where possible, fed with BGRA pixel buffers, plus one AAC track for
    /// each audio source enabled in `options` (fed with the PCM sample buffers ScreenCaptureKit
    /// delivers).
    nonisolated static func makeAssetWriter(
        outputURL: URL,
        width: Int,
        height: Int,
        options: RecordingOptions = RecordingOptions()
    ) throws -> RecordingWriter {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec(width: width, height: height),
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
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
        // Samples come from a live capture; without this, the writer holds video back while it
        // waits to interleave audio, and live frames get dropped.
        input.expectsMediaDataInRealTime = !options.audioSources.isEmpty
        try add(input, to: writer)

        var audioInputs: [RecordingAudioSource: AVAssetWriterInput] = [:]
        for source in options.audioSources {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings(for: source))
            audioInput.expectsMediaDataInRealTime = true
            try add(audioInput, to: writer)
            audioInputs[source] = audioInput
        }

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        return RecordingWriter(writer: writer, input: input, adaptor: adaptor, audioInputs: audioInputs)
    }

    /// AAC settings for an audio track. The writer converts the PCM input (ScreenCaptureKit's
    /// 48 kHz stereo for system audio, the device's native format for the microphone).
    nonisolated static func audioSettings(for source: RecordingAudioSource) -> [String: Any] {
        let channels = source == .microphone ? 1 : systemAudioChannelCount
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: systemAudioSampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000
        ]
    }

    nonisolated static let systemAudioSampleRate = 48_000
    nonisolated static let systemAudioChannelCount = 2

    /// The stream configuration for recording `sourceRect` (in display points) at
    /// `width` x `height`.
    nonisolated static func makeStreamConfiguration(
        sourceRect: CGRect,
        width: Int,
        height: Int,
        options: RecordingOptions
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = width
        config.height = height
        config.scalesToFit = false
        config.showsCursor = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30) // 30fps
        // BGRA is also required for showMouseClicks to take effect.
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showMouseClicks = options.showsMouseClicks

        config.capturesAudio = options.recordsSystemAudio
        if options.recordsSystemAudio {
            config.sampleRate = systemAudioSampleRate
            config.channelCount = systemAudioChannelCount
            config.excludesCurrentProcessAudio = true
        }
        // nil microphoneCaptureDeviceID means the system default microphone.
        config.captureMicrophone = options.recordsMicrophone
        return config
    }

    private nonisolated static func add(_ input: AVAssetWriterInput, to writer: AVAssetWriter) throws {
        guard writer.canAdd(input) else {
            throw RecordingError.writerSetupFailed(
                NSLocalizedString("recording.error.cannot_add_input", comment: "")
            )
        }
        writer.add(input)
    }

    /// H.264 for compatibility; HEVC only for sizes beyond H.264's 4096x2304 limit
    /// (e.g. full-width recordings on very wide displays).
    nonisolated static func codec(width: Int, height: Int) -> AVVideoCodecType {
        let fitsH264 = max(width, height) <= 4096 && min(width, height) <= 2304
        return fitsH264 ? .h264 : .hevc
    }

    // MARK: - Private

    private func beginRecording(selection: CaptureSelection) async throws -> URL {
        // Prepare temp file
        let tempDir = FileManager.default.temporaryDirectory
        let tempURL = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        self.tempFileURL = tempURL

        let adjustedSelection = adjustSelectionForRecording(selection)
        let options = await Self.resolveMicrophoneAccess(AppSettings.shared.recordingOptions)

        // AVAssetWriter configuration (use logical size, not physical pixels)
        let videoWidth = Int(adjustedSelection.rect.width)
        let videoHeight = Int(adjustedSelection.rect.height)
        let recordingWriter = try Self.makeAssetWriter(
            outputURL: tempURL, width: videoWidth, height: videoHeight, options: options
        )
        let writer = recordingWriter.writer

        self.assetWriter = writer
        self.videoInput = recordingWriter.input
        self.audioInputs = Array(recordingWriter.audioInputs.values)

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
            sourceRect: adjustedSelection.rect, width: videoWidth, height: videoHeight, options: options
        )

        let scStream = SCStream(filter: filter, configuration: config, delegate: nil)

        let output = RecordingStreamOutput(recordingWriter: recordingWriter) { [weak self] error in
            NSLog("[RecordingManager] Stream output error: %@", error.localizedDescription)
            Task { @MainActor in
                self?.handleStreamError(error)
            }
        }

        // One serial queue for every output type, so audio is never appended before the
        // video's first frame has started the writer session.
        let queue = DispatchQueue(label: "com.shotshot.recording", qos: .userInitiated)
        try scStream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        if options.recordsSystemAudio {
            try scStream.addStreamOutput(output, type: .audio, sampleHandlerQueue: queue)
        }
        if options.recordsMicrophone {
            try scStream.addStreamOutput(output, type: .microphone, sampleHandlerQueue: queue)
        }
        NSLog(
            "[RecordingManager] Options: systemAudio=%d microphone=%d mouseClicks=%d",
            options.recordsSystemAudio, options.recordsMicrophone, options.showsMouseClicks
        )

        self.stream = scStream
        self.streamOutput = output

        // Start capture
        try await scStream.startCapture()
        NSLog("[RecordingManager] SCStream capture started")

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
            audioInputs.forEach { $0.markAsFinished() }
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
        audioInputs = []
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
            writer.cancelWriting()
        }
        assetWriter = nil
        videoInput = nil
        audioInputs = []

        // Remove temp file
        if let url = tempFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        tempFileURL = nil
        stopContinuation = nil
    }

    /// Asks for microphone access the first time; records without the microphone if denied.
    private static func resolveMicrophoneAccess(_ options: RecordingOptions) async -> RecordingOptions {
        guard options.recordsMicrophone else { return options }
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            granted = true
        case .notDetermined:
            granted = await AVCaptureDevice.requestAccess(for: .audio)
        default:
            granted = false
        }
        guard !granted else { return options }
        NSLog("[RecordingManager] Microphone access denied; recording without the microphone")
        var result = options
        result.recordsMicrophone = false
        return result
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

        let indicator = RecordingIndicatorWindow(selectionRect: selectionInScreen)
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

/// An audio source of a recording; each gets its own AAC track.
enum RecordingAudioSource: CaseIterable, Sendable {
    case system
    case microphone
}

extension RecordingOptions {
    /// Enabled audio sources, in track order.
    var audioSources: [RecordingAudioSource] {
        RecordingAudioSource.allCases.filter { source in
            switch source {
            case .system: return recordsSystemAudio
            case .microphone: return recordsMicrophone
            }
        }
    }
}

/// The AVFoundation objects that write one recording.
struct RecordingWriter {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    /// One input per enabled audio source.
    let audioInputs: [RecordingAudioSource: AVAssetWriterInput]
}
