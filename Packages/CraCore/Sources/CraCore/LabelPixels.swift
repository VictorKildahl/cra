/// Names on whole pixels (#2374). A row centres its name, so a 17 pt name in a 40 pt row starts 11.5 pt down: a whole
/// pixel on a 2x screen, half of one on a 1x screen. macOS 26 draws such a label on a whole pixel by itself, rounding
/// its bottom edge down in the window (measured in a 1x window: 10.25, 10.5 and 10.75 pt up draw where 10 does). macOS
/// 15 and older smear it over both: @sldx's "H" on macOS 15.8 has half its ink in an extra row at the top and one at
/// the bottom, and its bar spread over two.
public enum LabelPixels {
    /// Whether Cra puts a label on whole pixels itself: where macOS doesn't, and half points aren't whole pixels.
    public static func applies(scale: Double, macOSMajor: Int) -> Bool { macOSMajor < 26 && scale > 0 && scale < 2 }

    /// Where a label's bottom edge goes, `bottom` counted up from the window's: the pixel macOS 26 draws it on. A hair
    /// under a whole pixel (a sum of fractions) is that pixel.
    public static func whole(bottom: Double, scale: Double) -> Double {
        guard scale > 0, bottom.isFinite else { return bottom }
        return (bottom * scale + 0.001).rounded(.down) / scale
    }
}
