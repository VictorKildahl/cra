import AppKit
import SwiftUI

/// Callbacks the panes hand back to the app.
struct SettingsActions {
    var importData: () -> Void = {}
    var rebuildArcProfiles: () -> Void = {}
    var openURL: (String) -> Void = { _ in }
    /// A page in a space on that profile (nil is Default), e.g. its chrome://settings/languages.
    var openProfilePage: (String, UUID?) -> Void = { _, _ in }
    /// Extensions ▸ Install from .crx File…: the package to Chrome's installer through chrome://extensions; a message
    /// back for a file that isn't a current package (#1065).
    var installCrx: (URL) -> String? = { _ in nil }
    /// Containers ▸ Clear Data…: Chrome's Delete browsing data in a new tab in that container (#1535).
    var clearContainerData: (UUID) -> Void = { _ in }
    var exportDiagnostics: () -> Void = {}
    var newProfile: () -> Void = {}
    /// Advanced ▸ Reset Translated-site Prompts (Arc): the translate choices of every profile are forgotten.
    var resetTranslatedSitePrompts: () -> Void = {}
    /// Shortcuts ▸ Learn the Essential Shortcuts: the floating card of the basics (Help ▸ Essential Keyboard Shortcuts).
    var essentialShortcuts: () -> Void = {}
    /// Advanced ▸ About: a click on the version copies it for a bug report (GitHub #461).
    var copyVersion: () -> Void = {}
}

extension SettingsTab {
    /// The glyph over the tab's name: the SF Symbol closest to what the tab holds.
    var symbol: String {
        switch self {
        // Arc's Account glyph, the person on a card beside an @ (macOS 13+); a plain person card before it.
        case .sync:
            return NSImage(systemSymbolName: "person.crop.square.filled.and.at.rectangle", accessibilityDescription: nil) != nil
                ? "person.crop.square.filled.and.at.rectangle" : "person.crop.square"
        case .general: return "switch.2"
        case .profiles: return "person"
        case .design: return "paintbrush"
        case .tabs: return "macwindow.on.rectangle"
        // macOS 15.1 added Apple's mark; before it, sparkles.
        case .ai: return NSImage(systemSymbolName: "apple.intelligence", accessibilityDescription: nil) != nil ? "apple.intelligence" : "sparkles"
        case .shortcuts: return "keyboard"
        case .system: return "gearshape"
        case .privacy: return "hand.raised"
        case .extensions: return "puzzlepiece.extension"
        }
    }
}

/// The tab Settings is on, and the page of each tab that has pages. Arc's window shows its tabs in a toolbar and
/// switches between them at once; a tab with pages lists them down the left, as System Settings does.
@MainActor
@Observable
final class SettingsNavigation {
    private let store: SidebarStore

    init(store: SidebarStore) { self.store = store }

    private(set) var tab: SettingsTab = .first
    /// The page each tab with pages is on: back on a tab, it is where it was left while Settings stayed open.
    private var pages: [SettingsTab: SettingsPage] = [:]
    /// The window is on screen: panes that refresh (Performance) stop while it is closed or covered.
    var isOpen = false
    /// Counts each time Settings is brought up: panes showing what changed elsewhere (a profile's
    /// languages, set on Chromium's page) read it again.
    private(set) var shown = 0
    func didShow() {
        shown += 1
        if !drawsPage { drawsPage = true }
    }
    /// Off once the window has closed: it is kept, and a page in it was drawn again at every settings change for as long
    /// as Cra ran.
    private(set) var drawsPage = true
    func didClose() { drawsPage = false }

    /// The page the tab is on: the one picked last, or its first.
    func page(of tab: SettingsTab) -> SettingsPage? { pages[tab] ?? tab.pages.first }
    var page: SettingsPage? { page(of: tab) }
    var place: SettingsPlace { SettingsPlace(tab, page: page) }

