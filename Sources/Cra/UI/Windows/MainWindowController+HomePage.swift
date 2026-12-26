import AppKit
import UniformTypeIdentifiers

/// The home page in a browser window (CraCore HomePage): which card shows it, its sites, the bar on its box, and the
/// New Tab Settings ▸ Tabs ▸ "New tab opens" ▸ Home Page makes.
extension MainWindowController {
    /// The page's own box or a key opened its search: not a new tab, so the page doesn't play in again.
    func openHomeSearchFromPage() {
        homeSearchFromPage = true
        defer { homeSearchFromPage = false }
        openCommandBar(.newTab)
    }

    func makeHomePage() -> HomePageView {
        hasHomePage = true
        let page = HomePageView(favicons: app.favicons)
        // A click or a key while the search is already open in the page goes on with it, not a new one.
        page.onSearch = { [weak self] in
            guard let self else { return }
            if self.commandBar.isOpen, let field = self.homePage.search?.field {
                self.window?.makeFirstResponder(field)
                return
            }
            self.openHomeSearchFromPage()
        }
        page.onType = { [weak self] text in
            guard let self else { return }
            if !(self.commandBar.isOpen && self.homePage.searching) { self.openHomeSearchFromPage() }
            if self.commandBar.isOpen { self.commandBar.typeIn(text) }
        }
        page.onOpen = { [weak self] site, mods in self?.openHomeSite(site, modifiers: mods) }
        page.onHide = { [weak self] site in
            guard let self, !self.store.settings.homeHiddenSites.contains(site.host) else { return }
            self.store.settings.homeHiddenSites.append(site.host)
        }
        page.otherTabs = { [weak self] in
            guard let self else { return [] }
            return self.store.recentTabs(in: self.focusedSpaceID, limit: 13, window: self.windowID)
                .filter { $0 != self.selectedTabID }
                .compactMap { id in
                    guard let item = self.store.item(id), !item.isEmptyTab, let tab = item.tab else { return nil }
                    return (id, tab.savedTitle.isEmpty ? SuggestionEngine.humanURL(tab.url) : tab.savedTitle, self.app.favicons.image(for: tab.url))
                }
        }
        page.onSwitchTab = { [weak self] id in
            guard let self else { return }
            if self.commandBar.isOpen { self.commandBar.close() }
            self.store.selectTab(id, window: self.windowID)
        }
        page.extrasData = { [weak self] in self?.homeExtrasData() ?? HomeExtrasData() }
        page.currentBackground = { [weak self] in
            guard let self, !self.homeIsPrivate else { return nil }
            return self.focusedSpace.homeBackground
        }
        page.onExtra = { [weak self] action in self?.homeExtra(action) }
        page.onOpenFile = { [weak self] in
            guard let self, let window = self.window else { return }
            if self.commandBar.isOpen { self.commandBar.close() }
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.beginSheetModal(for: window) { [weak self] response in
                guard let self, response == .OK, let url = panel.url else { return }
                if self.selectedTab?.isEmptyTab == true {
                    if self.selectedTabID == self.homeTabID { self.homeTabID = nil }
                    self.loadInSelectedTab(url.absoluteString)
                } else {
                    self.store.createTab(url: url.absoluteString, window: self.windowID, fresh: true)
                }
            }
        }
        return page
    }

    /// A locked space in front (Discussion #929): the card says so with its Unlock button, whatever New tab opens is set to.
    /// Its New Tab, if one is empty, stays for when the space opens again. False when the space isn't locked.
    private func syncLockedPage(panes: [UUID]) -> Bool {
        guard store.isLocked(space: focusedSpaceID), panes.isEmpty, let card = shell.paneCards.first else {
            lockedPage = nil
            return false
        }
        if homeShown {
            homeShown = false
            CraLog.note("home page gone: the space is locked")
        }
        if lockedPage == nil {
            lockedPage = LockedSpaceView(.page) { [weak self] in
                guard let self else { return }
                self.app.unlockSpace(self.focusedSpaceID)
            }
        }
        guard let page = lockedPage else { return false }
        // By the ground under it, as the home page: a pale theme on Dark keeps its pale card.
        page.show(space: focusedSpace.title,
                  light: HomePage.drawsLight(appearanceLight: card.emptyCardIsLight, colors: focusedSpace.theme.shown.colors))
        guard card.homeView !== page else { return true }
        card.homeDim = nil
        card.homeView = page
        if let window, window.isKeyWindow, !commandBar.isOpen { window.makeFirstResponder(page) }
        return true
    }

