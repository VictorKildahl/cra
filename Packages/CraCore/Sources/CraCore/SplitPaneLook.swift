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

    // No glow around the focused pane: its ring marks it (TabSharing.paneRing). Cra drew a white glow there on a dark
    // space (#1522, fitted on Arc 1.177); Arc today shows a faint dark edge at most, and the white glow, cut off at
    // the window's top and bottom, showed only on the card's sides.
}