    func show(_ t: SettingsTab) { if t != tab { tab = t } }
    func show(_ place: SettingsPlace) {
        if let page = place.page, pages[place.tab] != page { pages[place.tab] = page }
        show(place.tab)
    }
    /// Back to the first tab on its first page, as Settings opens.
    func reset() {
        pages = [:]
        smiley = ShortcutsSmiley.Visits()
        show(.first)
    }
    /// How often Shortcuts has shown since Settings opened: its face plays the first two times (#2156).
    @ObservationIgnored var smiley = ShortcutsSmiley.Visits()

    /// The action Shortcuts opens on: Use Both's toast's "Edit the shortcut" (#374).
    var shortcut: String?
    /// The first tab's Share Cra with a Friend sheet is up.
    var sharing = false
    var quickActions = false
    /// Privacy's Block lists sheet.
    @ObservationIgnored let blockLists = BlockListsSheetState()

    // Search (Discussion #1089, not in Arc): the field takes the tabs' place and the results the pane's.
    var searching = false
    var query = ""
    /// The search button's frame in window coordinates (top-left origin), for the #2522 scenario readout.
    @ObservationIgnored var searchButtonFrame = CGRect.zero
    /// The result ↓ ↑ moved to, which Return picks.
    var selection = 0
    /// The row a picked result went to: its pane scrolls to it and lights it for a moment.
    private(set) var highlight: String?
    private var highlightGeneration = 0
    /// What decides whether a gated row shows (SettingsGate): a hidden row a search finds lights the one it hangs on.
    var gateState: () -> SettingsGate.State = { SettingsGate.State(settings: AppSettings()) }

    func startSearch() { searching = true }
    func endSearch() {
        searching = false
        query = ""
    }

    /// A result picked: its tab and page, scrolled to the row (or its section) and lit for a moment.
    func reveal(_ entry: SettingsEntry) {
        endSearch()
        let target = SettingsGate.target(for: entry, in: gateState())
        CraLog.note("settings search: showed \(target.place.name)\(target.sheet.map { " on its \($0.rawValue) sheet" } ?? ""), "
                    + "lit \(target.highlight ?? "nothing")")
        light(target.highlight, on: target.place)
        if target.sheet == .blockLists { blockLists.isShown = true }
    }

    /// A place with one of its rows scrolled to and lit for a moment.
    private func light(_ row: String?, on place: SettingsPlace) {
        show(place)
        highlight = row
        highlightGeneration += 1
        let generation = highlightGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.highlightGeneration == generation else { return }
            self.highlight = nil
        }
    }

    /// The command bar's Edit Ad Block Filters…: My filters, its editor open.
    func editFilters() {
        endSearch()
        blockLists.edit(store)
        light("My filters", on: SettingsPlace(.privacy))
        blockLists.isShown = true
    }

    /// Privacy with its Ad blocker row lit: where uBlock Origin is installed.
    func showAdBlocker() {
        endSearch()
        light("Ad blocker", on: SettingsPlace(.privacy))
    }
}

/// Arc's Settings window (measured on Arc 1.172.2, 11 and 12 Nov 2026, GitHub #372): close button only, the
/// tab's name as its title and a toolbar of tabs 32 pt down. Arc's is fixed; Cra's can be dragged taller, never shorter
/// than it opens or wider (Discussion #2138). It opens on the first tab every time, in the same place,
/// and a tab switch is instant. Arc's is 684 × 650; Cra's is wider by the list of pages down the left of a tab that
/// has them, so the page beside it keeps Arc's width (Pacct's mockups, 11 Dec 2026). The tabs are drawn by the content view under a transparent title
/// bar: macOS 26 would wrap toolbar items in a glass capsule that Arc's don't have.
@MainActor
final class SettingsWindowController: NSWindowController {
    private let nav: SettingsNavigation
    private let toast = ShinyToast()

