import CoreGraphics
import Foundation

/// Arc's image editor for a capture (Capture ▸ Edit, `EaselUI.ModalImageEditor`; Arc 1.174 measured live on
/// 26 Nov 2026 at 2x, #851): the page goes dark under a black veil, the capture shows in a card in the middle, a
/// point per pixel, with Easel's seven tools (no Duplicate) at its bottom left. What is drawn on it goes into the
/// capture when a click lands on the dark page around the card; Escape leaves the editor open.
public enum CaptureEditorLayout {
    /// 255 → 57 under it.
    public static let veil: CGFloat = 0.776
    public static let cornerRadius: CGFloat = 10.5
    /// The toolbar's distance from the card's left and bottom edges.
    public static let toolbarInset: CGFloat = 12
    /// Room kept round a capture too big for the page (not measured: Arc's capture was smaller than the page).
    public static let margin: CGFloat = 40
    /// Easel's toolbar with its seven tools and no Duplicate: 272 pt, as measured.
    public static var toolbarWidth: CGFloat { EaselToolbarLayout.toolsWidth }

    /// The card, in the page's coordinates (top left origin): the capture at a point per pixel, shrunk to fit inside
    /// `margin` if it is bigger than the page, never smaller than the toolbar needs, centred.
    public static func card(pixels: CGSize, in page: CGSize) -> CGRect {
        guard pixels.width > 0, pixels.height > 0 else { return .zero }
        let room = CGSize(width: max(1, page.width - 2 * margin), height: max(1, page.height - 2 * margin))
        let fit = min(1, room.width / pixels.width, room.height / pixels.height)
        let minW = toolbarWidth + 2 * toolbarInset, minH = EaselToolbarLayout.height + 2 * toolbarInset
        let size = CGSize(width: max(minW, (pixels.width * fit).rounded()), height: max(minH, (pixels.height * fit).rounded()))
        return CGRect(x: (page.width - size.width) / 2, y: (page.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// The toolbar, in the card's coordinates (top left origin).
    public static func toolbar(in card: CGSize) -> CGRect {
        CGRect(x: toolbarInset, y: card.height - toolbarInset - EaselToolbarLayout.height,
               width: toolbarWidth, height: EaselToolbarLayout.height)
    }
}

/// How the editor comes and goes (#2154, giladgd's recording of Arc 1.178 at 1x, about 34 frames a second): the card
/// starts where the capture shows and springs to the middle of the page as the veil comes in on the same curve, and a
/// click beside it takes it back the same way, the menu under it again once it has landed. Arc's `firm` spring.
public enum CaptureEditorMotion {
    public static let response: Double = 0.25
    public static let damping: Double = 0.9
    /// When the card has landed: within a quarter of a percent of the way, about eight recorded frames.
    public static let duration: Double = 0.27

    public static var stiffness: Double { pow(2 * .pi / response, 2) }
    /// The spring's damping for a mass of 1.
    public static var friction: Double { 4 * .pi * damping / response }

    /// How far along it is `time` seconds in: 0 where it starts, 1 where it ends.
    public static func progress(at time: Double) -> Double {
        guard time > 0 else { return 0 }
        let omega = 2 * .pi / response, decay = damping * omega, ringing = omega * (1 - damping * damping).squareRoot()
        return 1 - exp(-decay * time) * (cos(ringing * time) + decay / ringing * sin(ringing * time))
    }

    /// What puts `card` over `capture`: the scale, and how far its anchor point moves (`anchor` in units of its size).
    public static func offset(of card: CGRect, over capture: CGRect, anchor: CGPoint) -> (dx: CGFloat, dy: CGFloat, scaleX: CGFloat, scaleY: CGFloat) {
        guard card.width > 0, card.height > 0 else { return (0, 0, 1, 1) }
        return (capture.minX + anchor.x * capture.width - card.minX - anchor.x * card.width,
                capture.minY + anchor.y * capture.height - card.minY - anchor.y * card.height,
                capture.width / card.width, capture.height / card.height)
    }
}
