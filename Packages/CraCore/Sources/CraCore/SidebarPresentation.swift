import Foundation

/// How a window presents its sidebar, worked out from what the window shows each time and never stored.
///
/// Arc holds a hidden sidebar open while the window has no tab: it stays out over the empty window,
/// and neither the pointer moving away nor another app coming to the front sends it in. The sidebar
/// button still docks it and detaches it again, and selecting a tab ends the hold. GitHub #483 (the
/// reporter's recording of Arc), and Arc observed on 17 Nov 2026. Another reason to hold the sidebar
/// out is one more fact here.
///
/// Only a blank window holds it: with New tab opens ▸ Home Page the window with no tab shows the home page, and the
/// sidebar hides there as over a page (GitHub #1569).
///
/// Toggle Sidebar (⌘S) always hides it: hidden that way in a window with no tab, it goes in as over a page instead of
/// coming straight back out, which read as ⌘S doing nothing (GitHub #2297). The hold stays for the window becoming
/// empty: the last tab closing, a space with nothing selected, a relaunch.
public struct SidebarPresentation: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// Beside the page.
        case docked
        /// Out of sight: the window's edge brings it out over the page, and it goes when the pointer does.
        case hidden
        /// Out over the window and kept there.
        case heldOpen
    }

    public let mode: Mode
    /// Whether a floating sidebar that is out may go on its own: the pointer moving away, or another app
    /// coming to the front. The sidebar button and the window's own actions don't ask.
    public let mayRetract: Bool

    /// - Parameters:
    ///   - sidebarVisible: the window's saved choice, docked or hidden (`WindowSession.sidebarVisible`).
    ///   - hasSelectedTab: the window's focused space has a tab selected.
    ///   - folderPreviewOpen: a folder's preview is open beside the sidebar, which still belongs to it.
    ///   - pageFullscreen: a page is in element full screen (a video). The docked sidebar is out of sight
    ///     then, and the window's edge brings it out over the page (`FloatingSidebarGeometry.mayReveal`, #315).
    ///   - homePageFillsWindow: the window with no tab shows the home page (`HomePage.fillsEmptyWindow`), so it isn't
    ///     blank (#1569).
    ///   - hiddenByToggle: Toggle Sidebar hid it while the window had no tab, and the window has had none since (#2297).
    public init(sidebarVisible: Bool, hasSelectedTab: Bool, folderPreviewOpen: Bool = false, pageFullscreen: Bool = false,
                homePageFillsWindow: Bool = false, hiddenByToggle: Bool = false) {
        // A page in full screen has a tab, so it is never the empty window held open.
        mode = pageFullscreen ? .hidden : sidebarVisible ? .docked
            : hasSelectedTab || homePageFillsWindow || hiddenByToggle ? .hidden : .heldOpen
        mayRetract = mode != .heldOpen && !folderPreviewOpen
    }
}

/// What Toggle Sidebar (⌘S, the sidebar button) does in a window.
///
/// Over a page in full screen (a video) the docked sidebar is out of sight, so docking or hiding it changed
/// nothing that showed: ⌘S did nothing there, where Arc brings the sidebar out over the video (GitHub #1171).
/// There it slides the floating sidebar out over the page, held as a ⌃Space reveal is
/// (`FloatingSidebarKeepOut.revealHold`), and a second ⌘S slides it back. The window's saved choice stays, so
/// leaving full screen shows the sidebar as it was.
public enum SidebarToggle: Equatable, Sendable {
    /// Dock or hide the sidebar, saved for the window and for new windows (#644).
    case choose(visible: Bool)
    /// Slide the floating sidebar out over the full-screen page, or back.
    case slideOver(out: Bool)

    /// - Parameters:
    ///   - sidebarVisible: the window's saved choice (`WindowSession.sidebarVisible`).
    ///   - pageFullscreen: a page is in element full screen.
    ///   - floatingOut: the floating sidebar is out over the window now.
    public init(sidebarVisible: Bool, pageFullscreen: Bool, floatingOut: Bool) {
        self = pageFullscreen ? .slideOver(out: !floatingOut) : .choose(visible: !sidebarVisible)
    }

    /// Whether the press brings a sidebar into sight: the menu row reads Show Sidebar then, Hide Sidebar otherwise.
    public var shows: Bool {
        switch self {
        case .choose(let visible): visible
        case .slideOver(let out): out
        }
    }
}
