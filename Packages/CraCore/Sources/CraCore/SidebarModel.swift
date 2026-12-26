import Foundation

// Cra's sidebar model. Shape follows what Arc persists in StorableSidebar.json
// (see docs/arc-reverse-engineering.md): spaces own a favorites, a pinned and a
// "today" container, tabs/folders are items in a tree keyed by id with explicit
// child ordering. Unlike Arc, favorites are not shared between spaces unless
// AppSettings.sharedFavorites is on (FavoritesSharing).

public typealias ItemID = UUID

public enum ContainerKind: Codable, Equatable, Hashable {
    case favorites(spaceID: UUID)
    case pinned(spaceID: UUID)
    case today(spaceID: UUID)

    public var spaceID: UUID {
        switch self {
        case .favorites(let id), .pinned(let id), .today(let id): return id
        }
    }

    /// Stands in for the space of a favorites container no one space owns: a profile's
    /// shared list (#154, `SidebarDocument.profileFavorites`), or the one every space shared
    /// in files from before favorites became per space, which SidebarStore splits up on load.
    public static let sharedFavoritesSpaceID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private enum CodingKeys: String, CodingKey { case favorites, pinned, today }
    private enum SpaceKeys: String, CodingKey { case spaceID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = c.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "No container kind"))
        }
        let s = try c.nestedContainer(keyedBy: SpaceKeys.self, forKey: key)
        switch key {
        case .favorites: self = .favorites(spaceID: try s.decodeIfPresent(UUID.self, forKey: .spaceID) ?? Self.sharedFavoritesSpaceID)
        case .pinned: self = .pinned(spaceID: try s.decode(UUID.self, forKey: .spaceID))
        case .today: self = .today(spaceID: try s.decode(UUID.self, forKey: .spaceID))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let key: CodingKeys
        switch self {
        case .favorites: key = .favorites
        case .pinned: key = .pinned
        case .today: key = .today
        }
        var s = c.nestedContainer(keyedBy: SpaceKeys.self, forKey: key)
        try s.encode(spaceID, forKey: .spaceID)
    }
}

public struct TabData: Codable, Equatable {
    /// Where the tab currently is. Restored on relaunch.
    public var url: String
    /// The "home" of the tab. For pinned tabs this is what reset returns to;
    /// for today tabs it is just the URL the tab was created with.
    public var savedURL: String
    /// Last known page title.
    public var savedTitle: String
    public var muted: Bool = false
    public var timeLastActiveAt: Date?
    public var activeTabBeforeCreationID: UUID?
    /// The tab a link opened this one from (Arc: referrerID). Back with no page behind closes this
    /// tab and shows that one (BackToReferrer, #273). Saved, as the page's history is (PageHistory).
    public var referrerID: UUID?
    /// Favicon cache key: the host, then the page's own icon once it loads (FaviconKey, #211).
    public var faviconKey: String?
    /// Favicon cache key of an image the user picked; wins over the site's favicon.
    public var customIconKey: String?
    /// Favorite tile background as "#RRGGBB". nil is the theme's tile fill.
    public var tileColor: String?
    /// The live folder item this tab shows (Arc: liveItemID.url), e.g. a pull request URL.
    public var liveItemURL: String?
    /// Line under the title that the live folder writes (a pull request's author).
    public var liveSubtitle: String?
    /// When its pull request left the live folder's results; the tab goes after a grace period.
    public var liveGoneAt: Date?
    /// The page's toolbar colour as last reported (TabRuntime.themeColor). A slept or restored
    /// tab's toolbar keeps it while the page loads again, as Arc's does.
    public var themeColor: String?
    /// A pinned tab's own page title (Arc: resetTabTitle), last reported while the tab was on it.
    /// Going back to the pinned page shows it again before the page loads (GitHub #139).
    public var homeTitle: String?
    /// The tab container its pages load in (TabContainer, #1535); nil loads them in the space's profile.
    public var containerID: UUID?

    public var iconKey: String? { customIconKey ?? faviconKey }

    /// A title the page reported. On a pinned tab's own page it is also the home's name.
    public mutating func noteTitle(_ title: String, pinned: Bool) {
        savedTitle = title
        if pinned, url == savedURL, !title.isEmpty { homeTitle = title }
    }

    /// The current page becomes the home (pinning it, Replace Pinned URL with Current).
    public mutating func makeCurrentPageHome() {
        savedURL = url
        homeTitle = savedTitle.isEmpty ? nil : savedTitle
    }

    /// Back to the pinned page (Arc: resetTab): its name and favicon come back with it, not the
    /// last page's. A home whose title was never seen keeps the last one until its page reports.
    public mutating func returnHome() {
        guard url != savedURL else { return }
        url = savedURL
        if let homeTitle { savedTitle = homeTitle }
        faviconKey = FaviconKey.key(after: faviconKey, goingTo: savedURL)
    }

    public init(url: String, title: String = "") {
        self.url = url
        self.savedURL = url
        self.savedTitle = title
        self.faviconKey = URL(string: url)?.host
    }

    /// The line under the tab's title in the sidebar. Arc 1.171 (TabCellState.subtitle) has only
    /// two: the host and port of a site in developer mode (GitHub #88), else a live folder pull
    /// request's author. A pinned tab that left its page shows Arc's slash, never its host (#139).
    /// A plugin's live tab (a Jira issue's status, a feed item's author) shows its line while the
    /// tab is on its item, whatever the host; a GitHub author also shows on the rest of github.com.
    public func sidebarSubtitle(developerMode: Bool) -> String? {
        if developerMode, let u = URL(string: url), let host = u.host?.replacingOccurrences(of: "www.", with: "") {
            return u.port.map { "\(host):\($0)" } ?? host
        }
        let onLiveItem = liveItemURL.map { LiveItemPage.shows(url, item: $0) } ?? false
        if let liveSubtitle, onLiveItem || URL(string: url)?.host == "github.com" { return liveSubtitle }
        return nil
    }
}

/// Arc's SidebarSplitViewData: a split is a sidebar item whose children are
/// the pane tabs (in pane order). Widths are stored as factors per child.
public struct SplitData: Codable, Equatable {
    public var widthFactors: [UUID: Double] = [:]
    public var orientation: SplitOrientation = .horizontal
    /// The pane that has keyboard focus (Arc: focusItemID).
    public var focusTabID: UUID?
    public var timeLastActiveAt: Date?
    /// Arc's Change Icon… on a split (customInfo.iconType, #600): an emoji, or an SF Symbol from the
    /// picker's Icon tab. With one, the row shows it and the name (or "N Tabs") instead of the panes.
    public var emoji: String?
    public var symbol: String?
    /// A grid split's column and row sizes (Links ▸ "Show four panes as a grid", Discussion #1050; not
    /// in Arc). Nil until a grid divider is dragged: equal shares. Older Cra skips the key.
    public var grid: SplitGridFactors?
    /// A split whose panes sit in stacks (Links ▸ "Stack panes in a split", not in Arc): its lines and
    /// their panes, with their sizes (`SplitStacks`). Nil for Arc's one row or column. Older Cra skips the key.
    public var stacks: SplitStacks?

    /// The icon as the picker gives it; `.none` clears it. A picture isn't offered for a split.
    public var icon: SpaceIcon {
        get { SpaceIcon(emoji: emoji ?? "", symbol: symbol) }
        set {
            emoji = newValue.emoji.isEmpty ? nil : newValue.emoji
            symbol = newValue.symbol
        }
    }

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        widthFactors = try c.decodeIfPresent([UUID: Double].self, forKey: .widthFactors) ?? [:]
        orientation = try c.decodeIfPresent(SplitOrientation.self, forKey: .orientation) ?? .horizontal
        focusTabID = try c.decodeIfPresent(UUID.self, forKey: .focusTabID)
        timeLastActiveAt = try c.decodeIfPresent(Date.self, forKey: .timeLastActiveAt)
        emoji = try c.decodeIfPresent(String.self, forKey: .emoji)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        grid = try? c.decodeIfPresent(SplitGridFactors.self, forKey: .grid)
        stacks = try? c.decodeIfPresent(SplitStacks.self, forKey: .stacks)
    }
}

public enum SplitOrientation: String, Codable, Sendable {
    /// Panes side by side (Arc's default).
    case horizontal
    /// Panes stacked top to bottom.
    case vertical
}

/// A fixed folder glyph colour, for when the theme's own doesn't read well.
public enum FolderIconStyle: String, Codable, CaseIterable {
    case white, black
}

public enum ItemData: Codable, Equatable {
    case tab(TabData)
    case folder
    case container(ContainerKind)
    case split(SplitData)
}

public struct SidebarItem: Identifiable, Codable, Equatable {
    public var id: UUID
    public var parentID: UUID?
    /// Custom title set by renaming. nil means "use the page title".
    public var title: String?
    public var children: [UUID]
    public var isUnread: Bool
    public var createdAt: Date
    public var data: ItemData
    /// A folder's glyph colour; nil is Auto (it follows the theme).
    public var folderIcon: FolderIconStyle? = nil
    /// The symbol picked with Change Icon… (Arc's folder icon picker). A key of its own, beside
    /// `folderIcon`, so a Cra that predates symbols still reads the file.
    public var folderSymbol: FolderSymbol? = nil
    /// Any SF Symbol picked with Change Icon…'s search (Cra's own, `FolderIconPick`). A key of its own: a Cra that
    /// knows only Arc's 24 glyphs fails the whole file on a `folderSymbol` it can't read, and skips this one (the
    /// folder then has no icon there, and saving drops it).
    public var folderSystemSymbol: String? = nil
    /// An emoji picked with Change Icon… under Settings ▸ Tabs ▸ "More folder icons" (`FolderIconLook`). A key of its own,
    /// as `folderSystemSymbol` is: a Cra from before it reads the folder with no icon, and drops the emoji when it saves.
    public var folderEmoji: String? = nil
    /// Under "More folder icons", the folder's icon in the glyph's place (Replace Folder), not inside it (Inside Folder,
    /// Arc's). Saved only when set.
    public var folderIconReplaces: Bool? = nil
    /// Set on a folder that fills itself (Arc: list.automaticLiveFolderData).
    public var liveFolder: LiveFolderData? = nil
    /// A Today folder shown as a group header, as Tidy Tabs makes them (Arc: SidebarItemData.tabGroup,
    /// its title in `title`). Kept on a folder so a Cra that predates groups still reads the file.
    public var tabGroup: Bool? = nil
    /// A folder ⌘-clicked links made (Settings ▸ Links ▸ "Group links you ⌘-click", after Dia, `LinkGroupFolder`): it
    /// goes away by itself when one tab is left in it, and renaming it keeps it for good. Saved only when set, so a
    /// Cra that predates it reads the folder as a plain one.
    public var linkGroup: Bool? = nil
    /// The pinned tab or favorite whose ⌘-clicked links a link group holds (#999): it stays where it is, so its later
    /// links find their group by this. nil for a group a Today tab started (that tab is in it). Saved only when set.
    public var linkGroupSource: UUID? = nil
    /// A group's color on Open folders on cards (`GroupColor`), picked at the top of its menu: one of Dia's 8 by name, or
    /// a custom color as its Display P3 hex. Saved only when set, so a Cra that predates it reads the folder as a plain
    /// one; none inherits the nearest group around it that has one, or is neutral (`GroupColor.drawn`).
    public var groupColor: GroupColor? = nil
    /// A tab's row tint is independent of the card around it.
    public var tabColor: GroupColor? = nil
    /// The icon picked in a group's Change Icon… on Open folders on cards (`GroupIcon`): a favicon cache
    /// key, as a tab's `customIconKey` is. Saved only when set, so a Cra that predates it reads the folder as a plain one.
    public var groupIconKey: String? = nil
    /// Arc's folder glyph picked in a group's Change Icon… on Open folders on cards (#1426): the logo `GroupIcon` gives a
    /// group is only where it starts, and this takes it back to the folder that opens and closes. Saved only when true,
    /// so a Cra that predates it reads the folder as one that shows its first tab's logo.
    public var groupShowsFolder: Bool? = nil
    /// The id of the extension that made the group with chrome.tabs.group (`EngineTabGroup`), whose icon the group shows
    /// on Open folders on cards (`GroupIcon`). Saved only when set, so a Cra that predates it reads the folder as a plain
    /// one; a copy the person makes with Duplicate has none.
    public var groupMaker: String? = nil
    /// The title of the engine's error page, the failed page's host, while a tab shows it (ErrorPageTitle). The row
    /// shows it, as Arc's does. Never saved: sidebar.json keeps the title of the last page that loaded.
    public var errorPageTitle: String? = nil

    public init(id: UUID, parentID: UUID?, title: String?, children: [UUID], isUnread: Bool, createdAt: Date, data: ItemData,
                folderIcon: FolderIconStyle? = nil, folderSymbol: FolderSymbol? = nil, liveFolder: LiveFolderData? = nil, tabGroup: Bool? = nil) {
        self.id = id
        self.parentID = parentID
        self.title = title
        self.children = children
        self.isUnread = isUnread
        self.createdAt = createdAt
        self.data = data
        self.folderIcon = folderIcon
        self.folderSymbol = folderSymbol
        self.liveFolder = liveFolder
        self.tabGroup = tabGroup
    }

    private enum CodingKeys: String, CodingKey {
        case id, parentID, title, children, isUnread, createdAt, data, folderIcon, folderSymbol, folderSystemSymbol, folderEmoji,
             folderIconReplaces, liveFolder, pluginFolder, tabGroup, linkGroup, linkGroupSource, groupColor, tabColor, groupIconKey,
             groupShowsFolder, groupMaker
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        children = try c.decode([UUID].self, forKey: .children)
        isUnread = try c.decode(Bool.self, forKey: .isUnread)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        data = try c.decode(ItemData.self, forKey: .data)
        folderIcon = try c.decodeIfPresent(FolderIconStyle.self, forKey: .folderIcon)
        folderSymbol = try c.decodeIfPresent(FolderSymbol.self, forKey: .folderSymbol)
        folderSystemSymbol = try c.decodeIfPresent(String.self, forKey: .folderSystemSymbol)
        folderEmoji = try c.decodeIfPresent(String.self, forKey: .folderEmoji)
        folderIconReplaces = try c.decodeIfPresent(Bool.self, forKey: .folderIconReplaces)
        liveFolder = try c.decodeIfPresent(LiveFolderData.self, forKey: .pluginFolder)
            ?? c.decodeIfPresent(LiveFolderData.self, forKey: .liveFolder)
        tabGroup = try c.decodeIfPresent(Bool.self, forKey: .tabGroup)
        linkGroup = try c.decodeIfPresent(Bool.self, forKey: .linkGroup)
        linkGroupSource = try c.decodeIfPresent(UUID.self, forKey: .linkGroupSource)
        // A color a newer Cra adds loads as none, not as a sidebar.json that can't be read.
        groupColor = try c.decodeIfPresent(String.self, forKey: .groupColor).flatMap(GroupColor.init(rawValue:))
        tabColor = try c.decodeIfPresent(String.self, forKey: .tabColor).flatMap(GroupColor.init(rawValue:))
        groupIconKey = try c.decodeIfPresent(String.self, forKey: .groupIconKey)
        groupShowsFolder = try c.decodeIfPresent(Bool.self, forKey: .groupShowsFolder)
        groupMaker = try c.decodeIfPresent(String.self, forKey: .groupMaker)
    }

