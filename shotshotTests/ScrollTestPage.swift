import Foundation
@testable import ShotShot

/// A generated page to scroll, as BGRA pixels. Its "text" consists of random but repeatable
/// 5x7 glyphs, so that lines differ from each other like real text.
struct ScrollTestPage {
    let width: Int
    let height: Int
    private(set) var pixels: [UInt8]
    private var random: Random

    /// A small repeatable random number generator (a linear congruential one).
    struct Random {
        private var state: UInt32
        init(seed: Int) { state = UInt32(truncatingIfNeeded: seed) &* 2_654_435_761 &+ 1 }
        mutating func next(_ limit: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 16) % limit
        }
    }

    init(width: Int = 400, height: Int, background: UInt8 = 255, seed: Int = 1) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: background, count: width * height * 4)
        random = Random(seed: seed)
    }

    // MARK: - Drawing

    mutating func fill(x: Int, y: Int, width: Int, height: Int, color: [UInt8]) {
        for row in (y..<(y + height)).clamped(to: 0..<self.height) {
            for column in (x..<(x + width)).clamped(to: 0..<self.width) {
                let index = (row * self.width + column) * 4
                pixels[index] = color[0]
                pixels[index + 1] = color[1]
                pixels[index + 2] = color[2]
            }
        }
    }

    /// Draws glyphs 12 px wide and 14 px high. The same number always looks the same.
    mutating func text(_ glyphs: [Int], x: Int, y: Int, color: [UInt8] = [40, 40, 40]) {
        for (position, glyph) in glyphs.enumerated() where glyph > 0 {
            var shape = Random(seed: glyph)
            for row in 0..<7 {
                for column in 0..<5 where shape.next(2) == 0 {
                    fill(x: x + position * 12 + column * 2, y: y + row * 2, width: 2, height: 2, color: color)
                }
            }
        }
    }

    /// Draws `count` random glyphs, with gaps between the words.
    mutating func randomText(count: Int, x: Int, y: Int) {
        let glyphs = (0..<count).map { _ in random.next(7) == 0 ? 0 : 1 + random.next(40) }
        text(glyphs, x: x, y: y)
    }

    // MARK: - Pages

    /// Paragraphs of text.
    static func article(width: Int = 400, height: Int, seed: Int = 1) -> ScrollTestPage {
        var page = ScrollTestPage(width: width, height: height, seed: seed)
        var y = 20
        while y < height - 30 {
            for _ in 0..<(2 + page.random.next(4)) {
                page.randomText(count: (width - 180) / 12 + page.random.next(10), x: 30, y: y)
                y += 24
            }
            y += 22
        }
        return page
    }

    /// A heading here and there on an otherwise empty page.
    static func sparse(height: Int) -> ScrollTestPage {
        var page = ScrollTestPage(height: height, seed: 5)
        for y in stride(from: 60, to: height - 30, by: 170) {
            page.randomText(count: 8, x: 24, y: y + page.random.next(60))
        }
        return page
    }

    /// Rows that are all the same, or differ only in a number.
    static func table(height: Int, numbered: Bool) -> ScrollTestPage {
        var page = ScrollTestPage(height: height)
        for (row, y) in stride(from: 0, to: height, by: 36).enumerated() {
            page.fill(x: 0, y: y, width: page.width, height: 1, color: [210, 210, 210])
            if numbered {
                page.text(String(1000 + row).map { 50 + Int(String($0))! }, x: 20, y: y + 11)
            }
            page.text([3, 9, 14, 2, 27, 8], x: 120, y: y + 11)
            page.text([5, 11, 30], x: 280, y: y + 11)
        }
        return page
    }

    // MARK: - Frames

    /// What a captured region shows of the page, besides the page itself.
    struct Screen {
        var height = 500
        /// Bars at the top and bottom that do not scroll.
        var header: ScrollTestPage?
        var footer: ScrollTestPage?
        /// A column on the left that does not scroll.
        var sidebar: ScrollTestPage?
        /// Rows and columns of the page that show something else in every frame.
        var video: (rows: Range<Int>, columns: Range<Int>)?
    }

    /// The pixels of `screen` with the page scrolled by `offset`. Past the end of the page, the
    /// frame shows its background.
    func pixels(at offset: Int, on screen: Screen = Screen(), time: Int = 0) -> [UInt8] {
        let rowLength = width * 4
        var frame = [UInt8]()
        frame.reserveCapacity(screen.height * rowLength)
        let end = min(offset + screen.height, height)
        frame += pixels[(offset * rowLength)..<(end * rowLength)]
        frame += [UInt8](repeating: 255, count: screen.height * rowLength - frame.count)

        if let video = screen.video {
            var noise = Random(seed: time + 77)
            let shades = (0..<400).map { _ in UInt8(noise.next(256)) }
            for row in video.rows where row >= offset && row < offset + screen.height {
                for column in video.columns {
                    let shade = shades[((row / 20) * 20 + column / 20) % 400]
                    for channel in 0..<3 { frame[((row - offset) * width + column) * 4 + channel] = shade }
                }
            }
        }
        if let sidebar = screen.sidebar {
            for row in 0..<screen.height {
                let start = row * sidebar.width * 4
                frame.replaceSubrange((row * rowLength)..<(row * rowLength + sidebar.width * 4), with: sidebar.pixels[start..<(start + sidebar.width * 4)])
            }
        }
        if let header = screen.header {
            frame.replaceSubrange(0..<header.pixels.count, with: header.pixels)
        }
        if let footer = screen.footer {
            frame.replaceSubrange((frame.count - footer.pixels.count)..<frame.count, with: footer.pixels)
        }
        return frame
    }

    func frame(at offset: Int, on screen: Screen = Screen(), time: Int = 0) -> ScrollFrame {
        let pixels = pixels(at: offset, on: screen, time: time)
        return pixels.withUnsafeBytes {
            ScrollFrame(bgra: $0.baseAddress!, bytesPerRow: width * 4, width: width, height: screen.height)!
        }
    }
}
