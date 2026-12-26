import AppKit
import CraEngine

/// Locked spaces (Discussion #929, not in Arc): the menu's commands and what leaves the screen when one locks. When a space
/// locks is CraCore's SpaceLockSession, and what a locked one hides the store's lookups; this is what needs a window.
extension AppDelegate {
    func startSpaceLocks() {
        store.onLocksChanged = { [weak self] locked in self?.locksChanged(locked) }
        store.appInUse = NSApp.isActive
        MainWindowController.whenScreenLocks { [weak self] in self?.store.lockAllSpaces() }
        // Another person's turn on this Mac (fast user switching).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.lockAllSpaces() }
        }
    }

    /// `locked`: the spaces that locked just now, none when one opened.
    private func locksChanged(_ locked: Set<UUID>) {
        CraLog.note("space lock: \(locked.isEmpty ? "opened" : "\(locked.count) locked")")
        for w in littleWindows { w.hideWithSpace(store.isLocked(space: w.originSpaceID)) }
        if !locked.isEmpty {
            TabHoverCardController.shared.dismiss()
            FolderPreviewController.shared.close(restoreFocus: false, animated: false)
            FavoritePreviewCard.shared.dismiss(animated: false)
        }
        pushBookmarks()
        for w in mainWindows {
            w.browsers.endLockQuiet()
            locked.isEmpty ? w.refresh() : w.hideLockedTabs()
        }
    }

    /// The lock of the space in front, which the menu bar, the command bar and ⌃⌘L act on.
    var spaceLockInFront: (state: SpaceLock.State, standalone: Bool) {
        guard let main else { return (.off, true) }
        return (store.lockState(space: main.focusedSpaceID), main.isStandalone)
    }

    /// Whether the command `id` has to wait until the space in front is unlocked: it would put something behind the lock.
    func waitsForUnlock(_ id: String) -> Bool {
        guard SpaceLockCommand.waitForUnlock.contains(id) || LiveFolderPluginStore.shared.entry(forCommand: id) != nil,
              let main else { return false }
        return store.isLocked(space: main.focusedSpaceID)
    }

    /// Lock Space…, Lock Space Now and Unlock Space… are one command, Remove Space Lock the other (SpaceLockCommand).
    func performSpaceLock(_ id: String) {
        let lock = spaceLockInFront
        guard SpaceLockCommand.offers(id, state: lock.state, standalone: lock.standalone) else { return }
        // Held down, the key would lock the space and ask to open it at once.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        let space = store.focusedSpace
        if id == SpaceLockCommand.remove { return removeSpaceLock(space.id) }
        switch lock.state {
        case .off: lockSpace(space, over: main?.window)
        case .open: store.lock(space: space.id)
        case .locked: unlockSpace(space.id)
        }
    }

    /// Lock Space: says what it does and what it doesn't before it does it.
    func lockSpace(_ space: Space, over window: NSWindow?) {
        guard let window = window ?? main?.window else { return }
        let check = SpaceLockPrompt.check()
        guard SpaceLock.canLock(check) else {
            let noPassword = check == .noPassword
            CraLog.note("space lock: not offered, \(noPassword ? "this Mac has no password" : "macOS can't ask")")
            AppDialog(title: noPassword ? L10n.tr("Your Mac has no password.") : L10n.tr("Your Mac can’t ask for your password right now."),
                      message: noPassword
                          ? L10n.tr("A locked space opens with Touch ID or your Mac’s password. Set a password in System Settings first.")
                          : L10n.tr("A locked space opens with Touch ID or your Mac’s password. Try again later."))
                .present(over: window) { _ in }
            return
        }
        CraLog.note("space lock: asks before it locks")
        let store = self.store, id = space.id
        AppDialog(title: L10n.tr("Lock “\(space.title)”?"),
                  message: L10n.tr("Its tabs stay hidden until you use Touch ID or your Mac’s password. This hides them, it doesn’t encrypt them. Pages you visit here still show in History and in suggestions."),
                  actions: [DialogAction(L10n.tr("Lock Space")), .cancel], strong: space.title)
            .present(over: window) { response in
                if response == .alertFirstButtonReturn { store.setLocked(true, forSpace: id) }
            }
    }

    func unlockSpace(_ id: UUID, then: @escaping @MainActor () -> Void = {}) {
        guard let space = store.space(id) else { return }
        guard store.isLocked(space: id) else { return then() }
        SpaceLockPrompt.ask(L10n.tr("show the tabs in “\(space.title)”")) { [weak self] in
            self?.store.unlock(space: id)
            then()
        }
    }

    /// Remove Space Lock on a locked space asks first, after a restart too.
    func removeSpaceLock(_ id: UUID) {
        guard let space = store.space(id) else { return }
        guard store.isLocked(space: id) else { return store.setLocked(false, forSpace: id) }
        SpaceLockPrompt.ask(L10n.tr("remove the lock from “\(space.title)”")) { [weak self] in
            self?.store.setLocked(false, forSpace: id)
        }
    }

    /// The space a Little Window or a Peek was opened from, whose lock hides it too: the tab or window its link came from, else
    /// the space in use. None for a link from another app, or while that space is locked: the page isn't one of its own.
    func originSpace(space: UUID?, opener: CraBrowser?, fromTab: UUID?, fromOtherApp: Bool) -> UUID? {
        guard !fromOtherApp else { return nil }
        let openerTab = opener.flatMap { b in mainWindows.lazy.compactMap { $0.browsers.tabID(of: b) }.first }
        let origin = (fromTab ?? openerTab).flatMap { store.spaceID(ofItem: $0) }
            ?? opener.flatMap { b in littleWindows.first { $0.browser === b }?.originSpaceID }
            ?? space ?? store.focusedSpaceID(window: store.lastNormalWindowID)
        return store.isLocked(space: origin) ? nil : origin
    }
}

