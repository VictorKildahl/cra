/// LinkTabPlacement's order for a link's new tab, in a file of its own so the BrowserManager harness
/// (Tests/test-browser-manager.sh) builds it without the sidebar model.
extension LinkTabPlacement {
    /// Where a page's new tab (a target=_blank link, window.open, a ⌘-click or middle click) or another link's tab can go,
    /// in the order to try: the first one that gives a slot wins, and with none it goes where new tabs go.
    public enum PopupSlot: Equatable, Sendable {
        /// Settings ▸ Links ▸ "Group links you ⌘-click" (LinkGroupFolder).
        case linkGroup
        /// Right below the source tab (`belowSource`).
        case belowSource(afterEarlierLinks: Bool)
        /// Where new tabs go in the source's Tidy Tabs group (`inTabGroup`), or with "Open folders on cards" on where
        /// new tabs go in the source's group in Today (`inGroup`).
        case sourcesTabGroup
        /// Where new tabs go in the source's folder in Pinned (`inPinnedFolder`), with Settings ▸ Links ▸ "Keep links in
        /// pinned folders" on. It comes first, so the folder keeps its links over the ⌘-click group and Today.
        case pinnedFolder
    }

    /// The slots to try for a page's new tab: `background` when it opens behind the page; `standalone` in an Incognito
    /// or Blank Window, or a space that stands alone. One in front of the page (a plain click on a target=_blank link,
    /// window.open from a click, ⇧⌘-click) goes right below its source, after the tabs that source opened before, as
    /// Arc puts every tab a page opens (#1106: it went where new tabs go, the top of Today; Arc 1.175 measured 3 Dec
    /// 2026). One behind the page goes there too only with "Open background tabs below the current tab" on (#532).
    /// `pinnedFolderLinks`: Settings ▸ Links ▸ "Keep links in pinned folders" tries the source's pinned folder first.
    public static func popupSlots(background: Bool, backgroundTabsBelowCurrent: Bool, standalone: Bool,
                                  pinnedFolderLinks: Bool = false) -> [PopupSlot] {
        var slots: [PopupSlot] = pinnedFolderLinks && !standalone ? [.pinnedFolder] : []
        if background {
            if !standalone { slots.append(.linkGroup) }
            if backgroundTabsBelowCurrent { slots.append(.belowSource(afterEarlierLinks: true)) }
        } else {
            slots.append(.belowSource(afterEarlierLinks: true))
        }
        if !standalone { slots.append(.sourcesTabGroup) }
        return slots
    }

    /// The slots to try for the tab a Peek's Expand makes (PeekExpand.newTab), when the Peek came from a tab in the space
    /// it opens in: a page's tab in front of it (`popupSlots`), so it lands right below the tab the Peek came from, after
    /// the tabs that one opened before, as in Arc (#2201). "Open background tabs below the current tab" doesn't change it:
    /// the expanded page is in front, like a target=_blank link's tab (#1106). Before, it went where new tabs go.
    public static func peekExpandSlots(standalone: Bool, pinnedFolderLinks: Bool) -> [PopupSlot] {
        popupSlots(background: false, backgroundTabsBelowCurrent: false, standalone: standalone, pinnedFolderLinks: pinnedFolderLinks)
    }

    /// The slots to try for a link's tab that Cra opens itself (BrowserManager.openLinkTab). A link that a page on Safari's
    /// engine opens in a new tab (`pagesNewTab`: a ⌘-click, a middle click, a ⇧⌘- or ⇧-click, a target=_blank link) is a
    /// page's new tab, which a Chromium page makes itself: it tries the same slots (`popupSlots`), so a ⌘-click from a tab in
    /// a group goes where new tabs go in that group on either engine. Before, Safari's engine put it right below its source,
    /// as the page menu puts one. Any other (the page menu's Open Link in New Tab, View Source, a Peek's link, a blocked
    /// pop-up) goes into its ⌘-click group when it opens behind the page, then right below its source: after the tabs that
    /// source opened before with `afterEarlierLinks`, which nil gives with "Open background tabs below the current tab" on
    /// (#532), in front of the page too, as a page's own new tab in front lines up.
    public static func linkTabSlots(pagesNewTab: Bool, background: Bool, backgroundTabsBelowCurrent: Bool, standalone: Bool,
                                    afterEarlierLinks: Bool? = nil, pinnedFolderLinks: Bool = false) -> [PopupSlot] {
        if pagesNewTab {
            return popupSlots(background: background, backgroundTabsBelowCurrent: backgroundTabsBelowCurrent, standalone: standalone,
                              pinnedFolderLinks: pinnedFolderLinks)
        }
        let below = PopupSlot.belowSource(afterEarlierLinks: afterEarlierLinks ?? backgroundTabsBelowCurrent)
        let first: [PopupSlot] = pinnedFolderLinks && !standalone ? [.pinnedFolder] : []
        return first + (background && !standalone ? [.linkGroup, below] : [below])
    }
}
