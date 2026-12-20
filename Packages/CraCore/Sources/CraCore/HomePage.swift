import CoreGraphics
import Foundation

/// Settings ▸ Tabs ▸ "New tab opens" (AppSettings.newTabOpens).
public enum NewTabOpens: String, Codable, CaseIterable, Sendable {
    /// Arc's ⌘T: the command bar over the page, and no tab until something is picked.
    case commandBar
    /// Dia's ⌘T: a New Tab in the sidebar that shows the home page, its search box ready to type in.
    case homePage
    /// Chrome's ⌘T (GitHub #2008, not in Arc): a new tab that loads `AppSettings.newTabPageAddress`, chrome://newtab/
    /// unless changed, where an extension that replaces the new tab page (chrome_url_overrides) shows its own.
    case webPage
}

/// Settings ▸ General ▸ New tab opens ▸ Web Page: the address ⌘T's new tab loads (GitHub #2008).
public enum NewTabPage {
    /// Chrome's new tab page: an extension's own new tab page takes its place (Chromium's URL override).
    public static let chromeNewTab = "chrome://newtab/"

    /// What the new tab loads for what was typed in Settings: Chrome's new tab page when it's empty, https:// added
    /// when there's no scheme (as the command bar does for a site), and Chrome's page again for what isn't an address.
    public static func address(typed: String) -> String {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return chromeNewTab }
        let withScheme = text.contains("://") || text.hasPrefix("about:") ? text : "https://" + text
        guard let url = URL(string: withScheme), url.scheme != nil else { return chromeNewTab }
        return url.absoluteString
    }
}

/// What the home page shows, chosen by right-clicking it (AppSettings.homePage, "homePage" in settings.json). Victor's
/// picks of 10 Dec 2026: the greeting and the site cards off until turned on, What's New on; the Default Browser bar and
/// the shortcut tip always show.
public struct HomePageChoices: Codable, Equatable, Sendable {
    /// "Good afternoon" and the space's name over the mark.
    public var greeting = false
    /// The row of site cards under the search: the sites added (Add Website…), nothing else (HomeSites.row).
    public var sites = false
    /// Added with Add Website… (or a card's Edit…), in that order; eight at most (`canAdd`).
    public var pinnedSites: [FrequentSites.Site] = []
    /// The row as it was last dragged into place, by host (HomeSites.arrange).
    public var siteOrder: [String] = []
    /// After an update, what the release brought, until dismissed.
    public var whatsNew = true
    /// The version whose What's New card was dismissed.
    public var whatsNewDismissed: String?
    /// The last version Cra updated to (`noteUpdate`): its What's New line shows until dismissed (HomeWhatsNew.version).
    public var whatsNewVersion: String?
    /// The Default Browser bar's × (or Switch Back): it asks again after this (HomeDefaultBrowser.snoozeDays).
    public var defaultBrowserSnoozedUntil: Date?
    /// Try It for a Week, while it runs.
    public var defaultBrowserTrial: DefaultBrowserTrial?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HomePageChoices()
        greeting = (try? c.decodeIfPresent(Bool.self, forKey: .greeting)) ?? d.greeting
        sites = (try? c.decodeIfPresent(Bool.self, forKey: .sites)) ?? d.sites
        // Site by site: one that doesn't read is dropped, not every card with it.
        pinnedSites = (try? c.decodeIfPresent([LossySite].self, forKey: .pinnedSites))?.compactMap(\.site) ?? d.pinnedSites
        siteOrder = (try? c.decodeIfPresent([String].self, forKey: .siteOrder)) ?? d.siteOrder
        whatsNew = (try? c.decodeIfPresent(Bool.self, forKey: .whatsNew)) ?? d.whatsNew
        whatsNewDismissed = try? c.decodeIfPresent(String.self, forKey: .whatsNewDismissed)
        whatsNewVersion = try? c.decodeIfPresent(String.self, forKey: .whatsNewVersion)
        defaultBrowserSnoozedUntil = try? c.decodeIfPresent(Date.self, forKey: .defaultBrowserSnoozedUntil)
        defaultBrowserTrial = try? c.decodeIfPresent(DefaultBrowserTrial.self, forKey: .defaultBrowserTrial)
    }

    /// Whether `extra` is switched on.
    public func shows(_ extra: HomeExtra) -> Bool {
        switch extra {
        case .greeting: greeting
        case .sites: sites
        case .whatsNew: whatsNew
        }
    }

    public mutating func set(_ extra: HomeExtra, _ on: Bool) {
        switch extra {
        case .greeting: greeting = on
        case .sites: sites = on
        case .whatsNew: whatsNew = on
        }
    }

    /// Whether Add Website… can take `site`: while there are fewer than the row's eight, or it's one already there.
    public func canAdd(_ site: FrequentSites.Site) -> Bool {
        pinnedSites.count < FrequentSites.limit || pinnedSites.contains { $0.host == site.host }
    }

    /// Add Website…: the site goes last among those added (once, by host) and the row turns on to show it. Nothing when
    /// the row is full (`canAdd`): a ninth would be saved and never shown.
    public mutating func add(_ site: FrequentSites.Site) {
        guard canAdd(site) else { return }
        pinnedSites = pinnedSites.filter { $0.host != site.host } + [site]
        sites = true
    }

    /// Set Cra as Default (or Keep Cra): a week's try left from before ends, and the bar's snooze with it, so the page
    /// doesn't ask "You've had Cra … for a week" right after.
    public mutating func choseCraAsDefault() {
        defaultBrowserTrial = nil
        defaultBrowserSnoozedUntil = nil
    }

    /// Cra updated to `version` (its first launch after): What's New shows for it until dismissed.
    public mutating func noteUpdate(to version: String) {
        guard !version.isEmpty else { return }
        whatsNewVersion = version
    }

    /// A site in settings.json that may not read: nil then, and the others still load.
    private struct LossySite: Decodable {
        let site: FrequentSites.Site?
        init(from decoder: Decoder) throws { site = try? FrequentSites.Site(from: decoder) }
    }
}

