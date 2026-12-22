import CoreGraphics
import Foundation

/// Arc's Capture in Portrait Mode (GitHub #1295), measured on Arc 1.176.1 on 7 Dec 2026 (an offline Arc on a fake
/// home, its popover and the images it put on the clipboard read at 2x). "Portrait" as in a camera's Portrait mode,
/// not a phone's width: the visible page, as laid out in its window, framed in frosted glass on a background,
/// with "Captured with Arc" under it. File ▸ Capture in Portrait Mode and the developer bar's Capture Window
/// open a popover (Arc's WindowScreenshotPopoverContent) with a preview, a watermark switch, the site's colour,
/// a colour slider and the desktop wallpaper; its Capture in Portrait Mode button copies the image.
public enum PortraitCapture {
    /// Whether the pointer coming over the developer bar's button opens the preview: only when a hand moved it there. The
    /// bar also appears under a pointer that lies still (Developer Mode turned on, a window brought up), and AppKit says
    /// "entered" then too. `secondsSinceMove` is the time since the pointer last moved.
    public static func opensOnHover(secondsSinceMove: Double) -> Bool { secondsSinceMove < 0.5 }

    /// What the page sits on (Arc's `portraitCaptureBackground`, remembered).
    public enum Background: Int, Sendable, CaseIterable {
        /// The site's colour as a gradient (Use Website Color).
        case website = 0
        /// A colour picked on the slider, as the same gradient.
        case color = 1
        /// The Mac's desktop picture (Use Desktop Wallpaper).
        case wallpaper = 2
    }

    /// The popover's choices, remembered between captures as Arc does (its defaults `portraitCaptureBackground`,
    /// `portraitCaptureColorPercentage`, `portraitCaptureHidesWatermark`).
    public struct Choices: Equatable, Sendable {
        public var background: Background
        /// Where the slider's knob sits, 0…1.
        public var colorPosition: Double
        public var hidesWatermark: Bool

        public init(background: Background = .website, colorPosition: Double = 0.5, hidesWatermark: Bool = false) {
            self.background = background
            self.colorPosition = min(max(colorPosition, 0), 1)
            self.hidesWatermark = hidesWatermark
        }

        public static let backgroundKey = "portraitCaptureBackground"
        public static let colorPositionKey = "portraitCaptureColorPercentage"
        public static let hidesWatermarkKey = "portraitCaptureHidesWatermark"

        /// Read from stored values (UserDefaults): anything missing or unknown keeps its default.
        public init(stored: [String: Any]) {
            self.init(background: (stored[Self.backgroundKey] as? Int).flatMap(Background.init(rawValue:)) ?? .website,
                      colorPosition: (stored[Self.colorPositionKey] as? Double) ?? 0.5,
                      hidesWatermark: (stored[Self.hidesWatermarkKey] as? Bool) ?? false)
        }

        public var stored: [String: Any] {
            [Self.backgroundKey: background.rawValue, Self.colorPositionKey: colorPosition, Self.hidesWatermarkKey: hidesWatermark]
        }
    }

