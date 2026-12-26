// Fixture window for the local end-to-end harness (scripts/e2e/run.sh).
//
// Build: swiftc -O -o build/e2e/fixture scripts/e2e/Fixture.swift
// Run:   build/e2e/fixture [--autoscroll-after <seconds>]
//        build/e2e/fixture --render-selftest <dir>   (images for testing the checker offline)
//
// Opens an 800x500 pt window centered on the main display:
// - left half: four solid color quadrants (200x250 pt each),
// - right half: a scroll view (no scrollers) over a tall stack of numbered rows. Each row has
//   a distinct background and a barcode of 10 cells: a black start cell, the row index in 8
//   bits (black = 1, white = 0, most significant first) and a white end cell, so the checker
//   can read the row order back from a stitched scroll capture.
//
// Prints one line of JSON describing the geometry (top-left screen points of the main
// display), then keeps running. Signals:
// - SIGUSR1: start scrolling down by `scrollStep` pt every `scrollInterval` s until the end,
// - SIGUSR2: jump back to the top and come to the front.
// No synthetic input events, so no Accessibility permission is needed.

import AVFoundation
import AppKit

enum Layout {
    static let contentSize = NSSize(width: 800, height: 500)
    static let quadrantSize = NSSize(width: 200, height: 250)
    static let scrollFrame = NSRect(x: 400, y: 0, width: 400, height: 500)  // top-left origin
    static let rowCount = 30
    static let rowHeight: CGFloat = 48
    static let cellCount = 10
    static let cellX: CGFloat = 12  // first cell's left edge within a row
    static let cellPitch: CGFloat = 20
    static let cellWidth: CGFloat = 16
    static let cellTop: CGFloat = 8  // within a row
    static let cellHeight: CGFloat = 32
    static let scrollStep: CGFloat = 80
    static let scrollInterval: TimeInterval = 0.4

    /// sRGB colors (0...255) of the quadrants: top-left, top-right, bottom-left, bottom-right.
    static let quadrantColors: [[Int]] = [
        [220, 40, 40],
        [40, 180, 70],
        [40, 70, 210],
        [235, 200, 40]
    ]

    static func color(_ rgb: [Int]) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb[0]) / 255, green: CGFloat(rgb[1]) / 255, blue: CGFloat(rgb[2]) / 255, alpha: 1)
    }

    /// Mid-tone background of row `index`: never close to black or white in all channels,
    /// so barcode cells stay distinguishable from it.
    static func rowBackground(_ index: Int) -> NSColor {
        let hue = (Double(index) * 0.137).truncatingRemainder(dividingBy: 1)
        let hsb = NSColor(hue: hue, saturation: 0.55, brightness: 0.78, alpha: 1)
        return hsb.usingColorSpace(.sRGB) ?? hsb
    }

    /// Whether cell `cell` of a row's barcode is black.
    static func isBlack(cell: Int, row: Int) -> Bool {
        switch cell {
        case 0: return true
        case cellCount - 1: return false
        default: return (row >> (cellCount - 2 - cell)) & 1 == 1
        }
    }
}

final class QuadrantsView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        for (index, rgb) in Layout.quadrantColors.enumerated() {
            let origin = NSPoint(
                x: CGFloat(index % 2) * Layout.quadrantSize.width,
                y: CGFloat(index / 2) * Layout.quadrantSize.height
            )
            Layout.color(rgb).setFill()
            NSRect(origin: origin, size: Layout.quadrantSize).fill()
        }
    }
}

final class RowsView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .bold),
            .foregroundColor: NSColor.black
        ]
        for row in 0..<Layout.rowCount {
            let top = CGFloat(row) * Layout.rowHeight
            let rowRect = NSRect(x: 0, y: top, width: bounds.width, height: Layout.rowHeight)
            guard rowRect.intersects(dirtyRect) else { continue }
            Layout.rowBackground(row).setFill()
            rowRect.fill()
            for cell in 0..<Layout.cellCount {
                (Layout.isBlack(cell: cell, row: row) ? NSColor.black : NSColor.white).setFill()
                NSRect(
                    x: Layout.cellX + CGFloat(cell) * Layout.cellPitch,
                    y: top + Layout.cellTop,
                    width: Layout.cellWidth,
                    height: Layout.cellHeight
                ).fill()
            }
            ("Row \(row)" as NSString).draw(at: NSPoint(x: 230, y: top + 12), withAttributes: attributes)
        }
    }
}

