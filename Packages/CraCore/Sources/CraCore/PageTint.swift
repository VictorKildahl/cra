import Foundation

/// Settings ▸ Tabs ▸ "Sidebar follows the page" (Cra's own; Arc's sidebar keeps the space's colour): the window's
/// sidebar, and the ground around its pages, take the colour its toolbar takes from the front page (ToolbarColor), so
/// the two read as one band, as Safari's bar does. Nothing is saved: the space keeps its theme, which comes back with
/// the switch off or on a page whose colour Cra doesn't know yet (a new tab, a page never shown).
public enum PageTint {
    /// The theme a window shows for its focused space. `pageColor`: the front page's toolbar colour, read with no
    /// canvas stand-in (ToolbarColor.hex(reported:remembered:)), so a new tab gets the space's colour, not black.
    public static func theme(space: SpaceTheme, pageColor: String?, enabled: Bool) -> SpaceTheme {
        guard enabled, let hex = pageColor, HexColor.components(hex) != nil else { return space }
        // Two equal stops: one would get a second 15 % lighter or darker (SpaceTheme.palette), off the toolbar's
        // colour. Opaque, not vibrant nor solid, so no material shows through; light or dark where the toolbar flips.
        return SpaceTheme(colors: [hex, hex], intensity: 1, noise: 0, appearance: ToolbarColor.isLight(hex: hex) ? "light" : "dark")
    }

    /// The page colour of each Space a window pages through, keyed by Space: its front page's toolbar colour as
    /// reported, else as remembered (ToolbarColor.hex(reported:remembered:)), the focused Space's and the others' alike.
    /// A swipe between two Spaces then blends page to page; it blended toward the other Space's own theme, which only
    /// came back to the page's colour once that Space was in front (GitHub #1850).
    ///
    /// When a Space has a front page whose colour isn't known yet (e.g., the first visit to a Favorite while it loads),
    /// it keeps `previous[space]` instead of flashing its own theme; an empty Space or blank tab is left out of `fronts`
    /// and returns to its theme. A Space with no previous colour keeps its theme until its page reports one. Empty with
    /// the switch off.
    public static func colors(enabled: Bool, fronts: [UUID: (reported: String?, remembered: String?)],
                              keeping previous: [UUID: String] = [:]) -> [UUID: String] {
        guard enabled else { return [:] }
        var result: [UUID: String] = [:]
        for (space, front) in fronts {
            if let hex = ToolbarColor.hex(reported: front.reported, remembered: front.remembered) {
                result[space] = hex
            } else if let held = previous[space], HexColor.components(held) != nil {
                result[space] = held
            }
        }
        return result
    }

    /// Under "Translucent sidebar" the page's colour at the glass's thin opacity read as another colour than the opaque
    /// toolbar beside it. Its ground is drawn opaque instead, under a mask that fades it downwards: opaque across the
    /// toolbar's band at the top of the window (points), then easing into the glass's opacity over `fadeLength`.
    public static let opaqueBand = 52.0, fadeLength = 320.0

    /// The mask's stops from the window's top (location 0) to its bottom (1) for a window `height` points tall:
    /// opaque, then `bottom` (the glass's opacity, SidebarGlass.alpha; 1 for no fade) from the end of the fade down.
    public static func glassFade(height: Double, bottom: Double) -> [(location: Double, alpha: Double)] {
        guard height > 0 else { return [(0, 1), (1, 1)] }
        let band = min(1, opaqueBand / height), end = min(1, (opaqueBand + fadeLength) / height)
        return [(0, 1), (band, 1), (end, bottom), (1, bottom)]
    }

    /// The fade's bottom part way through a swipe from one space to the next (`progress` 0…1): each side's bottom, or
    /// 1 (opaque, no fade) for a space without one; nil when neither fades.
    public static func fadeBottom(_ from: Double?, _ to: Double?, progress: Double) -> Double? {
        guard from != nil || to != nil else { return nil }
        let a = from ?? 1, b = to ?? 1, t = min(1, max(0, progress))
        return a + (b - a) * t
    }

    /// View ▸ Appearance (Light or Dark forced on every space, #700) as the sidebar showing `tinted` a page's colour
    /// takes it: not at all, so a white page under Dark keeps pale glass and dark text, as the toolbar beside it does.
    public static func forcedDark(_ forced: Bool?, tinted: Bool) -> Bool? { tinted ? nil : forced }

    /// Arc's grey under an opaque light theme (OpaqueThemeLight, #1401) as the sidebar showing `tinted` a page's colour
    /// takes it: not at all, so a light page's sidebar is the toolbar's colour exactly (F6F8FA, not 244/245/247).
    public static func arcGround(tinted: Bool) -> Bool { !tinted }
}
