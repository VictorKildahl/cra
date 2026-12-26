import CraCore
import Testing

/// A double-click on a favorite away from its pinned page takes it back there (issue #264).
struct FavoriteClickTests {
    /// The first click opens the favorite as always; the second of a double-click is Back to Pinned Page.
    @Test(.bug("https://github.com/crabrowser/cra/issues/264"))
    func doubleClickAwayFromItsPageGoesBack() {
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: true) == .select)
        #expect(FavoriteClick.action(clickCount: 2, navigatedAway: true) == .backToPinnedPage)
    }

    /// On its pinned page there is nowhere to go back to, and a third click doesn't load it again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/264"))
    func otherwiseAClickOnlyOpensIt() {
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false) == .select)
        #expect(FavoriteClick.action(clickCount: 2, navigatedAway: false) == .select)
        #expect(FavoriteClick.action(clickCount: 3, navigatedAway: true) == .select)
    }

    /// The double-click that takes a favorite back to its pinned page also closes the Peeks it opened, a sign-in
    /// pop-up's above all: Arc 1.176.1 shows the favorite back home with the Peek gone (measured 9 Dec 2026). On its
    /// pinned page nothing happens, and the Peek stays, as in Arc. Cra took it home behind the Peek, which stayed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1460"))
    func goingBackClosesItsPeeks() {
        #expect(FavoriteClick.action(clickCount: 2, navigatedAway: true).closesPeeks)
        #expect(!FavoriteClick.action(clickCount: 2, navigatedAway: false).closesPeeks)
        #expect(!FavoriteClick.action(clickCount: 1, navigatedAway: true).closesPeeks)
        #expect(!FavoriteClick.action(clickCount: 1, navigatedAway: true, modifiers: KeyChord.Modifiers.command.rawValue).closesPeeks)
    }

    /// ⌘-click on a favorite tile separates its page into a new Today tab and keeps the favorite open
    /// (#801, Arc 1.174.2), at home or navigated away, on every click of a quick run, Caps Lock and Fn
    /// down or not. Other chords (⌘⌥, ⌘⇧, ⌘⌃) stay clear for their own gestures.
    @Test(.bug("https://github.com/crabrowser/cra/issues/801"))
    func commandClickSeparatesThePage() {
        let cmd = KeyChord.Modifiers.command.rawValue
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false, modifiers: cmd) == .separateFromFavorite, "⌘-click at home (#801)")
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: true, modifiers: cmd) == .separateFromFavorite, "⌘-click away")
        #expect(FavoriteClick.action(clickCount: 2, navigatedAway: true, modifiers: cmd) == .separateFromFavorite, "a quick second ⌘-click separates again")
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false, modifiers: cmd | (1 << 16) | (1 << 23)) == .separateFromFavorite)
        for chord: KeyChord.Modifiers in [[.command, .option], [.command, .shift], [.command, .control]] {
            #expect(FavoriteClick.action(clickCount: 1, navigatedAway: true, modifiers: chord.rawValue) == .select)
        }
    }

    /// ⌥-click on a favorite opens it in Split View with the open tab, as on a tab's row and as the tile menu's
    /// Open in Split View. Cra ignored ⌥ there and only opened the favorite.
    @Test(.bug("https://github.com/crabrowser/cra/issues/922"))
    func optionClickOpensItInSplitView() {
        let opt = KeyChord.Modifiers.option.rawValue
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false, modifiers: opt, canSplit: true) == .openInSplit)
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: true, modifiers: opt | (1 << 16) | (1 << 23), canSplit: true) == .openInSplit, "Caps Lock and Fn down")
        #expect(FavoriteClick.action(clickCount: 2, navigatedAway: true, modifiers: opt, canSplit: true) == .ignore, "a quick second click leaves the split as it is")
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false, modifiers: opt, canSplit: false) == .select, "the open favorite, or nothing to split with")
        #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false, canSplit: true) == .select, "a plain click still only opens it")
        for chord: KeyChord.Modifiers in [[.option, .command], [.option, .shift], [.option, .control]] {
            #expect(FavoriteClick.action(clickCount: 1, navigatedAway: false, modifiers: chord.rawValue, canSplit: true) == .select)
        }
        #expect(!FavoriteClick.openInSplit.closesPeeks)
    }
}