extension AppDelegate {
    /// `cra://debug?spaceLock=`.
    func debugSpaceLock(_ w: MainWindowController) -> String {
        let id = w.focusedSpaceID
        let state = switch store.lockState(space: id) { case .off: "without a lock"; case .open: "open"; case .locked: "locked" }
        let views = w.debugLockViews
        let little = littleWindows.filter { !$0.isPeek }
        let agents = store.allTabs().filter { store.mcpTab($0.id) != nil }.count
        return "\(store.space(id)?.title ?? "?") \(state) in front, sidebar \(views.contains { $0 !== w.lockedPage } ? "lock" : "list"), "
            + "page \(w.lockedPage.map { views.contains($0) } == true ? "lock" : "page"), pages \(w.browsers.visibleTabIDs.count), agents \(agents), "
            + "players \(w.sidebarUI.nowPlaying.shown.count), little \(little.filter { $0.window?.isVisible == true }.count) of \(little.count), "
            + "title \(w.window?.title ?? "")\(w.lockedPage.map { ", page text \($0.debugDrawsLight ? "dark" : "light")" } ?? "")"
    }
}

extension MainWindowController {
    /// The locked views on screen, in the space in front's column and on the page.
    var debugLockViews: [LockedSpaceView] {
        func walk(_ v: NSView) -> [LockedSpaceView] {
            guard !v.isHidden else { return [] }
            if let lock = v as? LockedSpaceView { return lock.visibleRect.isEmpty ? [] : [lock] }
            return v.subviews.flatMap(walk)
        }
        return (window?.contentView).map(walk) ?? []
    }

    /// A space locked: whatever of its tabs this window has on screen goes at once, not at the store's next change.
    func hideLockedTabs() {
        guard !isTornDown else { return }
        let locked = browsers.runtimes.keys.filter { store.isLocked(item: $0) }
        guard !locked.isEmpty || store.isLocked(space: focusedSpaceID) else { return refresh() }
        tabSwitcher.cancel()
        if commandBar.isOpen { commandBar.close() }
        if store.isLocked(space: focusedSpaceID) {
            toast.dismiss()
            // What a page of the space asked (a dialog, Save password?) goes unanswered, as Esc would leave it.
            for case let sheet as DialogPanel in window?.sheets ?? [] { sheet.close() }
        }
        refresh(focusPageOnSelectionChange: false)
        for id in locked {
            closeVideoSpace(ofLocked: id)
            browsers.quietForLock(id)
        }
    }
}
