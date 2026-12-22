import Foundation

/// A tab's toolbar colour (Arc 1.171, measured for GitHub #84): the colour its page reported,
/// else the one the tab showed last (TabData.themeColor), so a slept or restored tab keeps its
/// bar while the page loads again. Nil means Arc's white bar: a page Arc has never shown gets
/// it, over a black canvas in dark mode too, until the page finishes loading.
///
/// "Reported" is the colour Cra read off the page (ToolbarSample), not its theme-color: Arc
/// ignores the meta tag (#629).
public enum ToolbarColor {
    /// "#RRGGBB", or nil for white. An empty, "none" or malformed value counts as unknown.
    /// `canvas`: the page canvas's colour (black while websites are dark), which stands in for Arc's white while nothing
    /// is known when it is dark: a deviation from Arc asked for in #1024, so a new tab on a dark Mac doesn't flash a
    /// white bar over the black canvas. A light canvas keeps Arc's white.
    public static func hex(reported: String?, remembered: String?, canvas: String? = nil) -> String? {
        let dark = canvas.flatMap { HexColor.components($0) != nil && !isLight(hex: $0) ? $0 : nil }
        return [reported, remembered, dark].lazy.compactMap { $0 }.first { HexColor.components($0) != nil }
    }

    /// Whether a bar of this colour (nil: white) is light: dark ink on it, and a dark hover.
    public static func isLight(hex: String?) -> Bool {
        (hex.flatMap(HexColor.luminance) ?? 1) > 0.6
    }

    /// A grey and its opacity.
    public struct Fill: Equatable, Sendable {
        public var white: Double
        public var alpha: Double
        public init(white: Double, alpha: Double) {
            self.white = white
            self.alpha = alpha
        }
    }

    /// The fill under the button the pointer is over (GitHub #694): white 10 % on a dark bar; on a
    /// light one, where white didn't show, black 5 %: Arc's toolbar ↻ hover on a white bar measured 242/255
    /// (live Arc 1.174, 23 Nov 2026).
    public static func hover(light: Bool) -> Fill {
        light ? Fill(white: 0, alpha: 0.05) : Fill(white: 1, alpha: 0.1)
    }

    /// The fill under the address the pointer is over: white 8 % on a dark bar, the buttons' black 5 % on a light one (#694).
    public static func addressHover(light: Bool) -> Fill {
        light ? hover(light: true) : Fill(white: 1, alpha: 0.08)
    }

    /// The 1 pt rule under a page's toolbar (#2250, Victor 21 Dec 2026): Arc draws it at 5 % black under a light bar,
    /// measured at 2× by Risengan; under a dark bar there is none. Nil: no rule.
    public static func cardRule(light: Bool) -> Fill? {
        light ? Fill(white: 0, alpha: 0.05) : nil
    }
}

/// The colour a tab's toolbar takes from its page (Arc 1.173.1, measured on local pages for #629):
/// the page's top-right corner, read once the load ends. Arc ignores theme-color (a light header
/// under a dark theme-color gives a light bar), takes neither the majority nor the average of the
/// top (70/30, 50/50 and 90/10 splits all give the right-hand colour; a black-to-white gradient
/// gives white), and doesn't read again on scroll or when the page repaints its header.
public enum ToolbarSample {
    /// The patch, in points from the top-right corner: a 24-point band fills it, a 2-point line
    /// over another colour only tints it (Arc: mostly the colour below, some of the line's).
    public static let width = 2.0, height = 12.0

    /// Until a page's first frame its view shows Arc's canvas (black while websites are dark, white while light;
    /// engine 159.0.8154.13-16), and the load-end capture can land before that frame: a white page under dark
    /// websites read black and kept a black bar until a reload. A reading of exactly the canvas is taken again
    /// while the page's own background (root/body, reported by the engine; nil or "" before it has one) says it
    /// isn't the canvas colour; a page whose background is that colour keeps the reading at once.
    ///
    /// `painted`: the capture held something besides the canvas (`onlyCanvas` false), so the page's first frame had come
    /// and its reading is the page's own at once (#1704: a white header over a #EAD3BE body on a light Mac waited a
    /// second of readings for its bar).
    public static func readsOnlyTheCanvas(reading: String, canvas: String, background: String?, painted: Bool = false) -> Bool {
        guard !painted, reading.caseInsensitiveCompare(canvas) == .orderedSame else { return false }
        guard let background, !background.isEmpty else { return true }
        return background.caseInsensitiveCompare(canvas) != .orderedSame
    }

