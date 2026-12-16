import Foundation

/// Settings ▸ Design ▸ Sidebar ▸ Selected tab glow (not in Arc): the open tab's row drawn as a lit pane, a light fill
/// with a half-point hairline that is brighter along its top, and a soft glow around it that falls only outside the row.
/// Off is Arc's row. The same with or without glass: the rows themselves are never glass.
public enum SelectedTabGlow: String, Codable, CaseIterable, Sendable {
    case off, soft, full

    public var title: String {
        switch self {
        case .off: "Off"
        case .soft: "Soft"
        case .full: "Full"
        }
    }

    /// The glow's strength and reach against Full's.
    var opacityScale: Double { switch self { case .off: 0; case .soft: 0.45; case .full: 1 } }
    var radiusScale: Double { switch self { case .off: 0; case .soft: 0.6; case .full: 1 } }
}

/// How the open tab's row is drawn under Selected tab glow: what the app's row layers take (SidebarRowViews).
public struct SelectedTabLook: Equatable, Sendable {
    /// The row's fill: white at 24 % over a dark space, 80 % over a light one.
    public var fill: ArcThemeData.Color
    /// The hairline round the fill, `hairlineWidth` wide, a vertical gradient from its top edge to its bottom one.
    public var hairlineTop: ArcThemeData.Color
    public var hairlineBottom: ArcThemeData.Color
    /// The glow round the fill: its colour and strength, its Gaussian's σ in points (Core Animation's shadowRadius
    /// spreads as σ at these sizes, SidebarRowShadow), and how far below the row it sits.
    public var glow: ArcThemeData.Color
    public var glowRadius: Double
    public var glowDrop: Double

    public static let hairlineWidth = 0.5
    public static let glowDrop = 0.5

    /// The look for `mode` over a dark or light space; nil for Off, which leaves Arc's row as it was.
    public static func look(_ mode: SelectedTabGlow, dark: Bool) -> SelectedTabLook? {
        guard mode != .off else { return nil }
        let white = RGB(1, 1, 1), black = RGB(0, 0, 0)
        let glow = dark ? ArcThemeData.Color(white, 0.15 * mode.opacityScale) : ArcThemeData.Color(black, 0.12 * mode.opacityScale)
        return SelectedTabLook(
            fill: ArcThemeData.Color(white, dark ? 0.24 : 0.8),
            hairlineTop: dark ? ArcThemeData.Color(white, 0.15) : ArcThemeData.Color(white, 0.98),
            hairlineBottom: dark ? ArcThemeData.Color(white, 0.15) : ArcThemeData.Color(black, 0.06),
            glow: glow,
            glowRadius: (dark ? 15 : 12.5) * mode.radiusScale,
            glowDrop: glowDrop)
    }

    /// How far outside the row the glow still shows, in points: its drop and four σ, where it fades to under half a
    /// level of 255. The layer that casts it is masked to what lies outside the row out to here.
    public var reach: Double { glowDrop + 4 * glowRadius }
}

/// Settings ▸ Design ▸ Sidebar ▸ Liquid Glass sidebar controls ▸ Tinted or Clear (Clear is not in Arc). Tinted is Cra's
/// glass as it shipped: the sidebar's Favorites, address field and open tab behind Liquid Glass at Glass opacity, in
/// the tile's colour. Clear is a quieter glass (ClearGlass): clear Liquid Glass at half strength that only tints as the
/// pointer and the selection light it, a coloured ring and wash round the open favorite, and the tab rows left as rows.
public enum GlassStyle: String, Codable, CaseIterable, Sendable {
    case tinted, clear

    public var title: String {
        switch self {
        case .tinted: "Tinted"
        case .clear: "Clear"
        }
    }
}

/// Settings ▸ Design ▸ Sidebar ▸ Liquid Glass sidebar controls: one menu over the switch and its style (Off, Tinted,
/// Clear), so the style isn't a row of its own. Off keeps the style chosen, so turning the glass back on brings it back.
public enum GlassControlsChoice: String, CaseIterable, Sendable {
    case off, tinted, clear

    public var title: String {
        switch self {
        case .off: "Off"
        case .tinted: "Tinted"
        case .clear: "Clear"
        }
    }

    public init(_ settings: AppSettings) {
        if !settings.liquidGlassSidebarControls { self = .off }
        else { self = settings.glassStyle == .clear ? .clear : .tinted }
    }

    public func applied(to settings: AppSettings) -> AppSettings {
        var s = settings
        switch self {
        case .off: s.liquidGlassSidebarControls = false
        case .tinted: s.liquidGlassSidebarControls = true; s.glassStyle = .tinted
        case .clear: s.liquidGlassSidebarControls = true; s.glassStyle = .clear
        }
        return s
    }
}

/// Clear glass (GlassStyle.clear): what each control and panel draws. The numbers are the look's own; the app only
/// applies them (SidebarControlGlass, the favorite tiles, ChromeBackground).
public enum ClearGlass {
    /// The NSGlassEffectView's alphaValue on every control: half strength, so the glass reads as a lens, not a pane.
    public static let controlStrength = 0.5
    /// The open favorite's ring, in points, drawn on the tile's edge.
    public static let ringWidth = 2.0

