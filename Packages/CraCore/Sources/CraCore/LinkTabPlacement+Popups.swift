/// LinkTabPlacement's order for a page's new tab that Chromium makes, in a file of its own so the BrowserManager harness
/// (Tests/test-browser-manager.sh) builds it without the sidebar model.
extension LinkTabPlacement {
    /// Where a page's new tab that Chromium makes (a target=_blank link, window.open, a ⌘-click or middle click) can go,
    /// in the order to try: the first one that gives a slot wins, and with none it goes where new tabs go.
    public enum PopupSlot: Equatable, Sendable {
        /// Settings ▸ Links ▸ "Group links you ⌘-click" (LinkGroupFolder).
        case linkGroup
        /// Right below the source tab (`belowSource`).
        case belowSource(afterEarlierLinks: Bool)
        /// Where new tabs go in the source's Tidy Tabs group (`inTabGroup`), or with "Open folders on cards" on where
        /// new tabs go in the source's group in Today (`inGroup`).
        case sourcesTabGroup
    }

    /// The slots to try for a page's new tab: `background` when it opens behind the page; `standalone` in an Incognito
    /// or Blank Window, or a space that stands alone. One in front of the page (a plain click on a target=_blank link,
    /// window.open from a click, ⇧⌘-click) goes right below its source, after the tabs that source opened before, as
    /// Arc puts every tab a page opens (#1106: it went where new tabs go, the top of Today; Arc 1.175 measured 3 Dec
    /// 2026). One behind the page goes there too only with "Open background tabs below the current tab" on (#532).
    public static func popupSlots(background: Bool, backgroundTabsBelowCurrent: Bool, standalone: Bool) -> [PopupSlot] {
        var slots: [PopupSlot] = []
        if background {
            if !standalone { slots.append(.linkGroup) }
            if backgroundTabsBelowCurrent { slots.append(.belowSource(afterEarlierLinks: true)) }
        } else {
            slots.append(.belowSource(afterEarlierLinks: true))
        }
        if !standalone { slots.append(.sourcesTabGroup) }
        return slots
    }
}
