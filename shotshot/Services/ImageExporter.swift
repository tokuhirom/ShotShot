import AppKit
import Foundation
import UniformTypeIdentifiers

enum ExportError: LocalizedError {
    case failedToCreateDirectory
    case failedToCreateImageData
    case failedToWriteFile

    var errorDescription: String? {
        switch self {
        case .failedToCreateDirectory:
            return NSLocalizedString("export.image.failed_create_directory", comment: "")
        case .failedToCreateImageData:
            return NSLocalizedString("export.image.failed_create_image_data", comment: "")
        case .failedToWriteFile:
            return NSLocalizedString("export.image.failed_write_file", comment: "")
        }
    }
}

/// File format for saved screenshots.
enum ImageFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg
    case heic

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        }
    }

    var contentType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        }
    }

    /// Whether the quality setting applies (lossy formats).
    var usesQuality: Bool { self != .png }

    /// Whether the format keeps transparency (e.g. window captures' rounded corners and shadow).
    var supportsAlpha: Bool { self != .jpeg }

    var displayName: String {
        switch self {
        case .png: return NSLocalizedString("settings.image_format.png", comment: "")
        case .jpeg: return NSLocalizedString("settings.image_format.jpeg", comment: "")
        case .heic: return NSLocalizedString("settings.image_format.heic", comment: "")
        }
    }

    /// The format matching a file extension, if any.
    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        default: return nil
        }
    }
}

struct ImageExporter {
    static let defaultFilenameTemplate = "ShotShot_{date}_{time}"

    /// Saves a screenshot as `<filename>[@2x].<ext>` in `directory`.
    static func save(
        _ screenshot: Screenshot,
        to directory: String,
        filename: String? = nil,
        format: ImageFormat = .png,
        quality: Double = 0.9
    ) throws -> URL {
        let fileManager = FileManager.default
        let directoryURL = URL(fileURLWithPath: directory)

        if !fileManager.fileExists(atPath: directory) {
            do {
                try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            } catch {
                NSLog("[ImageExporter] Failed to create directory %@: %@", directory, error.localizedDescription)
                throw ExportError.failedToCreateDirectory
            }
        }

        let baseName = filename ?? generateFilename()
        let scaleSuffix = screenshot.isRetina ? "@2x" : ""
        let fileURL = directoryURL
            .appendingPathComponent("\(baseName)\(scaleSuffix)")
            .appendingPathExtension(format.fileExtension)

        try write(screenshot, to: fileURL, format: format, quality: quality)
        return fileURL
    }

    /// Encodes a screenshot and writes it to exactly `fileURL`, whose directory must exist.
    static func write(_ screenshot: Screenshot, to fileURL: URL, format: ImageFormat, quality: Double = 0.9) throws {
        guard let cgImage = screenshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = encode(cgImage, format: format, quality: quality, scaleFactor: screenshot.scaleFactor) else {
            throw ExportError.failedToCreateImageData
        }

        do {
            try data.write(to: fileURL)
        } catch {
            throw ExportError.failedToWriteFile
        }
    }

    static func save(_ image: NSImage, to directory: String, filename: String? = nil) throws -> URL {
        let screenshot = Screenshot(image: image, scaleFactor: 1.0)
        return try save(screenshot, to: directory, filename: filename)
    }

    /// Encodes an image. The DPI is set from the scale factor (144 for Retina) so viewers
    /// show it at its point size. `quality` (0...1) applies to JPEG and HEIC. Formats without
    /// alpha get transparent areas composited onto white rather than black.
    static func encode(_ image: CGImage, format: ImageFormat, quality: Double, scaleFactor: CGFloat = 1.0) -> Data? {
        var image = image
        if !format.supportsAlpha && hasAlphaChannel(image) {
            guard let flat = flattened(image, background: CGColor(red: 1, green: 1, blue: 1, alpha: 1)) else {
                return nil
            }
            image = flat
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            format.contentType.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let dpi = 72.0 * Double(max(scaleFactor, 1))
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ]
        if format.usesQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1)
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Whether the image carries an alpha channel (it may still be fully opaque).
    static func hasAlphaChannel(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            return true
        }
    }

    /// The image composited onto an opaque `background`, without an alpha channel.
    static func flattened(_ image: CGImage, background: CGColor) -> CGImage? {
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        context.setFillColor(background)
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// Default filename using the default template.
    static func generateFilename(date: Date = Date()) -> String {
        filename(template: defaultFilenameTemplate, date: date)
    }

    /// Expands `{date}` (yyyy-MM-dd) and `{time}` (HH-mm-ss) in a template. Characters that are
    /// not allowed in file names are replaced, and an empty result falls back to the default.
    static func filename(template: String, date: Date = Date()) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "HH-mm-ss"

        var name = template
            .replacingOccurrences(of: "{date}", with: dateFormatter.string(from: date))
            .replacingOccurrences(of: "{time}", with: timeFormatter.string(from: date))
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.hasPrefix(".") {
            return filename(template: defaultFilenameTemplate, date: date)
        }
        return name
    }
}