/// Try It for a Week: when it started, and the app that opened links before, to go back to.
public struct DefaultBrowserTrial: Codable, Equatable, Sendable {
    public var started: Date
    /// The other browser's app, as a file path.
    public var previousApp: String?

    public init(started: Date, previousApp: String?) {
        self.started = started
        self.previousApp = previousApp
    }
}

/// Cra's home page (Victor, 4 Dec 2026, after Dia's new tab page): with New tab opens ▸ Home Page, a window with nothing
/// to show draws its card with the Cra mark, a search box and the sites added to it. With Command Bar, Arc's default,
/// everything is as in Arc: the card stays blank and ⌘T is Arc's bar over it (Victor, 12 Dec 2026, after ikoshura on
/// Discord: ⌘T in a window with no tab opened the page's search, not the bar).
/// The search box is the ⌘T bar at rest: a click or ⌘T opens the real bar on it, field over field, so it searches,
/// switches tabs and runs commands as the bar does. Nothing on it is a web page, and nothing leaves the Mac.
public enum HomePage {
    /// Whether the window's card shows the home page: only with New tab opens ▸ Home Page (`opens`), on a window with no
    /// tab selected (`noTab`, an empty space or the last tab closed), or a lone tab with no page (`emptyTab`, the New Tab
    /// ⌘T makes). A split's empty pane keeps Arc's bar over the pane: the page is for a whole card. With Command Bar the
    /// card stays Arc's blank one (Victor, 12 Dec 2026).
    public static func shows(opens: NewTabOpens, panes: Int, noTab: Bool, emptyTab: Bool, inSplit: Bool) -> Bool {
        guard opens == .homePage else { return false }
        if noTab { return panes == 0 }
        return panes == 1 && emptyTab && !inSplit
    }

    /// A window with no tab shows the home page rather than standing blank: with New tab opens ▸ Home Page. The sidebar
    /// isn't held open over it then (SidebarPresentation, GitHub #1569).
    public static func fillsEmptyWindow(opens: NewTabOpens) -> Bool {
        shows(opens: opens, panes: 0, noTab: true, emptyTab: false, inSplit: false)
    }

