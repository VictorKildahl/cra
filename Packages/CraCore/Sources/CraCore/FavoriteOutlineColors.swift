import CoreGraphics
import Foundation

extension FavoriteSelectionTint {
    /// The outline's stops for a tile. A logo with no colour of its own (X, GitHub, a missing
    /// icon) gets one ink colour that stands out on the tile, as its glyph does, not a hue.
    public static func colors(iconColors: [String]?, dark: Bool) -> [String] {
        let tints = (iconColors ?? []).filter { HexColor.components($0) != nil }
            .map(SpaceColorWheel.hsb)
            .filter { $0.saturation >= 0.12 && $0.brightness >= 0.15 }
        guard !tints.isEmpty else {
            let ink = dark ? "#F2F2F2" : "#1C1C1C"
            return [ink, ink]
        }
        let colors = tints.map { tint in
            let brightness = dark ? max(0.82, tint.brightness) : min(0.76, max(0.58, tint.brightness))
            return SpaceColorWheel.hex(hue: tint.hue, saturation: max(0.45, tint.saturation), brightness: brightness)
        }
        return colors.count > 1 && colors.first == colors.last ? colors : colors + [colors[0]]
    }
}

/// The open favorite's 2 pt rim, Arc 1.175 (GitHub #1048, measured 1 Dec 2026): the icon's main colour
/// at half strength over the tile's fill (Spotify's #1ED760 shows as #90EAA6 on a #F3F3F3 tile). An
/// icon without colour of its own keeps the neutral rim: black at 17 % on light tiles, white at 14 % on dark.
public struct FavoriteRim: Equatable, Sendable {
    public var colors: [String]
    public var opacity: Double

    public init(colors: [String], opacity: Double) {
        self.colors = colors
        self.opacity = opacity
    }

    public static func arc(mainColor: String?, dark: Bool) -> FavoriteRim {
        guard let mainColor, HexColor.components(mainColor) != nil else {
            let ink = dark ? "#FFFFFF" : "#000000"
            return FavoriteRim(colors: [ink, ink], opacity: dark ? 0.14 : 0.17)
        }
        return FavoriteRim(colors: [mainColor, mainColor], opacity: 0.5)
    }
}

/// The open favorite's fill, under its rim. On a light space Arc 1.175 fills it with plain white at 38 % (GitHub #1048).
/// On a dark one it is far lighter than the tiles at rest and leans toward the icon's main colour (#1396, the reporter's
/// capture of an active Arc window, 9 Dec 2026): GitHub's colourless glyph #909090, YouTube #9A8283, Gmail #948286 over
/// a sidebar of about #1C1C1C. Cra filled it with white at 13 %.
public struct FavoriteFill: Equatable, Sendable {
    public var color: String
    public var alpha: Double

    public init(color: String, alpha: Double) {
        self.color = color
        self.alpha = alpha
    }

    public static func arc(mainColor: String?, dark: Bool) -> FavoriteFill {
        guard dark else { return FavoriteFill(color: "#FFFFFF", alpha: 0.38) }
        guard let mainColor, let c = HexColor.components(mainColor) else { return FavoriteFill(color: "#FFFFFF", alpha: 0.51) }
        // White taken 18 % of the way to the icon's colour, at 56 %.
        func toward(_ v: Double) -> Int { Int(((1 - 0.18 * (1 - v)) * 255).rounded()) }
        return FavoriteFill(color: String(format: "#%02X%02X%02X", toward(c.r), toward(c.g), toward(c.b)), alpha: 0.56)
    }
}

/// The open favorite's soft shadow, as Arc draws it under the rim (GitHub #1237, measured 5 Dec 2026 from a 2x capture of
/// Arc in a light space): black, ~5 % darker 1 px under the tile, ~3.5 % beside it and ~2 % above, fading out within
/// ~3.5 pt. On screen, Core Animation draws that from a 2 pt radius at 10 % opacity, 1 pt down (fitted against a grid
/// of layers captured at 2x). Tiles that aren't open cast none.
public struct FavoriteTileShadow: Equatable, Sendable {
    /// Of black.
    public var opacity: Double
    /// Core Animation's shadowRadius, in points.
    public var radius: Double
    /// How far below the tile it falls, in points.
    public var offsetDown: Double

    public init(opacity: Double, radius: Double, offsetDown: Double) {
        self.opacity = opacity
        self.radius = radius
        self.offsetDown = offsetDown
    }

    public static func arc(selected: Bool) -> FavoriteTileShadow? {
        selected ? FavoriteTileShadow(opacity: 0.1, radius: 2, offsetDown: 1) : nil
    }

    /// Where the shadow may show: around the tile, never under it. The open tile's fill is translucent, so a shadow
    /// cast under the whole tile shows through and greys it (#1237: #F9F9F9 drew as #EDEDED on a light space). Even-odd:
    /// a rectangle `reach` past the tile with the tile's rounded shape cut out of it.
    public static func area(tile: CGRect, corner: CGFloat, reach: CGFloat = 12) -> CGPath {
        let outline = CGPath(roundedRect: tile, cornerWidth: corner, cornerHeight: corner, transform: nil)
        return area(tile: tile, outline: outline, reach: reach)
    }

    public static func area(tile: CGRect, outline: CGPath, reach: CGFloat = 12) -> CGPath {
        let path = CGMutablePath()
        path.addRect(tile.insetBy(dx: -reach, dy: -reach))
        path.addPath(outline)
        return path
    }
}
