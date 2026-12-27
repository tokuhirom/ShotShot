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
        // Generous bound so that slow CI runners stay green (about 0.8 s locally, 3.7 s seen on
        // an Intel runner running the suite in parallel); this took about 45 s before the
        // overlap search was vectorized.
        #expect(elapsed < .seconds(10), "Stitching 10 pairs took \(elapsed)")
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

    // MARK: - Static header and footer rows

    /// The first row (from the top) where two images differ, or nil if they are the same.
    /// Unlike comparing the byte arrays, a failure reports one number instead of a huge diff.
    private static func firstDifferingRow(_ image: CGImage, _ expected: CGImage) -> Int? {
        let bytes = rgbaBytes(of: image)
        let expectedBytes = rgbaBytes(of: expected)
        let rowLength = image.width * 4
        for row in 0..<max(image.height, expected.height) {
            let range = (row * rowLength)..<((row + 1) * rowLength)
            guard image.width == expected.width, range.upperBound <= bytes.count, range.upperBound <= expectedBytes.count,
                  bytes[range] == expectedBytes[range] else { return row }
        }
        return nil
    }

    /// Creates an image filled with one opaque color.
    private static func makeSolidImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// Stacks images of the same width vertically, the first one at the top.
    private static func stack(_ images: [CGImage]) -> CGImage {
        let width = images[0].width
        let height = images.reduce(0) { $0 + $1.height }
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
        var top = 0
        for image in images {
            context.draw(image, in: CGRect(x: 0, y: height - top - image.height, width: width, height: image.height))
            top += image.height
        }
        return context.makeImage()!
    }

    /// Frames of a scroll view with a static `header` and `footer` around a viewport of
    /// `viewport` rows that scrolls through `content` by `step` rows per frame.
    private static func framesWithStaticBands(
        content: CGImage, header: CGImage?, footer: CGImage?, viewport: Int, step: Int
    ) -> [CGImage] {
        stride(from: 0, through: content.height - viewport, by: step).map { top in
            stack([header, slice(content, top: top, height: viewport), footer].compactMap { $0 })
        }
    }

    /// Every frame starts with the same 1 px dark row (e.g. a window's title bar separator
    /// above the scrolled region). It must appear once at the top, not at every seam.
    @Test func staticOnePixelTopRowAppearsOnlyOnce() throws {
        let line = Self.makeSolidImage(width: 200, height: 1, red: 0.1, green: 0.1, blue: 0.1)
        let content = Self.makeNoiseImage(width: 200, height: 899)
        let frames = Self.framesWithStaticBands(content: content, header: line, footer: nil, viewport: 399, step: 100)
        #expect(frames.count == 6)

        let result = try #require(ImageStitcher().stitch(images: frames))

        let expected = Self.stack([line, content])
        #expect(result.height == expected.height)
        #expect(Self.firstDifferingRow(result, expected) == nil)
    }

    /// Same as above at Retina size with scrolls of 160 px and 320 px, as in the end-to-end test.
    @Test func staticOnePixelTopRowAppearsOnlyOnceAtRetinaSize() throws {
        let line = Self.makeSolidImage(width: 800, height: 1, red: 0.1, green: 0.1, blue: 0.1)
        let content = Self.makeLargeNoiseImage(width: 800, height: 2879)
        let tops = [0, 320, 480, 800, 960, 1280, 1440, 1600, 1760, 1880]
        let frames = tops.map { Self.stack([line, Self.slice(content, top: $0, height: 999)]) }

        let result = try #require(ImageStitcher().stitch(images: frames))

        let expected = Self.stack([line, content])
        #expect(result.height == expected.height)
        #expect(Self.firstDifferingRow(result, expected) == nil)
    }

    /// A sticky header of 100 px and a sticky footer of 60 px around scrolling content: the
    /// header appears once at the top, the footer once at the bottom, the content once in between.
    @Test func stickyHeaderAndFooterAppearOnlyOnce() throws {
        let header = Self.makeNoiseImage(width: 300, height: 100, seed: 5)
        let footer = Self.makeNoiseImage(width: 300, height: 60, seed: 9)
        let content = Self.makeNoiseImage(width: 300, height: 1160)
        let frames = Self.framesWithStaticBands(content: content, header: header, footer: footer, viewport: 440, step: 120)
        #expect(frames.count == 7)

        let result = try #require(ImageStitcher().stitch(images: frames))

        let expected = Self.stack([header, content, footer])
        #expect(result.height == expected.height)
        #expect(Self.firstDifferingRow(result, expected) == nil)
    }

    /// Like a toolbar and a status bar: plain colored header and footer bands, with content
    /// made of distinct solid rows (like a list) that scrolls by a non-multiple of the row height.
    @Test func plainStickyBandsAroundListRowsAppearOnlyOnce() throws {
        let width = 300
        let header = Self.makeSolidImage(width: width, height: 90, red: 0.85, green: 0.85, blue: 0.88)
        let footer = Self.makeSolidImage(width: width, height: 50, red: 0.3, green: 0.3, blue: 0.35)
        let rowHeight = 61
        let rows = (0..<24).map { (index: Int) -> CGImage in
            let red = CGFloat((index * 97) % 256) / 255
            let green = CGFloat((index * 53 + 40) % 256) / 255
            let blue = CGFloat((index * 31 + 90) % 256) / 255
            return Self.makeSolidImage(width: width, height: rowHeight, red: red, green: green, blue: blue)
        }
        let content = Self.stack(rows)
        let viewport = 500
        let frames = Self.framesWithStaticBands(content: content, header: header, footer: footer, viewport: viewport, step: 160)
        let lastTop = (content.height - viewport) / 160 * 160
        let expectedContent = Self.slice(content, top: 0, height: lastTop + viewport)

        let result = try #require(ImageStitcher().stitch(images: frames))

        let expected = Self.stack([header, expectedContent, footer])
        #expect(result.height == expected.height)
        #expect(Self.firstDifferingRow(result, expected) == nil)
    }

    /// A page whose top margin is blank looks like a static header between the first two
    /// frames. That must not lose or duplicate any rows.
    @Test func blankTopMarginIsStitchedExactly() throws {
        let margin = Self.makeSolidImage(width: 200, height: 150, red: 1, green: 1, blue: 1)
        let source = Self.stack([margin, Self.makeNoiseImage(width: 200, height: 350)])
        let slices = [
            Self.slice(source, top: 0, height: 400),
            Self.slice(source, top: 100, height: 400)
        ]

        let result = try #require(ImageStitcher().stitch(images: slices))

        #expect(result.height == 500)
        #expect(Self.firstDifferingRow(result, source) == nil)
    }
}
