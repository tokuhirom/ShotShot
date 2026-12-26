// Checker for the local end-to-end harness (scripts/e2e/run.sh).
//
// Build: swiftc -O -o build/e2e/check scripts/e2e/Check.swift
// Usage (fixture.json is the line Fixture prints):
//   check region  <fixture.json> <image>                 region capture of the fixture content
//   check window  <fixture.json> <image> <shadow 0|1>    window capture of the fixture window
//   check scroll  <fixture.json> <image>                 scroll capture of the fixture rows
//   check video   <fixture.json> <mp4>                   recording of the fixture content
//   check gif     <gif>                                  GIF export of a recording
//   check overlap <fixture.json> <pid>                   a window of <pid> is in front of the fixture content
//
// Prints one line per assertion and exits 1 if any fails.

import AVFoundation
import AppKit
import CoreGraphics
import ImageIO

// MARK: - Reporting

var failures = 0

func check(_ condition: Bool, _ message: String) {
    print("  \(condition ? "ok  " : "FAIL") \(message)")
    if !condition { failures += 1 }
}

func fatal(_ message: String) -> Never {
    print("  FAIL \(message)")
    exit(1)
}

// MARK: - Fixture geometry

struct Rect {
    let x, y, w, h: Double
    init(_ dict: Any?) {
        let dict = dict as? [String: Double] ?? [:]
        x = dict["x"] ?? 0
        y = dict["y"] ?? 0
        w = dict["w"] ?? 0
        h = dict["h"] ?? 0
    }
}

struct Fixture {
    let json: [String: Any]
    var scale: Double { json["scale"] as? Double ?? 1 }
    var windowID: Int { json["windowID"] as? Int ?? 0 }
    var frame: Rect { Rect(json["frame"]) }
    var content: Rect { Rect(json["content"]) }
    var scroll: Rect { Rect(json["scroll"]) }
    var quadrantColors: [[Int]] { json["quadrantColors"] as? [[Int]] ?? [] }
    var quadrantSize: Rect { Rect(json["quadrantSize"]) }
    func number(_ key: String) -> Double { json[key] as? Double ?? Double(json[key] as? Int ?? 0) }

    init(path: String) {
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            fatal("cannot read fixture geometry \(path)")
        }
        self.json = json
    }

    /// Center points (top-left origin, relative to the content) of the four quadrants.
    var quadrantCenters: [(Double, Double)] {
        let size = quadrantSize
        return (0..<4).map { index in
            (Double(index % 2) * size.w + size.w / 2, Double(index / 2) * size.h + size.h / 2)
        }
    }
}

// MARK: - Pixels

/// An image redrawn into an sRGB RGBA buffer (color matched from the image's own color
/// space), with top-left origin for lookups.
struct Pixels {
    let width: Int
    let height: Int
    private let data: [UInt8]

    init(_ image: CGImage) {
        let width = image.width
        let height = image.height
        self.width = width
        self.height = height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        data = buffer
    }

    /// Unpremultiplied RGBA at (x, y), top-left origin.
    func rgba(_ x: Int, _ y: Int) -> [Int] {
        let x = min(max(x, 0), width - 1)
        let y = min(max(y, 0), height - 1)
        // CGContext memory starts with the top row.
        let offset = (y * width + x) * 4
        let alpha = Int(data[offset + 3])
        guard alpha > 0 else { return [0, 0, 0, 0] }
        return (0..<3).map { min(255, Int(data[offset + $0]) * 255 / alpha) } + [alpha]
    }

    /// Average RGB over a (2r+1)^2 square.
    func averageRGB(_ x: Int, _ y: Int, radius: Int = 2) -> [Int] {
        var sum = [0, 0, 0]
        var count = 0
        for dy in -radius...radius {
            for dx in -radius...radius {
                let pixel = rgba(x + dx, y + dy)
                for channel in 0..<3 { sum[channel] += pixel[channel] }
                count += 1
            }
        }
        return sum.map { $0 / count }
    }
}

