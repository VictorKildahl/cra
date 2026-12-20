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
    /// and an opaque card (Arc's near-black or near-white, or the space's colour estimated over
    /// SidebarGlass.ground) read as a grey slab on it (Ady on Discord, 30 Nov 2026). There every card is glass,
    /// whichever tint is chosen, since Arc has no translucent sidebar for its colours to match: its own capture
    /// of what is behind the window, under the sidebar's own recipe at the cards' height (the backdrop's dim and
    /// lift, the space's bottom colour at the sidebar's opacity) and `glassWhite`, so it is the sidebar a shade
    /// lighter wherever the window is. A capture only sees behind the window, never the tab rows or the cards
    /// stacked behind it, so the card needs no opaque fill to hide them. Nil keeps the opaque fill: no
    /// translucent sidebar.
    /// `floatingLift`: the card is in the auto-hiding sidebar's panel, which draws the HUD material over the page
    /// with this white lift (SidebarGlass.floatingLift), not the docked backdrop (GitHub #1114). Its layers are then
    /// the lift, the space's colour and `glassWhite`, laid over that same material (`GlassGround.floatingMaterial`).
    public static func glassOverlay(sidebarGlass: Bool, active: Bool = true, colour c: (r: Double, g: Double, b: Double),
                                    colourAlpha: Double, dark: Bool, reduceTransparency: Bool,
                                    floatingLift: Double? = nil)
        -> (r: Double, g: Double, b: Double, a: Double)? {
        guard sidebarGlass else { return nil }
        if let floatingLift {
            return over([(1, 1, 1, floatingLift), (c.r, c.g, c.b, colourAlpha), (1, 1, 1, glassWhite(dark: dark))])
        }
        let backdrop = SidebarGlass.backdrop(dark: dark, active: active, fullscreen: false, reduceTransparency: reduceTransparency,
                                             tintAvailable: false)
        return over([(0, 0, 0, backdrop.dim), (1, 1, 1, backdrop.liftBottom), (c.r, c.g, c.b, colourAlpha), (1, 1, 1, glassWhite(dark: dark))])
    }

    /// What a glass card draws under `glassOverlay`, as the sidebar's own backdrop does (SidebarGlass.backdrop), so the
    /// two never part: its capture of what is behind the window; in full screen, where nothing is behind the window
    /// and the sidebar draws the desktop's tint, that tint (the card had kept its opaque fill there); with Reduce
    /// transparency nothing, the overlay then being opaque. The fill where the card isn't glass, or where the
    /// sidebar can't be either (no capture, or full screen without the tint).
    /// `floating`: the card is in the auto-hiding sidebar's panel, so it stands on that panel's own material wherever
    /// it is glass (GitHub #1114): the material sees the page under the panel, in full screen too, and goes opaque by
    /// itself with Reduce transparency, so it needs no capture.
    /// `active`: the window draws its active look; inactive, the docked sidebar's glass is flat, and so is the card (#2132).
    public static func glassGround(glass: Bool, active: Bool = true, fullScreen: Bool, reduceTransparency: Bool,
                                   captureAvailable: Bool, tintAvailable: Bool, floating: Bool = false) -> GlassGround {
        if glass, floating { return .floatingMaterial }
        guard glass, captureAvailable else { return .fill }
        switch SidebarGlass.backdrop(dark: true, active: active, fullscreen: fullScreen, reduceTransparency: reduceTransparency,
                                     tintAvailable: tintAvailable).source {
        case .none: return .flat
        case .desktopTint: return .desktopTint
        case .blur: return fullScreen ? .fill : .behindWindow
        }
    }

    public enum GlassGround: String, Sendable {
        /// The card's opaque fill, no glass.
        case fill
        /// A capture of what is behind the window.
        case behindWindow = "behind-window"
        /// The desktop's tint, as the full-screen sidebar's.
        case desktopTint = "desktop-tint"
        /// The overlay alone (Reduce transparency makes it opaque).
        case flat
        /// The auto-hiding sidebar's material, as its panel draws it (GitHub #1114).
        case floatingMaterial = "floating-material"
    }

    /// The white a glass card lays over the sidebar: about half a selected tab's (7 % dark, 40 % light; Victor,
    /// 30 Nov 2026: a selected row's 13 % read as grey over the glass), enough to read as a card without greying it.
    public static func glassWhite(dark: Bool) -> Double { dark ? 0.07 : 0.4 }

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