    /// After the panes are set: the home page goes in the card that has nothing to show, or comes out of it. A New Tab
    /// ⌘T made and the person left while it was still empty closes.
    func syncHomePage(panes: [UUID], inSplit: Bool) {
        if syncLockedPage(panes: panes) { return }
        // An empty tab on its own that this window didn't make this launch (one restored from before quitting) is a New
        // Tab all the same: it closes when left, and Escape closes it (review, 11 Dec 2026). Only with Home Page: with
        // Command Bar an empty tab stays as in Arc.
        // Not one the person named or gave an icon (HomePage.adoptsRestoredEmptyTab): an empty tab is never archived.
        if homeTabID == nil, let id = selectedTabID, let item = store.item(id),
           HomePage.adoptsRestoredEmptyTab(opens: store.settings.newTabOpens, inSplit: inSplit, lone: panes == [id], emptyTab: item.isEmptyTab,
                                           named: item.title?.isEmpty == false, customIcon: item.tab?.customIconKey != nil) { homeTabID = id }
        if let id = homeTabID {
            // Moved to another window, or made a pane of a split (Add Split View): no longer this window's New Tab to close.
            let elsewhere = app.mainWindows.contains { $0 !== self && $0.selectedTabID == id }
            if store.item(id)?.isEmptyTab != true || elsewhere || store.splitContaining(id) != nil {
                homeTabID = nil
            } else if HomePage.closesLeftTab(homeTab: id, selected: selectedTabID, stillEmpty: true) {
                homeTabID = nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.store.item(id)?.isEmptyTab == true, self.selectedTabID != id, self.store.splitContaining(id) == nil,
                          !self.app.mainWindows.contains(where: { $0 !== self && $0.selectedTabID == id }) else { return }
                    self.closeTab(id)
                }
            }
        }
        let lone = panes.count == 1 ? store.item(panes[0]) : nil
        let shows = HomePage.shows(opens: store.settings.newTabOpens, panes: panes.count, noTab: panes.isEmpty, emptyTab: lone?.isEmptyTab == true, inSplit: inSplit)
        let card = shows ? shell.paneCards.first : nil
        for c in shell.paneCards where c !== card && c.homeView != nil { c.homeView = nil; c.homeDim = nil }
        let wasShown = homeShown
        homeShown = card != nil
        if homeShown != wasShown {
            CraLog.note("home page \(homeShown ? "shown" : "gone"): panes=\(panes.count) tab=\(lone?.tab?.url.isEmpty == false ? "page" : lone == nil ? "none" : "empty")")
        }
        guard let card else {
            // The page went (a site loaded, another space): its search goes with it.
            if wasShown, homePage.searching, commandBar.isOpen { commandBar.close() }
            return
        }
        let page = homePage
        if card.homeView !== page { card.homeView = page }
        let colors = focusedSpace.theme.shown.colors
        // New Tab ▸ Home Page on a dark appearance: the card darkens the space's colour, so the page stays dark on a light
        // theme too and the light around the bar reads white (Victor, 10 Dec 2026).
        let dimmed = HomePage.dimsCard(newTabPage: store.settings.newTabOpens == .homePage, onTab: !panes.isEmpty,
                                       appearanceLight: card.emptyCardIsLight)
        card.homeDim = dimmed ? HomePage.dimmedAlpha(colors: colors) : nil
        page.palette = colors.map { NSColor(hex: $0) }
        page.setThemeLook(light: HomePage.drawsLight(appearanceLight: card.emptyCardIsLight, colors: colors, dimmed: dimmed),
                          ground: HomePage.ground(colors: colors, appearanceLight: card.emptyCardIsLight, dimmed: dimmed))
        page.showBackground(homeBackgroundSource())
        page.sites = homeSites(fresh: !wasShown)
        card.layoutSubtreeIfNeeded()
        // The version Cra just updated to: its What's New line stays until dismissed, past this launch.
        if let updated = SoftwareUpdater.shared.updatedTo, store.settings.homePage.whatsNewVersion != updated {
            store.settings.homePage.noteUpdate(to: updated)
        }
        // The extras gather again when what they show changed in another window, or the space did (its name in the
        // greeting); a page that just came in gathers them as it appears.
        let extrasKey = homeExtrasInputs()
        if wasShown, extrasKey != homeExtrasKey { page.extrasChanged() }
        homeExtrasKey = extrasKey
        if !wasShown {
            // An icon stored since the cards were made (a site visited meanwhile) shows.
            page.refreshIcons()
            homeExtrasState.shows += 1
            let key = "\(focusedSpaceID)|\(selectedTabID?.uuidString ?? "none")"
            page.appear(first: homeIntroSeen.insert(key).inserted)
        }
        // The page takes the keys when nothing else has them, so typing starts a search, and its search opens with the
        // caret in the box once the window is in use (startHomeSearch).
        if !wasShown {
            homeSearchWaits = true
            if !commandBar.isOpen, let window, window.isKeyWindow,
               window.firstResponder == nil || window.firstResponder === window {
                window.makeFirstResponder(page)
            }
            DispatchQueue.main.async { [weak self] in self?.startHomeSearch() }
        }
    }

    /// The page that just came in opens its search on the box, so the caret blinks where typing goes, as on ⌘N's New Tab
    /// (Victor, 15 Dec 2026: "the cursor is in the input field, but the blinking cursor is not there"). Only in the window
    /// in use, with nothing else holding its keys, and once per showing: Escape leaves the page at rest.
    func startHomeSearch() {
        guard homeSearchWaits else { return }
        guard homeShown else { homeSearchWaits = false; return }
        takeKeysFromFloatingSidebar()
        // Not in a window behind another app's: opening the search brings Cra forward. A background test instance has no key
        // window and never comes forward.
        guard !commandBar.isOpen, let window, window.isVisible, window.isKeyWindow || HitchMonitor.background,
              keysAreFree(in: window) else { return }
        homeSearchWaits = false
        openHomeSearchFromPage()
    }

    /// The sites added to the row (HomeSites.row); worked out again when they change.
    private func homeSites(fresh: Bool) -> [FrequentSites.Site] {
        let space = focusedSpace
        guard store.settings.homePage.sites, !homeIsPrivate else {
            homeSitesKey = ""
            return []
        }
        let row = homeRow
        let key = "\(space.id)|" + row.pinned.map { "\($0.host)=\($0.url)=\($0.title)" }.joined(separator: ",") + "|"
            + row.order.joined(separator: ",")
        if key == homeSitesKey, !fresh { return homePage.sites }
        homeSitesKey = key
        // Only the sites added (Victor, 11 Dec 2026): none from history, so nothing until one is added.
        return HomeSites.row(added: row.pinned, order: row.order)
    }

    /// The row the focused space's page shows and edits (#1920): its own once Sites for This Space Only is ticked there,
    /// otherwise the shared one in settings.json.
    var homeRow: HomeSpaceSites {
        get { HomeSpaceSites.row(own: focusedSpace.homeSites, shared: store.settings.homePage) }
        set {
            if focusedSpace.homeSites != nil {
                store.setHomeSites(newValue, forSpace: focusedSpaceID)
            } else {
                var choices = store.settings.homePage
                choices.pinnedSites = newValue.pinned
                choices.siteOrder = newValue.order
                store.settings.homePage = choices
            }
        }
    }

    /// New tab opens ▸ Web Page (#2008): a new tab, selected, loading the page set in Settings.
    func openWebPageTab() {
        let address = NewTabPage.address(typed: store.settings.newTabPageAddress)
        store.createTab(url: address, window: windowID)
        CraLog.note("new tab opens web page: \(address)")
        refresh()
    }

    /// ⌘T with Home Page chosen: a New Tab, selected, and the bar open on its box, all before ⌘T is done: a key or a ⌘V
    /// pressed right after it is already waiting, and goes to whatever has the keys then (Victor, 22 Dec 2026). refresh()
    /// has the card show the page and lay it out.
    func openHomeTab() {
        let tab = store.createTab(url: "", window: windowID, fresh: true)
        homeTabID = tab.id
        refresh()
        // Without the page on the card (a window put away) ⌘T would make another New Tab.
        guard homeShown, selectedTabID == tab.id else { return }
        // The page plays in as it comes on the card (syncHomePage), so not again for its search.
        openHomeSearchFromPage()
    }

    /// The bar closed. Escape with nothing typed on the New Tab closes the tab, so ⌘T then Escape leaves things as they
    /// were; otherwise the page takes the keys back.
    func homeBarClosed(escaped: Bool, typed: String) {
        let wasOnHome = commandBarOnHome
        commandBarOnHome = false
        guard wasOnHome else { return }
        if escaped, let id = homeTabID, selectedTabID == id, store.item(id)?.isEmptyTab == true,
           HomePage.escapeClosesTab(onHomeTab: true, typed: typed) {
            homeTabID = nil
            closeTab(id)
            return
        }
        // The keys back to the page, unless a click gave them to something else in the window (the sidebar's address
        // edited in place, a rename): the search closing must not take them from it (review, 11 Dec 2026).
        if homeShown, let window, window.isKeyWindow, keysAreFree(in: window) { window.makeFirstResponder(homePage) }
    }

    /// A click in the floating sidebar makes its panel key. The browser window takes the keys back, so typing reaches the
    /// home page's search, and the sidebar stays out. A field being edited in the sidebar keeps them.
    func takeKeysFromFloatingSidebar() {
        guard let window, let panel = floatingSidebar?.panelWindow, panel.isKeyWindow, !(panel.firstResponder is NSText) else { return }
        window.makeKey()
    }

    /// Nothing in `window` holds the keys but the window itself, the home page or what was its search's field.
    private func keysAreFree(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder, responder !== window else { return true }
        var view = responder as? NSView
        if let editor = responder as? NSTextView, editor.isFieldEditor { view = editor.delegate as? NSView }
        guard let view else { return true }
        return view.window !== window || (hasHomePage && (view === homePage || view.isDescendant(of: homePage)))
    }

    /// A tile: the site in the New Tab on screen, else in a new tab; ⌘ (or a middle click, or Open in New Tab) behind.
    func openHomeSite(_ site: FrequentSites.Site, modifiers: NSEvent.ModifierFlags) {
        if commandBar.isOpen { commandBar.close() }
        if modifiers.contains(.command) {
            store.createTab(url: site.url, select: false, window: windowID, fresh: true)
            return
        }
        if selectedTab?.isEmptyTab == true {
            if selectedTabID == homeTabID { homeTabID = nil }
            loadInSelectedTab(site.url)
            return
        }
        store.createTab(url: site.url, window: windowID, fresh: true)
    }

    /// cra://debug?homePage=<label> (scenario home-page): whether the window shows the page, on what, the bar and
    /// where it sits against the box, and the tiles.
    var debugHomePage: String {
        guard homeShown else { return "shown=0 bar=\(commandBar.isOpen ? 1 : 0)" }
        let on = selectedTabID == nil ? "none" : selectedTabID == homeTabID ? "newtab" : "emptytab"
        let page = homePage
        // The bar's field has the keys in the page (its editor is first responder), and no panel is up.
        var inPage = "-"
        if commandBar.isOpen, let s = page.search {
            inPage = s.field.currentEditor() != nil && openCommandPanel?.isVisible != true ? "1" : "0"
        }
        let summary = page.debugSummary
        let tiles = summary["tiles"] as? [[String: Any]] ?? []
        let box = summary["box"] as? [Double] ?? [0, 0, 0, 0]
        return "shown=1 on=\(on) light=\(page.light ? 1 : 0) "
            + "box=\(Int(box[2]))x\(Int(box[3])) bar=\(commandBar.isOpen ? 1 : 0) "
            + "onBox=\(commandBarOnHome ? 1 : 0) inPage=\(inPage) rows=\(page.search?.rows ?? 0) keys=\(window?.firstResponder === page ? 1 : 0) "
            + "tiles=\(tiles.compactMap { $0["host"] as? String }.joined(separator: ","))"
    }

    /// cra://debug?homeSiteHover=<label> (#2110): each site of the page, "host@x,y=0|1", its middle from the window's top-left
    /// corner and whether it shows its hover look; "-" without the page.
    var debugHomeSiteHover: String {
        guard homeShown, let w = window, let h = w.contentView?.bounds.height else { return "-" }
        let sites = homePage.view.siteControls.filter { !$0.isHidden }
        return sites.isEmpty ? "none" : sites.map { c in
            let f = c.convert(c.bounds, to: nil)
            return "\(c.site.host)@\(Int(f.midX)),\(Int(h - f.midY))=\(c.hovered ? 1 : 0)"
        }.joined(separator: " ")
    }

    /// cra://debug?homePageCaret=<label> (scenario home-page-caret): the colour the page search's caret draws in, "system"
    /// for macOS's own, else its RGB in the field's appearance; "-" without a search holding the keys.
    var debugHomeCaret: String {
        guard homeShown, let editor = homePage.search?.field.currentEditor() as? NSTextView else { return "caret=-" }
        guard let color = editor.insertionPointColor else { return "caret=none" }
        if color == .textInsertionPointColor { return "caret=system" }
        var rgb = "?"
        editor.effectiveAppearance.performAsCurrentDrawingAppearance {
            if let c = color.usingColorSpace(.sRGB) {
                rgb = [c.redComponent, c.greenComponent, c.blueComponent].map { String(Int(($0 * 255).rounded())) }.joined(separator: ",")
            }
        }
        return "caret=\(rgb)"
    }

    /// cra://debug?homePageGround=<label> (scenario home-page-light-ground): the dark veil the card takes with New Tab ▸
    /// Home Page on a dark appearance ("-" for Arc's empty card), whether the page draws light, the card's colour and the
    /// space's colour as the mark and the light take it (HomeMark.vivid).
    var debugHomeGround: String {
        guard homeShown, let card = shell.paneCards.first(where: { $0.homeView != nil }) else { return "shown=0" }
        let fill = card.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
        let rgba = fill.map { String(format: "%d,%d,%d,%.2f", Int(($0.redComponent * 255).rounded()), Int(($0.greenComponent * 255).rounded()),
                                            Int(($0.blueComponent * 255).rounded()), $0.alphaComponent) } ?? "-"
        let accent = homePage.view.accent.usingColorSpace(.sRGB).map {
            String(format: "#%02X%02X%02X", Int(($0.redComponent * 255).rounded()), Int(($0.greenComponent * 255).rounded()), Int(($0.blueComponent * 255).rounded()))
        } ?? "-"
        return "dim=\(card.homeDim.map { String(format: "%.2f", $0) } ?? "-") light=\(homePage.light ? 1 : 0) card=\(rgba) accent=\(accent)"
    }

    /// cra://debug?homePageCards=<label> (scenario home-page): the cards laid out, how many can't be seen, and how far
    /// the row's middle is from the bar's.
    var debugHomeCards: String {
        guard homeShown else { return "shown=0" }
        let s = homePage.debugSummary
        return "cards=\(s["cardsShown"] as? Int ?? -1) faded=\(s["cardsFaded"] as? Int ?? -1) offset=\(s["cardsOffset"] as? Int ?? -1)"
    }

    /// cra://debug?homePageDefault=<label> (scenario home-page): the Default Browser bar at the page's foot (none, ask,
    /// trialEnded) and whether Cra opens the Mac's links.
    var debugHomeDefault: String {
        guard homeShown else { return "shown=0" }
        let s = homePage.debugSummary
        return "bar=\(s["defaultBar"] as? String ?? "-") isDefault=\(SystemIntegration.shared.isDefaultBrowser ? 1 : 0)"
    }
}

