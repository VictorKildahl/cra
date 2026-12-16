import Foundation

/// The chrome Cra draws round the pages, each with a background of its own: what Settings ▸ Design ▸ Sidebar ▸
/// "Panels too" (`glassPanels`, not in Arc, Ideas #290) turns to glass with the translucent sidebar. The case list is
/// the checklist of surfaces, so a new panel can't be added without choosing its look. System shapes (NSPopover, which
/// already draws as light glass on the macOS 26 SDK, NSMenu, Settings, onboarding) are left as macOS draws them.
public enum ChromeSurface: String, CaseIterable, Sendable {
    /// The pane toolbar (PaneToolbarView), opaque `ToolbarColor` in Arc's look.
    case toolbar
    /// The command bar's panel (CommandBarView): `.hudWindow`/`.popover` under CommandBarTones.panel.
    case commandBar
    /// Find on page (FindBarView over its MaterialCardView).
    case findBar
    /// The tab hover card (TabHoverCardTones, opaque).
    case hoverCard
    /// An open folder's preview panel (`.hudWindow`).
    case folderPreview
    /// Arc's toast (ShinyToast, ToastTones).
    case toast
    /// The menus Cra draws itself (ArcMenuTones).
    case menu
    /// Peek's chrome round its page.
    case peek
    /// The Little Window's chrome round its page.
    case littleWindow

    /// A panel floats over the page and can be Liquid Glass. The toolbar is part of the window's ground: it shows the
    /// same backdrop as the sidebar beside it, so the window reads as one sheet of glass.
    public var isPanel: Bool { self != .toolbar }
}

/// How a chrome surface draws its background (ChromeBackground in the app). Not in Arc (Ideas #290): Arc draws every
/// one of them in its own colours, which is `.arc`, and with "Panels too" off every surface keeps exactly that.
public enum SurfaceLook: Equatable, Sendable {
    /// The surface's own background, as today (Arc's look).
    case arc
    /// Cra's glass, as the translucent sidebar draws it (SidebarGlass): the blur of what is behind, dimmed and lifted,
    /// with the space's colour over it. Flat, with no blur, under Reduce transparency.
    case backdrop(Backdrop)
    /// macOS 26's Liquid Glass (NSGlassEffectView), when the sidebar's controls wear it.
    case liquidGlass(LiquidGlass)

    public struct Backdrop: Equatable, Sendable {
        /// The capture, dim and lift under the colour: SidebarGlass's, so a panel is the sidebar's glass.
        public var ground: SidebarBackdrop
        /// The space's colour at the sidebar glass's opacity (SidebarGlass.alpha).
        public var tint: ArcThemeData.Color
        /// Dark glass (light text over it) or pale.
        public var dark: Bool

        public init(ground: SidebarBackdrop, tint: ArcThemeData.Color, dark: Bool) {
            (self.ground, self.tint, self.dark) = (ground, tint, dark)
        }

        /// Reduce transparency: one flat fill, nothing of what is behind.
        public var isFlat: Bool { ground.source == .none }
    }

    public struct LiquidGlass: Equatable, Sendable {
        /// NSGlassEffectView.Style. Panels are `.regular`; `.clear` is what the sidebar's controls wear
        /// (SidebarControlGlass), over colours of their own.
        public enum Style: String, Sendable { case regular, clear }

        public var style: Style
        /// The space's colour at the sidebar glass's opacity, as the glass's tint.
        public var tint: ArcThemeData.Color
        /// The glass view's opacity. 1 for a panel: below it the page under the panel shows through sharp, not
        /// blurred, and the panel's rows sit on the page's own text and pictures.
        public var opacity: Double
        /// The appearance the glass is pinned to.
        public var dark: Bool

        public init(style: Style, tint: ArcThemeData.Color, opacity: Double, dark: Bool) {
            (self.style, self.tint, self.opacity, self.dark) = (style, tint, opacity, dark)
        }
    }

    /// The colour a space without a theme stands in with, as SpacePalette's (the palette's empty-colours grey).
    static let noColour = "#DDDDDD"

    /// The look of `surface`. `theme` is the space's theme as shown (an Auto theme's half, SpaceTheme.resolved), nil
    /// for none; `dark` the surface's own appearance; `liquidGlassAvailable` whether NSGlassEffectView exists (macOS 26).
    ///
    /// - "Panels too" hangs on Translucent sidebar (SettingsGate.glassPanels): either off, every surface is `.arc`.
    /// - Reduce transparency: a flat fill for every surface (SidebarGlass.darkReduced, .lightReduced), as the sidebar's.
    /// - Liquid Glass sidebar controls on, with an opacity over 0, where macOS has it: panels are whole Liquid Glass;
    ///   the toolbar stays the window's backdrop.
    /// - Otherwise Cra's backdrop, the sidebar's dim and lift for a dark or light glass.
    public static func resolve(_ surface: ChromeSurface, settings: AppSettings, theme: SpaceTheme?, dark: Bool,
                               reduceTransparency: Bool, liquidGlassAvailable: Bool) -> SurfaceLook {
        guard settings.translucentSidebar, settings.glassPanels else { return .arc }
        let tint = tint(theme)
        // The sidebar's Glass opacity slider says whether panels wear Liquid Glass (above 0 %), not how much: the
        // glass blurs what is behind it only where the view is whole.
        if surface.isPanel, settings.effectiveSidebarGlassOpacity(supported: liquidGlassAvailable,
                                                                  reduceTransparency: reduceTransparency) != nil {
            return .liquidGlass(LiquidGlass(style: .regular, tint: tint, opacity: 1, dark: dark))
        }
        // A panel captures what is behind it, the window included, so there is no full-screen case: something is
        // always behind it. The toolbar's ground is the window's, which ShellView already draws for full screen.
        let ground = SidebarGlass.backdrop(dark: dark, fullscreen: false, reduceTransparency: reduceTransparency, tintAvailable: false)
        return .backdrop(Backdrop(ground: ground, tint: tint, dark: dark))
    }

    /// The space's first colour, as the translucent sidebar lays it (SpacePalette's first stop, raw under the glass),
    /// at the glass's opacity for the theme's intensity.
    static func tint(_ theme: SpaceTheme?) -> ArcThemeData.Color {
        let hex = theme.flatMap { SpaceGradient.layers($0.colors).base.first } ?? noColour
        let c = HexColor.components(hex) ?? HexColor.components(noColour)!
        return ArcThemeData.Color(RGB(c.r, c.g, c.b), SidebarGlass.alpha(intensity: theme?.intensity ?? 1))
    }
}