func loadImage(_ path: String) -> (CGImage, CGImageSource) {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fatal("cannot decode image \(path)")
    }
    return (image, source)
}

func close(_ a: [Int], _ b: [Int], tolerance: Int) -> Bool {
    zip(a.prefix(3), b.prefix(3)).allSatisfy { abs($0 - $1) <= tolerance }
}

func tolerance(for path: String) -> Int {
    // Captures go through the display's color profile and back; lossy formats add noise.
    path.lowercased().hasSuffix(".png") ? 24 : 36
}

/// Checks the four quadrant colors of the fixture content drawn at `origin` (pixels).
func checkQuadrants(_ pixels: Pixels, fixture: Fixture, originX: Double, originY: Double, scale: Double, tolerance: Int) {
    for (index, center) in fixture.quadrantCenters.enumerated() {
        let x = Int(originX + center.0 * scale)
        let y = Int(originY + center.1 * scale)
        let actual = pixels.averageRGB(x, y)
        let expected = fixture.quadrantColors[index]
        check(close(actual, expected, tolerance: tolerance), "quadrant \(index) at (\(x),\(y)) is \(actual), expected \(expected) ±\(tolerance)")
    }
}

// MARK: - Checks

func checkRegion(_ fixture: Fixture, _ path: String) {
    let (image, _) = loadImage(path)
    let scale = fixture.scale
    let expectedW = Int(fixture.content.w * scale)
    let expectedH = Int(fixture.content.h * scale)
    check(image.width == expectedW && image.height == expectedH, "size \(image.width)x\(image.height), expected \(expectedW)x\(expectedH)")
    checkQuadrants(Pixels(image), fixture: fixture, originX: 0, originY: 0, scale: scale, tolerance: tolerance(for: path))
}

/// Bounding box (pixels) of the opaque pixels, i.e. the window without its shadow.
func opaqueBounds(_ pixels: Pixels) -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    // The window body is large: scanning every other pixel is enough.
    for y in stride(from: 0, to: pixels.height, by: 2) {
        for x in stride(from: 0, to: pixels.width, by: 2) where pixels.rgba(x, y)[3] >= 250 {
            minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
        }
    }
    return maxX < 0 ? nil : (minX, minY, maxX, maxY)
}

func checkWindow(_ fixture: Fixture, _ path: String, shadow: Bool) {
    let (image, _) = loadImage(path)
    let pixels = Pixels(image)
    let scale = fixture.scale
    let frameW = Int(fixture.frame.w * scale)
    let frameH = Int(fixture.frame.h * scale)
    let isJPEG = path.lowercased().hasSuffix(".jpg") || path.lowercased().hasSuffix(".jpeg")
    let tolerance = tolerance(for: path)

    if shadow {
        check(image.width > frameW + 20 && image.height > frameH + 20,
              "size \(image.width)x\(image.height) is larger than the window \(frameW)x\(frameH) (shadow kept)")
    } else {
        check(abs(image.width - frameW) <= 2 && abs(image.height - frameH) <= 2,
              "size \(image.width)x\(image.height), expected the window size \(frameW)x\(frameH) ±2 (no shadow)")
    }

    // Corners: outside the rounded window corner (and faded shadow).
    for (x, y) in [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)] {
        let pixel = pixels.rgba(x, y)
        if isJPEG {
            check(pixel[3] == 255 && pixel.prefix(3).allSatisfy { $0 >= 235 }, "JPEG corner (\(x),\(y)) is white: \(pixel)")
        } else {
            check(pixel[3] <= 40, "corner (\(x),\(y)) is transparent: alpha \(pixel[3])")
        }
    }

    // Locate the window body to sample the content.
    var originX = 0.0
    var originY = 0.0
    if !isJPEG {
        guard let bounds = opaqueBounds(pixels) else {
            check(false, "the image has opaque pixels")
            return
        }
        let bodyW = bounds.maxX - bounds.minX + 1
        let bodyH = bounds.maxY - bounds.minY + 1
        check(abs(bodyW - frameW) <= 6 && abs(bodyH - frameH) <= 6,
              "opaque window body \(bodyW)x\(bodyH) matches the window \(frameW)x\(frameH) ±6")
        originX = Double(bounds.minX)
        originY = Double(bounds.minY)
    }
    // Content offset within the window frame (title bar height).
    let contentX = originX + (fixture.content.x - fixture.frame.x) * scale
    let contentY = originY + (fixture.content.y - fixture.frame.y) * scale
    checkQuadrants(pixels, fixture: fixture, originX: contentX, originY: contentY, scale: scale, tolerance: tolerance)
}

