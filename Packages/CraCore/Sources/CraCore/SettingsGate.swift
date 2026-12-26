import Foundation

/// Settings rows that only do something while another setting allows them, and so show only then, right under the
/// setting they hang on and lined up with it, not set in (Victor, 10 Dec 2026: General had grown to about 50 rows, a
/// dozen of them greyed or doing nothing; 11 Dec: set-in rows read as misaligned). Hidden rather than greyed. Greying stays for rows whose reason sits beside them and which people
/// should see are off: Privacy's rows under "Send anonymous data to Cra", and Max's switches without Apple
/// Intelligence. A Settings search that finds a hidden row lights the one it hangs on instead.
public enum SettingsGate: CaseIterable, Sendable {
    case siteIconsOnFolders
    case roundedCorners
    case toolbarFullURL, toolbarSuggestions, toolbarAutoHide
    case sitesKeptLight
    case peekInEveryTab
    case playerTint, playerArtwork, playerGradient
    case agentScripts, agentRepl, agentHistory, agentApproves, agentIdleTimeout, agentLinger, agentGlow, agentShowsWork, agentPill, agentCard, agentMark
    case blockLists, yourLists

    /// What a gate reads: the settings, and the one switch that lives outside them (Settings ▸ AI ▸ Agents).
    public struct State: Equatable {
        public var settings: AppSettings
        public var localAgents: Bool

        public init(settings: AppSettings, localAgents: Bool = false) {
            self.settings = settings
            self.localAgents = localAgents
        }
    }

    /// The row's title, as its pane writes it (SettingsIndex has it).
    public var title: String {
        switch self {
        case .siteIconsOnFolders: "Site icons on folders"
        case .roundedCorners: "Rounded corners"
        case .toolbarFullURL: "Show full URL"
        case .toolbarSuggestions: "Show suggestions under the toolbar’s address"
        case .toolbarAutoHide: "Hide the toolbar until you need it"
        case .sitesKeptLight: "Sites kept light"
        case .peekInEveryTab: "Peek at links to other sites in every tab"
        case .playerTint: "Player in the space’s colour"
        case .playerArtwork: "Player with artwork"
        case .playerGradient: "Artwork gradient"
        case .agentScripts: "Let agents run JavaScript in pages"
        case .agentRepl: "Let agents automate multiple browser actions"
        case .agentHistory: "Let agents read your history"
        case .agentApproves: "Approve local agents without asking"
        case .agentIdleTimeout: "Close idle agent connections after"
        case .agentLinger: "Keep an agent on screen for"
        case .agentGlow: "Glow on the page an agent controls"
        case .agentShowsWork: "Show what agents do"
        case .agentPill: "Show the pill only on pages the agent works in"
        case .agentCard: "Agent card in the sidebar"
        case .agentMark: "Mark in the sidebar"
        case .blockLists: "Block lists"
        case .yourLists: "Your lists"
        }
    }

    /// What a search lights while the row is hidden: the row it hangs on, or its section where that is no row
    /// of its own (the address bar's tiles, the agents' switch).
    public var parent: String {
        switch self {
        case .siteIconsOnFolders: "Open folders on cards"
        case .roundedCorners: "Page edges"
        case .toolbarFullURL, .toolbarSuggestions, .toolbarAutoHide: "Address bar"
        case .sitesKeptLight: "Dark websites"
        case .peekInEveryTab: "Open a Peek window when clicking on links to other sites"
        case .playerTint, .playerArtwork, .playerGradient: "Sidebar player"
        case .agentScripts, .agentRepl, .agentHistory, .agentApproves, .agentIdleTimeout, .agentLinger, .agentGlow, .agentShowsWork, .agentPill, .agentCard, .agentMark:
            "What agents may do"
        case .blockLists: "Ad blocker"
        case .yourLists: "Manage lists"
        }
    }

