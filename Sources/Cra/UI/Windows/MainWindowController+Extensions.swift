import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Extensions, the site controls and the toolbar's other buttons, and Boosts.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Extensions

    /// Arc's translate popover (#310) under the button that was pressed (screen rect): the
    /// toolbar's, or the sidebar URL field's "Translation Available". The languages for its menu
    /// come with the first one opened on the page.
    func showTranslate(_ id: UUID, from anchor: NSRect?) {
        guard let window, let content = window.contentView, let rt = browsers.runtime(for: id), let state = rt.translation,
              let anchor = anchor ?? (shell.sidebarHost as? SidebarView)?.translatePopoverAnchorOnScreen else { return }
        let rect = content.convert(window.convertFromScreen(anchor), from: nil)
        var actions = TranslateActions()
        actions.translate = { [weak self] target in self?.browsers.translatePage(id, to: target) }
        actions.showOriginal = { [weak self] in self?.browsers.revertTranslation(id) }
        actions.neverTranslateSite = { [weak self] in self?.browsers.neverTranslateSite(id) }
        actions.languageSettings = { [weak self] in self?.app.perform("languageSettings") }
        let show = { [weak self] in
            guard let self, let state = self.browsers.runtime(for: id)?.translation else { return }
            self.translatePopover.toggle(relativeTo: rect, of: content, state: state, actions: actions)
        }
        if state.languages.isEmpty { browsers.refreshTranslation(id, then: show) } else { show() }
    }

    /// Notify Me's popover (Max ▸ Notify Me) for a tab's page, the one in front by default: what to look for and how
    /// often, or, on a page already watched, the same to change and Stop Watching. A tab that isn't in front comes to
    /// the front first, as Cast… does, so the popover hangs under the page it is about.
    func showNotifyMe(for id: UUID? = nil) {
        guard let tabID = id ?? selectedTabID, let tab = store.item(tabID)?.tab,
              PageWatchCommand.offered(url: tab.url, incognito: store.isIncognito(item: tabID)) else { return }
        if selectedTabID != tabID {
            store.selectTab(tabID, window: windowID)
            refresh()
        }
        DispatchQueue.main.async { [weak self] in self?.presentNotifyMe(tabID) }
    }

    private func presentNotifyMe(_ tabID: UUID) {
        guard let window, let content = window.contentView, let item = store.item(tabID), let tab = item.tab,
              let y = urlBarBottomOnScreen() else { return }
        let service = PageWatchService.shared
        let profileID = store.profileID(item: tabID)
        let incognito = store.isIncognito(item: tabID)
        let existing = service.watch(url: tab.url, profileID: profileID)
        // Under the site controls' button, where the Site Control Center hangs.
        let button = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.siteControlsButtonFrameOnScreen()
            ?? (shell.sidebarHost as? SidebarView)?.siteControlsButtonFrameOnScreen
        let midX = button.map(\.midX) ?? ((toolbarBottomOnScreen()?.cardMaxX ?? window.frame.maxX) - 40)
        let rect = content.convert(window.convertFromScreen(NSRect(x: midX - 16, y: y + 4, width: 32, height: 28)), from: nil)
        func told(_ interval: PageWatchInterval) { showToast(L10n.tr("Cra will check this page ") + interval.title.lowercased()) }
        var model = NotifyMeModel(host: URL(string: tab.url)?.host(percentEncoded: false) ?? "", pageTitle: item.displayTitle,
                                  watch: existing, notificationsOff: PageWatchNotifier.shared.permission == .denied)
        model.confirm = { lookFor, interval in
            if let existing {
                service.edit(id: existing.id, lookFor: lookFor, interval: interval)
                told(interval)
                return nil
            }
            switch service.add(url: tab.url, title: item.displayTitle, profileID: profileID, lookFor: lookFor, interval: interval,
                               incognito: incognito) {
            case .failure(let refusal): return refusal
            case .success: told(interval); return nil
            }
        }
        model.stopWatching = { [weak self] in
            guard let existing else { return }
            service.remove(id: existing.id)
            self?.showToast(L10n.tr("Cra stopped watching this page"))
        }
        notifyMePopover.show(relativeTo: rect, of: content, model: model)
    }

    /// The blocked pop-ups menu (#357) under the button that was pressed (screen rect): the
    /// toolbar's, or the sidebar URL field's "Pop-ups Blocked".
    func showBlockedPopups(_ id: UUID, from anchor: NSRect?) {
        guard let window, let content = window.contentView,
              let anchor = anchor ?? (shell.sidebarHost as? SidebarView)?.blockedPopupsFrameOnScreen else { return }
        let rect = content.convert(window.convertFromScreen(anchor), from: nil)
        blockedPopupsMenu(id).popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.minY - 4), in: content)
    }

    /// Chrome's blocked pop-ups bubble as a menu: the pop-ups (each opens as a tab below the page),
    /// Open All, and the site's Always Allow switch.
    func blockedPopupsMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let popups = browsers.blockedPopups(id)
        let heading = NSMenuItem(title: BlockedPopups.heading(count: popups.count), action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        for p in popups {
            let item = BlockMenuItem(title: BlockedPopups.menuTitle(url: p.url)) { [weak self] in self?.browsers.openBlockedPopups(id, popup: p.id) }
            item.toolTip = p.url
            menu.addItem(item)
        }
        if popups.count > 1 {
            menu.addItem(.separator())
            menu.addItem(BlockMenuItem(title: BlockedPopups.openAllTitle(count: popups.count)) { [weak self] in self?.browsers.openBlockedPopups(id) })
        }
        let pageURL = browsers.runtime(for: id)?.browser.currentURL ?? ""
        if let title = BlockedPopups.allowTitle(pageURL: pageURL) {
            menu.addItem(.separator())
            let allowed = browsers.popupsAllowed(id)
            let allow = BlockMenuItem(title: title) { [weak self] in self?.browsers.setPopupsAllowed(id, !allowed) }
            allow.state = allowed ? .on : .off
            menu.addItem(allow)
        }
        return menu
    }

    /// Screen y of the focused card's toolbar bottom (its top edge when the toolbar is hidden),
    /// and the card's right edge.
    func toolbarBottomOnScreen() -> (y: CGFloat, cardMaxX: CGFloat)? {
        guard let window else { return nil }
        // Whatever asks is about to hang something under the bar: a floating one comes out for it.
        shell.bringFloatingToolbarOut()
        let card = shell.focusedCard.map { shell.contentContainer.convert($0.frame, to: nil) }
            ?? shell.convert(shell.contentContainer.frame, to: nil)
        let onScreen = window.convertToScreen(card)
        let bar = shell.focusedCard?.toolbarHeight ?? CraMetrics.toolbarHeight
        return (onScreen.maxY - (shell.panesShowBars ? bar : 0), onScreen.maxX)
    }

    /// Where a popup from a URL-bar button hangs: under the toolbar, or, with the toolbar
    /// hidden, under the sidebar's URL pill (also while the sidebar floats in its panel).
    private func urlBarBottomOnScreen() -> CGFloat? {
        guard !store.settings.showToolbar else { return toolbarBottomOnScreen()?.y }
        let host = shell.sidebarHost
        guard let w = host.window else { return nil }
        let rect = w.convertToScreen(host.convert(host.bounds, to: nil))
        // SidebarTopBar: title area, 2 pt, then the 36 pt pill.
        return rect.maxY - CraMetrics.titleAreaHeight - 2 - 36
    }

    /// Whether a button (screen rect) sits in a bar above a page rather than in the sidebar.
    func isInPaneBar(_ button: NSRect) -> Bool {
        guard shell.panesShowBars, let window else { return false }
        let mid = NSPoint(x: button.midX, y: button.midY)
        return shell.paneCards.contains { card in
            window.convertToScreen(card.toolbarHost.convert(card.toolbarHost.bounds, to: nil)).contains(mid)
        }
    }

    /// Under the extension's pinned toolbar button when the toolbar shows one, else under the
    /// toolbar at the card's right end.
    func extensionPopupAnchor(_ id: String) -> NSPoint? {
        guard let bar = toolbarBottomOnScreen() else { return nil }
        if shell.panesShowBars, let button = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.extensionButtonFrameOnScreen(id) {
            return NSPoint(x: button.maxX, y: bar.y)
        }
        return NSPoint(x: bar.cardMaxX - 8, y: bar.y)
    }

    /// Runs an extension's toolbar action on the focused page, like Arc's toolbar buttons and
    /// Dia's Extensions menu. The popup hangs under the toolbar, its right edge at `buttonRightX`
    /// (screen x of the clicked button; nil = the extension's toolbar button or the card's right end),
    /// its top at `buttonBottomY` (nil = under the URL bar).
    /// `shownBefore`: the extension whose popup was open as the command bar came up and took its focus (#1654).
    /// `withoutButton`: its keyboard shortcut or its command bar row ran it, so its popup opens at the window's top left,
    /// as Arc's does (ExtensionPopupCorner, #1703).
    func runExtensionAction(_ id: String, buttonRightX: CGFloat? = nil, buttonBottomY: CGFloat? = nil,
                            triggerFrame: NSRect? = nil, shownBefore: String? = nil, withoutButton: Bool = false) {
        if let window, ExtensionPageWindow.closeIfShowing(id: id, owner: window) { return }
        // Its popup is open: running it again closes it, as Chrome's button does, however it was opened (#1654). A shared
        // extension's popup run in another profile gives way to this profile's instead (#1430).
        let profile = profileDirectoryName + (pageIsIncognito ? " incognito" : "")
        let shown = ExtensionPopupWindow.shownExtensionID
        if ExtensionPopupToggle.closes(requested: id, shown: shown ?? shownBefore, requestedProfile: profile,
                                       shownProfile: shown != nil ? ExtensionPopupWindow.shownProfile : nil) {
            CraLog.note("extension \(id.prefix(8)): its popup was open, closes it")
            ExtensionPopupWindow.closeShown()
            return
        }
        (NSApp.delegate as? AppDelegate)?.noteExtensionUse(profile: profileDirectoryName)
        let bar = toolbarBottomOnScreen()
        let browser = currentBrowser
        let actualTrigger = triggerFrame ?? (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.extensionButtonFrameOnScreen(id)
        let anchor = bar.map { bar in
            // Under the URL bar, or under a grid pin lower down.
            buttonRightX.map { x in NSPoint(x: x, y: buttonBottomY ?? urlBarBottomOnScreen() ?? bar.y) } ?? extensionPopupAnchor(id) ?? NSPoint(x: bar.cardMaxX - 8, y: bar.y)
        }
        let available = profileExtensions
        let onWebKitPage = browser.map { PageEngines.protectedMediaService(of: $0) != nil } ?? false
        switch ExtensionLaunch.decide(id, available: available, hasPage: bar != nil && browser != nil, onWebKitPage: onWebKitPage,
                                      noTab: selectedTabID == nil && !pageIsIncognito) {
        case .nothing: return
        case .runAction:
            guard let browser, let anchor else { return }
            let inDefaultProfile = profileDirectoryName == "Default"
            let corner = window.flatMap { window in
                ExtensionPopupCorner.hangsFromWindowCorner(pressedButton: !withoutButton, popover: ExtensionPopupWindow.style() == .popover)
                    ? ExtensionPopupCorner.anchor(inWindow: window.frame) : nil
            }
            Task {
                if await !ExtensionActions.shared.run(id, on: browser, anchor: corner ?? anchor, edge: corner != nil ? .topLeft : .topRight,
                                                      inDefaultProfile: inDefaultProfile, profile: profile),
                   let e = available.first(where: { $0.id == id }) {
                    self.perform(ExtensionLaunch.fallback(e), anchor: anchor, triggerFrame: actualTrigger)
                }
            }
        case let fallback: perform(fallback, anchor: anchor, triggerFrame: actualTrigger)
        }
    }

    /// The command bar's "Extension: <name>" rows (ExtensionCommand, #1580): every extension installed in the focused page's
    /// profile, with whether it is turned on there; each one's toolbar icon is kept for its row.
    var extensionCommandItems: [ExtensionCommand.Item] {
        let profile = profileDirectoryName, incognito = pageIsIncognito
        return ExtensionStore.shared.entries.filter { $0.isInstalled(inProfile: profile) }.map { e in
            let key = ExtensionCommand.iconKey(e.extensionID)
            if let icon = e.icon, app.favicons.storedImage(key) == nil { app.favicons.store(icon, forKey: key, persist: false) }
            return ExtensionCommand.Item(extensionID: e.extensionID, name: e.name, enabled: e.isEnabled(inProfile: profile, incognito: incognito))
        }
    }

    /// The extensions installed in the focused page's profile, turned on or not.
    private var profileExtensions: [ExtensionLaunch.Extension] {
        let profile = profileDirectoryName, incognito = pageIsIncognito
        return ExtensionStore.shared.entries.filter { $0.isInstalled(inProfile: profile) }.map {
            ExtensionLaunch.Extension(id: $0.extensionID, popupPath: $0.popupPath, optionsPath: $0.optionsPath,
                                      enabled: $0.isEnabled(inProfile: profile, incognito: incognito))
        }
    }

    /// The Chromium profile folder the focused page loads in.
    var profileDirectoryName: String { selectedTabID.map(store.profileDirectoryName(item:)) ?? store.profileDirectoryName(space: focusedSpaceID) }

    /// Whether the focused page is incognito: then only the extensions its profile allows in
    /// incognito are listed and run (#620).
    var pageIsIncognito: Bool { selectedTabID.map(store.isIncognito(item:)) ?? store.isIncognito(space: focusedSpaceID) }

    /// The extensions turned on in the focused page's profile (in incognito, those allowed there).
    var extensionEntries: [ExtensionStore.Entry] {
        ExtensionStore.shared.entries(inProfile: profileDirectoryName, incognito: pageIsIncognito)
    }

    /// The pinned-extension button under the pointer (screen rect), in the toolbar or the
    /// sidebar's grid (also in the floating sidebar's panel), so a popup hangs from the same
    /// place wherever the button was clicked (GitHub #8).
    static func extensionButtonUnderPointer() -> NSRect? {
        scenarioPressedButton ?? buttonFrameUnderPointer { $0 is ToolbarGlyphButton }
    }

    /// For scenarios: the button a scenario's press stands for, while its action runs. The pointer isn't on it then (#1975).
    static var scenarioPressedButton: NSRect?

    /// The button under the pointer (screen rect): the one just clicked.
    private static func buttonFrameUnderPointer(_ isButton: (NSView) -> Bool) -> NSRect? {
        let mouse = NSEvent.mouseLocation
        let number = NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0)
        guard let w = NSApp.window(withWindowNumber: number), let content = w.contentView else { return nil }
        let p = w.convertPoint(fromScreen: mouse)
        var v = content.hitTest(content.superview?.convert(p, from: nil) ?? p)
        while let view = v, !isButton(view) { v = view.superview }
        return v.map { w.convertToScreen($0.convert($0.bounds, to: nil)) }
    }

    /// No page for Chrome's popup to attach to (no tab open, no DevTools pipe, a page it
    /// cannot reach): ExtensionLaunch picks the popup page in a popup-sized window under the
    /// button, else the options page, else Chrome's details page for the extension.
    private func perform(_ launch: ExtensionLaunch, anchor: NSPoint?, triggerFrame: NSRect?) {
        switch launch {
        case .nothing, .runAction: break
        case .popupWindow(let url):
            guard let window else { return }
            CraLog.note("extension popup page in its own window")
            let fallback = NSPoint(x: window.frame.maxX - 16, y: window.frame.maxY - CraMetrics.toolbarHeight)
            // The extension's own origin and the profile it was opened from.
            ExtensionPageWindow.open(url: url, anchor: anchor ?? fallback, app: app, owner: window,
                                     profilePath: ExtensionStore.profilePath(profileDirectoryName),
                                     triggerFrame: triggerFrame,
                                     showOnFirstFrame: selectedTabID == nil)
        case .openTab(let url):
            // An extension's own page is selected where it is already open, not opened twice.
            app.openExtensionPage(url, window: windowID, singleton: url.hasPrefix("chrome-extension://"))
        }
    }

    func debugSiteControls() { showToolbarExtensionsMenu() }

    /// cra://debug?commandBarIcon (#755): the open bar's n-th row's favicon.
    func debugCommandBarIcon(_ i: Int) -> String { commandHost?.debugRowIcon(i) ?? "none" }
    func debugCommandBarPill(_ i: Int) -> String { commandHost?.debugRowPill(i) ?? "none" }
    /// cra://debug?commandBarType (#1759): the open bar's field and n-th row as drawn.
    func debugCommandBarType(_ i: Int) -> String { commandHost?.debugType(i) ?? "none" }
    /// cra://debug?commandBarPlace (#2006): the open bar's panel in its window, from the window's top and middle.
    var debugCommandBarPlace: String {
        guard let window, commandPanel.isVisible else { return "closed" }
        let p = commandPanel.frame, w = window.frame
        func f(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }
        return "top \(f(w.maxY - p.maxY)) below the window's top, \(f(p.maxY - w.midY)) above its middle, height \(f(p.height))"
    }
    /// cra://debug?commandBarShown (#805): which of the open bar's rows are in view.
    var debugCommandBarShown: String { commandHost?.debugShown ?? "none" }
    /// cra://debug?commandBarMove=<n>&commandBarShown (#1236): the same, laid out on the turn of the step.
    var debugCommandBarShownNow: String { commandHost?.debugShownNow ?? "none" }
    /// cra://debug?commandBarScroll (#1333): a scroll over the open bar's list, then its rows as drawn.
    func debugCommandBarScroll(_ deltaY: Int32, precise: Bool) -> String {
        commandPanel.isVisible ? commandHost?.debugScroll(deltaY: deltaY, precise: precise) ?? "none" : "none"
    }
    /// cra://debug?commandBarDelete (#779): the open bar's n-th row's ✕, in screen points; nil when it shows none.
    func debugCommandBarDeletePoint(_ i: Int) -> NSPoint? { commandPanel.isVisible ? commandHost?.debugDeletePoint(i) : nil }
    func debugCommandBarDeleteLook(_ i: Int, hover: Bool) -> String? { commandPanel.isVisible ? commandHost?.debugDeleteLook(i, hover: hover) : nil }
    /// cra://debug?commandBarShadow (#1049): the open bar's shadow panel, or nil while it casts none.
    /// cra://debug?commandBarOpen=sidebar|centred (#1442): the bar opened as a click on the sidebar's address or ⌘L opens
    /// it, then its outline as the first frame draws it (CommandBarView.outlineReadout).
    func debugCommandBarOpen(fromSidebarAddress: Bool) -> String {
        openCommandBar(.editURL, fromSidebarAddress: fromSidebarAddress)
        return commandBar.isOpen ? commandHost.outlineReadout : "closed"
    }
    var debugCommandBarShadow: String? { commandPanel.isVisible ? commandHost?.shadowReadout : nil }
    /// cra://debug?commandBarBounce (#1302): what the open bar's last bounce dipped with it.
    var debugCommandBarBounce: String { commandPanel.isVisible ? commandHost?.bounceReadout ?? "none" : "closed" }
    /// cra://debug?commandBarDeleteKey (#779): a key typed in the open bar's field, through the app as a key press goes
    /// (the menus' key equivalents first), only while the bar holds the keys.
    func debugCommandBarKey(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard commandPanel.isVisible, commandPanel.isKeyWindow else {
            CraLog.note("command bar key: the bar doesn't hold the keys"); return
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let ev = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: commandPanel.windowNumber, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { continue }
            NSApp.sendEvent(ev)
        }
        CraLog.note("command bar key: sent")
    }

    /// `cra://debug?switcher`: ⌃Tab's cards (every space's unless "⌃Tab stays in the current Space", #1526);
    /// `=all`: ⌃⌥Tab's, #467.
    func debugTabSwitcher(action: String = "recentTab", held: NSEvent.ModifierFlags = []) {
        let allSpaces = TabSwitcherScope.allSpaces(action: action, inCurrentSpace: store.settings.recentTabsInCurrentSpace)
        let theme = focusedSpace.theme
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        tabSwitcher.isDark = dark
        tabSwitcher.highlight = theme.switcherHighlight(dark: dark)
        tabSwitcher.palette = theme.palette
        let items = tabSwitcherItems(allSpaces: allSpaces, labelsSpaces: TabSwitcherScope.labelsSpaces(action: action))
        // The cards, for a scenario: a tab by its title, a split as its panes' titles (#554).
        let cards = items.map { $0.panes.isEmpty ? $0.title : "split(" + $0.panes.map(\.title).joined(separator: " | ") + ")" }
        CraLog.note("tab switcher: \(items.count) cards: \(cards.joined(separator: ", "))")
        CraLog.note("tab switcher previews: \(items.filter { $0.snapshot != nil }.count)/\(items.count)")
        tabSwitcher.debugOpen(items, held: held)
    }

    /// `cra://debug?switcher=state`: the open switcher's selected card (#696).
    func debugTabSwitcherState() {
        // overPeek=1: the switcher's panel is in front of this window's Peek on screen, so ⌃Tab in a Peek shows it
        // (#1026). In the window server's order: NSApp.orderedWindows leaves both out.
        let onScreen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? Int }
        let over = peeks.compactMap(\.window).first.map { peek in
            (onScreen.firstIndex(of: tabSwitcherPanel.windowNumber) ?? .max) < (onScreen.firstIndex(of: peek.windowNumber) ?? .max)
                ? " overPeek=1" : " overPeek=0"
        } ?? ""
        CraLog.note("tab switcher state: " + tabSwitcher.debugState + (tabSwitcher.isOpen ? over : ""))
    }

    /// Selects a split pane and brings the shell along at once (refresh otherwise runs on the next
    /// turn), so the focused card, the visible page and the profile are that pane's when the
    /// caller reads them.
    func focusPaneNow(_ id: UUID) {
        guard selectedTabID != id else { return }
        store.selectTab(id, window: windowID)
        refresh()
    }

    /// Arc's sliders button (toolbar and URL pill): the Site Control Center, hung under the
    /// button that was clicked (buttons are 32 × 28), not wherever the pointer is in it.
    /// The Site Control Center as if its sliders button was clicked, wherever the request came from
    /// (the protected media toast's Why?): under the toolbar's button, else under the sidebar's URL
    /// field at its right end, where that button sits. The arrow shows where to find it next time.
    /// The Open Extensions shortcut (⌘E). Held ⌘, it is Arc's extension picker (ExtensionPicker, #709): the Site
    /// Control Center with its first extension ringed, the next one on each press, and the ringed one's popup when
    /// ⌘ is let go. From the command bar (no ⌘ held) it opens or closes the Site Control Center as its button does.
    func openExtensions(commandHeld: Bool, isPickerKey: @escaping (NSEvent) -> Bool) {
        let press = ExtensionPicker.press(commandHeld: commandHeld, picking: siteControlCenter.isPicking)
        // With the sidebar hidden and no toolbar's sliders to hang from, the sidebar slides out first, as at the window's
        // edge, and stays while the Site Control Center is open (FloatingSidebarKeepOut); ⌘E did nothing (#995).
        let toolbarSliders = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.siteControlsButtonFrameOnScreen() != nil
        if let floating = floatingSidebar, ExtensionPicker.revealsSidebar(press: press, open: siteControlCenter.isShown, toolbarSliders: toolbarSliders,
                                                                         sidebarShown: sidebarVisible, contentFullscreen: shell.contentFullscreen) {
            siteControlsComing = true
            floating.show(why: L10n.tr("Open Extensions")) { [weak self] in
                self?.siteControlsComing = false
                self?.openExtensions(press, isPickerKey: isPickerKey)
            }
            // Not out after all (the slide gave way): it may go again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.siteControlsComing = false }
            return
        }
        openExtensions(press, isPickerKey: isPickerKey)
    }

    /// Esc, or a press in this window (outside the floating sidebar, which has its own panel), while a ⌃Space
    /// reveal is out: the sidebar slides back, as in Arc 1.175 (#1094). True when it took the event (Esc only;
    /// the press still goes where it was aimed).
    func endKeyRevealIfAsked(by event: NSEvent) -> Bool {
        guard floatingOpenedByKey, let floating = floatingSidebar, floating.isShown,
              FloatingSidebarGeometry.mayReveal(sidebarShown: sidebarVisible, pageFullscreen: shell.contentFullscreen) else { return false }
        let end: FloatingSidebarKeepOut.RevealEnd
        switch event.type {
        case .keyDown where event.keyCode == 53
            && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty: end = .escape
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            end = .click(event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation)
        default: return false
        }
        guard FloatingSidebarKeepOut.revealEnds(by: end, openedByKey: true, panelFrame: floating.panelWindow?.frame) else { return false }
        CraLog.note("floating sidebar reveal ended: \(end == .escape ? "Esc" : "click outside")")
        floating.hide(animated: true)
        return end == .escape
    }

    private func openExtensions(_ press: ExtensionPicker.Press, isPickerKey: @escaping (NSEvent) -> Bool) {
        switch press {
        case .step: siteControlCenter.step()
        case .toggle: showSiteControlsFromTheirButton()
        case .openPicking:
            if !siteControlCenter.isShown { showSiteControlsFromTheirButton() }
            siteControlCenter.startPicking(isPickerKey: isPickerKey)
        }
    }

    /// The site controls a permission prompt for `tabID` hangs from (#943): the focused pane's toolbar's, or the
    /// sidebar's address field's, while that tab is the one in front and they show.
    func siteControlsAnchor(for tabID: UUID) -> NSRect? {
        guard store.selectedTabID(window: windowID) == tabID || shell.focusedCard?.tabID == tabID else { return nil }
        if let card = shell.focusedCard, card.tabID == tabID, let button = (card.toolbarHost as? PaneToolbarView)?.siteControlsButtonFrameOnScreen() {
            return button
        }
        guard shell.sidebarVisible, let button = (shell.sidebarHost as? SidebarView)?.siteControlsButtonFrameOnScreen, !button.isEmpty else { return nil }
        return button
    }

    func showSiteControlsFromTheirButton() {
        if let button = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.siteControlsButtonFrameOnScreen() {
            return showToolbarExtensionsMenu(from: button, inToolbar: true)
        }
        guard let button = (shell.sidebarHost as? SidebarView)?.siteControlsButtonFrameOnScreen else { return showToolbarExtensionsMenu() }
        showToolbarExtensionsMenu(from: button, inToolbar: false)
    }

    /// Arc's Extensions popover from the developer bar's puzzle piece (#944): the page's profile and its extensions.
    func showDeveloperExtensions(from anchor: NSRect?) {
        guard let window, let content = window.contentView, let anchor else { return }
        ExtensionStore.shared.reload()
        let rect = content.convert(window.convertFromScreen(anchor), from: nil)
        let profileID = selectedTabID.flatMap { id in
            store.profileList(ofItem: id)?.profileID ?? store.spaceID(ofItem: id).flatMap { store.spaces[$0]?.profileID }
        } ?? store.spaces[focusedSpaceID]?.profileID
        developerExtensions.show(relativeTo: rect, of: content, profile: profileDirectoryName, profileName: store.profileName(profileID),
                                 incognito: pageIsIncognito, tab: selectedTabID, dark: SystemAppearance.shared.isDark,
                                 run: { [weak self] id in self?.runExtensionAction(id) })
    }

    func showToolbarExtensionsMenu(from anchor: NSRect? = nil, inToolbar: Bool = false) {
        // Decided now, while the click is the current event: the page is asked a question below.
        if siteControlCenter.closesInstead() { return }
        // A split pane's bar has the sliders even with the toolbar hidden: hang under that bar then.
        let pressed = anchor.map { inToolbar ? $0 : nil } ?? Self.buttonFrameUnderPointer { $0 is ToolbarGlyphButton }
        guard let window, let content = window.contentView,
              let y = pressed != nil && shell.panesShowBars ? toolbarBottomOnScreen()?.y : urlBarBottomOnScreen() else { return }
        ExtensionStore.shared.reload()
        let midX = SiteControlsPopupAnchor.buttonMidX(given: anchor ?? pressed, underPointer: Self.buttonFrameUnderPointer { $0 is SidebarGlyphButton },
                                                      sliders: (shell.sidebarHost as? SidebarView)?.siteControlsButtonFrameOnScreen,
                                                      pointerX: NSEvent.mouseLocation.x)
        // Arc's popover overlaps the bar by 4 pt (popover top 71 under a bar ending at 75).
        let onScreen = NSRect(x: midX - 16, y: y + 4, width: 32, height: 28)
        let rect = content.convert(window.convertFromScreen(onScreen), from: nil)
        // A Peek in the sidebar's address field (#1891): the sliders there are the Peek page's, as Arc's are, and so is
        // everything the popover does. A split pane's own bar stays its pane's.
        let peek = pressed != nil && shell.panesShowBars ? nil : sidebarPeek
        let url = peek.map { $0.currentURL == "about:blank" ? "" : $0.currentURL } ?? selectedTabID.flatMap { store.item($0)?.tab?.url } ?? ""
        let page = peek != nil ? peek?.browser : currentBrowser
        var actions = SiteControlCenterActions()
        actions.share = { [weak self] anchor in self?.sharePage(url, from: anchor) }
        actions.copyURL = { [weak self, weak peek] in if let peek { peek.copyURL() } else { self?.app.perform("copyURL") } }
        actions.capture = { [weak self, weak peek] in self?.capturePage(in: peek) }
        actions.captureFullPage = { [weak self, weak peek] in if let peek { PageCommands.captureFullPage(peek) } else { self?.captureFullPage() } }
        // Opened from the sidebar's URL field (toolbar hidden): the popup hangs under that field from the
        // sliders, as a pin in the sidebar's grid hangs it from its own button. It hung at the page's top
        // right, away from a floating sidebar, which then slid away under it (#531).
        let fromSidebar = SiteControlsPopupAnchor.fromSidebar(
            showToolbar: store.settings.showToolbar, openedInPaneBar: pressed != nil && shell.panesShowBars,
            slidersFrame: (shell.sidebarHost as? SidebarView)?.siteControlsButtonFrameOnScreen, urlFieldBottom: y)
        actions.runExtension = { [weak self, weak peek] id in
            guard let self else { return }
            if let peek { return peek.runExtension(id, hangingFrom: fromSidebar) }
            guard let anchor = fromSidebar else { return self.runExtensionAction(id) }
            self.holdFloatingSidebarForPopup()
            self.runExtensionAction(id, buttonRightX: anchor.x, buttonBottomY: anchor.y)
        }
        actions.openURL = { [weak self] in self?.openTab($0) }
        actions.addExtension = { [weak self] in self?.openTab("https://chromewebstore.google.com/category/extensions") }
        actions.manageExtensions = { [weak self] in self?.openTab("chrome://extensions") }
        actions.clearCache = { [weak page] in page?.clearSiteDataAndReload(.cache) }
        actions.clearCookies = { [weak page] in page?.clearSiteDataAndReload(.cookies) }
        actions.clearSiteData = { [weak page] in page?.clearSiteDataAndReload(.siteData) }
        let ssl = page?.sslStatus()
        let secure = ConnectionSecurity.isSecure(url: url, status: ssl.map {
            ConnectionSecurity.Status(secureConnection: $0.secureConnection, certStatus: $0.certStatus, contentStatus: $0.contentStatus)
        })
        if let certificates = ssl?.certificates, !certificates.isEmpty, CertificateWindow.sheetCanList(certificates) {
            actions.showCertificate = { [weak self, weak page] in page.map { self?.showCertificate(of: $0) } }
        }
        let fromPeek = peek != nil
        actions.siteSettings = { [weak self] in
            guard let self, let page = SiteSettingsPage.url(for: url) else { return }
            // In a Peek over the page, as Arc does (#1815), not a tab of its own. A Peek's own popover opens them in a new
            // tab instead, so the Peek isn't replaced and waits on its tab (#1815).
            if SiteSettingsPage.opensInPeek(fromPeek: fromPeek) {
                self.app.openPeek(url: page, over: self, fromTab: self.selectedTabID)
            } else { self.openTab(page) }
        }
        actions.learnAboutProtectedMedia = { [weak self] in self?.openTab(Self.protectedMediaHelp) }
        actions.pressSafariEngine = { [weak self] row in self?.pressSafariEngine(row, for: url) }
        // Arc's New Boost and the site's boosts (#478), where the page is a website and Boosts are on. A Peek's popover
        // lists them too, as Arc's does (#2309), without New Boost and the chevrons: the editor works on the tab's page.
        let boostParts = SiteControlBoosts.parts(boostsOn: store.settings.boostsEnabled, website: BoostStore.canBoost(url), inPeek: peek != nil)
        if boostParts.edit {
            actions.newBoost = { [weak self] in self?.openBoostEditor() }
            actions.editBoost = { [weak self] id in self?.openBoostEditor(id) }
        }
        if boostParts.list {
            actions.listsBoosts = true
            actions.toggleBoost = { id in
                guard let b = BoostStore.shared.boost(id) else { return }
                BoostStore.shared.setEnabled(id, !b.enabled)
            }
            actions.manageBoosts = { [weak self] in self?.showLibrary(.boosts) }
        }
        siteControlCenterSpaceID = focusedSpaceID
        let show = { [weak self] (safariEngine: SafariEngineRow?) in
            guard let self, let window = self.window, window.isVisible else { return }
            // The space's colour for a light popover's circles and pinned badge (#1215).
            let theme = self.store.space(self.focusedSpaceID)?.theme.resolved(systemDark: SystemAppearance.shared.isDark)
            self.siteControlCenter.show(relativeTo: rect, of: content, url: url, secure: secure, dark: SystemAppearance.shared.isDark,
                                        themeColor: theme.flatMap { $0.accent ?? $0.colors.first },
                                        profile: self.profileDirectoryName, incognito: self.pageIsIncognito, tab: peek == nil ? self.selectedTabID : nil,
                                        protectedMedia: peek == nil ? self.browsers.visibleTabID.flatMap { self.sidebarUI.navState(for: $0).protectedMedia } : nil,
                                        safariEngine: safariEngine, toggleChecked: true, store: self.store, actions: actions)
        }
        // The Safari's Engine row (ProtectedVideoPages.row): on for a WebKit page, or what moved it
        // there for one video; for a mixed site's Chromium page what Cra saw it ask and what was
        // chosen for the site; for any other web page off (#1203: it waited for a request for
        // Widevine before).
        // A Peek's page stays in the engine it opened in: no Safari's Engine row for it.
        guard peek == nil, currentBrowser != nil, url.hasPrefix("http") else { return show(nil) }
        show(safariEngineRow())
    }

    /// A click on the compass in the address field (SafariEngineNotice): the Site Control Center's Safari part alone,
    /// hanging from the compass. The Protected Media card says why the site plays there and what that means here, with
    /// Learn more, and the Safari's Engine switch is the site's. No share, captures, extensions or other settings.
    /// A click while it is up closes it, as the sliders do theirs.
    func showSafariEnginePanel(from anchor: NSRect) {
        if siteControlCenter.closesInstead() { return }
        guard let window, let content = window.contentView, let tab = browsers.visibleTabID,
              let service = sidebarUI.navState(for: tab).protectedMedia, let url = currentBrowser?.currentURL else { return }
        var actions = SiteControlCenterActions()
        actions.learnAboutProtectedMedia = { [weak self] in self?.openTab(Self.protectedMediaHelp) }
        actions.pressSafariEngine = { [weak self] row in self?.pressSafariEngine(row, for: url) }
        siteControlCenterSpaceID = focusedSpaceID
        let theme = store.space(focusedSpaceID)?.theme.resolved(systemDark: SystemAppearance.shared.isDark)
        siteControlCenter.show(relativeTo: content.convert(window.convertFromScreen(anchor), from: nil), of: content, url: url, secure: true,
                               dark: SystemAppearance.shared.isDark, themeColor: theme.flatMap { $0.accent ?? $0.colors.first },
                               profile: profileDirectoryName, incognito: pageIsIncognito, tab: tab, protectedMedia: service,
                               safariEngine: url.hasPrefix("http") ? safariEngineRow() : nil, toggleChecked: true, store: store,
                               actions: actions, safariPart: true)
    }

    func debugChooseSafariEngine(_ on: Bool) {
        if let url = currentBrowser?.currentURL { chooseSafariEngine(on, for: url) }
    }

    /// The Site Control Center's Safari's Engine switch: the site plays in WebKit (or Chromium)
    /// from now on, and the focused page opens again there. Choosing it is knowing about it: no toast.
    func chooseSafariEngine(_ on: Bool, for url: String) {
        guard let id = browsers.visibleTabID else { return PageEngines.choose(on ? .webKit : .chromium, for: url) }
        guard on else {
            PageEngines.overrides.clear(tab: id)
            PageEngines.choose(.chromium, for: url)
            return browsers.reopenInItsEngine(id)
        }
        // The page arrives signed in: its cookies go along (BrowserManager.moveSiteToSafariEngine).
        browsers.moveSiteToSafariEngine(id, url: url)
        if let service = PageEngines.sites.serviceName(for: url) { PageEngines.told(service) }
    }

    /// The help centre's page on why Spotify, Netflix and the others play in Safari's engine.
    static let protectedMediaHelp = SiteLinks.tagged("https://crabrowser.app/help/protected-media", from: .protectedMedia)

    func debugSiteControlsShown() -> Bool { siteControlCenter.isShown
    }

    /// Scenario hook (#531): "extension popup <step>: closed", or "shown, hangs from <sidebar|page>": whether
    /// the point it hangs from is over the sidebar (anchored or floating) or over the page.
    func debugExtensionPopup(_ step: String) {
        guard let anchor = ExtensionPopupWindow.shownAnchor else { return CraLog.note("extension popup \(step): closed") }
        let host = shell.sidebarHost
        let sidebar = host.window.map { $0.convertToScreen(host.convert(host.bounds, to: nil)) }
        let inSidebar = sidebar.map { anchor.x >= $0.minX && anchor.x <= $0.maxX + 1 } ?? false
        // Where the frame went (#634): its right edge from the anchor, its top from under the URL field.
        let frame = ExtensionPopupWindow.shownFrame ?? .zero
        CraLog.note("extension popup \(step): shown, hangs from \(inSidebar ? "sidebar" : "page")")
        CraLog.note("extension popup \(step) modal: \(NSApp.modalWindow.map { NSStringFromClass(type(of: $0)) } ?? "none")")
        CraLog.note("extension popup \(step) geometry: " + ExtensionPopupWindow.debugGeometry)
        if let tip = ExtensionPopupWindow.shownTip { CraLog.note("extension popup \(step) tip: \(debugButton(under: tip))") }
        // #1703: which corner holds it, and its top left from the window's (Arc: 40 right, 10 down without a button).
        if let window {
            CraLog.note("extension popup \(step) corner: edge=\(ExtensionPopupWindow.shownEdge == .topLeft ? "topLeft" : "topRight") "
                        + "x=\(Int((frame.minX - window.frame.minX).rounded())) y=\(Int((window.frame.maxY - frame.maxY).rounded()))")
        }
        CraLog.note("extension popup \(step) frame: dx=\(Int((frame.maxX - anchor.x).rounded())) dy=\(Int((frame.maxY - anchor.y).rounded())) "
                    + "minX=\(Int(frame.minX - (window?.screen?.frame.minX ?? 0))) fullscreen=\(window?.styleMask.contains(.fullScreen) == true ? 1 : 0) "
                    + "titleBar=\(Int(frame.midX)),\(Int((NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY + 10))")
    }

    /// Scenario hook (#1379): the pinned extension whose toolbar button is over `tip` (a popover's arrow), "over <id>",
    /// or "over no button".
    private func debugButton(under tip: NSPoint) -> String {
        guard let bar = shell.focusedCard?.toolbarHost as? PaneToolbarView else { return "no bar" }
        let id = bar.debugPinnedExtensionIDs.first { id in
            bar.extensionButtonFrameOnScreen(id).map { abs($0.midX - tip.x) <= 4 && abs($0.minY - tip.y) <= 16 } ?? false
        }
        return id.map { "over \($0)" } ?? "over no button"
    }

    /// Scenario hook (#1379): "extension page window <label>: closed", "window", or "popover, tip over <id>". Its
    /// "keys" line names what takes the window's keys: RenderWidgetHostViewCocoa when its page has them.
    func debugExtensionPageWindow(_ label: String) {
        guard let w = ExtensionPageWindow.shown else { return CraLog.note("extension page window \(label): closed") }
        CraLog.note("extension page window \(label) owner: " + (w.parent === window ? "main" : "other"))
        CraLog.note("extension page window \(label) keys: " + (w.firstResponder.map { NSStringFromClass(type(of: $0)) } ?? "nothing"))
        guard let tip = w.popoverTip else { return CraLog.note("extension page window \(label): window") }
        CraLog.note("extension page window \(label): popover, tip \(debugButton(under: tip)), "
                    + "top=\(Int((w.frame.maxY - tip.y).rounded())) movable=\(w.isMovable ? 1 : 0)")
        CraLog.note("extension page window \(label) page: \(w.debugPageLayering)")
    }

    /// Scenario hook (#531): "floating sidebar <step>: out" or "in".
    func debugFloatingSidebarState(_ step: String) {
        CraLog.note("floating sidebar \(step): \(floatingSidebar?.isShown == true ? "out" : "in")")
        // The window's saved choice and what Toggle Sidebar's row says it does next (#1171).
        CraLog.note("floating sidebar \(step) saved: \(sidebarVisible ? "docked" : "hidden"), "
                    + "page fullscreen=\(shell.contentFullscreen ? 1 : 0), menu: \(sidebarToggle.shows ? "Show" : "Hide") Sidebar")
        // Under a sheet on the window: dimmed, and a click on it reaches the cover, not a row (#1519).
        CraLog.note("floating sidebar \(step) sheet: \(floatingSidebar?.sheetCoverReadout ?? "no controller")")
    }

    func debugSiteControlsRead(label: String = "1") { siteControlCenter.debugRead(label: label) }
    func debugSiteControlsPress(_ label: String, accessory: Bool) { siteControlCenter.debugPress(label, accessory: accessory) }

    /// Cra's privacy page, where the command bar's search-suggestions banner says "Learn more".
    static let privacyPage = SiteLinks.tagged("https://crabrowser.app/privacy", from: .commandBarNotice)

    /// Scenario hook (#314): the command bar's (i) ("badge") or a banner button ("settings", "dismiss",
    /// "learnMore") pressed as a click would, then the bar as it stands:
    /// "command bar notice badge: pressed true, badge false, banner true, rows 4, bar open, dismissed false".
    func debugCommandBarNotice(_ step: String) {
        let pressed = step == "badge" ? commandHost.debugPressBadge() : step == "state" ? true : commandHost.debugPressNotice(step)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            CraLog.note("command bar notice \(step): pressed \(pressed), badge \(self.commandHost.debugBadgeShown), "
                + "banner \(self.commandHost.debugNoticeShown), rows \(self.commandBar.result.items.count), "
                + "bar \(self.commandBar.isOpen ? "open" : "closed"), dismissed \(self.store.prefs.searchSuggestionsNoticeDismissed), "
                + "settings \(self.app.debugSettingsPane ?? "closed")")
        }
    }

    /// Scenario hook (#457): "enter" presses Tab on what the bar holds, "leave" Backspaces out of the
    /// scope, "state" only reads; then logs "command bar scope <step>: <scope name or none>, fill <#RRGGBB
    /// or default>, panel <#RRGGBB at alpha>" (the tint over the material, #502) once the bar has drawn.
    func debugCommandBarScope(_ step: String) {
        // space / pastedSpace: Space after the bar's text, typed or pasted (#944), then the scope and the field's text.
        if step == "space" || step == "pastedSpace" {
            let before = commandBar.fieldText
            let entered = commandBar.enterScopeBySpace(before: before, after: before + " ", typed: step == "space")
            if !entered { commandBar.update(query: before + " ", allowCompletion: false) }
            CraLog.note("command bar \(step) after \"\(before)\": scope=\(commandBar.scope?.name ?? "none") field=\"\(entered ? commandBar.fieldText : before + " ")\"")
            return
        }
        // field: what the bar's field shows (⌘L's address on a Chromium page reads cra://, #944).
        if step == "field" {
            CraLog.note("command bar field: \"\(commandBar.fieldText)\"")
            return
        }
        if step == "leaveText" {
            commandBar.leaveScope()
            CraLog.note("command bar left the scope: scope=\(commandBar.scope?.name ?? "none") field=\"\(commandBar.fieldText)\"")
            return
        }
        if step == "enter" { _ = commandBar.enterScope() } else if step == "leave" { commandBar.leaveScope() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            CraLog.note("command bar scope \(step): \(self.commandBar.scope?.name ?? "none"), fill \(self.commandHost.debugFill), "
                + "panel \(self.commandHost.debugPanel), placeholder \(self.commandBar.placeholder), "
                + "hint \(self.commandBar.result.scope?.hint ?? "-"), drawn \(self.commandHost.debugScopeHint)")
        }
    }

    /// Scenario hooks (#226): the sidebar's URL field hovered, its buttons logged as
    /// "url field: copyURL extensions" ("url field: none" while the toolbar has the address).
    /// cra://debug?sidebarHover=1|0: the pointer over the sidebar away from the URL field, and what the field shows (#942);
    /// sidebarHover=state-<label> only reads it, as "url field on sidebar hover <label>: …" (#1331).
    func debugSidebarHover(_ on: Bool?, label: String? = nil) {
        let items = (shell.sidebarHost as? SidebarView)?.debugSidebarHover(on)
        CraLog.note("url field on sidebar hover\(label.map { " " + $0 } ?? ""): " + (items.map { $0.map(Self.debugName).joined(separator: " ") } ?? "none"))
    }

    func debugURLFieldHover(_ on: Bool) {
        let items = (shell.sidebarHost as? SidebarView)?.debugURLFieldHover(on)
        CraLog.note("url field: " + (items.map { $0.map(Self.debugName).joined(separator: " ") } ?? "none"))
    }

    /// A press on the URL field's button by name ("siteControls", "copyURL"), then whether the
    /// Site Control Center is open once it had time to (it waits up to 0.3 s on the page).
    /// Scenario hooks (#344): "click" logs what a click on the sidebar URL field did ("url field
    /// click: editing <text>", "not editing" when it opened the command bar), "state" what it shows
    /// now; "type:<text>" or
    /// "escape:<text>" types into the field being edited, then presses Return or Escape.
    func debugURLFieldEdit(_ step: String) {
        let sidebar = shell.sidebarHost as? SidebarView
        if step == "click" {
            CraLog.note("url field click: " + (sidebar?.debugURLFieldClick() ?? "none") + ", command bar " + (commandBar.isOpen ? "open" : "closed")
                        + (commandBar.isOpen ? ", " + debugCommandPanelPlace : ""))
            return
        }
        if step == "shows" {
            CraLog.note("url field shows: " + (sidebar?.debugURLFieldShows ?? "none"))
            return
        }
        if step == "fade" {
            // #1489: "fade=<start>-<end> room=<room>" from the text's left edge, or "fade=none".
            CraLog.note("url field fade: " + (sidebar?.debugURLFieldFade ?? "none"))
            return
        }
        if step == "slides" {
            // #1492: "<start offset>/<seconds>" per slide since the last readout, or "none".
            CraLog.note("url field slides: " + (sidebar?.debugTakeURLFieldSlides() ?? "none"))
            return
        }
        if step == "look" {
            CraLog.note("url field look: " + (sidebar?.debugURLFieldLook ?? "none"))
            return
        }
        if step == "sitecontrols" {
            // #1742: the site controls button's glyph and size, "cra.siteControls 18x18".
            CraLog.note("url field site controls: " + (sidebar?.debugURLFieldSiteControls ?? "none"))
            return
        }
        if step == "sitecontrolstip" {
            // #1769: the site controls button's tooltip, Arc's "Site Control Center".
            CraLog.note("url field site controls tip: " + (sidebar?.debugURLFieldSiteControlsTip ?? "none"))
            return
        }
        if step == "lock" {
            // #1737: "lock=<middle x> mid=<from the address's middle> box=<w>x<h> red=1 textX=34 click=nothing", or "lock=- textX=13".
            CraLog.note("url field lock: " + (sidebar?.debugURLFieldLock ?? "none"))
            return
        }
        if step == "state" {
            CraLog.note("url field state: " + (sidebar?.debugURLFieldState ?? "none") + ", command bar " + (commandBar.isOpen ? "open" : "closed")
                        + (commandBar.isOpen ? ", " + debugCommandPanelPlace : ""))
            return
        }
        let commit = step.hasPrefix("type:")
        let text = String(step.drop(while: { $0 != ":" }).dropFirst())
        CraLog.note("url field \(commit ? "return" : "escape"): " + (sidebar?.debugURLFieldType(text, commit: commit) == true ? "done" : "not editing"))
    }

    /// Where the open bar is (#663): "panel compact w=<pt> h=<pt> at field" when it hangs from the sidebar's
    /// address (its top left on the field's), "panel centred w=<pt>" otherwise.
    private var debugCommandPanelPlace: String {
        let f = commandPanel.frame
        if commandBarOverDeveloperBar {
            let shown = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.addressBarOnScreen
            let bar = shown?.bar
            let at = bar.map { abs($0.minX - f.minX) < 0.5 && abs($0.maxY - f.maxY) < 0.5 && abs($0.width - f.width) < 0.5 } == true
            return "panel \(shown?.developer == false ? "toolbar" : "developer") w=\(Int(f.width.rounded())) h=\(Int(f.height.rounded())) " + (at ? "at bar" : "away from bar")
        }
        guard commandBar.compact else { return "panel centred w=\(Int(f.width))" }
        let field = (shell.sidebarHost as? SidebarView)?.addressFrameOnScreen
        let at = field.map { abs($0.minX - f.minX) < 0.5 && abs($0.maxY - f.maxY) < 0.5 } == true
        return "panel compact w=\(Int(f.width.rounded())) h=\(Int(f.height.rounded())) " + (at ? "at field" : "away from field")
    }

    /// Scenario hooks: the focused pane's toolbar address edited in place, as `debugURLFieldEdit`
    /// drives the sidebar's: "click", "state", "type:<text>" (then Return) or "escape:<text>".
    func debugToolbarAddressEdit(_ step: String) {
        let bar = shell.focusedCard?.toolbarHost as? PaneToolbarView
        // Where an open bar is too (ToolbarAddressPanel): "panel toolbar … at bar" over the toolbar, "panel centred" otherwise.
        let place = ", command bar " + (commandBar.isOpen ? "open, " + debugCommandPanelPlace : "closed")
        switch step {
        case "click": CraLog.note("toolbar address click: " + (bar?.debugAddressClick() ?? "none") + place)
        case "state": CraLog.note("toolbar address state: " + (bar?.debugAddressState ?? "none") + place)
        case "shows": CraLog.note("toolbar address shows: " + (bar?.debugAddressShows ?? "none"))
        case "centre": CraLog.note("toolbar address centre: " + (bar?.debugAddressCentre ?? "none"))
        // #1736: Arc's developer bar edited in place: a click at a character, typing, the keys going to the page, the ink.
        case "blur":
            // The panel over the bar goes as a click into the page closes it; the field gives up the keys.
            if commandBar.isOpen { commandBar.close() }
            CraLog.note("toolbar address blur: " + (bar?.debugAddressBlur() ?? "none") + ", shows " + (bar?.debugAddressShows ?? "none"))
        case "ink": CraLog.note("toolbar address ink: " + (bar?.debugAddressInk() ?? "none"))
        case let s where s.hasPrefix("clickat:"):
            CraLog.note("toolbar address clickat: " + (bar?.debugAddressClick(atCharacter: Int(s.dropFirst(8)) ?? 0) ?? "none") + place)
        case let s where s.hasPrefix("input:"):
            let typed = bar?.debugAddressInput(String(s.dropFirst(6))) ?? "none"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                let place = ", command bar " + (self.commandBar.isOpen ? "open, " + self.debugCommandPanelPlace + ", query \(self.commandBar.query)" : "closed")
                CraLog.note("toolbar address input: " + typed + place)
            }
        default:
            let commit = step.hasPrefix("type:")
            let text = String(step.drop(while: { $0 != ":" }).dropFirst())
            CraLog.note("toolbar address \(commit ? "return" : "escape"): " + (bar?.debugAddressType(text, commit: commit) == true ? "done" : "not editing"))
        }
    }

    func debugURLFieldPress(_ name: String) {
        let reader = ToolbarComposition.Item.reader(open: selectedTabID.map { sidebarUI.navState(for: $0).reader } == .open)
        // pin:<id>: the extension's pinned button in the field (#1975).
        let item: ToolbarComposition.Item = name.hasPrefix("pin:") ? .pinnedExtension(String(name.dropFirst(4)))
            : name == "copyURL" ? .copyURL : name == "reader" ? reader : .extensions
        let pressed = (shell.sidebarHost as? SidebarView)?.debugURLFieldPress(item) == true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            CraLog.note("url field press \(name): pressed \(pressed), site control center \(self?.siteControlCenter.isShown == true ? "shown" : "not shown")")
        }
    }

    /// Scenario hooks (#310). "line": the sidebar URL field's translate line ("translate line:
    /// Translation Available", or "none"). "layout": the field with it (#942). "open": a press on it (or on the toolbar's button), then
    /// "translate popover: <prompt> | <buttons>". "press:<title>": a press on a popover button.
    /// "menu": the Options menu's items.
    func debugTranslate(_ step: String) {
        let sidebar = shell.sidebarHost as? SidebarView
        switch step {
        case "line":
            CraLog.note("translate line: " + (sidebar?.debugTranslateLine ?? "none"))
        case "layout":
            // #942: the field keeps 36 pt, the address dims and moves up, the line underlines on hover.
            guard let sidebar, let layout = sidebar.debugTranslateLayout else { return CraLog.note("translate layout: none") }
            let underline = (sidebar.debugTranslateHover(false) ? "rest" : "") + (sidebar.debugTranslateHover(true) ? "hover" : "")
            _ = sidebar.debugTranslateHover(false)
            CraLog.note("translate layout: \(layout) underline=\(underline.isEmpty ? "none" : underline)")
        case "open":
            guard let id = browsers.visibleTabID else { return CraLog.note("translate popover: no tab") }
            let toolbar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.buttonFrameOnScreen("translate")
            let anchor = toolbar ?? sidebar?.translatePopoverAnchorOnScreen
            // #942: from the sidebar, under the whole URL field.
            let place = toolbar != nil ? "toolbar" : anchor != nil && anchor == sidebar?.urlFieldFrameOnScreen ? "url field" : anchor == nil ? "none" : "line"
            CraLog.note("translate anchor: \(place)")
            showTranslate(id, from: anchor)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let v = self?.translatePopover.content, self?.translatePopover.isShown == true else {
                    return CraLog.note("translate popover: not shown")
                }
                CraLog.note("translate popover: \(v.prompt) | \(v.options.title), \(v.primary.title)")
            }
        case "menu":
            guard let v = translatePopover.content else { return CraLog.note("translate menu: no popover") }
            CraLog.note("translate menu: " + v.optionsMenu().items.map { $0.isSeparatorItem ? "|" : $0.title }.joined(separator: ", "))
        default:
            guard step.hasPrefix("press:"), let v = translatePopover.content else { return }
            let title = String(step.dropFirst(6))
            for b in [v.options, v.primary] where b.title == title { _ = b.accessibilityPerformPress() }
        }
    }

    private static func debugName(_ item: ToolbarComposition.Item) -> String {
        switch item {
        case .pinnedExtension(let id): return "pin:" + id
        case .copyURL: return "copyURL"
        case .extensions: return "siteControls"
        case .reader(let open): return open ? "reader:open" : "reader"
        default: return String(describing: item)
        }
    }

    func openTab(_ url: String) {
        store.createTab(url: url, select: true, window: windowID)
        showWindow(nil)
    }

    /// The share list over the Site Control Center's Share button; the control center stays
    /// open behind it, as in Arc.
    /// The Site Control Center's Share: `url`, the page it is for (the tab's, or a Peek's, #1891).
    private func sharePage(_ address: String, from anchor: NSView) {
        guard let url = SerializedURL.parse(address) else { return }
        siteControlCenter.holdOpen(true)
        SharePicker.shared.show(url, relativeTo: anchor) { [weak self] chose in
            self?.siteControlCenter.holdOpen(false)
            // The service's own window (Mail, AirDrop) takes over.
            if chose { self?.siteControlCenter.close() }
        }
    }

    /// File ▸ Share… (GitHub #279), on the open tab.
    func shareSelectedPage() { PageCommands.share(self) }

    /// The lock in the Site Control Center: the certificate of the page on screen.
    private func showCertificate(of b: CraBrowser) {
        guard let window else { return }
        let host = URL(string: b.currentURL)?.host ?? ""
        guard let certificates = b.sslStatus()?.certificates, !certificates.isEmpty else { return }
        CertificateWindow.show(certificates, host: host, over: window)
    }

    // MARK: Boosts

    /// Arc's New Boost: a new Boost for the open site, the one on (#1857), in the editor beside the page;
    /// with an id, that boost (a Site Control Center row's chevron).
    func openBoostEditor(_ id: UUID? = nil) {
        guard let window, let url = selectedTabID.flatMap({ store.item($0)?.tab?.url }),
              let boost = id.flatMap(BoostStore.shared.boost) ?? BoostStore.shared.newBoost(for: url) else { showToast(L10n.tr("Boosts Work on Websites")); return }
        BoostEditorController.shared.open(boost, over: window, page: .init(
            zap: { [weak self] on in self?.setZapping(on) },
            dim: { [weak self] on in self?.zapBrowser?.executeJavaScript(BoostZap.dimExpression(on)) },
            pick: { [weak self] on in self?.setPicking(on) },
            toggleDevTools: { [weak self] in self?.browsers.runDevTools(.toggle) },
            devToolsOpen: { [weak self] in self?.browsers.visibleTabHasDevTools ?? false },
            reload: { [weak self] in self?.currentBrowser?.reload() }))
    }

    /// The code panel's eyedropper (BoostPicker): the page outlines the element under the pointer
    /// and the ones like it, and holds a click; Cra polls for it and offers Arc's menu there. The
    /// poll puts the picker back after a navigation.
    /// Testing without the pointer (cra://debug?boostPick=1|0|copyThis|copyRelated|zapRelated):
    /// on (answering the menu with that action) or off.
    func debugPick(_ value: String) {
        pickAnswer = BoostPicker.Action(rawValue: value)
        setPicking(value != "0")
    }

    private func setPicking(_ on: Bool) {
        pickTimer?.invalidate()
        pickTimer = nil
        pickBrowser?.executeJavaScript(BoostPicker.stopExpression)
        pickBrowser = nil
        guard on, let b = currentBrowser else { return }
        pickBrowser = b
        b.executeJavaScript(BoostPicker.script)
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pollPick() } }
        RunLoop.main.add(t, forMode: .common)
        pickTimer = t
    }

    private func pollPick() {
        guard let b = pickBrowser else { return }
        guard b === currentBrowser else { setPicking(false); BoostEditorController.shared.stopPicking(); return }
        let expression = BoostPicker.script + ";" + BoostPicker.takeExpression
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { return }
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self, weak b] result, _ in
            MainActor.assumeIsolated {
                let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                guard let self, let b, b === self.pickBrowser,
                      let pick = BoostPicker.parse((o?["result"] as? [String: Any])?["value"] as? String ?? "") else { return }
                self.offerPick(pick, on: b)
            }
        }
    }

    /// Arc's menu after a click with the picker: copy this element's selector, or the related
    /// ones', or zap them all.
    private func offerPick(_ pick: BoostPicker.Pick, on b: CraBrowser) {
        CraLog.note("boost pick this=\(pick.this) related=\(pick.related) (\(pick.relatedCount))")
        defer { b.executeJavaScript(BoostPicker.resumeExpression) }
        if let answer = pickAnswer { runPick(answer, pick); return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in BoostPicker.Action.allCases {
            let item = BlockMenuItem(title: action.title) { [weak self] in self?.runPick(action, pick) }
            item.isEnabled = action.isEnabled(for: pick)
            menu.addItem(item)
        }
        let view = b.containerView
        let p = pick.point(inViewWidth: view.bounds.width)
        menu.popUp(positioning: nil, at: NSPoint(x: p.x, y: view.isFlipped ? p.y : view.bounds.height - p.y), in: view)
    }

    private func runPick(_ action: BoostPicker.Action, _ pick: BoostPicker.Pick) {
        guard action.isEnabled(for: pick) else { return }
        let selector = action.selector(for: pick)
        switch action {
        case .copyThis, .copyRelated:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(selector, forType: .string)
            CraLog.note("boost pick copied \(selector)")
        case .zapRelated:
            BoostEditorController.shared.addZapped([selector])
        }
    }

    /// Arc's Zap (BoostZap): the page highlights what's under the pointer and asks before it zaps;
    /// the shelf under the page lists what's zapped. Cra polls the page for its answers, which go
    /// straight into the boost (the page hides them through the boost's stylesheet).
    /// Testing without the pointer (cra://debug?boostZap=1|0): Zap on or off, as its button does.
    func debugZap(_ on: Bool) {
        guard let model = BoostEditorController.shared.editing else { return CraLog.note("zap: no editor") }
        if model.zapping != on { model.toggleZap() }
    }

    private func setZapping(_ on: Bool) {
        zapTimer?.invalidate()
        zapTimer = nil
        zapBrowser?.executeJavaScript(BoostZap.stopExpression)
        zapBrowser = nil
        zapCard?.bottomBar = nil
        zapCard = nil
        guard on, let b = currentBrowser, let card = shell.focusedCard, let model = BoostEditorController.shared.editing else { return }
        zapBrowser = b
        zapCard = card
        b.executeJavaScript(BoostZap.script)
        let colors = ZapShelfColors.current(theme: focusedSpace.theme, toolbarHex: card.toolbarColor)
        card.bottomBar = ZapShelfHostingView(rootView: ZapShelfView(model: model, colors: colors))
        CraLog.note("zap on: shelf under the page")
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pollZap() } }
        RunLoop.main.add(t, forMode: .common)
        zapTimer = t
    }

    private func pollZap() {
        guard let b = zapBrowser else { return }
        // Arc's Zap belongs to the page it started on.
        guard b === currentBrowser else { BoostEditorController.shared.stopZapping(); return }
        // The script goes in again after a navigation; then it answers what it zapped.
        let expression = BoostZap.script + ";" + BoostZap.takeExpression
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { return }
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { result, _ in
            MainActor.assumeIsolated {
                let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let selectors = BoostZap.parseTaken((o?["result"] as? [String: Any])?["value"] as? String ?? "")
                if !selectors.isEmpty { BoostEditorController.shared.addZapped(selectors) }
            }
        }
    }

    /// Testing the shelf without the pointer (cra://debug?zapHover=<cell>|-1, zapUnzap=<cell>,
    /// zapPress=this|related|cancel): the pointer on a cell, a cell's click, a popover button.
    func debugZapShelf(hover: Int?, unzap: Int?, press: String?) {
        guard let model = BoostEditorController.shared.editing else { return CraLog.note("zap shelf: no editor") }
        if let hover { model.hoveredZap = hover < 0 ? nil : hover }
        if let unzap, model.boost.zapped.indices.contains(unzap) { model.unzap(model.boost.zapped[unzap]) }
        if let press { zapBrowser?.executeJavaScript("window.__craZap&&window.__craZap.press('\(press)')") }
        let hint = BoostZap.hint(zapped: model.boost.zapped, hovered: model.hoveredZap)
        CraLog.note("zap shelf: cells=\(model.boost.zapped.count) hint=\(hint) bar=\(zapCard?.bottomBarHeight ?? 0) page=\(Int(zapCard?.webArea.frame.height ?? 0))")
    }

}
