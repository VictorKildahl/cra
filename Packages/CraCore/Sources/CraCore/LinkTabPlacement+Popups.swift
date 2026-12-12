/// LinkTabPlacement's order for a link's new tab, in a file of its own so the BrowserManager harness
/// (Tests/test-browser-manager.sh) builds it without the sidebar model.
extension LinkTabPlacement {
    /// Where a page's new tab (a target=_blank link, window.open, a ⌘-click or middle click) or another link's tab can go,
    /// in the order to try: the first one that gives a slot wins, and with none it goes where new tabs go.
    public enum PopupSlot: Equatable, Sendable {
        /// Settings ▸ Links ▸ "Group links you ⌘-click" (LinkGroupFolder).
        case linkGroup
        /// Below the source tab, after its list (`belowSource`).
        case belowSource
    }

    /// The slots to try for a page's new tab: `background` when it opens behind the page; `standalone` in an Incognito
    /// or Blank Window, or a space that stands alone. Every tab a page opens goes below its source, after its list, as
    /// Arc puts it: one in front of the page (a plain click on a target=_blank link, window.open from a click, ⇧⌘-click;
    /// #1106, Arc 1.175 measured 3 Dec 2026) and one behind it (a ⌘-click or middle click; #532), that one into its
    /// ⌘-click group first. Before, one behind the page went there only with "Open background tabs below the current
    /// tab" on, and else where new tabs go in the source's group or in Today.
    public static func popupSlots(background: Bool, standalone: Bool) -> [PopupSlot] {
        background && !standalone ? [.linkGroup, .belowSource] : [.belowSource]
    }

    /// The slots to try for a link's tab that Cra opens itself (BrowserManager.openLinkTab). A link that a page on Safari's
    /// engine opens in a new tab (`pagesNewTab`: a ⌘-click, a middle click, a ⇧⌘- or ⇧-click, a target=_blank link) is a
    /// page's new tab, which a Chromium page makes itself: it tries the same slots (`popupSlots`). Any other (the page
    /// menu's Open Link in New Tab, View Source, a Peek's link, a blocked pop-up) goes into its ⌘-click group when it opens
    /// behind the page, then below its source, after its list.
    public static func linkTabSlots(pagesNewTab: Bool, background: Bool, standalone: Bool) -> [PopupSlot] {
        if pagesNewTab {
            return popupSlots(background: background, standalone: standalone)
        }
        return background && !standalone ? [.linkGroup, .belowSource] : [.belowSource]
    }
}
