import CraCore
import Foundation
import Testing

/// A shortcut with the command bar open: it closes the bar when it moved the window to another tab (#1428).
struct CommandBarShortcutTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1428"))
    func aShortcutThatMovesToAnotherTabClosesTheBar() {
        let a = UUID(), b = UUID()
        // ⌘Y: History in a new tab; ⌃Tab: the next tab; the first tab of an empty window.
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: b))
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: nil, tabAfter: b))
        // A space with no tab open.
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: nil))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1428"))
    func aShortcutThatWorksInTheBarKeepsIt() {
        let a = UUID(), b = UUID()
        // ⌘C, ⌘V, ⌘A, ⌘Z: the same tab.
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: a))
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: nil, tabAfter: nil))
        // The bar closed itself (⌘W, a row picked), or wasn't open: nothing more to close.
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: false, tabBefore: a, tabAfter: b))
        #expect(!CommandBarShortcut.closesBar(openBefore: false, openAfter: true, tabBefore: a, tabAfter: b))
        #expect(!CommandBarShortcut.closesBar(openBefore: false, openAfter: false, tabBefore: a, tabAfter: b))
    }
}