final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var scrollView: NSScrollView!
    private var scrollTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private let autoscrollAfter: TimeInterval?

    init(autoscrollAfter: TimeInterval?) {
        self.autoscrollAfter = autoscrollAfter
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else {
            FileHandle.standardError.write("No screen\n".data(using: .utf8)!)
            exit(1)
        }
        let visible = screen.visibleFrame
        let contentRect = NSRect(
            x: (visible.midX - Layout.contentSize.width / 2).rounded(),
            y: (visible.midY - Layout.contentSize.height / 2).rounded(),
            width: Layout.contentSize.width,
            height: Layout.contentSize.height
        )
        window = NSWindow(contentRect: contentRect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "ShotShot E2E Fixture"
        window.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(origin: .zero, size: Layout.contentSize))
        let quadrants = QuadrantsView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        content.addSubview(quadrants)

        // The content view is not flipped: convert the top-left scroll frame.
        let scrollFrame = NSRect(
            x: Layout.scrollFrame.minX,
            y: Layout.contentSize.height - Layout.scrollFrame.maxY,
            width: Layout.scrollFrame.width,
            height: Layout.scrollFrame.height
        )
        scrollView = NSScrollView(frame: scrollFrame)
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.drawsBackground = false
        scrollView.documentView = RowsView(frame: NSRect(
            x: 0, y: 0, width: Layout.scrollFrame.width, height: CGFloat(Layout.rowCount) * Layout.rowHeight
        ))
        content.addSubview(scrollView)
        window.contentView = content

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        scroll(to: 0)

        installSignalHandlers()
        if let autoscrollAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + autoscrollAfter) { [weak self] in
                self?.startScrolling()
            }
        }

        // Report the geometry once the window is on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.printGeometry(screen: screen)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func installSignalHandlers() {
        for (signalNumber, handler) in [(SIGUSR1, startScrolling), (SIGUSR2, resetScroll)] as [(Int32, () -> Void)] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler(handler: handler)
            source.resume()
            signalSources.append(source)
        }
    }

    private var maxOffset: CGFloat {
        CGFloat(Layout.rowCount) * Layout.rowHeight - Layout.scrollFrame.height
    }

    private func scroll(to offset: CGFloat) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func startScrolling() {
        scrollTimer?.invalidate()
        scrollTimer = Timer.scheduledTimer(withTimeInterval: Layout.scrollInterval, repeats: true) { [weak self] timer in
            guard let self else { return }
            let next = min(self.scrollView.contentView.bounds.origin.y + Layout.scrollStep, self.maxOffset)
            self.scroll(to: next)
            if next >= self.maxOffset {
                timer.invalidate()
                print("{\"event\":\"scrolled-to-end\"}")
                fflush(stdout)
            }
        }
    }

    /// Scrolls back to the top and brings the window in front of other apps' windows.
    private func resetScroll() {
        scrollTimer?.invalidate()
        scrollTimer = nil
        scroll(to: 0)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func topLeftRect(_ rect: NSRect, screen: NSScreen) -> [String: Double] {
        [
            "x": Double(rect.minX - screen.frame.minX),
            "y": Double(screen.frame.maxY - rect.maxY),
            "w": Double(rect.width),
            "h": Double(rect.height)
        ]
    }

    private func printGeometry(screen: NSScreen) {
        guard let contentView = window.contentView else { return }
        let contentOnScreen = window.convertToScreen(contentView.convert(contentView.bounds, to: nil))
        let scrollOnScreen = window.convertToScreen(scrollView.convert(scrollView.bounds, to: nil))
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let geometry: [String: Any] = [
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
            "windowID": window.windowNumber,
            "displayID": Int(displayID),
            "scale": Double(window.backingScaleFactor),
            "frame": topLeftRect(window.frame, screen: screen),
            "content": topLeftRect(contentOnScreen, screen: screen),
            "scroll": topLeftRect(scrollOnScreen, screen: screen),
            "quadrantColors": Layout.quadrantColors,
            "quadrantSize": ["w": Double(Layout.quadrantSize.width), "h": Double(Layout.quadrantSize.height)],
            "rowCount": Layout.rowCount,
            "rowHeight": Double(Layout.rowHeight),
            "cellCount": Layout.cellCount,
            "cellX": Double(Layout.cellX),
            "cellPitch": Double(Layout.cellPitch),
            "cellWidth": Double(Layout.cellWidth),
            "cellTop": Double(Layout.cellTop),
            "cellHeight": Double(Layout.cellHeight)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        print(line)
        fflush(stdout)
    }
}

// MARK: - Self-test images

/// Renders what correct captures of the fixture look like (at 2x) plus deliberately broken
/// ones, so the checker can be tested without Screen Recording permission.
enum SelfTest {
    static let scale = 2
    static let titleBarHeight = 28

    static func render(_ view: NSView) -> CGImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        )!
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage!
    }

    static func context(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    static func write(_ image: CGImage, _ url: URL, type: String, flattenOnWhite: Bool = false) {
        var image = image
        if flattenOnWhite {
            let context = context(width: image.width, height: image.height)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            image = context.makeImage()!
        }
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    /// One second of H.264 at the point size clamped to multiples of 16, like a recording.
    static func writeVideo(_ region: CGImage, to url: URL) {
        try? FileManager.default.removeItem(at: url)
        let width = Int(Layout.contentSize.width) / 16 * 16
        let height = Int(Layout.contentSize.height) / 16 * 16
        let writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { usleep(1000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixelBuffer = buffer!
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            // Crop to the top like a recording of a clamped rect: the content's top 496 pt.
            context.draw(region, in: CGRect(x: 0, y: CGFloat(height) - Layout.contentSize.height,
                                            width: Layout.contentSize.width, height: Layout.contentSize.height))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
    }

    static func writeGIF(_ region: CGImage, to url: URL) {
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 3, nil)!
        for _ in 0..<3 {
            CGImageDestinationAddImage(destination, region, nil)
        }
        CGImageDestinationFinalize(destination)
    }

    static func run(directory: String) {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let width = Int(Layout.contentSize.width)
        let height = Int(Layout.contentSize.height)

        // Region capture: the content, quadrants on the left and the top rows on the right.
        let content = NSView(frame: NSRect(origin: .zero, size: Layout.contentSize))
        content.addSubview(QuadrantsView(frame: NSRect(x: 0, y: 0, width: 400, height: 500)))
        content.addSubview(RowsView(frame: NSRect(x: 400, y: CGFloat(height) - CGFloat(Layout.rowCount) * Layout.rowHeight,
                                                  width: 400, height: CGFloat(Layout.rowCount) * Layout.rowHeight)))
        let region = render(content)
        write(region, dir.appendingPathComponent("region.png"), type: "public.png")
        write(region, dir.appendingPathComponent("region.jpg"), type: "public.jpeg")
        write(region, dir.appendingPathComponent("region.heic"), type: "public.heic")

        // Window capture without shadow: a title bar above the content, rounded corners.
        let windowW = width * scale
        let windowH = (height + titleBarHeight) * scale
        let windowContext = context(width: windowW, height: windowH)
        let windowRect = CGRect(x: 0, y: 0, width: windowW, height: windowH)
        windowContext.addPath(CGPath(roundedRect: windowRect, cornerWidth: 20, cornerHeight: 20, transform: nil))
        windowContext.clip()
        windowContext.setFillColor(CGColor(gray: 0.9, alpha: 1))
        windowContext.fill(windowRect)
        windowContext.draw(region, in: CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
        let window = windowContext.makeImage()!
        write(window, dir.appendingPathComponent("window.png"), type: "public.png")
        write(window, dir.appendingPathComponent("window.jpg"), type: "public.jpeg", flattenOnWhite: true)

        // Scroll capture: the whole document, as a perfect stitch would produce it.
        let rows = RowsView(frame: NSRect(x: 0, y: 0, width: 400, height: CGFloat(Layout.rowCount) * Layout.rowHeight))
        let scroll = render(rows)
        write(scroll, dir.appendingPathComponent("scroll.png"), type: "public.png")

        // Broken stitch: 100 pt repeated in the middle.
        let repeatPixels = 100 * scale
        let brokenContext = context(width: scroll.width, height: scroll.height + repeatPixels)
        let splitFromTop = 700 * scale
        let top = scroll.cropping(to: CGRect(x: 0, y: 0, width: scroll.width, height: splitFromTop))!
        let rest = scroll.cropping(to: CGRect(x: 0, y: splitFromTop - repeatPixels, width: scroll.width,
                                              height: scroll.height - splitFromTop + repeatPixels))!
        brokenContext.draw(rest, in: CGRect(x: 0, y: 0, width: rest.width, height: rest.height))
        brokenContext.draw(top, in: CGRect(x: 0, y: rest.height, width: top.width, height: top.height))
        write(brokenContext.makeImage()!, dir.appendingPathComponent("scroll-broken.png"), type: "public.png")

        writeVideo(region, to: dir.appendingPathComponent("video.mp4"))
        writeGIF(region, to: dir.appendingPathComponent("video.gif"))

        let rect: (Int, Int, Int, Int) -> [String: Int] = { ["x": $0, "y": $1, "w": $2, "h": $3] }
        let geometry: [String: Any] = [
            "pid": 0, "windowID": 0, "displayID": 0, "scale": Double(scale),
            "frame": rect(0, 0, width, height + titleBarHeight),
            "content": rect(0, titleBarHeight, width, height),
            "scroll": rect(400, titleBarHeight, 400, height),
            "quadrantColors": Layout.quadrantColors,
            "quadrantSize": ["w": Double(Layout.quadrantSize.width), "h": Double(Layout.quadrantSize.height)],
            "rowCount": Layout.rowCount, "rowHeight": Double(Layout.rowHeight), "cellCount": Layout.cellCount,
            "cellX": Double(Layout.cellX), "cellPitch": Double(Layout.cellPitch), "cellWidth": Double(Layout.cellWidth),
            "cellTop": Double(Layout.cellTop), "cellHeight": Double(Layout.cellHeight)
        ]
        let data = try! JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys])
        try! data.write(to: dir.appendingPathComponent("fixture.json"))
        print("Self-test images written to \(dir.path)")
    }
}

// MARK: - Main

var autoscrollAfter: TimeInterval?
let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--render-selftest"), index + 1 < arguments.count {
    SelfTest.run(directory: arguments[index + 1])
    exit(0)
}
if let index = arguments.firstIndex(of: "--autoscroll-after"), index + 1 < arguments.count {
    autoscrollAfter = TimeInterval(arguments[index + 1])
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = FixtureDelegate(autoscrollAfter: autoscrollAfter)
app.delegate = delegate
app.run()