    /// A folder from a plugin with no GitHub or GitLab source of its own (Jira, an installed plugin)
    /// is saved under `pluginFolder`: Cra 0.1.37 and older fail the whole sidebar.json on a
    /// `liveFolder` source they don't know, and read this key's folder as a plain one with its tabs.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encode(children, forKey: .children)
        try c.encode(isUnread, forKey: .isUnread)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(data, forKey: .data)
        try c.encodeIfPresent(folderIcon, forKey: .folderIcon)
        try c.encodeIfPresent(folderSymbol, forKey: .folderSymbol)
        try c.encodeIfPresent(folderSystemSymbol, forKey: .folderSystemSymbol)
        try c.encodeIfPresent(folderEmoji, forKey: .folderEmoji)
        try c.encodeIfPresent(folderIconReplaces, forKey: .folderIconReplaces)
        try c.encodeIfPresent(liveFolder, forKey: liveFolder?.source == .plugin ? .pluginFolder : .liveFolder)
        try c.encodeIfPresent(tabGroup, forKey: .tabGroup)
        try c.encodeIfPresent(linkGroup, forKey: .linkGroup)
        try c.encodeIfPresent(linkGroupSource, forKey: .linkGroupSource)
        try c.encodeIfPresent(groupColor, forKey: .groupColor)
        try c.encodeIfPresent(tabColor, forKey: .tabColor)
        try c.encodeIfPresent(groupIconKey, forKey: .groupIconKey)
        try c.encodeIfPresent(groupShowsFolder == true ? true : nil, forKey: .groupShowsFolder)
        try c.encodeIfPresent(groupMaker, forKey: .groupMaker)
    }

    public var tab: TabData? {
        if case .tab(let t) = data { return t }
        return nil
    }
    public var isTab: Bool { tab != nil }
    public var isFolder: Bool { if case .folder = data { return true }; return false }
    public var isLiveFolder: Bool { isFolder && liveFolder != nil }
    public var isTabGroup: Bool { isFolder && tabGroup == true }
    public var isLinkGroup: Bool { isFolder && linkGroup == true }
    public var split: SplitData? {
        if case .split(let s) = data { return s }
        return nil
    }
    public var isSplit: Bool { split != nil }
    /// A tab with no page yet: Arc's empty split pane ("Search or Enter URL…").
    public var isEmptyTab: Bool { tab.map { $0.url.isEmpty || $0.url == "about:blank" } ?? false }
    public var container: ContainerKind? {
        if case .container(let c) = data { return c }
        return nil
    }

    /// What the sidebar shows: the custom name wins over the page title (the error page's while it shows),
    /// which wins over the host.
    public var displayTitle: String {
        if let t = title, !t.isEmpty { return t }
        if let tab {
            if isEmptyTab { return L10n.tr("New Tab") }
            if let errorPageTitle, !errorPageTitle.isEmpty { return errorPageTitle }
            if !tab.savedTitle.isEmpty { return tab.savedTitle }
            if let host = URL(string: tab.url)?.host { return host }
            return tab.url
        }
        if isSplit { return L10n.tr("Split View") }
        return L10n.tr("Untitled")
    }

    /// A title the tab's page set. The engine's error page's (ErrorPageTitle) only shows in the row, as in Arc: the
    /// saved title, and a pinned tab's home name, keep the last page's. Any other page's names the tab
    /// (TabData.noteTitle).
    public mutating func notePageTitle(_ title: String, errorPage: Bool, pinned: Bool) {
        guard case .tab(var tab) = data else { return }
        errorPageTitle = errorPage ? title : nil
        guard !errorPage else { return }
        tab.noteTitle(title, pinned: pinned)
        data = .tab(tab)
    }

    public static func split(parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: nil, children: [], isUnread: false,
                    createdAt: Date(), data: .split(SplitData()))
    }

    public static func tab(_ url: String, title: String = "", parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: nil, children: [], isUnread: false,
                    createdAt: Date(), data: .tab(TabData(url: url, title: title)))
    }

    public static func folder(_ name: String, parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: name, children: [], isUnread: false,
                    createdAt: Date(), data: .folder)
    }

    public static func tabGroup(_ name: String, parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: name, children: [], isUnread: false,
                    createdAt: Date(), data: .folder, tabGroup: true)
    }

    public static func container(_ kind: ContainerKind, id: UUID = UUID()) -> SidebarItem {
        SidebarItem(id: id, parentID: nil, title: nil, children: [], isUnread: false,
                    createdAt: Date(), data: .container(kind))
    }
}

public struct Space: Identifiable, Codable, Equatable {
    /// User-entered Space names are short labels. Count Swift Characters so a composed emoji or
    /// non-Latin character consumes one place rather than its UTF-8 byte count.
    public static let maximumTitleLength = 60

    public var id: UUID
    public var title: String {
        didSet { title = Self.limitedTitle(title) }
    }
    public var emoji: String
    public var theme: SpaceTheme
    public var favoritesContainerID: UUID
    public var pinnedContainerID: UUID
    public var todayContainerID: UUID
    public var createdAt: Date
    /// The profile its pages load in (Arc: SpaceModel.profile); nil is the Default profile.
    public var profileID: UUID?
    /// An SF Symbol from the Icon tab of Arc's icon picker, shown instead of `emoji` (then empty).
    public var symbol: String? = nil
    /// A picture the user gave as the space's icon (PNG bytes, already scaled small), shown instead
    /// of `emoji` and `symbol` (then empty). Not in Arc.
    public var iconImage: Data? = nil
    /// Drawn as a template, in the theme's ink as a symbol is (SpaceIconTint); nil draws `iconImage` in its
    /// own colours. Kept beside the picture, so changing the picture (`icon`) clears it.
    public var iconImageTinted: Bool? = nil
    /// The largest `iconImage` a sidebar.json may carry. The app stores a 96 px PNG, at most ~37 KB.
    public static let maxIconImageBytes = 256 * 1024
    /// The Blank Window this space belongs to (Arc: a `standalone` sidebar container keyed by its
    /// window). Such a space is in no window's space list and goes when its window closes (BlankWindow).
    public var standaloneWindowID: UUID? = nil
    /// GitHub #2589, not in Arc: the space a tab was dragged out of into this Blank Window, whose Favorites the window
    /// can show (BlankWindow.shownFavorites). nil for a window that ⌃⌘N opened; missing from sidebar.json then.
    public var tornOffFromSpaceID: UUID? = nil
    /// GitHub #306, not in Arc (one engine per profile there): the Chromium keyword of the engine
    /// the command bar searches in this space; nil searches the profile's default.
    public var searchEngine: String? = nil
    /// #1684, not in Arc: the picture behind the space's home page (HomeBackground); nil draws none, as before.
    public var homeBackground: HomeBackground? = nil
    /// #1920, not in Arc: the space's own sites on its home page (HomeSpaceSites); nil shows the shared row, as before.
    public var homeSites: HomeSpaceSites? = nil
    /// Discussion #1749, not in Arc: the tab container new tabs in this space open in (SpaceContainerRule.newTab); nil opens
    /// them in none, as before. Only a space on Default uses it; missing from sidebar.json until one is picked.
    public var defaultContainerID: UUID? = nil
    /// Discussion #929, not in Arc: the space has a lock (SpaceLock). false once its lock was removed, which sync must tell from
    /// nil: never locked, or written by a Cra that doesn't know locks. Missing from sidebar.json while nil.
    public var locked: Bool? = nil

    public init(id: UUID, title: String, emoji: String, theme: SpaceTheme, favoritesContainerID: UUID, pinnedContainerID: UUID,
                todayContainerID: UUID, createdAt: Date, profileID: UUID? = nil, symbol: String? = nil, standaloneWindowID: UUID? = nil,
                iconImage: Data? = nil) {
        self.id = id
        self.title = Self.limitedTitle(title)
        self.emoji = emoji
        self.theme = theme
        self.favoritesContainerID = favoritesContainerID
        self.pinnedContainerID = pinnedContainerID
        self.todayContainerID = todayContainerID
        self.createdAt = createdAt
        self.profileID = profileID
        self.symbol = symbol
        self.standaloneWindowID = standaloneWindowID
        self.iconImage = iconImage
    }

    public mutating func rename(to title: String) { self.title = Self.limitedTitle(title) }

    public static func limitedTitle(_ title: String) -> String {
        title.count <= maximumTitleLength ? title : String(title.prefix(maximumTitleLength))
    }
}

/// Arc's Profiles: logins, cookies, site storage and Chromium's own data kept apart
/// from the Default profile. Any number of spaces can use one.
public struct BrowserProfile: Identifiable, Codable, Equatable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    /// Chromium's folder for it, next to Default under AppPaths.chromiumCache.
    public var directoryName: String { "Profile \(id.uuidString)" }
}

/// A profile's favorites list (Arc: StorableSidebar.topAppsContainerIDs, profile → container).
public struct ProfileFavorites: Codable, Equatable {
    /// nil is the Default profile.
    public var profileID: UUID?
    public var containerID: UUID

    public init(profileID: UUID?, containerID: UUID) {
        self.profileID = profileID
        self.containerID = containerID
    }
}

public struct SidebarDocument: Codable, Equatable {
    public var version: Int = 1
    public var spaceOrder: [UUID]
    public var spaces: [Space]
    /// The favorites container all spaces shared in older files. Only read, to
    /// split it up between the spaces; new files leave it out.
    public var favoritesContainerID: UUID?
    public var items: [SidebarItem]
    /// Profiles besides Default (missing in files from before profiles).
    public var profiles: [BrowserProfile]?
    /// The Default profile's name once renamed (ProfileNames, #666); missing while it is "Default".
    public var defaultProfileName: String?
    /// Arc's favorites per profile (topApps{profile}), with AppSettings.sharedFavorites on: the
    /// list each profile's spaces show. A list outlives its spaces, as in Arc (#154).
    public var profileFavorites: [ProfileFavorites]?
    /// The tab containers (#1535), in the order menus list them; missing until the first one is made.
    public var tabContainers: [TabContainer]?

    public init(version: Int = 1, spaceOrder: [UUID], spaces: [Space], favoritesContainerID: UUID? = nil, items: [SidebarItem],
                profiles: [BrowserProfile]? = nil, profileFavorites: [ProfileFavorites]? = nil, defaultProfileName: String? = nil) {
        self.version = version
        self.spaceOrder = spaceOrder
        self.spaces = spaces
        self.favoritesContainerID = favoritesContainerID
        self.items = items
        self.profiles = profiles
        self.profileFavorites = profileFavorites
        self.defaultProfileName = defaultProfileName
    }

    public static func fresh() -> SidebarDocument {
        let spaceID = UUID()
        let fav = SidebarItem.container(.favorites(spaceID: spaceID))
        let pinned = SidebarItem.container(.pinned(spaceID: spaceID))
        let today = SidebarItem.container(.today(spaceID: spaceID))
        let space = Space(id: spaceID, title: L10n.tr("Personal"), emoji: "🌱", theme: SpaceTheme.firstSpace, favoritesContainerID: fav.id,
                          pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: Date())
        return SidebarDocument(spaceOrder: [spaceID], spaces: [space], items: [fav, pinned, today])
    }
}

public enum ArchiveReason: String, Codable {
    case manual, auto, clear, spaceDeleted
}

public struct ArchivedItem: Codable, Identifiable, Equatable {
    public var id: UUID { item.id }
    /// The page a click on its row in the Library previews, as in Arc (#2320). nil: no page to show, so the click restores it.
    public var previewURL: String? { item.tab.flatMap { $0.url.isEmpty || $0.url == "about:blank" ? nil : $0.url } }
    public var archivedAt: Date
    public var reason: ArchiveReason
    public var sourceSpaceID: UUID?
    public var wasPinned: Bool
    public var item: SidebarItem
    /// Whether ⇧⌘T and ⌘Z bring it back: a tab, not a Little Window's page, which stays in Library ▸ Archived Tabs as in
    /// Arc (#2320). It was never a tab, and closing one after a tab hid that tab from ⇧⌘T.
    public var reopensAsLastClosed: Bool { fromLittleWindow != true }
    /// Closed from a Little Window (Arc: archive source `littleArc`); never
    /// had a place in the sidebar, so restoring puts it in the focused space.
    public var fromLittleWindow: Bool? = nil
    /// The folder it was closed out of (live folders too) and its place there:
    /// restoring puts it back while that folder is still in the space.
    public var sourceFolderID: UUID? = nil
    /// Its place in that folder, or right in Today or Pinned when it had no folder (⇧⌘T puts
    /// it back there; Arc 1.176.0 does so in Today). An older Cra wrote it for a folder only.
    public var sourceIndex: Int? = nil
    /// The profile a Little Window's page was on (CommandBarProfileScope.key), which has no space to tell it (#1019):
    /// the command bar suggests it on that profile only. nil for a tab closed in a space, and for a Little Window's
    /// page archived before Cra kept it, which is suggested everywhere as before.
    public var sourceProfile: String? = nil
    /// A single Clear invocation. Undo restores its surviving entries together.
    public var clearBatchID: UUID? = nil

    public init(archivedAt: Date, reason: ArchiveReason, sourceSpaceID: UUID?, wasPinned: Bool, item: SidebarItem,
                fromLittleWindow: Bool? = nil, sourceFolderID: UUID? = nil, sourceIndex: Int? = nil, sourceProfile: String? = nil,
                clearBatchID: UUID? = nil) {
        self.archivedAt = archivedAt
        self.reason = reason
        self.sourceSpaceID = sourceSpaceID
        self.wasPinned = wasPinned
        self.item = item
        self.fromLittleWindow = fromLittleWindow
        self.sourceFolderID = sourceFolderID
        self.sourceIndex = sourceIndex
        self.sourceProfile = sourceProfile
        self.clearBatchID = clearBatchID
    }
}

public enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case google, duckduckgo, bing, brave, kagi, ecosia, startpage
    public var id: String { rawValue }
    /// Engines Cra offers beside the profile's built-in ones, where Chromium's list for the user's country lacks them:
    /// Google, DuckDuckGo, Bing, Brave, Kagi and Ecosia, the first-start choices of the browsers people come from, and
    /// Startpage.
    public static let beyondChromium: [SearchEngine] = allCases
    public var label: String {
        switch self {
        case .google: return "Google"
        case .duckduckgo: return "DuckDuckGo"
        case .bing: return "Bing"
        case .brave: return "Brave"
        case .kagi: return "Kagi"
        case .ecosia: return "Ecosia"
        case .startpage: return "Startpage"
        }
    }
    public func searchURL(_ query: String) -> String {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)?
            .replacingOccurrences(of: "&", with: "%26").replacingOccurrences(of: "+", with: "%2B") ?? query
        switch self {
        case .google: return "https://www.google.com/search?q=\(q)"
        case .duckduckgo: return "https://duckduckgo.com/?q=\(q)"
        case .bing: return "https://www.bing.com/search?q=\(q)"
        case .brave: return "https://search.brave.com/search?q=\(q)"
        case .kagi: return "https://kagi.com/search?q=\(q)"
        case .ecosia: return "https://www.ecosia.org/search?q=\(q)"
        // Startpage's own OpenSearch address, without its `language=english`: results come in the user's language.
        case .startpage: return "https://www.startpage.com/sp/search?query=\(q)"
        }
    }
    /// Each engine's OpenSearch suggest endpoint, for the command bar's search suggestions.
    public func suggestURL(_ query: String) -> URL? {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        switch self {
        case .google: return URL(string: "https://www.google.com/complete/search?client=chrome&ie=utf-8&oe=utf-8&q=\(q)")
        case .duckduckgo: return URL(string: "https://duckduckgo.com/ac/?type=list&q=\(q)")
        case .bing: return URL(string: "https://api.bing.com/osjson.aspx?query=\(q)")
        case .brave: return URL(string: "https://search.brave.com/api/suggest?q=\(q)")
        case .kagi: return URL(string: "https://kagi.com/api/autosuggest?q=\(q)")
        case .ecosia: return URL(string: "https://ac.ecosia.org/autocomplete?type=list&q=\(q)")
        case .startpage: return URL(string: "https://www.startpage.com/osuggestions?q=\(q)")
        }
    }
}

