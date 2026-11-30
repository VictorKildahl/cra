import Foundation

/// Ideas #366, not in Arc: the colour of the now-playing cards over the bottom of the tab list.
/// `.arc` is Arc's own (NowPlayingColors: near-white on a light space, 15 % of the theme's deep shade
/// over black on a dark one). `.theme` fills a card like a selected tab, the sidebar's own colour
/// under Arc's selected-row white, made opaque so the cards stacked behind it don't show through.
public enum NowPlayingTint: String, Codable, Sendable, CaseIterable {
    case arc
    case theme

    /// A selected tab's white over the sidebar: 13 % on a dark space, 74 % on a light one
    /// (SpacePalette.selectedFill).
    public static func selectedWhite(dark: Bool) -> Double { dark ? 0.13 : 0.74 }

    /// The `.theme` card's fill over the sidebar's colour where the cards sit (`ground`, opaque
    /// sRGB 0…1): that colour with a selected tab's white laid over it.
    public static func themeFill(ground: (r: Double, g: Double, b: Double), dark: Bool) -> (r: Double, g: Double, b: Double) {
        let w = selectedWhite(dark: dark)
        func over(_ c: Double) -> Double { min(1, max(0, c)) * (1 - w) + w }
        return (over(ground.r), over(ground.g), over(ground.b))
    }

    /// Under Settings ▸ Tabs ▸ "Translucent sidebar" (SidebarGlass) the sidebar shows what is behind the window,
    /// and an opaque card estimated over SidebarGlass.ground read as a grey slab on it (Ady on Discord, 30 Nov
    /// 2026). There a `.theme` card is glass as well: its own capture of what is behind the window, under the
    /// sidebar's own recipe at the cards' height (the backdrop's dim and lift, the space's bottom colour at the
    /// sidebar's opacity) and a selected tab's white, so it is the sidebar under a selected row wherever the
    /// window is. A capture only sees behind the window, never the tab rows or the cards stacked behind it, so the
    /// card needs no opaque fill to hide them. Nil keeps the opaque fill: Arc's colours, no translucent sidebar.
    public static func glassOverlay(tint: NowPlayingTint, sidebarGlass: Bool, colour c: (r: Double, g: Double, b: Double),
                                    colourAlpha: Double, dark: Bool, reduceTransparency: Bool)
        -> (r: Double, g: Double, b: Double, a: Double)? {
        guard tint == .theme, sidebarGlass else { return nil }
        let backdrop = SidebarGlass.backdrop(dark: dark, fullscreen: false, reduceTransparency: reduceTransparency, tintAvailable: false)
        let w = selectedWhite(dark: dark)
        return over([(0, 0, 0, backdrop.dim), (1, 1, 1, backdrop.liftBottom), (c.r, c.g, c.b, colourAlpha), (1, 1, 1, w)])
    }

    /// Solid layers laid one over the next (source over), as one colour and its opacity.
    static func over(_ layers: [(Double, Double, Double, Double)]) -> (r: Double, g: Double, b: Double, a: Double) {
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0   // premultiplied
        for (lr, lg, lb, la) in layers {
            let k = min(1, max(0, la))
            r = min(1, max(0, lr)) * k + r * (1 - k)
            g = min(1, max(0, lg)) * k + g * (1 - k)
            b = min(1, max(0, lb)) * k + b * (1 - k)
            a = k + a * (1 - k)
        }
        return a > 0 ? (r / a, g / a, b / a, a) : (0, 0, 0, 0)
    }
}
