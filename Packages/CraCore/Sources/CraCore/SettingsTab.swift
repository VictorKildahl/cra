import Foundation

/// The tabs of Settings, after Pacct's layout (Discord #general, 11 Dec 2026, a UX designer's mockups Victor asked
/// for): the user's own tab, General, Profiles, Design, Tabs & Links, AI, Shortcuts, System, Privacy and Extensions.
/// The tabs that hold many settings split them into pages, listed down the left of the window as macOS's System
/// Settings does, so no page is a wall of switches. General is one short page of the big choices (the default
/// browser, where the address bar goes, the web and search engines, how Cra opens; Victor, 11 Dec 2026); Advanced is
/// gone, every other setting sits with what it changes.
///
/// Until then Settings had Arc's tabs (Arc 1.172.2, measured 11 Nov 2026: Account, General, Profiles, Max, Links,
/// Shortcuts, Icon, Advanced) with Agents, Privacy and Extensions added. Cra has no account; its first tab (the
/// member card, sync and Share Cra) takes Account's place and carries the user's first name. Its raw value stays
/// `sync`, the name `settingsPane=` and scenarios use.
public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case sync, general, profiles, design, tabs, ai, shortcuts, system, privacy, extensions

    public var id: String { rawValue }

    /// The switch on the first tab that turns Sync on. The iPhone's "Turn on Sync on your Mac" names it
    /// by this name, so the two can't drift apart (GitHub #897).
    public static let syncSwitch = L10n.tr("Sync with iCloud")

    /// The tab Settings opens on, as Arc's always opens on its first.
    public static var first: SettingsTab { allCases[0] }

    /// The tab's name with no user name to go on: the first tab is "Cra" then.
    public var title: String { title(fullName: "") }

    /// The tab's name. The first is the user's first name, as Arc names its Account tab after the member
    /// (Victor, 12 Nov 2026), from `AppSettings.memberFullName`: the card's chosen name, else macOS's;
    /// "Cra" when there is none.
    public func title(fullName: String) -> String {
        switch self {
        case .sync: return fullName.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "Cra"
        case .general: return L10n.tr("General")
        case .profiles: return L10n.tr("Profiles")
        case .design: return L10n.tr("Design")
        case .tabs: return L10n.tr("Tabs & Links")
        case .ai: return L10n.tr("AI")
        case .shortcuts: return L10n.tr("Shortcuts")
        case .system: return L10n.tr("System")
        case .privacy: return L10n.tr("Privacy")
        case .extensions: return L10n.tr("Extensions")
        }
    }

    /// The pages down the left of the tab, in order; none for a tab that is one page.
    public var pages: [SettingsPage] { SettingsPage.allCases.filter { $0.tab == self } }
}

/// A page of a tab that has several, listed down the left of the window (Pacct's mockups, 11 Dec 2026).
public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    // Design: how Cra looks.
    case addressBar, sidebar, pages, appIcon, commandBar
    // Tabs & Links: what tabs and links do.
    case previews, behavior, newTabs, views, containers
    // AI.
    case max, agents
    // System: Cra on this Mac.
    case about, environment, reports

    public var id: String { rawValue }

    public var tab: SettingsTab {
        switch self {
        case .addressBar, .sidebar, .pages, .appIcon, .commandBar: return .design
        case .previews, .behavior, .newTabs, .views, .containers: return .tabs
        case .max, .agents: return .ai
        case .about, .environment, .reports: return .system
        }
    }

    public var title: String {
        switch self {
        case .addressBar: return L10n.tr("Address bar")
        case .sidebar: return L10n.tr("Sidebar")
        case .pages: return L10n.tr("Pages")
        case .appIcon: return L10n.tr("App icon")
        case .commandBar: return L10n.tr("Command bar")
        case .previews: return L10n.tr("Previews")
        case .behavior: return L10n.tr("Behavior")
        case .newTabs: return L10n.tr("New tabs")
        case .views: return L10n.tr("Views")
        case .containers: return L10n.tr("Containers")
        case .max: return L10n.tr("Max")
        case .agents: return L10n.tr("Agents")
        case .about: return L10n.tr("About")
        case .environment: return L10n.tr("Environment")
        case .reports: return L10n.tr("Reports")
        }
    }
}

/// Where Settings is: a tab, and its page when it has pages.
public struct SettingsPlace: Hashable, Sendable {
    public let tab: SettingsTab
    public let page: SettingsPage?

    /// The tab on `page`, or on its first page when it has pages and none is named.
    public init(_ tab: SettingsTab, page: SettingsPage? = nil) {
        self.tab = tab
        self.page = page.flatMap { $0.tab == tab ? $0 : nil } ?? tab.pages.first
    }

    public init(_ page: SettingsPage) {
        self.tab = page.tab
        self.page = page
    }

    /// "design/sidebar", or the tab's name alone for a tab with no pages: what `cra://debug` reports.
    public var name: String { page.map { "\(tab.rawValue)/\($0.rawValue)" } ?? tab.rawValue }

    /// The place a pane name opens. Names are `cra://debug?settingsPane=` values: a tab ("design"), a page
    /// ("sidebar"), both ("design/sidebar"), or a name Settings had before. The sidebar window's eleven panes
    /// (general, tabs, links, max, privacy, profiles, extensions, plugins, shortcuts, performance, advanced) and
    /// Arc's tabs (general, icon, advanced) open what holds their rows now; "mcp" opens Agents.
    public init?(pane: String) {
        let parts = pane.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            guard let tab = SettingsTab(rawValue: parts[0]), let page = SettingsPage(rawValue: parts[1]),
                  page.tab == tab else { return nil }
            self.init(page)
            return
        }
        if let tab = SettingsTab(rawValue: pane) { self.init(tab); return }
        if let page = SettingsPage(rawValue: pane) { self.init(page); return }
        switch pane {
        case "advanced": self.init(.about)
        case "performance": self.init(.reports)
        case "links": self.init(.views)
        case "icon": self.init(.appIcon)
        case "mcp": self.init(.agents)
        case "plugins": self.init(.extensions)
        default: return nil
        }
    }
}
