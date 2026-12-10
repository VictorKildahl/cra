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

/// Arc closes the editor back toward its opening point while fading, not in a cut.
/// The Space-swipe and Library recordings put the visible part at about 150–175 ms;
/// the last faint frames are kept in this 217 ms profile, with no rebound.
public enum ThemeEditorDismissal {
    public static let duration: TimeInterval = 13.0 / 60
    public static let scales: [CGFloat] = [1, 0.97, 0.90, 0.88, 0.78, 0.66, 0.54, 0.35, 0.26, 0.18, 0.12, 0.07, 0.03, 0.001]
    public static let opacities: [Float] = [1, 0.99, 0.96, 0.91, 0.83, 0.72, 0.56, 0.40, 0.27, 0.16, 0.09, 0.045, 0.012, 0]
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
