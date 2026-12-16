import Foundation

/// The Site Control Center's colours that follow the space on a light popover, from the reporter's Arc screenshot
/// (4 Dec 2026, Arc's default theme over arc.net, #1215). Cra drew the switch circles near-black (on) and grey (off)
/// with dark glyphs, and the action buttons with a hairline that barely showed. The dark popover keeps the colours
/// measured in Arc 1.170 (SiteControlCenterColors).
public enum SiteControlCenterTones {
    /// A setting that's on, and a pinned extension's badge: the theme colour's shaded tone, from Arc's primary palette
    /// (#2D4AFC in the screenshot). Its glyph is cut out of it, showing the popover through. Nil without a theme colour.
    public static func lightAccent(themeColor: String?) -> RGB? {
        themeColor.map { SpaceTheme.shaded($0) }
    }

    /// A setting that's off: the same colour at this opacity, its glyph cut out too (#8395FE over the popover's #A6B6FF).
    public static let lightOffOpacity: Double = 0.3

    /// The raised action buttons' hairline: black at this opacity (#ADB0B8 round a #FBFBFB button, half a point).
    public static let lightOutlineOpacity: Double = 0.31

    /// The footer's Secure pill and its "…": on a dark popover Arc lays white at this opacity over its translucent
    /// background, the same on both (86 to 93 and 45 to 52 in giladgd's 1x capture, #1769), and a hover adds as much
    /// again. Cra had them opaque, the pill darker than the popover.
    public static let darkFooterWhite: Double = 0.04
    public static let darkFooterHoverWhite: Double = 0.08
}
