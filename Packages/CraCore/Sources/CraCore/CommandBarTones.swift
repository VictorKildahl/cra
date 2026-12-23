import Foundation

/// The space's colours in Arc's command bar (`CommandBar.SuggestionsView` takes its row theme from the
/// window's palette). Measured live on Arc 1.172.1 (9 Nov 2026, offline Arc, sRGB, Mac in Dark mode): the
/// bar uses the semantic palette of its own appearance, dark over a light space too. The selected row is
/// the palette's `focus` colour: (121,104,33) on a gold space, (70,77,219) on Arc's default theme, which
/// both fit `focus` at 0.86 over the panel where it sits on the page (≈ 28 grey) within 3/255 since `focus` is Arc's own mix
/// (#1971; 8/255 before).
/// The info badge right of the empty field is filled with `backgroundExtra` ((17,13,0), (5,6,39)).
public struct CommandBarTones: Equatable, Sendable {
    public var selection: ArcThemeData.Color
    public var badge: RGB
    /// What the field fills selected text with, typed or completed inline.
    public var fieldSelection: RGB

    public static let selectionAlpha = 0.86

    /// The tint over the bar's material (`.hudWindow` dark, `.popover` light). Arc's dark bar is
    /// see-through (#502): (26,26,26) over a black page, ≈ 47 over a white one, in between over photos. A
    /// neutral 26 grey at 0.85 over `.hudWindow` (27 over black, 169 over white) comes to 26 and 47, and
    /// keeps the ≈ 28 panel the selected row was fitted on over dark pages. Before, (46,45,45) at 0.97 held
    /// the bar at 45–50 over anything, which put the darkest theme's selected row below the bar.
    public static func panel(dark: Bool) -> ArcThemeData.Color {
        dark ? ArcThemeData.Color(RGB(26 / 255, 26 / 255, 26 / 255), 0.85) : ArcThemeData.Color(.white, 0.94)
    }

    /// The panel's tint over Liquid Glass (Discussion #2011): the same colour, thin enough that the glass's refraction
    /// shows, still enough that the text and rows read over any page (white text on dark, black on light).
    public static func glassPanel(dark: Bool) -> ArcThemeData.Color {
        dark ? ArcThemeData.Color(RGB(26 / 255, 26 / 255, 26 / 255), 0.45) : ArcThemeData.Color(.white, 0.5)
    }

    /// Which of macOS' two Liquid Glasses the bar wears.
    public enum Glass: Sendable { case clear, regular }
    /// Regular: it blurs and evens out the page, as Apple means it for glass behind text. Clear, the bar's first glass
    /// and the sidebar controls', let a white page through: the dark bar came to a mid grey its rows vanished in (#2433).
    public static let glass = Glass.regular

    /// A row's words after its title, and at its end ("Switch to Tab", URLs), unselected. Arc's 117 grey (dark) and
    /// black at 40 % (light); on glass, which takes on more of the page than Arc's panel, a step stronger (#2433).
    public static func secondaryText(dark: Bool, glass: Bool) -> ArcThemeData.Color {
        let white = glass ? 0.62 : 0.46
        return dark ? ArcThemeData.Color(RGB(white, white, white), 1) : ArcThemeData.Color(.black, glass ? 0.5 : 0.4)
    }

    /// The selected row's colour on the bar as it is drawn. Arc's panel stays near 28 grey, but dark glass takes on the
    /// page, from about 30 to 78 grey, and a black space's row (49) was hard to see over a dark page and gone over a grey
    /// one (c0nfsd, #2433). There its brightest channel is at least `glassFloor`, the hue kept; other spaces' rows are
    /// that bright already.
    public func selection(dark: Bool, glass: Bool) -> ArcThemeData.Color {
        let c = selection.rgb, top = max(c.r, c.g, c.b)
        guard dark, glass, top < Self.glassFloor else { return selection }
        return ArcThemeData.Color(c.mixed(with: .white, (Self.glassFloor - top) / (1 - top)), selection.alpha)
    }
    static let glassFloor = 0.43

    public init(selection: ArcThemeData.Color, badge: RGB, fieldSelection: RGB? = nil) {
        (self.selection, self.badge) = (selection, badge)
        self.fieldSelection = fieldSelection ?? selection.rgb
    }

    public init(shadedDark: RGB, shaded: RGB, midTone: RGB, tintedLight: RGB, dark: Bool) {
        let slots = Dictionary(ArcThemeData.palette(shadedDark: shadedDark, shaded: shaded, midTone: midTone,
                                                    tintedLight: tintedLight, dark: dark),
                               uniquingKeysWith: { a, _ in a })
        // The field's selection is the subtitle colour, opaque (Arc 1.178 live, #2115), not the row's focus colour.
        self.init(selection: ArcThemeData.Color(slots["focus"]?.rgb ?? shadedDark, Self.selectionAlpha),
                  badge: slots["backgroundExtra"]?.rgb ?? (dark ? .black : .white),
                  fieldSelection: slots["subtitle"]?.rgb)
    }

    public init(theme: SpaceTheme, dark: Bool) {
        self.init(shadedDark: theme.shadedDark, shaded: theme.shaded, midTone: theme.midTone, tintedLight: theme.tintedLight, dark: dark)
    }
}