public struct AppSettings: Codable, Equatable {
    public var autoArchive: AutoArchiveThreshold = .twelveHours {
        didSet { autoArchiveDays = autoArchive.longerThanArc ? autoArchive.days : nil }
    }
    /// 90 or 180 when `autoArchive` is longer than Arc's 30 days, which settings.json then holds.
    public private(set) var autoArchiveDays: Int?
    public var searchEngine: SearchEngine = .google
    /// Settings ▸ Profiles' search engines, added with their address (CustomSearchEngine). For every profile: Cra's
    /// settings are one file.
    public var customSearchEngines: [CustomSearchEngine] = []
    /// Settings ▸ Profiles ▸ Site shortcuts (Discussion #2190): the built-in sites whose address was changed, by the
    /// site's host in `SiteSearch.all`, each with `%s` where the words go.
    public var siteSearchAddresses: [String: String] = [:]
    public var newTabsAtTop: Bool = true
    /// Settings ▸ Tabs & Links ▸ New tabs ▸ "New folders at the top", Cra's own (GitHub #1649), off by default: New Folder
    /// puts its folder first in Pinned (`TabGroupEdits.newFolderIndex`). Off is Arc's: at the end of Pinned.
    public var newFoldersAtTop: Bool = false
    /// Tabs ▸ "Show the New Tab button above tabs": the + New Tab row leads Today
    /// instead of following its last tab. On like Arc, which keeps it under the divider.
    public var newTabButtonAtTop: Bool = true
    /// Cra 0.1.15–0.1.23 saved the New Tab row below Today for everyone; settings without
    /// this mark move it back above, where Arc has it, once.
    public var newTabButtonDefaultMigrated: Bool = true
    public var showStatusBar: Bool = true
    /// Arc's toolbar above the page (URL, copy link, DevTools). ⇧⌘D toggles. Off by
    /// default like Arc, which keeps the URL at the top of the sidebar.
    public var showToolbar: Bool = false
    /// Cra 0.1.0 saved `showToolbar` as on for everyone; settings without this mark
    /// take the toolbar from Arc's own preference once (off without Arc).
    public var toolbarDefaultMigrated: Bool = true
    /// Arc's "Show Full URL" on the toolbar address's menu (toolbarShowFullURLsEnabledPreference):
    /// the normal bar shows the host and the dimmer path. Off like Arc, which shows the host only.
    public var toolbarShowsFullURL: Bool = false
    /// Settings ▸ Account ▸ the pencil under the member card (GitHub Discussion #1585): a name chosen for
    /// that card only. nil or empty keeps macOS's full name, so nothing changes for anyone who does not set it.
    /// Personal and local: never sent in anonymous stats.
    public var memberName: String? = nil
    /// Settings ▸ Tabs ▸ "Hide the toolbar until the pointer reaches the top of the page" (not in
    /// Arc; Zen's compact toolbar): the toolbar floats over the page and comes out when the pointer
    /// is at the card's top edge (ToolbarAutoHide). Only means something while `showToolbar` is on.
    public var autoHideToolbar: Bool = false
    /// Like `revealHiddenSidebarAtOnce`, but for the floating toolbar: show it as soon as the pointer
    /// reaches the top of the page, without Arc's 0.1 s wait (`ToolbarAutoHide.revealWait`). Off by default.
    public var revealToolbarAtOnce: Bool = false
    /// Settings ▸ Links ▸ "Hide the Little Window toolbar until you need it" (not in Arc, GitHub #435):
    /// a Little Window's page takes its toolbar's room, and the toolbar slides in over the page's top
    /// when the pointer rests there (`ToolbarAutoHide.littleWindowFloats`). ⌘L still edits the address.
    public var autoHideLittleWindowToolbar: Bool = false
    /// Settings ▸ Links ▸ "Hide the Peek toolbar until you need it" (not in Arc, GitHub #493): a Peek's
    /// page takes its 32 pt bar's room, and the bar slides in over the card's top when the pointer rests
    /// there (`ToolbarAutoHide.peekFloats`). Its own switch: the Little Window's doesn't reach a Peek.
    public var autoHidePeekToolbar: Bool = false
    /// Settings ▸ Links ▸ "Swipe back on a Peek's first page to close it" (not in today's Arc, GitHub #2062):
    /// a swipe back or ⌘[ on the page a Peek opened with closes it (`LittleWindowBack.step`), as Arc did
    /// until January 2026. Off, the Peek stays, as in Arc now (#1976).
    public var peekClosesOnBack: Bool = false
    public var hasSeenImportPrompt: Bool = false
    /// The first launch's intro (FirstLaunchIntro, GitHub #1877) has played on this Mac: it plays once, even when
    /// that launch quit before onboarding was done.
    public var introPlayed: Bool = false
    /// Arc's per-site Developer Mode (⌃D): the toolbar shows the full URL in
    /// monospace with the developer icons, and the nav buttons move to the sidebar.
    public var developerHosts: Set<String> = []
    /// Arc's `disabledDefaultHosts`: local servers start in Developer Mode, and ⌃D on one
    /// records its host here (#228).
    public var disabledDefaultDeveloperHosts: Set<String> = []
    /// Arc's per-site Refresh (Ignore Cache) (#942): picked in Developer Mode's ⌄ menu, ↻ and ⌘R then reload the
    /// site's pages from the network, and ↻ shows a second arrowhead. Picking Reload there puts the site back.
    public var ignoreCacheHosts: Set<String> = []
    /// Host pages in Chrome-style windows: Chrome extensions and Chrome's own
    /// DevTools docking. Needs a restart to change.
    public var chromeEngine: Bool = true
    /// Settings ▸ Extensions ▸ Side panels ▸ "Show the side panel's name above its page" (after Dia 1.59; Arc has no
    /// side panel), off by default: the panel's header sits on the window's colour above a card that holds only the
    /// page (`ExtensionSidePanelLook.headerAbove`). Off, the header is inside the card, as Chrome's is.
    public var sidePanelHeaderAbove: Bool = false
    /// Settings ▸ Extensions ▸ Popups ▸ "Attach popups to their icon" (#1379; not Arc, which shows a popup in a detached
    /// titled window), off by default: an extension's popup shows as a popover with an arrow pointing at its button
    /// (`ExtensionPopupStyle.popover`). Off, it is Arc's window.
    public var extensionPopupsAttachedToIcon: Bool = false
    /// Air Traffic Control's "Default": where links from other apps open when no route
    /// matches. Arc's "Links from other apps open in Little Arc" switch is this set to
    /// Little Arc (on) or the most recent space (off).
    public var defaultLinkDestination: LinkDestination = .littleWindowInUse
    /// Air Traffic Control routes, checked in order (LinkRouting.swift). Starts with Arc's
    /// Google Meet route.
    public var linkRoutes: [LinkRoute] = [.googleMeet]
    /// Settings ▸ Links ▸ "Links in apps" (Discussion #470): where a link to another site, clicked in a site
    /// installed as an app, opens. By default it leaves the app through Air Traffic Control, as a link from any other
    /// app does (`WebAppLinks`).
    public var appLinks: WebAppLinkPolicy = .default
    /// Arc's "Open a Peek window when clicking on links to other sites" (modalEnabled): only
    /// links clicked in favorites and pinned tabs.
    public var peekLinksToOtherSites: Bool = true
    /// Cra's addition (issue #12): links to other sites peek from every tab, not only
    /// favorites and pinned tabs.
    public var peekInEveryTab: Bool = false
    /// Cra's addition (GitHub #380), off by default: ⌘-clicking a Peek's Expand button loads the page
    /// in the tab the Peek came from instead of a new tab (PeekExpand). Arc's Expand always made a tab.
    public var peekExpandInSourceTab: Bool = false
    /// Arc's "Open a Peek window when clicking on links with Shift held"
    /// (shiftClickModalEntryPointEnabled).
    public var peekOnShiftClick: Bool = true
    /// Arc's "Open Little Arc when I press ⌥⌘N" (globalLittleBrowserHotkeyEnabled, on by default):
    /// New Little Window's shortcut works from every app, full-screen ones too (GitHub #195).
    public var littleWindowShortcutEverywhere: Bool = true
    /// Arc's "Open Little Arc when clicking on links with ⌥⌘ held" (optionCommandClickLittleArcEntryPointEnabled,
    /// on in the Arc 1.172.2 measured on 11 Nov 2026): a link clicked with both keys down opens in a Little Window
    /// (LittleWindowTrigger). On by default, as Arc's (Victor, #1771); off, a ⌘⌥-click is Chromium 156's own split view
    /// click, Split View (#298), as ⌥ alone is.
    public var littleWindowOnOptionCommandClick: Bool = true
    /// Cra saved `littleWindowOnOptionCommandClick` off for everyone while it was off by default (#373 to #1771);
    /// settings without this mark turn it on once.
    public var littleWindowOnOptionCommandClickDefaultMigrated: Bool = true
    /// A page's "Open Link in New Tab" switches to the tab it opens (LinkMenu). Off as in Arc, whose
    /// item leaves the page in front and the tab loading behind it (GitHub #276). A new key: #183's
    /// openLinksInBackground was off (switch) in every settings.json that never turned it on.
    public var openLinksInForeground: Bool = false
    /// Cra's own, not in Arc (GitHub #498), off by default: a split holds up to eight panes instead of
    /// Arc's four (`SplitPaneLimit`).
    public var splitMorePanes: Bool = false
    /// Cra's own, not in Arc (Discussion #1050), off by default: a split of four or more panes shows
    /// them in a grid, two by two for four, instead of one row or column (`SplitGridLayout`).
    public var splitGrid: Bool = false
    /// Cra's own, not in Arc (after a split Joyce sent on X, 7 Dec 2026), on by default (Victor, 8 Dec 2026): a tab
    /// dropped on a split pane's top or bottom edge (its sides when the split is flipped) is stacked with that pane
    /// instead of taking its place (`SplitStacks`, `SplitDropProposal`), and a pane's split menu lists the layouts.
    public var splitStacks: Bool = true
    /// 0.1.68 saved `splitStacks` off for everyone, by the old default; settings without this mark turn it on once.
    public var splitStacksDefaultMigrated: Bool = true
    /// Cra's own, not in Arc (GitHub #498), off by default: a link middle-clicked in a split's pane opens
    /// as a new pane beside it instead of a tab behind the page (`LinkSplitClick.middleClickAddsPane`).
    public var splitMiddleClickAddsPane: Bool = false
    /// Cra's own, not in Arc (after Dia's "⌘-clicking links creates tab groups"), off by default: ⌘-clicking a link in a
    /// Today tab puts that tab and the link's in a folder that goes away when one tab is left (`LinkGroupFolder`).
    public var groupCommandClickedLinks: Bool = false
    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group", Cra's own, not in Arc (after Dia), off by default: a link
    /// ⌥⇧-clicked in a tab of a group opens as a tab in that group, where new tabs go (its top or its end, as
    /// `newTabsAtTop` says), behind the page, instead of a Peek
    /// (`GroupLinkClick`). From a tab in no group the click stays a Shift-click.
    public var optionShiftClickOpensTabInGroup: Bool = false
    /// Settings ▸ Links ▸ "Keep links in pinned folders", Cra's own, not in Arc, off by default: a link a tab in a pinned
    /// folder opens in a new tab (a ⌘-click, a middle click, a target=_blank link) opens in that folder, right below the
    /// tab it came from after the ones it opened before, not in Today (`LinkTabPlacement.inPinnedFolder`).
    public var linksStayInPinnedFolders: Bool = false
    /// A plain click on a pinned tab opens its saved page in a fresh Today tab instead (#2420).
    public var openPinnedTabsInToday: Bool = false
    /// Cra's own, not in Arc (GitHub #971, after Dia), off by default: an open folder and its rows sit on a rounded
    /// card, Dia's tab group card (`SidebarFolderCards`).
    public var folderCards: Bool = false
    /// Turning off row colors hides the palette and tints without discarding saved choices.
    public var tabColors: Bool = false
    /// GitHub #2180: manually name Today headers without Tidy Tabs or Apple Intelligence, off by default.
    public var manualTabHeaders: Bool = false
    /// Settings ▸ Tabs ▸ "Site icons on folders", on by default, read only on Open folders on cards (Discord, Ady, 9 Dec
    /// 2026): a folder shows its first tab's site icon there, as in Dia (`GroupIcon`). Off, every folder keeps Arc's
    /// folder glyph, and only an icon picked for it in Change Icon…, or the emoji Max adds, shows instead.
    public var siteIconsOnFolders: Bool = true
    /// Settings ▸ Tabs ▸ "More folder icons", Cra's own, not in Arc (Discussion #915), off by default: a folder's Change
    /// Icon… offers emoji, Inside Folder or Replace Folder, and with Apple Intelligence on a row of the symbols it
    /// suggests (`FolderIconLook`, `FolderIconSuggestion`). Off, a folder looks as in Arc.
    public var moreFolderIcons: Bool = false
    /// On Open folders on cards, the custom colors last picked in the picker the ring after Dia's 8 swatches opens,
    /// newest first, at most 3 (`GroupColor.recents`). Empty until one is picked.
    public var recentGroupColors: [GroupColor] = []
    /// Settings ▸ Tabs ▸ "Switch tabs from behind other apps", Cra's own, not in Arc (GitHub #1015), off by default: the
    /// click on a sidebar row that brings Cra forward from behind another app opens the row too
    /// (`PageFirstClick.sidebarRowTakesClick`). Arc's only brings it forward.
    public var switchTabsFromBehind: Bool = false
    /// Settings ▸ Tabs & Links ▸ Behavior ▸ "⌃Tab stays in the current Space" (GitHub #1526), off by default:
    /// ⌃Tab lists only the space on screen's recent tabs. Off, as in Arc 1.177, it lists every space's
    /// (`TabSwitcherScope`). Before #1526 this was Cra's only ⌃Tab.
    public var recentTabsInCurrentSpace: Bool = false
    /// Settings ▸ Tabs & Links ▸ Behavior ▸ "Ring tabs the tab switcher brings from another Space" (GitHub #1526),
    /// off by default: a switcher pick that changed space wears the keyboard ring. Off, as in Arc 1.177, it shows
    /// only as selected (`TabSwitcherRing`). Before #1526 Cra always rang it.
    public var tabSwitcherRingsAcrossSpaces: Bool = false
    /// Settings ▸ Tabs ▸ "Tab card on hover", Cra's own, not in Arc (after Dia), off by default: a pointer resting on a tab
    /// row opens a card beside the sidebar with the tab's full name and buttons (`TabHoverCard`).
    public var tabHoverCard: Bool = false
    /// Settings ▸ Links ▸ "Open background tabs below the current tab" (GitHub #532), on by default, as Arc places every
    /// link's tab: a tab a link opens behind the page (⌘-click, middle click) goes right below the tab it came from in
    /// Today, after that tab's list (`LinkTabPlacement`). Off, it goes where new tabs go.
    public var backgroundTabsBelowCurrent: Bool = true
    /// Cra saved `backgroundTabsBelowCurrent` off for everyone while it was off by default; settings without this mark
    /// turn it on once.
    public var backgroundTabsBelowCurrentDefaultMigrated: Bool = true
    /// Arc's Previews ▸ Folders (folderPreviewEnabled): resting the pointer on a closed folder
    /// lists its tabs, most recent first, with a search field.
    public var folderPreviews: Bool = true
    /// Arc: "Enable Picture in Picture when you leave a video tab". The default for every site
    /// without a choice of its own in `autoPictureInPictureSites`.
    public var autoPictureInPicture: Bool = true
    /// GitHub #1044, not in Arc: a playing video goes into its automatic Picture in Picture on a space switch too, not
    /// only on a tab switch (AutoPictureInPictureMoment). Off, as Arc (#703).
    public var autoPictureInPictureOnSpaceSwitch: Bool = false
    /// GitHub #2680, not in Arc: the Picture in Picture window dragged past the left or right edge of the screen tucks away
    /// there but for a strip (PictureInPictureTuck). Off, it springs into the nearest corner, as Arc's does (#332).
    public var pictureInPictureTucksAway: Bool = false
    /// Discord #ideas (9 Dec 2026), not in Arc: a page's own full screen (a video's) goes into a window of its own on its
    /// own Space, and the browser window stays as it was (FullscreenVideoSpaces). Off, as in Arc.
    public var fullscreenVideosOwnSpace: Bool = false
    /// The Site Control Center's Automatic Picture-In-Picture switch, per site like Arc's (#326):
    /// a site's own choice, which outlasts a change to `autoPictureInPicture`.
    public var autoPictureInPictureSites: [String: Bool] = [:]
    /// Dia's onboarding privacy choice "Block third-party ads and trackers": requests
    /// to listed ad and tracker domains are cancelled unless they are first-party.
    public var adAwayEnabled = true
    public var anudeepEnabled = true
    /// Combined state for the debug command that toggles both offline sources.
    public var blockAdsAndTrackers: Bool {
        get { adAwayEnabled || anudeepEnabled }
        set { adAwayEnabled = newValue; anudeepEnabled = newValue }
    }
    /// Settings ▸ Privacy ▸ Block lists (#507, not in Arc or Dia): the addresses of lists added on top
    /// of Cra's own, selected independently (CustomBlocklist). Fetched copies live in
    /// the data folder's Blocklists folder.
    public var customBlocklists: [String] = []
    public var disabledCustomBlocklists: [String] = []
    /// 1 once Strict's page lists came in (#845, `upgradeStrictLists`); settings from before say 0.
    public var strictListsVersion = 1
    public var personalBlockFilters: String?
    /// Exact HTTP(S) hosts where the user paused list filtering.
    public var pausedFilterHosts: Set<String>?
    public static func filterHost(_ address: String) -> String? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }
    public mutating func toggleFilters(on host: String) {
        var hosts = pausedFilterHosts ?? []
        if !hosts.insert(host).inserted { hosts.remove(host) }
        pausedFilterHosts = hosts.isEmpty ? nil : hosts
    }

    /// Hosts whose favorites have Show Unread Badge off (Arc's badgingDisabledHosts, FavoriteBadge); nil while none,
    /// so settings saved with every badge on stay as they were.
    public var favoriteBadgeOffHosts: Set<String>?
    public func showsFavoriteBadge(host: String) -> Bool { !(favoriteBadgeOffHosts ?? []).contains(host) }
    public mutating func toggleFavoriteBadge(host: String) {
        var hosts = favoriteBadgeOffHosts ?? []
        if !hosts.insert(host).inserted { hosts.remove(host) }
        favoriteBadgeOffHosts = hosts.isEmpty ? nil : hosts
    }

    public var personalFiltersEnabled = true
    public var activePersonalFilters: String? { personalFiltersEnabled ? personalBlockFilters : nil }
    public var hasActiveBlockFilters: Bool {
        blockAdsAndTrackers || !customBlocklists.isEmpty || !(activePersonalFilters ?? "").isEmpty
    }
    /// Settings ▸ Privacy ▸ Ad blocker: Cra's own lists, or uBlock Origin (UBlockOrigin). The lists' own settings stay as
    /// they are, and pages on Safari's engine keep using them (AdBlocker.blocker(on:)).
    public var adBlocker: AdBlocker = .cra
    /// Whether Cra's lists filter pages on `engine`.
    public func craBlocks(on engine: PageEngine) -> Bool { adBlocker.blocker(on: engine) == .cra && hasActiveBlockFilters }
    /// Dia's Tabs ▸ "Haptic feedback when reordering tabs" (tabReorderingHapticsEnabled).
    public var hapticFeedbackOnReorder: Bool = true
    /// GitHub #1392, not in Arc: the trackpad's ticks while a sideways swipe over the sidebar pages between spaces
    /// (PageDetentHaptics) and as the new-space ring fills. A Force Touch trackpad only plays a tick while a finger
    /// touches it, so a flick lifted before the space changes stays silent; off, no swipe ticks.
    public var hapticFeedbackOnSpaceSwipe: Bool = true
    /// GitHub #1003, not in Arc: a sideways swipe over the sidebar (a trackpad's two fingers, a Magic Mouse's one) pages
    /// between spaces and into the Library, as in Arc. Off, it scrolls nothing sideways and switches nothing; clicks,
    /// the space bar, shortcuts and a mouse's wheel still switch spaces (LibrarySwipe.pages).
    public var swipeBetweenSpaces: Bool = true
    /// Arc's General ▸ "Warn before quitting" (shouldWarnBeforeQuitting), on by default as in Arc (GitHub #1999): ⌘Q asks
    /// "Quit Cra?" first, so a ⌘Q meant as ⌘W doesn't close the browser. Its "Quit, and don't ask again" turns it off.
    public var warnBeforeQuitting: Bool = true
    /// Cra saved `warnBeforeQuitting` off for everyone while it was off by default (Dia's); settings without this mark
    /// turn it on once.
    public var warnBeforeQuittingDefaultMigrated: Bool = true
    /// GitHub #1068, not in Arc: Advanced ▸ Power saving mode. A see-through window drops the system shadow, which kept
    /// macOS redrawing an idle window every frame on some Macs (WindowShadow). Off by default: the shadow is Arc's.
    public var powerSavingMode: Bool = false
    /// With `powerSavingMode` on: only while the Mac runs on its battery (Power saving mode "On battery", #1068).
    public var powerSavingOnBatteryOnly: Bool = false
    /// With `powerSavingOnBatteryOnly` on: only while the battery is at 20% or lower (Power saving mode "At 20% battery",
    /// Arc's Battery Saver threshold, #1483).
    public var powerSavingLowBatteryOnly: Bool = false
    /// GitHub #231, not in Arc (Arc quits on ⌘Q): ⌘Q puts the pages away and Cra stays in the menu
    /// bar, so ⌥⌘N opens a Little Window without a launch. Off, ⌘Q quits as in Arc (MenuBarMode).
    public var keepInMenuBar: Bool = false
    /// Dia's Tabs ▸ "Clean up tabs I haven't used in:" checkbox; `autoArchive` keeps the
    /// threshold while this is off.
    public var autoArchiveEnabled: Bool = true
    /// Settings ▸ Tabs ▸ "Show a toast when tabs are archived" (#1422, not in Arc, whose "Auto archived N tabs" always
    /// shows): off, archive passes say nothing (AutoArchiveNotice). On by default, as in Arc.
    public var autoArchiveToast: Bool = true
    /// Tabs ▸ "Force tabs out of memory after:" (GitHub #153): on at Arc's 4 hours, like 0.1.28,
    /// which had no setting. Off, the clock closes no page. Keys of their own: the switch 0.1.22–0.1.27
    /// saved (tabSleepEnabled, tabSleep) must not turn this off on update.
    public var tabSleepTimerEnabled: Bool = true
    public var tabSleepAfter: TabSleepThreshold = .fourHours
    /// Settings ▸ Memory ▸ "Free memory when the Mac runs short", at "Running low" (GitHub #153): from macOS's first
    /// warning on. Off like Arc.
    public var tabSleepOnMemoryPressure: Bool = false
    /// The same row at "Critically low": only once macOS calls the shortage critical. On by default, unlike Arc
    /// (Victor, 22 Dec 2026): memory follows the loaded tabs, and none slept while macOS was out of it.
    public var tabSleepAtCriticalMemory: Bool = true
    /// GitHub #1311: pages are translated by Chromium's Google Translate instead of on the Mac (OnDeviceTranslation).
    /// Off by default, so page text stays on the Mac.
    public var translateWithGoogle: Bool = false
    /// Tabs ▸ "Always keep these sites active" (GitHub #458), Arc's list at arc://settings/performance:
    /// their pages are never closed by the clock or frozen, and go last when the Mac is short of memory.
    /// For every profile: Cra's settings are one file.
    public var keepActiveSites: [KeepActiveSite] = []
    /// Privacy ▸ "Always use secure connections": Chrome's HTTPS-Only Mode.
    public var httpsOnly: Bool = false
    /// Privacy ▸ "Fingerprinting protection" (not in Arc, off by default): Cra's Chromium adds
    /// faint noise to what pages read back from canvas, WebGL and offline audio, and reports 8
    /// processor cores, with a seed per site, profile and launch (fingerprinting-protection.patch).
    public var fingerprintingProtection: Bool = false
    /// Arc's View ▸ Appearance: what websites see as the colour scheme.
    public var websiteAppearance: WebsiteAppearance = .automatic
    /// Arc's Settings ▸ Advanced "Play Arc sound effects" (the capture shutter), on by default.
    public var soundEffects: Bool = true
    /// Settings ▸ System ▸ Environment "Show launch animation" (#2347): the light band that rises up the window as Cra
    /// starts. On by default, as in #2207; off, the shimmer never plays, even after an update. Reduce Motion also stops it.
    public var showLaunchAnimation: Bool = true
    /// Arc's Library ▸ Media: off until "Show Media" is pressed (reading Desktop and Documents
    /// asks macOS for access), then the folders the Library button's "Show media" menu ticks.
    public var mediaLibraryEnabled: Bool = false
    /// Settings ▸ Tabs & Links ▸ Containers ▸ "Tab containers" (#2047, not in Arc, whose tabs had none): off, menus offer no
    /// containers and a space's default container isn't used (SpaceContainerRule). On by default, as since 1.0.
    public var tabContainersEnabled: Bool = true
    public var mediaFolders: [MediaLibrary.Folder] = MediaLibrary.Folder.allCases
    /// Files taken off Library ▸ Media with Arc's "Hide from Arc" (the file stays on disk).
    public var mediaHidden: [String] = []
    /// Arc's Settings ▸ Links ▸ "Archive Little Arcs after:".
    public var littleWindowArchiveAfter: LittleWindowArchive = .sixHours
    /// Arc's Settings ▸ Advanced "When opening Arc, restore windows from previous session", on by default.
    public var restoreWindows: Bool = true
    /// Settings ▸ Advanced "When opening Cra, start on a new tab" (X DM 7 Nov 2026, not in Arc): off,
    /// Cra opens on the tab in use last, as Arc does (LaunchStart).
    public var startOnNewTab: Bool = false
    /// Settings ▸ General ▸ "Language" (#2539, not in Arc): the code of the language Cra's own text is in ("en", "tr"),
    /// nil for the Mac's. Read at launch before the rest (`L10nLaunch.chosen`), so a change waits for a restart.
    public var language: String?
    /// Settings ▸ Tabs ▸ "New tab opens" (Victor, 4 Dec 2026, after Dia; not in Arc): ⌘T opens Arc's command bar over
    /// the page, or a New Tab that shows the home page (HomePage). The command bar by default, as in Arc. Only Home Page shows
    /// the page, then also in a window with no tab; Command Bar leaves Arc's blank card (Victor, 12 Dec 2026).
    public var newTabOpens: NewTabOpens = .commandBar
    /// Settings ▸ General ▸ New tab opens ▸ Web Page's address (GitHub #2008), as typed; `NewTabPage.address` makes
    /// it the page ⌘T's tab loads. Empty is Chrome's new tab page, or an extension's that replaces it.
    public var newTabPageAddress: String = ""
    /// The sites a person took off the home page's row (its tile's Hide), by host (FrequentSites.hostKey).
    public var homeHiddenSites: [String] = []
    /// What the home page shows, chosen by right-clicking it.
    public var homePage = HomePageChoices()
    /// Arc's Settings ▸ Advanced "Allow websites to get your theme data" (ArcThemeData), on by default.
    public var shareThemeWithWebsites: Bool = true
    /// Arc's Settings ▸ General "Block Cookie Banners" (CookieBanners), off by default as in Arc.
    public var blockCookieBanners: Bool = false
    /// Arc's View ▸ Developer ▸ "Allow JavaScript from Apple Events": AppleScript's `execute`, off by default.
    public var allowAppleEventsJavaScript: Bool = false
    /// Arc's Settings ▸ Advanced "Allow window dragging from the top of webpages" (PageTopDrag), on by default.
    public var pageTopWindowDrag: Bool = true
    /// GitHub #2437, not in Arc: turning this on stops dragging the sidebar's empty space from moving the window.
    /// Off by default, since Arc moves the window there. The sidebar's top strip and the toolbar still move it.
    public var disableSidebarEmptyWindowDrag: Bool = false
    /// Arc's Settings ▸ Advanced "Enable Boosts on websites you visit", on by default.
    public var boostsEnabled: Bool = true
    /// Arc's Settings ▸ General ▸ Previews: hovering a Gmail favorite shows its unread mail.
    public var favoritePreviews: Bool = true
    /// Previews Settings… ▸ "Recent pages on Linear, Notion, and Figma" (GitHub #376): hovering a
    /// favorite or pinned tab on Linear, Notion, Figma or Confluence lists the pages you visited there.
    public var recentPagesPreviews: Bool = true
    /// Previews Settings… ▸ "Outlook Mail", "Outlook Calendar" and "Notion Calendar" (GitHub #376),
    /// read with the page's own sign-in.
    public var outlookMailPreviews: Bool = true
    public var outlookCalendarPreviews: Bool = true
    public var notionCalendarPreviews: Bool = true
    public var pullRequestPreviews: Bool = true
    /// Cra's addition (PR #267, Dia-like): the open favorite's rim takes all its logo's colours, around the tile.
    /// Off keeps Arc's 2 pt rim in the logo's one main colour (FavoriteRim, #1048).
    public var favoriteLogoOutline: Bool = false
    /// Arc's Live Calendar on a Google Calendar favorite (the favorite's menu ▸ Live Calendar), on
    /// until "Disable Live Calendar".
    public var liveCalendar: Bool = true
    /// Live Calendar ▸ Show Hover Preview: today's timeline when the pointer rests on the tile.
    public var calendarHoverPreview: Bool = true
    /// Live Calendar ▸ Show Time to Next Meeting: the tile counts down to it.
    public var calendarTimeToNextMeeting: Bool = true
    /// Live Calendar ▸ Show Next Meeting Link, Two Minutes Before in Arc.
    public var calendarMeetingLink: CalendarPreview.LinkTiming = .twoMinutes
    /// Arc's searchSuggestEnabled: the command bar asks the search engine for suggestions
    /// as you type and fills its rows with them.
    public var searchSuggestions: Bool = true
    /// ⌘T searches and lists only the open tabs of the window's space (`TabSearchScope.commandBarTabs`),
    /// as Arc's bar does: checked live in Arc 1.174 (23 Nov 2026, #716), a pinned tab of another space on
    /// the same profile never came up as Switch to Tab, only as a history row. Off (#307's switch) finds a
    /// tab in any space. Cra 0.1.38–0.1.54 had it off by default.
    public var commandBarCurrentSpaceOnly: Bool = true
    /// GitHub #1333, not in Arc: rows the ⌘T bar holds with nothing typed, its recent tabs (Arc's five, all in
    /// view) and, past five, a scroll away (CommandBarRowWindow.recentRows).
    public var commandBarRecentRows: Int = CommandBarRowWindow.visibleRows
    /// GitHub #1333, not in Arc: rows it holds once something is typed, Arc's fifteen (#805) by default
    /// (CommandBarRowWindow.rows).
    public var commandBarRows: Int = CommandBarRowWindow.maxSuggestions
    /// settings.json from before #716 had the switch off for everyone, by the old default: without this
    /// mark it is turned on once, to Arc's behaviour.
    public var commandBarScopeMigrated: Bool = true
    /// Discussion #1807: closing a Today tab follows the visible rows before links or recent tabs.
    public var followSidebarOrderOnClose: Bool = false
    /// Below keeps the original order for people who already turned the switch on.
    public var sidebarCloseDirection: CloseSuccessor.Direction = .below
    /// New-tab links and command bar entries switch to the same address in this space and sign-in context.
    public var reuseExistingTabs: Bool = false
    /// GitHub #601, not in Arc: ⇧⌘T reopens the tab closed last in the window's space and stays
    /// there (`ReopenClosedTab.next(isInCurrentSpace:)`). Off is Arc's, which switches to the space
    /// the tab closed last was in.
    public var reopenClosedTabCurrentSpaceOnly: Bool = false
    /// Settings ▸ General ▸ "Reopen tabs without switching to them", Cra's own, not in Arc, off by default: ⇧⌘T and ⌘Z
    /// bring back a tab closed with its ✕ while another tab was selected in its place, and the selected tab stays
    /// selected (`ReopenClosedTab.next(wasClosedUnselected:)`). Off is Arc's, which selects whatever comes back.
    public var reopenClosedTabKeepsSelection: Bool = false
    /// Settings ▸ General ▸ "Fade pinned tabs that aren’t loaded", Cra's own, not in Arc, off by default: a pinned tab
    /// with no live page shows its icon and title faded (`UnloadedTabFade`). Off is Arc's: every pinned tab looks the same.
    public var fadeUnloadedPinnedTabs: Bool = false
    /// Settings ▸ General ▸ "Fade Today tabs that aren’t loaded", Cra's own, not in Arc (asked on X, Victor 5 Dec 2026),
    /// off by default: the same fade for the tabs in Today (`UnloadedTabFade`). Off is Arc's: every tab looks the same.
    public var fadeUnloadedTodayTabs: Bool = false
    /// Settings ▸ Tabs & Links ▸ "Fade tabs that aren’t loaded" ▸ Favorites, Cra's own, not in Arc (asked in #1715, Victor
    /// 15 Dec 2026), off by default: a favorite with no live page draws its icon faded (`UnloadedTabFade`). Off is Arc's.
    public var fadeUnloadedFavorites: Bool = false
    /// Settings ▸ General ▸ "Reset pinned tabs when Cra opens", Cra's own, not in Arc (Zen's; asked on X, Victor 5 Dec
    /// 2026), off by default: at launch every pinned tab and Favorite is back on its pinned page (`PinnedLaunchReset`).
    /// Off is Arc's: each stays on the page it was left on.
    public var resetPinnedTabsOnLaunch: Bool = false
    /// Settings ▸ General ▸ "Load pinned tabs when Cra opens", Cra's own, not in Arc (GitHub #1283), off by default: once
    /// Cra's windows are up, every Favorite and pinned tab loads behind the open tab (`PinnedLaunchLoad`). Off is Arc's:
    /// each loads when it's first opened.
    public var loadPinnedTabsOnLaunch: Bool = false
    /// Settings ▸ Tabs & Links ▸ Behavior ▸ "Renamed pinned tabs show the page you're on", Cra's own, not in Arc
    /// (GitHub #1560), off by default: a renamed pinned tab or Favorite shows the title of the page it's on while it's
    /// away from its pinned page (`RenamedTabTitle`). Off is Arc's: it keeps its name.
    public var renamedPinnedTabsShowPage: Bool = false
    /// Settings ▸ General ▸ "Show loaded tabs in closed folders", Cra's own, not in Arc (Discussion #1031), off by default: a
    /// closed folder or group keeps every tab inside it whose page is loaded in sight, not only the open one
    /// (`FolderPeek.shown`). Off is Arc's.
    public var showLoadedTabsInClosedFolders: Bool = false
    /// Settings ▸ Advanced ▸ Command bar ▸ "Fill the command bar with the site’s color" (not in Arc,
    /// GitHub #457): while Tab's site search is on, the bar takes the site's colour
    /// (`ScopedSearchFill`). Off, the bar stays Arc's: the site only in the pill and a one-second wash.
    public var commandBarSiteColor: Bool = false
    /// Settings ▸ Design ▸ Command bar ▸ "Past searches in site search" (GitHub #2478), on as in Arc: while Tab's site
    /// search is on, the searches made on that site before complete what is typed and are listed (`SiteSearchHistory`).
    /// Off, only the typed search is listed.
    public var siteSearchHistory: Bool = true
    /// Cra 1.0.4 saved `siteSearchHistory` off for everyone while it was off by default; settings without this mark turn
    /// it on once.
    public var siteSearchHistoryDefaultMigrated: Bool = true
    /// Settings ▸ Design ▸ Command bar ▸ "Liquid Glass command bar" (Discussion #2011, not in Arc, whose bar is a
    /// frosted panel): the ⌘T bar is drawn in macOS 26's Liquid Glass, its tint thinned so the glass shows
    /// (`commandBarGlass`, CommandBarTones.glassPanel). Off by default.
    public var liquidGlassCommandBar: Bool = false
    /// Liquid Glass command bar is on and macOS can draw it.
    public func commandBarGlass(supported: Bool, reduceTransparency: Bool) -> Bool {
        supported && liquidGlassCommandBar && !reduceTransparency
    }
    /// GitHub #344, not in Arc: a click on the sidebar's URL field edits the address where it is
    /// (`SidebarAddressEdit`). Off is Arc's, which opens the command bar; ⌘L opens it either way.
    public var editAddressInPlace: Bool = false
    /// Settings ▸ General ▸ Address bar ▸ "Show suggestions under the toolbar’s address", Cra's own, not in Arc (Zen's and
    /// Chrome's; asked on X, Victor 5 Dec 2026), off by default: ⌘L and a click on the toolbar's address edit it where it
    /// is, the suggestions under it (`ToolbarAddressPanel`). Off is Arc's centred command bar.
    public var suggestionsUnderToolbarAddress: Bool = false
    /// Settings ▸ General ▸ Address bar ▸ "Show the Reader button" (#1253), off by default as Arc has no Reader on the
    /// Mac: Reader's button in the toolbar, after the Extensions button, and in the sidebar's URL field
    /// (`ToolbarComposition.ReaderButton.shown`). ⌥⌘R, View ▸ Show Reader and the command bar open Reader either way.
    public var showReaderButton: Bool = false
    /// Settings ▸ Tabs ▸ Space header (not in Arc; SherpaScott on Discord, 30 Nov 2026): off, no space shows its
    /// header, with any number of spaces (SpaceHeaderVisibility). On by default.
    public var showSpaceHeader: Bool = true
    /// Arc's showSpaceHeaderOnSingleUnnamedSpaces: with only one space, its header (and the
    /// dock's lone space icon) can be hidden, for people who don't use spaces.
    public var showSpaceHeaderOnSingleSpace: Bool = true
    /// GitHub #154: the spaces of one profile show one set of favorites, as Arc's do (a topApps
    /// container per profile). Off by default: Cra keeps favorites per space (FavoritesSharing).
    public var sharedFavorites: Bool = false
    /// GitHub #2589, not in Arc: a window made by dragging a tab out shows the Favorites of the space the tab came from
    /// (BlankWindow.shownFavorites). Off by default: Arc's has none.
    public var favoritesInDraggedOutWindows: Bool = false
    /// GitHub #24, not in Arc: the page fills the window with no margin and no rounded
    /// card, like a traditional browser. Off by default.
    public var edgeToEdgeContent: Bool = false
    /// Ideas #582, not in Arc: edge to edge, the pages keep their rounded corners (CardFill.cornerRadius),
    /// still with no margin or shadow. Only means something while `edgeToEdgeContent` is on.
    public var edgeToEdgeRoundedCorners: Bool = false
    /// Ideas #366, not in Arc: the room round the page card in a window, 1 to 10 pt (PageMargin). Arc's 10 by
    /// default; edge to edge (`edgeToEdgeContent`) is its zero and wins while on.
    public var pageMargin: Double = PageMargin.arc
    /// Discussion #751, not in Arc: while websites are dark, a page with no dark look of its own is drawn dark too
    /// (DarkWebsites). Off by default.
    public var darkenWebsites: Bool = false
    /// Sites Dark websites leaves light (#1452): the Site Control Center's Dark Website row and Settings' Sites Kept
    /// Light (DarkWebsites). nil while none, so settings saved before the list are written as they were.
    public var lightWebsites: [KeepActiveSite]?
    /// Per-site Adaptive Dark Mode overrides (host -> on/off): lets individual sites opt into dark mode even when
    /// global `darkenWebsites` is off. nil while none, so existing settings.json files are unchanged.
    public var adaptiveDarkSites: [String: Bool]?
    /// Ideas #366, not in Arc: the sidebar and the window's ground are a thin glass over what is behind
    /// the window, and the floating sidebar over the page it covers (SidebarGlass). Off by default.
    public var translucentSidebar: Bool = false
    /// Native Liquid Glass behind the sidebar’s Favorites and address field.
    public var liquidGlassSidebarControls: Bool = false
    /// Settings ▸ Design ▸ Sidebar ▸ Glass style (not in Arc): Tinted, the glass as it shipped, or Clear (ClearGlass).
    public var glassStyle: GlassStyle = .tinted
    /// Settings ▸ Design ▸ Sidebar ▸ Selected tab glow (not in Arc): the open tab's row lit with a hairline and a glow
    /// (SelectedTabLook). Off, Arc's row, by default.
    public var selectedTabGlow: SelectedTabGlow = .off
    /// Clear glass is on and macOS can draw it: the sidebar's controls wear it, and the tab rows wear none.
    public func clearGlass(supported: Bool, reduceTransparency: Bool) -> Bool {
        supported && liquidGlassSidebarControls && glassStyle == .clear && !reduceTransparency
    }
    /// Limit the material to the selected sidebar item and the address field during in-place editing.
    public var sidebarGlassActiveOnly: Bool = false
    /// Use the selected tab's neutral fill for a Favorite wearing active-only glass.
    public var sidebarGlassMonochromeTint: Bool = false
    public var usesMonochromeFavoriteGlass: Bool {
        liquidGlassSidebarControls && sidebarGlassActiveOnly && sidebarGlassMonochromeTint
    }
    private static let defaultSidebarGlassOpacity: Double = 65
    /// Opacity of the decorative glass view, in whole percent.
    public var sidebarGlassOpacity: Double = Self.defaultSidebarGlassOpacity

    /// The opacity slider's step, in percent: 0 to 100 in steps of 1 drew a hundred ticks under the slider, a dashed
    /// line, where Settings' other sliders show 5 to 17 (Margin, Tab size, Favorites per row).
    public static let sidebarGlassOpacityStep: Double = 5

    public static func clampedSidebarGlassOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultSidebarGlassOpacity }
        return min(100, max(0, (value / sidebarGlassOpacityStep).rounded() * sidebarGlassOpacityStep))
    }

    /// A nil opacity leaves controls on their usual backgrounds.
    public func effectiveSidebarGlassOpacity(supported: Bool, reduceTransparency: Bool) -> Double? {
        guard supported, liquidGlassSidebarControls, !reduceTransparency else { return nil }
        let percent = Self.clampedSidebarGlassOpacity(sidebarGlassOpacity)
        return percent > 0 ? percent / 100 : nil
    }

    /// Not in Arc: the sidebar and the window's ground take the colour the toolbar takes from the front page, as
    /// Safari's bar does (PageTint). Off by default.
    public var sidebarFollowsPage: Bool = false
    /// GitHub #1219 draws a white hairline inside the dark floating sidebar; GitHub #1277 asks to turn it off.
    /// On by default so the line stays as it is until someone changes the setting.
    public var floatingSidebarOutline: Bool = true
    /// Ideas #366, not in Arc: the now-playing cards' colour (NowPlayingTint). Arc's by default.
    public var nowPlayingTint: NowPlayingTint = .arc
    /// Discussion #761, not in Arc: the now-playing player's look (NowPlayingStyle). Arc's cards by default.
    public var nowPlayingStyle: NowPlayingStyle = .arc
    /// Tint either expanded player with the cover colours, independently of Liquid Glass.
    public var nowPlayingArtworkGradient: Bool = false
    /// GitHub #1317, not in Arc: the now-playing player at the bottom of the sidebar shows at all
    /// (SidebarPlayerCards). On by default, as Arc's always is.
    public var sidebarPlayer: Bool = true
    /// Discussions #637, not in Arc: Cra 0.1.60's "Compact tabs" switch (SidebarDensity). Kept in step with
    /// `tabHeight` and still saved, so an older Cra reading this file keeps the rows close; this Cra reads
    /// `tabHeight` and falls back to it only for a file without one.
    public var sidebarDensity: SidebarDensity = .arc
    /// Settings ▸ Tabs ▸ Tab height (Discussions #637, not in Arc): the sidebar's rows, 28 to Arc's 40 pt (TabSize).
    public var tabHeight: Double = TabSize.arcHeight {
        didSet { sidebarDensity = SidebarDensity(tabHeight: tabHeight) }
    }
    /// Settings ▸ Tabs ▸ Text size (not in Arc): the sidebar rows' titles, 11 to Arc's 14 pt (TabSize).
    public var tabTextSize: Double = TabSize.arcText
    /// Settings ▸ Design ▸ Sidebar ▸ Tab size ▸ Corners (Cra's own, not in Arc, Ideas #1755): Cra's own corners as a share of Arc's,
    /// in whole percent, 0 (square) to 200 (CornerRoundness). Arc's 100 by default.
    public var cornerRoundness: Double = CornerRoundness.arcPercent
    /// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988, tronic1983; not in Arc), off by default:
    /// four favorites per row, pinned extensions closer together and every space's icon in the dock (TabSize.narrow).
    public var narrowSidebar: Bool = false
    /// Settings ▸ Tabs ▸ Favorites per row (Discord #help, Abid, 8 Dec 2026; not in Arc): Arc's 4 by default, up to 8
    /// (FavoritesLayout, TabSize.favoritesPerRow).
    public var favoritesPerRow: Int = FavoritesLayout.arcPerRow
    /// Settings ▸ Tabs ▸ "Stretch the last row of favorites" (Discussions #1456, as in Zen; not in Arc), off by default:
    /// a short last row's tiles share the whole width (FavoritesLayout, TabSize.stretchLastFavoritesRow).
    public var stretchLastFavoritesRow: Bool = false
    /// Settings ▸ General ▸ "Show the hidden sidebar without waiting", Cra's own, not in Arc (GitHub #1229, as in Zen), off by
    /// default: the hidden sidebar comes out the moment the pointer reaches the edge strip
    /// (`FloatingSidebarGeometry.revealWait`). Off is Arc's 0.1 s wait, so an edge brushed in passing shows nothing (#293).
    public var revealHiddenSidebarAtOnce: Bool = false
    /// The sidebar's sizes as it draws them.
    public var tabSize: TabSize { TabSize(height: tabHeight, text: tabTextSize, narrow: narrowSidebar,
                                          favoritesPerRow: favoritesPerRow, stretchLastFavoritesRow: stretchLastFavoritesRow,
                                          roundness: CornerRoundness(percent: cornerRoundness)) }
    /// Settings ▸ Tabs ▸ "Click beside the Library closes it" (not in Arc), off by default: a left click on the page
    /// beside the open Library leaves it, as its back arrow does, and goes no further (LibraryClickBeside).
    public var libraryClickBesideCloses: Bool = false
    /// Reader's look (#1202, not in Arc), changed from the reader's Aa button: one set for the whole app (ReaderSettings,
    /// read and written together as `reader`).
    public var readerFont: ReaderSettings.Font = .serif
    public var readerTextSize: Double = ReaderSettings.defaultSize
    public var readerWidth: ReaderSettings.Width = .medium
    public var readerTheme: ReaderSettings.Theme = .automatic
    /// The four together, as the reader reads and the Aa menu writes them.
    public var reader: ReaderSettings {
        get { ReaderSettings(font: readerFont, size: readerTextSize, width: readerWidth, theme: readerTheme) }
        set {
            readerFont = newValue.font
            readerTextSize = newValue.size
            readerWidth = newValue.width
            readerTheme = newValue.theme
        }
    }
    /// GitHub #464, not in Arc: the sidebar docks on the window's right (SidebarSide). Left is Arc's.
    public var sidebarSide: SidebarSide = .left
    /// GitHub #91, Settings ▸ Performance: Cra records its own performance on this Mac (stalls,
    /// CPU and memory per process, tab timings) for Help ▸ Export Diagnostics. On by default in
    /// early releases; nothing leaves the Mac. Changing the default needs no migration.
    public var perfRecording: Bool = AppSettings.perfRecordingDefault
    public static let perfRecordingDefault = true
    /// Settings ▸ Performance ▸ "Hide site names": every site in the diagnostics zip becomes site-N.
    public var perfHidesSiteNames: Bool = false
    /// Arc Max's Tidy Tabs (tidyTabsEnabled), done by the Mac's Apple Intelligence model: the Today
    /// divider's Tidy button. On by default; the button only shows while Apple Intelligence is on.
    public var tidyTabs: Bool = true
    /// Arc Max's Tidy Tab Titles (renamePinnedTabsEnabled): a tab you pin gets a shorter name from the
    /// Mac's Apple Intelligence model. Off by default: it renames, where Tidy waits for a click.
    public var tidyTabTitles: Bool = false
    /// Settings ▸ Max ▸ "Responsive tab titles", Cra's own, not in Arc (after Dia's demo): a tab title that doesn't fit its
    /// sidebar row shows a shorter one that the Mac's Apple Intelligence model writes for the row's width
    /// (`ResponsiveTitle`). Off by default, as Max's other features that change the sidebar are; with it off, no title
    /// changes and the model is never asked.
    public var responsiveTabTitles: Bool = false
    /// Arc Max's Tidy Downloads (renameDownloadsEnabled): a finished download gets a readable name from
    /// the Mac's Apple Intelligence model. Off by default, like Arc Max.
    public var tidyDownloads: Bool = false
    /// Max ▸ Tidy Group Names (Cra's own, Victor 3 Dec 2026): a folder ⌘-clicked links make ("Group 1",
    /// LinkGroupFolder) gets a short name from its tabs by the Mac's Apple Intelligence model (LinkGroupNames).
    /// Off by default, as Max's other renames are.
    public var tidyGroupNames: Bool = false
    /// Max ▸ Add color to new tab groups (Cra's own): on Open folders on cards, a group that first holds tabs from two or
    /// more sites gets one of Dia's colors from its pages' colors, picked with its tab titles by the Mac's Apple
    /// Intelligence model (GroupAutoColor). Off by default, as Max's other features that change the sidebar are.
    public var groupAutoColor: Bool = false
    /// Settings ▸ Max ▸ "Add emoji to new tab groups", Cra's own, not in Arc (after Dia, whose cloud AI picks a group's
    /// emoji), off by default: on Open folders on cards, a group in Today that first holds tabs from two or more sites
    /// gets one emoji that the Mac's Apple Intelligence model picks from its tab titles (`GroupEmoji`).
    public var groupEmoji: Bool = false
    /// Arc Max's 5-Second Previews (hoverCardsEnabled, Arc's hover cards): hover or Shift-hover
    /// on a link generates a summary of the webpage using the Mac's Apple Intelligence model.
    /// Off by default, like Arc Max.
    public var fiveSecondPreviews: Bool = false
    /// Arc Max's Ask on Page (askOnPageEnabled): ⌘F's bar finds or asks the Mac's Apple Intelligence
    /// model a question about the page. Off by default, like Arc Max.
    public var askOnPage: Bool = false
    /// Arc Max's Instant Links (instantLinksEnabled): Shift-Return on a search in ⌘T has the Mac's
    /// Apple Intelligence model turn it into searches, and opens the top results. Off by default, like Arc Max.
    public var instantLinks: Bool = false
    /// Arc Max's ChatGPT in the Command Bar (gptSiteSearchEnabled, #828): "ChatGPT" and Tab in ⌘T, or ⌥⌘G, asks
    /// ChatGPT on chatgpt.com, as in Arc. Off by default, like Arc Max.
    public var chatGPTInCommandBar: Bool = false
    /// Max ▸ Notify Me (Cra's own, after Safari's): Cra checks a watched page on a schedule and asks the Mac's Apple
    /// Intelligence model whether it changed the way the person described (PageWatch). Off by default, as Max's
    /// other features are.
    public var notifyMe: Bool = false
    /// Arc's per-profile Download location (#190), by DownloadLocation.key(profileID:). A profile
    /// that isn't here saves to the Downloads folder without asking.
    public var downloadLocations: [String: DownloadLocation] = [:]
    /// Arc's per-profile "New documents" (#375), by NewDocumentApp.key(profileID:): the app the
    /// command bar's "New …" command opens. A profile that isn't here has none (Arc's "——").
    public var newDocumentApps: [String: NewDocumentApp] = [:]
    /// Arc's per-profile "Archive tabs after" (#693), by DownloadLocation.key(profileID:): "never" or an
    /// AutoArchiveThreshold's name. Default's stays `autoArchive`/`autoArchiveEnabled`; a profile that isn't
    /// here archives as Default does (`autoArchive(profileID:)`). Strings, so a name from a newer Cra
    /// can't fail the file.
    public var profileAutoArchive: [String: String] = [:]
    /// Each profile's "Ask to clean up tabs" (CleanUpTabsAsk), by DownloadLocation.key(profileID:): a profile that isn't
    /// here asks never. Strings, so a name from a newer Cra can't fail the file.
    public var askToCleanUpTabs: [String: String] = [:]
    /// The sidebar's card for old tabs (OldTabsCard), by Space id: when it was last answered there, and whether Not Now was.
    public var oldTabsCardAnswers: [String: OldTabsCard.Answered] = [:]
    /// Settings ▸ Privacy ▸ "Send anonymous data to Cra" (Discussion #1282): off, Cra itself sends
    /// nothing, whatever the two settings below say: no daily check-in, no usage stats, no crash
    /// report (AppSettings.sendsCheckIn, sendsUsageStats, crashReportsInEffect). On by default.
    public var sendAnonymousData: Bool = true
    /// Settings ▸ Privacy ▸ "Share anonymous usage stats" and onboarding's Privacy step (Dia's
    /// "Help improve Dia" row): a daily UsageStats report. Off unless the user turns it on.
    public var shareUsageStats: Bool = false
    /// Settings ▸ Privacy ▸ Crash reports: after a crash Cra asks before sending the report
    /// (CrashReports.reduce), sends it without asking, or never.
    public var crashReports: CrashReportChoice = .ask
    /// The sidebar's "Help improve Cra" card was answered (Share, its ✕) or onboarding's Privacy
    /// step was passed: the card doesn't come back (SharingPrompt).
    public var askedToShare: Bool = false
    /// The "Cra updated!" card's Star on GitHub row was clicked: the row doesn't come back
    /// (UpdatedCardRow.rows). Syncs, since the star is the person's, not the Mac's.
    public var askedToStar: Bool = false

    public func downloadLocation(profileID: UUID?) -> DownloadLocation {
        downloadLocations[DownloadLocation.key(profileID: profileID)] ?? DownloadLocation()
    }

    public mutating func setDownloadLocation(_ location: DownloadLocation, profileID: UUID?) {
        downloadLocations[DownloadLocation.key(profileID: profileID)] = location == DownloadLocation() ? nil : location
    }

    /// A save panel saved `file` for this profile (#1091): its next panel opens in that folder.
    public mutating func rememberSave(_ file: URL, profileID: UUID?) {
        var l = downloadLocation(profileID: profileID)
        l.lastSaveFolder = file.deletingLastPathComponent().path
        setDownloadLocation(l, profileID: profileID)
    }

    public init() {}

    public static func siteKey(for url: String) -> String? {
        URL(string: url)?.host?.lowercased().replacingOccurrences(of: "www.", with: "")
    }
    /// Arc's "Links from other apps open in Little Arc" (URLs handed over by other apps
    /// open in a small disposable window instead of a sidebar tab).
    public var openExternalLinksInLittleWindow: Bool {
        get { defaultLinkDestination.isLittleWindow }
        set {
            guard newValue != openExternalLinksInLittleWindow else { return }
            defaultLinkDestination = newValue ? .littleWindowInUse : .mostRecentSpace
        }
    }
    /// Hosts Arc puts in Developer Mode by itself, on any port: localhost, 127.0.0.1 and any
    /// *.localhost, not [::1] (Arc 1.172, checked live 8 Nov 2026).
    public static func isDefaultDeveloperHost(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".localhost")
    }
    public func isDeveloperMode(url: String) -> Bool {
        guard let k = AppSettings.siteKey(for: url) else { return false }
        return developerHosts.contains(k)
            || (Self.isDefaultDeveloperHost(k) && !disabledDefaultDeveloperHosts.contains(k))
    }
    /// Whether a page shown alone carries a bar above it: the toolbar while it is shown, and
    /// Arc's developer bar on a Developer Mode site even with the toolbar hidden (#185). A
    /// split's panes always carry bars (#178); the shell adds that rule.
    public func showsBar(above url: String?) -> Bool {
        showToolbar || url.map(isDeveloperMode) == true
    }
    public mutating func toggleDeveloperMode(url: String) {
        guard let k = AppSettings.siteKey(for: url) else { return }
        let on = isDeveloperMode(url: url)
        if Self.isDefaultDeveloperHost(k) {
            developerHosts.remove(k)
            if on { disabledDefaultDeveloperHosts.insert(k) } else { disabledDefaultDeveloperHosts.remove(k) }
        } else if on { developerHosts.remove(k) } else { developerHosts.insert(k) }
    }
    /// Whether ↻ and ⌘R reload this page's site ignoring the cache (#942).
    public func refreshesIgnoringCache(url: String) -> Bool {
        AppSettings.siteKey(for: url).map(ignoreCacheHosts.contains) ?? false
    }
    public mutating func setRefreshIgnoresCache(_ on: Bool, url: String) {
        guard let k = AppSettings.siteKey(for: url) else { return }
        if on { ignoreCacheHosts.insert(k) } else { ignoreCacheHosts.remove(k) }
    }
    /// Whether leaving a video tab on this page's site opens Picture in Picture.
    public func allowsAutoPictureInPicture(url: String) -> Bool {
        AppSettings.siteKey(for: url).flatMap { autoPictureInPictureSites[$0] } ?? autoPictureInPicture
    }
    /// Whether the Site Control Center has the switch on this page: Arc's is only on https pages (#2320). A site with a
    /// choice of its own has it on http too, since the switch is what takes that choice back.
    public func showsAutoPictureInPicture(url: String) -> Bool {
        guard let k = AppSettings.siteKey(for: url) else { return false }
        return URL(string: url)?.scheme?.lowercased() == "https" || autoPictureInPictureSites[k] != nil
    }
    /// The Site Control Center's switch: flips this site only. A site switched back to the setting
    /// for every site follows that setting again.
    public mutating func toggleAutoPictureInPicture(url: String) {
        guard let k = AppSettings.siteKey(for: url) else { return }
        let on = !allowsAutoPictureInPicture(url: url)
        autoPictureInPictureSites[k] = on == autoPictureInPicture ? nil : on
    }
    /// Settings saved without `toolbarDefaultMigrated` take the toolbar from Arc's View ▸
    /// Show Toolbar (nil without Arc: off), once. Arc's preference is read only then.
    public mutating func migrateToolbarDefault(arcShowsToolbar: @autoclosure () -> Bool?) {
        guard !toolbarDefaultMigrated else { return }
        showToolbar = arcShowsToolbar() ?? false
        toolbarDefaultMigrated = true
    }
}

