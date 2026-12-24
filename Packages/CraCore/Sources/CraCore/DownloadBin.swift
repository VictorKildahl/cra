import CoreGraphics

/// The download indicator over the sidebar's Library button (Arc 1.175's DownloadProgressBadge in BaseHomeComponents,
/// #1172). Measured on the reporter's recording of Arc (2x, a 5 GB download, a light space): while the download runs
/// Arc shows the badge alone where the file lands later, a pale disc (#E5E9FC) about 19 pt across under a 2 pt ring
/// in Arc's blue (#2A2EFF) on a faint track of the same blue, with a blue ↓ inside; the same on the Library's dark
/// Downloads page, where it stands in a running download's row for the file's picture. Cra drew the file's white
/// document on the bin with a 16 pt grey ring on its corner, and the file type's icon in the row.
///
/// A click anywhere on the indicator opens Library ▸ Downloads. Cra's file opened a Finder window, which Arc's
/// indicator never does.
public enum DownloadBin {
    public static let badgeSize: CGFloat = 20
    /// The same badge standing in for a running download's picture on Library ▸ Downloads, about 24 pt there.
    public static let rowBadgeSize: CGFloat = 24
    public static let ringWidth: CGFloat = 2
    /// The ring, its track (faint) and the arrow.
    public static let ink = RGB(0x2A / 255.0, 0x2E / 255.0, 0xFF / 255.0)
    public static let disc = RGB(0xE5 / 255.0, 0xE9 / 255.0, 0xFC / 255.0)
    public static let trackOpacity: CGFloat = 0.3

    /// Where hovering the Library button opens the downloads list, in the button's coordinates (#1718): the button, and
    /// the bin hanging over its corner once the bin has a file, as a click there opens the Library (#491). Without a file
    /// the bin's part over the next button leaves that button alone. One rectangle, for the button's tracking area.
    public static func hoverArea(button: CGRect, bin: CGRect?, binHasFile: Bool) -> CGRect {
        guard binHasFile, let bin, !bin.isEmpty else { return button }
        return button.union(bin)
    }

    /// The file shows on the bin once its download has stopped running; until then the badge stands in its place.
    public static func showsFile(running: Bool) -> Bool { !running }

    /// Not while the downloads list is open, with a row for the download there or not (#1747).
    public static func showsOverButton(listOpen: Bool) -> Bool { !listOpen }

    /// Whether the badge marks a download that finished with a check before it goes. Arc's doesn't (#1747): the badge
    /// fades as the file lands on the bin, finished or not. Cra popped a check in for 1.2 s.
    public static func marksFinish(finished: Bool) -> Bool { false }

    /// Arc's download animation, the bin and the download's row in the downloads list, for a download that has just
    /// started. With "Ask Where to Save Each File" they wait for the save panel's answer: a download with no file name
    /// yet is still asking (Chromium reports it before the panel opens), and one cancelled there never gets a name.
    /// Cra threw the file at the Library button while the panel was open and left it after Cancel (#1645), and kept a
    /// "Cancelled" row for it, where Arc and Chrome's own list show nothing. A profile that doesn't ask has nothing to
    /// wait for.
    public static func flies(asksWhereToSave: Bool, hasFileName: Bool) -> Bool { hasFileName || !asksWhereToSave }

    /// Hide from Arc on a row takes the bin away with it when the row is the bin's download: the running or
    /// cancelled one by its id, the finished file by its path (#1172). Cra left the bin, a cancelled
    /// download's file icon, for the 30 s it stays after a download ends, with nothing in the list behind it.
    public static func hidingTakesBin(_ hidden: DownloadList.Listed, binID: UInt32, binPath: String) -> Bool {
        switch hidden {
        case .live(let l): return l.id == binID
        case .finished(let e): return !binPath.isEmpty && e.path == binPath
        }
    }

    /// Whether the download glyph flies at a window's Library button (DownloadFlight): only at a window on the Space in
    /// front with its Library button shown. A Little Window's downloads land on the main window's button; with that
    /// window full screen on another Space (still visible to AppKit), the flight's panel, a child window of it, switched
    /// to that Space and back while Cra was active: the first download from each new Little Window (#1459, Sztaba's
    /// video on 0.1.71). The file still lands on the button; only the throw is left out.
    ///
    /// A download that an address started (typed, or opened from another app) wasn't clicked anywhere, so nothing is
    /// thrown from the pointer; the badge just lands (#1747).
    public static func flies(windowVisible: Bool, onActiveSpace: Bool, libraryShown: Bool, openedByAddress: Bool = false) -> Bool {
        windowVisible && onActiveSpace && libraryShown && !openedByAddress
    }

    /// The Library page a click on the button opens: Downloads while the bin is up, else the page last shown.
    public static func page(binShown: Bool, last: LibraryPage) -> LibraryPage { binShown ? .downloads : last }
}
