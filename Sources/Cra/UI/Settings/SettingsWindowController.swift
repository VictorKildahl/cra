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
    /// The glyph over the tab's name. Arc draws its own; these are the SF Symbols closest to them.
    var symbol: String {
        switch self {
        // Arc's Account glyph, the person on a card beside an @ (macOS 13+); a plain person card before it.
        case .sync:
            return NSImage(systemSymbolName: "person.crop.square.filled.and.at.rectangle", accessibilityDescription: nil) != nil
                ? "person.crop.square.filled.and.at.rectangle" : "person.crop.square"
        case .general: return "gearshape"
        case .profiles: return "person"
        // macOS 15.1 added Apple's mark; before it, sparkles.
        case .max: return NSImage(systemSymbolName: "apple.intelligence", accessibilityDescription: nil) != nil ? "apple.intelligence" : "sparkles"
        case .links: return "macwindow.on.rectangle"
        case .shortcuts: return "keyboard"
        case .icon: return "app.dashed"
        case .advanced: return "slider.horizontal.3"
        case .privacy: return "hand.raised"
        case .extensions: return "puzzlepiece.extension"
        // An agent's cursor moving in a page, as Cra draws it while an agent works.
        case .agents: return "cursorarrow.motionlines"
        }
    }
}

/// The tab Settings is on. Arc's window shows its tabs in a toolbar and switches between them at once.
@MainActor
@Observable
final class SettingsNavigation {
    private let store: SidebarStore

    init(store: SidebarStore) { self.store = store }

    private(set) var tab: SettingsTab = .first
    /// The window is on screen: panes that refresh (Performance) stop while it is closed or covered.
    var isOpen = false
    /// Counts each time Settings is brought up: panes showing what changed elsewhere (a profile's
    /// languages, set on Chromium's page) read it again.
    private(set) var shown = 0
    func didShow() { shown += 1 }

    func show(_ t: SettingsTab) { if t != tab { tab = t } }

    /// The action Shortcuts opens on: Use Both's toast's "Edit the shortcut" (#374).
    var shortcut: String?
    /// The first tab's Share Cra with a Friend sheet is up.
    var sharing = false

    // Search (Discussion #1089, not in Arc): the field takes the tabs' place and the results the pane's.
    var searching = false
    var query = ""
    /// The result ↓ ↑ moved to, which Return picks.
    var selection = 0
    /// The row a picked result went to: its pane scrolls to it and lights it for a moment.
    private(set) var highlight: String?
    private var highlightGeneration = 0

    func startSearch() { searching = true }
    func endSearch() {
        searching = false
        query = ""
    }

    /// A result picked: its tab, scrolled to the row (or its section) and lit for a moment.
    func reveal(_ entry: SettingsEntry) {
        endSearch()
        show(entry.tab)
        highlight = entry.target
        highlightGeneration += 1
        let generation = highlightGeneration
        CraLog.note("settings search: showed \(entry.tab.rawValue), lit \(entry.target ?? "nothing")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.highlightGeneration == generation else { return }
            self.highlight = nil
        }
    }
}