/// One browser window. Each window shows its own space and remembers its own
/// open tab per space; spaces and tabs themselves are shared (Arc).
public struct WindowSession: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var focusedSpaceID: UUID?
    public var selectedTabPerSpace: [UUID: UUID] = [:]
    public var frame: String?
    public var sidebarVisible = true
    /// In macOS full screen (the green button, ⌃⌘F; not a page's video), so the window opens in
    /// full screen again (#426). `frame` stays the windowed frame it leaves full screen to.
    public var fullScreen = false
    /// Incognito windows show a space of their own, never saved (SidebarStore.addIncognitoWindow).
    public var isIncognito = false
    /// The window's own open and closed folders (FolderState, #1664): Arc's per-window `expandedItems`.
    public var folders = FolderState()

    public init(id: UUID = UUID(), focusedSpaceID: UUID? = nil, selectedTabPerSpace: [UUID: UUID] = [:], frame: String? = nil,
                sidebarVisible: Bool = true, fullScreen: Bool = false, isIncognito: Bool = false, folders: FolderState = FolderState()) {
        self.id = id
        self.focusedSpaceID = focusedSpaceID
        self.selectedTabPerSpace = selectedTabPerSpace
        self.frame = frame
        self.sidebarVisible = sidebarVisible
        self.fullScreen = fullScreen
        self.isIncognito = isIncognito
        self.folders = folders
    }
}