    /// Add Website… and a card's Edit…: what was typed in the address field as a card, its page kept as typed
    /// (https:// added when there's no scheme), named `name` or else after its site; nil for what isn't a website.
    public static func site(typed: String, name: String = "") -> FrequentSites.Site? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let host = FrequentSites.hostKey(text), host.contains(".") || host == "localhost",
              var parts = URLComponents(string: text) else { return nil }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        guard let url = parts.string else { return nil }
        let given = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return FrequentSites.Site(host: host, url: url, title: given.isEmpty ? FrequentSites.title(host: host, frontPageTitle: nil) : given)
    }

    /// Whether an empty tab shown alone, which this window didn't make this launch (restored from before quitting), is
    /// taken as a New Tab: closed once left, Escape closing it. Only with Home Page, and not one the person named or gave
    /// an icon: that one is theirs, and an empty tab is never archived, so closing it lost it.
    public static func adoptsRestoredEmptyTab(opens: NewTabOpens, inSplit: Bool, lone: Bool, emptyTab: Bool,
                                              named: Bool, customIcon: Bool) -> Bool {
        opens == .homePage && !inSplit && lone && emptyTab && !named && !customIcon
    }

    /// A New Tab's row in the sidebar wears the Cra mark where a page's favicon goes, unless it was given an icon of its own.
    /// With Command Bar there is no home page, and the row looks as it does in Arc.
    public static func rowShowsMark(opens: NewTabOpens, emptyTab: Bool, customIcon: Bool) -> Bool {
        opens == .homePage && emptyTab && !customIcon
    }

    /// That mark in one colour, the row's icon colour: each segment (HomeMark.segments order, foot first) at this share
    /// of it, the top lightest, so it reads as one shape lit from above whatever the space's colour.
    public static let rowMarkShades: [CGFloat] = [0.5, 0.64, 0.8, 1]

    /// What ⌘T (File ▸ New Tab, the sidebar's + New Tab row, a new window) does.
    public enum NewTab: Equatable, Sendable {
        /// Arc's: the command bar in the middle of the window.
        case bar
        /// The window shows the home page already: the bar opens on its search box. What it opens fills the New Tab
        /// on screen, or makes a tab where the window has none.
        case barOnHome
        /// A New Tab is made and selected; its card shows the home page with the bar open on its box.
        case homeTab
        /// A new tab is made and selected, loading the Web Page address (`NewTabPage`), with no bar over it.
        case pageTab
    }

    /// - Parameters:
    ///   - forGroup: a folder's + row asked for the tab at its end (Open folders on cards); that one stays Arc's bar.
    ///   - standalone: an incognito or Blank Window: its ⌘T stays the bar; on its empty card the bar opens on the box.
    /// With Command Bar it is always Arc's bar, also over a window with no tab or a New Tab left from Home Page: the page
    /// isn't shown then (`shows`), and what the bar opens fills that New Tab (Victor, 12 Dec 2026).
    public static func newTab(opens: NewTabOpens, homeShown: Bool, forGroup: Bool, standalone: Bool = false) -> NewTab {
        // Web Page (#2008): a tab with the page, as Chrome's ⌘T. An incognito or Blank Window keeps the bar, as with
        // Home Page, and so does a folder's + row.
        if opens == .webPage { return forGroup || standalone ? .bar : .pageTab }
        guard opens == .homePage, !forGroup else { return .bar }
        if homeShown { return .barOnHome }
        return standalone ? .bar : .homeTab
    }

    /// Escape in the bar of a New Tab with nothing typed closes the tab and goes back to the one before it, so ⌘T then
    /// Escape leaves everything as it was, as Arc's ⌘T does (Dia 1.60 closes an empty new tab on Escape too).
    public static func escapeClosesTab(onHomeTab: Bool, typed: String) -> Bool {
        onHomeTab && typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the bar open on the home page lists rows: only once something is typed (Victor, 5 Dec 2026), so the
    /// site cards under it stay in view when ⌘T opens it, where Arc's bar lists the open tabs at once. A scope (Tab to
    /// a site, the tabs or the actions) lists as the bar does. Return runs nothing while it lists nothing.
    public static func listsRows(query: String, scoped: Bool) -> Bool {
        scoped || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The card under the home page with New Tab ▸ Home Page on a dark appearance: #121212 at half over the space's colour,
    /// so the page stays dark, a light theme too, and the light around the bar reads white on it (Victor, 10 Dec 2026). A
    /// grey space whose sidebar shows 163 had its page at 100 in his screenshot of that browser, which is this veil.
    /// Over a white or pale space half isn't enough for white text (136 grey reads 3.6:1), so the veil goes on darkening
    /// until white reads at 4.5:1 (about 0.59 over white).
    public static let dimmedCard = (ink: 18.0 / 255, alpha: 0.5)

    /// How much of the dimmed card's ink lies over the space's colours: half, or more where white text needs it.
    public static func dimmedAlpha(colors: [String]) -> Double {
        let parts = colors.compactMap(HexColor.components)
        guard !parts.isEmpty else { return dimmedCard.alpha }
        let n = Double(parts.count)
        let mean = (parts.map(\.r).reduce(0, +) / n, parts.map(\.g).reduce(0, +) / n, parts.map(\.b).reduce(0, +) / n)
        var a = dimmedCard.alpha
        while a < 0.9 {
            let ink = dimmedCard.ink
            let g = (mean.0 * (1 - a) + ink * a, mean.1 * (1 - a) + ink * a, mean.2 * (1 - a) + ink * a)
            if AskOnPageTone.contrast(g, (1, 1, 1)) >= 4.6 { break }
            a += 0.01
        }
        return a
    }

    /// Whether the home page's card takes that dark veil: with New Tab ▸ Home Page, or on a tab (`onTab`: a New Tab, which
    /// keeps its look when the setting goes to Command Bar while it's open, Victor 11 Dec 2026), and only on a dark
    /// appearance (on Light the card stays white, as that browser's does). A window with no tab on New Tab ▸ Command Bar
    /// keeps Arc's empty card (CardVeil.noTabCard, #669).
    public static func dimsCard(newTabPage: Bool, onTab: Bool, appearanceLight: Bool) -> Bool {
        (newTabPage || onTab) && !appearanceLight
    }

    /// Whether the home page draws light (dark text, light search box) or dark: by the ground under it as drawn, not
    /// only the space's Light or Dark (Victor, 10 Dec 2026). A pale theme on a space set to Dark keeps its pale colours
    /// under the dark card's faint veil (CardVeil.noTabCard), and white text and a dark box on it were unreadable. Light
    /// wherever black text reads better on the ground than white (WCAG contrast, so a saturated red or a mid green
    /// counts by its luminance, not the mean of its channels); a space on Light is always light, as its white veil is.
    /// - Parameters:
    ///   - appearanceLight: the space's appearance resolves to Light (SpaceTheme.isLight).
    ///   - colors: the theme's colours as shown.
    ///   - dimmed: the card darkens the colour instead (dimsCard): the page is dark on it, whatever the colours.
    public static func drawsLight(appearanceLight: Bool, colors: [String], dimmed: Bool = false) -> Bool {
        guard !appearanceLight else { return true }
        guard !dimmed else { return false }
        let g = ground(colors: colors, appearanceLight: false)
        return AskOnPageTone.contrast(g, (0, 0, 0)) >= AskOnPageTone.contrast(g, (1, 1, 1))
    }

    /// The card's ground as drawn: the theme's colours (their mean) under the card's white veil, or under the dimmed
    /// card's dark one.
    public static func ground(colors: [String], appearanceLight: Bool, dimmed: Bool = false) -> AskOnPageTone.RGB {
        let parts = colors.compactMap(HexColor.components)
        guard !parts.isEmpty else { return (0.5, 0.5, 0.5) }
        let n = Double(parts.count)
        let mean = (parts.map(\.r).reduce(0, +) / n, parts.map(\.g).reduce(0, +) / n, parts.map(\.b).reduce(0, +) / n)
        if dimmed && !appearanceLight {
            let a = dimmedAlpha(colors: colors), ink = dimmedCard.ink
            return (mean.0 * (1 - a) + ink * a, mean.1 * (1 - a) + ink * a, mean.2 * (1 - a) + ink * a)
        }
        let veil = CardVeil.noTabCard(light: appearanceLight, groundLightness: CardVeil.lightness(of: colors))
        return (mean.0 + veil * (1 - mean.0), mean.1 + veil * (1 - mean.1), mean.2 + veil * (1 - mean.2))
    }

    /// The space's colour as text on the page (See What's New): its hue, darkened on a light page and lightened on a
    /// dark one until it reads on the ground (WCAG 4.5:1). A pale theme's colour on its own pale ground, or a navy one on
    /// navy, was all but invisible (Victor, 10 Dec 2026).
    public static func readableAccent(_ accent: AskOnPageTone.RGB, on ground: AskOnPageTone.RGB, light: Bool) -> AskOnPageTone.RGB {
        AskOnPageTone.readable(accent, on: ground, lighter: !light)
    }

    /// The New Tab ⌘T made closes once another tab is selected while it still has no page: the sidebar doesn't
    /// collect empty New Tabs (Dia clears the new tab pages a person left the same way).
    public static func closesLeftTab(homeTab: UUID?, selected: UUID?, stillEmpty: Bool) -> Bool {
        guard let homeTab, stillEmpty else { return false }
        return selected != homeTab
    }
}

/// Where the home page's parts go in a card of a given size, top-left origin (the view is flipped).
public enum HomePageLayout {
    /// The ⌘T bar's field: the bar opens on the box with its field exactly over it (CommandBarView.fieldHeight).
    public static let boxHeight: CGFloat = 64
    /// The bar's corner (CommandBarView's 12 pt).
    public static let boxRadius: CGFloat = 12
    /// Narrower than the 766 pt bar: on a page with nothing else on it, a full-width bar reads as a banner.
    public static let maxBoxWidth: CGFloat = 640
    public static let sideMargin: CGFloat = 32
    public static let logoSize: CGFloat = 56
    public static let logoGap: CGFloat = 28
    public static let sitesGap: CGFloat = 36
    public static let tileWidth: CGFloat = 84
    public static let tileHeight: CGFloat = 84
    public static let tileGap: CGFloat = 8
    /// The icon's rounded square in a tile, and the icon in it.
    public static let tileSquare: CGFloat = 56
    public static let tileIcon: CGFloat = 28
    /// A card shorter than this drops the mark; shorter than `minHeightForSites`, the row of sites too.
    public static let minHeightForLogo: CGFloat = 380
    public static let minHeightForSites: CGFloat = 260
    /// The box sits a little above the middle, where the eye lands on an empty card (0.5 would be the middle).
    public static let blockCentre: CGFloat = 0.45
    public static let topMargin: CGFloat = 24

    public struct Frames: Equatable, Sendable {
        public var logo: CGRect?
        public var box: CGRect
        /// The row of site tiles, nil when there are none or the card is too short.
        public var sites: CGRect?
        /// How many tiles the row has room for and shows.
        public var columns: Int
        /// Each tile's frame, left to right, in the card's coordinates.
        public var tiles: [CGRect]
    }

    public static func boxWidth(cardWidth: CGFloat) -> CGFloat {
        let roomy = cardWidth - 2 * sideMargin
        if roomy >= 280 { return min(maxBoxWidth, roomy) }
        return max(0, cardWidth - 16)
    }

    /// How many tiles fit under a box this wide, at most `FrequentSites.limit`.
    public static func columns(boxWidth: CGFloat, sites: Int) -> Int {
        let fit = Int(((boxWidth + tileGap) / (tileWidth + tileGap)).rounded(.down))
        return max(0, min(sites, fit, FrequentSites.limit))
    }

    public static func frames(width: CGFloat, height: CGFloat, sites: Int) -> Frames {
        let bw = boxWidth(cardWidth: width)
        let showsLogo = height >= minHeightForLogo
        let columns = height >= minHeightForSites ? columns(boxWidth: bw, sites: sites) : 0
        let above = showsLogo ? logoSize + logoGap : 0
        let below = columns > 0 ? sitesGap + tileHeight : 0
        let block = above + boxHeight + below
        let top = max(topMargin, (height * blockCentre - block / 2).rounded(.down))
        let boxY = top + above
        let box = CGRect(x: ((width - bw) / 2).rounded(.down), y: boxY, width: bw, height: boxHeight)
        let logo = showsLogo ? CGRect(x: ((width - logoSize) / 2).rounded(.down), y: top, width: logoSize, height: logoSize) : nil
        guard columns > 0 else { return Frames(logo: logo, box: box, sites: nil, columns: 0, tiles: []) }
        let rowWidth = CGFloat(columns) * tileWidth + CGFloat(columns - 1) * tileGap
        let row = CGRect(x: ((width - rowWidth) / 2).rounded(.down), y: box.maxY + sitesGap, width: rowWidth, height: tileHeight)
        let tiles = (0..<columns).map { i in
            CGRect(x: row.minX + CGFloat(i) * (tileWidth + tileGap), y: row.minY, width: tileWidth, height: tileHeight)
        }
        return Frames(logo: logo, box: box, sites: row, columns: columns, tiles: tiles)
    }
}