    /// Where the row it hangs on is, when that isn't the row's own page: the toolbar is turned on by General's address
    /// bar pictures, while its rows sit on Design ▸ Address bar and (Hide the toolbar until you need it, beside the
    /// page it gives the toolbar's room to) Design ▸ Pages.
    public var parentPlace: SettingsPlace? {
        switch self {
        case .toolbarFullURL, .toolbarSuggestions, .toolbarAutoHide: SettingsPlace(.general)
        default: nil
        }
    }

    /// The row shows: what it changes can happen.
    public func isOpen(_ state: State) -> Bool {
        let s = state.settings
        switch self {
        case .siteIconsOnFolders: return s.folderCards
        case .roundedCorners: return s.edgeToEdgeContent
        case .toolbarFullURL, .toolbarSuggestions, .toolbarAutoHide: return s.addressBarPlacement == .toolbar
        case .sitesKeptLight: return s.darkenWebsites
        case .peekInEveryTab: return s.peekLinksToOtherSites
        case .playerTint, .playerArtwork, .playerGradient: return s.sidebarPlayer
        case .agentScripts, .agentRepl, .agentHistory, .agentApproves, .agentIdleTimeout, .agentLinger, .agentGlow, .agentShowsWork, .agentPill, .agentCard, .agentMark:
            return state.localAgents
        case .blockLists: return s.adBlocker == .cra
        case .yourLists: return !s.customFilterAddresses.isEmpty
        }
    }

    /// The gate of the row with this title, if it has one.
    public static func gate(titled title: String) -> SettingsGate? {
        allCases.first { $0.title == title }
    }

    /// Where a picked search result goes and what it lights: its own page and row while the row shows, the row it
    /// hangs on, on that row's page, while it is hidden. A row on a sheet opens the sheet, unless the row that opens it
    /// is hidden itself.
    public static func target(for entry: SettingsEntry, in state: State)
        -> (place: SettingsPlace, highlight: String?, sheet: SettingsSheet?) {
        if entry.sheet == .blockLists, !SettingsGate.blockLists.isOpen(state) {
            return (entry.place, SettingsGate.blockLists.parent, nil)
        }
        guard let target = entry.target, let gate = gate(titled: target), !gate.isOpen(state) else {
            return (entry.place, entry.target, entry.sheet)
        }
        return (gate.parentPlace ?? entry.place, gate.parent, entry.sheet)
    }
}

/// Settings ▸ Design ▸ Sidebar ▸ Space header: one menu over the two switches it used to be (`showSpaceHeader`,
/// SherpaScott on Discord; `showSpaceHeaderOnSingleSpace`, Arc's single-space mode). With the first off the second
/// only hid the lone space icon, so two switches read as the same thing twice (Victor, 10 Dec 2026). Both keys stay
/// in settings.json as they were.
public enum SpaceHeaderChoice: String, CaseIterable, Sendable {
    /// Above the tabs whatever the number of spaces (Cra's default).
    case always
    /// Arc's single-space mode: with one space, its name and its icon at the bottom go.
    case withTwoOrMoreSpaces
    /// Never above the tabs; the icons at the bottom stay, since they switch spaces.
    case never

    public var title: String {
        switch self {
        case .always: L10n.tr("Always")
        case .withTwoOrMoreSpaces: L10n.tr("With two or more spaces")
        case .never: L10n.tr("Never")
        }
    }

    public init(_ settings: AppSettings) {
        if !settings.showSpaceHeader { self = .never }
        else { self = settings.showSpaceHeaderOnSingleSpace ? .always : .withTwoOrMoreSpaces }
    }

    /// Settings with this choice made. Never leaves the single-space switch as it was, so a lone space's icon
    /// stays or goes as before.
    public func applied(to settings: AppSettings) -> AppSettings {
        var s = settings
        switch self {
        case .always: s.showSpaceHeader = true; s.showSpaceHeaderOnSingleSpace = true
        case .withTwoOrMoreSpaces: s.showSpaceHeader = true; s.showSpaceHeaderOnSingleSpace = false
        case .never: s.showSpaceHeader = false
        }
        return s
    }
}

