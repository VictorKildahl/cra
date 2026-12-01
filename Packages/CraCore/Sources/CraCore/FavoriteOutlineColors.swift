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