/// Arc's Settings window: 684 × 650, fixed, close button only, the tab's name as its title and a toolbar of tabs
/// 32 pt down (measured on Arc 1.172.2, 11 and 12 Nov 2026, GitHub #372). It opens on the first tab every time, in
/// the same place, and a tab switch is instant. The tabs are drawn by the content view under a transparent title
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

    func show(_ tab: SettingsTab) { nav.show(tab) }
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
    var debugPane: String { nav.tab.rawValue }

    /// `cra://debug?settingsSearch=<query>[&pick=<n>]` (#1089): the query typed into the search, what it found,
    /// and with `pick` the nth result picked, as a click on it does.
    func debugSearch(_ query: String, pick: Int?) {
        nav.startSearch()
        nav.query = query
        let found = nav.results
        CraLog.note("settings search: \"\(query)\" found \(found.count)" +
                    (found.first.map { ", first \($0.tab.rawValue) / \($0.title)" } ?? ""))
        if let pick, found.indices.contains(pick - 1) { nav.reveal(found[pick - 1]) }
    }
    func didShow() { nav.didShow() }
    /// Arc opens Settings on its first tab each time it is opened, not on the one used last.
    func showFirstTabIfClosed() { if window?.isVisible != true { nav.show(.first) } }

    init(store: SidebarStore, bindings: KeyBindingRegistry, sync: SettingsSyncService, actions: SettingsActions) {
        nav = SettingsNavigation(store: store)
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: SettingsMetrics.windowSize),
                                    styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = SettingsTab.first.title(fullName: NSFullUserName())
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.backgroundColor = SettingsPalette.window
        // Opened from a full-screen window, Settings comes over it on that window's Space, as Arc's and Safari's
        // do, instead of macOS swiping back to a Desktop to show it; one shown before follows to the active Space (#431).
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let root = SettingsRoot(nav: nav, actions: actions) { [weak window] tab in window?.title = tab.title(fullName: NSFullUserName()) }
            .environment(store).environment(bindings).environment(sync)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(SettingsMetrics.windowSize)
        window.centerOnTestScreen()
        // On screen: shown and not entirely covered (the window needn't be key).
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [nav] note in
                MainActor.assumeIsolated {
                    guard let w = note.object as? NSWindow else { return }
                    let open = note.name != NSWindow.willCloseNotification && w.occlusionState.contains(.visible)
                    if nav.isOpen != open { nav.isOpen = open }
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// Takes neither the keyboard nor main while Cra comes forward for a press on Picture in Picture's window, as the
/// browser windows do (#1411): AppKit raised it then, over the app the user was in. The covered one is out of sight
/// meanwhile (BrowserWindowsBehind); this keeps AppKit from picking one that isn't, such as one on another Space.
final class SettingsWindow: NSWindow {
    override var canBecomeKey: Bool { !CraWindow.stayBehindWhileComingForward && super.canBecomeKey }
    override var canBecomeMain: Bool { !CraWindow.stayBehindWhileComingForward && super.canBecomeMain }
}

/// The tabs over the pane of the chosen one.
struct SettingsRoot: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    let titleChanged: (SettingsTab) -> Void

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
            Rectangle().fill(Color(nsColor: SettingsPalette.tabLine)).frame(height: 1)
            Group {
                if nav.searching { SettingsSearchResults(nav: nav) } else { pane }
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
            Text(nav.searching ? "Search Settings" : nav.tab.title(fullName: NSFullUserName()))
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                .frame(height: 28)
                .allowsHitTesting(false)
        }
        // Search (#1089, Cra's own, Victor's pick of three on 2 Dec): a magnifier at the title bar's right end, and
        // ⌘F, put the field in the tabs' place; again, or Esc, puts the tabs back.
        .overlay(alignment: .topTrailing) {
            Button { nav.searching ? nav.endSearch() : nav.startSearch() } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(nav.searching ? Color.settingsBlue : Color.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: .command)
            .help("Search Settings (⌘F)")
            .accessibilityLabel("Search Settings")
            .padding(.trailing, 8)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: nav.tab) { _, tab in titleChanged(tab) }
    }

    @ViewBuilder private var pane: some View {
        switch nav.tab {
        case .sync: SyncPane(nav: nav)
        case .general: GeneralPane(nav: nav)
        case .profiles: ProfilesPane(nav: nav, actions: actions)
        case .max: MaxPane()
        case .links: LinksPane()
        case .shortcuts: ShortcutsPane(nav: nav, actions: actions)
        case .icon: IconPane()
        case .advanced:
            // Performance is Cra's own, in no Arc tab: what the recorder saw, at the foot of Advanced.
            SettingsCardPane {
                AdvancedPane(actions: actions).settingsNested()
                SettingsHeader("Performance").padding(.top, 20)
                PerformancePane(nav: nav, actions: actions).settingsNested()
            }
        case .privacy: PrivacyPane(actions: actions)
        case .extensions: ExtensionsPane(actions: actions)
        case .agents: AgentsPane(actions: actions)
        }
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

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 19))
                    .frame(height: 24)
                Text(tab.title(fullName: NSFullUserName())).font(.system(size: 12))
            }
            .foregroundStyle(selected ? Color.settingsBlue : Color.secondary)
            .padding(.horizontal, 5.5)
            .frame(minWidth: SettingsMetrics.tabMinWidth, minHeight: SettingsMetrics.tabPillHeight)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                        .fill(Color(nsColor: SettingsPalette.selectedTab))
                        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                            .strokeBorder(Color(nsColor: SettingsPalette.selectedTabBorder), lineWidth: 1))
                        .shadow(color: .black.opacity(scheme == .light ? 0.12 : 0), radius: 6, y: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title(fullName: NSFullUserName()))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The search field in the tabs' place (#1089): focused when it opens, Esc closes it, ↓ ↑ and Return pick.
private struct SettingsSearchField: View {
    @Bindable var nav: SettingsNavigation
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search every setting", text: $nav.query)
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
                    .accessibilityLabel("Clear")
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
        $0.tab != .general || $0.title != "Monochrome tint on glass"
    }
    private static let entriesWithoutGlassTweaks = entriesWithoutMonochromeTint.filter {
        $0.tab != .general || !["Glass on active items only", "Glass opacity"].contains($0.title)
    }

    var results: [SettingsEntry] {
        let glassEnabled = store.settings.liquidGlassSidebarControls && SidebarControlGlass.isSupported
        guard glassEnabled else { return SettingsSearch.results(for: query, in: Self.entriesWithoutGlassTweaks) }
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
                hint("Type what you’re looking for: a setting, a switch or a tab.")
            } else if results.isEmpty {
                hint("No settings match “\(nav.query)”.")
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

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: entry.tab.symbol).font(.system(size: 14))
                    .foregroundStyle(Color.settingsBlue)
                    .frame(width: 22, height: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.system(size: 13))
                    Text(place).font(.system(size: 11)).foregroundStyle(.secondary)
                    if !entry.detail.isEmpty {
                        Text(entry.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous)
                .fill(Color.settingsBlue.opacity(selected ? 0.16 : hovered ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    /// "Links ▸ Peek": the tab, and the section when there is one.
    private var place: String {
        let tab = entry.tab.title(fullName: NSFullUserName())
        return entry.section.isEmpty ? tab : "\(tab) ▸ \(entry.section)"
    }
}
