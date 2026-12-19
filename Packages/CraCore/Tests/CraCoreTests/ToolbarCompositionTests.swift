import Foundation
import CraCore
import Testing

/// The toolbar's buttons (Arc 1.170/1.171). A split pane's bar follows focus and hover (GitHub #178).
struct ToolbarCompositionTests {
    /// An empty pane's bar reads "Search or Enter URL…" in medium, as Arc's does, like the sidebar's "Search..."
    /// (#1400). Measured on the 2x capture in PR #1451: the strokes are 9.8 px wide in Arc, 8.2 in Cra's regular and
    /// 9.6 in medium, and the line as long as Arc's in medium (537 against 536 px; regular 524).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func theEmptyBarsPlaceholderIsMedium() {
        #expect(ToolbarComposition.placeholder == "Search or Enter URL…")
        #expect(ToolbarComposition.placeholderIsMedium)
    }

    /// The bar's ← → and ↻ read a little heavier than its other glyphs: 15.5 pt medium, where Cra drew them 15 pt
    /// regular, and 16 pt semibold read too big and 17 pt heavy too bold (Victor's eye on 9 Dec 2026, #1400). The
    /// sidebar's header draws the same, and its toggle and the site's lock stay regular.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func theNavigationGlyphsAreBiggerAndHeavier() {
        #expect(ToolbarComposition.navigationGlyphPointSize == 15.5)
        #expect(ToolbarComposition.navigationGlyphWeight == .medium)
        // A narrow sidebar's are smaller with their 28 pt boxes, as Arc's are (#1400).
        #expect(ToolbarComposition.narrowNavigationGlyphPointSize == 13.5)
        #expect(ToolbarComposition.narrowNavigationGlyphPointSize < ToolbarComposition.navigationGlyphPointSize)
        // Its ••• take the same size but more weight than its arrows (Victor, 9 Dec 2026).
        #expect(ToolbarComposition.narrowNavigationGlyphWeight == .semibold)
        #expect(ToolbarComposition.narrowMoreGlyphWeight == .bold)
        #expect(ToolbarComposition.navigationGlyphWeight == .medium)
    }

    /// The sidebar toggle is medium, as heavy as the ← → ↻ beside it, in the bar and in the sidebar's header: regular
    /// read lighter and smaller than Arc's toggle (#1597, Victor's choice on 13 Dec 2026 over #1400's regular).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1597"))
    func theSidebarToggleTakesTheArrowsWeight() {
        #expect(ToolbarComposition.toggleGlyphWeight == .medium)
        #expect(ToolbarComposition.toggleGlyphWeight == ToolbarComposition.navigationGlyphWeight)
    }

    /// The sidebar's address pill: Copy URL, Reader and Extensions take the navigation's medium, where they were regular
    /// and read thinner than the ← → ↻ beside them (PR #1475, after #1400 made the navigation medium).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func theAddressPillsButtonsTakeTheNavigationsWeight() {
        #expect(ToolbarComposition.urlPillGlyphWeight == .medium)
        #expect(ToolbarComposition.urlPillGlyphWeight == ToolbarComposition.navigationGlyphWeight)
    }

    /// The Little Window's puzzle piece and Copy Link take the address pill's medium, where they were regular and read
    /// thinner than the main window's toolbar and sidebar (ikoshura, PR #1905).
    @Test
    func theLittleWindowsButtonsTakeTheAddressPillsWeight() {
        #expect(ToolbarComposition.littleWindowGlyphWeight == .medium)
        #expect(ToolbarComposition.littleWindowGlyphWeight == ToolbarComposition.urlPillGlyphWeight)
    }

    typealias T = ToolbarComposition

    private func bar(_ kind: T.Kind, split: Bool = false, sidebar: Bool = false, showSidebarButton: Bool = true,
                     focused: Bool = true, hovered: Bool = false,
                     back: Bool = false, forward: Bool = false, loading: Bool = false, pinned: [String] = []) -> T {
        T(kind: kind, inSplit: split, sidebarVisible: sidebar, showSidebarButton: showSidebarButton,
          focusedPane: focused, hovered: hovered, canGoBack: back,
          canGoForward: forward, isLoading: loading, pinnedExtensions: pinned)
    }

    @Test func hidingTheSidebarButtonKeepsNavigation() throws {
        let hidden = bar(.normal, showSidebarButton: false, back: true, forward: true, loading: true)
        #expect(hidden.left == [.back(enabled: true), .forward(enabled: true), .reload(loading: true, enabled: true)])
        #expect(!hidden.left.contains(.toggleSidebar))
        #expect(bar(.normal, sidebar: true, showSidebarButton: false).left
                == [.back(enabled: false), .forward(enabled: false), .reload(loading: false, enabled: true)])
        #expect(bar(.normal, sidebar: false, showSidebarButton: false, back: true).left.first == .back(enabled: true))

        let oldSettings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(oldSettings.showSidebarButton)
        var off = AppSettings()
        off.showSidebarButton = false
        let restoredOff = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off))
        #expect(!restoredOff.showSidebarButton)
        #expect(UsageStats.reportedSettings.contains("showSidebarButton"))
        #expect(SettingsIndex.entries.contains { $0.title == "Show the sidebar button" && $0.page == .sidebar })
    }

    /// The full bar with the sidebar hidden: the toggle first, then ← → ↻ (#50).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/50"))
    func theFullBar() {
        let full = bar(.normal, back: true, loading: true, pinned: ["a", "b"])
        // Toggle, ← → and ↻ (an ✕ while loading); pinned extensions, Extensions, Split View.
        #expect(full.left == [.toggleSidebar, .back(enabled: true), .forward(enabled: false), .reload(loading: true, enabled: true)])
        #expect(full.right == [.pinnedExtension("a"), .pinnedExtension("b"), .extensions, .addSplit])
    }

    /// With no extension installed the sliders still open the Site Control Center (Share, Boost,
    /// Capture, the site's settings), as in Arc (#226).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/226"))
    func theSlidersShowWithoutExtensions() {
        #expect(bar(.normal).right == [.extensions, .addSplit])
        #expect(bar(.normal, split: true).right == [.extensions, .splitOptions, .closePane])
    }

    /// The sidebar's URL field (toolbar hidden): pins while they fit, Copy Link, then the sliders,
    /// with or without extensions (#226).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/226"))
    func theURLFieldHasTheSlidersWithoutExtensions() {
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224) == [.copyURL, .extensions])
        #expect(T.urlFieldAccessories(pinnedExtensions: ["a", "b"], fieldWidth: 224)
            == [.pinnedExtension("a"), .pinnedExtension("b"), .copyURL, .extensions])
        // Too many to leave the address its room: they go in the grid over the favorites.
        #expect(T.urlFieldAccessories(pinnedExtensions: ["a", "b", "c", "d", "e"], fieldWidth: 224) == [.copyURL, .extensions])
    }

    /// With the sidebar shown its header carries the toggle and the bar has none (#50).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/50"))
    func theShownSidebarCarriesTheToggle() {
        // Arc 1.171, #50: the sidebar's header has the toggle, the bar none.
        #expect(bar(.normal, sidebar: true).left == [.back(enabled: false), .forward(enabled: false), .reload(loading: false, enabled: true)])
        #expect(bar(.noTab, sidebar: true).left.first == .back(enabled: false))
        #expect(bar(.developer, sidebar: true).left.isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/178")) func theFocusedPaneHasEverythingButTheToggleAndSplitView() {
        // Arc 1.171 (#178): ← → ↻ · address · pinned extensions · Extensions · options · close.
        let pane = bar(.normal, split: true, back: true, loading: true, pinned: ["a"])
        #expect(pane.left == [.back(enabled: true), .forward(enabled: false), .reload(loading: true, enabled: true)])
        #expect(pane.right == [.pinnedExtension("a"), .extensions, .splitOptions, .closePane])
    }

    /// A right-click on a working ↻ shows the reload menu (PR #517), a split pane's too: the pane's
    /// bar focuses its page first, so Force Refresh and Clear Cookies act on that pane.
    @Test func everyWorkingReloadHasTheMenu() {
        #expect(bar(.normal).reloadMenu)
        #expect(bar(.normal, split: true).reloadMenu)
        #expect(bar(.normal, split: true, focused: false, hovered: true).reloadMenu)
        // No ↻ (an unfocused pane's essentials, the developer bar) or a greyed one: no menu.
        #expect(!bar(.normal, split: true, focused: false).reloadMenu)
        #expect(!bar(.developer).reloadMenu)
        #expect(!bar(.noTab).reloadMenu)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/178")) func anUnfocusedPaneShowsOnlyTheEssentials() {
        // Arc's onlyShowEssentialControls: ← →, the address and close.
        let pane = bar(.normal, split: true, focused: false, back: true, pinned: ["a"])
        #expect(pane.left == [.back(enabled: true), .forward(enabled: false)])
        #expect(pane.right == [.closePane])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/178")) func hoveringAnUnfocusedPaneRevealsItsControls() {
        // Arc's onHover blueprint: the focused pane's set, so a click that focuses it moves nothing.
        let pane = bar(.normal, split: true, focused: false, hovered: true, pinned: ["a"])
        #expect(pane.left == [.back(enabled: false), .forward(enabled: false), .reload(loading: false, enabled: true)])
        #expect(pane.right == [.pinnedExtension("a"), .extensions, .splitOptions, .closePane])
        #expect(pane == bar(.normal, split: true, pinned: ["a"]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/178")) func hoverChangesNothingOutsideASplit() {
        let a = bar(.normal, pinned: ["a"])
        #expect(bar(.normal, hovered: true, pinned: ["a"]) == a)
        #expect(bar(.normal, focused: false, pinned: ["a"]) == a)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/178")) func anEmptyPaneHasGreyedNavigationAndClose() {
        for focused in [true, false] {
            for hovered in [true, false] {
                let pane = bar(.emptyPane, split: true, focused: focused, hovered: hovered, pinned: ["a"])
                #expect(pane.left == [.back(enabled: false), .forward(enabled: false)])
                #expect(pane.right == [.closePane])
            }
        }
    }

    @Test func noTabGreysTheNavigation() {
        let noTab = bar(.noTab, pinned: ["a"])
        #expect(noTab.left == [.toggleSidebar, .back(enabled: false), .forward(enabled: false), .reload(loading: false, enabled: false)])
        #expect(noTab.right == [.pinnedExtension("a"), .extensions, .addSplit])
    }

    /// The developer bar: Copy, a divider, Capture Window and Capture (Arc 1.176.1, #1295), a divider, then
    /// Console, Network and Inspect (#88), then Arc's Extensions Menu before the pinned extensions and Split View
    /// (Arc 1.171, AX read 8 Nov 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/88"))
    func theDeveloperBar() {
        // Copy · divider · Console, Network, Inspect before the right end (Arc 1.170, #88).
        let dev = bar(.developer, pinned: ["a", "b"])
        #expect(dev.left == [.toggleSidebar])
        #expect(dev.right == [.copyURL, .divider, .captureWindow, .capture, .secondDivider, .console, .network, .inspect, .extensions, .pinnedExtension("a"),
                              .pinnedExtension("b"), .addSplit])
    }
}

