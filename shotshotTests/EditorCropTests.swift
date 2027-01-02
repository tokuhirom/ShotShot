import AppKit
import Testing
@testable import ShotShot

/// Crops of an editor whose canvas grew around annotations drawn outside the image.
@MainActor
struct EditorCropTests {
    /// A 100 × 100 gray image, with an ellipse reaching past its bottom-right corner.
    private func makeViewModel() throws -> EditorViewModel {
        var bytes = [UInt8](repeating: 128, count: 100 * 100 * 4)
        let context = try #require(CGContext(
            data: &bytes, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let cgImage = try #require(context.makeImage())
        let viewModel = EditorViewModel(screenshot: Screenshot(image: NSImage(cgImage: cgImage, size: NSSize(width: 100, height: 100))))
        viewModel.annotations.append(
            Annotation(type: .ellipse, startPoint: CGPoint(x: 60, y: 60), endPoint: CGPoint(x: 130, y: 130))
        )
        return viewModel
    }

    /// Gray level of pixel (x, y) (top-left origin) of the editor's image.
    private func gray(_ viewModel: EditorViewModel, x: Int, y: Int) throws -> UInt8 {
        let image = try #require(viewModel.screenshot.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return pixel[0]
    }

    @Test func aCropInsideTheImageLeavesNoMargin() throws {
        let viewModel = try makeViewModel()
        #expect(viewModel.needsExpansion)

        viewModel.cropRect = CGRect(x: 10, y: 10, width: 80, height: 80)
        viewModel.applyCrop()

        #expect(viewModel.screenshot.image.size == CGSize(width: 80, height: 80))
        // The ellipse still crosses the new edges, but it is cut there instead of growing the
        // canvas again.
        #expect(viewModel.annotations.count == 1)
        #expect(viewModel.annotations.first?.clipsToImage == true)
        #expect(!viewModel.needsExpansion)
        #expect(viewModel.expandedImageSize == CGSize(width: 80, height: 80))
    }

    @Test func aCropIntoTheMarginKeepsTheMarginItChose() throws {
        let viewModel = try makeViewModel()

        viewModel.cropRect = CGRect(x: 50, y: 50, width: 90, height: 90)
        viewModel.applyCrop()

        #expect(viewModel.screenshot.image.size == CGSize(width: 90, height: 90))
        #expect(try gray(viewModel, x: 10, y: 10) == 128)  // the screenshot
        #expect(try gray(viewModel, x: 85, y: 85) == 255)  // the margin, now part of the image
        // The ellipse fits in the new image: nothing to cut, no margin.
        #expect(viewModel.annotations.first?.clipsToImage == false)
        #expect(viewModel.expandedImageSize == CGSize(width: 90, height: 90))
    }

    @Test func undoRestoresTheMargin() throws {
        let viewModel = try makeViewModel()
        let before = viewModel.expandedImageSize

        viewModel.cropRect = CGRect(x: 10, y: 10, width: 80, height: 80)
        viewModel.applyCrop()
        viewModel.undo()

        #expect(viewModel.screenshot.image.size == CGSize(width: 100, height: 100))
        #expect(viewModel.annotations.first?.clipsToImage == false)
        #expect(viewModel.expandedImageSize == before)
    }
}