    /// Cra's one toast, over the top right of the pane below the tabs, as a browser window shows it over the page.
    func showToast(_ text: String, colors: ShinyToast.Colors) {
        guard let window, let content = window.contentView else { return }
        var pane = content.convert(content.bounds, to: nil)
        pane.size.height -= SettingsMetrics.tabBarTop + SettingsMetrics.tabBarHeight + 1
        toast.show(text, page: pane, in: window, colors: colors)
    }

    func show(_ place: SettingsPlace) { nav.show(place) }
    func showQuickActions() {
        nav.endSearch()
        nav.show(SettingsPlace(.commandBar))
        nav.quickActions = true
    }
    /// Edit Ad Block Filters…, with Cra's own ad blocker.
    func editFilters() { nav.editFilters() }
    /// Edit Ad Block Filters…, with uBlock Origin chosen but not installed.
    func showAdBlocker() { nav.showAdBlocker() }
    var blockLists: BlockListsSheetState { nav.blockLists }
    /// Shortcuts with `action` chosen.
    func showShortcut(_ action: String) {
        nav.shortcut = action
        nav.show(.shortcuts)
    }
    /// The first tab with its Share Cra with a Friend sheet up, as the card's Share Cra button opens it.
    func showShareCra() {
        nav.show(.sync)
        nav.sharing = true
    }
    /// "design/sidebar", or the tab alone for a tab with no pages.
    var debugPane: String { nav.place.name }
    /// cra://debug?settingsPageDrawn=: whether the window holds a page, which it doesn't once closed.
    var debugDrawsPage: Bool { nav.drawsPage }
    /// cra://debug?settingsFocus=: the search button's frame in window coordinates (top-left origin).
    var debugSearchButtonFrame: CGRect { nav.searchButtonFrame }

    /// `cra://debug?settingsSearch=<query>[&pick=<n>]` (#1089): the query typed into the search, what it found,
    /// and with `pick` the nth result picked, as a click on it does.
    func debugSearch(_ query: String, pick: Int?) {
        nav.startSearch()
        nav.query = query
        let found = nav.results
        CraLog.note("settings search: \"\(query)\" found \(found.count)" +
                    (found.first.map { ", first \($0.place.name) / \($0.title)" } ?? ""))
        if let pick, found.indices.contains(pick - 1) { nav.reveal(found[pick - 1]) }
    }
    func didShow() { nav.didShow() }
    /// Arc opens Settings on its first tab each time it is opened, not on the one used last. A height it was dragged to
    /// stays, within the screen.
    func showFirstTabIfClosed() {
        guard let window, !window.isVisible else { return }
        nav.reset()
        window.setFrame(SettingsWindowFrame.reopened(window.frame, openingHeight: SettingsMetrics.windowSize.height,
                                                     screens: NSScreen.screens.map(\.visibleFrame)), display: false)
    }