enum Cell { case black, white, other }

func classify(_ rgb: [Int]) -> Cell {
    if rgb.allSatisfy({ $0 < 80 }) { return .black }
    if rgb.allSatisfy({ $0 > 175 }) { return .white }
    return .other
}

/// Reads the row index encoded in the barcode at pixel row `y`, or nil if there is none.
func decodeRow(_ pixels: Pixels, y: Int, fixture: Fixture, scale: Double) -> Int? {
    let count = Int(fixture.number("cellCount"))
    var value = 0
    for cell in 0..<count {
        let centerX = fixture.number("cellX") + Double(cell) * fixture.number("cellPitch") + fixture.number("cellWidth") / 2
        let kind = classify(pixels.averageRGB(Int(centerX * scale), y, radius: 1))
        switch (cell, kind) {
        case (0, .black): continue
        case (count - 1, .white): continue
        case (0, _), (count - 1, _), (_, .other): return nil
        case (_, .black): value = value * 2 + 1
        case (_, .white): value *= 2
        }
    }
    return value
}

func checkScroll(_ fixture: Fixture, _ path: String) {
    let (image, _) = loadImage(path)
    let pixels = Pixels(image)
    let scale = fixture.scale
    let viewportW = Int(fixture.scroll.w * scale)
    let viewportH = Int(fixture.scroll.h * scale)
    let rowCount = Int(fixture.number("rowCount"))
    check(image.width == viewportW, "width \(image.width), expected the viewport width \(viewportW)")
    check(image.height > viewportH, "height \(image.height) is taller than the viewport \(viewportH)")

    // Runs of identical decoded indices down the image.
    var runs: [(index: Int, start: Int, length: Int)] = []
    for y in 0..<image.height {
        guard let index = decodeRow(pixels, y: y, fixture: fixture, scale: scale) else { continue }
        if let last = runs.last, last.index == index, last.start + last.length >= y - 1 {
            runs[runs.count - 1].length = y - last.start + 1
        } else {
            runs.append((index, y, 1))
        }
    }
    let sequence = runs.map(\.index)
    print("  info rows read top to bottom: \(sequence)")
    check(!sequence.isEmpty, "row barcodes are readable")
    guard !sequence.isEmpty else { return }
    check(sequence.first == 0, "starts at row 0 (got \(sequence.first!))")
    check(sequence.last == rowCount - 1, "ends at the last row \(rowCount - 1) (got \(sequence.last!))")
    let consecutive = zip(sequence, sequence.dropFirst()).allSatisfy { $1 == $0 + 1 }
    check(consecutive, "rows appear once each, in order, with none missing")

    // A seam inside a row would make its barcode shorter or taller than drawn.
    let expectedLength = fixture.number("cellHeight") * scale
    let middle = runs.dropFirst().dropLast()
    let badRuns = middle.filter { abs(Double($0.length) - expectedLength) > 3 }
    check(badRuns.isEmpty, "every row's barcode is \(Int(expectedLength)) px tall ±3"
        + (badRuns.isEmpty ? "" : " (off: " + badRuns.map { "row \($0.index)=\($0.length)px" }.joined(separator: ", ") + ")"))
}

