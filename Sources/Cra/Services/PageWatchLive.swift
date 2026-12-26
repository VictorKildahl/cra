import AppKit

/// Notify Me as the app runs it: the real page loader, model, notifications and store behind `PageWatchService` and
/// `PageWatchNotifier`, which the harness (scripts/test-page-watch.sh) builds with its own.
extension PageWatchService {
    static let shared = PageWatchService(
        clock: LiveScheduler.shared,
        load: { url, profilePath in await PageWatchPage.load(url: url, profilePath: profilePath) },
        model: TidyTabsService.fakeModel ? .fixture : PageWatchModel.calls,
        notify: { watch, answer in PageWatchNotifier.shared.deliver(watch, answer: answer) },
        tellBroken: { watch, content in PageWatchNotifier.shared.tellBroken(watch, content: content) },
        watchAdded: { PageWatchNotifier.shared.requestPermissionIfNeeded() },
        // The cached status is what views observe; the fresh one catches Apple Intelligence turned off since.
        modelAvailable: { TidyTabsService.shared.modelAvailable && TidyTabsService.shared.currentModelAvailable },
        enabled: { (NSApp.delegate as? AppDelegate)?.store.settings.notifyMe == true },
        profilePath: { (NSApp.delegate as? AppDelegate)?.store.profilePath(profile: $0) })
}

extension PageWatchNotifier {
    fileprivate static let system = SystemPageWatchNotificationCenter.make()

    /// `cra://debug?notifications=`: the center Notify Me and Chromium's page banners share (#1310).
    static func debugSystemCenter() async -> String { await system?.debugState() ?? "no center (no app bundle)" }

    static let shared = PageWatchNotifier(center: system) { watch, content in
        (NSApp.delegate as? AppDelegate)?.showPageWatchMatch(watch, content: content)
    }
}

extension AppDelegate {
    /// At launch: the notification delegate before launch ends (a click that started Cra arrives through it), then
    /// the checks. Nothing is asked of the person here.
    func startNotifyMe() {
        let notifier = PageWatchNotifier.shared
        notifier.isHidden = { [weak self] in self?.isPageHidden($0) ?? false }
        if let system = PageWatchNotifier.system {
            system.appIsActive = { NSApp.isActive }
            system.opened = { [weak self] info in
                guard let target = PageWatchNotifier.target(of: info) else { return }
                self?.openWatchedPage(target.url, profileID: target.profileID)
            }
        }
        notifier.refreshPermission()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PageWatchNotifier.shared.refreshPermission() }
        }
        store.notifyMeChanged = { on in
            if on { PageWatchService.shared.tick() } else { PageWatchService.shared.cancelAll() }
        }
        PageWatchService.shared.start()
    }

    /// A match while Cra runs: the unread dot on the page's sidebar row, and with Cra in front a toast, which a click
    /// turns into the page.
    func showPageWatchMatch(_ watch: PageWatch, content: PageWatchNotification.Content) {
        if let tab = sidebarTab(showing: watch) { store.markUnread(tab) }
        guard !isPageHidden(watch) else { return }
        guard NSApp.isActive, let main, main.window?.isVisible == true else { return }
        main.showToast("\(content.title): \(content.body)") { [weak self] in
            self?.openWatchedPage(watch.url, profileID: watch.profileID)
        }
    }

    /// A Notify Me notification's click: the tab already showing the page in that profile comes to the front, else
    /// the page opens in a space of that profile (the one in front when it is one), as a link from another app opens
    /// in the space Air Traffic Control names. With no such space left, one is made for the profile
    /// (`PageWatchOpening`): the page never opens with another profile's cookies.
    func openWatchedPage(_ url: String, profileID: UUID?) {
        let watch = PageWatch(url: url, title: "", profileID: profileID, createdAt: store.clock.now)
        if let tab = sidebarTab(showing: watch), let space = store.spaceID(ofItem: tab) {
            let target = useNormalWindow(forSpace: space)
            store.selectTab(tab, in: space, window: target.windowID)
        } else {
            let profile = store.profile(profileID)
            let front = store.focusedSpaceID(window: useNormalWindow().windowID)
            let spaces = store.orderedSpaces.map {
                PageWatchOpening.Space(id: $0.id, profileID: store.profileID(space: $0.id), incognito: store.isIncognito(space: $0.id))
            }
            let space: UUID
            if let fitting = PageWatchOpening.space(profileID: profile?.id, front: front, spaces: spaces) {
                space = fitting
            } else {
                space = store.createSpace(title: profile?.name ?? "Default", emoji: "", focus: false).id
                store.setProfile(profile?.id, forSpace: space)
                CraLog.note("Notify Me: made a space for a watched page's profile")
            }
            let target = useNormalWindow(forSpace: space)
            store.createTab(url: url, in: space, select: true, window: target.windowID)
        }
        main.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The watched page is a locked space's (#929): its title and address go in no toast and no notification.
    func isPageHidden(_ watch: PageWatch) -> Bool {
        sidebarTab(showing: watch).map { store.isLocked(item: $0) } ?? false
    }

    /// The sidebar tab on `watch`'s page in its profile, outside incognito windows.
    private func sidebarTab(showing watch: PageWatch) -> UUID? {
        let profile = store.profile(watch.profileID)?.id
        return store.allTabs().first { item in
            guard let url = item.tab?.url, watch.isPage(url), !store.isIncognito(space: store.spaceID(ofItem: item.id)) else { return false }
            return store.profileID(item: item.id) == profile
        }?.id
    }
}