public struct WindowPrefs: Codable, Equatable {
    public var sidebarWidth: Double = 328
    /// With `collapsedTabGroups` and `peekedFolders`: the folders of the window last changed (`lastFolders`, #1664). Each
    /// window keeps its own in WindowSession.folders; these are what builds before #1664 read.
    public var expandedFolders: Set<UUID> = []
    public var collapsedTabGroups: Set<UUID> = []
    public var collapsedPinnedSpaces: Set<UUID> = []
    /// Arc's topAppsEmptyStateDismissedForProfiles: favorites containers whose empty-state card
    /// ("Drag to add Favorites") was closed with its ×. It stays closed.
    public var favoritesEmptyStateDismissed: Set<UUID> = []
    /// Arc's commandBarSearchSuggestionsPrivacyHasBeenExplicitlyDismissed: Dismiss on the command bar's
    /// "We talk to your search engine…" banner. The (i) that opens it stays gone (SearchSuggestionsNotice).
    public var searchSuggestionsNoticeDismissed: Bool = false
    public var peekedFolders: [UUID: [UUID]] = [:]
    /// Open browser windows, restored at launch. Never empty.
    public var windows: [WindowSession] = [WindowSession()]

    /// What is written to windows.json: incognito windows are never restored.
    public var withoutIncognito: WindowPrefs {
        var p = self
        p.windows.removeAll { $0.isIncognito }
        return p
    }
    /// Last Little Window size (Arc: LittleBrowserWindow_size).
    public var littleWindowSize: String?
    /// The sidebar as it was last hidden or shown (⌘S, a drag of its edge), in any window: what a new
    /// window opens with, incognito and Blank Windows too. Arc's sidebarViewPreferences.sidebarMode (#644).
    public var sidebarVisibleInNewWindows = true
    /// The profile picked for each site in a Little Window (Arc's domainToProfilePreferences).
    public var siteProfiles = SiteProfiles()

