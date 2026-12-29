import AVFoundation
import CoreVideo
import ImageIO
import ScreenCaptureKit
import Testing
@testable import ShotShot

/// Exercises the recording writer and GIF export with synthetic frames
/// (no Screen Recording permission needed).
struct VideoPipelineTests {
    private static let width = 160
    private static let height = 120
    private static let fps: Int32 = 10
    private static let frameCount = 20  // 2 seconds

    private static func temporaryURL(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("shotshot-test-\(UUID().uuidString)")
            .appendingPathExtension(ext)
    }

    /// Writes `frameCount` solid-color frames with the app's recording writer.
    private static func writeTestMovie() async throws -> URL {
        let url = temporaryURL("mp4")
        let recordingWriter = try RecordingManager.makeAssetWriter(outputURL: url, width: width, height: height)
        let writer = recordingWriter.writer
        let input = recordingWriter.input
        let adaptor = recordingWriter.adaptor
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixelBuffer = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let base = try #require(CVPixelBufferGetBaseAddress(pixelBuffer))
            memset(base, Int32(index * 12), CVPixelBufferGetDataSize(pixelBuffer))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            let time = CMTime(value: CMTimeValue(index), timescale: fps)
            #expect(adaptor.append(pixelBuffer, withPresentationTime: time))
        }

        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return url
    }

    @Test func recordingWriterProducesH264InAnMP4Container() async throws {
        let url = try await Self.writeTestMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        // ISO base media file: bytes 4..<8 are "ftyp", followed by a non-QuickTime brand.
        let header = try FileHandle(forReadingFrom: url).read(upToCount: 12) ?? Data()
        #expect(String(bytes: header[4..<8], encoding: .ascii) == "ftyp")
        #expect(String(bytes: header[8..<12], encoding: .ascii) != "qt  ")

        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let formats = try await track.load(.formatDescriptions)
        #expect(formats.first.map(CMFormatDescriptionGetMediaSubType) == kCMVideoCodecType_H264)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: Self.width, height: Self.height))
    }

    @Test func gifExportSamplesFramesAndScalesDown() async throws {
        let movie = try await Self.writeTestMovie()
        let gif = Self.temporaryURL("gif")
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: gif)
        }

        try await VideoExporter.convertMP4ToGIF(source: movie, destination: gif, fps: 5, maxWidth: 80)

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        let count = CGImageSourceGetCount(source)
        #expect((9...10).contains(count), "2 s at 5 fps should give about 10 frames, got \(count)")
        let firstFrame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(firstFrame.width == 80)
        #expect(firstFrame.height == 60)
    }

    @Test func codecIsH264UnlessTheSizeExceedsItsLimit() {
        #expect(RecordingManager.codec(width: 1920, height: 1080) == .h264)
        #expect(RecordingManager.codec(width: 4096, height: 2304) == .h264)
        #expect(RecordingManager.codec(width: 1080, height: 1920) == .h264)
        #expect(RecordingManager.codec(width: 5120, height: 1440) == .hevc)
        #expect(RecordingManager.codec(width: 3000, height: 3000) == .hevc)
    }

    @Test func gifExportWithoutWidthLimitKeepsTheRecordedSize() async throws {
        let movie = try await Self.writeTestMovie()
        let gif = Self.temporaryURL("gif")
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: gif)
        }

        try await VideoExporter.convertMP4ToGIF(source: movie, destination: gif, fps: 10, maxWidth: 0)

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        #expect((19...20).contains(CGImageSourceGetCount(source)), "2 s at 10 fps")
        let firstFrame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(firstFrame.width == Self.width)
        #expect(firstFrame.height == Self.height)
    }

    @Test func streamConfiguration() {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 200)
        let config = RecordingManager.makeStreamConfiguration(sourceRect: rect, width: 300, height: 200)

        #expect(config.pixelFormat == kCVPixelFormatType_32BGRA)
        #expect(config.showsCursor)
        #expect(!config.showMouseClicks)
        #expect(config.sourceRect == rect)
        #expect(!config.capturesAudio)
    }
}

