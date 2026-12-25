/// What a click on a favorite's tile does (issues #264, #801). A plain click opens the favorite as
/// always; the second click of a double-click on one away from its pinned page takes it back
/// there, as the tile menu's Back to Pinned Page does, the way Arc users go home on a favorite.
/// A favorite on its pinned page has nowhere to go back to, so its double-click only opens it.
///
/// A ⌘-click separates the page from the favorite, as Arc 1.174.2 does (measured 25 Nov 2026, #801):
/// the page moves to a new Today tab at the top, in the background, and the favorite stays open,
/// back on its pinned page if it was away. The same as ⌘ on a pinned tab's icon (#139).
///
/// An ⌥-click opens the favorite in Split View with the open tab, as on a tab's row (#922) and as the tile
/// menu's Open in Split View does: the favorite stays, and a Today copy of its page is the pane.
public enum FavoriteClick: Equatable, Sendable {
    case select
    case backToPinnedPage
    case separateFromFavorite
    case openInSplit
    /// The second click of a quick ⌥ double-click: the first one opened the split, and it stays as it is.
    case ignore

    private static let relevant: KeyChord.Modifiers = [.shift, .control, .option, .command]

    /// Going back closes the Peeks the favorite opened, a sign-in pop-up's above all (#1460): Arc 1.176.1 shows the
    /// favorite back on its pinned page with the Peek gone (measured 9 Dec 2026), so whoever signed in there sees the
    /// favorite signed in. A double-click on its pinned page does nothing, and its Peek stays, as in Arc.
    public var closesPeeks: Bool { self == .backToPinnedPage }

    /// `clickCount` is AppKit's for the release (2 for the second click of a double-click).
    /// `modifiers` is AppKit's `NSEvent.ModifierFlags.rawValue` on the release: ⌘ alone (Caps Lock and
    /// Fn don't count) separates, on every click of a quick run of them. ⌥ alone splits on the first click when
    /// `canSplit`, what the menu row needs: another tab, with a page, open in the window. Otherwise ⌥ is a plain click.
    public static func action(clickCount: Int, navigatedAway: Bool, modifiers: UInt = 0, canSplit: Bool = false) -> FavoriteClick {
        let held = KeyChord.Modifiers(rawValue: modifiers).intersection(relevant)
        if held == .command { return .separateFromFavorite }
        if held == .option, canSplit { return clickCount == 1 ? .openInSplit : .ignore }
        return clickCount == 2 && navigatedAway ? .backToPinnedPage : .select
    }
}