/// Arc's translate button (#310): on a page Chromium can translate, the first of the right-hand
/// buttons, left of the sliders; not on an unfocused split pane's essentials.
struct ToolbarTranslateTests {
    typealias T = ToolbarComposition

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/310"))
    func translatablePageHasTheButton() {
        let bar = T(kind: .normal, inSplit: false, sidebarVisible: true, focusedPane: true, canGoBack: false, canGoForward: false,
                    isLoading: false, pinnedExtensions: [], translatable: true)
        #expect(bar.right == [.translate, .extensions, .addSplit])
        let plain = T(kind: .normal, inSplit: false, sidebarVisible: true, focusedPane: true, canGoBack: false, canGoForward: false,
                      isLoading: false, pinnedExtensions: [])
        #expect(!plain.right.contains(.translate))
    }

    @Test func notOnAnUnfocusedPane() {
        let pane = T(kind: .normal, inSplit: true, sidebarVisible: true, focusedPane: false, canGoBack: false, canGoForward: false,
                     isLoading: false, pinnedExtensions: [], translatable: true)
        #expect(pane.right == [.closePane])
    }
}

/// The blocked pop-ups button (#357): while Chromium holds back pop-ups, before the translate
/// button; not on an unfocused split pane's essentials.
struct ToolbarBlockedPopupsTests {
    typealias T = ToolbarComposition

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/357"))
    func blockedPopupsHaveTheButton() {
        let bar = T(kind: .normal, inSplit: false, sidebarVisible: true, focusedPane: true, canGoBack: false, canGoForward: false,
                    isLoading: false, pinnedExtensions: [], translatable: true, blockedPopups: true)
        #expect(bar.right == [.blockedPopups, .translate, .extensions, .addSplit])
        let plain = T(kind: .normal, inSplit: false, sidebarVisible: true, focusedPane: true, canGoBack: false, canGoForward: false,
                      isLoading: false, pinnedExtensions: [])
        #expect(!plain.right.contains(.blockedPopups))
        let pane = T(kind: .normal, inSplit: true, sidebarVisible: true, focusedPane: false, canGoBack: false, canGoForward: false,
                     isLoading: false, pinnedExtensions: [], blockedPopups: true)
        #expect(pane.right == [.closePane])
    }
}

