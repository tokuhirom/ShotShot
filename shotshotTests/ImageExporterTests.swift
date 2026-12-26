import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ShotShot

struct ImageExporterTests {
    /// A 64x48 image with a gradient, so lossy quality settings change the output size.
    private static func makeImage() -> CGImage {
        let width = 64
        let height = 48
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for x in 0..<width {
            for y in 0..<height {
                context.setFillColor(CGColor(red: CGFloat(x) / 64, green: CGFloat(y) / 48, blue: CGFloat((x * y) % 7) / 7, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return context.makeImage()!
    }

    private struct EncodedProperties {
        let type: String?
        let width: Int?
        let dpi: Double?
    }

    private static func properties(of data: Data) -> EncodedProperties {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return EncodedProperties(type: nil, width: nil, dpi: nil)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return EncodedProperties(
            type: CGImageSourceGetType(source) as String?,
            width: props?[kCGImagePropertyPixelWidth] as? Int,
            dpi: props?[kCGImagePropertyDPIWidth] as? Double
        )
    }

    @Test(arguments: ImageFormat.allCases)
    func encodesEachFormat(format: ImageFormat) throws {
        let data = try #require(ImageExporter.encode(Self.makeImage(), format: format, quality: 0.9))
        let props = Self.properties(of: data)
        #expect(props.type == format.contentType.identifier)
        #expect(props.width == 64)
    }

    @Test func retinaImagesGet144DPI() throws {
        let data = try #require(ImageExporter.encode(Self.makeImage(), format: .png, quality: 1, scaleFactor: 2))
        #expect(Self.properties(of: data).dpi == 144)
    }

    @Test func lowerQualityGivesSmallerJPEG() throws {
        let image = Self.makeImage()
        let high = try #require(ImageExporter.encode(image, format: .jpeg, quality: 1.0))
        let low = try #require(ImageExporter.encode(image, format: .jpeg, quality: 0.3))
        #expect(low.count < high.count)
    }

    @Test func saveUsesFormatExtensionAndRetinaSuffix() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotshot-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = NSImage(cgImage: Self.makeImage(), size: NSSize(width: 32, height: 24))
        let screenshot = Screenshot(image: image, scaleFactor: 2)

        let url = try ImageExporter.save(screenshot, to: directory.path, filename: "shot", format: .jpeg, quality: 0.8)

        #expect(url.lastPathComponent == "shot@2x.jpg")
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    /// A 4x4 image: transparent, except an opaque red top-left pixel.
    private static func makeTransparentImage() -> CGImage {
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.clear(CGRect(x: 0, y: 0, width: 4, height: 4))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 3, width: 1, height: 1))
        return context.makeImage()!
    }

    /// RGBA (straight, 0...255) of the pixel at (x, y) from the top-left of the decoded image.
    private static func pixel(of data: Data, x: Int, y: Int) throws -> [UInt8] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = (y * image.width + x) * 4
        return Array(bytes[offset..<offset + 4])
    }

    @Test func pngKeepsTransparency() throws {
        let data = try #require(ImageExporter.encode(Self.makeTransparentImage(), format: .png, quality: 1))
        #expect(try Self.pixel(of: data, x: 2, y: 2)[3] == 0)
        let red = try Self.pixel(of: data, x: 0, y: 0)
        #expect(red[3] == 255 && red[0] > 240 && red[1] < 15 && red[2] < 15, "\(red)")
    }

    @Test func jpegCompositesTransparencyOntoWhite() throws {
        let data = try #require(ImageExporter.encode(Self.makeTransparentImage(), format: .jpeg, quality: 1))
        let background = try Self.pixel(of: data, x: 2, y: 2)
        #expect(background[3] == 255)
        // White, not black (allow for JPEG compression error).
        #expect(background[0...2].allSatisfy { $0 > 240 })
    }

    @Test func formatsWithoutAlpha() {
        #expect(ImageFormat.png.supportsAlpha)
        #expect(ImageFormat.heic.supportsAlpha)
        #expect(!ImageFormat.jpeg.supportsAlpha)
    }

    @Test func flattenedImageHasNoAlphaChannel() throws {
        let image = Self.makeTransparentImage()
        #expect(ImageExporter.hasAlphaChannel(image))
        let flat = try #require(ImageExporter.flattened(image, background: CGColor(red: 1, green: 1, blue: 1, alpha: 1)))
        #expect(!ImageExporter.hasAlphaChannel(flat))
        #expect(flat.width == 4 && flat.height == 4)
    }

    @Test func formatFromFileExtension() {
        #expect(ImageFormat(fileExtension: "PNG") == .png)
        #expect(ImageFormat(fileExtension: "jpeg") == .jpeg)
        #expect(ImageFormat(fileExtension: "jpg") == .jpeg)
        #expect(ImageFormat(fileExtension: "heic") == .heic)
        #expect(ImageFormat(fileExtension: "gif") == nil)
    }

    private static let sampleDate: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 26
        components.hour = 9
        components.minute = 5
        components.second = 7
        return Calendar.current.date(from: components)!
    }()

    @Test func defaultFilenameKeepsThePreviousFormat() {
        #expect(ImageExporter.generateFilename(date: Self.sampleDate) == "ShotShot_2026-12-26_09-05-07")
    }

    @Test func templateTokensAreExpandedAndUnsafeCharactersReplaced() {
        #expect(ImageExporter.filename(template: "{date}/{time}", date: Self.sampleDate) == "2026-12-26-09-05-07")
        #expect(ImageExporter.filename(template: "Bug {time}: login", date: Self.sampleDate) == "Bug 09-05-07- login")
    }

    @Test func emptyOrHiddenTemplateFallsBackToDefault() {
        #expect(ImageExporter.filename(template: "   ", date: Self.sampleDate) == "ShotShot_2026-12-26_09-05-07")
        #expect(ImageExporter.filename(template: ".hidden", date: Self.sampleDate) == "ShotShot_2026-12-26_09-05-07")
    }
}

struct SaveFailureMessageTests {
    @Test func namesTheFolderAndTheReason() {
        let folder = NSHomeDirectory() + "/Library/Application Support/ShotShot/Screenshots"
        let message = EditorViewModel.saveFailureMessage(ExportError.failedToCreateDirectory, directory: folder)

        #expect(message.contains("~/Library/Application Support/ShotShot/Screenshots"))
        #expect(message.contains(ExportError.failedToCreateDirectory.localizedDescription))
    }

    @Test func saveToAnUncreatableFolderThrows() {
        let screenshot = Screenshot(image: NSImage(size: NSSize(width: 4, height: 4)))
        #expect(throws: ExportError.self) {
            try ImageExporter.save(screenshot, to: "/dev/null/ShotShot", filename: "x")
        }
    }
}
