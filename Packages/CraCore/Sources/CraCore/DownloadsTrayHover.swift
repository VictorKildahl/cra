import CoreGraphics

/// Where the pointer keeps the downloads list open. The list stands at the bottom of the tab list
/// and opens from a hover on the Library button in the dock below it, but the now-playing cards and
/// the What's New banner can stand between the two. A pointer crossing them on its way up to a
/// download left the button and hadn't reached the list, so the list closed under it (GitHub #575).
/// While the list is open, the column from its rows down to the Library button counts as the list.
///
/// Points and rects are in the sidebar column's flipped space (y grows downwards).
public enum DownloadsTrayHover {
    /// The list's hover area: its rows, and while it is open the column below them down to the top
    /// of the Library button. A button reaching up into the list adds nothing.
    public static func area(list: CGRect, buttonTop: CGFloat, open: Bool) -> CGRect {
        guard open, buttonTop > list.maxY else { return list }
        return CGRect(x: list.minX, y: list.minY, width: list.width, height: buttonTop - list.minY)
    }

    /// Whether the pointer at `point` keeps the list open (or, closed, is over its rows).
    public static func holds(_ point: CGPoint, list: CGRect, buttonTop: CGFloat, open: Bool) -> Bool {
        let a = area(list: list, buttonTop: buttonTop, open: open)
        return point.x >= a.minX && point.x < a.maxX && point.y >= a.minY && point.y < a.maxY
    }
}

/// Whether hovering the now-playing cards opens them (to the tab's title and the close button). They
/// grow up over the bottom of the tab list, where the downloads list stands: with that list open, the
/// pointer crossing the cards is on its way to a download (#575), and the cards stay as they rest.
public enum NowPlayingHover {
    public static func opens(overCards: Bool, cards: Int, downloadsListOpen: Bool) -> Bool {
        overCards && cards > 0 && !downloadsListOpen
    }
}

/// How a download in the list looks under the pointer (GitHub #896). It looked the same whatever the
/// pointer did, so it didn't look like something to pick, where the sidebar's tabs and Library ▸
/// Downloads' rows get the space's hover fill. Under the pointer a row gets that fill; pressed (to open
/// it, or dragged out) a file's row gets the selected tab's fill until the release or the drag's end.
/// A running, failed or cancelled download has nothing to open or drag, so it only hovers.
public enum DownloadsTrayRow {
    public enum Fill: Equatable, Sendable { case none, hover, pressed }

    /// The card reaches this far above and below the thumbnail, as the row's click area does, and
    /// stands this far in from the column's sides: 4 pt round the thumbnail, which is 8 pt in.
    public static let pad: CGFloat = 4
    /// Library ▸ Downloads' card corners.
    public static let corner: CGFloat = 10

    public static func height(thumbnail: CGFloat) -> CGFloat { thumbnail + 2 * pad }

    public static func fill(open: Bool, hovered: Bool, pressed: Bool, canOpen: Bool) -> Fill {
        guard open else { return .none }
        if pressed, canOpen { return .pressed }
        return hovered || pressed ? .hover : .none
    }

    /// What stands in a row's picture (#1747). Arc's running download shows the Library button's progress badge
    /// there (a pale disc under its blue ring, about 24 pt), a cancelled or failed one nothing, and a file its
    /// picture. Cra showed the file type's icon on running, cancelled and failed rows alike.
    public enum Picture: Equatable, Sendable { case file, badge, none }

    public static func picture(finished: Bool, running: Bool) -> Picture {
        finished ? .file : running ? .badge : .none
    }

    /// Arc's ✕ on a running download's row, which cancels it (#1747): a 10 pt cross in the age line's grey,
    /// centred on the row, in a 24 pt box whose right edge is 5 pt inside the card's. The box takes the hover
    /// fill while the row is hovered. Cancelled and failed rows have none. Measured on the reporter's Arc
    /// recording (15 Dec 2026), 1x.
    public static func showsCancel(running: Bool) -> Bool { running }
    public static let cancelBox: CGFloat = 24
    public static let cancelGlyph: CGFloat = 10
    public static let cancelInset: CGFloat = 5
    public static let cancelCorner: CGFloat = 6
}

/// Where Arc's Library button list stands, and what it covers (GitHub #1747). Cra listed five downloads
/// and stood them above the now-playing cards and the update banner, which stayed in view under the
/// list. Arc lists the four newest, at the bottom of the column's list area as it is with no cards and
/// no banner, and while the list is open its shade covers everything above the Library button: the
/// cards and the banner go with the tab list. Measured on the reporter's Arc recording (15 Dec 2026):
/// the last of four rows ends where the bare list area does, over the player and "New Arc Version
/// Available", neither of which shows until the list closes.
///
/// Values are in the sidebar column's flipped space (y grows downwards).
public enum DownloadsTrayPlacement {
    /// How many downloads the list shows.
    public static let rows = 4
    /// The list area ends this far above the dock.
    public static let gapAboveDock: Double = 8

    /// The bottom of the list: the list area's, whatever cards or banner stand above the dock.
    public static func listBottom(dockTop: Double, playerHeight: Double, bannerHeight: Double) -> Double {
        dockTop - gapAboveDock
    }

    /// Whether the now-playing cards and the update banner show: not while the list covers them.
    public static func showsBelowList(listOpen: Bool) -> Bool { !listOpen }
}
