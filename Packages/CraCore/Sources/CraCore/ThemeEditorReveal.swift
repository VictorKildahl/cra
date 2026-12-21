import CoreGraphics
import Foundation

/// How Arc's theme editor (Edit Theme Color…) comes in: it grows and fades in together from where it was opened,
/// on one slightly bouncy spring (#942).
///
/// Measured on the reporter's recording of Arc on #942 (a 400 × 602 pt crop, ~43 frames a second, read frame by
/// frame, 30 Nov 2026), the editor opened from the space's menu over a hidden sidebar: the card's height went
/// 25 %, 46 %, 60 %, 73 %, 88 %, 95 %, 97 %, 101 % of its own over the first eight frames, peaked at 101.6 % about
/// 0.22 s in and rested by 0.45 s; a spring from nothing with a response of 0.34 s and a damping fraction of 0.78
/// fits every frame within 1 % (one from a fifth of its size, the next best, fits the size as well but not the
/// fade). Its opacity followed the size on the same frames (0.29, 0.44, 0.61, 0.74, 0.85, 0.91, 0.96, 1: the
/// darkening it puts over the page, read beside the point it grew from). The point that stayed put was the
/// editor's leading edge, at the height of the menu row that was clicked (from the frames' boxes: 1.5 pt from the
/// panel's leading edge, 328 pt down where the pointer clicked at 332–340).
public enum ThemeEditorReveal {
    /// The spring's response (SwiftUI's, a CASpringAnimation's perceptual duration) and damping fraction.
    public static let response: TimeInterval = 0.34
    public static let dampingFraction: Double = 0.78
    /// Where it starts: no size and no opacity.
    public static let startScale: CGFloat = 0
    public static let startOpacity: CGFloat = 0

    /// The spring as Core Animation takes it (mass 1).
    public static var stiffness: Double { pow(2 * .pi / response, 2) }
    public static var damping: Double { 4 * .pi * dampingFraction / response }

    /// How far along the spring is `t` seconds in: 0 at the start, 1 at rest, a little past 1 on the way.
    public static func progress(at t: TimeInterval) -> CGFloat {
        guard t > 0 else { return 0 }
        let w = 2 * .pi / response, z = dampingFraction
        let wd = w * (1 - z * z).squareRoot()
        return CGFloat(1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t)))
    }

    public static func scale(at t: TimeInterval) -> CGFloat { startScale + (1 - startScale) * progress(at: t) }
    public static func opacity(at t: TimeInterval) -> CGFloat { min(1, startOpacity + (1 - startOpacity) * progress(at: t)) }

    /// The point it grows from, in its panel (y down): the panel's leading edge, at the height of the click that
    /// opened it, kept within the card (`cardTop` and `cardBottom` from the panel's top); without a click (a key,
    /// a command) the card's middle.
    public static func anchor(click: CGPoint?, cardTop: CGFloat, cardBottom: CGFloat) -> CGPoint {
        guard let click else { return CGPoint(x: 0, y: (cardTop + cardBottom) / 2) }
        return CGPoint(x: 0, y: min(cardBottom, max(cardTop, click.y)))
    }
}

/// Close in the direction of the opening point, but become transparent while
/// still card-shaped. Collapsing all the way to zero made the last frames a stripe.
public enum ThemeEditorDismissal {
    public static let duration: TimeInterval = 0.20
    public static let endScale: CGFloat = 0.56

    public static func sample(at time: TimeInterval, duration: TimeInterval = duration) -> (scale: CGFloat, opacity: CGFloat) {
        let t = CGFloat(min(1, max(0, time / duration)))
        let eased = t * t * (3 - 2 * t)
        return (1 - (1 - endScale) * eased, (1 - eased) * (1 - 0.32 * eased))
    }
}

