import Foundation

/// Behind the status bar over a page, Arc Search draws a solid band in the page's colour, so the time
/// and battery stay readable while the page's text scrolls under them (#657, the reporter's screenshot
/// of Arc Search: a purple site under a purple band). Cra's page ran up under a see-through status bar.
public enum MobileStatusBand {
    /// The band's colour, as hex: the page's theme-color, else the colour WebKit paints past the
    /// page's edges (its underPageBackgroundColor, the page's own background). nil: no band.
    /// An incognito tab's band is the incognito bar's dark, whatever the page, with "Incognito" in it.
    public static func fill(themeColor: String?, underPage: String?, incognito: Bool = false) -> String? {
        incognito ? incognitoFill : themeColor ?? underPage
    }

    /// The incognito bar's near-black (`Palette.incognitoBar`).
    public static let incognitoFill = "#0E0D0F"

    /// The word in an incognito tab's band.
    public static let incognitoLabel = "Incognito"

    /// How much taller than the status bar an incognito tab's band is: room under the safe area for
    /// its word. The page starts below it.
    public static let incognitoExtra: CGFloat = 22
    /// How far above the band's bottom the word's middle sits: the strip's middle, a little high.
    public static let incognitoLabelRise: CGFloat = incognitoExtra / 2 + 2

    /// The band's height over a page, the page's top: the status bar's, and an incognito tab's word under it.
    public static func height(safeTop: CGFloat, incognito: Bool) -> CGFloat {
        safeTop + (incognito ? incognitoExtra : 0)
    }

    /// The band a tab brings to the tab row or a swipe, as hex: its page's own `fill` once that
    /// page has loaded, else the top of the tab's picture (`pictureTop`). A page that has not
    /// loaded reports nothing, or black, for the colour over it, so the picture comes first then.
    public static func tabFill(pageFill: String?, pictureTop: String?, loaded: Bool) -> String? {
        loaded ? pageFill ?? pictureTop : pictureTop ?? pageFill
    }

    /// Whether the band shows: over a page shown full size, not while the tab row is up, whose cards
    /// carry their own bands, nor over a new page still drawing under the canvas colour after a choice in
    /// the sheet (`MobileSheetLeave.liftsCover`). That page has no colour of its own yet: the band took
    /// WebKit's white, which showed under the Dynamic Island as the screen went black. The search sheet
    /// shrinks the band with the page instead of hiding it, so it does not come into this.
    public static func shown(hasPage: Bool, switching: Bool, covered: Bool = false) -> Bool {
        hasPage && !switching && !covered
    }

    /// White time and battery over a dark band, black over a light one.
    public static func lightContent(fill: String) -> Bool {
        (HexColor.luminance(fill) ?? 1) < 0.5
    }

    /// The status bar's text: true white, false black, nil the app's own (black in light mode,
    /// white in dark).
    /// The summary takes the app's own text.
    /// The new tab drawer grown out of the bar pushes the page back onto black, so the text is white
    /// over it, whatever the page. The home screen (the first run, or no tab
    /// picked) has no page to push back: it stays light or dark as it is, and its text with it
    /// (#1189). Otherwise the text reads on the band behind the status bar, if one shows.
    public static func lightText(drawerFromBar: Bool, pageBehind: Bool, fill: String?,
                                 summaryShown: Bool = false) -> Bool? {
        if summaryShown { return nil }
        if drawerFromBar, pageBehind { return true }
        return fill.map(lightContent(fill:))
    }
}
