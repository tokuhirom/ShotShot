import CoreGraphics
import Testing
@testable import ShotShot

struct ImageStitcherTests {
    /// Creates a deterministic image of random 3x3 blocks (odd, so it does not alias with
    /// the stitcher sampling every 2nd row). Neighboring pixels are
    /// correlated (like real screen content), so a 1 px misalignment still partly matches.
    private static func makeNoiseImage(width: Int, height: Int, block: Int = 3, seed: UInt64 = 42) -> CGImage {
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

    // MARK: - Retina-sized captures

    /// Creates a large image of random 3x3 blocks quickly: the noise is generated at block
    /// resolution and scaled up without interpolation, so a 1600 px wide image stays cheap in Debug.
    private static func makeLargeNoiseImage(width: Int, height: Int, seed: UInt64 = 7) -> CGImage {
        let block = 3
        let small = makeNoiseImage(width: (width + block - 1) / block, height: (height + block - 1) / block, block: 1, seed: seed)
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.interpolationQuality = .none
        // Anchor at the top so the block grid starts at row 0.
        let scaledHeight = small.height * block
        context.draw(small, in: CGRect(x: 0, y: height - scaledHeight, width: small.width * block, height: scaledHeight))
        return context.makeImage()!
    }

    /// Creates a mostly white "document" page: short bands of noise ("text lines") every
    /// 64 px, with white margins and white space between them.
    private static func makeDocumentImage(width: Int, height: Int) -> CGImage {
        let noise = makeLargeNoiseImage(width: width, height: height, seed: 99)
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var line = 0
        for top in stride(from: 40, to: height - 20, by: 64) {
            // Vary the line length so that lines are distinguishable.
            let length = width / 2 + (line * 211) % (width / 3)
            line += 1
            let rect = CGRect(x: 120, y: height - top - 18, width: length, height: 18)
            context.saveGState()
            context.clip(to: rect)
            context.draw(noise, in: CGRect(x: 0, y: 0, width: width, height: height))
            context.restoreGState()
        }
        return context.makeImage()!
    }

    /// Slices `source` into frames of `frameHeight` rows, scrolled by `step` rows each.
    private static func frames(of source: CGImage, frameHeight: Int, step: Int) -> [CGImage] {
        stride(from: 0, through: source.height - frameHeight, by: step).map {
            slice(source, top: $0, height: frameHeight)
        }
    }

    /// Stitches 11 frames of 1600x1000 px (an 800x500 pt region on a Retina display, scrolled
    /// 80 pt per step) and checks the result and the time taken for the 10 pairs.
    private static func assertRetinaScrollIsStitchedQuickly(source: CGImage) throws {
        let frames = frames(of: source, frameHeight: 1000, step: 160)
        #expect(frames.count == 11)

        let start = ContinuousClock.now
        let result = try #require(ImageStitcher().stitch(images: frames))
        let elapsed = ContinuousClock.now - start

        #expect(result.width == source.width)
        #expect(result.height == source.height)
        #expect(rgbaBytes(of: result) == rgbaBytes(of: source))
        // Generous bound so that slow CI runners stay green; this took about 45 s before
        // the overlap search was vectorized.
        #expect(elapsed < .seconds(3), "Stitching 10 pairs took \(elapsed)")
    }

    @Test func retinaScrollOfDistinctRowsIsStitchedQuickly() throws {
        try Self.assertRetinaScrollIsStitchedQuickly(source: Self.makeLargeNoiseImage(width: 1600, height: 2600))
    }

    @Test func retinaScrollOfMostlyWhitePageIsStitchedQuickly() throws {
        try Self.assertRetinaScrollIsStitchedQuickly(source: Self.makeDocumentImage(width: 1600, height: 2600))
    }

    /// A genuine scroll of a mostly white page looks more than 90% similar when the two frames
    /// are compared without any shift. It must still be stitched, not dropped as a duplicate.
    @Test func largeScrollOfMostlyWhitePageIsNotTreatedAsDuplicate() throws {
        let source = Self.makeDocumentImage(width: 800, height: 1700)
        let slices = [
            Self.slice(source, top: 0, height: 1000),
            Self.slice(source, top: 700, height: 1000)
        ]

        let result = try #require(ImageStitcher().stitch(images: slices))

        #expect(result.height == 1700)
        #expect(Self.rgbaBytes(of: result) == Self.rgbaBytes(of: source))
    }
}
