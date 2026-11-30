import CraCore
import Foundation
import Testing

/// A sidebar tab's tooltip, as Arc's (GitHub #944).
struct TabTooltipTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func oneTabPerWindowCarriesTheRenameHintOnEveryHover() {
        let a = UUID(), b = UUID()
        // The first tab not renamed takes the hint, and keeps it hover after hover.
        var hint: UUID? = nil
        var r = TabTooltip.renameHint(for: a, renamed: false, windowHintItem: hint)
        #expect(r.shows && r.hintItem == a)
        hint = r.hintItem
        r = TabTooltip.renameHint(for: b, renamed: false, windowHintItem: hint)
        #expect(!r.shows && r.hintItem == a)
        r = TabTooltip.renameHint(for: a, renamed: false, windowHintItem: hint)
        #expect(r.shows && r.hintItem == a)
        // A renamed tab never shows it; renaming the hint tab frees the hint for the next one.
        r = TabTooltip.renameHint(for: b, renamed: true, windowHintItem: nil)
        #expect(!r.shows && r.hintItem == nil)
        r = TabTooltip.renameHint(for: a, renamed: true, windowHintItem: a)
        #expect(!r.shows && r.hintItem == nil)
        #expect(TabTooltip.renameHintText == "Double-click to rename")
        // Arc's tab tips wait 1.5 s each time.
        #expect(TabTooltip.delay == 1.5)
    }
}
