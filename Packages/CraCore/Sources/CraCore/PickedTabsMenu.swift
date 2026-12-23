import Foundation

/// The sidebar's menu for several tabs picked with ⌘/⇧-click (GitHub #356), row for row as Arc
/// draws it. Read over Accessibility in Arc 1.17x on 11 Nov 2026 with Today tabs, a pinned tab and
/// an Easel among the picks (the issue's screenshot was an older Arc, with Copy URLs ⇧⌘C first):
///
///     Tabs                                An Easel among them
///     Copy Links, Share 2 Items…          Copy Links, Share 3 Items…
///     ──                                  ──
///     Change Icon… (dimmed), Mute         Open in Split View, Move to ▸, New Folder with 3 Items
///     ──                                  ──
///     Open in Split View, Duplicate,      Archive Items
///     Move to ▸, New Folder with 2 Items
///     ──
///     Archive Tabs, Archive Tabs Below (dimmed; only on a Today row)
///
/// A pinned pick changes nothing but Archive Tabs Below, which shows only when the row clicked is
/// in Today; Archive Tabs archives the pinned picks too, without asking. With five or more picks
/// Open in Split View stays, dimmed. Move to ▸ lists the spaces, the picks' own one checked, then
/// New Space…. Mute is dimmed with nothing playing and acts once a pick plays sound; after it the
/// row says Unmute (Arc, 12 Nov 2026, a tab playing a tone). Share 2 Items… copies a link anyone
/// can open: Arc first asks ("Send this Folder to anyone, on any browser", Copy Link to Folder),
/// keeps the folder on arc.net and says "Copied Folder URL"; Cra's link carries it after its #
/// (FolderShareLink.picked). Copy Links copies what ⇧⌘C does with tabs picked, every link one per
/// line (#322). Rows are identifiers; `title` names them.
///
/// A folder among the picks (#1972; Arc 1.178.1, read over AX on 18 Dec 2026 with two pinned tabs and two closed
/// folders picked, the same menu on a folder's row and a tab's): Copy Links, Share 4 Items… | Open in Split View
/// (dimmed), Move to ▸, New Folder with 4 Items | Delete. Delete deletes the folders, archiving their tabs, as Delete
/// Folder does, and archives the tabs.
public enum PickedTabsMenu {
    public static let sections: [[String]] = [
        ["copyLinks", "share"],
        ["changeIcon", "mute"],
        ["openInSplitView", "duplicate", "moveTo", "newFolder"],
        ["archive", "archiveBelow"],
    ]

    /// A split holds at most four panes (Arc's); past that Open in Split View is dimmed. With
    /// "More than four panes in a split" on, `Picks.paneLimit` is eight (#498).
    public static let maxPanes = SplitPaneLimit.arc

    /// What the menu is opened on.
    public struct Picks: Equatable, Sendable {
        public var count: Int
        /// Whether an Easel is among the picks: Arc then leaves out the tab-only rows.
        public var anyEasel: Bool
        /// Whether the row right-clicked is in Today (Archive Tabs Below shows only there).
        public var clickedInToday: Bool
        /// Whether every pick is muted already, so the row unmutes them.
        public var allMuted: Bool
        /// Whether a pick plays sound or is muted, so Mute has something to do.
        public var anySound: Bool
        /// Whether a pick is in a split already (a split doesn't nest).
        public var anyInSplit: Bool
        /// The most panes a split holds (`SplitPaneLimit`).
        public var paneLimit: Int
        /// Settings ▸ Tabs ▸ "Open folders on cards": the row that makes Arc's folder makes Dia's group
        /// (`TabGroupEdits.newGroup(with:)`) and says so.
        public var cards: Bool
        /// Whether a folder is among the picks (#1972): Arc leaves out the tab-only rows, dims Open in Split View and
        /// ends in Delete.
        public var anyFolder: Bool

        public init(count: Int, anyEasel: Bool = false, clickedInToday: Bool = true, allMuted: Bool = false,
                    anySound: Bool = false, anyInSplit: Bool = false, paneLimit: Int = PickedTabsMenu.maxPanes,
                    cards: Bool = false, anyFolder: Bool = false) {
            self.count = count
            self.anyEasel = anyEasel
            self.clickedInToday = clickedInToday
            self.allMuted = allMuted
            self.anySound = anySound
            self.anyInSplit = anyInSplit
            self.paneLimit = paneLimit
            self.cards = cards
            self.anyFolder = anyFolder
        }
    }

    public static func shows(_ id: String, for picks: Picks) -> Bool {
        switch id {
        case "changeIcon", "mute", "duplicate": !picks.anyEasel && !picks.anyFolder
        case "archiveBelow": !picks.anyEasel && !picks.anyFolder && picks.clickedInToday
        case "openInSplitView": picks.anyFolder || picks.count >= 2 && !picks.anyInSplit
        default: true
        }
    }

    /// Arc dims Change Icon… and Archive Tabs Below for several tabs, Open in Split View past four
    /// panes or with a folder picked, and Mute with nothing to mute.
    public static func isEnabled(_ id: String, for picks: Picks) -> Bool {
        switch id {
        case "changeIcon", "archiveBelow": false
        case "openInSplitView": !picks.anyFolder && picks.count <= picks.paneLimit
        case "mute": picks.anySound || picks.allMuted
        default: true
        }
    }

    public static func title(_ id: String, for picks: Picks) -> String {
        let n = picks.count
        return switch id {
        case "copyLinks": L10n.tr("Copy Links")
        case "share": L10n.plural("Share %lld Items…", one: "Share %lld Item…", n)
        case "changeIcon": L10n.tr("Change Icon…")
        case "mute": picks.allMuted ? L10n.tr("Unmute") : L10n.tr("Mute")
        case "openInSplitView": L10n.tr("Open in Split View")
        case "duplicate": L10n.tr("Duplicate")
        case "moveTo": L10n.tr("Move to")
        case "newFolder":
            if picks.cards {
                picks.anyEasel || picks.anyFolder ? L10n.plural("New Group with %lld Items", one: "New Group with %lld Item", n)
                    : L10n.plural("New Group with %lld Tabs", one: "New Group with %lld Tab", n)
            } else {
                L10n.plural("New Folder with %lld Items", one: "New Folder with %lld Item", n)
            }
        case "archive": picks.anyFolder ? L10n.tr("Delete") : picks.anyEasel ? L10n.tr("Archive Items") : L10n.tr("Archive Tabs")
        case "archiveBelow": L10n.tr("Archive Tabs Below")
        default: id
        }
    }

    /// The rows that show, in sections, as the menu draws them.
    public static func shown(for picks: Picks) -> [[String]] {
        sections.map { $0.filter { shows($0, for: picks) } }.filter { !$0.isEmpty }
    }

    /// The order Move to ▸ (a space, or New Space…) moves the picks in, one at a time, so they keep their sidebar order
    /// there. Each pinned pick joins the end of the space's Pinned, so they go top first; each Today pick goes to the top
    /// of its Today (SidebarStore.moveTabs), so they go bottom first. Cra moved every pick top first, and the Today picks
    /// landed in reverse. `picks`: in sidebar order.
    public static func moveOrder(_ picks: [(id: UUID, pinned: Bool)]) -> [UUID] {
        picks.filter(\.pinned).map(\.id) + picks.filter { !$0.pinned }.reversed().map(\.id)
    }
}
