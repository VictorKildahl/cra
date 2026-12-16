import Foundation

/// An Incognito window's own chrome stays dark, whatever macOS or View ▸ Appearance say, as Arc's does: its card with
/// no tab and its command bar are dark over the dark Incognito space (#1702). With View ▸ Appearance ▸ Light, Cra 1.0
/// drew that window's empty card white (CardVeil's 0.65 veil, a light grey over the Incognito colours) and its bar
/// light, beside the dark sidebar; on a Mac set to Light the bar was light too. Websites keep View ▸ Appearance
/// (WebsiteAppearance.pagesDark): only the browser's own surfaces stay dark.
public enum IncognitoLook {
    /// Whether a card with no page is drawn Light (CardVeil.noTabCard, HomePage.drawsLight): never in an Incognito
    /// window, else the space's Light or Dark, macOS on Auto, or View ▸ Appearance when it forces one (#669).
    public static func cardLight(_ appearance: String, systemDark: Bool, forcedDark: Bool?, incognito: Bool) -> Bool {
        guard !incognito else { return false }
        return SpaceTheme.isLight(appearance, systemDark: systemDark, forcedDark: forcedDark)
    }

    /// The command bar's own appearance: Dark in an Incognito window; nil keeps none, so a normal window's bar follows
    /// the app (macOS, or View ▸ Appearance's Light or Dark), as Arc's does (#187).
    public static func commandBarDark(incognito: Bool) -> Bool? { incognito ? true : nil }
}