struct RecordingIndicatorLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func borderSurroundsTheSelectionWithoutCoveringIt() {
        let selection = CGRect(x: 100, y: 100, width: 400, height: 300)
        let layout = RecordingIndicatorWindow.layout(selectionRect: selection, screenFrame: screen)
        #expect(layout.borderFrame.contains(selection))
        #expect(layout.borderFrame.insetBy(dx: RecordingIndicatorWindow.borderPadding, dy: RecordingIndicatorWindow.borderPadding)
            .insetBy(dx: RecordingIndicatorWindow.borderLineWidth, dy: RecordingIndicatorWindow.borderLineWidth) == selection)
    }

    @Test func badgeSitsAboveTheSelectionAndOutsideIt() {
        let selection = CGRect(x: 100, y: 100, width: 400, height: 300)
        let badge = RecordingIndicatorWindow.layout(selectionRect: selection, screenFrame: screen).badgeFrame
        #expect(badge.minY > selection.maxY)
        #expect(!badge.intersects(selection))
        #expect(screen.contains(badge))
    }

    @Test func badgeMovesBelowWhenTheSelectionTouchesTheTop() {
        let selection = CGRect(x: 100, y: 500, width: 400, height: 400)  // top edge at the screen top
        let badge = RecordingIndicatorWindow.layout(selectionRect: selection, screenFrame: screen).badgeFrame
        #expect(badge.maxY < selection.minY)
        #expect(screen.contains(badge))
    }

    @Test func badgeGoesInsideForAFullScreenSelection() {
        let badge = RecordingIndicatorWindow.layout(selectionRect: screen, screenFrame: screen).badgeFrame
        #expect(screen.contains(badge))
    }

    @Test func badgeStaysOnScreenNearTheRightEdge() {
        let selection = CGRect(x: 1400, y: 100, width: 40, height: 40)
        let badge = RecordingIndicatorWindow.layout(selectionRect: selection, screenFrame: screen).badgeFrame
        #expect(badge.maxX <= screen.maxX)
    }
}

@MainActor
struct ScrollCaptureOverlayLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let badgeWidth: CGFloat = 330

    private func layout(_ selection: CGRect) -> ScrollCaptureOverlayWindow.Layout {
        ScrollCaptureOverlayWindow.layout(selectionRect: selection, screenFrame: screen, badgeWidth: badgeWidth)
    }

    @Test func borderSurroundsTheSelection() {
        let selection = CGRect(x: 100, y: 200, width: 400, height: 500)
        let outset = ScrollCaptureOverlayWindow.borderPadding + ScrollCaptureOverlayWindow.borderLineWidth
        #expect(layout(selection).borderFrame == selection.insetBy(dx: -outset, dy: -outset))
    }

    @Test func badgeSitsBelowTheSelectionWithoutCoveringIt() {
        let selection = CGRect(x: 100, y: 200, width: 400, height: 500)
        let badge = layout(selection).badgeFrame
        #expect(badge.maxY < selection.minY)
        #expect(!badge.intersects(selection))
        #expect(badge.width == badgeWidth)
    }

    @Test func badgeMovesAboveWhenThereIsNoRoomBelow() {
        let selection = CGRect(x: 100, y: 10, width: 400, height: 500)
        let badge = layout(selection).badgeFrame
        #expect(badge.minY > selection.maxY)
        #expect(screen.contains(badge))
    }

    @Test func badgeGoesInsideOnlyForANearlyFullScreenSelection() {
        let selection = CGRect(x: 0, y: 10, width: 1440, height: 880)
        let badge = layout(selection).badgeFrame
        #expect(selection.contains(badge))
    }

    @Test func badgeStaysOnScreenNearTheRightEdge() {
        let selection = CGRect(x: 1300, y: 200, width: 140, height: 300)
        let badge = layout(selection).badgeFrame
        #expect(badge.maxX <= screen.maxX)
        #expect(badge.minX >= screen.minX)
    }

    @Test func borderWindowLetsScrollAndClicksThrough() {
        let overlay = ScrollCaptureOverlayWindow(
            selectionRect: CGRect(x: 100, y: 200, width: 400, height: 500),
            screenFrame: screen,
            badge: .pageHeight
        )
        defer { overlay.close() }
        #expect(overlay.borderWindow.ignoresMouseEvents)
        #expect(!overlay.badgeWindow.ignoresMouseEvents)
        #expect(!overlay.badgeWindow.frame.intersects(CGRect(x: 100, y: 200, width: 400, height: 500)))
    }
}