func checkVideo(_ fixture: Fixture, _ path: String) async {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
        fatal("no video track in \(path)")
    }
    let size = (try? await track.load(.naturalSize)) ?? .zero
    // RecordingManager records at the point size, clamped down to multiples of 16.
    let expectedW = Int(fixture.content.w) / 16 * 16
    let expectedH = Int(fixture.content.h) / 16 * 16
    check(Int(size.width) == expectedW && Int(size.height) == expectedH,
          "video size \(Int(size.width))x\(Int(size.height)), expected \(expectedW)x\(expectedH)")

    let descriptions = (try? await track.load(.formatDescriptions)) ?? []
    let codec = descriptions.first.map { CMFormatDescriptionGetMediaSubType($0) }
    check(codec == kCMVideoCodecType_H264, "codec is H.264 (got \(codec.map(fourCC) ?? "none"))")

    let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
    check(duration > 0.5, String(format: "duration %.2f s > 0.5 s", duration))

    var frames = 0
    if let reader = try? AVAssetReader(asset: asset) {
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { frames += 1 }
        }
    }
    check(frames > 0, "\(frames) frames")

    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    if let (frame, _) = try? await generator.image(at: CMTime(seconds: duration / 2, preferredTimescale: 600)) {
        // The video is at point size: one pixel per point.
        let videoScale = Double(frame.width) / Double(expectedW)
        checkQuadrants(Pixels(frame), fixture: fixture, originX: 0, originY: 0, scale: videoScale, tolerance: 48)
    } else {
        check(false, "a frame can be decoded from the middle of the video")
    }
}

func fourCC(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    return String(bytes: bytes, encoding: .ascii) ?? String(code)
}

func checkGIF(_ path: String) {
    let (image, source) = loadImage(path)
    let frames = CGImageSourceGetCount(source)
    check(frames > 1, "\(frames) frames")
    check(image.width > 0 && image.height > 0, "frame size \(image.width)x\(image.height)")
}

func checkOverlap(_ fixture: Fixture, pid: Int32) {
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] else {
        fatal("cannot list windows")
    }
    let content = CGRect(x: fixture.content.x, y: fixture.content.y, width: fixture.content.w, height: fixture.content.h)
    // The list is ordered front to back.
    var found = false
    for window in windows {
        if window[kCGWindowNumber as String] as? Int == fixture.windowID { break }
        guard window[kCGWindowOwnerPID as String] as? Int32 == pid,
              window[kCGWindowLayer as String] as? Int == 0,
              let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
        if bounds.intersection(content).width > 50 && bounds.intersection(content).height > 50 {
            found = true
            print("  info ShotShot window \(window[kCGWindowNumber as String] ?? "?") at \(bounds) overlaps the fixture")
        }
    }
    check(found, "a ShotShot window is in front of the fixture content")
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: check region|window|scroll|video|gif|overlap ...")
    exit(2)
}

switch args[1] {
case "region" where args.count == 4:
    checkRegion(Fixture(path: args[2]), args[3])
case "window" where args.count == 5:
    checkWindow(Fixture(path: args[2]), args[3], shadow: args[4] == "1")
case "scroll" where args.count == 4:
    checkScroll(Fixture(path: args[2]), args[3])
case "video" where args.count == 4:
    let fixture = Fixture(path: args[2])
    let path = args[3]
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await checkVideo(fixture, path)
        done.signal()
    }
    done.wait()
case "gif" where args.count == 3:
    checkGIF(args[2])
case "overlap" where args.count == 4:
    checkOverlap(Fixture(path: args[2]), pid: Int32(args[3]) ?? 0)
default:
    print("usage: check region|window|scroll|video|gif|overlap ...")
    exit(2)
}
exit(failures == 0 ? 0 : 1)
