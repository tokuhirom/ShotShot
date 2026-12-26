import CoreGraphics
import Testing
@testable import ShotShot

struct ImageStitcherTests {
    /// Creates a deterministic noise image so that every row is distinguishable.
    private static func makeNoiseImage(width: Int, height: Int, seed: UInt64 = 42) -> CGImage {
        var state = seed
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<3 {
                // xorshift64
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                pixels[i + channel] = UInt8(truncatingIfNeeded: state)
            }
        }
        let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return context.makeImage()!
    }

    /// Crops rows [top, top + height) where top is measured from the top of the image.
    private static func slice(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

    @Test func emptyInputReturnsNil() {
        #expect(ImageStitcher().stitch(images: []) == nil)
    }

    @Test func singleImageIsReturnedAsIs() {
        let image = Self.makeNoiseImage(width: 64, height: 64)
        let result = ImageStitcher().stitch(images: [image])
        #expect(result === image)
    }

    /// Renders an image into RGBA8 bytes so images with different bitmap layouts can be compared.
    private static func rgbaBytes(of image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    @Test func overlappingSlicesAreStitchedBackIntoTheOriginal() throws {
        let source = Self.makeNoiseImage(width: 200, height: 700)
        // 400 px slices that overlap by 250 px.
        let slices = [
            Self.slice(source, top: 0, height: 400),
            Self.slice(source, top: 150, height: 400),
            Self.slice(source, top: 300, height: 400)
        ]

        let result = try #require(ImageStitcher().stitch(images: slices))

        #expect(result.width == 200)
        #expect(result.height == 700)
        #expect(Self.rgbaBytes(of: result) == Self.rgbaBytes(of: source))
    }

    @Test func identicalImagesAreTreatedAsDuplicates() throws {
        let image = Self.makeNoiseImage(width: 200, height: 400)

        let result = try #require(ImageStitcher().stitch(images: [image, image]))

        #expect(result.height == 400)
    }
}