/// The home page's extras between showings (MainWindowController.homeExtrasState).
@MainActor
final class HomeExtrasState {
    /// How often the page has gathered its extras: the tip turns over with it.
    var shows = 0
    /// cra://debug?homePagePreview=whatsNew,ask|trialEnded,iPhone: extras shown made up, to see their look while
    /// nothing real asks for them. Empty: none.
    var preview: Set<String> = []
    /// What the preview was last set to: picking a What's New design brings its preview back after its × or a click.
    var previewed: Set<String> = []
}

// MARK: The home page's extras (CraCore HomeExtra)

extension MainWindowController {
    /// What every extra shows now, as AppSettings.homePage switches them.
    func homeExtrasData() -> HomeExtrasData {
        var d = HomeExtrasData()
        let choices = store.settings.homePage
        let preview = homeExtrasState.preview
        let now = app.composition.clock.now
        d.choices = choices
        // The page's menu counts the row it shows: the space's own or the shared one (#1920).
        let row = homeRow
        d.choices.pinnedSites = row.pinned
        d.choices.siteOrder = row.order
        d.ownSites = focusedSpace.homeSites != nil
        d.greeting = HomeGreeting.text(hour: Calendar.current.component(.hour, from: now))
        let space = focusedSpace
        d.spaceTitle = [space.emoji, space.title].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
        // What's new: after an update, until dismissed.
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let shownVersion = preview.contains("whatsNew") ? version : HomeWhatsNew.version(updatedTo: SoftwareUpdater.shared.updatedTo, choices: choices)
        if let updated = shownVersion, !updated.isEmpty {
            d.whatsNew = .init(caption: L10n.tr("Updated"), symbol: "sparkles", title: L10n.tr("Cra \(updated)"), detail: L10n.tr("See what's new"),
                               sample: SoftwareUpdater.shared.updatedTo == nil)
            d.whatsNewVersion = updated
        }
        // Default browser: the bar at the foot (Dia's), while another browser opens the Mac's links or a week's try runs.
        if preview.contains("trialEnded") {
            d.defaultBar = .trialEnded(previous: "Safari")
        } else if preview.contains("ask") {
            d.defaultBar = .ask
        } else if homeIsPrivate {
            // An incognito or Blank Window asks nothing of the kind.
            d.defaultBar = .none
        } else {
            let system = SystemIntegration.shared
            let previous = choices.defaultBrowserTrial?.previousApp.map {
                FileManager.default.displayName(atPath: $0).replacingOccurrences(of: ".app", with: "")
            } ?? system.defaultBrowserName
            d.defaultBar = HomeDefaultBrowser.bar(isDefault: system.isDefaultBrowser, snoozedUntil: choices.defaultBrowserSnoozedUntil,
                                                  trial: choices.defaultBrowserTrial, previousName: previous, now: now)
        }
        // No Show Removed Sites: with only added sites on the row, a removed one has nothing to come back from.
        d.removedSites = 0
        d.isPrivate = homeIsPrivate
        // The first showing (shows is 1 by then) gets the list's first tip.
        d.tip = HomeTips.tip(max(0, homeExtrasState.shows - 1)) { KeyBindingRegistry.shared.action($0)?.primary?.caps }
        return d
    }

