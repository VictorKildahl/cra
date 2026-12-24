import AppKit

/// Arc's Reveal Current Tab (⌃Space) with the address in the sidebar (SidebarKeyRing, GitHub #1387): the sidebar's
/// field takes the keys and reads its search placeholder, a solid ring in the space's ink stands on the open tab, ↑ ↓
/// walk it through the sidebar and round, Return opens the ringed row, Esc gives the keys back to the page, a click
/// ends it, and a typed key opens the command bar under the field with it. With the toolbar's address, or the sidebar
/// hidden, ⌃Space reveals the tab as before (#1094).
extension MainWindowController {
    var keyRingShown: Bool { sidebarUI.keyRing != nil }

    /// ⌃Space (Tabs ▸ Reveal Tab in Sidebar).
    func revealCurrentTab() {
        if keyRingShown {
            endKeyRing(why: "⌃Space", focusPage: true)
            return
        }
        let fieldShown = (shell.sidebarHost as? SidebarView)?.addressFrameOnScreen != nil
        guard SidebarKeyRing.starts(addressInSidebar: !store.settings.showToolbar, sidebarDocked: sidebarVisible && fieldShown),
              sidebarPeek == nil, !commandBar.isOpen, let window else {
            revealSelectedTab()
            return
        }
        if sidebarUI.libraryPage != nil { closeLibrary() }
        let open = selectedTabID.map { store.splitContaining($0)?.id ?? $0 }
        if let open { store.revealInSidebar(open, window: windowID) }
        sidebarUI.keyboardFocusID = nil
        // The open row is the ring's start (a tab, or the split that holds it, in the list or the favorites); with no
        // tab open, the first stop.
        sidebarUI.keyRing = open.map(SidebarKeyRing.Stop.item) ?? SidebarKeyRing.start(in: keyRingStops(), open: [])
        // The page lets go of the keys, as Arc's field takes them; Esc gives them back to it.
        keyRingResponder = window.firstResponder
        window.makeFirstResponder(nil)
        if let host = browsers.visibleRuntime?.hostWindow { ChromiumPageFocus.blur(host) }
        CraLog.note("sidebar key ring on: \(keyRingName(sidebarUI.keyRing))")
        let ui = sidebarUI, space = focusedSpaceID
        DispatchQueue.main.async { if let stop = ui.keyRing { SpaceListView.showKeyRing(stop, ui: ui, space: space) } }
    }

    /// The stops as the window's sidebar draws them now.
    func keyRingStops() -> [SidebarKeyRing.Stop] {
        SidebarKeyRing.stops(favorites: FavoritesGridView.keyRingFavorites(ui: sidebarUI, space: focusedSpaceID),
                             rows: SpaceListView.keyRingRows(ui: sidebarUI, space: focusedSpaceID))
    }

    /// A key or a press in this window while the ring is up (CraWindow.sendEvent). True when it took the event.
    func keyRingTakes(_ event: NSEvent) -> Bool {
        guard keyRingShown else { return false }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // The press goes on to what it hit, which takes the keys if it wants them.
            endKeyRing(why: "click", focusPage: false)
            return false
        case .keyDown:
            break
        default:
            return false
        }
        let flags = event.modifierFlags
        let key = SidebarKeyRing.key(keyCode: event.keyCode, characters: event.characters,
                                     command: flags.contains(.command), control: flags.contains(.control))
        switch SidebarKeyRing.outcome(of: key, at: sidebarUI.keyRing, in: keyRingStops()) {
        case .ring(let stop):
            sidebarUI.keyRing = stop
            CraLog.note("sidebar key ring: \(keyRingName(stop))")
            if let stop { SpaceListView.showKeyRing(stop, ui: sidebarUI, space: focusedSpaceID) }
            return true
        case .choose(let stop):
            chooseKeyRing(stop)
            return true
        case .end:
            endKeyRing(why: "Esc", focusPage: true)
            return true
        case .type(let text):
            endKeyRing(why: "typing", focusPage: false)
            openCommandBar(.newTab, fromSidebarAddress: true)
            commandBar.setQuery(text)
            return true
        case .keep:
            return true
        case .pass:
            endKeyRing(why: "shortcut", focusPage: false)
            return false
        }
    }

    /// Return: the ringed row opens as a click on it would. A folder opens or closes and keeps the ring.
    private func chooseKeyRing(_ stop: SidebarKeyRing.Stop) {
        guard case .item(let id) = stop else {
            endKeyRing(why: "Return", focusPage: false)
            openCommandBar(.newTab)
            return
        }
        guard let item = store.item(id) else { endKeyRing(why: "Return", focusPage: true); return }
        if item.isFolder {
            store.setExpanded(id, !store.isExpanded(id, window: windowID), window: windowID)
            CraLog.note("sidebar key ring: \(store.isExpanded(id, window: windowID) ? "opened" : "closed") \(item.displayTitle)")
            return
        }
        let tab = item.isSplit
            ? item.split?.focusTabID.flatMap { item.children.contains($0) ? $0 : nil } ?? store.children(of: id).first(where: \.isTab)?.id
            : id
        endKeyRing(why: "Return", focusPage: false)
        if let tab {
            if !store.openDraggedOutFavorite(tab, window: windowID) { store.selectTab(tab, window: windowID) }
            CraLog.note("sidebar key ring opened: \(store.item(tab)?.displayTitle ?? "?")")
        }
        focusPageAfterKeyRing()
    }

    /// The ring goes; `focusPage` gives the keys back to the page that had them.
    func endKeyRing(why: String, focusPage: Bool) {
        guard keyRingShown else { return }
        sidebarUI.keyRing = nil
        CraLog.note("sidebar key ring off: \(why)")
        let responder = keyRingResponder
        keyRingResponder = nil
        guard focusPage, let window else { return }
        if let responder, window.firstResponder !== responder { window.makeFirstResponder(responder) }
        focusPageAfterKeyRing()
    }

    private func focusPageAfterKeyRing() {
        guard let window, window.isKeyWindow || HitchMonitor.background else { return }
        if let host = browsers.visibleRuntime?.hostWindow { ChromiumPageFocus.focus(host) } else { currentBrowser?.setFocused(true) }
    }

    /// For the log and scenarios: the ringed row's name.
    func keyRingName(_ stop: SidebarKeyRing.Stop?) -> String {
        switch stop {
        case nil: return "none"
        case .newTab: return "New Tab"
        case .item(let id): return store.item(id)?.displayTitle ?? "?"
        }
    }

    /// Scenarios (cra://debug?keyRing=<label>, #1387): "ring=<name> drawn=<rows drawing it> field=<what the sidebar's
    /// field reads> keys=page|other".
    var keyRingReadout: String {
        let drawn = FavoritesGridView.debugKeyRing(ui: sidebarUI, space: focusedSpaceID)
            + SpaceListView.debugKeyRing(ui: sidebarUI, space: focusedSpaceID)
        let field = (shell.sidebarHost as? SidebarView)?.debugURLFieldShows ?? "-"
        let page = (window?.firstResponder).map { NSStringFromClass(type(of: $0)).contains("RenderWidgetHostView") } ?? false
        return "ring=\(keyRingName(sidebarUI.keyRing)) drawn=\(drawn.isEmpty ? "-" : drawn.joined(separator: "|")) field=\(field) "
            + "keys=\(page ? "page" : "other")"
    }
}