    public init(sidebarWidth: Double = 328, expandedFolders: Set<UUID> = [], collapsedPinnedSpaces: Set<UUID> = [],
                favoritesEmptyStateDismissed: Set<UUID> = [], peekedFolders: [UUID: [UUID]] = [:],
                windows: [WindowSession] = [WindowSession()], littleWindowSize: String? = nil, sidebarVisibleInNewWindows: Bool = true) {
        self.sidebarWidth = sidebarWidth
        self.expandedFolders = expandedFolders
        self.collapsedPinnedSpaces = collapsedPinnedSpaces
        self.favoritesEmptyStateDismissed = favoritesEmptyStateDismissed
        self.peekedFolders = peekedFolders
        self.windows = windows
        self.littleWindowSize = littleWindowSize
        self.sidebarVisibleInNewWindows = sidebarVisibleInNewWindows
    }
}

public struct HistoryEntry: Codable, Equatable {
    public var url: String
    public var title: String
    public var lastVisit: Date
    public var visitCount: Int
    /// The profiles the page was visited in (CommandBarProfileScope.key), so the command bar of a
    /// space on one profile doesn't suggest what was browsed on another (#609). nil for an entry
    /// saved before Cra kept them: its profile isn't known, and it is suggested everywhere as before.
    public var profiles: [String]? = nil
    /// How often the address was entered in the command bar (typed, or an Open URL or visited-page row
    /// picked; not a search), as Chromium's typed_count: ⌘T completes a site's name to the address typed
    /// most on it (TypedCompletion, #667). nil for never, so older files load and save as they were.
    public var typedCount: Int? = nil

    public init(url: String, title: String, lastVisit: Date, visitCount: Int) {
        self.url = url
        self.title = title
        self.lastVisit = lastVisit
        self.visitCount = visitCount
    }
}

/// Signals the command bar learns from, mirroring Arc's
/// StorableCommandBarAdditionalRanking.json (recentlySwitchedToTabs,
/// queriesToSelectedArchetype, typeTravelUsage).
public struct RankingData: Codable, Equatable {
    public var recentlySwitchedToTabs: [UUID: [Date]] = [:]
    public var queriesToSelected: [String: String] = [:]
    public var commandUsage: [String: Int] = [:]

    public init(recentlySwitchedToTabs: [UUID: [Date]] = [:], queriesToSelected: [String: String] = [:], commandUsage: [String: Int] = [:]) {
        self.recentlySwitchedToTabs = recentlySwitchedToTabs
        self.queriesToSelected = queriesToSelected
        self.commandUsage = commandUsage
    }
}


