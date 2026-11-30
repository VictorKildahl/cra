/// When the space's header (its name and menu at the top of the tab list) and the space icons at the bottom of
/// the sidebar show.
///
/// Arc's single-space mode (Hide Space Header on the space's menu, `showSpaceHeaderOnSingleSpace`): with one
/// space, the header and the lone icon go. Settings ▸ Tabs ▸ Space header (`showSpaceHeader`, SherpaScott on
/// Discord, 30 Nov 2026; not in Arc): off, the header goes with any number of spaces, so the tabs start right
/// under the favorites, while the icons stay, since they are how you change space. A Blank Window keeps its
/// header: it has no space of its own to name, and its header says so.
public struct SpaceHeaderVisibility: Equatable, Sendable {
    public var showSpaceHeader: Bool
    public var showOnSingleSpace: Bool
    public var spaceCount: Int

    public init(showSpaceHeader: Bool, showOnSingleSpace: Bool, spaceCount: Int) {
        self.showSpaceHeader = showSpaceHeader
        self.showOnSingleSpace = showOnSingleSpace
        self.spaceCount = spaceCount
    }

    public init(_ settings: AppSettings, spaceCount: Int) {
        self.init(showSpaceHeader: settings.showSpaceHeader, showOnSingleSpace: settings.showSpaceHeaderOnSingleSpace,
                  spaceCount: spaceCount)
    }

    /// Arc's single-space mode is on.
    public var singleSpaceMode: Bool { !showOnSingleSpace && spaceCount == 1 }

    /// The header at the top of a space's list is hidden (never in a Blank Window).
    public func hidesHeader(standalone: Bool) -> Bool {
        !standalone && (!showSpaceHeader || singleSpaceMode)
    }

    /// The space icons at the bottom of the sidebar are hidden: only in Arc's single-space mode.
    public func hidesSpaceIcons(standalone: Bool) -> Bool {
        !standalone && singleSpaceMode
    }

    /// Which switch "Show Space Header" on the tab list's menu turns back on: the Settings one when it is off,
    /// else Arc's single-space one.
    public enum ShowAction: Equatable, Sendable { case showSpaceHeader, showOnSingleSpace }
    public var showAction: ShowAction { showSpaceHeader ? .showOnSingleSpace : .showSpaceHeader }
}
