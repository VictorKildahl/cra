import Foundation

/// What a tab shows between the page it leaves and the next one, from the moment the next page takes the screen until
/// it first draws (GitHub #2070: a link from a white site to a dark one showed a white frame first).
///
/// Arc 1.178.2, measured 19 Dec 2026 on the same links (a light page to Netflix, Spotify and Twitch): the page left
/// stays on screen until the next one draws, and where it does go first, the page area shows that page's own
/// background colour, never white. Chromium keeps the page left on screen for at most half a second after the next
/// one commits (paint holding, and only after a click on it or for the same site), or until the next page's first paint
/// of its empty background; Cra's own toolbar-colour capture at the load's end ended it sooner. Then the next page's
/// empty document drew Chromium's white, or the view showed Arc's canvas (white while websites are light). Cra's engine
/// now holds the page left until the next page's first contentful paint (cra-paint-holding.patch), Cra's captures wait
/// for that paint, and any gap shows the colour decided here.
public enum PageHandover {
    /// The colour of the page a navigation would leave, after the page reported `report` (Chromium's background
    /// colour of the page, "#RRGGBB"): what the gap shows, or nil for Arc's canvas (black while websites are dark,
    /// white while they are light). "" is the report a navigation's start sends (the next page has no colour yet):
    /// the page being left keeps its colour, so the gap is that page's. A page that draws see-through ("clear", an
    /// Easel) or a colour Cra can't read leaves no colour, and the canvas shows as before.
    public static func colour(after report: String, leaving current: String?) -> String? {
        if report.isEmpty { return current }
        return normalized(report)
    }

    /// How long the engine keeps the page left on screen for a next page that hasn't drawn its content
    /// (cra-paint-holding.patch: Chromium's browser-side limit, blink::kNewContentRenderingDelay).
    public static let holdLimit: TimeInterval = 4
    /// How often Cra asks a page again whether it has drawn its content.
    public static let paintCheckInterval: TimeInterval = 0.25

    /// Whether Cra's own capture of a page (its toolbar colour, its thumbnail) may run now. A capture makes Chromium
    /// draw the page's next frame at once: taken when a new page had loaded but not yet drawn its content (a web app
    /// that draws late), it ended the hold on the page left and put the new page's empty document on screen, white,
    /// until the site drew (#2070). So it waits for the page's first contentful paint (`painted`), or until the engine
    /// stops holding anyway (`waited` seconds since the capture was due). `painted` nil: the page couldn't say (no
    /// answer, a page of Safari's engine), and the capture runs as before.
    public static func capturesNow(painted: Bool?, waited: TimeInterval) -> Bool {
        painted != false || waited >= holdLimit
    }

    /// "#RRGGBB" in capitals, or nil when `hex` isn't a colour of six hex digits.
    static func normalized(_ hex: String) -> String? {
        guard hex.count == 7, hex.first == "#" else { return nil }
        let digits = hex.dropFirst()
        guard digits.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + digits.uppercased()
    }
}