    init(store: SidebarStore, bindings: KeyBindingRegistry, sync: SettingsSyncService, actions: SettingsActions) {
        nav = SettingsNavigation(store: store)
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: SettingsMetrics.windowSize),
                                    styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        super.init(window: window)
        nav.gateState = { [weak store] in
            SettingsGate.State(settings: store?.settings ?? AppSettings(), localAgents: MCPServer.shared.enabled)
        }
        window.openSearch = { [nav] in nav.startSearch() }
        window.title = SettingsTab.first.title(fullName: store.memberFullName)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.backgroundColor = SettingsPalette.window
        // Opened from a full-screen window, Settings comes over it on that window's Space, as Arc's and Safari's
        // do, instead of macOS swiping back to a Desktop to show it; one shown before follows to the active Space (#431).
        // Resizable windows can be tiled beside a full-screen one; this one stays out of that.
        window.collectionBehavior = [.fullScreenAuxiliary, .fullScreenDisallowsTiling, .moveToActiveSpace]
        let root = SettingsRoot(nav: nav, actions: actions) { [weak window, weak store] tab in
            window?.title = tab.title(fullName: store?.memberFullName ?? NSFullUserName())
        }
            .environment(store).environment(bindings).environment(sync)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(SettingsMetrics.windowSize)
        // Only its height grows. On the view, not in contentMinSize and contentMaxSize: AppKit resets both once a
        // window whose content is a hosting controller's is shown (macOS 27.3).
        NSLayoutConstraint.activate([
            host.view.widthAnchor.constraint(equalToConstant: SettingsMetrics.windowSize.width),
            host.view.heightAnchor.constraint(greaterThanOrEqualToConstant: SettingsMetrics.windowSize.height),
        ])
        window.centerOnTestScreen()
        // A taller window opens its pages with more rows.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { note in
            MainActor.assumeIsolated {
                if let w = note.object as? NSWindow { SettingsRowMount.windowHeight = w.frame.height }
            }
        }
        // On screen: shown and not entirely covered (the window needn't be key).
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [nav] note in
                MainActor.assumeIsolated {
                    guard let w = note.object as? NSWindow else { return }
                    let open = note.name != NSWindow.willCloseNotification && w.occlusionState.contains(.visible)
                    if nav.isOpen != open { nav.isOpen = open }
                    guard note.name == NSWindow.willCloseNotification else { return }
                    // Once it has faded out, or it would empty in sight.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak w] in
                        if w?.isVisible != true { nav.didClose() }
                    }
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// Takes neither the keyboard nor main while Cra comes forward for a press on Picture in Picture's window, as the
/// browser windows do (#1411): AppKit raised it then, over the app the user was in. The covered one goes back behind
/// that app as the activation lands (BrowserWindowsBehind); this keeps AppKit from picking one that isn't covered, such
/// as one on another Space.
final class SettingsWindow: NSWindow {
    override var canBecomeKey: Bool { !CraWindow.stayBehindWhileComingForward && super.canBecomeKey }
    override var canBecomeMain: Bool { !CraWindow.stayBehindWhileComingForward && super.canBecomeMain }

    var openSearch: () -> Void = {}
    /// Only a key nothing in the window took gets here, so "/" in a text field is typed there.
    override func keyDown(with event: NSEvent) {
        if SettingsSearch.opens(typing: event.characters, modifiers: .init(rawValue: event.modifierFlags.rawValue)) {
            openSearch()
        } else {
            super.keyDown(with: event)
        }
    }

    /// It is resizable only to be dragged taller: the green button stays off, each time it is shown, and Window ▸ Zoom
    /// and a double-click on the title bar leave it alone. Opening clears AppKit's automatic key-view selection under
    /// Keyboard navigation (the top-right search button, #2522); Tab still moves through Settings' controls.
    override func makeKeyAndOrderFront(_ sender: Any?) {
        let wasVisible = isVisible
        super.makeKeyAndOrderFront(sender)
        standardWindowButton(.zoomButton)?.isEnabled = false
        if !wasVisible { makeFirstResponder(nil) }
    }
    override func zoom(_ sender: Any?) {}
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(NSWindow.performZoom(_:)) && super.validateMenuItem(menuItem)
    }

    /// Dialog larger than yabai's 500×500 undersized threshold: AppKit reports a main-capable
    /// NSWindow as AXStandardWindow, so yabai tiled it into a BSP slot (#1956). Answering AXDialog lets
    /// yabai auto-float it while keeping it a real window and keeping AeroSpace's workspace placement.
    /// Clients ask by attribute name, which NSWindow answers without its getter, so both answer alike.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        NSAccessibility.Subrole(rawValue: WindowManagers.settingsSubrole)
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .subrole { return WindowManagers.settingsSubrole }
        return super.accessibilityAttributeValue(attribute)
    }
}