/// Where Arc's theme editor (Edit Theme Color…) stands in its window: at the height of the click that opened it (#1196).
///
/// The reporter's three screenshots of Arc on #1196 (6 Dec 2026, a 1205 pt tall window, the sidebar's menu opened
/// near its top, halfway down and near its bottom): the card stood at the window's top, with its middle 8 pt from
/// the window's (602 pt down, card 350 to 853), and at the window's bottom. So its middle follows the click, and it
/// stays inside the window. Cra always put it at the top. The reporter's recording on #942 agrees: the card grew
/// from the clicked row's height. Opened from a key or a command, there is no click, so it stays at the top.
public enum ThemeEditorPlacement {
    /// The card's top in points below the window's top: its middle at `click` (points below the window's top),
    /// kept `margin` inside the window's top and bottom; without a click, or in a window too short for the card,
    /// `margin` below the top.
    public static func cardTop(click: CGFloat?, cardHeight: CGFloat, windowHeight: CGFloat, margin: CGFloat) -> CGFloat {
        let lowest = max(margin, windowHeight - margin - cardHeight)
        guard let click else { return margin }
        return min(lowest, max(margin, click - cardHeight / 2))
    }

    /// The Spaces brush centres the panel on the click in screen coordinates. Arc leaves 30 pt
    /// above the panel. Give up that gap if needed to fit the panel between the menu bar and Dock.
    public static func panelBottom(clickY: CGFloat, panelHeight: CGFloat, screenTop: CGFloat, visible: CGRect) -> CGFloat {
        let top = min(visible.maxY, screenTop - 30)
        let highest = max(visible.minY, top - panelHeight)
        // In Arc the click sits 266 pt down the 534 pt panel, one point above its centre.
        let centred = clickY - panelHeight / 2 - 1
        return min(highest, max(visible.minY, centred))
    }

    /// Where the editor's panel stands beside a Spaces page card (`cardMinX`…`cardMaxX` on screen): its left edge flush
    /// with the card's right edge, as Arc's, even past the window's edge (offline Arc 1.163, 1 Nov 2026). The card it
    /// holds is `side` in from each of the panel's edges, room for its shadow, which may go past the screen.
    /// A card near the screen's right edge put the editor past it, out of reach (#1984): then the panel's right edge
    /// is flush with the card's left edge, so the card it colours stays in sight; with no room there either it is kept
    /// on the screen, its left edge first.
    public static func besideCard(cardMinX: CGFloat, cardMaxX: CGFloat, panelWidth: CGFloat, side: CGFloat,
                                  screenMinX: CGFloat, screenMaxX: CGFloat) -> CGFloat {
        if cardMaxX + panelWidth - side <= screenMaxX { return cardMaxX }
        if cardMinX - panelWidth + side >= screenMinX { return cardMinX - panelWidth }
        return max(screenMinX - side, min(cardMaxX, screenMaxX + side - panelWidth))
    }
}

/// The theme editor's card over the window: blurred, the page behind it showing through, as Arc's (#942).
///
/// Arc's card on the reporter's screenshot and recording (#942) shows the page behind it blurred: averaged over
/// patches of the pad, the card's brightness rises 0.3 for each step of the page's under it (38 + 0.3 × the page
/// beneath, over GitHub's dark page). Cra lays its card (the space's theme, darkened or lightened as before) over the
/// macOS HUD material, which passes 0.52 of what is behind it (27 + 0.52 × backdrop, measured for FolderPreview), at
/// the opacity that leaves Arc's 0.3.
public enum ThemeEditorCard {
    /// How much of the blurred page shows through the card (Arc).
    public static let showThrough: Double = 0.3
    /// The HUD material over a backdrop `b` (0…255): what it passes of it, and its own.
    public static let materialGain: Double = 0.52
    public static let materialBase: Double = 27

    /// The opacity of the theme over the material: 0.42.
    public static var tint: Double { 1 - showThrough / materialGain }

    /// The card's brightness (0…255) for a theme layer `t` over a backdrop `b`.
    public static func shade(theme t: Double, backdrop b: Double) -> Double {
        tint * t + (1 - tint) * (materialBase + materialGain * b)
    }
}