/// Reader's button (#1202, not in Arc): while the page has an article, right after the Extensions button (the sliders)
/// and before Split View, and last among the sidebar URL field's accessories (#1253), filled while Reader is open;
/// never on a page without one, an unfocused split pane's essentials, an empty pane or the no-tab bar. It shows only
/// with Settings ▸ General ▸ "Show the Reader button" on, off by default (#1253).
struct ToolbarReaderTests {
    typealias T = ToolbarComposition

    private func bar(_ kind: T.Kind = .normal, split: Bool = false, focused: Bool = true, reader: T.ReaderButton) -> T {
        T(kind: kind, inSplit: split, sidebarVisible: true, focusedPane: focused, canGoBack: false, canGoForward: false,
          isLoading: false, pinnedExtensions: ["ublock"], translatable: true, blockedPopups: true, reader: reader)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"), .bug("https://github.com/VictorKildahl/cra/issues/1253"))
    func anArticlesButtonFollowsTheSliders() {
        #expect(bar(reader: .offered).right == [.blockedPopups, .translate, .pinnedExtension("ublock"), .extensions, .reader(open: false), .addSplit])
        #expect(bar(reader: .open).right.suffix(2) == [.reader(open: true), .addSplit])
        // A split pane has no Split View button: Reader ends the page's buttons, before the split's own.
        #expect(bar(split: true, reader: .offered).right
                == [.blockedPopups, .translate, .pinnedExtension("ublock"), .extensions, .reader(open: false), .splitOptions, .closePane])
        // The developer bar has the sliders first, then the pinned extensions; Reader follows them.
        #expect(bar(.developer, reader: .offered).right
                == [.copyURL, .divider, .captureWindow, .capture, .secondDivider, .console, .network, .inspect, .blockedPopups, .translate, .extensions, .pinnedExtension("ublock"),
                    .reader(open: false), .addSplit])
        #expect(!bar(reader: .none).right.contains { if case .reader = $0 { true } else { false } })
    }

    /// Off by default, as Arc has no Reader on the Mac: the button shows only with the setting on (#1253).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1253"))
    func theButtonIsASetting() throws {
        for state in [T.ReaderButton.none, .offered, .open] {
            #expect(state.shown(false) == .none)
            #expect(state.shown(true) == state)
        }
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.showReaderButton)
        #expect(!AppSettings().showReaderButton)
        var on = AppSettings()
        on.showReaderButton = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).showReaderButton)
        #expect(UsageStats.reportedSettings.contains("showReaderButton"))
        #expect(SettingsIndex.entries.contains { $0.title == "Show the Reader button" && $0.page == .addressBar })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func notWhereThereIsNoPage() {
        #expect(bar(split: true, focused: false, reader: .offered).right == [.closePane])
        #expect(!bar(.emptyPane, reader: .offered).right.contains(.reader(open: false)))
        #expect(!bar(.noTab, reader: .offered).right.contains(.reader(open: false)))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"), .bug("https://github.com/VictorKildahl/cra/issues/1253"))
    func theSidebarsURLFieldHasItToo() {
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224, reader: .offered) == [.copyURL, .extensions, .reader(open: false)])
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224, reader: .open) == [.copyURL, .extensions, .reader(open: true)])
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224) == [.copyURL, .extensions])
        // A Peek's field leaves Reader out: it is for the tab's own page (#1891 keeps the rest).
        #expect(PeekAddress.fieldAccessories(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224, reader: .offered)) == [.copyURL, .extensions])
    }
}

/// Cra's ↻ read a little bigger than Arc's (giladgd's screenshots on #942, #1733): arrow.clockwise's ring is 0.474 of its
/// point size out from its centre, Arc's 6.977 pt.
struct ReloadGlyphSizeTests {
    @Test("↻ is drawn at the size that gives Arc's ring",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func reloadMatchesArcsRing() {
        let ring = ToolbarComposition.reloadGlyphPointSize * 7.35 / 15.5
        #expect(abs(ring - DoubleArrowGlyph.outerRadius) < 0.05)
        #expect(ToolbarComposition.reloadGlyphPointSize < ToolbarComposition.navigationGlyphPointSize)
        #expect(ToolbarComposition.navigationGlyphPointSize == 15.5)
    }
}