/// Settings ▸ Tabs & Links ▸ Behavior ▸ "Fade tabs that aren’t loaded": one menu over three switches, each ticked on its
/// own (`fadeUnloadedFavorites`, `fadeUnloadedPinnedTabs`, `fadeUnloadedTodayTabs`), named together on the menu's button.
public struct UnloadedTabFadeChoice: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case favorites, pinned, today

        /// The menu's item.
        public var title: String {
            switch self {
            case .favorites: L10n.tr("Favorites")
            case .pinned: L10n.tr("Pinned tabs")
            case .today: L10n.tr("Today tabs")
            }
        }
    }

    public var kinds: Set<Kind>

    public init(_ kinds: Set<Kind>) { self.kinds = kinds }

    public init(_ settings: AppSettings) {
        var k = Set<Kind>()
        if settings.fadeUnloadedFavorites { k.insert(.favorites) }
        if settings.fadeUnloadedPinnedTabs { k.insert(.pinned) }
        if settings.fadeUnloadedTodayTabs { k.insert(.today) }
        kinds = k
    }

    /// The menu's button: what fades, or Off.
    public var title: String {
        switch kinds.count {
        case 0: return L10n.tr("Off")
        case 1: return kinds.first!.title
        case 2:
            let names = Kind.allCases.filter(kinds.contains).map { $0 == .favorites ? L10n.tr("Favorites") : $0 == .pinned ? L10n.tr("Pinned") : L10n.tr("Today") }
            // "Pinned" also stands for one tab and "Today" for a date, so a language can give the whole text instead.
            let joined = L10n.tr("\(names[0]) and \(names[1])")
            if !kinds.contains(.today) { return L10n.tr("Favorites and Pinned", otherwise: joined) }
            return kinds.contains(.pinned) ? L10n.tr("Pinned and Today", otherwise: joined) : L10n.tr("Favorites and Today", otherwise: joined)
        default: return L10n.tr("Favorites, Pinned and Today")
        }
    }

    public func toggling(_ kind: Kind) -> UnloadedTabFadeChoice {
        var k = kinds
        if k.contains(kind) { k.remove(kind) } else { k.insert(kind) }
        return UnloadedTabFadeChoice(k)
    }

    public func applied(to settings: AppSettings) -> AppSettings {
        var s = settings
        s.fadeUnloadedFavorites = kinds.contains(.favorites)
        s.fadeUnloadedPinnedTabs = kinds.contains(.pinned)
        s.fadeUnloadedTodayTabs = kinds.contains(.today)
        return s
    }
}

/// Settings ▸ Design ▸ Pages ▸ Page edges: Margin and Edge to edge on one slider, Edge to edge at its zero, as
/// PageMargin already reads it. Both keys stay as they were; going edge to edge keeps the margin for coming back.
public enum PageEdges {
    /// The slider: 0 is Edge to edge, 1–10 the margin.
    public static let range: ClosedRange<Double> = 0...PageMargin.range.upperBound

    /// Where the slider stands.
    public static func value(_ settings: AppSettings) -> Double {
        settings.edgeToEdgeContent ? 0 : PageMargin.clamped(settings.pageMargin)
    }

    /// Settings with the slider moved to `value`.
    public static func applied(_ value: Double, to settings: AppSettings) -> AppSettings {
        var s = settings
        let v = value.isFinite ? value.rounded() : PageMargin.arc
        if v < PageMargin.range.lowerBound {
            s.edgeToEdgeContent = true
        } else {
            s.edgeToEdgeContent = false
            s.pageMargin = PageMargin.clamped(v)
        }
        return s
    }

    /// What the slider's value reads.
    public static func label(_ settings: AppSettings) -> String {
        settings.edgeToEdgeContent ? L10n.tr("Edge to edge") : "\(Int(PageMargin.clamped(settings.pageMargin))) pt"
    }
}