    /// An incognito or Blank Window (or an incognito space): no sites, no theme to edit, no Default Browser bar.
    var homeIsPrivate: Bool { isStandalone || store.isIncognito(space: focusedSpaceID) }

    /// What the extras show depends on: the space, the choices, whether Cra is the default browser, the hour.
    func homeExtrasInputs() -> String {
        let hour = Calendar.current.component(.hour, from: app.composition.clock.now)
        return "\(focusedSpaceID)|\(store.settings.homePage)|\(SystemIntegration.shared.isDefaultBrowser)|\(hour)|\(homeIsPrivate)"
    }

    func homeExtra(_ action: HomeExtraAction) {
        if case .editTheme(let button) = action {
            guard !homeIsPrivate else { return }
            showSpaceStyleEditor(space: focusedSpace, above: button, opener: button, click: StyleEditorPanel.clickPoint())
            return
        }
        switch action {
        case .open(let url):
            openHomeSite(FrequentSites.Site(host: URL(string: url)?.host ?? url, url: url, title: url), modifiers: [])
        case .whatsNew:
            SoftwareUpdater.shared.openReleaseNotes()
        case .dismissWhatsNew(let version):
            homeExtrasState.preview.remove("whatsNew")
            store.settings.homePage.whatsNewDismissed = version
            homePage.extrasChanged()
        case .setDefault:
            if commandBar.isOpen { commandBar.close() }
            homeExtrasState.preview.subtract(["ask", "trialEnded"])
            Task { @MainActor [weak self] in
                // Cra chosen outright: a week's try left from before ends with it.
                if await SystemIntegration.shared.makeDefaultBrowser() { self?.store.settings.homePage.choseCraAsDefault() }
                if self?.homeShown == true { self?.homePage.extrasChanged() }
            }
        case .tryDefault:
            if commandBar.isOpen { commandBar.close() }
            homeExtrasState.preview.subtract(["ask", "trialEnded"])
            let previous = SystemIntegration.shared.defaultBrowserURL?.path
            Task { @MainActor [weak self] in
                // The week starts only once macOS has made Cra the default; declining leaves things as they were.
                guard await SystemIntegration.shared.makeDefaultBrowser(), let self else { return }
                self.store.settings.homePage.defaultBrowserTrial = DefaultBrowserTrial(started: self.app.composition.clock.now,
                                                                                       previousApp: previous)
                if self.homeShown { self.homePage.extrasChanged() }
            }
        case .dismissDefault:
            // Away for a week, then it asks again: it can't be switched off.
            homeExtrasState.preview.subtract(["ask", "trialEnded"])
            store.settings.homePage.defaultBrowserSnoozedUntil = HomeDefaultBrowser.snooze(from: app.composition.clock.now)
            store.settings.homePage.defaultBrowserTrial = nil
            homePage.extrasChanged()
        case .keepDefault:
            homeExtrasState.preview.subtract(["ask", "trialEnded"])
            store.settings.homePage.defaultBrowserTrial = nil
            homePage.extrasChanged()
        case .switchBack:
            homeExtrasState.preview.subtract(["ask", "trialEnded"])
            let previous = store.settings.homePage.defaultBrowserTrial?.previousApp.map { URL(fileURLWithPath: $0) }
            store.settings.homePage.defaultBrowserTrial = nil
            store.settings.homePage.defaultBrowserSnoozedUntil = HomeDefaultBrowser.snooze(from: app.composition.clock.now)
            homePage.extrasChanged()
            if let previous {
                Task { @MainActor [weak self] in
                    await SystemIntegration.shared.makeDefaultBrowser(previous)
                    if self?.homeShown == true { self?.homePage.extrasChanged() }
                }
            }
        case .pin(let site):
            homeRow.pinned = homeRow.pinned.filter { $0.host != site.host } + [site]
            refreshHomeSites()
        case .unpin(let site):
            homeRow.pinned = homeRow.pinned.filter { $0.host != site.host }
            refreshHomeSites()
        case .reorder(let hosts):
            homeRow.order = hosts
            refreshHomeSites()
        case .toggle(let extra):
            let on = !store.settings.homePage.shows(extra)
            store.settings.homePage.set(extra, on)
            refreshHomeSites()
            homePage.extrasChanged()
        case .addWebsite(let url, let name):
            guard let site = HomePage.site(typed: url, name: name), homeRow.canAdd(site) else { NSSound.beep(); return }
            homeRow.add(site)
            // The row turns on to show it (HomePageChoices.add).
            store.settings.homePage.sites = true
            store.settings.homeHiddenSites.removeAll { $0 == site.host }
            refreshHomeSites()
            homePage.extrasChanged()
        case .editSite(let old, let url, let name):
            guard let site = HomePage.site(typed: url, name: name) else { NSSound.beep(); return }
            let e = HomeSites.edit(old, to: site, row: homePage.sites.map(\.host), pinned: homeRow.pinned,
                                   hidden: store.settings.homeHiddenSites)
            homeRow = HomeSpaceSites(pinned: e.pinned, order: e.order)
            store.settings.homeHiddenSites = e.hidden
            refreshHomeSites()
            homePage.extrasChanged()
        case .removeSite(let site):
            let r = HomeSites.remove(site, pinned: homeRow.pinned, hidden: store.settings.homeHiddenSites)
            homeRow.pinned = r.pinned
            store.settings.homeHiddenSites = r.hidden
            refreshHomeSites()
            homePage.extrasChanged()
        case .moveSite(let host, let step):
            guard let order = HomeSites.move(host, by: step, in: homePage.sites.map(\.host)) else { return }
            homeRow.order = order
            refreshHomeSites()
        case .ownSites:
            guard !homeIsPrivate else { return }
            store.setHomeSites(HomeSpaceSites.toggled(focusedSpace.homeSites, shared: store.settings.homePage), forSpace: focusedSpaceID)
            refreshHomeSites()
            homePage.extrasChanged()
        case .showRemovedSites:
            store.settings.homeHiddenSites = []
            refreshHomeSites()
            homePage.extrasChanged()
        case .editTheme:
            break
        case .background(let kind):
            guard !homeIsPrivate else { return }
            store.setHomeBackground(HomeBackground.choosing(kind, over: focusedSpace.homeBackground), forSpace: focusedSpaceID)
            refreshHomeBackground()
        case .chooseBackgroundPicture:
            chooseHomeBackgroundPicture()
        }
    }