    /// A control's state, as the pointer and the selection light it.
    public enum State: Sendable, CaseIterable {
        /// Nothing on it.
        case rest
        /// Hovered (or one of several selected).
        case lit
        /// Pressed.
        case pressed
        /// The open favorite.
        case active

        /// How much more of the resting tint each state shows.
        var gain: Double {
            switch self {
            case .rest: 1
            case .lit: 2
            case .pressed: 3
            case .active: 6
            }
        }
    }

    /// A control's resting ink: a whisper of white over a dark space, of black over a light one.
    static func rest(dark: Bool) -> ArcThemeData.Color {
        dark ? ArcThemeData.Color(RGB(1, 1, 1), 0.10) : ArcThemeData.Color(RGB(0, 0, 0), 0.05)
    }

    /// The glass's tintColor for a control in `state`: the resting ink at 15 % of its alpha, times the state's gain.
    public static func controlTint(_ state: State, dark: Bool) -> ArcThemeData.Color {
        let r = rest(dark: dark)
        return ArcThemeData.Color(r.rgb, min(1, r.alpha * 0.15 * state.gain))
    }

    /// One layer of a glass's shadow, which falls only outside its shape.
    public struct Shadow: Equatable, Sendable {
        public var drop: Double
        public var radius: Double
        public var alpha: Double
    }

    /// Two tight shadows that set a glass off what is under it, scaled to its size; half as dark over a light space,
    /// where the full one read as a smudge.
    static func shadows(scale: Double, dark: Bool) -> [Shadow] {
        let light = dark ? 1.0 : 0.5
        return [Shadow(drop: 2 * scale, radius: 8 * scale, alpha: 0.10 * light),
                Shadow(drop: 1 * scale, radius: 2 * scale, alpha: 0.08 * light)]
    }

    /// A control's shadows (the address field, the favorites).
    public static func controlShadows(dark: Bool) -> [Shadow] { shadows(scale: 0.5, dark: dark) }
    /// A panel's shadows (find bar, popovers, the tab switcher, toasts).
    public static func panelShadows(dark: Bool) -> [Shadow] { shadows(scale: 1.25, dark: dark) }

    /// A panel's glass: regular Liquid Glass tinted with the panel's own colour, nearly opaque, so what it lists reads
    /// as on any panel while its edge still bends the window behind it. Its corner is 12 pt.
    public static func panelTint(dark: Bool) -> ArcThemeData.Color {
        let fill = dark ? RGB(42.0 / 255, 42.0 / 255, 42.0 / 255) : RGB(1, 1, 1)
        return ArcThemeData.Color(fill, 1 - (1 - min(1, 1.0 * 0.85)) * 0.5)
    }
    public static let panelCornerRadius = 12.0

    /// Whether a favicon's main colour is colourful enough to lend the open tile its ring and wash; a grey or
    /// near-grey icon gets the neutral ring instead.
    public static func isColourful(_ hex: String?) -> Bool {
        guard let hex, let c = HexColor.components(hex) else { return false }
        return max(c.r, c.g, c.b) - min(c.r, c.g, c.b) >= 0.055
    }

    /// The open favorite's ring: the icon's main colour at 90 %, or white at 30 % for an icon without a colourful one.
    public static func ring(mainColor hex: String?) -> ArcThemeData.Color {
        guard isColourful(hex), let hex, let c = HexColor.components(hex) else { return ArcThemeData.Color(RGB(1, 1, 1), 0.3) }
        return ArcThemeData.Color(RGB(c.r, c.g, c.b), 0.9)
    }

    /// The wash of the icon's colour behind the open favorite's glass: its hue at full brightness, lifted 35 % toward
    /// white, as strong as the colour is saturated (half again its chroma). Nil for an icon without a colourful one.
    public static func washColour(mainColor hex: String?) -> ArcThemeData.Color? {
        guard isColourful(hex), let hex, let c = HexColor.components(hex) else { return nil }
        let top = max(c.r, c.g, c.b), chroma = top - min(c.r, c.g, c.b)
        func lift(_ v: Double) -> Double { let full = v / top; return full + (1 - full) * 0.35 }
        return ArcThemeData.Color(RGB(lift(c.r), lift(c.g), lift(c.b)), min(1, chroma * 1.5))
    }

    /// A hovered favorite's wash over its glass (the open one takes none): white at 16 % over a dark space, 55 % over
    /// a light one.
    public static func tileHover(dark: Bool) -> ArcThemeData.Color { ArcThemeData.Color(RGB(1, 1, 1), dark ? 0.16 : 0.55) }

    /// The wash layer's own opacity, and how far it reaches past the tile on each side as a share of the tile.
    public static func washOpacity(dark: Bool) -> Double { dark ? 0.35 : 0.30 }
    public static let washOutset = 0.75

    /// The sheen over the open favorite: white at its top, gone 60 % of the way down.
    public static func sheenTop(dark: Bool) -> Double { dark ? 0.12 : 0.40 }
    public static let sheenEnd = 0.6
}
