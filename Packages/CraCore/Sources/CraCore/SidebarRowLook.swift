/// Where a sidebar row's name starts and what a tab with no icon shows, as in Arc 1.178.2 (#2206). Measured on window
/// captures of Arc and Cra at 2x (the same rows, favicons at the same x) and on @giladgd's pixel-aligned pair at 1x:
/// Arc's tab names start 10.5 pt after the favicon's right edge, where Cra's started 11.5 pt after it, and Arc's
/// "New Tab" starts 1 pt later than Cra's did.
public enum SidebarRowLook {
    /// Points from a tab row's 16 pt favicon to its name's frame (the name's ink starts half a point on).
    public static let tabTitleGap: Double = 10
    /// Points from the New Tab row's 16 pt "+" box to "New Tab".
    public static let newTabTitleGap: Double = 10

    /// What a tab row shows before its page has an icon, or for a page with none (example.com): Arc's rounded
    /// square, not a globe. 14 pt in the 16 pt favicon's place, corners about 3 pt, the row's title ink at 18 % over a
    /// light sidebar and 28 % over a dark one (Arc: 72 → 119 on a dark grey sidebar whose names are white at 92 %;
    /// 228/199/161 → 194/167/122 under dark brown names on a light yellow one). The Back/Forward menu and a
    /// favorite's Peek badge draw the same square.
    public enum BlankFavicon {
        public static let side: Double = 14
        public static let corner: Double = 3
        public static func inkOpacity(dark: Bool) -> Double { dark ? 0.28 : 0.18 }
    }

    /// Where a row's name starts in its row (@giladgd's 1x pair, 20 Dec 2026). `y` is where it starts centred in the
    /// row, counted down from the row's top: 11.5 pt for a 14 pt name (17 pt tall) in a 40 pt row. At 2x Cra's names
    /// draw where Arc's do. On a 1x screen Arc's capitals sit a pixel above the middle of the row's fill and Cra's sat
    /// in the middle, a pixel low in every tab row and New Tab: measured on a 1x copy of Cra, a name started at 11 or
    /// 11.5 draws on the same pixels and one started at 10.5 or 10 a pixel higher, where Arc's is.
    public static func titleTop(_ y: Double, scale: Double) -> Double {
        guard scale > 0, scale < 2, y.isFinite else { return y }
        return y - 1 / scale
    }
}
