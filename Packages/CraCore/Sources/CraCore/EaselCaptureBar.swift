import Foundation

/// The bar Arc shows over a capture under the pointer (EaselWebCardView's hover bar, Arc's own
/// "Paint the Internet" recording, measured 4 Dec 2026): 6 pt in from the card's bottom, 36 pt tall,
/// the site's icon and title on the left and, on the right, a 23 pt button that flips the card
/// between its screenshot and the live website (▶ on the screenshot, ⏸ on the live page), then
/// the ↗ that opens the page, 4 pt apart. A capture that can't go live has only the ↗ (#1168).
extension Easel {
    public enum CaptureBarButton: String, Sendable {
        /// ▶: show the live website.
        case showLive
        /// ⏸: back to the screenshot.
        case showScreenshot
        /// ↗: open the page.
        case open
    }

    public static let captureBarHeight: Double = 36
    public static let captureBarInset: Double = 6
    public static let captureButtonSize: Double = 23
    public static let captureButtonGap: Double = 4

    /// Whether a card this size has room for the bar.
    public static func showsCaptureBar(card r: Rect) -> Bool { r.width > 80 && r.height > 48 }

    public static func captureBarRect(card r: Rect) -> Rect {
        Rect(x: r.x + captureBarInset, y: r.y + r.height - captureBarInset - captureBarHeight,
             width: r.width - 2 * captureBarInset, height: captureBarHeight)
    }

    /// The bar's buttons, left to right.
    public static func captureBarButtons(_ c: Capture) -> [CaptureBarButton] {
        guard c.canGoLive else { return [.open] }
        return [c.live == true ? .showScreenshot : .showLive, .open]
    }

    /// Where each button sits on a card at `r` (y grows down, as on the canvas), left to right.
    public static func captureBarButtonRects(_ c: Capture, card r: Rect) -> [(CaptureBarButton, Rect)] {
        let bar = captureBarRect(card: r)
        var right = bar.x + bar.width - captureBarInset
        let y = bar.y + (bar.height - captureButtonSize) / 2
        var placed: [(CaptureBarButton, Rect)] = []
        for button in captureBarButtons(c).reversed() {
            placed.insert((button, Rect(x: right - captureButtonSize, y: y, width: captureButtonSize, height: captureButtonSize)), at: 0)
            right -= captureButtonSize + captureButtonGap
        }
        return placed
    }

    /// The button under `p` on a card at `r` showing its bar, if any.
    public static func captureBarButton(at p: Point, _ c: Capture, card r: Rect) -> CaptureBarButton? {
        guard showsCaptureBar(card: r) else { return nil }
        return captureBarButtonRects(c, card: r).first { $0.1.contains(p) }?.0
    }
}
