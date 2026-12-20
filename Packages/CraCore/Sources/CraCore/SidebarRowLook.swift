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
}
