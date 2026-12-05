import CoreGraphics
import Foundation

/// The colour the bar and the status bar's ink take where no status band shows.
///
/// Over a page, the bar reads light or dark from the page's declared top colour (its theme-color,
/// else its own background: `MobileStatusBand.fill`), which the band paints behind the status bar,
/// so the band, the time and the bar agree. Where the top safe area is 0 there is no band: an
/// iPhone on its side, and both of the iPhone Duo's screens (#866). There the declared colour
/// shows nowhere, and a site that declares white but is dark to look at (a white theme-color, or
/// a white body under a dark box the size of the page) got a white bar and, on the Duo, a black
/// clock on a dark page. So there the bar takes the colour the page shows under it, and the time
/// the colour the page shows under the status icons.
public enum MobilePageColor {
    /// Whether the colours the page shows are read: only where no band shows.
    public static func readsShownColours(safeTop: CGFloat) -> Bool { safeTop <= 0 }

    /// The colour, as hex, that decides light or dark: `declared` where a band shows, else what
    /// the page `shown` there, falling back to `declared` when the page had nothing opaque there.
    /// `over`: what stands over the page in its own colours (Reader), which is what shows there
    /// while it is up: over a light article in a dark app, Reader is dark.
    public static func fill(safeTop: CGFloat, declared: String?, shown: String?, over: String? = nil) -> String? {
        readsShownColours(safeTop: safeTop) ? over ?? shown ?? declared : declared
    }

    /// How often, at most, the colours are read again while the page scrolls.
    public static let readInterval: TimeInterval = 0.25

    /// Where the bar's colour is read, as a fraction of the page's view across and down: `at`, a
    /// point in a view of `size` (the bar's middle, wherever the bar stands), else the middle of
    /// its bottom edge.
    public static func barReadPoint(at point: CGPoint?, in size: CGSize) -> (x: Double, y: Double) {
        guard let point, size.width > 0, size.height > 0 else { return (0.5, 1) }
        return (Double(min(1, max(0, point.x / size.width))), Double(min(1, max(0, point.y / size.height))))
    }

    /// Returns `[underBar, underStatus]`, each a CSS colour or null: the first background at least
    /// half opaque, from the element at the point up through its parents. The bar's is at
    /// `barX`, `barY` (`barReadPoint`), kept 2 px inside the viewport; the status icons' is at the
    /// top right, where the Duo's column stands. An image's own pixels can't be read, so a photo
    /// gives its container's colour.
    public static let readScript = """
        const pick = (x, y) => {
          for (let el = document.elementFromPoint(x, y); el; el = el.parentElement) {
            const c = getComputedStyle(el).backgroundColor;
            const m = /rgba?\\(([^)]+)\\)/.exec(c || '');
            if (!m) continue;
            const p = m[1].split(/[\\s,\\/]+/).filter(Boolean).map(Number);
            if (p.length < 4 || p[3] >= 0.5) return c;
          }
          return null;
        };
        const x = Math.min(innerWidth - 2, Math.max(2, barX * innerWidth));
        const y = Math.min(innerHeight - 2, Math.max(2, barY * innerHeight));
        return [pick(x, y), pick(innerWidth - 20, 40)];
        """

    /// A CSS `rgb()` or `rgba()` colour as `#RRGGBB`; nil for anything else or less than half
    /// opaque.
    public static func hex(css: String) -> String? {
        guard let open = css.firstIndex(of: "("), let close = css.lastIndex(of: ")"), open < close,
              css.hasPrefix("rgb") else { return nil }
        let parts = css[css.index(after: open)..<close]
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count == 3 || parts.count == 4 else { return nil }
        let rgb = parts.prefix(3).compactMap { Double($0) }
        guard rgb.count == 3 else { return nil }
        if parts.count == 4 {
            let alpha = parts[3].hasSuffix("%") ? Double(parts[3].dropLast()).map { $0 / 100 } : Double(parts[3])
            guard let alpha, alpha >= 0.5 else { return nil }
        }
        func byte(_ v: Double) -> Int { Int(max(0, min(255, v)).rounded()) }
        return String(format: "#%02X%02X%02X", byte(rgb[0]), byte(rgb[1]), byte(rgb[2]))
    }
}
