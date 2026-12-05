import CraCore
import Testing

/// The toolbar's buttons (Arc 1.170/1.171). A split pane's bar follows focus and hover (GitHub #178).
struct ToolbarCompositionTests {
    typealias T = ToolbarComposition

    private func bar(_ kind: T.Kind, split: Bool = false, sidebar: Bool = false, focused: Bool = true, hovered: Bool = false,
                     back: Bool = false, forward: Bool = false, loading: Bool = false, pinned: [String] = []) -> T {
        T(kind: kind, inSplit: split, sidebarVisible: sidebar, focusedPane: focused, hovered: hovered, canGoBack: back,
          canGoForward: forward, isLoading: loading, pinnedExtensions: pinned)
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

    /// The developer bar: Copy, a divider, then Console, Network and Inspect (#88), then Arc's
    /// Extensions Menu before the pinned extensions and Split View (Arc 1.171, AX read 8 Nov 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/88"))
    func theDeveloperBar() {
        // Copy · divider · Console, Network, Inspect before the right end (Arc 1.170, #88).
        let dev = bar(.developer, pinned: ["a", "b"])
        #expect(dev.left == [.toggleSidebar])
        #expect(dev.right == [.copyURL, .divider, .console, .network, .inspect, .extensions, .pinnedExtension("a"),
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

/// Reader's button (#1202, not in Arc): while the page has an article, first of the page's buttons on the right and
/// first among the sidebar URL field's accessories, filled while Reader is open; never on a page without one,
/// an unfocused split pane's essentials, an empty pane or the no-tab bar.
struct ToolbarReaderTests {
    typealias T = ToolbarComposition

    private func bar(_ kind: T.Kind = .normal, split: Bool = false, focused: Bool = true, reader: T.ReaderButton) -> T {
        T(kind: kind, inSplit: split, sidebarVisible: true, focusedPane: focused, canGoBack: false, canGoForward: false,
          isLoading: false, pinnedExtensions: ["ublock"], translatable: true, blockedPopups: true, reader: reader)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func anArticleHasTheButtonFirst() {
        #expect(bar(reader: .offered).right == [.reader(open: false), .blockedPopups, .translate, .pinnedExtension("ublock"), .extensions, .addSplit])
        #expect(bar(reader: .open).right.first == .reader(open: true))
        // The developer bar keeps its tools first; Reader leads the page's own buttons after them.
        #expect(Array(bar(.developer, reader: .offered).right.prefix(7))
                == [.copyURL, .divider, .console, .network, .inspect, .reader(open: false), .blockedPopups])
        #expect(!bar(reader: .none).right.contains { if case .reader = $0 { true } else { false } })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func notWhereThereIsNoPage() {
        #expect(bar(split: true, focused: false, reader: .offered).right == [.closePane])
        #expect(!bar(.emptyPane, reader: .offered).right.contains(.reader(open: false)))
        #expect(!bar(.noTab, reader: .offered).right.contains(.reader(open: false)))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func theSidebarsURLFieldHasItToo() {
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224, reader: .offered) == [.reader(open: false), .copyURL, .extensions])
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224, reader: .open) == [.reader(open: true), .copyURL, .extensions])
        #expect(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224) == [.copyURL, .extensions])
        // A Peek's field keeps Copy Link alone: Reader is for the tab's own page.
        #expect(PeekAddress.fieldAccessories(T.urlFieldAccessories(pinnedExtensions: [], fieldWidth: 224, reader: .offered)) == [.copyURL])
    }
}