    // MARK: The page's background (#1684)

    /// What the focused space's page draws behind it: nothing in an incognito or Blank Window.
    func homeBackgroundSource() -> HomeBackgroundView.Source? {
        guard !homeIsPrivate, let kind = focusedSpace.homeBackground?.shown else { return nil }
        let palette = focusedSpace.theme.shown.colors.map { NSColor(hex: $0) }
        switch kind {
        case .picture:
            return .init(kind: kind, file: HomeBackgroundFiles.url(focusedSpace.homeBackground?.file), palette: [])
        case .wallpaper:
            let screen = window?.screen ?? NSScreen.main
            return .init(kind: kind, file: HomeBackgroundFiles.wallpaperImage(screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }), palette: [])
        case .spaceColors:
            return .init(kind: kind, file: nil, palette: palette)
        default:
            return .init(kind: kind, file: nil, palette: [])
        }
    }

    func refreshHomeBackground() {
        if homeShown { homePage.showBackground(homeBackgroundSource()) }
    }

    /// Background ▸ Choose a Picture…: an image file picked in a sheet, copied into the data folder for the space.
    func chooseHomeBackgroundPicture() {
        guard !homeIsPrivate, let window else { return }
        if commandBar.isOpen { commandBar.close() }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = L10n.tr("Choose a picture for this space's home page.")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.useHomeBackgroundPicture(url)
        }
    }

    /// `url` copied in and shown behind the space's page; the copy it replaced deleted once no space keeps it. False for a
    /// file that isn't a picture.
    @discardableResult
    func useHomeBackgroundPicture(_ url: URL) -> Bool {
        let id = focusedSpaceID
        guard let name = HomeBackgroundFiles.copy(url) else { NSSound.beep(); return false }
        let chosen = HomeBackground.choosingPicture(name, over: store.spaces[id]?.homeBackground)
        store.setHomeBackground(chosen.background, forSpace: id)
        if chosen.replaced != nil { HomeBackgroundFiles.removeUnused(spaces: Array(store.spaces.values)) }
        refreshHomeBackground()
        return true
    }

    /// cra://debug?homePageBackground=<label> (scenario home-page-background): the space's background as saved, what the
    /// page draws, the veil over it, whether the page draws light, and the pictures in the data folder.
    var debugHomeBackground: String {
        let saved = focusedSpace.homeBackground
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: HomeBackgroundFiles.folder.path)) ?? []).filter { HomeBackground.isStoredName($0) }
        let mine = saved?.file.map { files.contains($0) ? "kept" : "gone" } ?? "-"
        guard homeShown else { return "shown=0 kind=\(saved?.kind ?? "-") file=\(mine) files=\(files.count)" }
        let bg = homePage.background
        let veil = bg.look.map { String(format: "%@,%.2f", $0.veilWhite ? "white" : "black", $0.veilAlpha) } ?? "-"
        return "shown=1 kind=\(saved?.kind ?? "-") ticked=\(saved?.ticked.rawValue ?? "none") drawn=\(bg.debugDrawn) veil=\(veil) "
            + "light=\(homePage.light ? 1 : 0) file=\(mine) files=\(files.count)"
    }

    private func refreshHomeSites() {
        homeSitesKey = ""
        if homeShown { homePage.sites = homeSites(fresh: true) }
    }
}
