import CoreGraphics

extension MobileSpaces {
    /// A row of the Mac's sidebar on the phone's Spaces sheet, as Arc Search drew its synced Spaces. First measured on
    /// Arc Search 1.49 screenshots (440 pt screen), then checked against the Arc Search screenshot in #1744 (TidBITS,
    /// April 2024, 393 pt iPhone scaled to 1.368 px a point by its status bar clock): its icons at x 28.5, text from
    /// x 61.4, rows 56.8 pt apart, and the labels' ink as dense as SF regular (within 3 %, 11 to 15 % under medium) at
    /// 17.7 pt, which is 18 pt within the fit's 2 %. The rows looked heavier there because that Space's theme is light:
    /// dark text on light purple.
    public enum RowLook {
        /// The row's title.
        public static let text = MobilePageMenu.TextStyle(size: 18, weight: .regular)
        /// The site's icon or the folder's glyph, square.
        public static let icon: CGFloat = 21
        /// From the sheet's edge to the icon.
        public static let side: CGFloat = 29
        /// From the icon to the title: the title starts at x 61.
        public static let gap: CGFloat = 11
        /// From one row to the next.
        public static let pitch: CGFloat = 56

        /// Where the title starts, from the sheet's edge.
        public static var textX: CGFloat { side + icon + gap }

        /// What the app's `-CraSyncedRowTypeReadout YES` element says, from the values the rows are drawn with.
        public static func readout(text: MobilePageMenu.TextStyle, icon: CGFloat, side: CGFloat, gap: CGFloat, pitch: CGFloat) -> String {
            func pt(_ v: CGFloat) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", Double(v)) }
            return "title \(text.readout); icon \(pt(icon)) at x \(pt(side)); title at x \(pt(side + icon + gap)); rows \(pt(pitch)) apart"
        }
    }
}