/// The tabs over the pane of the chosen one.
struct SettingsRoot: View {
    @Bindable var nav: SettingsNavigation
    let actions: SettingsActions
    let titleChanged: (SettingsTab) -> Void
    @Environment(SidebarStore.self) private var store
    @Environment(\.colorScheme) fileprivate var scheme

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if nav.searching {
                    SettingsSearchField(nav: nav)
                } else {
                    SettingsTabBar(nav: nav)
                }
            }
            .padding(.top, SettingsMetrics.tabBarTop)
            .frame(height: SettingsMetrics.tabBarTop + SettingsMetrics.tabBarHeight, alignment: .top)
            // macOS 27's toolbar: the bar a step lighter than the page (#2158); none before.
            .background(barTone)
            Rectangle().fill(Color(nsColor: SettingsPalette.tabLine)).frame(height: 1)
            Group {
                if !nav.drawsPage {
                    EmptyView()
                } else if nav.searching {
                    SettingsSearchResults(nav: nav)
                } else if nav.tab.pages.isEmpty {
                    pane
                } else {
                    HStack(spacing: 0) {
                        SettingsPageList(nav: nav)
                        Rectangle().fill(Color(nsColor: SettingsPalette.tabLine)).frame(width: 1)
                        pane.frame(width: SettingsMetrics.pageWidth)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Scroll views can draw into the ignored titlebar safe area. Keep every
            // pane inside its viewport below the tabs.
            .clipped()
        }
        .background(Color.settingsWindow)
        .environment(\.settingsHighlight, nav.highlight)
        // Arc's title, the tab's name, centred and dimmed in the title bar (the system's would sit beside the buttons).
        .overlay(alignment: .top) {
            Text(nav.searching ? L10n.tr("Search Settings") : nav.tab.title(fullName: store.memberFullName))
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                .frame(height: 28)
                .allowsHitTesting(false)
        }
        // Search (#1089, Cra's own, Victor's pick of three on 2 Dec): a magnifier at the title bar's right end, and
        // ⌘F, put the field in the tabs' place; again, or Esc, puts the tabs back. "/" opens it too (SettingsWindow).
        // Inset from the top and right edges with a rounded shape so macOS's focus ring fits inside the title bar (#2522).
        .overlay(alignment: .topTrailing) {
            Button { nav.searching ? nav.endSearch() : nav.startSearch() } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(nav.searching ? Color.settingsAccent : Color.secondary)
                    .frame(width: SettingsWindowFrame.searchButtonSize, height: SettingsWindowFrame.searchButtonSize)
                    .contentShape(RoundedRectangle(cornerRadius: SettingsWindowFrame.searchButtonCorner, style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: .command)
            .help(L10n.tr("Search Settings (⌘F)"))
            .accessibilityLabel(L10n.tr("Search Settings"))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { nav.searchButtonFrame = $0 }
            .padding(.top, SettingsWindowFrame.searchButtonTop)
            .padding(.trailing, SettingsWindowFrame.searchButtonTrailing)
        }
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $nav.quickActions) { QuickActionsView().environment(store) }
        .onChange(of: nav.tab) { _, tab in titleChanged(tab) }
        // A name chosen on the first tab's card renames that tab, and the window's title with it (Discussion #1585).
        .onChange(of: store.settings.memberName) { _, _ in titleChanged(nav.tab) }
    }

    @ViewBuilder private var pane: some View {
        switch nav.place.page {
        case .addressBar: DesignAddressBarPage()
        case .sidebar: DesignSidebarPage()
        case .pages: DesignPagesPage()
        case .appIcon: IconPane()
        case .commandBar: DesignCommandBarPage()
        case .previews: PreviewsPage()
        case .behavior: BehaviorPage()
        case .newTabs: NewTabsPage()
        case .views: LinksPane()
        case .containers: ContainersPage(actions: actions)
        case .max: MaxPane(nav: nav)
        case .agents: AgentsPane(actions: actions)
        case .about: SystemAboutPage(actions: actions)
        case .environment: SystemEnvironmentPage()
        // Performance is Cra's own, in no Arc tab: what the recorder saw.
        case .reports: PerformancePane(nav: nav, actions: actions)
        case nil:
            switch nav.tab {
            case .sync: SyncPane(nav: nav, actions: actions)
            case .general: GeneralPage()
            case .profiles: ProfilesPane(nav: nav, actions: actions)
            case .shortcuts: ShortcutsPane(nav: nav, actions: actions)
            case .privacy: PrivacyPane(actions: actions, blockLists: nav.blockLists)
            case .extensions: ExtensionsPane(actions: actions)
            case .design, .tabs, .ai, .system: EmptyView()
            }
        }
    }
}

