import AppKit
import ScreenCaptureKit
import Testing
@testable import ShotShot

/// The parts of the tracking scroll capture around `ScrollPageTracker`.
struct ScrollTrackingCaptureTests {
    // MARK: - Images

    @Test func imagesKeepTheirPixels() throws {
        let page = ScrollTestPage.article(height: 300)
        let image = ScrollPageImage(width: page.width, height: page.height, pixels: Data(page.pixels))
        let cgImage = try #require(image.makeCGImage())
        #expect(cgImage.width == 400)
        #expect(cgImage.height == 300)

        let frame = try #require(ScrollFrame(image: cgImage))

        var isSame = true
        for index in page.pixels.indices where index % 4 != 3 && frame.pixels[index] != page.pixels[index] {
            isSame = false
        }
        #expect(isSame)
    }

    /// The rows of a pixel buffer are padded.
    @Test func pixelBufferWithPaddingIsRead() throws {
        let width = 50
        let height = 20
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferBytesPerRowAlignmentKey: 256] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        let pixelBuffer = try #require(buffer)
        #expect(CVPixelBufferGetBytesPerRow(pixelBuffer) > width * 4)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        let base = try #require(CVPixelBufferGetBaseAddress(pixelBuffer)).assumingMemoryBound(to: UInt8.self)
        for row in 0..<height {
            for byte in 0..<(width * 4) {
                base[row * CVPixelBufferGetBytesPerRow(pixelBuffer) + byte] = UInt8((row * 7 + byte) % 256)
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        let frame = try #require(ScrollFrame(pixelBuffer: pixelBuffer))

        #expect(frame.width == width && frame.height == height)
        #expect(frame.pixels[3 * width * 4 + 5] == 26)
        #expect(frame.pixels[19 * width * 4 + 199] == UInt8((19 * 7 + 199) % 256))
    }

    // MARK: - Stream output

    @Test func lastImageIsPlacedWhenFinishing() async throws {
        let page = ScrollTestPage.article(height: 800)
        let output = ScrollTrackingStream(onProgress: { _ in }, onStop: { _ in })
        func image(at offset: Int) throws -> CGImage {
            let pixels = Data(page.pixels(at: offset))
            return try #require(ScrollPageImage(width: page.width, height: 500, pixels: pixels).makeCGImage())
        }

        let result = await output.finish(lastImage: try image(at: 30))

        #expect(result.frameCount == 1)
        #expect(result.page?.height == 500)
        #expect(!result.isLastFrameMissing)
    }

    @Test func streamCapturesTheSelectionAtFullResolution() {
        let selection = CaptureSelection(rect: CGRect(x: 10, y: 20, width: 400, height: 300), displayID: 1, scaleFactor: 2)
        let configuration = ScrollTrackingManager.makeConfiguration(for: selection)
        #expect(configuration.sourceRect == selection.rect)
        #expect(configuration.width == 800)
        #expect(configuration.height == 600)
        #expect(!configuration.showsCursor)
        #expect(configuration.minimumFrameInterval == CMTime(value: 1, timescale: 30))
    }

    // MARK: - Speed

    /// A 800x600 pt region on a Retina display. Prints the time per frame, for comparison with
    /// the 33 ms between frames; the limit is generous, for slow CI runners and Debug builds.
    @Test func retinaFramesArePlacedQuickly() {
        let page = ScrollTestPage.article(width: 1600, height: 3000)
        let screen = ScrollTestPage.Screen(height: 1200)
        let frames = stride(from: 0, through: 1600, by: 100).map { page.pixels(at: $0, on: screen) }
        let tracker = ScrollPageTracker()

        let clock = ContinuousClock()
        var times: [Duration] = []
        for pixels in frames {
            times.append(clock.measure {
                pixels.withUnsafeBytes { bytes in
                    if let frame = ScrollFrame(bgra: bytes.baseAddress!, bytesPerRow: 6400, width: 1600, height: 1200) {
                        tracker.add(frame)
                    }
                }
            })
        }

        times.sort()
        print("[ScrollTracking] 1600x1200 px frame: median \(times[times.count / 2]), slowest \(times[times.count - 1])")
        #expect(tracker.progress.pageHeight == 2800)
        #expect(times[times.count / 2] < .milliseconds(500))
    }

    // MARK: - Overlay

    @MainActor @Test func badgeHasRoomForTheLongerHint() {
        let badge = ScrollCaptureBadgeView(content: .pageHeight)
        let width = badge.preferredWidth
        badge.showsLostHint = true
        #expect(badge.preferredWidth == width)
    }

    @Test(arguments: ["en", "ja"]) func textsAreLocalized(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
        let strings = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
        let keys = [
            "menu.scroll_tracking", "menu.scroll_capture_auto", "hotkey.action.scroll_tracking",
            "hotkey.action.scroll_capture_auto", "scroll.page_height_format", "scroll.lost_hint", "scroll.incomplete"
        ]
        for key in keys {
            #expect(strings[key]?.isEmpty == false, "\(key) in \(language)")
        }
    }
}