// Tolerant decoding so new preference keys never reset the file.
extension AppSettings {
    /// Keys earlier versions wrote; read once and replaced.
    private enum LegacyKeys: String, CodingKey { case openExternalLinksInLittleWindow, blockAdsAndTrackers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let days = try? c.decodeIfPresent(Int.self, forKey: .autoArchiveDays) {
            autoArchive = AutoArchiveThreshold(days: days)
        } else {
            autoArchive = (try? c.decodeIfPresent(AutoArchiveThreshold.self, forKey: .autoArchive)) ?? .twelveHours
        }
        // An initializer doesn't run didSet.
        autoArchiveDays = autoArchive.longerThanArc ? autoArchive.days : nil
        searchEngine = (try? c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine)) ?? .google
        customSearchEngines = (try? c.decodeIfPresent([CustomSearchEngine].self, forKey: .customSearchEngines)) ?? []
        siteSearchAddresses = (try? c.decodeIfPresent([String: String].self, forKey: .siteSearchAddresses)) ?? [:]
        newTabsAtTop = try c.decodeIfPresent(Bool.self, forKey: .newTabsAtTop) ?? true
        newFoldersAtTop = try c.decodeIfPresent(Bool.self, forKey: .newFoldersAtTop) ?? false
        if try c.decodeIfPresent(Bool.self, forKey: .newTabButtonDefaultMigrated) == true {
            newTabButtonAtTop = try c.decodeIfPresent(Bool.self, forKey: .newTabButtonAtTop) ?? true
        }
        showStatusBar = try c.decodeIfPresent(Bool.self, forKey: .showStatusBar) ?? true
        // Without the mark, `showToolbar` waits for migrateToolbarDefault(arcShowsToolbar:).
        toolbarDefaultMigrated = try c.decodeIfPresent(Bool.self, forKey: .toolbarDefaultMigrated) == true
        if toolbarDefaultMigrated {
            showToolbar = try c.decodeIfPresent(Bool.self, forKey: .showToolbar) ?? false
        }
        toolbarShowsFullURL = try c.decodeIfPresent(Bool.self, forKey: .toolbarShowsFullURL) ?? false
        memberName = try? c.decode(String.self, forKey: .memberName)
        autoHideToolbar = try c.decodeIfPresent(Bool.self, forKey: .autoHideToolbar) ?? false
        revealToolbarAtOnce = try c.decodeIfPresent(Bool.self, forKey: .revealToolbarAtOnce) ?? false
        autoHideLittleWindowToolbar = try c.decodeIfPresent(Bool.self, forKey: .autoHideLittleWindowToolbar) ?? false
        autoHidePeekToolbar = try c.decodeIfPresent(Bool.self, forKey: .autoHidePeekToolbar) ?? false
        peekClosesOnBack = try c.decodeIfPresent(Bool.self, forKey: .peekClosesOnBack) ?? false
        hasSeenImportPrompt = try c.decodeIfPresent(Bool.self, forKey: .hasSeenImportPrompt) ?? false
        introPlayed = try c.decodeIfPresent(Bool.self, forKey: .introPlayed) ?? false
        developerHosts = try c.decodeIfPresent(Set<String>.self, forKey: .developerHosts) ?? []
        disabledDefaultDeveloperHosts = try c.decodeIfPresent(Set<String>.self, forKey: .disabledDefaultDeveloperHosts) ?? []
        ignoreCacheHosts = try c.decodeIfPresent(Set<String>.self, forKey: .ignoreCacheHosts) ?? []
        chromeEngine = try c.decodeIfPresent(Bool.self, forKey: .chromeEngine) ?? true
        sidePanelHeaderAbove = try c.decodeIfPresent(Bool.self, forKey: .sidePanelHeaderAbove) ?? false
        extensionPopupsAttachedToIcon = try c.decodeIfPresent(Bool.self, forKey: .extensionPopupsAttachedToIcon) ?? false
        autoPictureInPicture = try c.decodeIfPresent(Bool.self, forKey: .autoPictureInPicture) ?? true
        autoPictureInPictureOnSpaceSwitch = try c.decodeIfPresent(Bool.self, forKey: .autoPictureInPictureOnSpaceSwitch) ?? false
        pictureInPictureTucksAway = try c.decodeIfPresent(Bool.self, forKey: .pictureInPictureTucksAway) ?? false
        fullscreenVideosOwnSpace = try c.decodeIfPresent(Bool.self, forKey: .fullscreenVideosOwnSpace) ?? false
        autoPictureInPictureSites = (try? c.decodeIfPresent([String: Bool].self, forKey: .autoPictureInPictureSites)) ?? [:]
        let old = try decoder.container(keyedBy: LegacyKeys.self)
        let oldMaster = try old.decodeIfPresent(Bool.self, forKey: .blockAdsAndTrackers) ?? true
        adAwayEnabled = try c.decodeIfPresent(Bool.self, forKey: .adAwayEnabled) ?? oldMaster
        anudeepEnabled = try c.decodeIfPresent(Bool.self, forKey: .anudeepEnabled) ?? oldMaster
        disabledCustomBlocklists = (try? c.decodeIfPresent([String].self, forKey: .disabledCustomBlocklists)) ?? []
        personalBlockFilters = try c.decodeIfPresent(String.self, forKey: .personalBlockFilters)
        let addresses = (try? c.decodeIfPresent([String].self, forKey: .customBlocklists)) ?? []
        pausedFilterHosts = try c.decodeIfPresent(Set<String>.self, forKey: .pausedFilterHosts)
        favoriteBadgeOffHosts = try c.decodeIfPresent(Set<String>.self, forKey: .favoriteBadgeOffHosts)
        let previousPersonalSetting = try c.decodeIfPresent(Bool.self, forKey: .personalFiltersEnabled)
        let legacyMasterOff = !c.contains(.adAwayEnabled) && !c.contains(.anudeepEnabled) && !oldMaster
        personalFiltersEnabled = previousPersonalSetting ?? !legacyMasterOff
        customBlocklists = addresses
        strictListsVersion = try c.decodeIfPresent(Int.self, forKey: .strictListsVersion) ?? 0
        upgradeStrictLists()
        if legacyMasterOff {
            for address in customBlocklists { setFilterList(address, enabled: false) }
        }
        if let d = try? c.decodeIfPresent(LinkDestination.self, forKey: .defaultLinkDestination) {
            defaultLinkDestination = d
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            openExternalLinksInLittleWindow = try legacy.decodeIfPresent(Bool.self, forKey: .openExternalLinksInLittleWindow) ?? true
        }
        // Settings from before Air Traffic Control get Arc's Google Meet route once.
        linkRoutes = c.contains(.linkRoutes) ? (try? c.decode([LinkRoute].self, forKey: .linkRoutes)) ?? [] : [.googleMeet]
        peekLinksToOtherSites = try c.decodeIfPresent(Bool.self, forKey: .peekLinksToOtherSites) ?? true
        appLinks = (try? c.decodeIfPresent(WebAppLinkPolicy.self, forKey: .appLinks)) ?? .default
        peekInEveryTab = try c.decodeIfPresent(Bool.self, forKey: .peekInEveryTab) ?? false
        peekExpandInSourceTab = try c.decodeIfPresent(Bool.self, forKey: .peekExpandInSourceTab) ?? false
        peekOnShiftClick = try c.decodeIfPresent(Bool.self, forKey: .peekOnShiftClick) ?? true
        littleWindowShortcutEverywhere = try c.decodeIfPresent(Bool.self, forKey: .littleWindowShortcutEverywhere) ?? true
        if try c.decodeIfPresent(Bool.self, forKey: .littleWindowOnOptionCommandClickDefaultMigrated) == true {
            littleWindowOnOptionCommandClick = try c.decodeIfPresent(Bool.self, forKey: .littleWindowOnOptionCommandClick) ?? true
        }
        openLinksInForeground = try c.decodeIfPresent(Bool.self, forKey: .openLinksInForeground) ?? false
        splitMorePanes = try c.decodeIfPresent(Bool.self, forKey: .splitMorePanes) ?? false
        splitGrid = try c.decodeIfPresent(Bool.self, forKey: .splitGrid) ?? false
        if try c.decodeIfPresent(Bool.self, forKey: .splitStacksDefaultMigrated) == true {
            splitStacks = try c.decodeIfPresent(Bool.self, forKey: .splitStacks) ?? true
        }
        splitMiddleClickAddsPane = try c.decodeIfPresent(Bool.self, forKey: .splitMiddleClickAddsPane) ?? false
        groupCommandClickedLinks = try c.decodeIfPresent(Bool.self, forKey: .groupCommandClickedLinks) ?? false
        optionShiftClickOpensTabInGroup = try c.decodeIfPresent(Bool.self, forKey: .optionShiftClickOpensTabInGroup) ?? false
        linksStayInPinnedFolders = try c.decodeIfPresent(Bool.self, forKey: .linksStayInPinnedFolders) ?? false
        openPinnedTabsInToday = try c.decodeIfPresent(Bool.self, forKey: .openPinnedTabsInToday) ?? false
        folderCards = try c.decodeIfPresent(Bool.self, forKey: .folderCards) ?? false
        tabColors = try c.decodeIfPresent(Bool.self, forKey: .tabColors) ?? false
        manualTabHeaders = try c.decodeIfPresent(Bool.self, forKey: .manualTabHeaders) ?? false
        moreFolderIcons = try c.decodeIfPresent(Bool.self, forKey: .moreFolderIcons) ?? false
        siteIconsOnFolders = try c.decodeIfPresent(Bool.self, forKey: .siteIconsOnFolders) ?? true
        // A color this Cra can't read, such as one a newer Cra adds, is left out, not a settings.json that can't be read.
        recentGroupColors = (try? c.decodeIfPresent([String].self, forKey: .recentGroupColors))?
            .compactMap(GroupColor.init(rawValue:)) ?? []
        switchTabsFromBehind = try c.decodeIfPresent(Bool.self, forKey: .switchTabsFromBehind) ?? false
        recentTabsInCurrentSpace = try c.decodeIfPresent(Bool.self, forKey: .recentTabsInCurrentSpace) ?? false
        tabSwitcherRingsAcrossSpaces = try c.decodeIfPresent(Bool.self, forKey: .tabSwitcherRingsAcrossSpaces) ?? false
        tabHoverCard = try c.decodeIfPresent(Bool.self, forKey: .tabHoverCard) ?? false
        if try c.decodeIfPresent(Bool.self, forKey: .backgroundTabsBelowCurrentDefaultMigrated) == true {
            backgroundTabsBelowCurrent = try c.decodeIfPresent(Bool.self, forKey: .backgroundTabsBelowCurrent) ?? true
        }
        folderPreviews = try c.decodeIfPresent(Bool.self, forKey: .folderPreviews) ?? true
        hapticFeedbackOnReorder = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedbackOnReorder) ?? true
        hapticFeedbackOnSpaceSwipe = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedbackOnSpaceSwipe) ?? true
        swipeBetweenSpaces = try c.decodeIfPresent(Bool.self, forKey: .swipeBetweenSpaces) ?? true
        if try c.decodeIfPresent(Bool.self, forKey: .warnBeforeQuittingDefaultMigrated) == true {
            warnBeforeQuitting = try c.decodeIfPresent(Bool.self, forKey: .warnBeforeQuitting) ?? true
        }
        powerSavingMode = try c.decodeIfPresent(Bool.self, forKey: .powerSavingMode) ?? false
        powerSavingOnBatteryOnly = try c.decodeIfPresent(Bool.self, forKey: .powerSavingOnBatteryOnly) ?? false
        powerSavingLowBatteryOnly = try c.decodeIfPresent(Bool.self, forKey: .powerSavingLowBatteryOnly) ?? false
        keepInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .keepInMenuBar) ?? false
        autoArchiveEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoArchiveEnabled) ?? true
        autoArchiveToast = (try? c.decodeIfPresent(Bool.self, forKey: .autoArchiveToast)) ?? true
        tabSleepTimerEnabled = try c.decodeIfPresent(Bool.self, forKey: .tabSleepTimerEnabled) ?? true
        tabSleepAfter = (try? c.decodeIfPresent(TabSleepThreshold.self, forKey: .tabSleepAfter)) ?? .fourHours
        tabSleepOnMemoryPressure = try c.decodeIfPresent(Bool.self, forKey: .tabSleepOnMemoryPressure) ?? false
        tabSleepAtCriticalMemory = (try? c.decodeIfPresent(Bool.self, forKey: .tabSleepAtCriticalMemory)) ?? true
        translateWithGoogle = (try? c.decodeIfPresent(Bool.self, forKey: .translateWithGoogle)) ?? false
        adBlocker = (try? c.decodeIfPresent(AdBlocker.self, forKey: .adBlocker)) ?? .cra
        keepActiveSites = (try? c.decodeIfPresent([KeepActiveSite].self, forKey: .keepActiveSites)) ?? []
        httpsOnly = try c.decodeIfPresent(Bool.self, forKey: .httpsOnly) ?? false
        fingerprintingProtection = try c.decodeIfPresent(Bool.self, forKey: .fingerprintingProtection) ?? false
        websiteAppearance = (try? c.decodeIfPresent(WebsiteAppearance.self, forKey: .websiteAppearance)) ?? .automatic
        soundEffects = try c.decodeIfPresent(Bool.self, forKey: .soundEffects) ?? true
        showLaunchAnimation = try c.decodeIfPresent(Bool.self, forKey: .showLaunchAnimation) ?? true
        mediaLibraryEnabled = try c.decodeIfPresent(Bool.self, forKey: .mediaLibraryEnabled) ?? false
        tabContainersEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .tabContainersEnabled)) ?? true
        mediaFolders = (try? c.decodeIfPresent([MediaLibrary.Folder].self, forKey: .mediaFolders)) ?? MediaLibrary.Folder.allCases
        mediaHidden = (try? c.decodeIfPresent([String].self, forKey: .mediaHidden)) ?? []
        littleWindowArchiveAfter = (try? c.decodeIfPresent(LittleWindowArchive.self, forKey: .littleWindowArchiveAfter)) ?? .sixHours
        restoreWindows = try c.decodeIfPresent(Bool.self, forKey: .restoreWindows) ?? true
        startOnNewTab = try c.decodeIfPresent(Bool.self, forKey: .startOnNewTab) ?? false
        language = try? c.decodeIfPresent(String.self, forKey: .language)
        newTabOpens = (try? c.decodeIfPresent(NewTabOpens.self, forKey: .newTabOpens)) ?? .commandBar
        newTabPageAddress = (try? c.decodeIfPresent(String.self, forKey: .newTabPageAddress)) ?? ""
        homeHiddenSites = (try? c.decodeIfPresent([String].self, forKey: .homeHiddenSites)) ?? []
        homePage = (try? c.decodeIfPresent(HomePageChoices.self, forKey: .homePage)) ?? HomePageChoices()
        shareThemeWithWebsites = try c.decodeIfPresent(Bool.self, forKey: .shareThemeWithWebsites) ?? true
        blockCookieBanners = try c.decodeIfPresent(Bool.self, forKey: .blockCookieBanners) ?? false
        allowAppleEventsJavaScript = try c.decodeIfPresent(Bool.self, forKey: .allowAppleEventsJavaScript) ?? false
        pageTopWindowDrag = try c.decodeIfPresent(Bool.self, forKey: .pageTopWindowDrag) ?? true
        disableSidebarEmptyWindowDrag = try c.decodeIfPresent(Bool.self, forKey: .disableSidebarEmptyWindowDrag) ?? false
        boostsEnabled = try c.decodeIfPresent(Bool.self, forKey: .boostsEnabled) ?? true
        favoritePreviews = try c.decodeIfPresent(Bool.self, forKey: .favoritePreviews) ?? true
        recentPagesPreviews = try c.decodeIfPresent(Bool.self, forKey: .recentPagesPreviews) ?? true
        outlookMailPreviews = try c.decodeIfPresent(Bool.self, forKey: .outlookMailPreviews) ?? true
        outlookCalendarPreviews = try c.decodeIfPresent(Bool.self, forKey: .outlookCalendarPreviews) ?? true
        notionCalendarPreviews = try c.decodeIfPresent(Bool.self, forKey: .notionCalendarPreviews) ?? true
        pullRequestPreviews = try c.decodeIfPresent(Bool.self, forKey: .pullRequestPreviews) ?? true
        favoriteLogoOutline = try c.decodeIfPresent(Bool.self, forKey: .favoriteLogoOutline) ?? false
        liveCalendar = try c.decodeIfPresent(Bool.self, forKey: .liveCalendar) ?? true
        calendarHoverPreview = try c.decodeIfPresent(Bool.self, forKey: .calendarHoverPreview) ?? true
        calendarTimeToNextMeeting = try c.decodeIfPresent(Bool.self, forKey: .calendarTimeToNextMeeting) ?? true
        calendarMeetingLink = (try? c.decodeIfPresent(CalendarPreview.LinkTiming.self, forKey: .calendarMeetingLink)) ?? .twoMinutes
        searchSuggestions = try c.decodeIfPresent(Bool.self, forKey: .searchSuggestions) ?? true
        if try c.decodeIfPresent(Bool.self, forKey: .commandBarScopeMigrated) == true {
            commandBarCurrentSpaceOnly = try c.decodeIfPresent(Bool.self, forKey: .commandBarCurrentSpaceOnly) ?? true
        }
        followSidebarOrderOnClose = try c.decodeIfPresent(Bool.self, forKey: .followSidebarOrderOnClose) ?? false
        sidebarCloseDirection = (try? c.decode(CloseSuccessor.Direction.self, forKey: .sidebarCloseDirection)) ?? .below
        reopenClosedTabCurrentSpaceOnly = try c.decodeIfPresent(Bool.self, forKey: .reopenClosedTabCurrentSpaceOnly) ?? false
        reuseExistingTabs = try c.decodeIfPresent(Bool.self, forKey: .reuseExistingTabs) ?? false
        commandBarRecentRows = (try? c.decodeIfPresent(Int.self, forKey: .commandBarRecentRows)) ?? CommandBarRowWindow.visibleRows
        commandBarRows = (try? c.decodeIfPresent(Int.self, forKey: .commandBarRows)) ?? CommandBarRowWindow.maxSuggestions
        reopenClosedTabKeepsSelection = try c.decodeIfPresent(Bool.self, forKey: .reopenClosedTabKeepsSelection) ?? false
        fadeUnloadedPinnedTabs = try c.decodeIfPresent(Bool.self, forKey: .fadeUnloadedPinnedTabs) ?? false
        fadeUnloadedTodayTabs = try c.decodeIfPresent(Bool.self, forKey: .fadeUnloadedTodayTabs) ?? false
        fadeUnloadedFavorites = try c.decodeIfPresent(Bool.self, forKey: .fadeUnloadedFavorites) ?? false
        resetPinnedTabsOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .resetPinnedTabsOnLaunch) ?? false
        loadPinnedTabsOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .loadPinnedTabsOnLaunch) ?? false
        renamedPinnedTabsShowPage = try c.decodeIfPresent(Bool.self, forKey: .renamedPinnedTabsShowPage) ?? false
        showLoadedTabsInClosedFolders = try c.decodeIfPresent(Bool.self, forKey: .showLoadedTabsInClosedFolders) ?? false
        commandBarSiteColor = try c.decodeIfPresent(Bool.self, forKey: .commandBarSiteColor) ?? false
        if try c.decodeIfPresent(Bool.self, forKey: .siteSearchHistoryDefaultMigrated) == true {
            siteSearchHistory = try c.decodeIfPresent(Bool.self, forKey: .siteSearchHistory) ?? true
        }
        liquidGlassCommandBar = try c.decodeIfPresent(Bool.self, forKey: .liquidGlassCommandBar) ?? false
        editAddressInPlace = try c.decodeIfPresent(Bool.self, forKey: .editAddressInPlace) ?? false
        suggestionsUnderToolbarAddress = try c.decodeIfPresent(Bool.self, forKey: .suggestionsUnderToolbarAddress) ?? false
        showReaderButton = try c.decodeIfPresent(Bool.self, forKey: .showReaderButton) ?? false
        showSpaceHeaderOnSingleSpace = try c.decodeIfPresent(Bool.self, forKey: .showSpaceHeaderOnSingleSpace) ?? true
        showSpaceHeader = (try? c.decodeIfPresent(Bool.self, forKey: .showSpaceHeader)) ?? true
        sharedFavorites = try c.decodeIfPresent(Bool.self, forKey: .sharedFavorites) ?? false
        favoritesInDraggedOutWindows = (try? c.decodeIfPresent(Bool.self, forKey: .favoritesInDraggedOutWindows)) ?? false
        edgeToEdgeContent = try c.decodeIfPresent(Bool.self, forKey: .edgeToEdgeContent) ?? false
        edgeToEdgeRoundedCorners = try c.decodeIfPresent(Bool.self, forKey: .edgeToEdgeRoundedCorners) ?? false
        pageMargin = (try? c.decodeIfPresent(Double.self, forKey: .pageMargin)) ?? PageMargin.arc
        darkenWebsites = try c.decodeIfPresent(Bool.self, forKey: .darkenWebsites) ?? false
        lightWebsites = try? c.decodeIfPresent([KeepActiveSite].self, forKey: .lightWebsites)
        adaptiveDarkSites = (try? c.decodeIfPresent([String: Bool].self, forKey: .adaptiveDarkSites))
            .flatMap(AdaptiveDarkPolicy.normalizedSites)
        translucentSidebar = try c.decodeIfPresent(Bool.self, forKey: .translucentSidebar) ?? false
        liquidGlassSidebarControls = try c.decodeIfPresent(Bool.self, forKey: .liquidGlassSidebarControls) ?? false
        glassStyle = (try? c.decodeIfPresent(GlassStyle.self, forKey: .glassStyle)) ?? .tinted
        selectedTabGlow = (try? c.decodeIfPresent(SelectedTabGlow.self, forKey: .selectedTabGlow)) ?? .off
        sidebarGlassActiveOnly = try c.decodeIfPresent(Bool.self, forKey: .sidebarGlassActiveOnly) ?? false
        sidebarGlassMonochromeTint = try c.decodeIfPresent(Bool.self, forKey: .sidebarGlassMonochromeTint) ?? false
        sidebarGlassOpacity = Self.clampedSidebarGlassOpacity((try? c.decode(Double.self, forKey: .sidebarGlassOpacity)) ?? Self.defaultSidebarGlassOpacity)
        sidebarFollowsPage = try c.decodeIfPresent(Bool.self, forKey: .sidebarFollowsPage) ?? false
        floatingSidebarOutline = try c.decodeIfPresent(Bool.self, forKey: .floatingSidebarOutline) ?? true
        nowPlayingTint = (try? c.decodeIfPresent(NowPlayingTint.self, forKey: .nowPlayingTint)) ?? .arc
        nowPlayingStyle = (try? c.decodeIfPresent(NowPlayingStyle.self, forKey: .nowPlayingStyle)) ?? .arc
        nowPlayingArtworkGradient = (try? c.decodeIfPresent(Bool.self, forKey: .nowPlayingArtworkGradient)) ?? false
        sidebarPlayer = (try? c.decodeIfPresent(Bool.self, forKey: .sidebarPlayer)) ?? true
        sidebarDensity = (try? c.decodeIfPresent(SidebarDensity.self, forKey: .sidebarDensity)) ?? .arc
        // Cra 0.1.60 saved only the switch: Compact tabs on loads as a 32 pt Tab height.
        tabHeight = (try? c.decodeIfPresent(Double.self, forKey: .tabHeight)) ?? sidebarDensity.tabHeight
        tabTextSize = (try? c.decodeIfPresent(Double.self, forKey: .tabTextSize)) ?? TabSize.arcText
        cornerRoundness = (try? c.decodeIfPresent(Double.self, forKey: .cornerRoundness)) ?? CornerRoundness.arcPercent
        narrowSidebar = try c.decodeIfPresent(Bool.self, forKey: .narrowSidebar) ?? false
        favoritesPerRow = FavoritesLayout.clampedPerRow((try? c.decodeIfPresent(Int.self, forKey: .favoritesPerRow)) ?? FavoritesLayout.arcPerRow)
        stretchLastFavoritesRow = (try? c.decodeIfPresent(Bool.self, forKey: .stretchLastFavoritesRow)) ?? false
        revealHiddenSidebarAtOnce = try c.decodeIfPresent(Bool.self, forKey: .revealHiddenSidebarAtOnce) ?? false
        libraryClickBesideCloses = try c.decodeIfPresent(Bool.self, forKey: .libraryClickBesideCloses) ?? false
        readerFont = (try? c.decodeIfPresent(ReaderSettings.Font.self, forKey: .readerFont)) ?? .serif
        readerTextSize = (try? c.decodeIfPresent(Double.self, forKey: .readerTextSize)) ?? ReaderSettings.defaultSize
        readerWidth = (try? c.decodeIfPresent(ReaderSettings.Width.self, forKey: .readerWidth)) ?? .medium
        readerTheme = (try? c.decodeIfPresent(ReaderSettings.Theme.self, forKey: .readerTheme)) ?? .automatic
        sidebarSide = (try? c.decodeIfPresent(SidebarSide.self, forKey: .sidebarSide)) ?? .left
        perfRecording = try c.decodeIfPresent(Bool.self, forKey: .perfRecording) ?? Self.perfRecordingDefault
        perfHidesSiteNames = try c.decodeIfPresent(Bool.self, forKey: .perfHidesSiteNames) ?? false
        tidyTabs = try c.decodeIfPresent(Bool.self, forKey: .tidyTabs) ?? true
        tidyTabTitles = try c.decodeIfPresent(Bool.self, forKey: .tidyTabTitles) ?? false
        responsiveTabTitles = try c.decodeIfPresent(Bool.self, forKey: .responsiveTabTitles) ?? false
        tidyDownloads = try c.decodeIfPresent(Bool.self, forKey: .tidyDownloads) ?? false
        tidyGroupNames = try c.decodeIfPresent(Bool.self, forKey: .tidyGroupNames) ?? false
        groupAutoColor = try c.decodeIfPresent(Bool.self, forKey: .groupAutoColor) ?? false
        groupEmoji = try c.decodeIfPresent(Bool.self, forKey: .groupEmoji) ?? false
        fiveSecondPreviews = try c.decodeIfPresent(Bool.self, forKey: .fiveSecondPreviews) ?? false
        askOnPage = try c.decodeIfPresent(Bool.self, forKey: .askOnPage) ?? false
        instantLinks = try c.decodeIfPresent(Bool.self, forKey: .instantLinks) ?? false
        chatGPTInCommandBar = try c.decodeIfPresent(Bool.self, forKey: .chatGPTInCommandBar) ?? false
        notifyMe = try c.decodeIfPresent(Bool.self, forKey: .notifyMe) ?? false
        downloadLocations = (try? c.decodeIfPresent([String: DownloadLocation].self, forKey: .downloadLocations)) ?? [:]
        newDocumentApps = NewDocumentApp.decodeMap(try? c.decodeIfPresent([String: String].self, forKey: .newDocumentApps))
        profileAutoArchive = (try? c.decodeIfPresent([String: String].self, forKey: .profileAutoArchive)) ?? [:]
        askToCleanUpTabs = (try? c.decodeIfPresent([String: String].self, forKey: .askToCleanUpTabs)) ?? [:]
        oldTabsCardAnswers = (try? c.decodeIfPresent([String: OldTabsCard.Answered].self, forKey: .oldTabsCardAnswers)) ?? [:]
        sendAnonymousData = try c.decodeIfPresent(Bool.self, forKey: .sendAnonymousData) ?? true
        shareUsageStats = try c.decodeIfPresent(Bool.self, forKey: .shareUsageStats) ?? false
        crashReports = (try? c.decodeIfPresent(CrashReportChoice.self, forKey: .crashReports)) ?? .ask
        askedToShare = try c.decodeIfPresent(Bool.self, forKey: .askedToShare) ?? false
        askedToStar = try c.decodeIfPresent(Bool.self, forKey: .askedToStar) ?? false
    }
}