/// The pages of a tab that has them, down the left of the window (Pacct's mockups, 11 Dec 2026): each name with a
/// chevron, the one shown on a soft fill, as System Settings lists its panes.
private struct SettingsPageList: View {
    let nav: SettingsNavigation

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(nav.tab.pages) { page in
                SettingsPageButton(page: page, selected: nav.page == page) { nav.show(SettingsPlace(page)) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, SettingsMetrics.paneTop - 4)
        .frame(width: SettingsMetrics.pageListWidth)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct SettingsPageButton: View {
    let page: SettingsPage
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                // A longer name in another language (French "Barre de commandes") gets a little smaller, not cut off.
                Text(page.title).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.08 : hovered ? 0.04 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension SettingsRoot {
    private var barTone: Color {
        let look = SettingsTabLookSetting.shared.look
        return scheme == .dark ? .white.opacity(look.barLiftDark) : .black.opacity(look.barShadeLight)
    }
}

/// Arc's tab buttons: the glyph over the name, 55 pt wide at least, the chosen one on a rounded pill with its
/// glyph and name in blue (dark: a navy pill with a hairline; light: a white one with a soft shadow).
struct SettingsTabBar: View {
    let nav: SettingsNavigation

    var body: some View {
        HStack(spacing: 1) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabButton(tab: tab, selected: nav.tab == tab) { nav.show(tab) }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(SidebarStore.self) private var store

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 19))
                    .frame(height: 24)
                Text(tab.title(fullName: store.memberFullName)).font(.system(size: 12))
            }
            .foregroundStyle(selected ? Color.settingsAccent : Color.secondary)
            .padding(.horizontal, 5.5)
            .frame(minWidth: SettingsMetrics.tabMinWidth, minHeight: SettingsMetrics.tabPillHeight)
            .modifier(SettingsSelectedTab(selected: selected, glass: SettingsTabLookSetting.shared.look.glassPill,
                                          light: scheme == .light))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title(fullName: store.memberFullName))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The chosen tab's pill: the system's Liquid Glass under macOS 27's toolbar look, Arc's outlined pill before (#2158).
private struct SettingsSelectedTab: ViewModifier {
    let selected: Bool
    let glass: Bool
    let light: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
        if selected, glass, #available(macOS 26, *) {
            // Dark used to draw Arc's measured pill (pillFillDark/pillRimDark) instead of the real glass Light gets;
            // use the same system effect in both appearances (#2158).
            content
                .glassEffect(.regular, in: shape)
                .onAppear { SettingsTabLookSetting.shared.drawn = "glass" }
        } else {
            content
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                            .fill(Color(nsColor: SettingsPalette.selectedTab))
                            .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                                .strokeBorder(Color(nsColor: SettingsPalette.selectedTabBorder), lineWidth: 1))
                            .shadow(color: .black.opacity(light ? 0.12 : 0), radius: 6, y: 2)
                    }
                }
                .onAppear { if selected { SettingsTabLookSetting.shared.drawn = "outlined" } }
        }
    }
}

/// The search field in the tabs' place (#1089): focused when it opens, Esc closes it, ↓ ↑ and Return pick.
private struct SettingsSearchField: View {
    @Bindable var nav: SettingsNavigation
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L10n.tr("Search every setting"), text: $nav.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { if let first = nav.selectedResult { nav.reveal(first) } }
                .onKeyPress(.downArrow) { nav.moveSelection(1); return .handled }
                .onKeyPress(.upArrow) { nav.moveSelection(-1); return .handled }
                .onExitCommand { nav.endSearch() }
            if !nav.query.isEmpty {
                Button { nav.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.lookup(L10n.key("Clear search"), english: L10n.tr("Clear")))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 360, height: 30)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
            .fill(Color(nsColor: SettingsPalette.card)))
        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
            .strokeBorder(Color.settingsHairline, lineWidth: 1))
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .onAppear {
            // Let the new field join the window before asking it to take keyboard input.
            DispatchQueue.main.async { focused = true }
        }
    }
}

