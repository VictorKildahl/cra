import CraCore
import Testing

struct SplitRowSeparatorTests {
    /// #1817: Arc's line between a split's panes spans the site icon, rows 12 to 27 of a 40 pt row, as the icon does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1817"))
    func theLineIsAsTallAsTheIcons() {
        let f = SplitRowSeparator.frame(rowHeight: 40, iconSize: 16)
        #expect(f.y == 12 && f.height == 16)
        // Any Tab height: still the icon's, centred.
        let compact = SplitRowSeparator.frame(rowHeight: 34, iconSize: 16)
        #expect(compact.y == 9 && compact.height == 16)
        #expect(SplitRowSeparator.frame(rowHeight: 10, iconSize: 16).height == 10)
    }
}