extension WindowPrefs {
    /// Single-window builds kept the window's state at the top level.
    private enum LegacyKeys: String, CodingKey { case sidebarVisible, focusedSpaceID, selectedTabPerSpace, windowFrame }

    /// Whether a saved window has folders of its own: builds before #1664 kept one set for all windows, at the top level.
    private struct SavesFolders: Decodable {
        private enum Keys: String, CodingKey { case folders }
        let saves: Bool
        init(from decoder: Decoder) throws { saves = (try? decoder.container(keyedBy: Keys.self).contains(.folders)) ?? false }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 328
        expandedFolders = try c.decodeIfPresent(Set<UUID>.self, forKey: .expandedFolders) ?? []
        collapsedTabGroups = try c.decodeIfPresent(Set<UUID>.self, forKey: .collapsedTabGroups) ?? []
        collapsedPinnedSpaces = try c.decodeIfPresent(Set<UUID>.self, forKey: .collapsedPinnedSpaces) ?? []
        favoritesEmptyStateDismissed = try c.decodeIfPresent(Set<UUID>.self, forKey: .favoritesEmptyStateDismissed) ?? []
        searchSuggestionsNoticeDismissed = try c.decodeIfPresent(Bool.self, forKey: .searchSuggestionsNoticeDismissed) ?? false
        peekedFolders = (try? c.decodeIfPresent([UUID: [UUID]].self, forKey: .peekedFolders)) ?? [:]
        if let saved = try? c.decodeIfPresent([WindowSession].self, forKey: .windows), !saved.isEmpty {
            windows = saved
            // A file from before #1664: every window opens with the folders all windows shared.
            let saves = (try? c.decodeIfPresent([SavesFolders].self, forKey: .windows)) ?? []
            for i in windows.indices where !(saves.indices.contains(i) && saves[i].saves) { windows[i].folders = lastFolders }
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            windows = [WindowSession(focusedSpaceID: try legacy.decodeIfPresent(UUID.self, forKey: .focusedSpaceID),
                                     selectedTabPerSpace: try legacy.decodeIfPresent([UUID: UUID].self, forKey: .selectedTabPerSpace) ?? [:],
                                     frame: try legacy.decodeIfPresent(String.self, forKey: .windowFrame),
                                     sidebarVisible: try legacy.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? true,
                                     folders: lastFolders)]
        }
        littleWindowSize = try c.decodeIfPresent(String.self, forKey: .littleWindowSize)
        // Files from before #644 carry no choice: the first saved window's sidebar stands in for it.
        sidebarVisibleInNewWindows = try c.decodeIfPresent(Bool.self, forKey: .sidebarVisibleInNewWindows)
            ?? windows.first?.sidebarVisible ?? true
        siteProfiles = (try? c.decodeIfPresent(SiteProfiles.self, forKey: .siteProfiles)) ?? SiteProfiles()
    }
}

extension WindowSession {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        focusedSpaceID = try c.decodeIfPresent(UUID.self, forKey: .focusedSpaceID)
        selectedTabPerSpace = try c.decodeIfPresent([UUID: UUID].self, forKey: .selectedTabPerSpace) ?? [:]
        frame = try c.decodeIfPresent(String.self, forKey: .frame)
        sidebarVisible = try c.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? true
        fullScreen = try c.decodeIfPresent(Bool.self, forKey: .fullScreen) ?? false
        folders = (try? c.decodeIfPresent(FolderState.self, forKey: .folders)) ?? FolderState()
    }
}

extension Space {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        // A name saved before the limit, or by another Mac, loads as it was: the limit applies where a
        // name is typed, and menus abbreviate a long one (SpaceMenuTitle), so loading never rewrites it.
        title = try c.decode(String.self, forKey: .title)
        emoji = try c.decode(String.self, forKey: .emoji)
        theme = try c.decode(SpaceTheme.self, forKey: .theme)
        // Spaces saved while favorites were shared get a container on load (SidebarStore.repair).
        favoritesContainerID = try c.decodeIfPresent(UUID.self, forKey: .favoritesContainerID) ?? UUID()
        pinnedContainerID = try c.decode(UUID.self, forKey: .pinnedContainerID)
        todayContainerID = try c.decode(UUID.self, forKey: .todayContainerID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        profileID = try c.decodeIfPresent(UUID.self, forKey: .profileID)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        // A picture is a small PNG the app made (SpaceIconImage). Bytes far past that size came from
        // somewhere else (a hand-edited or synced file) and are dropped rather than decoded.
        iconImage = try c.decodeIfPresent(Data.self, forKey: .iconImage).flatMap { $0.count <= Space.maxIconImageBytes ? $0 : nil }
        iconImageTinted = try c.decodeIfPresent(Bool.self, forKey: .iconImageTinted)
        standaloneWindowID = try c.decodeIfPresent(UUID.self, forKey: .standaloneWindowID)
        tornOffFromSpaceID = try? c.decodeIfPresent(UUID.self, forKey: .tornOffFromSpaceID)
        searchEngine = try c.decodeIfPresent(String.self, forKey: .searchEngine)
        // Not one Cra wrote (a hand edit): no picture, and the rest of the sidebar loads.
        homeBackground = (try? c.decodeIfPresent(HomeBackground.self, forKey: .homeBackground)) ?? nil
        homeSites = (try? c.decodeIfPresent(HomeSpaceSites.self, forKey: .homeSites)) ?? nil
        defaultContainerID = try? c.decodeIfPresent(UUID.self, forKey: .defaultContainerID)
        locked = try? c.decodeIfPresent(Bool.self, forKey: .locked)
        // Edit Space… → Save in 0.1.31 and older wrote 🌱 beside a space's symbol, and the sidebar
        // drew both stacked (#205). The symbol was the space's icon, so the emoji beside it goes.
        if symbol?.isEmpty == false { emoji = "" }
        if iconImage?.isEmpty == false { emoji = ""; symbol = nil }
    }
}

extension TabData {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        savedURL = try c.decodeIfPresent(String.self, forKey: .savedURL) ?? url
        savedTitle = try c.decodeIfPresent(String.self, forKey: .savedTitle) ?? ""
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        timeLastActiveAt = try c.decodeIfPresent(Date.self, forKey: .timeLastActiveAt)
        activeTabBeforeCreationID = try c.decodeIfPresent(UUID.self, forKey: .activeTabBeforeCreationID)
        referrerID = try c.decodeIfPresent(UUID.self, forKey: .referrerID)
        faviconKey = try c.decodeIfPresent(String.self, forKey: .faviconKey) ?? URL(string: url)?.host
        customIconKey = try c.decodeIfPresent(String.self, forKey: .customIconKey)
        tileColor = try c.decodeIfPresent(String.self, forKey: .tileColor)
        liveItemURL = try c.decodeIfPresent(String.self, forKey: .liveItemURL)
        liveSubtitle = try c.decodeIfPresent(String.self, forKey: .liveSubtitle)
        liveGoneAt = try c.decodeIfPresent(Date.self, forKey: .liveGoneAt)
        themeColor = try c.decodeIfPresent(String.self, forKey: .themeColor)
        homeTitle = try c.decodeIfPresent(String.self, forKey: .homeTitle)
        containerID = try c.decodeIfPresent(UUID.self, forKey: .containerID)
    }
}

/// Arc's View ▸ Appearance ("Websites, Easels, and Notes will use:", in the command bar "Switch to
/// Light Mode" and the like): Automatic follows the Mac. Light and Dark turn the browser as well as
/// its pages, as Arc's do: its windows, menus, command bar and Auto space themes (#362).
public enum WebsiteAppearance: String, Codable, CaseIterable, Sendable {
    case automatic, light, dark

    /// The appearance the browser itself takes: true dark, false light, nil the Mac's.
    public var forcesDark: Bool? {
        switch self {
        case .automatic: nil
        case .light: false
        case .dark: true
        }
    }

    /// Whether websites see Dark (`prefers-color-scheme`): Light and Dark decide alone, Automatic takes the Mac's.
    /// Chromium's pages get it from the browser's colour mode; a page in Safari's engine gets it set on its web view,
    /// which would otherwise take the space colour the window's content carries for the sidebar (#1449).
    public func pagesDark(macDark: Bool) -> Bool { forcesDark ?? macDark }

    /// After the theme editor's sun, moon or Auto ("light", "dark", "auto") is pressed. They are Arc's View ▸ Appearance,
    /// one setting for the whole browser and its websites (SpaceTheme.usesLightMaterial), so every press sets it, Auto
    /// handing the browser back to the Mac. While it was left alone, Cra's Light or Dark here decided every space's
    /// sidebar (#700) and a press changed only the editor's card (#1144).
    public func pressedInThemeEditor(_ appearance: String) -> WebsiteAppearance {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return .automatic
        }
    }

    /// The menu and command bar action that chooses it, as keybindings.json saves it: the same in every language. It was
    /// built from `title`, so a translated Cra's View ▸ Appearance items did nothing (PR #2390).
    public var actionID: String {
        switch self {
        case .automatic: "appearanceAutomatic"
        case .light: "appearanceLight"
        case .dark: "appearanceDark"
        }
    }

    public var title: String {
        switch self {
        case .automatic: L10n.tr("Automatic")
        case .light: L10n.tr("Light")
        case .dark: L10n.tr("Dark")
        }
    }
    /// What Chromium's colour mode takes: 0 the system's, 1 light, 2 dark.
    public var chromiumMode: Int {
        switch self {
        case .automatic: 0
        case .light: 1
        case .dark: 2
        }
    }

    /// The choice made in Chromium's own Mode (chrome://settings/appearance), which is this same
    /// setting (#630); nil for a value Cra doesn't know.
    public init?(chromiumMode: Int) {
        guard let appearance = Self.allCases.first(where: { $0.chromiumMode == chromiumMode }) else { return nil }
        self = appearance
    }
}
