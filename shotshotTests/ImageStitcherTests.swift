import CoreGraphics
import Testing
@testable import ShotShot

struct ImageStitcherTests {
    /// Creates a deterministic image of random 3x3 blocks (odd, so it does not alias with
    /// the stitcher sampling every 2nd row). Neighboring pixels are
    /// correlated (like real screen content), so a 1 px misalignment still partly matches.
    private static func makeNoiseImage(width: Int, height: Int, seed: UInt64 = 42) -> CGImage {
        let block = 3
        var state = seed
        func next() -> UInt8 {
            // xorshift64
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return UInt8(truncatingIfNeeded: state)
        }
        let blocksX = (width + block - 1) / block
        let blocksY = (height + block - 1) / block
        var colors = [[UInt8]]()
        for _ in 0..<(blocksX * blocksY) {
            colors.append([next(), next(), next()])
        }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let color = colors[(y / block) * blocksX + x / block]
                let i = (y * width + x) * 4
                pixels[i] = color[0]
                pixels[i + 1] = color[1]
                pixels[i + 2] = color[2]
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

    @Test func smallExactOverlapIsStitchedNotDropped() throws {
        let source = Self.makeNoiseImage(width: 200, height: 700)
        // 400 px slices that overlap by only 100 px.
        let slices = [
            Self.slice(source, top: 0, height: 400),
            Self.slice(source, top: 300, height: 400)
        ]

        let result = try #require(ImageStitcher().stitch(images: slices))

        #expect(result.height == 700)
        #expect(Self.rgbaBytes(of: result) == Self.rgbaBytes(of: source))
    }

    @Test func tinyScrollIsTreatedAsDuplicate() throws {
        let source = Self.makeNoiseImage(width: 200, height: 405)
        // Scrolled by only 5 px: beyond the old 90% search range.
        let slices = [
            Self.slice(source, top: 0, height: 400),
            Self.slice(source, top: 5, height: 400)
        ]

        let result = try #require(ImageStitcher().stitch(images: slices))

        #expect(result.height == 400)
    }
}