extension SettingsNavigation {
    private static let entriesWithoutMonochromeTint = SettingsIndex.entries.filter {
        $0.page != .sidebar || $0.title != "Monochrome tint on glass"
    }
    /// Clear glass has no opacity, active-only or monochrome tweaks of its own: they are Tinted's.
    private static let entriesWithoutTintedTweaks = entriesWithoutMonochromeTint.filter {
        $0.page != .sidebar || !["Glass on active items only", "Glass opacity"].contains($0.title)
    }
    var results: [SettingsEntry] {
        let glassEnabled = store.settings.liquidGlassSidebarControls && SidebarControlGlass.isSupported
        guard glassEnabled else { return SettingsSearch.results(for: query, in: Self.entriesWithoutTintedTweaks) }
        if store.settings.glassStyle == .clear { return SettingsSearch.results(for: query, in: Self.entriesWithoutTintedTweaks) }
        return SettingsSearch.results(for: query, in: store.settings.sidebarGlassActiveOnly ? SettingsIndex.entries : Self.entriesWithoutMonochromeTint)
    }
    var selectedResult: SettingsEntry? {
        let r = results
        return r.indices.contains(selection) ? r[selection] : r.first
    }
    func moveSelection(_ by: Int) {
        let count = results.count
        guard count > 0 else { return }
        selection = min(max(0, selection + by), count - 1)
    }
}

/// What the query finds, in the pane's place: each row's tab glyph, its name, and where it is.
private struct SettingsSearchResults: View {
    let nav: SettingsNavigation

    var body: some View {
        let results = nav.results
        Group {
            if nav.query.trimmingCharacters(in: .whitespaces).isEmpty {
                hint(L10n.tr("Type what you’re looking for: a setting, a switch or a tab."))
            } else if results.isEmpty {
                hint(L10n.tr("No settings match “\(nav.query)”."))
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.offset) { i, entry in
                                SettingsSearchRow(entry: entry, selected: i == min(nav.selection, results.count - 1)) {
                                    nav.reveal(entry)
                                }
                                .id(i)
                            }
                        }
                        .padding(.horizontal, SettingsMetrics.paneInset - 10)
                        .padding(.vertical, SettingsMetrics.paneTop)
                    }
                    .onChange(of: nav.selection) { _, i in proxy.scrollTo(i) }
                }
            }
        }
        .onChange(of: nav.query) { _, _ in nav.selection = 0 }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 40)
    }
}

private struct SettingsSearchRow: View {
    let entry: SettingsEntry
    let selected: Bool
    let pick: () -> Void
    @State private var hovered = false
    @Environment(SidebarStore.self) private var store

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: entry.tab.symbol).font(.system(size: 14))
                    .foregroundStyle(Color.settingsAccent)
                    .frame(width: 22, height: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.lookup(entry.title)).font(.system(size: 13))
                    Text(place).font(.system(size: 11)).foregroundStyle(.secondary)
                    if !entry.detail.isEmpty {
                        Text(L10n.lookup(entry.detail)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous)
                .fill(Color.settingsAccent.opacity(selected ? 0.16 : hovered ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    /// "Tabs & Links ▸ Views ▸ Peek": the tab, its page and the section, each when there is one.
    private var place: String { entry.trail(fullName: store.memberFullName) }
}

extension SidebarStore {
    /// The member's name as Settings shows it: the card's chosen name, else macOS's (Discussion #1585).
    var memberFullName: String { settings.memberFullName(macName: NSFullUserName()) }
}