    /// Whether a capture (8-bit sRGB pixels, a scaled-down copy of the whole viewport) holds nothing but `canvas`
    /// ("#RRGGBB"), as a page's view does before its first frame (#1704). Nothing captured, or no canvas known, isn't.
    public static func onlyCanvas(rgba: [UInt8], canvas: String) -> Bool {
        guard rgba.count >= 4, canvas.count == 7, canvas.first == "#", let v = UInt32(canvas.dropFirst(), radix: 16) else { return false }
        let r = UInt8(v >> 16 & 0xFF), g = UInt8(v >> 8 & 0xFF), b = UInt8(v & 0xFF)
        var i = 0
        while i + 3 < rgba.count {
            if rgba[i] != r || rgba[i + 1] != g || rgba[i + 2] != b { return false }
            i += 4
        }
        return true
    }

    /// Whether a reading that has just come back is still the page's (#1704): no other document has started since it
    /// began (`navigationStarts`, which a page's own address change through history.replaceState or pushState doesn't
    /// count) and nothing is loading. Wikipedia's redirect fix-up threw a reading away and started it over.
    public static func readingHolds(navigationStartsWhenRead: Int, navigationStartsNow: Int, loading: Bool) -> Bool {
        navigationStartsWhenRead == navigationStartsNow && !loading
    }

    /// How many more readings, and how far apart (seconds), before the canvas colour is taken as the page's: a page
    /// that is the canvas colour at its top over another background still gets its bar within a second.
    public static let canvasRetries = 4, canvasRetryDelay = 0.25

    /// A rectangle of a capture, in pixels from its top-left.
    public struct Patch: Equatable, Sendable {
        public var x, y, width, height: Int
        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    /// Where to read in a viewport capture `imageWidth`×`imageHeight` pixels at `scale` pixels per
    /// point. `scrollbarWidth` (points) is the classic scroll bar's, whose track is the capture's
    /// right edge with "Show scroll bars: Always"; nil when the capture is too small.
    public static func patch(imageWidth: Int, imageHeight: Int, scale: Double, scrollbarWidth: Double = 0) -> Patch? {
        guard scale > 0 else { return nil }
        let w = max(1, Int((width * scale).rounded())), h = max(1, Int((height * scale).rounded()))
        let right = imageWidth - Int((max(0, scrollbarWidth) * scale).rounded())
        guard right - w >= 0, imageHeight >= h else { return nil }
        return Patch(x: right - w, y: 0, width: w, height: h)
    }

    /// "#RRGGBB", the mean of `rgba` (8-bit sRGB pixels, alpha ignored); nil for no pixels.
    public static func hex(rgba: [UInt8]) -> String? {
        let n = rgba.count / 4
        guard n > 0 else { return nil }
        var sum = (0, 0, 0)
        for i in 0..<n {
            sum.0 += Int(rgba[i * 4]); sum.1 += Int(rgba[i * 4 + 1]); sum.2 += Int(rgba[i * 4 + 2])
        }
        func mean(_ s: Int) -> Int { (s + n / 2) / n }
        return String(format: "#%02X%02X%02X", mean(sum.0), mean(sum.1), mean(sum.2))
    }

    /// The bar's colour from a whole capture (`rgba` rows of `width` pixels); nil when there is
    /// nothing to read.
    public static func hex(rgba: [UInt8], width: Int, height: Int, scale: Double, scrollbarWidth: Double = 0) -> String? {
        guard rgba.count >= width * height * 4,
              let p = patch(imageWidth: width, imageHeight: height, scale: scale, scrollbarWidth: scrollbarWidth) else { return nil }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(p.width * p.height * 4)
        for y in p.y..<(p.y + p.height) {
            let row = (y * width + p.x) * 4
            pixels.append(contentsOf: rgba[row..<(row + p.width * 4)])
        }
        return hex(rgba: pixels)
    }
}
