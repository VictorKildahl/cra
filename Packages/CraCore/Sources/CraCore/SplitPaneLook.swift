import Foundation

/// How the space between split panes looks, measured on Arc 1.177 (offline, 2x window captures of a two-pane
/// split, Victor's light yellow space and a dark one from his JYSK theme, 11 Dec 2026).
public enum SplitPaneLook {
    /// The divider's pill (Arc: SplitViewDraggerHandleView's `handle`), in the middle of the gap: 2 × 24 pt,
    /// shown all the time, brighter while the pointer is on it (#1521). It was 4 × 36 pt and only shown on hover.
    public static let pillThickness: Double = 2
    public static let pillLength: Double = 24

    /// The pill is white over the window's background: 18 % at rest and 40 % hovered on the light space,
    /// 22 % and 53 % on the dark one.
    public static func pillWhite(darkSpace: Bool, hovered: Bool) -> Double {
        switch (darkSpace, hovered) {
        case (false, false): 0.18
        case (false, true): 0.40
        case (true, false): 0.22
        case (true, true): 0.53
        }
    }

    /// Arc's glow around the focused pane (#1522): a white edge on the window's background. Refitted on Arc 1.178.2
    /// (22 Dec 2026): it adds 17.6 % white at the ring, 14.2 % 2 pt out, 10.4 % at 4 pt, 7.4 % at 6 pt and 5.1 % at
    /// 8 pt; Cra adds 16.0, 14.4, 11.5, 7.5 and 4.5 %. The first fit (0.5 over 8 pt) was dimmer at the ring and
    /// reached further: 12.7, 13.2, 12.5, 9.9 and 6.5 %. The light space shows none: the gap beside
    /// the focused pane is no darker or lighter than beside the other.
    public struct Glow: Equatable, Sendable {
        public var white: Double
        /// At the card's edge.
        public var alpha: Double
        public var sigma: Double

        public init(white: Double, alpha: Double, sigma: Double) {
            self.white = white
            self.alpha = alpha
            self.sigma = sigma
        }
    }

    public static let darkGlow = Glow(white: 1, alpha: 0.46, sigma: 6.5)

    /// The glow a card shows: the focused one of several panes on a dark space, not a page in full screen
    /// (it has no card). Arc rings the same card (TabSharing.paneRing); the glow is around the ring.
    public static func glow(panes: Int, focused: Bool, fullscreen: Bool, darkSpace: Bool) -> Glow? {
        panes > 1 && focused && !fullscreen && darkSpace ? darkGlow : nil
    }

    /// Whether the glow's space is dark: its own colours as macOS shows them (`shown`, SpaceTheme.resolved), as Arc
    /// decides by its theme's Light or Dark. Not the translucent sidebar's dark glass (SidebarGlass.isDark), which an
    /// Auto space takes from macOS: on a dark Mac it made an orange space (#D87249, Arc saves it Light and draws no
    /// glow, 1.178.2) glow. Without the glass this is the palette's own dark.
    public static func glowSpaceIsDark(shown: SpaceTheme) -> Bool { shown.isDark }
}