    public struct RGB: Equatable, Sendable {
        public var r: Double, g: Double, b: Double
        public init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }
        /// From 0–255 values.
        public init(bytes r: Int, _ g: Int, _ b: Int) { self.init(Double(r) / 255, Double(g) / 255, Double(b) / 255) }
        public var bytes: [Int] { [r, g, b].map { Int(($0 * 255).rounded()) } }
    }

    // MARK: The image

    /// Where everything goes in the copied image, in pixels with the origin at the top left.
    public struct Layout: Equatable, Sendable {
        public var canvas: CGSize
        /// The page, as captured, scaled to fit.
        public var page: CGRect
        /// The glass ring around the page (its outer edge).
        public var frame: CGRect
        /// "Captured with …", centred in the bottom margin; nil when it's switched off.
        public var watermark: CGRect?
    }

    // Measured on Arc's images (5088 px wide whatever the window; a 2520 × 1323 pt page and a 1387 × 917 pt one):
    // the page is scaled to 4320 px wide with 384 px of background on every side, so the height follows the page.
    // The ring is 17 px of white at 50 % with a 2 px rim at 88 %, 18 px round outside; the page's corners are
    // 10 px round. The watermark is 60 px tall, white at 80 %, centred in the bottom margin. No shadow.
    public static let canvasWidth: CGFloat = 5088
    public static let pageWidth: CGFloat = 4320
    public static let margin: CGFloat = 384
    public static let frameWidth: CGFloat = 17
    public static let rimWidth: CGFloat = 2
    public static let frameRadius: CGFloat = 18
    public static let pageRadius: CGFloat = 10
    public static let watermarkHeight: CGFloat = 60
    public static let frameAlpha: CGFloat = 0.5
    public static let rimAlpha: CGFloat = 0.88
    public static let watermarkAlpha: CGFloat = 0.8

    /// The layout for a page of this size (points or pixels: only its shape counts), with a watermark of this
    /// shape (width over height) or none.
    public static func layout(page: CGSize, watermarkAspect: CGFloat?) -> Layout {
        let w = max(page.width, 1), h = max(page.height, 1)
        let pageHeight = (pageWidth * h / w).rounded()
        let canvas = CGSize(width: canvasWidth, height: pageHeight + 2 * margin)
        let pageRect = CGRect(x: margin, y: margin, width: pageWidth, height: pageHeight)
        let mark = watermarkAspect.map { aspect -> CGRect in
            let size = CGSize(width: (watermarkHeight * aspect).rounded(), height: watermarkHeight)
            return CGRect(x: ((canvas.width - size.width) / 2).rounded(), y: (pageRect.maxY + (margin - size.height) / 2).rounded(),
                          width: size.width, height: size.height)
        }
        return Layout(canvas: canvas, page: pageRect, frame: pageRect.insetBy(dx: -frameWidth, dy: -frameWidth), watermark: mark)
    }

    // MARK: The preview

    /// The popover (points, origin top left of its 260 × 220 content, read from Arc's accessibility frames and a
    /// 2x capture): the button, the preview under it, the watermark switch in the preview's corner, then the
    /// website dot, the slider and the wallpaper dot on one line.
    public enum Popover {
        public static let size = CGSize(width: 260, height: 220)
        public static let button = CGRect(x: 10, y: 10, width: 240, height: 32)
        public static let preview = CGRect(x: 10, y: 50, width: 240, height: 128)
        public static let previewRadius: CGFloat = 10
        public static let watermarkSwitch = CGRect(x: 14, y: 142, width: 32, height: 32)
        /// The three choices' centre line, and the dots' and ring's sizes.
        public static let choiceMidY: CGFloat = 198
        public static let websiteDotX: CGFloat = 22.5
        public static let wallpaperDotX: CGFloat = 238
        public static let dot: CGFloat = 17
        public static let wallpaperDot: CGFloat = 16
        /// A chosen dot sits in a white ring this wide.
        public static let ring: CGFloat = 24
        public static let slider = CGRect(x: 42, y: 192, width: 176, height: 12)
        public static let knob: CGFloat = 10
        /// The page in the preview: 140 pt wide (less when that would make it taller than this), centred.
        public static let previewPage = CGSize(width: 140, height: 96)
        public static let previewFrame: CGFloat = 2

        /// The page's place in the preview, for a page of this shape.
        public static func pageRect(for page: CGSize) -> CGRect {
            let w = max(page.width, 1), h = max(page.height, 1)
            let scale = min(previewPage.width / w, previewPage.height / h)
            // Rounded down, as Arc's frames read (140 × 73.5 → 73).
            let size = CGSize(width: (w * scale).rounded(.down), height: (h * scale).rounded(.down))
            return CGRect(x: preview.midX - size.width / 2, y: preview.midY - size.height / 2, width: size.width, height: size.height)
        }

        /// The slider position under a click at x (points in the content), the knob kept on the track.
        public static func sliderPosition(atX x: CGFloat) -> Double {
            let start = slider.minX + knob / 2, end = slider.maxX - knob / 2
            return Double(min(max((x - start) / (end - start), 0), 1))
        }

        /// The knob's centre for a slider position.
        public static func knobCenterX(for position: Double) -> CGFloat {
            let start = slider.minX + knob / 2, end = slider.maxX - knob / 2
            return start + CGFloat(min(max(position, 0), 1)) * (end - start)
        }
    }

    // MARK: Colours

    /// The slider's track, left to right, sampled every 5 % on Arc's 2x capture (sRGB; the 10 % sample under the
    /// knob is between its neighbours).
    public static let sliderStops: [RGB] = [
        RGB(bytes: 255, 217, 216), RGB(bytes: 255, 192, 210), RGB(bytes: 255, 160, 203), RGB(bytes: 254, 127, 195),
        RGB(bytes: 238, 112, 191), RGB(bytes: 222, 101, 180), RGB(bytes: 249, 96, 154), RGB(bytes: 255, 78, 111),
        RGB(bytes: 255, 76, 79), RGB(bytes: 255, 94, 55), RGB(bytes: 255, 118, 23), RGB(bytes: 255, 159, 3),
        RGB(bytes: 255, 198, 1), RGB(bytes: 241, 228, 29), RGB(bytes: 164, 250, 80), RGB(bytes: 36, 254, 118),
        RGB(bytes: 0, 246, 181), RGB(bytes: 13, 217, 233), RGB(bytes: 64, 181, 241), RGB(bytes: 91, 142, 208),
        RGB(bytes: 98, 116, 181),
    ]

    /// The slider's colour at a position, 0…1.
    public static func sliderColor(at position: Double) -> RGB {
        let p = min(max(position, 0), 1) * Double(sliderStops.count - 1)
        let i = min(Int(p), sliderStops.count - 2), t = p - Double(i)
        let a = sliderStops[i], b = sliderStops[i + 1]
        return RGB(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

    /// The two ends of the background gradient a colour makes (Use Website Color on a #1F6FEB page measured
    /// 22/223/254 at the top left, 29/115/254 at the top right, a little bluer at the bottom): the colour at full
    /// brightness on the trailing end, and 30° of hue back toward cyan on the leading end, a little more saturated.
    /// A colour without hue (grey, black, white) stays as it is.
    public static func gradient(for color: RGB) -> (leading: RGB, trailing: RGB) {
        let (h, s, v) = hsb(color)
        // A grey or black site has no hue to turn: it keeps its own colour.
        guard s >= 0.04 else { return (color, color) }
        let sat = min(1, s + 0.03)
        return (rgb(h: h - 29.5 / 360, s: sat, b: 1), rgb(h: h + 2.5 / 360, s: sat, b: 1))
    }

    /// The gradient's axis runs 12° below the horizontal (the measured hue moves 29.5° across and 3.5° down).
    public static let gradientAngle: Double = 12

    static func hsb(_ c: RGB) -> (Double, Double, Double) {
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == c.r { h = ((c.g - c.b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == c.g { h = (c.b - c.r) / d + 2 }
            else { h = (c.r - c.g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    static func rgb(h: Double, s: Double, b: Double) -> RGB {
        var h = h.truncatingRemainder(dividingBy: 1)
        if h < 0 { h += 1 }
        let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6))
        let p = b * (1 - s), q = b * (1 - f * s), t = b * (1 - (1 - f) * s)
        switch i {
        case 0: return RGB(b, t, p)
        case 1: return RGB(q, b, p)
        case 2: return RGB(p, b, t)
        case 3: return RGB(p, q, b)
        case 4: return RGB(t, p, b)
        default: return RGB(b, p, q)
        }
    }

    /// The site's colour from a CSS colour (its theme-color, else the toolbar's): #rgb, #rrggbb or rgb()/rgba().
    public static func parseColor(_ css: String?) -> RGB? {
        guard var s = css?.trimmingCharacters(in: .whitespaces).lowercased(), !s.isEmpty else { return nil }
        if s.hasPrefix("#") {
            s.removeFirst()
            if s.count == 3 || s.count == 4 { s = String(s.prefix(3)).map { "\($0)\($0)" }.joined() }
            guard s.count >= 6, let v = Int(s.prefix(6), radix: 16) else { return nil }
            return RGB(bytes: (v >> 16) & 255, (v >> 8) & 255, v & 255)
        }
        if s.hasPrefix("rgb"), let open = s.firstIndex(of: "("), let close = s.firstIndex(of: ")") {
            let parts = s[s.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 3 else { return nil }
            return RGB(bytes: Int(parts[0]), Int(parts[1]), Int(parts[2]))
        }
        return nil
    }
}
