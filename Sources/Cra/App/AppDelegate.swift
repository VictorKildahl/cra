import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    /// The store, clock and flags; built the same way by the test hosts.
    let composition = AppComposition(deferSecondaryLoad: true)
    var store: SidebarStore { composition.store }
    let bindings = KeyBindingRegistry.shared
    let favicons = FaviconCache()
    private var suggestionEngine: SuggestionEngine?
    var engine: SuggestionEngine {
        if let suggestionEngine { return suggestionEngine }
        let engine = SuggestionEngine(store: store, bindings: bindings)
        // The browser window's page in front (#1203): which engine the command bar offers to open it in.
        engine.safariEngineCommand = { [weak self] in self?.main?.safariEngineCommandTitle }
        // Its extensions, as "Extension: <name>" rows (#1580).
        engine.extensionCommands = { [weak self] in self?.main?.extensionCommandItems ?? [] }
        engine.groupMakerIcon = { [weak self] in self?.main?.keepsGroupMakerIcon($0, group: $1) ?? false }
        suggestionEngine = engine
        return engine
    }

    /// Browser windows, one per WindowSession. Closing the last one only hides it.
    private(set) var mainWindows: [MainWindowController] = []
    /// The browser window in use: the key one, or the one last key.
    var main: MainWindowController! {
        mainWindows.first { $0.windowID == store.activeWindowID } ?? mainWindows.first
    }
    let isHeadless = HeadlessLaunch.isHeadless(arguments: CommandLine.arguments)
    private var bootstrapped = false
    /// The full-screen Spaces counted at cra://debug?fullScreenSpaces=…&baseline=1 (#1238).
    var fullScreenSpacesBaseline = 0
    /// Cra's windows behind another app's while Cra comes forward for a press on Picture in Picture's window (#1882).
    private var pipActivationBehind: BrowserWindowsBehind?
    private var extensionCommandMonitor: Any?
    /// Extensions' start-up pages Cra drops (#1558), from the launch on.
    private var startUpPages: ExtensionStartUpPages?
    /// The front window's page offered to the user's iPhone through Handoff (#745).
    lazy var handoff = HandoffPublisher { [weak self] in self?.handoffPage() }
    private var pendingURLs: [String] = []
    var settingsWindow: NSWindow?
    var settingsController: SettingsWindowController?
    private var isRelaunching = false
    private lazy var extensionsMenu = ExtensionsMenu(app: self)
    lazy var extensionInstallPrompts = ExtensionInstallPrompts(clock: composition.clock)
    let passwordSavePrompts = PasswordSavePrompts()
    private lazy var debuggingPrompts = DebuggingPrompts { [weak self] in self?.windowsForQuestions() ?? [] }
    private lazy var spacesMenu = SpacesMenu(app: self)
    /// Windows as they went to the Dock, the last one minimized last (the reopen's pick, #2069).
    private let minimizedOrder = NSPointerArray.weakObjects()
    /// Arc's Little Arc windows: small, sidebar-less, disposable (see LittleWindowController).
    private(set) var littleWindows: [LittleWindowController] = [] {
        didSet { updateLittleWindowArchiveTimer() }
    }
    /// The browser window's frame when `cra://debug?toolbarDoubleClick` last looked for the toolbar's empty part (#685).
    var toolbarDoubleClickFrame: NSRect?
    /// When each Little Window was last the key window, for Arc's "Archive Little Arcs after:".
    private var littleWindowLastUsed: [ObjectIdentifier: Date] = [:]
    private var littleWindowArchiveCheck: ScheduledWork?
    /// The app in use before Cra came forward, which a Little Window opened from it goes back to (#430).
    private var frontmostApps = FrontmostAppHistory()
    /// The apps behind `frontmostApps`' ids (#2570).
    private var knownApps = FrontmostApps<NSRunningApplication>()

    /// Use Both's presses between OnPreKeyEvent and OnKeyEvent (#374).
    private var useBoth = UseBothPresses()

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) { bootstrapIfNeeded() }

    /// Settings ▸ General ▸ "Load pinned tabs when Cra opens" (#1283, not in Arc): once the windows are up, every Favorite
    /// and pinned tab loads behind the open tab in the window in front (PinnedLaunchLoad), one every 0.2 s from a second
    /// after launch, so the open tab loads first and the launch doesn't stall on making many pages at once. A tab some
    /// window has loaded by then is left alone.
    private func loadPinnedTabsAtLaunch() {
        guard store.settings.loadPinnedTabsOnLaunch else { return }
        let containers = store.orderedSpaces.flatMap { [$0.favoritesContainerID, $0.pinnedContainerID] }
        let ids = PinnedLaunchLoad.tabs(in: containers) { [store] in store.item($0) }
        CraLog.note("pinned launch load: \(ids.count) tabs")
        for (i, id) in ids.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(i) * 0.2) { [weak self] in
                guard let self, self.store.settings.loadPinnedTabsOnLaunch,
                      !self.mainWindows.contains(where: { $0.browsers.runtime(for: id) != nil }) else { return }
                self.main?.browsers.loadInBackground(id)
            }
        }
    }

    func bootstrapIfNeeded() {
        guard !bootstrapped else { return }
        bootstrapped = true
        // An installed site's app starts with no Dock icon (#2334), and headless launches stay prohibited; main.swift set it already.
        let launchPolicy = HeadlessLaunch.activationPolicyAtLaunch(
            headless: isHeadless,
            startedByAppLauncher: WebAppLaunch.startedByLauncher(arguments: CommandLine.arguments))
        inDock = launchPolicy == .regular
        store.offerSidebarRecovery {
            guard inDock else { return false }
            let dialog = AppDialog(
                title: L10n.tr("Restore your sidebar?"),
                message: L10n.tr("Cra couldn’t read your spaces and tabs. You can restore the previous backup or start fresh. The backup will be kept either way."),
                actions: [DialogAction(L10n.tr("Restore")), DialogAction(L10n.tr("Start Fresh"), role: .cancel)],
                icon: .application)
            dialog.prepareWindow().centerOnTestScreen()
            return dialog.runModal(over: nil) == .alertFirstButtonReturn
        }
        switch launchPolicy {
        case .regular: NSApp.setActivationPolicy(.regular)
        case .accessory: NSApp.setActivationPolicy(.accessory)
        case .prohibited: NSApp.setActivationPolicy(.prohibited)
        }
        // A crash on an Objective-C exception names it in the report: macOS 27 drops it from views that throw in
        // layout (crash-window-layout-exception).
        if !craInstallExceptionDiagnostics() { CraLog.note("crash reports: AppKit's _crashOnException: changed, exceptions go unnamed") }
        // Before any window docks: window managers see one Cra window, not its page and panels (#391).
        DockedWindowAccessibility.install()
        DockedWindowAccessibility.focusedWindowOverride = { PictureInPictureChrome.shared.focusedWindowForAccessibility }
        // Before Chromium opens a window: AeroSpace sorts a window once, when it first sees it.
        PictureInPictureAccessibility.install()
        SystemAppearance.shared.start()
        PageCaptures.isExternalWebView = { $0 is WebKitBrowser }
        PageCaptures.isWindowParked = { ($0 as? LittleWindow)?.isParked == true }
        PageCaptures.resolveHostView = { browser in
            guard let host = browser.hostWindow else { return browser.containerView }
            if EmbeddedPages.isHost(host) { return EmbeddedPages.pageViews(of: host)?.last }
            return host.contentView
        }
        PointerHover.ignoreRealPointerEventsInTests()
        PowerSource.shared.start()
        ReduceTransparency.shared.start()
        DocumentPictureInPictureSpring.shared.start()
        // Take focus for PiP on an ordinary desktop only if Mission Control is already
        // configured not to switch Spaces on activation. Keep #1275's full-screen protection.
        PictureInPictureChrome.shared.desktopActivationBlocked = { [unowned self] leftButton in
            let elsewhere = mainWindows.filter { $0.window.map { $0.isVisible && !$0.isOnActiveSpace } ?? false }
            let fullscreen = elsewhere.contains {
                $0.window?.styleMask.contains(.fullScreen) == true || store.window($0.windowID).fullScreen
            }
            let globalSettings = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
            let switchesSpace = globalSettings?["AppleSpacesSwitchOnActivate"] as? Bool
            return PictureInPictureFront.preventsPiPActivation(hasWindowOnAnotherSpace: !elsewhere.isEmpty,
                                                               hasFullscreenWindowOnAnotherSpace: fullscreen,
                                                               switchesSpaceOnActivation: switchesSpace,
                                                               leftButton: leftButton)
        }
        // Coming forward for a press on Picture in Picture's window (#741), AppKit raised a browser window over the app
        // the user was in for a moment, even one that couldn't take the keyboard (Victor, 24 Nov 2026), and with those
        // out of the way Settings, to stay (#1411): every window of Cra's behind another app's goes back where it was as
        // the activation lands, and meanwhile none takes the keyboard or main. They stay on screen (#1882): taken out of
        // sight while the activation landed, the part of a browser window the other app didn't cover went away.
        PictureInPictureChrome.shared.windowsComingForward = { [unowned self] in
            // A second press before the first has landed picks its windows afresh: held back, none would count.
            CraWindow.stayBehindWhileComingForward = false
            let behind = BrowserWindowsBehind(comingForward: NSApp.windows, stack: StackedWindow.onScreen(),
                                              displays: MainWindowController.activeDisplayBounds())
            CraLog.note("pip: behind while Cra comes forward: \(behind.names)")
            CraWindow.stayBehindWhileComingForward = true
            pipActivationBehind = behind
            // `last` comes at once for a test copy behind the user's apps (HitchMonitor.background), which never takes the
            // front: it says it would, and its windows are let go.
            return { last in
                // Still in front for the window only: a click in one of them meanwhile brought it forward to stay.
                if PictureInPictureChrome.shared.isInFrontForWindow { behind.keepBehind() }
                if last { CraWindow.stayBehindWhileComingForward = false; self.pipActivationBehind = nil }
            }
        }
        PictureInPictureChrome.shared.tucksAway = { [unowned self] in store.settings.pictureInPictureTucksAway }
        PictureInPictureChrome.shared.windowsTakeKeysAgain = { CraWindow.stayBehindWhileComingForward = false }
        // macOS calls a window visible as a swipe to its Space starts, when it is still off the displays: a slow swipe
        // can outlast the second look, so the windows look once more when the swipe has ended (#2394).
        PictureInPictureChrome.shared.spaceChanged = { [unowned self] in mainWindows.forEach { $0.comeHomeIfBackInSight() } }
        installURLEventHandler()
        observeFrontmostApp()
        PerfEngine.install(app: self)
        CrashedPageView.install()
        LiveCalendarClient.shared.windowSeen = { [weak self] in
            self?.mainWindows.contains { $0.window?.occlusionState.contains(.visible) == true } ?? false
        }
        // The same favorites can appear in several windows and spaces, including spaces with no grid on screen.
        LiveCalendarClient.shared.favoriteKeys = { [store] in
            guard store.settings.liveCalendar else { return [] }
            var containers = Set<UUID>(), keys = Set<String>()
            for space in store.spaces.values where containers.insert(space.favoritesContainerID).inserted {
                for item in store.favoriteTabs(in: space) {
                    guard let url = item.tab?.url, let embed = CalendarPreview.embedURL(for: url) else { continue }
                    keys.insert(LiveCalendarClient.key(embed, store.profilePath(item: item.id)))
                }
            }
            return keys
        }
        HiddenPage.onClose = { [weak self] in
            self?.mainWindows
                .first { $0.browsers.runtimes.values.contains { $0.browser.isCreated && !$0.browser.isClosed } }?
                .browsers.scheduleMemoryReclaim()
        }
        CraEngineRuntime.setChromeHosting(store.settings.chromeEngine)
        // PageScript's scripts, with the filter lists' scriptlets as the last run left them (#845).
        FilterPageScripts.install(table: nil, inChromium: store.settings.adBlocker.blocker(on: .chromium) == .cra)
        // WebKit pages' ad blocking, as the last run compiled it, until the lists are read again.
        WebKitContentBlocking.shared.restore()
        startContentBlocking()
        observeGlobalShortcut()
        observeMenuBarMode()
        SoftwareUpdater.shared.prepareLaunchFlags()
        buildMenus()
        store.duplicatePage = { [unowned self] source, copy in
            for window in self.mainWindows {
                guard let manager = window.browsers, let page = manager.runtime(for: source), !page.discarded else { continue }
                // Older frameworks and non-Chromium pages retain URL-only duplication.
                guard page.browser.isMember(of: CraBrowser.self),
                      page.browser.responds(to: NSSelectorFromString("initWithFrame:url:delegate:incognito:profilePath:duplicating:"))
                else { return }
                manager.duplicatePage(page.browser, into: copy)
                return
            }
        }
        store.hasPage = { [unowned self] in self.runtime(for: $0).map { !$0.discarded } ?? false }
        store.tabPinned = { [unowned self] in TidyTitlesService.shared.tabPinned($0, store: self.store) }
        // The commands of Open folders on cards and their keys only while cards are on (⌥⌘T goes to the page with them off).
        bindings.offers = { [unowned self] in TabGroupEdits.offers(action: $0, cards: self.store.settings.folderCards) }
        bindings.textFieldHasKey = { [weak self] event in
            guard let self, let window = event.overlayOrWindow ?? NSApp.keyWindow else { return false }
            return window === self.main?.openCommandPanel || self.textFieldHasKey(in: window)
        }
        bindings.canSwitchToTab = { [weak self] id in
            guard let self, let main = self.main, !main.isStandalone, self.keyLittleWindow == nil,
                  let item = self.store.item(id), PinnedTabShortcut.accepts(item), self.store.isPinned(id), !self.store.isLocked(item: id),
                  let space = self.store.spaceID(ofItem: id, window: main.windowID),
                  self.store.space(space) != nil, !self.store.isStandalone(space: space) else { return false }
            return true
        }
        bindings.shortcutContext = { [unowned self] event in self.sharedShortcutContext(for: event) }
        // On the next turn: the incognito window's own caller may still bring itself forward (#412).
        store.pageLeftIncognito = { [unowned self] id in
            DispatchQueue.main.async {
                let normal = self.mainWindows.first { $0.windowID == id } ?? self.useNormalWindow()
                self.store.activeWindowID = normal.windowID
                normal.showWindow(nil)
            }
        }
        store.tidyDownloadsChanged = { enabled in if !enabled { TidyDownloadsService.shared.cancelAll() } }
        TidyTabsService.shared.downloadsUnavailable = { TidyDownloadsService.shared.cancelAll() }
        store.tidyTabsChanged = { [unowned self] enabled in if !enabled { TidyTabsService.shared.cancelAll(store: self.store) } }
        store.tidyTabsSpaceRemoved = { [unowned self] in TidyTabsService.shared.cancel($0, store: self.store) }
        LinkSummaryPreviewController.shared.bindEligibility(to: store)
        store.tidyTabTitlesChanged = { enabled in if !enabled { TidyTitlesService.shared.cancelAll() } }
        TidyTabsService.shared.titlesUnavailable = {
            TidyTitlesService.shared.cancelAll()
            TidyGroupNamesService.shared.cancelAll()
            GroupAutoColorService.shared.cancelAll()
        }
        TidyTabsService.shared.notifyMeUnavailable = { PageWatchService.shared.cancelAll() }
        // Max ▸ Tidy Group Names: a ⌘-click link group named from its tabs (LinkGroupNames).
        store.linkGroupChanged = { [unowned self] in TidyGroupNamesService.shared.groupChanged($0, store: self.store) }
        store.tidyGroupNamesChanged = { enabled in if !enabled { TidyGroupNamesService.shared.cancelAll() } }
        // Max ▸ Add color to new tab groups looks at the groups after every change to the sidebar or the settings, and
        // when a tab goes to another site; this first look only takes note of the groups there are (GroupAutoColor).
        let groupAutoColor = { [unowned self] in
            GroupAutoColorService.shared.sidebarChanged(store: self.store, favicons: self.favicons,
                                                        runtime: { [unowned self] in self.runtime(for: $0) })
        }
        store.onChange.append(groupAutoColor)
        groupAutoColor()
        // Max ▸ Add emoji to new tab groups looks at the groups at the same times, and its first look only takes note too
        // (GroupEmoji).
        let groupEmoji = { [unowned self] in GroupEmojiService.shared.sidebarChanged(store: self.store, favicons: self.favicons) }
        store.onChange.append(groupEmoji)
        groupEmoji()
        store.tabChangedSite = { _ in groupAutoColor(); groupEmoji() }
        // A tip takes the tones of the space its browser window is in (the sidebar may be a
        // floating panel, a child of that window).
        ArcTooltipController.shared.tones = { [unowned self] window in
            var w: NSWindow? = window
            while let x = w {
                // In the browser's appearance (View ▸ Appearance, or the Mac's), not the theme's: light in Light (#1100).
                if let m = mainWindows.first(where: { $0.window === x }) {
                    let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    return TooltipTones(theme: m.focusedSpace.theme, darkAppearance: dark)
                }
                w = x.parent
            }
            return nil
        }
        // The Boost editor's All Boosts…: Library ▸ Boosts.
        NotificationCenter.default.addObserver(forName: .craShowBoostsLibrary, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.main.showLibrary(.boosts) }
        }
        NotificationCenter.default.addObserver(forName: .craKeyBindingsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.buildMenus() }
        }
        // Arc's "When opening Arc, restore windows from previous session", off: one window comes back.
        if !store.settings.restoreWindows { store.keepOnlyActiveWindow() }
        // Settings ▸ Advanced "When opening Cra, start on a new tab": the window in front opens on
        // no tab, before any window is made, so the last page isn't loaded only to be hidden.
        // A link that starts Cra arrives before this (application(_:open:)), into pendingURLs.
        // NSApplicationLaunchIsDefaultLaunchKey isn't used: it is false for any start without
        // LaunchServices, a plain one too.
        let launch = LaunchStart.launch(firstRun: needsOnboarding, automaticUpdate: SoftwareUpdater.shared.launchedByAutoUpdate,
                                        withLinks: !pendingURLs.isEmpty,
                                        byWebApp: WebAppLaunch.startedByLauncher(arguments: CommandLine.arguments),
                                        headless: isHeadless)
        // A web app's launcher started Cra to run its app (#2072): only the app's window comes up, as with Safari's and
        // Chrome's web apps. The browser windows wait, hidden, until Cra is asked for (showWindowsHeldBack). Headless
        // launches keep no windows either, without using the web-app wait timer.
        windowsHeldBack = LaunchStart.waitsForWebApp(launch)
        // A launcher's start that shows windows after all (onboarding, a link with it) is in the Dock as any start.
        if LaunchStart.showsBrowserWindows(launch) { leaveMenuBarForWindow() }
        if HeadlessLaunch.enablesDesktopServices(headless: isHeadless) {
            // The apps open, so a quit leaves them running and Cra goes once the last one closes (#2334).
            InstalledAppLaunchers.shared.changed = { [weak self] count in self?.appLaunchersChanged(count) }
            InstalledAppLaunchers.shared.start()
        }
        // The launcher that started Cra ended before Cra could see it (its app quit at once): nothing would show Cra or
        // end it (#2334).
        if windowsHeldBack {
            DispatchQueue.main.asyncAfter(deadline: .now() + WebAppLaunch.waitForItsApp) { [weak self] in
                self?.quitIfOnlyForApps("no app opened after its launcher started Cra")
            }
        }
        WebKitBrowser.configureLaunchMediaGuard(for: launch)
        let startOnNewTab = LaunchStart.startsOnNewTab(enabled: store.settings.startOnNewTab, launch: launch)
        CraLog.note("launch: \(launch)\(startOnNewTab ? ", on a new tab" : "")")
        if startOnNewTab { store.selectTab(nil, window: store.activeWindowID) }
        if startOnNewTab { logWhatEndsTheNewTabStart() }
        // Before any page is made: an easel's tab opens its canvas.
        EaselBrowser.register()
        CaptureOverlay.easels = { EaselFiles.all().map { CaptureMenuLayout.Destination(id: $0.id, title: $0.title) } }
        CaptureEditors.make = { frame, image in CaptureEditorView(frame: frame, image: image) }
        EaselBrowser.registerServices(self)
        // Arc's Boosts: each page on a boosted site gets its boosts; an edit shows at once.
        BrowserManager.boostFor = { [store] url, engineTints in
            guard store.settings.boostsEnabled else { return nil }
            return Boost.onPage(at: url, from: BoostStore.shared.boosts, previewing: BoostStore.shared.previewing, engineTints: engineTints)
        }
        BrowserManager.boostSizeFor = { [store] url in
            guard store.settings.boostsEnabled else { return nil }
            return BoostZooms.size(of: Boost.showing(on: url, from: BoostStore.shared.boosts, previewing: BoostStore.shared.previewing))
        }
        // Capture Full Page in Safari's engine lays the stylesheet's filter over a WebKit PDF that left it out (#1857).
        WebKitBrowser.boostFilter = { [store] url in
            guard store.settings.boostsEnabled else { return nil }
            // The last boost with a filter wins, as its `html` rule does in the stylesheet.
            return Boost.showing(on: url.absoluteString, from: BoostStore.shared.boosts, previewing: BoostStore.shared.previewing)
                .compactMap { $0.filterMatrix(engineTints: false) }.last
        }
        BoostStore.changed = { [weak self] host, scripts in
            for m in self?.mainWindows ?? [] { m.browsers.reapplyBoosts(host: host, scripts: scripts) }
            for l in self?.littleWindows ?? [] { l.reapplyBoost(host: host, scripts: scripts) }
        }
        // A window quit in full screen goes back there before it is on screen, as ⌘N's new window does (#1318). Shown
        // windowed first, it got a Space of its own on macOS 27 that the entry then left behind: a black "Cra" in Mission
        // Control for each such window, every launch (#1467).
        mainWindows = store.prefs.windows.map { MainWindowController(app: self, session: $0, restoring: !needsOnboarding && !isHeadless) }
        followKeyWindow()
        observeFlippingRows()
        observeUpdateNotice()
        // First launch: the default browser step and the import are the onboarding and
        // the browser window appears once they are done (Dia does the same).
        if needsOnboarding {
            isOnboarding = true
            main.showImport(firstRun: true)
        } else if isHeadless {
            CraLog.note("launch: headless mode, skipping browser windows")
        } else if windowsHeldBack {
            // Hidden, as the launcher starts Cra (NSWorkspace's hides) and as `open -j` would: a window that a page
            // orders in on the way (its Chrome window attached to the browser window) stays off screen too.
            if !NSApp.isHidden { NSApp.hide(nil) }
            CraLog.note("launch: a web app's launcher started Cra, browser windows wait until Cra is opened")
        } else {
            presentLaunchWindows()
            // As ⌘T: the command bar makes the new tab, Esc leaves the window empty.
            if startOnNewTab { DispatchQueue.main.async { [weak self] in self?.main.openCommandBar(.newTab) } }
        }
        if HeadlessLaunch.enablesDesktopServices(headless: isHeadless) {
            installKeyFallbackMonitor()
            installSideButtonKeyMonitor()
            handoff.start()
        }
        installCommandFileWatcher()
        MCPServer.shared.start(app: self)
        composition.startPeriodicWork(autoArchived: { [weak self] in self?.noteAutoArchived($0) }) { [weak self] in self?.sleepIdleTabs() }
        composition.sync.keybindingsChanged = { [weak self] in self?.bindings.reloadOverrides() }
        composition.sync.changeOpenEasel = { EaselFiles.changeOpen($0, $1) }
        composition.sync.easelsChanged = { [weak self] removed in
            EaselFiles.synced()
            guard let self else { return }
            for id in removed { self.closeEasel(id) { self.main?.closeTab($0) } }
        }
        // Sync through CloudKit records (#1670): when Settings ▸ Sync ▸ "Sync through CloudKit" (or CRA_SYNC_CLOUDKIT=1)
        // asks for it, and only in a build signed for CloudKit (CloudKitSyncTransport.isEnabled, CloudKitSwitch).
        // A test copy's zone (CRA_SYNC_CLOUDKIT_ZONE), or CraSync when it isn't set. One that isn't a test zone's name gets no
        // transport and no sync at all (CloudSyncZone.Setting.invalid), never CraSync.
        let zoneSetting = CloudSyncZone.from(environment: ProcessInfo.processInfo.environment)
        switch zoneSetting {
        case .standard: break
        case .test(let zone): CraLog.note("sync: \(CloudSyncZone.environmentKey) test zone=\(zone.name)")
        case .invalid(let value): CraLog.note("sync: zone=invalid, Sync with iCloud stays off: \(CloudSyncZone.invalidLine(value))")
        }
        composition.sync.offerCloudKit(signed: CloudKitSyncTransport.isEnabled) {
            guard let zone = zoneSetting.zone, let transport = CloudKitSyncTransport(zone: zone) else { return nil }
            return CloudSyncMirror(folder: AppPaths.file(CloudSync.mirrorFolderName), transport: transport)
        }
        composition.sync.registerForPush = { NSApp.registerForRemoteNotifications() }
        // Opened at login, Cra starts behind other apps and never resigns: the poller starts at that pace (#2224).
        composition.sync.appBecame(active: NSApp.isActive)
        composition.sync.secondsSinceInput = {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        }
        if HeadlessLaunch.enablesDesktopServices(headless: isHeadless) {
            SharingService.shared.start(store: store, clock: composition.clock)
        }
        observeSystemWake()
        startSpaceLocks()
        observeMemoryPressure()
        logSidebarProblems()
        // Max ▸ Notify Me: watched pages checked in the background, whether or not Cra is in front.
        if HeadlessLaunch.enablesDesktopServices(headless: isHeadless) { startNotifyMe() }
        // What shows nothing at launch starts on the main thread's next turn, so it doesn't hold up the first window.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if HeadlessLaunch.enablesDesktopServices(headless: self.isHeadless) {
                ChromiumDockTile.install()
                SoftwareUpdater.shared.start(app: self)
                ScreenshotWatcher.shared.start(store: self.store)
                DownloadsFolderWatcher.shared.start(store: self.store)
            }
            let mirror = SidebarBookmarksMirror(store: self.store)
            self.bookmarksMirror = mirror
            if self.bookmarksEngineReady { mirror.engineReady() }
            LiveFolderManager.shared.start(store: self.store)
            self.store.whenSecondaryLoaded { [weak self] in
                guard let self else { return }
                // Saved page histories of tabs that are gone (PageHistory, #273).
                PageHistoryStore.shared.prune(keeping: self.store.pageHistoriesKept)
                // Icon files nothing shows any more, once the launch has settled.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    guard let refs = self?.store.faviconReferences() else { return }
                    DispatchQueue.global(qos: .utility).async {
                        FaviconCache.pruneDisk(keepingKeys: SidebarStore.faviconKeys(refs))
                    }
                }
                self.store.attributeHistoryProfiles()
                self.composition.sync.start()
            }
        }
        // An import's whole history goes into the profiles' Chromium history in the background (#1726); what a quit
        // cut short goes on once the launch has settled.
        SidebarStore.wholeHistory.engine = { file, query, profilePath, done in
            CraEngineRuntime.importHistory(from: file.path, query: query, profilePath: profilePath) { added in done(added) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.store.takeWholeHistory(atLaunch: true) }
        // A restart into an update while the user was away leaves the front app alone, and a Cra an agent's bridge
        // opened stays hidden (MCPAgentLaunch.activatesAtLaunch, #1570).
        if isHeadless {
            CraLog.note("launch: headless mode, staying in the background")
        } else if windowsHeldBack {
            CraLog.note("launch: opened for a web app, left hidden in the background")
        } else if MCPAgentLaunch.activatesAtLaunch(environment: ProcessInfo.processInfo.environment, measured: HitchMonitor.background,
                                                   autoUpdate: SoftwareUpdater.shared.launchedByAutoUpdate, headless: isHeadless) {
            NSApp.activate(ignoringOtherApps: true)
        } else if ProcessInfo.processInfo.environment[MCPAgentLaunch.environmentKey] == "1" {
            CraLog.note("launch: opened by an agent, left hidden in the background")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.installURLEventHandler() }
        // The Site Control Center's Share would otherwise pay for finding the share extensions.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            SharePicker.warmUp()
            guard let self else { return }
            let spaces = Array(self.store.spaces.values)
            DispatchQueue.global(qos: .utility).async {
                HomeBackgroundFiles.removeUnused(spaces: spaces)
            }
        }
        // Extension welcome pages and chrome.tabs.create land in Cra, not in a Chrome window.
        // --load-extension extensions count as freshly installed each time a profile loads them, so their
        // onInstalled welcome pages come back: in a profile's first 10 s, from its own load (#1558), drop them
        // unless an extension is new since the last launch (then open each page once). ExtensionStartUpPages.
        let launchedAt = Date()
        let welcomedFile = AppPaths.file("extensions-welcomed.json")
        let welcomed = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: welcomedFile))) ?? [])
        let installed = ExtensionStore.shared.entries.map(\.extensionID)
        let installedSet = Set(installed)
        let hasNewExtension = !installedSet.isSubset(of: welcomed)
        if installedSet != welcomed || !FileManager.default.fileExists(atPath: welcomedFile.path) {
            try? JSONEncoder().encode(installedSet.sorted()).write(to: welcomedFile, options: .atomic)
        }
        startUpPages = ExtensionStartUpPages(launchedAt: launchedAt, hasNewExtension: hasNewExtension)
        ProfileLoads.add { [weak self] path in
            self?.startUpPages?.profileLoaded((path as NSString).lastPathComponent, at: Date())
        }
        DownloadDestinations.install(store: store)
        AppLinkPrompt.install()
        CraBrowser.installViewSourceHandler()
        let dropsStartUpPage = { [weak self] (url: String, profile: String?) -> Bool in
            guard let self, HeadlessLaunch.dropsExtensionStartUpPages(headless: self.isHeadless),
                  let pages = self.startUpPages,
                  pages.drops(profile: profile, at: Date(), alreadyOpen: self.store.allTabs().contains(where: { $0.tab?.url == url })) else { return false }
            NSLog("Cra: dropped start-up page from an extension (%@): %@", profile ?? "off the record", url)
            return true
        }
        PageWindowStart.install()
        PageHostWindows.install()
        // A click on a page while another app is in front only brings Cra forward, as in Arc (#947).
        PageFirstClickPatch.install()
        // macOS's one-time-code AutoFill bubble lands at the page's field, beside the sidebar (#2219).
        OneTimeCodeAutoFillAnchor.install()
        // A link from a site installed as an app (#470) leaves it as one from any other app does (Air Traffic Control).
        InstalledApps.store = { [weak self] in self?.store }
        InstalledApps.installLinkHandler(settings: { [weak self] in self?.store.settings ?? AppSettings() }) { [weak self] url in
            self?.openExternalURL(url)
        }
        CraEngineRuntime.setStrayPageHandler { [weak self] url, profile in
            Task { @MainActor in
                guard let self, !self.isHeadless, !dropsStartUpPage(url, profile) else { return }
                switch StrayPagePlacement.place(profile: profile) {
                case .incognitoWindow:
                    // Off the record (a ⇧-clicked link in an incognito window): it stays in incognito (#907).
                    guard !url.lowercased().hasPrefix("cra:") else { return }
                    CraLog.note("stray page from incognito: new incognito window")
                    _ = self.openNewWindow(incognito: true, url: url)
                case .tab(let profile):
                    // The window in use, and a space on the profile whose extension asked (#107).
                    let window = self.useNormalWindow()
                    let opened = self.openExtensionPage(url, window: window.windowID, profile: profile, askedByCra: false)
                    if opened?.forward != false { window.showWindow(nil) }
                }
            }
        }
        // chrome.tabs.create: the page Chromium made becomes the new tab's, so the id the
        // extension got back is the tab that loads (#292). Declined (a dropped start-up page, an
        // options page already open), it goes to Chrome's window and the stray page handler.
        CraEngineRuntime.setExtensionTabHandler { [weak self] url, profile, background, opener in
            MainActor.assumeIsolated { () -> CraBrowser? in
                // A cra: address never opens from a page or an extension, as BrowserManager drops page popups to one.
                guard let self, !url.lowercased().hasPrefix("cra:") else { return nil }
                if self.isHeadless {
                    let window = self.headlessHostWindow(offTheRecord: profile == nil, opener: opener)
                    let tab = self.store.createTab(url: url, select: false, window: window.windowID)
                    return window.browsers.makePopupHost(for: tab.id, opener: opener)
                }
                guard !dropsStartUpPage(url, profile) else { return nil }
                // Off the record (an extension allowed in incognito opening a tab from an incognito window): it stays in
                // incognito, as in Chrome (#1066).
                let openerWindow = opener.flatMap { o in self.mainWindows.first { $0.browsers.tabID(of: o) != nil } }
                let incognito = NSApp.orderedWindows.compactMap { w in self.mainWindows.first { $0.window === w && $0.isIncognito } }
                let opened: (tab: UUID, window: UUID, forward: Bool)?
                switch ExtensionTabWindow.place(offTheRecord: profile == nil, openerWindow: openerWindow.map { ($0.windowID, $0.isIncognito) },
                                                incognitoWindows: incognito.map(\.windowID)) {
                case .normal:
                    let window = self.useNormalWindow()
                    // From a container's tab (1Password's open-and-fill on it): the page opens in that container, a tab
                    // of its own that loads it in the container's folder. Chrome's page, made in the space's profile with
                    // its sign-ins, goes (TabContainerRule.forExtensionTab).
                    let inUse = self.store.selectedTabID(window: window.windowID).map {
                        (container: self.store.container(ofItem: $0)?.id, profile: self.store.profileDirectoryName(item: $0))
                    }
                    if let container = TabContainerRule.forExtensionTab(extensionProfile: profile, inUse: inUse, in: self.store.tabContainers) {
                        let tab = self.store.createTab(url: url, select: !background, window: window.windowID, container: container)
                        // An extension running in the container itself made the page in its folder: the tab keeps it, and
                        // the extension its tab id (#292). One of the space's profile made it there: it goes, and the tab
                        // loads the address in the container.
                        if self.store.container(container)?.directoryName == profile {
                            CraLog.note("extension tab in a container: stays in it")
                            opened = (tab.id, window.windowID, true)
                        } else {
                            CraLog.note("extension tab from a container's tab: opens in the container")
                            if !background {
                                window.browsers.show(tab.id, focus: true)
                                window.showWindow(nil)
                            }
                            return nil
                        }
                    } else {
                        opened = self.openExtensionPage(url, window: window.windowID, profile: profile, select: !background,
                                                        askedByCra: false)
                    }
                case .incognito(let id):
                    CraLog.note("extension tab off the record: its incognito window")
                    opened = (self.store.createTab(url: url, select: !background, window: id).id, id, true)
                case .newIncognito:
                    CraLog.note("extension tab off the record: a new incognito window")
                    let c = self.openNewWindow(incognito: true)
                    opened = (self.store.createTab(url: url, select: true, window: c.windowID).id, c.windowID, true)
                }
                guard let opened, let controller = self.mainWindows.first(where: { $0.windowID == opened.window }) else { return nil }
                let host = controller.browsers.makePopupHost(for: opened.tab, opener: opener)
                if !background && opened.forward {
                    controller.browsers.show(opened.tab, focus: true)
                    controller.showWindow(nil)
                    // Chromium's hidden window doesn't bring Cra forward for it (#2714).
                    if TabActivationRaise.newTabBringsCraForward(behind: background, appActive: NSApp.isActive, openedByAgent: false,
                                                                 headless: self.isHeadless) {
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                return host
            }
        }
        // chrome.tabs.group: an extension's group shows as a group in Today on Open folders on cards (EngineTabGroups).
        EngineTabGroups.shared.install(store: store, tabID: { [weak self] page in
            self?.mainWindows.lazy.compactMap { $0.browsers.tabID(of: page) }.first
        }, page: { [weak self] in self?.runtime(for: $0)?.browser })
        CraEngineRuntime.setRelaunchHandler { [weak self] urls in
            Task { @MainActor in
                guard let self, !self.isHeadless else { return }
                // Each URL decides what to raise: a Little Window keeps the main
                // window where it is (Arc), cra://action/… keeps the key window.
                if urls.isEmpty {
                    self.showWindowsHeldBack("opened again")
                    self.main.showWindow(nil)
                    NSApp.activate(ignoringOtherApps: true)
                }
                for u in urls { self.openExternalURL(u) }
            }
        }
        if HeadlessLaunch.enablesDesktopServices(headless: isHeadless) { watchGraphicsFallback() }
        let urls = pendingURLs
        pendingURLs = []
        if !isHeadless {
            for u in urls { openExternalURL(u) }
        }
        Perf.phase("windowsShown")
    }

    /// The browser windows as a launch brings them up: the window in use last in front; a background test copy orders
    /// them straight to the back in front-to-back order, so the first stays above the rest without flashing over other
    /// apps.
    private func presentLaunchWindows() {
        for step in TestScreen.launchPresentation(windowCount: mainWindows.count, background: HitchMonitor.background) {
            mainWindows[step.index].showWindow(step.presentation)
        }
        // Before they go back into full screen, which the shimmer leaves alone.
        let fullScreen = mainWindows.map { store.window($0.windowID).fullScreen }
        for w in mainWindows { w.enterSavedFullScreen() }
        loadPinnedTabsAtLaunch()
        // Arc's shimmer up each window as it starts (#2207), from the windows' first frames.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for (i, w) in mainWindows.enumerated() {
                guard let window = w.window, LaunchShimmer.plays(launching: true, onboarding: isOnboarding,
                    enteringFullScreen: i < fullScreen.count && fullScreen[i], reduceMotion: ReduceMotion.isOn,
                    showLaunchAnimation: store.settings.showLaunchAnimation) else { continue }
                LaunchShimmerPanel.play(over: window, name: "main\(i)")
            }
        }
    }

    /// The browser windows a web app's launch held back (#2072), until Cra itself is asked for.
    private(set) var windowsHeldBack = false

    /// Cra is asked for after a web app's launcher started it (its Dock icon clicked, ⌘⇥ to it, `open -a Cra`): the
    /// browser windows that launch held back come up as any launch's would.
    func showWindowsHeldBack(_ why: String) {
        guard windowsHeldBack else { return }
        windowsHeldBack = false
        CraLog.note("launch: browser windows held back for a web app come up (\(why))")
        // Started with no Dock icon (#2334): it comes back with the windows.
        leaveMenuBarForWindow()
        if NSApp.isHidden { NSApp.unhide(nil) }
        presentLaunchWindows()
        // Their pages and panels waited for them to show (ChildWindowRaise).
        for w in mainWindows { w.browserManagerPageWindowsChanged(focus: false) }
    }

    /// Cra hidden since a web app's launch comes back (its Dock icon, ⌘⇥ to it): so do its browser windows. Started with
    /// no Dock icon (#2334) nobody can ask for it that way: macOS unhid it (as it finished launching, another app's Show
    /// All), and it hides again.
    func applicationDidUnhide(_ notification: Notification) {
        guard windowsHeldBack else { return }
        if WebAppLaunch.unhidingShowsBrowser(hasDockIcon: inDock) { return showWindowsHeldBack("unhidden") }
        if NSApp.activationPolicy() == .regular { NSApp.setActivationPolicy(.accessory) }
        CraLog.note("launch: unhidden with no Dock icon, hidden again")
        NSApp.hide(nil)
    }

    /// A fresh install runs Dia's onboarding (cover, default browser, privacy,
    /// import, pinned tabs, personalization, outro).
    /// This launch shows the onboarding, until it ends: the sidebar's sharing card waits.
    private(set) var isOnboarding = false

    var needsOnboarding: Bool {
        HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: store.settings.hasSeenImportPrompt,
                                       tabCount: store.allTabs().count,
                                       arguments: CommandLine.arguments)
    }

    /// End of the import flow. Onboarding counts as done only here, so quitting halfway
    /// shows it again on the next launch.
    func importFinished(_ outcome: ImportOutcome, firstRun: Bool) {
        if firstRun {
            isOnboarding = false
            store.settings.hasSeenImportPrompt = true
        }
        if let id = outcome.focusSpaceID { store.focusSpace(id) }
        // Chromium reads --load-extension only at start-up, and imported passwords
        // and cookies go into its databases before it starts (CredentialImport).
        if outcome.needsRelaunch { relaunch(); return }
        main.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Saves, quits and starts again once this process is gone (Chromium's profile is
    /// single-instance). A CRA_DATA_DIR instance is re-executed directly so it keeps
    /// its environment; an installed one goes through LaunchServices.
    /// `arguments` go on the new Cra's command line (cra://debug?relaunch=webApp: those a web app's launcher starts it with).
    func relaunch(arguments: [String] = []) {
        store.saveAll()
        let custom = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] != nil
        let target = custom ? (Bundle.main.executablePath ?? "") : Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        let start = custom ? "exec \"$2\"" : "exec /usr/bin/open \"$2\"" + (arguments.isEmpty ? "" : " --args")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; sleep 0.3; " + start + " \"${@:3}\"",
                       "cra-relaunch", String(ProcessInfo.processInfo.processIdentifier), target] + arguments
        // The copy that comes back is the user's, even when an agent's bridge opened this one (MCPAgentLaunch).
        p.environment = MCPAgentLaunch.relaunchEnvironment(ProcessInfo.processInfo.environment)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { main.showWindow(nil); return }
        isRelaunching = true
        NSApp.terminate(nil)
    }

    /// The window material and editor controls can change in the same frame.
    /// Chromium still receives its preference through the observer; updating all
    /// its pages must not hold up the chrome on the first frame of an editor press.
    func stageWebsiteAppearanceChrome(_ appearance: WebsiteAppearance) {
        SystemAppearance.shared.setForced(appearance.forcesDark)
        let native = appearance.forcesDark.flatMap { NSAppearance(named: $0 ? .darkAqua : .aqua) }
        if NSApp.appearance?.name != native?.name { NSApp.appearance = native }
    }

    /// Third-party ad and tracker blocking (Settings > Privacy, Dia's onboarding
    /// checkbox). The bundled list (resources/blocklist) and the lists added in Settings (#507)
    /// are read off the main thread; the switch and the lists follow the settings live, no restart.
    private func startContentBlocking() {
        ChromiumFilterLists.wakeBrowsersProvider = { [weak self] in
            guard let self else { return [] }
            var browsers: [CraBrowser] = []
            for window in self.mainWindows { browsers.append(contentsOf: window.browsers.runtimes.values.map(\.browser)) }
            for little in self.littleWindows { if let b = little.browser { browsers.append(b) } }
            browsers.append(contentsOf: SparePages.shared.allSpares)
            return browsers
        }
        observeContentBlocking()
        observeChanges(of: { [store] in store.settings.customBlocklists }) { [composition] in
            BlockLists.shared.set(addresses: $0, clock: composition.clock)
        }
        BlockLists.shared.hidingChanged = { [weak self] in
            for window in self?.mainWindows ?? [] { window.browsers.refreshElementHiding() }
            for little in self?.littleWindows ?? [] { little.refreshElementHiding() }
        }
        BlockLists.shared.onPublished = { [weak self] in
            self?.mainWindows
                .first { $0.browsers.runtimes.values.contains { $0.browser.isCreated && !$0.browser.isClosed } }?
                .browsers.scheduleMemoryReclaim()
        }
        observeChanges(of: { [store] in store.settings.activePersonalFilters }) {
            BlockLists.shared.setPersonal($0)
        }
        observeHttpsOnly()
        // View ▸ Appearance: pages, and the browser itself as in Arc (its windows, menus, command bar
        // and Auto space themes follow NSApp's appearance), before the first window is made (#362).
        observeChanges(of: { [store] in store.settings.websiteAppearance }) { [weak self] appearance in
            self?.stageWebsiteAppearanceChrome(appearance)
            CraEngineRuntime.setWebsiteAppearance(appearance.chromiumMode)
            self?.mainWindows.forEach { $0.refresh() }
        }
        // Pages in Safari's engine see the websites' Light or Dark, as Chromium's do, not the space's colour (#1449).
        // A live repaint can change the page's actual top edge without navigation.
        var previousPagesDark: Bool?
        observeChanges(of: { [store] in
            store.settings.websiteAppearance.pagesDark(macDark: SystemAppearance.shared.macOSDark)
        }) { [weak self] dark in
            let previous = previousPagesDark
            previousPagesDark = dark
            WebKitBrowser.pagesDark = dark
            guard let previous, previous != dark else { return }
            self?.mainWindows.forEach { $0.browsers.websiteAppearanceDidChangeForToolbar() }
        }
        // Settings ▸ Pages ▸ Dark websites / Adaptive Dark Mode (Discussion #751): engine-level per-WebContents
        // paint-time darkening when supported, falling back to Chromium's per-profile force-dark pref.
        observeChanges(of: { [store] in DarkWebsitesSetting.plan(store.settings) }) { [store] _ in
            DarkWebsitesSetting.apply(store: store)
        }
        // …and its sites kept light (#1452): the open pages on them take the stylesheet or lose it.
        observeChanges(of: { [store] in [store.settings.darkenWebsites ? "on" : "off"] + (store.settings.lightWebsites ?? []).map(\.host) }) { [weak self] _ in
            for window in self?.mainWindows ?? [] { window.browsers.refreshKeptLight() }
            for little in self?.littleWindows ?? [] { little.refreshKeptLight() }
        }
        // Chromium's Mode in chrome://settings/appearance is the same setting, saved as Cra's so the
        // next launch keeps it (#630).
        CraEngineRuntime.setWebsiteAppearanceChangeHandler { [store] mode in
            guard let appearance = WebsiteAppearance(chromiumMode: mode),
                  store.settings.websiteAppearance != appearance else { return }
            CraLog.note("website appearance from Chromium settings: \(appearance.rawValue)")
            store.settings.websiteAppearance = appearance
        }
        observeChanges(of: { [store] in store.settings.soundEffects }) { CaptureSound.enabled = $0 }
        installEngineLabels()
        observeLinkMenu()
        askBeforeRemoteDebugging()
        logSecureDNS()
        // Extensions' shortcuts outside Global scope: Chrome catches them on its own window, which Cra never
        // shows, so Cra catches them first, pages included, as Chrome does (#701).
        extensionCommandMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.closesExtensionPopup(event) || self.runExtensionCommand(event) ? nil : event
        }
    }

    /// A sidebar whose links disagree (SidebarIntegrity) says so in the log, one fault a problem.
    func logSidebarProblems() {
        let problems = store.integrityProblems()
        for p in problems.prefix(20) { CraLog.fault("sidebar: \(p)") }
        if problems.count > 20 { CraLog.fault("sidebar: \(problems.count - 20) more problems") }
    }

    /// AppComposition.tabFreezeAfter; `cra://debug?freezeTabs=` shortens it for a test.
    var freezeAfter = AppComposition.tabFreezeAfter
    /// cra://debug?agentPage=: the windowless agent page a scenario opened (#982, #983).
    var debugAgentPage: CraBrowser?

    /// The last memory-pressure sweep (TabSleepPolicy.sweepsForPressure).
    var lastPressureSweep: Date?
    private var lastPressureSweepLevel: PerfSystemSample.Pressure?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    /// The last pass, timer or wake (TabSleepPolicy.passDue).
    private var lastSleepPass: Date?
    /// The sidebar in each profile's Chrome bookmarks (SidebarBookmarksMirror).
    private var bookmarksMirror: SidebarBookmarksMirror?
    func pushBookmarks() { bookmarksMirror?.push() }
    private var bookmarksEngineReady = false
    /// The level the last pass read, so cra.log says when it changes (#275: a report couldn't
    /// tell a late timer from a level that read normal).
    private var lastPressure: PerfSystemSample.Pressure?

    /// Reacts to macOS memory pressure events without waiting for the 60-second timer: reclaims
    /// Chromium memory, updates freezing votes, and triggers pressure-based sweeping
    /// (immediately escalating from warning to critical).
    private func observeMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            MainActor.assumeIsolated {
                guard let self, let source else { return }
                let mask = source.data
                let pressure: PerfSystemSample.Pressure = mask.contains(.critical) ? .critical
                    : mask.contains(.warning) ? .warning : .normal
                guard pressure.isShort else { return }
                self.handleMemoryPressure(pressure)
            }
        }
        memoryPressureSource = source
        source.resume()
    }

    private func handleMemoryPressure(_ pressure: PerfSystemSample.Pressure) {
        var reclaimed = false
        for w in mainWindows where w.browsers.reclaimMemoryNow() { reclaimed = true; break }
        if !reclaimed { reclaimed = MCPServer.shared.reclaimMemoryNow() }
        if !reclaimed, CraEngineRuntime.responds(to: #selector(CraEngineRuntime.trimMemory(appHidden:immediate:))) {
            CraEngineRuntime.trimMemory(appHidden: false, immediate: true)
        }
        let recent = BrowserManager.recentlyShown(in: mainWindows.map { $0.browsers })
        for w in mainWindows {
            w.browsers.freezeIdleTabs(hiddenLongerThan: freezeAfter, recent: recent)
        }
        if let lastPressure, lastPressure != pressure { CraLog.note("memory pressure \(lastPressure.rawValue) → \(pressure.rawValue)") }
        lastPressure = pressure
        sweepForMemoryPressure(pressure)
    }

    /// Waking the Mac runs a pass at once (#275): the timer doesn't fire in system sleep, and
    /// one that is late, or held back by App Nap, left a full Mac alone for 24 minutes. The
    /// now-playing cards read their tabs' sound again.
    private func observeSystemWake() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemWillSleep() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        }
    }

    // MARK: "Auto archived N tabs"

    private static let autoArchiveNoticeKey = "autoArchiveNoticePending"
    /// Arc's toast after an archive pass, held until someone is at Cra (AutoArchiveNotice). Kept in the defaults, so
    /// the count from before an update restart overnight is still said in the morning. A test instance (CRA_DATA_DIR) keeps
    /// it in a file in its own data folder, as Picture in Picture's placement: scenarios run as dk.kildahl.cra, so every
    /// archive pass in one added to the count the installed Cra would toast, and to the next scenario's.
    private static let autoArchiveNoticeTestFile = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] == nil
        ? nil : AppPaths.file("auto-archive-notice.plist")
    private var autoArchiveNotice = AutoArchiveNotice(pending: AppDelegate.savedAutoArchivePending()) {
        didSet {
            let n = autoArchiveNotice.pending
            if let f = Self.autoArchiveNoticeTestFile {
                ([Self.autoArchiveNoticeKey: n] as NSDictionary).write(to: f, atomically: true)
            } else {
                UserDefaults.standard.set(n, forKey: Self.autoArchiveNoticeKey)
            }
        }
    }
    private static func savedAutoArchivePending() -> Int {
        guard let f = autoArchiveNoticeTestFile else { return UserDefaults.standard.integer(forKey: autoArchiveNoticeKey) }
        return (NSDictionary(contentsOf: f)?[autoArchiveNoticeKey] as? Int) ?? 0
    }
    /// While a count waits with Cra in front: the first key, click or scroll there means someone is back.
    private var autoArchiveReturnMonitor: Any?

    private func noteAutoArchived(_ count: Int) {
        guard count > 0 else { return }
        autoArchiveNotice.archived(count, toastOn: store.settings.autoArchiveToast)
        CraLog.note("auto archive: \(count) tabs, \(autoArchiveNotice.pending) waiting for the toast")
        showAutoArchiveNotice(becameActive: false)
    }

    private func showAutoArchiveNotice(becameActive: Bool) {
        guard autoArchiveNotice.pending > 0, !isOnboarding, !mainWindows.isEmpty else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let present = becameActive || AutoArchiveNotice.userPresent(appActive: NSApp.isActive, idleSeconds: idle)
        guard let text = autoArchiveNotice.take(userPresent: present, toastOn: store.settings.autoArchiveToast) else {
            watchForReturnToAutoArchiveNotice()
            return
        }
        if let m = autoArchiveReturnMonitor { NSEvent.removeMonitor(m); autoArchiveReturnMonitor = nil }
        CraLog.note("auto archive toast: \(text)")
        // A click opens the Archive, where the tabs are.
        let window = main
        window?.showToast(text) { [weak window] in window?.showLibrary(.archive) }
    }

    private func watchForReturnToAutoArchiveNotice() {
        guard autoArchiveReturnMonitor == nil else { return }
        autoArchiveReturnMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { [weak self] event in
            // After the event, so a click that lands keeps its target and the toast comes up beside it.
            DispatchQueue.main.async { self?.showAutoArchiveNotice(becameActive: false) }
            return event
        }
    }

    /// Chromium's audio service as the Mac went to sleep: waking says whether it lived (#286).
    private var audioServiceBeforeSleep: pid_t?

    func systemWillSleep() {
        store.lockAllSpaces()
        audioServiceBeforeSleep = PerfProcessSampler.audioServicePID()
        CraLog.note(AudioServiceWake.sleepLine(pid: audioServiceBeforeSleep))
    }

    func systemDidWake() {
        CraLog.note("tab sleep: the Mac woke")
        CraLog.note(AudioServiceWake.line(beforeSleep: audioServiceBeforeSleep, now: PerfProcessSampler.audioServicePID()))
        audioServiceBeforeSleep = nil
        for w in mainWindows { w.browsers.systemDidWake() }
        sleepIdleTabs()
        MCPServer.shared.expireDueSessions()
    }

    /// Settings ▸ Tabs ▸ Tab Cleanup, read every minute so a change counts from the next pass.
    private func sleepIdleTabs() {
        let now = composition.clock.now
        guard TabSleepPolicy.passDue(lastPass: lastSleepPass, now: now) else { return }
        lastSleepPass = now
        let settings = store.settings
        // A profile that loaded since the last pass gets the kept-active sites in Chromium's list, and
        // an edit on chrome://settings/performance comes back to Settings (#458).
        ChromeKeepActiveSites.apply(store: store)
        // …and the sidebar in its bookmarks, a pinned tab's new page title too.
        bookmarksMirror?.push()
        let recent = BrowserManager.recentlyShown(in: mainWindows.map { $0.browsers })
        for w in mainWindows {
            w.browsers.freezeIdleTabs(hiddenLongerThan: freezeAfter, recent: recent)
            w.releaseHiddenFrames(now: composition.clock.now)
            if settings.tabSleepTimerEnabled { w.browsers.sleepIdleTabs(.timer(settings.tabSleepAfter), recent: recent) }
            // Pages already slept hold a browser and a window each for the session: past the budget they close (#616).
            w.browsers.closeSleptPages()
        }
        MCPServer.shared.expireDueSessions(now: now)
        MCPServer.shared.sweepIdleAgentTabs(now: now)
        MCPServer.shared.releaseIdleConnections(now: now)
        let pressure = PerfSystemSample.pressure(level: PerfSystemSampler.pressureLevel())
        if let lastPressure, lastPressure != pressure { CraLog.note("memory pressure \(lastPressure.rawValue) → \(pressure.rawValue)") }
        lastPressure = pressure
        sweepForMemoryPressure(pressure)
    }

    private func agentPressure(_ pressure: PerfSystemSample.Pressure) -> MCPAgentTabReclaim.Pressure {
        switch pressure {
        case .normal, .unknown: return .normal
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    var liveAgentPages: [(id: UUID, browser: CraBrowser)] {
        MCPServer.shared.liveAgentPages()
    }

    func sleepRunawayAgentTab(_ id: UUID) -> Bool {
        MCPServer.shared.reclaimRunawayAgentTab(id)
    }

    /// "Free memory when the Mac runs short" (GitHub #153): while macOS
    /// reports the shortage set there, the pages hidden longest close, a few per sweep, until it doesn't.
    func sweepForMemoryPressure(_ pressure: PerfSystemSample.Pressure) {
        // Caches that come back on their own (the switcher's thumbnails of hidden tabs, decoded favicons beyond the
        // last 64, cached drawn shadow tiles, the command bar's search index, the next tab's spare page) go only at
        // critical pressure: macOS reports warning often on an 8 GB Mac.
        if TabSleepPolicy.dropsCachesUnderPressure(pressure) {
            for w in mainWindows { w.browsers.clearHiddenSnapshots() }
            favicons.trimForMemoryPressure()
            suggestionEngine?.evictCachedIndex()
            DrawnWindowShadow.clearCache()
            // Pages made ahead that no tab has taken, a process each. The next tab opened makes one again.
            SparePages.shared.dropAll()
        }
        let now = composition.clock.now
        // An agent's tab closes for good rather than sleeps, so it goes only at "Running low", which someone chose.
        MCPServer.shared.sweepForMemoryPressure(agentPressure(pressure), enabled: store.settings.tabSleepOnMemoryPressure, now: now)
        guard TabSleepPolicy.sweepsForPressure(pressure, enabled: store.settings.tabsSleep(under: pressure),
                                               lastSweep: lastPressureSweep, lastLevel: lastPressureSweepLevel, now: now) else { return }
        lastPressureSweep = now
        lastPressureSweepLevel = pressure
        let policy = TabSleepPolicy.memoryPressure(pressure)
        CraLog.note("tab sleep: memory pressure \(pressure.rawValue), closing up to \(policy.limit ?? 0) pages per window")
        for w in mainWindows { w.browsers.sleepIdleTabs(policy) }
    }

    /// Settings > Privacy > "Always use secure connections" and "Fingerprinting protection", live
    /// like content blocking.
    private func observeHttpsOnly() {
        observeChanges(of: { [store] in store.settings.httpsOnly }, apply: CraEngineRuntime.setHttpsOnlyModeEnabled)
        observeChanges(of: { [store] in store.settings.fingerprintingProtection },
                       apply: CraEngineRuntime.setFingerprintingProtectionEnabled)
        // Settings ▸ Tabs ▸ "Always keep these sites active" (#458), for Chromium's own freezing too.
        observeChanges(of: { [store] in store.settings.keepActiveSites }) { [store] _ in ChromeKeepActiveSites.apply(store: store) }
        // Chromium calls each profile what Cra does, after a rename too (#666).
        store.onProfileNamesChanged = { [store] in ChromiumProfileNames.apply(store: store) }
        NotificationCenter.default.addObserver(forName: SidebarStore.documentReplaced, object: store, queue: .main) { [store] _ in
            MainActor.assumeIsolated { ChromiumProfileNames.apply(store: store) }
        }
        ChromiumProfileNames.apply(store: store)
        // Shared extensions belong in every profile, one made later too (discussion #595).
        // A tab container's folder (#1535) is a profile of its own, so it gets them as well.
        ExtensionStore.profileFoldersSource = { [weak self] in ["Default"] + (self?.store.chromiumFolders ?? []) }
        observeChanges(of: { [store] in store.chromiumFolders }) { _ in ExtensionStore.shared.pushManagedExtensions() }
        ExtensionStore.shared.installedChanged = { [weak self] before, now in self?.extensionsChanged(before: before, now: now) }
    }

    /// Chromium's secure DNS setting (Settings > Privacy, chrome://settings/security), left on
    /// Chromium's default like Arc: the log says what is in effect at launch and after each
    /// change (#110), and the Settings row follows it (#133).
    private func logSecureDNS() {
        var last: String?
        CraEngineRuntime.setSecureDNSChangeHandler { [store, weak self] in
            // Called first once Chromium is ready: Default has loaded, so it takes its name now (#666).
            ChromiumProfileNames.apply(store: store)
            // …and Dark websites (Discussion #751).
            DarkWebsitesSetting.apply(store: store)
            // …and loses Chrome's "Sync history" card, which opens a Google 404 page in Cra (#1344).
            ChromeSyncPromoSetting.apply(store: store)
            // …and has Arc's site searches in its keywords, once (#2563).
            SiteSearchSeeding.apply(store: store)
            // …and the sidebar in every profile's Chrome bookmarks.
            self?.bookmarksEngineReady = true
            self?.bookmarksMirror?.engineReady()
            let setting = SecureDNSSetting.shared
            setting.refresh()
            guard let line = setting.inEffect?.line else { return }
            if line != last { last = line; CraLog.note("secure dns: " + line) }
        }
    }

    /// "Allow remote debugging" at chrome://inspect lets a tool on this Mac ask for control of Cra (#2427): Cra asks the
    /// user each time one connects.
    private func askBeforeRemoteDebugging() {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setRemoteDebuggingHandler(_:))) else { return }
        CraEngineRuntime.setRemoteDebuggingHandler { [weak self] answer in
            MainActor.assumeIsolated {
                guard let self else { return answer(false) }
                self.debuggingPrompts.ask(answer)
            }
        }
    }

    /// The browser windows a question of Cra's own can hang from: the one in use first, incognito ones last.
    private func windowsForQuestions() -> [NSWindow] {
        let inUse = main.map { [$0] } ?? []
        let ordered = inUse + mainWindows.filter { $0 !== main }
        return (ordered.filter { !$0.isIncognito } + ordered.filter(\.isIncognito)).compactMap(\.window)
    }

    /// Older engines keep their English text until the first engine with these hooks (#2608).
    private func installEngineLabels() {
        if CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setSplitViewTitle(_:littleWindowTitle:captureImageTitle:))) {
            CraEngineRuntime.setSplitViewTitle(PageMenuLabels.splitView, littleWindowTitle: PageMenuLabels.littleWindow,
                                               captureImageTitle: PageMenuLabels.captureImage)
        }
        if CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setManagedExtensionTitle(_:removalHint:))) {
            CraEngineRuntime.setManagedExtensionTitle(SharedExtensions.managedTitle, removalHint: SharedExtensions.removalHint)
        }
    }

    /// The page context menu's "Open Link in New Tab" (LinkMenu), read when the next menu opens:
    /// behind the page as in Arc unless Settings ▸ Tabs says to switch (#276). It and the image
    /// search item read in Chromium's language, as Arc's do.
    private func observeLinkMenu() {
        let newTab = CraEngineRuntime.chromiumString(.openLinkInNewTab) ?? LinkMenu.newTabTitle
        observeChanges(of: { [store] in store.settings.openLinksInForeground }) { switches in
            let item = LinkMenu.item(switchesToTab: switches, newTabTitle: newTab)
            CraEngineRuntime.setLinkMenuTitle(item.title, opensInBackground: item.opensInBackground)
        }
        CraEngineRuntime.setImageSearchTitle { lens in
            guard let lensTemplate = CraEngineRuntime.chromiumString(.searchLensForImage),
                  let webTemplate = CraEngineRuntime.chromiumString(.searchWebForImage) else { return nil }
            return PageMenuLabels.imageSearch(lensLabel: lens, lensTemplate: lensTemplate, webTemplate: webTemplate)
        }
        if CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setSelectionTranslateTitle(_:))) {
            CraEngineRuntime.setSelectionTranslateTitle { selection, hasLink, isPassword, canTranslate in
                SelectionTranslation.menuTitleIfOffered(
                    text: selection,
                    hasLink: hasLink,
                    isPassword: isPassword,
                    canTranslate: canTranslate,
                    macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion
                )
            }
        }
    }

    /// Arc's "Open Little Arc when I press ⌥⌘N" (#195): New Little Window's shortcut from any app,
    /// following the setting, the shortcut's binding and the keyboard layout. A test copy in the
    /// background leaves the shortcut to the installed Cra: its handler is there, at launch as in
    /// any Cra, for cra://debug?globalHotkey=press, but it registers no key.
    private func observeGlobalShortcut() {
        let hotkey = GlobalHotkey { [weak self] in self?.perform("newLittleWindow") }
        globalHotkey = hotkey
        guard !HitchMonitor.background else { return }
        let chord = { [store, bindings] in
            GlobalShortcut.registrable(bindings.action("newLittleWindow")?.shortcuts ?? [], enabled: store.settings.littleWindowShortcutEverywhere)
        }
        observeChanges(of: chord) { hotkey.set($0) }
        // The same chord on another layout can be another key.
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                hotkey.set(nil)
                hotkey.set(chord())
            }
        }
    }

    var globalHotkey: GlobalHotkey?

    private func observeContentBlocking() {
        observeChanges(of: { [store] in store.settings.pausedFilterHosts ?? [] }) {
            BlockLists.shared.setPausedHosts($0)
        }
        observeChanges(of: { [store] in store.settings.adBlocker }) {
            BlockLists.shared.setAdBlocker($0)
        }
        observeChanges(of: { [store] in store.settings.craBlocks(on: .chromium) }) {
            CraEngineRuntime.setContentBlockingEnabled($0)
        }
        observeChanges(of: { [store] in store.settings.craBlocks(on: .webKit) }) {
            WebKitContentBlocking.shared.enabled = $0
        }
        observeChanges(of: { [store] in
            (store.settings.adAwayEnabled ? ["adaway"] : []) + (store.settings.anudeepEnabled ? ["anudeep"] : [])
        }) {
            BlockLists.shared.setBundledSources($0)
        }
        // Choosing an ad blocker turns uBlock Origin on or off with it, so the two never both filter a page. Only on a
        // change: a uBlock Origin someone added themselves stays as they left it.
        var adBlocker = store.settings.adBlocker
        observeChanges(of: { [store] in store.settings.adBlocker }) {
            guard $0 != adBlocker else { return }
            adBlocker = $0
            UBlockOriginInstall.shared.choose($0)
        }
        // Replace…: the Web Store's old copy goes once Chrome has added the one that updates.
        observeChanges(of: { UBlockOriginInstall.shared.replacedIn }) {
            if !$0.isEmpty { UBlockOriginInstall.shared.removeOldCopy(from: $0) }
        }
    }

    /// The last update notice toasted this launch (UpdateNotice.toast), and how many were.
    private var toldUpdate: UpdateNotice?
    private var updateToasts = 0

    /// An update that turns up, or a sidebar hidden while one waits, toasts in the front window
    /// when that window's sidebar is hidden: the banner can't be seen there.
    private func observeUpdateNotice() {
        observeChanges(of: { [unowned self] in
            UpdateNotice.toast(SoftwareUpdater.shared.notice, told: toldUpdate, sidebarVisible: main?.sidebarVisible ?? true)
        }) { [weak self] notice in
            guard let self, let notice, let w = main, w.window?.isVisible == true else { return }
            toldUpdate = notice
            updateToasts += 1
            w.showUpdateToast(notice)
            CraLog.note("update toast \(updateToasts): \(notice.title) [\(notice.button)] \(notice.version)")
        }
    }

    private func installURLEventHandler() {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleGetURLEvent(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // First: AppKit has just raised Cra's windows for a press on Picture in Picture's window, and those the user's
        // app covered go back behind it before the window server shows them over it (#741, #1882).
        pipActivationBehind?.keepBehind()
        keepWindowsBehindForLink()
        comingForward = false
        store.appInUse = true
        installURLEventHandler()
        // keyOnComingForward's window=<n>: made key on the next turn, once AppKit has settled the keys on the window it
        // picked, so that window becomes the one in use just before the link is handled, as in the report.
        if let w = debugKeyOnComingForwardWindow {
            debugKeyOnComingForwardWindow = nil
            DispatchQueue.main.async { [self] in
                w.makeKeyAndOrderFront(nil)
                let inUse = mainWindows.first { $0.windowID == store.activeWindowID }?.focusedSpace.title ?? "-"
                CraLog.note("key on coming forward: in use \(inUse)")
            }
        }
        // Someone brought Cra forward: they're here to read what was archived while they were away.
        showAutoArchiveNotice(becameActive: true)
        // Sync's poller looks every 5 minutes behind other apps, and once now (#2224).
        composition.sync.appBecame(active: true)
        // Read now: a press on a Picture in Picture window brings Cra forward with the pointer down (#1275).
        let pointerDown = NSEvent.pressedMouseButtons != 0
        DispatchQueue.main.async { [self] in raiseBrowserWindowOnAnotherSpace(pointerDown: pointerDown) }
    }

    /// A link clicked in another app brings Cra forward: the windows that app covered go back behind it in the same turn
    /// AppKit raised them, before the window server shows them, so only the Little Window comes up (#607). A link that
    /// opens in a space shows its browser window itself (openExternalURL).
    private func keepWindowsBehindForLink() {
        let event = NSApp.currentEvent
        let debugLink = debugLinkOnComingForward
        debugLinkOnComingForward = nil
        let activated = event?.type == .appKitDefined && event?.subtype == .applicationActivated
        let flags = debugLink != nil ? 0x440 : activated ? event?.data2 ?? 0 : 0
        // The window server is asked only for an activation that says a link is coming.
        let missionControl = LittleWindowRaise.comesForwardForLink(activationFlags: flags) && MainWindowController.missionControlShowing()
        if missionControl { CraLog.note("coming forward from Mission Control: the window picked stays in front") }
        guard LittleWindowRaise.staysBehindForLink(activationFlags: flags, missionControl: missionControl),
              let before = beforeComingForward else { return }
        let sizes = Dictionary(NSApp.windows.filter(\.isVisible).map { ($0.windowNumber, $0.frame.size) }, uniquingKeysWith: { first, _ in first })
        if let pointer = CGEvent(source: nil)?.location,
           LittleWindowRaise.pickedInStageManager(pointer: pointer, stack: before.stack, realSizes: sizes, pid: getpid()) {
            CraLog.note("coming forward from Stage Manager: the window picked stays in front")
            return
        }
        let behind = BrowserWindowsBehind(comingForward: NSApp.windows, stack: before.stack,
                                          displays: MainWindowController.activeDisplayBounds())
        behind.keepBehind()
        CraLog.note("coming forward for a link: stays behind: \(behind.names)")
        // linkOnComingForward=1 stands for a link that hasn't arrived yet, however long the scenario looks at it.
        if debugLink != "1" { awaitLink(behind: behind.numbers) }
    }

    /// The flag said a link was coming. When none does, Cra came forward for itself (a window switcher's pick),
    /// and the window with the keyboard comes back in front of the app it was put behind (#2596).
    private func awaitLink(behind: [Int]) {
        linkAwaited?.cancel()
        let wait = DispatchWorkItem { [weak self] in
            guard let self else { return }
            linkAwaited = nil
            var key = NSApp.keyWindow ?? NSApp.mainWindow
            while let parent = key?.parent ?? key?.sheetParent { key = parent }
            guard let key, LittleWindowRaise.comesBackWithoutLink(craActive: NSApp.isActive,
                                                                  window: key.windowNumber, putBehind: behind) else { return }
            CraLog.note("coming forward for a link: none came, \(type(of: key)) comes in front")
            key.orderFront(nil)
        }
        linkAwaited = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + LittleWindowRaise.linkWait, execute: wait)
    }

    func applicationDidResignActive(_ notification: Notification) {
        composition.sync.appBecame(active: false)
        store.flushSavesAsync()
        PageHistoryStore.shared.flushAllAsync()
        store.appInUse = false
    }

    /// ⌘⇥ back to Cra in full screen on another Space (a second display's, #1280) with a video in Picture in Picture:
    /// that window is on every Space, so macOS counted it as Cra's window on the Space on screen and stayed there, Cra in
    /// front with its browser window out of sight and the video still out. The browser window comes forward then, which
    /// takes the user to its Space as macOS does for an app with no window on screen; its tab's video comes home as the
    /// window takes the keyboard. Decided by PictureInPictureFront.
    private func raiseBrowserWindowOnAnotherSpace(pointerDown: Bool) {
        guard NSApp.isActive else { return }
        let elsewhere = mainWindows.filter { $0.window.map { $0.isVisible && !$0.isOnActiveSpace } ?? false }
        let videoOut = mainWindows.contains { $0.browsers?.hasVideoInPictureInPicture == true }
        let onScreen = NSApp.windowOnShowingDesktop()
        guard PictureInPictureChrome.shared.raisesBrowserWindowComingForward(
            videoOut: videoOut, pointerDown: pointerDown, craWindowOnScreen: onScreen != nil, browserWindowElsewhere: !elsewhere.isEmpty
        ) else {
            if videoOut, !elsewhere.isEmpty {
                CraLog.note("coming forward: browser window on another Space stays (pointer \(pointerDown ? "down" : "up"), on screen \(onScreen.map { NSStringFromClass(type(of: $0)) } ?? "-"))")
            }
            return
        }
        let target = elsewhere.first { $0.browsers?.hasVideoInPictureInPicture == true }
            ?? elsewhere.first { $0.windowID == store.lastNormalWindowID } ?? elsewhere[0]
        CraLog.note("coming forward: browser window on another Space comes forward, its video out (#1280)")
        target.window?.makeKeyAndOrderFront(nil)
    }

    /// The window order and the browser window in use as Cra comes forward, before AppKit raises its key and main
    /// window: a link clicked in another app brings Cra forward (LaunchServices) before it arrives, so the browser
    /// window had already risen over that app when the Little Window opened (#607), and the window AppKit made key
    /// had become the one in use.
    private var beforeComingForward: BeforeComingForward?
    /// Cra is coming forward (from applicationWillBecomeActive to applicationDidBecomeActive): AppKit picks its key
    /// window then, the browser window at times before a Little Window, which isn't the browser in use (#659).
    private var comingForward = false
    /// cra://debug?keyOnComingForward=1: the next time Cra comes forward, the browser window is made key on the
    /// way, as AppKit does by itself at times (#659).
    var debugKeyOnComingForward = false
    /// cra://debug?linkOnComingForward=1: the next time Cra comes forward counts as for a link. A scenario's `cover link`
    /// brings it forward without LaunchServices, so without the link's flag. =none: one that never arrives (#2596).
    var debugLinkOnComingForward: String?
    /// Waits for the link Cra came forward for; the link cancels it (awaitLink).
    private var linkAwaited: DispatchWorkItem?
    /// keyOnComingForward's window=<n>: the nth browser window (oldest first), made key as Cra has come forward
    /// (applicationDidBecomeActive). Made key on the way instead, AppKit gave the keys back to the window in use.
    weak var debugKeyOnComingForwardWindow: NSWindow?
    func applicationWillBecomeActive(_ notification: Notification) {
        beforeComingForward = BeforeComingForward(at: store.clock.now, stack: StackedWindow.onScreen(), window: store.lastNormalWindowID)
        comingForward = true
        if debugKeyOnComingForward {
            debugKeyOnComingForward = false
            if debugKeyOnComingForwardWindow == nil { main?.window?.makeKey() }
        }
    }

    /// Arc's frontmostApplicationHistory: which app was in front before Cra (#430).
    private func observeFrontmostApp() {
        let me = NSRunningApplication.current.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != me {
            frontmostApps = FrontmostAppHistory(frontmost: knownApps.id(of: front, processID: front.processIdentifier))
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                // In front for a pinch on Picture in Picture's window only: the user is still in the app before it (#2400).
                guard !PictureInPicturePinchHelper.shared.isHelper(app.processIdentifier) else { return }
                let isCra = app.processIdentifier == me
                let id = self.knownApps.id(of: app, processID: app.processIdentifier, isGone: \.isTerminated)
                self.frontmostApps.activated(id, isCra: isCra, at: self.store.clock.now)
                guard isCra else { return }
                for w in self.littleWindows { w.focusReturn.craCameForward(from: self.frontmostApps.beforeCra) }
            }
        }
    }

    /// The app a Little Window goes back to (`LittleWindowReturn.target`), unless it has quit.
    func appToReturnTo(_ id: Int32) -> NSRunningApplication? {
        knownApps.app(id).flatMap { $0.isTerminated ? nil : $0 }
    }

    /// #430: the browser window or Settings taking the keyboard means Cra is in use, and a Little
    /// Window closes back to it. Panels (command bars, menus, a Peek) don't count.
    private func noteKeyWindow(_ top: NSWindow) {
        if let little = littleWindows.first(where: { $0.window === top }) {
            little.focusReturn.littleWindowBecameKey()
            return
        }
        guard !(top is NSPanel), top.isVisible, top.alphaValue > 0 else { return }
        for w in littleWindows { w.focusReturn.otherWindowBecameKey(whileComingForward: comingForward) }
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else { return }
        if bootstrapped { openExternalURL(s) } else { pendingURLs.append(s) }
    }

    /// The zone's subscription (CloudSync.subscriptionID): another Mac saved, so a sync round runs now.
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        CraLog.note("sync: push from iCloud, a round now")
        composition.sync.remoteNotification()
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        CraLog.note("sync: registered for push")
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        CraLog.note("sync: no push (\(error.localizedDescription)); rounds run on the poll")
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !isHeadless else { return }
        for u in urls {
            if bootstrapped { openExternalURL(u.absoluteString) } else { pendingURLs.append(u.absoluteString) }
        }
    }

    /// The Dock icon clicked, or Cra opened again by a launcher (Raycast, Spotlight, `open -a`): the window with the
    /// keyboard, a Little Window too, is ordered front, or the front one of Cra's windows when none has it (a Raycast
    /// hotkey brought Cra forward with its window left behind, #1789). The browser window comes back only when nothing
    /// of Cra's is on screen (ReopenWindow). Not AppKit's hasVisibleWindows: it counts panels and Picture in Picture,
    /// which leave nothing to come back to.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isHeadless else { return false }
        leaveMenuBarForWindow()
        showWindowsHeldBack("reopen")
        if main?.raiseImport() == true { return true }
        let own = mainWindows.compactMap(\.window) + littleWindows.filter { !$0.isPeek }.compactMap(\.window)
            + [settingsWindow].compactMap { $0 }
        let windows = own.filter { ReopenWindow.countsOnScreen(visible: $0.isVisible, minimized: $0.isMiniaturized, alpha: Double($0.alphaValue)) }
        var key = NSApp.keyWindow
        while let parent = key?.parent { key = parent }
        let keyed = windows.first { $0 === key }
        // The one minimized last, of Cra's own (#2069).
        let minimized = minimizedOrder.allObjects.reversed().compactMap { $0 as? NSWindow }
            .first { w in w.isMiniaturized && own.contains { $0 === w } } ?? own.first(where: \.isMiniaturized)
        switch ReopenWindow.on(craWindowOnScreen: !windows.isEmpty, craWindowHasKeyboard: keyed != nil,
                               craWindowMinimized: minimized != nil) {
        case .keyWindow:
            guard let keyed else { return true }
            CraLog.note("reopen: \(reopenName(keyed)) has the keyboard and comes in front")
            keyed.makeKeyAndOrderFront(nil)
        case .frontWindow:
            let front = NSApp.orderedWindows.first { w in windows.contains { $0 === w } } ?? windows[0]
            CraLog.note("reopen: no window had the keyboard, \(reopenName(front)) comes forward (#1789)")
            front.makeKeyAndOrderFront(nil)
        case .minimizedWindow:
            guard let minimized else { return true }
            CraLog.note("reopen: nothing on screen, \(reopenName(minimized)) comes back from the Dock (#2069)")
            if let c = mainWindows.first(where: { $0.window === minimized }) { c.showWindow(nil) } else { minimized.makeKeyAndOrderFront(nil) }
        case .browserWindow:
            CraLog.note("reopen: nothing on screen, the browser window comes back")
            main?.showWindow(nil)
        }
        return true
    }

    /// main<n>, little<n> or settings, oldest first, as the littleOrder readout names them.
    private func reopenName(_ w: NSWindow) -> String {
        if let i = mainWindows.firstIndex(where: { $0.window === w }) { return "main\(i)" }
        if let i = littleWindows.filter({ !$0.isPeek }).firstIndex(where: { $0.window === w }) { return "little\(i)" }
        return "settings"
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // One quit at a time (#426): Chromium's exit sends another terminate once the pages start
        // closing, and a restart can send quit events while the question is open.
        switch quitRequests.begin() {
        case .new: break
        case .asking: return .terminateCancel
        case .quitting:
            CraLog.note("quit: already quitting, not asked again")
            DragPasteboardPromises.dropBeforeQuit()
            return .terminateNow
        }
        if HeadlessLaunch.promptsOrStaysOnQuit(headless: isHeadless) {
            let source = quitSource()
            switch MenuBarMode.outcome(enabled: store.settings.keepInMenuBar, source: source, appsOpen: InstalledAppLaunchers.shared.count > 0) {
            case .stayInMenuBar:
                quitRequests.answered(quit: false)
                stayInMenuBar()
                return .terminateCancel
            case .stayForApps:
                let goes = answered(QuitPrompt.beforeStayingForApps(source: source, incognitoDownloadsRunning: DownloadHistory.shared.hasRunningIncognitoDownloads,
                                                                    warnBeforeQuitting: store.settings.warnBeforeQuitting))
                quitRequests.answered(quit: false)
                if goes { stayForApps(source) }
                return .terminateCancel
            case .quit:
                break
            }
            // Arc asks while a download runs (quitting cancels it); otherwise Arc's "Warn before quitting", on
            // by default, for ⌘Q (#1999). Restarts skip both (#272).
            let prompt = quitPrompt(source: source)
            // Cra in the background for apps that have closed: the question comes in front of the other apps, with Cra's Dock
            // icon back. macOS may not let Cra take the focus, and behind another window nothing would lead to it (#2334).
            if source == .appsClosed, prompt != .none {
                leaveMenuBarForWindow()
                NSApp.activate(ignoringOtherApps: true)
                RunLoop.main.perform(inModes: [.common, .modalPanel]) { MainActor.assumeIsolated { AppDialog.presented?.window?.orderFrontRegardless() } }
            }
            let quits = answered(prompt)
            quitRequests.answered(quit: quits)
            guard quits else {
                // Keep browsing, asked by a Cra with nothing on screen: the browser comes back, or Cra would run on unseen (#2334).
                if source == .appsClosed { DispatchQueue.main.async { [weak self] in self?.main.showWindow(nil) } }
                return .terminateCancel
            }
        } else {
            quitRequests.answered(quit: true)
        }
        BrowserHeadersService.shared.clearOnQuit()
        // Before Chromium's NSApplicationWillTerminateNotification, whose AppKit observer would ask a finished drag's
        // file promise for a file name it no longer has (crash-quit-file-promise).
        DragPasteboardPromises.dropBeforeQuit()
        // A Web Store install the quit cuts short isn't the store's answer (#491).
        ExtensionStore.shared.isQuitting = true
        // Little Windows are not in the sidebar; keep their pages in the Library.
        for w in littleWindows { w.archivePage() }
        for w in mainWindows { w.saveFrameNow() }
        store.saveAll()
        PageWatchService.shared.flush()
        // Each page's back and forward list, scroll positions included, as it is now (PageHistory,
        // #273). A page that doesn't answer in time keeps what was saved after its last load.
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            MCPServer.shared.flushSaves()
            group.leave()
        }
        for w in mainWindows {
            group.enter()
            w.browsers.saveAllHistory { group.leave() }
        }
        var replied = false
        let reply: @MainActor @Sendable () -> Void = {
            guard !replied else { return }
            replied = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        group.notify(queue: .main, execute: reply)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: reply)
        return .terminateLater
    }

    /// Asks `prompt`; whether the quit goes on.
    private func answered(_ prompt: QuitPrompt) -> Bool {
        switch prompt {
        case .downloadsInProgress: confirmQuitCancellingDownloads()
        case .confirmQuit: confirmQuit()
        case .none: true
        }
    }

    /// What quitting from `source` asks first. The `downloadGuards` readout asks it too, so a download
    /// Cra doesn't list (a Web Store install's CRX, Chrome's own fetches) can't hold it unseen (#491).
    /// `downloadsOnly` leaves Warn before quitting out, for the readout of what a download holds.
    func quitPrompt(source: MenuBarMode.QuitSource, downloadsOnly: Bool = false) -> QuitPrompt {
        QuitPrompt.on(source: source, downloadsRunning: DownloadHistory.shared.hasRunningDownloads,
                      warnBeforeQuitting: !downloadsOnly && store.settings.warnBeforeQuitting)
    }

    func applicationWillShutdown() {
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        MCPServer.shared.stop()
        MCPServer.shared.flushSaves()
        store.saveAll()
        PageHistoryStore.shared.flushAll()
        PageWatchService.shared.flush()
    }

    /// Sparkle quits Cra to install an update and starts it again: no quit confirmation.
    func prepareForUpdateRelaunch() {
        isRelaunching = true
        for w in mainWindows { w.saveFrameNow() }
        store.saveAll()
        PageHistoryStore.shared.flushAll()
        PageWatchService.shared.flush()
    }

    /// Why an automatic update restart should wait (Arc: downloads in progress,
    /// window_dialog_sheet_visible, active tabs). Little Windows go to the Library on quit,
    /// so an open one waits too.
    func autoUpdateBlocker() -> String? {
        if DownloadHistory.shared.hasRunningDownloads { return "a download is in progress" }
        if NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.isVisible && $0.attachedSheet != nil }) { return "a dialog is open" }
        if !littleWindows.isEmpty { return "a Little Window is open" }
        if PictureInPictureChrome.shared.isPlaying { return "Picture in Picture is playing" }
        if main.isImportVisible { return "the import is open" }
        // The restart would close the app under the person using it, and bring back a Cra they had quit (#2334).
        if InstalledAppLaunchers.shared.count > 0 { return "an installed site's app is open" }
        return nil
    }

    /// Arc 1.172's question when quitting would cancel downloads (its words, "Close Arc" made
    /// Cra's). Also asked before Install and Relaunch restarts into an update (#272).
    func confirmQuitCancellingDownloads() -> Bool {
        CraLog.note("quit asks: downloads in progress")
        let alert = AppDialog(title: L10n.tr("Downloads in progress"),
                              message: L10n.tr("There are downloads in progress. Closing the application will cancel them."),
                              actions: [DialogAction(L10n.tr("Close Cra")), DialogAction(L10n.tr("Keep browsing"), role: .cancel)],
                              icon: .application)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmQuit() -> Bool {
        CraLog.note("quit asks: Quit Cra?")
        let alert = AppDialog(title: L10n.tr("Quit Cra?"),
                              actions: [DialogAction(L10n.tr("Quit")), .cancel, DialogAction(L10n.tr("Quit, and don’t ask again"), role: .secondary)],
                              icon: .application, buttonSpacing: 45.5)
        // Arc takes ⌘Q again as Quit. The Quit menu item is off while the question runs modal, so the sheet reads it.
        alert.firstButtonKey = { QuitPrompt.confirmQuit.quitKey?.matches($0) == true }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return true
        case .alertThirdButtonReturn:
            store.settings.warnBeforeQuitting = false
            return true
        default: return false
        }
    }

    /// Help ▸ Troubleshooting ▸ Open Task Manager: Chrome's own, which belongs to the browser, as in Arc. Any open page's
    /// hidden Chrome window can open it, so no tab in front is no reason to refuse (#855, ChromeCommandPages).
    private func openTaskManager() {
        let elsewhere = mainWindows.filter { $0 !== main }.flatMap { $0.browsers.runtimes.values.map(\.browser) }
            + littleWindows.compactMap(\.browser)
        let pages = ChromeCommandPages.order(front: main.currentBrowser, sameWindow: main.browsers.runtimes.values.map(\.browser),
                                             elsewhere: elsewhere)
        if let page = pages.first(where: { $0.runChromeCommand("IDC_TASK_MANAGER") }) {
            CraLog.note("task manager: opened from \(page === main.currentBrowser ? "the page in front" : "another open page")")
            return
        }
        CraLog.note("task manager: no page open, \"Open a Page First\"")
        main.showToast(L10n.tr("Open a Page First"))
    }

    /// Scenarios only (#470): clicks `selector` in the page of an installed app's window, found by its Chrome target.
    /// `inPictureInPicture`: in the floating window an app's page opened (documentPictureInPicture) instead (#1914).
    static func clickInApp(selector: String, inPictureInPicture: Bool = false) {
        func send(_ method: String, _ params: [String: Any], session: String? = nil, done: @escaping ([String: Any]?) -> Void) {
            let json = String(data: (try? JSONSerialization.data(withJSONObject: params)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
            CraEngineRuntime.sendBrowserDevToolsMethod(method, params: json, sessionID: session) { result, error in
                MainActor.assumeIsolated {
                    if let error { CraLog.note("app click: \(method) → \(error)") }
                    done(result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] })
                }
            }
        }
        // The page in the app's own window: a Cra tab can show the same URL (the one it was installed from), so of the
        // pages in an app's scope, the one whose display mode is standalone.
        func click(in candidates: [[String: Any]]) {
            guard let target = candidates.first, let id = target["targetId"] as? String else { CraLog.note("app click: no app page"); return }
            send("Target.attachToTarget", ["targetId": id, "flatten": true]) { attached in
                guard let session = attached?["sessionId"] as? String else { click(in: Array(candidates.dropFirst())); return }
                let find = "(() => { if (!matchMedia('(display-mode: \(inPictureInPicture ? "picture-in-picture" : "standalone"))').matches) return null; const r = document.querySelector(\(String(reflecting: selector))).getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()"
                send("Runtime.evaluate", ["expression": find, "returnByValue": true], session: session) { value in
                    guard let point = ((value?["result"] as? [String: Any])?["value"] as? [Double]), point.count == 2 else {
                        click(in: Array(candidates.dropFirst())); return
                    }
                    CraLog.note("app click: \(selector) in \(target["url"] as? String ?? "?")")
                    for type in ["mousePressed", "mouseReleased"] {
                        send("Input.dispatchMouseEvent", ["type": type, "x": point[0], "y": point[1], "button": "left", "clickCount": 1], session: session) { _ in }
                    }
                }
            }
        }
        send("Target.getTargets", [:]) { result in
            let targets = (result?["targetInfos"] as? [[String: Any]]) ?? []
            let open = Set(InstalledApps.shared.apps.map { $0.app.scope })
            click(in: targets.filter { t in
                let url = (t["url"] as? String) ?? ""
                return (t["type"] as? String) == "page" && !url.isEmpty && (inPictureInPicture || open.contains(where: { url.hasPrefix($0) }))
            })
        }
    }

    /// Started on a new tab: for the next minute, the log says what makes a window show a tab again, and when, as the
    /// first frames of Cra's own code (a reporter saw the last tab come back a few seconds after such a start, #1298).
    private func logWhatEndsTheNewTabStart() {
        let start = Date()
        store.onShowsATabAgain = { [weak self] window, tab in
            guard let self else { return }
            self.store.onShowsATabAgain = nil
            let after = Date().timeIntervalSince(start)
            guard after < 60 else { return }
            let frames = Thread.callStackSymbols.dropFirst(2).filter { $0.contains(" Cra ") }.prefix(8)
                .map(StackFrameName.short)
            CraLog.note("launch: a window shows tab \(tab.uuidString.prefix(8)) \(String(format: "%.1f", after)) s after starting on a new tab, from \(frames.joined(separator: " < "))")
        }
    }

    func openExternalURL(_ url: String) {
        linkAwaited?.cancel()
        // A link from another app soon after starting on a new tab: its tab is what the window
        // shows, so the bar that was waiting for a new tab goes.
        if store.settings.startOnNewTab, let m = main, m.commandBar.isOpen, m.selectedTab == nil { m.commandBar.close() }
        // The gallery's Open in Cra (crabrowser.app/boosts) from any browser: asked about first.
        if BoostInstall.isBoostLink(url) {
            main.showWindow(nil)
            if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            BoostInstall.offer(url, over: main.window, from: "another app")
            return
        }
        // An easel's Open in Cra (crabrowser.app/easel): asked about first, as a boost is.
        if EaselShare.isEaselLink(url) {
            main.showWindow(nil)
            if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            EaselShare.offer(url, over: main.window, from: "another app")
            return
        }
        // A page in a named tab container (`ext+container:`, the Firefox extension's format, #1716): asked about first.
        if ContainerLink.isLink(url) {
            let normal = useNormalWindow()
            normal.showWindow(nil)
            if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            ContainerLinkOpen.offer(url, over: normal.window, from: "another app")
            return
        }
        if let u = URL(string: url), u.scheme?.lowercased() == "cra" {
            if Self.isUserFacing(u) || UserDefaults.standard.bool(forKey: "scriptingURLs") {
                handleInternalURL(u)
            } else {
                NSLog("Cra: ignored %@ from another app (defaults write dk.kildahl.cra scriptingURLs -bool YES allows it)", url)
            }
            return
        }
        // Cra came forward for this link and AppKit made another browser window key on the way (a full-screen one on
        // another display): the window in use is still the one before, and the link opens in its space and profile.
        let before = beforeComingForward?.forLink(at: store.clock.now, craActive: NSApp.isActive)
        if let before, mainWindows.contains(where: { $0.windowID == before.window && !$0.isStandalone }) {
            store.activeWindowID = before.window
        }
        // Links from other apps never land in an incognito window (Chrome does the same).
        useNormalWindow()
        // #1930: and not in a window on a desktop the user has left while one is on the desktop they're on.
        useNormalWindowOnShowingDesktop(onScreen: before?.stack ?? StackedWindow.onScreen())
        // Arc's Air Traffic Control: the first matching route, else the default
        // ("Links from other apps open in Little Arc").
        switch store.settings.destination(forExternalURL: url) {
        case .littleWindow(let space):
            // #258: the route's space names the page's profile and where ⌘O sends it.
            openLittleWindow(url: url, space: openableSpace(space), fromOtherApp: true)
            return
        case .space(let id) where store.space(id) != nil:
            let target = useNormalWindow(forSpace: id)
            store.createTab(url: url, in: id, select: true, window: target.windowID, fresh: true)
        case .space, .mostRecentSpace:
            let tab = store.createTab(url: url, select: true, fresh: true)
            main.browsers.beginRedirectRouting(for: tab.id, space: store.focusedSpaceID(window: main.windowID))
        }
        main.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Menu bar (#231)

    /// Settings ▸ Advanced ▸ "Keep Cra in the menu bar": the item is there while the setting is
    /// on. A test copy in the background leaves the menu bar to the installed Cra.
    private func observeMenuBarMode() {
        observeChanges(of: { [store] in store.settings.keepInMenuBar }) { [weak self] on in
            guard let self else { return }
            if on, menuBarItem == nil, !HitchMonitor.background, HeadlessLaunch.enablesDesktopServices(headless: isHeadless) {
                menuBarItem = MenuBarItem { [weak self] menu in self?.buildMenuBarItemMenu(menu) }
            } else if !on {
                menuBarItem?.remove()
                menuBarItem = nil
                // Turned off from Settings opened in the menu bar: the windows come back, or
                // nothing of Cra would be left to click.
                if inMenuBar { main.showWindow(nil) }
            }
        }
    }

    private func buildMenuBarItemMenu(_ menu: NSMenu) {
        for id in ["newWindow", "newIncognitoWindow", "newLittleWindow"] { menu.addItem(item(id)) }
        menu.addItem(.separator())
        menu.addItem(item("settings"))
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.tr("Quit Cra"), action: #selector(quitFromMenuBar), keyEquivalent: "").target = self
    }

    /// The menu bar item's Quit, and `cra://debug?quit=1`: Cra quits for real.
    @objc func quitFromMenuBar() {
        quittingFromMenuBar = true
        NSApp.terminate(nil)
    }

    private var menuBarItem: MenuBarItem?
    private var quittingFromMenuBar = false
    /// The quit asked about or under way, so one ⌘Q asks once (#426).
    private var quitRequests = QuitRequests()

    /// Chromium stopped the quit (a page's "Leave site?" ▸ Stay): the next ⌘Q asks again.
    func quitWasCancelled() {
        CraLog.note("quit: cancelled by a page")
        quitRequests.cancelled()
        // The quit dropped the engine's spare pages: the next tab would take one with no page (#1090). New ones
        // are made as tabs open.
        SparePages.shared.dropAll()
    }
    /// ⌘Q put Cra in the menu bar, or kept it running for the installed sites' apps open (`stayingForApps`, #2334), and
    /// no browser window has been opened since.
    private(set) var inMenuBar = false
    /// ⌘Q (or the Dock's Quit) with an installed site's app open put the browser away and Cra stays, with no Dock icon,
    /// until the last app closes (#2334).
    private(set) var stayingForApps = false
    private var quittingForClosedApps = false

    /// A Cra an agent's bridge opened, quitting once no agent is connected (MCPAutoQuit): it is hidden, so it doesn't ask.
    func quitForAgents() {
        quittingForAgents = true
        defer { quittingForAgents = false }
        NSApp.terminate(nil)
    }
    private var quittingForAgents = false

    private func quitSource() -> MenuBarMode.QuitSource {
        if isRelaunching { return .relaunch }
        if quittingForAgents { return .agentsDone }
        if quittingFromMenuBar { return .menuBarItem }
        if quittingForClosedApps { return .appsClosed }
        if let e = NSAppleEventManager.shared().currentAppleEvent,
           e.eventClass == AEEventClass(kCoreEventClass), e.eventID == AEEventID(kAEQuitApplication) {
            // The Dock's Quit is the person's, a logout's or a newer copy's isn't (#2334).
            let pid = e.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
            let sender = pid.flatMap { NSRunningApplication(processIdentifier: $0) }?.bundleIdentifier
            return MenuBarMode.appleEventSource(senderBundleID: sender,
                                                hasQuitReason: e.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil)
        }
        return .appMenu
    }

    /// ⌘Q with the setting on: what a quit would close closes (Little Windows into the Library,
    /// incognito windows with their session, every page), the browser windows a relaunch would
    /// bring back are put away, and Cra leaves the Dock. Chromium keeps running, so ⌥⌘N and the
    /// menu bar item open a window at once.
    private func stayInMenuBar() {
        CraLog.note("menu bar: quit keeps Cra in the menu bar")
        putBrowserAway()
        inMenuBar = true
        settleDockIcon()
    }

    /// A quit with an installed site's app open (#2334): the browser goes as it does into the menu bar (Little Windows
    /// into the Library, incognito windows with their session, the browser windows put away), Cra leaves the Dock, and
    /// the apps go on in Chromium, which keeps running. Cra quits once the last one closes (appLaunchersChanged), or
    /// comes back as after a launch when it is opened. The pages may ask "Leave site?" first, as they do when Cra quits
    /// (#944), except in a Cra an agent's bridge opened, which is hidden.
    private func stayForApps(_ source: MenuBarMode.QuitSource) {
        guard !askingPagesToStay else { return }
        let stay = { [weak self] in
            guard let self else { return }
            CraLog.note("apps: quit (\(source)) keeps Cra running for \(InstalledAppLaunchers.shared.count) open app(s)")
            putBrowserAway()
            inMenuBar = true
            stayingForApps = true
            settleDockIcon()
        }
        if source == .agentsDone { return stay() }
        askingPagesToStay = true
        // A page that lets go is closed: its back and forward list is kept first, as when Cra quits (#273).
        let managers = mainWindows.compactMap { $0.browsers }
        let saved = DispatchGroup()
        for manager in managers {
            saved.enter()
            manager.saveAllHistory { saved.leave() }
        }
        var asked = false
        let ask: @MainActor @Sendable () -> Void = { [weak self] in
            guard !asked else { return }
            asked = true
            let pages = DispatchGroup()
            var found: [(manager: BrowserManager, tab: UUID)] = []
            for manager in managers {
                pages.enter()
                manager.pagesThatCanAsk(within: 0.5) { found += $0.map { (manager, $0) }; pages.leave() }
            }
            pages.notify(queue: .main) { self?.askPagesToStay(found, then: stay) }
        }
        saved.notify(queue: .main, execute: ask)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: ask)
    }
    private var askingPagesToStay = false

    /// Asks `pages` one after another; `stay` runs once each has let go. Cancel on one ends the quit: the browser stays
    /// as it was, on that tab.
    private func askPagesToStay(_ pages: [(manager: BrowserManager, tab: UUID)], then stay: @escaping () -> Void) {
        guard let page = pages.first else {
            askingPagesToStay = false
            return stay()
        }
        let rest = Array(pages.dropFirst())
        let start = page.manager.askBeforeClosing(page.tab) { [weak self] outcome in
            guard let self else { return }
            guard outcome == .stayed else { return askPagesToStay(rest, then: stay) }
            askingPagesToStay = false
            CraLog.note("apps: a page asked, Cancel keeps the browser")
            if let w = mainWindows.first(where: { $0.browsers === page.manager }) { store.selectTab(page.tab, window: w.windowID) }
            // The pages that had let go load again where one is on screen.
            for w in mainWindows { w.refresh() }
        }
        switch start {
        case .asking: break
        case .noPage: askPagesToStay(rest, then: stay)
        case .alreadyAsking: askingPagesToStay = false  // its question is up already: that answer comes first
        }
    }

    private func putBrowserAway() {
        closeLittleWindows()
        settingsWindow?.close()
        let plan = MenuBarMode.windowsOnQuit(mainWindows.map { .init(id: $0.windowID, kind: $0.isIncognito ? .incognito : $0.isBlank ? .blank : .normal) },
                                            active: store.activeWindowID, restoreWindows: store.settings.restoreWindows)
        for c in mainWindows where plan.close.contains(c.windowID) { c.window?.close() }
        for c in mainWindows {
            c.saveFrameNow()
            c.putAway()
        }
        store.saveAll()
    }

    /// The installed sites' apps open changed: Cra quits once the last one closes if it was there only for them, after
    /// a moment, as a launcher Chrome updates closes and opens again (#2334).
    private func appLaunchersChanged(_ count: Int) {
        guard count == 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.quitIfOnlyForApps("the last app closed") }
    }

    /// Cra's own windows on screen: a Little Window, Settings, a browser window.
    private var ownWindowsOpen: Bool {
        littleWindows.contains { $0.window?.isVisible == true } || settingsWindow?.isVisible == true
            || mainWindows.contains { $0.window?.isVisible == true }
    }

    /// Also `cra://debug?appsAloneCheck=1`, so a scenario needn't wait out WebAppLaunch.waitForItsApp.
    func quitIfOnlyForApps(_ why: String) {
        guard MenuBarMode.quitsWhenAppsClose(appsOpen: InstalledAppLaunchers.shared.count, stayingForApps: stayingForApps,
                                             heldBackForApp: windowsHeldBack, windowsOpen: ownWindowsOpen,
                                             keepInMenuBar: store.settings.keepInMenuBar) else { return }
        CraLog.note("apps: \(why), Cra was running only for the apps and quits")
        // From the run loop, as a click on Quit comes: called on the main queue, "Downloads in progress" would hold that
        // queue while it waits, and nothing its buttons need would run.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.quittingForClosedApps = true
                defer { self.quittingForClosedApps = false }
                NSApp.terminate(nil)
            }
        }
    }

    /// A browser window is about to show: the ones put away come back with it, as after a launch.
    func browserWindowWillShow(_ c: MainWindowController) {
        // A link from an app opened while Cra waits for its launch: the browser comes up as after any launch (#2334).
        if windowsHeldBack { showWindowsHeldBack("a browser window shows") }
        guard inMenuBar else { return c.bringBack() }
        inMenuBar = false
        stayingForApps = false
        leaveMenuBarForWindow()
        CraLog.note("menu bar: browser windows back")
        for w in mainWindows {
            w.bringBack()
            if w !== c { w.window?.orderFront(nil) }
        }
    }

    /// Any window of Cra's about to show: the Dock icon and the app menu come back first, or the
    /// window would come up in an app macOS treats as menu-bar-only.
    private func leaveMenuBarForWindow() {
        guard !isHeadless else { return }
        guard !inDock || NSApp.activationPolicy() != .regular else { return }
        inDock = true
        NSApp.setActivationPolicy(.regular)
        AppIconManager.shared.applyAfterReturningToDock()
        if NSApp.isHidden { NSApp.unhide(nil) }
    }

    /// In the menu bar with nothing open: no Dock icon, and the app in front before ⌘Q gets the keyboard.
    private func settleDockIcon() {
        // Staying for apps that closed while a window of Cra's was open: that window was the last thing (#2334).
        if stayingForApps, InstalledAppLaunchers.shared.count == 0 {
            DispatchQueue.main.async { [weak self] in self?.quitIfOnlyForApps("its last window closed after the apps") }
        }
        guard !MenuBarMode.showsInDock(inMenuBar: inMenuBar, windowsOpen: ownWindowsOpen), NSApp.activationPolicy() == .regular else { return }
        NSApp.hide(nil)
        inDock = false
        NSApp.setActivationPolicy(.accessory)
    }
    /// Whether Cra has put itself in the Dock. macOS's own answer (NSApp.activationPolicy) can still be the bundle's,
    /// regular, for a moment as Cra launches: asked then, it brought the browser up beside an app opened alone (#2334).
    private var inDock = true

    // MARK: Browser windows

    /// Menu commands and new tabs follow the browser window the user is in. Its key
    /// window is often a child (a page, the command bar, the find bar).
    private func followKeyWindow() {
        // Synchronous: a shortcut right after a click must already go to the new window.
        // Main covers windows raised while Cra is in the background (Mission Control, the Window menu).
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, var w = note.object as? NSWindow else { return }
                    while let parent = w.parent { w = parent }
                    if name == NSWindow.didBecomeKeyNotification { self.noteKeyWindow(w) }
                    if let c = self.mainWindows.first(where: { $0.window === w }) {
                        self.store.activeWindowID = c.windowID
                        self.retitleFlippingRows()
                    }
                    self.littleWindows.first { $0.window === w }?.refreshTarget()
                }
            }
        }
        // The order windows went to the Dock in, for the reopen: the one minimized last comes back first (#2069).
        NotificationCenter.default.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let w = note.object as? NSWindow else { return }
                self.minimizedOrder.compact()
                self.minimizedOrder.addPointer(Unmanaged.passUnretained(w).toOpaque())
            }
        }
    }

    /// Chromium's extension install prompt for a page in `window` (#998), as the engine hands it over
    /// (`browser:asksExtensionInstall:…` in CraEngine.h) or `cra://debug?extensionInstallAsk=` makes it up: Cra's sheet when
    /// it takes the prompt, and the way to take the sheet down; nil leaves the prompt to Chromium. cra.log says which,
    /// and later the answer.
    func askExtensionInstall(_ prompt: [String: Any], icon: NSImage?, over window: NSWindow, acceptDelay: TimeInterval,
                             answer: @escaping (Bool) -> Void) -> (() -> Void)? {
        let name = prompt[ExtensionInstallAsk.Key.name] as? String ?? ""
        guard let ask = ExtensionInstallAsk(bridge: prompt),
              let dialog = extensionInstallPrompts.offer(ask, icon: icon, over: window, acceptDelay: acceptDelay, answer: { accepted in
                  CraLog.note("extension install \(name) answered \(accepted)")
                  answer(accepted)
              }) else {
            CraLog.note("extension install asked \(name): left to Chromium")
            return nil
        }
        CraLog.note("extension install asked \(name): \(extensionInstallPrompts.readout())")
        return { [weak dialog] in dialog?.close() }
    }

    /// Chromium's "Save password?" for a page in `window` (#1513), as the engine hands it over (`browser:asksPasswordSave:…`
    /// in CraEngine.h) or `cra://debug?passwordSaveAsk=` makes it up: Arc's sheet, and the way to take it down; nil leaves
    /// the prompt to Chromium's bubble. cra.log says which, and later the answer.
    func askPasswordSave(_ prompt: [String: Any], over window: NSWindow,
                         answer: @escaping (PasswordSavePrompt.Answer) -> Void) -> (() -> Void)? {
        guard let ask = PasswordSavePrompt(bridge: prompt),
              let dialog = passwordSavePrompts.offer(ask, over: window, answer: { choice in
                  CraLog.note("password save \(ask.host) answered \(choice)")
                  answer(choice)
              }) else {
            CraLog.note("password save asked: left to Chromium")
            return nil
        }
        CraLog.note("password save asked \(ask.host): \(passwordSavePrompts.readout())")
        return { [weak dialog] in dialog?.close() }
    }

    /// A page an extension opens as a tab. Its options page stays one tab, as in Chrome and
    /// Arc: opening it again selects the open one (GitHub #38).
    /// `profile` is the Chromium profile folder whose extension asked, nil for the focused page's.
    /// `singleton`: an open tab with the page in that profile is selected instead of a new one.
    /// `select` false opens a new tab behind (tabs.create's active: false). `askedByCra` false: an extension opened it on
    /// its own, and a page for another space's profile waits there, behind, without switching the window
    /// (ExtensionPagePlacement.comesForward, #1792). Returns the new tab, its window and whether it came forward, nil when
    /// an open tab was selected or left as it was.
    @discardableResult
    func openExtensionPage(_ url: String, window: UUID, profile: String? = nil, singleton: Bool = false,
                           select: Bool = true, askedByCra: Bool = true) -> (tab: UUID, window: UUID, forward: Bool)? {
        // Extensions run in the normal profile, so Chrome opens their pages in a normal window:
        // in an incognito one the page can't load (#107). Incognito is Default's off the record.
        var window = window, profile = profile
        if mainWindows.first(where: { $0.windowID == window })?.isIncognito == true {
            let normal = useNormalWindow()
            if !normal.isIncognito {
                window = normal.windowID
                profile = profile ?? "Default"
                normal.showWindow(nil)
            }
        }
        let page = { (u: String) in u.split(separator: "#", maxSplits: 1).first.map(String.init) ?? u }
        let space = { (id: UUID) in ExtensionPagePlacement.Space(id: id, profile: self.store.profileDirectoryName(space: id)) }
        let open = store.allTabs().compactMap { t -> (tab: UUID, space: UUID)? in
            guard t.tab.map({ page($0.url) == page(url) }) == true, let sid = store.spaceID(ofItem: t.id) else { return nil }
            return (t.id, sid)
        }
        let target = ExtensionPagePlacement.target(
            focused: space(store.focusedSpaceID(window: window)),
            spaces: store.orderedSpaces.filter { !store.isIncognito(space: $0.id) }.map { space($0.id) },
            profile: profile, openTabs: open, containerTabs: Set(open.map(\.tab).filter { store.container(ofItem: $0) != nil }),
            singleton: singleton || ExtensionStore.shared.optionsPageOwner(url) != nil)
        let forward = ExtensionPagePlacement.comesForward(target, focused: store.focusedSpaceID(window: window),
                                                          spaceOfTab: { self.store.spaceID(ofItem: $0) }, askedByCra: askedByCra)
        if !forward { CraLog.note("extension page for another space: opened behind, the window stays") }
        switch target {
        case .select(let tab):
            if forward { store.selectTab(tab, window: window) }
            return nil
        case .create(let sid):
            return (store.createTab(url: url, in: sid, select: select && forward, window: window).id, window, forward)
        }
    }

    /// The window links from other apps, the Library and Little Windows go to: the
    /// normal window in use last, never an incognito or Blank Window.
    /// Settings ▸ Extensions ▸ Install from .crx File… (#1065): the package goes to Chrome's own installer the way Chrome
    /// takes one, let go on chrome://extensions with Developer mode on, so Cra's install sheet asks (#998), Chrome checks
    /// the signature and keeps the package's update address (an unpacked folder gets neither). A file that isn't a current
    /// package (CrxPackage) isn't opened; its message comes back for Settings to show. Logged as "crx install: …".
    @discardableResult
    func installCrx(_ file: URL) -> String? {
        let header = (try? FileHandle(forReadingFrom: file)).map { h -> [UInt8] in
            defer { try? h.close() }
            return [UInt8]((try? h.read(upToCount: 12)) ?? Data())
        } ?? []
        if let why = CrxPackage.message(CrxPackage.check(header: header)) {
            CraLog.note("crx install: \(file.lastPathComponent): \(why)")
            return why
        }
        let window = useNormalWindow()
        settingsWindow?.close()
        window.showWindow(nil)
        let tab = store.createTab(url: "chrome://extensions", select: true, window: window.windowID)
        CraLog.note("crx install: \(file.lastPathComponent): opening chrome://extensions")
        dropCrxWhenReady(file, tab: tab.id, in: window, tries: 0)
        return nil
    }

    /// Once the extensions page has loaded: Developer mode on (Chrome takes a dropped package only then), then the drop.
    private func dropCrxWhenReady(_ file: URL, tab: UUID, in window: MainWindowController, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak window] in
            guard let self, let window else { return }
            guard let browser = window.browsers.runtime(for: tab)?.browser, browser.currentURL.hasPrefix("chrome://extensions"),
                  !browser.isLoading, browser.containerView.window != nil else {
                if tries < 60 { self.dropCrxWhenReady(file, tab: tab, in: window, tries: tries + 1) } else {
                    CraLog.note("crx install: \(file.lastPathComponent): chrome://extensions didn't load")
                }
                return
            }
            browser.executeJavaScript("chrome.developerPrivate.updateProfileConfiguration({inDeveloperMode:true})")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak browser] in
                guard let browser else { return }
                PageFileDrop.drop(file.path, on: browser.containerView)
                CraLog.note("crx install: \(file.lastPathComponent): dropped on chrome://extensions")
            }
        }
    }

    /// Offscreen host window for CDP-created pages in headless mode: off-the-record targets
    /// (`Target.createBrowserContext`) stay in an incognito session so their URLs never write to `sidebar.json`.
    private func headlessHostWindow(offTheRecord: Bool, opener: CraBrowser?) -> MainWindowController {
        let openerWindow = opener.flatMap { o in mainWindows.first { $0.browsers.tabID(of: o) != nil } }
        let incognitoIDs = mainWindows.filter(\.isIncognito).map(\.windowID)
        switch ExtensionTabWindow.place(offTheRecord: offTheRecord,
                                        openerWindow: openerWindow.map { ($0.windowID, $0.isIncognito) },
                                        incognitoWindows: incognitoIDs) {
        case .normal:
            return useNormalWindow()
        case .incognito(let id):
            return mainWindows.first(where: { $0.windowID == id }) ?? useNormalWindow()
        case .newIncognito:
            let fromSpace = main.map { $0.focusedSpaceID } ?? store.focusedSpaceID(window: store.lastNormalWindowID)
            let session = store.addIncognitoWindow(frame: nil, profileID: store.profileID(space: fromSpace))
            let controller = MainWindowController(app: self, session: session, restoring: false)
            mainWindows.append(controller)
            return controller
        }
    }

    @discardableResult
    func useNormalWindow() -> MainWindowController {
        if main.isStandalone, let normal = mainWindows.first(where: { $0.windowID == store.lastNormalWindowID })
            ?? mainWindows.first(where: { !$0.isStandalone }) {
            store.activeWindowID = normal.windowID
        }
        return main
    }

    /// A link from another app (#1930): the normal window in use, unless it is on a macOS desktop the user has left and
    /// another is on the one they're on (LinkWindow), so macOS doesn't switch desktops for it. `onScreen`: the window
    /// server's windows on screen, from before Cra came forward.
    private func useNormalWindowOnShowingDesktop(onScreen: [StackedWindow]) {
        guard let inUse = main, !inUse.isStandalone else { return }
        let normal = mainWindows.filter { !$0.isStandalone }
        guard normal.count > 1 else { return }
        let facts = { (c: MainWindowController) in
            LinkWindow.Window(id: c.windowID, number: c.window?.windowNumber ?? -1, appKitShows: c.isOnShowingDesktop)
        }
        let away = Set(normal.filter { $0.debugOffActiveSpace || $0.debugUnlisted }.compactMap { $0.window?.windowNumber })
        let ordered = NSApp.orderedWindows.compactMap { w in normal.first { $0.window === w } }.map(facts)
        let windows = LinkWindow.candidates(ordered: ordered, all: normal.map(facts), onScreen: onScreen.filter { !away.contains($0.number) })
        let chosen = LinkWindow.choose(inUse: inUse.windowID, windows: windows)
        // Which windows AppKit and the window server each had on screen, for a report of the wrong one (#1930).
        let read = normal.map(facts).map { w in
            "\(w.number)\(w.id == inUse.windowID ? " in use" : "")\(w.id == chosen ? " takes it" : "")"
                + " appkit=\(w.appKitShows ? 1 : 0) ordered=\(ordered.contains(w) ? 1 : 0) listed=\(windows.contains { $0.id == w.id && $0.onShowingDesktop } ? 1 : 0)"
        }
        CraLog.note("link from another app: \(read.joined(separator: "; "))")
        store.activeWindowID = chosen
    }

    /// Settings ▸ Containers ▸ Clear Data… (#1535): Chrome's Delete browsing data in a new tab in that container, in a
    /// normal window, as Clear Browsing Data opens it for the space's profile. The tab's row shows the container's colour.
    func openContainerClearData(_ id: UUID) {
        let (normal, space) = useContainerSpace(containerProfile: store.container(id)?.profileID)
        _ = store.createTab(url: TabContainerRule.clearDataPage, in: space, select: true, window: normal.windowID, container: id)
        normal.showWindow(nil)
    }

    /// Settings ▸ Profiles' pages (Clear Browsing Data, Search Settings…): Chromium's page for that profile (nil: Default),
    /// one tab of it per profile, in a normal window, which comes back for the caller to show.
    func openProfilePage(_ url: String, profileID: UUID?) -> MainWindowController {
        let window = useNormalWindow()
        openExtensionPage(url, window: window.windowID, profile: store.profile(profileID)?.directoryName ?? "Default", singleton: true)
        return window
    }

    /// The normal window and the space on the container's profile (nil: Default) a tab opened straight into a container
    /// goes to (Discussion #1749, #2012): the window's own space when it is on that profile, else the first on it, a new
    /// one when there is none.
    func useContainerSpace(containerProfile: UUID? = nil) -> (MainWindowController, UUID) {
        let last = useNormalWindow()
        let space = store.spaceForContainerTab(window: last.windowID, containerProfile: containerProfile)
            ?? store.focusedSpaceID(window: last.windowID)
        return (useNormalWindow(forSpace: space), space)
    }

    /// The normal window a page sent to `spaceID` opens in (SpaceWindow): one already showing
    /// the space, else the one in use last, which then switches to it.
    @discardableResult
    func useNormalWindow(forSpace spaceID: UUID) -> MainWindowController {
        let last = useNormalWindow()
        guard !last.isStandalone else { return last }
        var seen = Set<UUID>()
        let normal = NSApp.orderedWindows.compactMap { w in mainWindows.first { $0.window === w } }
            .filter { !$0.isStandalone && seen.insert($0.windowID).inserted }
            .map { (id: $0.windowID, space: store.focusedSpaceID(window: $0.windowID)) }
        store.activeWindowID = SpaceWindow.window(for: spaceID, windows: normal, lastUsed: last.windowID)
        return main
    }

    /// Arc's New Window (⌘N): another window on the space in use, cascaded from the
    /// current one, with the command bar up. With every window closed it brings the
    /// hidden one back instead. New Incognito Window (⇧⌘N) and Blank Window (⌃⌘N) always open
    /// a new one. With `url` (a page's Open Link in New Window) the window opens on that page instead.
    /// Returns the window, for AppleScript's `make new window`. `space`: the space a link asked for (a Little Window's
    /// ⇧-click and its Open Link in New Window, #1771), so the window opens there, in that space's profile, not on the space
    /// the last browser window shows.
    @discardableResult
    func openNewWindow(incognito: Bool = false, blank: Bool = false, url: String? = nil, space: UUID? = nil) -> MainWindowController {
        let linkSpace = space.flatMap { id in store.orderedSpaces.contains { $0.id == id } ? id : nil }
        if !incognito, !blank, let hidden = mainWindows.first(where: { !$0.isStandalone }),
           !mainWindows.contains(where: { $0.window?.isVisible == true || $0.window?.isMiniaturized == true }) {
            hidden.showWindow(nil)
            if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            if let linkSpace { store.focusSpace(linkSpace, window: hidden.windowID) }
            if let url { store.createTab(url: url, in: linkSpace, select: true, window: hidden.windowID) }
            return hidden
        }
        // From a window in full screen, the new one goes full screen on a Space of its own (#528). A page's video in full
        // screen counts too, in the window (Chrome's engine) or in a window of its own on the Space in view (WebKit's on
        // Safari's engine, Full-screen videos in their own Space): macOS 27 put the new window on a Space of its own by
        // itself, windowed in the black, and the Space stayed once it closed (#1843).
        let current = main.flatMap { m in m.window.flatMap { $0.isVisible ? (m, $0) : nil } }
        let videoFullScreen = NSApp.windows.first { $0.isVisible && $0.isOnActiveSpace && $0.styleMask.contains(.fullScreen) }
        let placement = NewWindowPlacement.of(
            source: current?.1.frame ?? videoFullScreen?.frame,
            sourceFullScreen: current?.1.styleMask.contains(.fullScreen) == true || videoFullScreen != nil,
            screen: (videoFullScreen?.screen ?? current?.1.screen ?? NSScreen.main)?.visibleFrame,
            defaultSize: MainWindowController.defaultSize)
        let frame = placement.frame.map(NSStringFromRect)
        // Incognito from a space goes in that space's profile's off-the-record one, as in Chrome (#620), and a
        // Blank Window takes that space's profile, as in Arc (#954).
        let fromSpace = linkSpace ?? main.map { $0.focusedSpaceID } ?? store.focusedSpaceID(window: store.lastNormalWindowID)
        let session = incognito ? store.addIncognitoWindow(frame: frame, profileID: store.profileID(space: fromSpace))
            : blank ? store.addBlankWindow(frame: frame, profileID: store.profileID(space: fromSpace))
            : store.addWindow(spaceID: linkSpace ?? store.focusedSpaceID(window: store.lastNormalWindowID), frame: frame)
        if placement.opensFullScreen { store.updateWindow(session.id) { $0.fullScreen = true } }
        // It goes into full screen before it shows, so it never shows windowed (#1318), and the bar comes up once the
        // window is on its own Space, not on the one it left.
        let c = showNewWindow(session, inFullScreen: placement.opensFullScreen,
                              then: url == nil ? { $0.openCommandBar(.newTab) } : nil)
        if let url { store.createTab(url: url, select: true, window: c.windowID) }
        return c
    }

    /// `then` runs once the window is in full screen with `inFullScreen`, else once it is shown.
    /// The window number of the browser window nearest the front, for a background test copy's new window.
    private func frontmostBrowserWindowNumber() -> Int? {
        let existing = Set(mainWindows.compactMap(\.window))
        return NSApp.orderedWindows.first(where: { existing.contains($0) && $0.isVisible })?.windowNumber
            ?? mainWindows.compactMap(\.window).first(where: \.isVisible)?.windowNumber
    }

    @discardableResult
    private func showNewWindow(_ session: WindowSession, inFullScreen: Bool = false,
                               then: ((MainWindowController) -> Void)? = nil) -> MainWindowController {
        // A background test copy (CRA_TEST_BACKGROUND) opens the window just above its frontmost sibling; only it needs
        // to know which that is.
        let existingFrontmost = HitchMonitor.background ? frontmostBrowserWindowNumber() : nil
        let c = MainWindowController(app: self, session: session)
        mainWindows.append(c)
        store.activeWindowID = c.windowID
        if inFullScreen {
            c.showInFullScreen(then: then.map { then in { [weak c] in if let c { then(c) } } })
        } else {
            c.showWindow(TestScreen.newWindowPresentation(background: HitchMonitor.background,
                                                          existingFrontmostWindowNumber: existingFrontmost))
        }
        // A background test instance (CRA_TEST_BACKGROUND) or headless launch never comes to the front.
        if !HitchMonitor.background && !isHeadless { NSApp.activate(ignoringOtherApps: true) }
        if !inFullScreen { then?(c) }
        return c
    }

    /// A Blank Window's "Move to…" (Arc 1.172): its tabs go to the top of the space's Today, the one
    /// it had open opens in the main window with its page as it was, and the Blank Window closes.
    func moveBlankWindow(_ c: MainWindowController, toSpace sid: UUID) {
        guard c.isBlank, store.space(sid) != nil, !store.isStandalone(space: sid) else { return }
        let open = store.moveBlankWindowTabs(c.windowID, toSpace: sid)
        let target = useNormalWindow(forSpace: sid)
        if let open {
            store.selectTab(open, window: target.windowID)
            if let rt = c.browsers.release(open) { target.takePage(rt) }
        } else {
            store.focusSpace(sid, window: target.windowID)
        }
        c.window?.close()
        target.showWindow(nil)
    }

    /// A tab dragged out of every Cra window and let go (GitHub #219): as in Arc, a Today tab moves into
    /// a new Blank Window placed where it was dropped, with its page as it was (no reload); a pinned
    /// one stays where it is and the window opens a copy (TabTearOff.copiesTab).
    /// `screenPoint` is where the pointer let go; the window takes the size of the one it came from.
    func tearOffTab(_ id: UUID, at screenPoint: NSPoint, from source: MainWindowController) {
        guard store.item(id)?.isTab == true, !store.isIncognito(item: id) else { return }
        let size = source.window?.frame.size ?? NSSize(width: 1200, height: 800)
        let screen = NSScreen.screens.first { NSMouseInRect(screenPoint, $0.frame, false) } ?? source.window?.screen ?? NSScreen.main
        let frame = TabTearOff.frame(size: size, droppedAt: screenPoint, visible: screen?.visibleFrame ?? .zero)
        let session = store.addBlankWindow(frame: NSStringFromRect(frame))
        // A pinned tab stays in its place (its folder too) with its page, and the window opens a copy (Arc 1.174.2).
        if TabTearOff.copiesTab(pinned: store.isPinned(id)) {
            store.copyToBlankWindow(id, window: session.id)
            _ = showNewWindow(session)
            return
        }
        store.moveToBlankWindow(id, window: session.id)
        let c = showNewWindow(session)
        // Handed over now, not left for whichever window is in use next to claim it.
        if let rt = source.browsers.release(id) { c.takePage(rt) }
    }

    /// A page's context menu: Arc's Open Link in New Window, Little Arc (Little Window here)
    /// and Incognito Window. From an incognito page a new window is incognito too, as in Chrome,
    /// and nothing opens in a Little Window, whose pages load in the normal profile.
    func openLink(_ url: String, in kind: CraLinkWindow, space: UUID?, fromIncognito: Bool) {
        // cra:// is Cra's scripting scheme; a page must not drive it.
        if url.lowercased().hasPrefix("cra:") { return }
        switch kind {
        case .little where !fromIncognito: openLittleWindow(url: url, space: space)
        case .incognito: openNewWindow(incognito: true, url: url)
        default: openNewWindow(incognito: fromIncognito, url: url, space: space)
        }
    }

    /// Closing one of several windows ends it; the last normal one stays around hidden,
    /// so a Dock click brings the browser back as it was. Incognito and Blank Windows always end
    /// (a Blank Window's tabs with it, as in Arc), and with the last incognito window the
    /// off-the-record profile goes too.
    func mainWindowWillClose(_ c: MainWindowController) {
        guard !isRelaunching, c.isStandalone || mainWindows.contains(where: { $0 !== c && !$0.isStandalone }) else { return }
        mainWindows.removeAll { $0 === c }
        c.tearDown()
        store.removeWindow(c.windowID)
        if c.isIncognito, !mainWindows.contains(where: \.isIncognito) {
            CraEngineRuntime.endIncognitoSession()
            WebKitStores.endIncognitoSession()
            BoostZoomStore.shared.endIncognitoSession()
        }
        // AppKit makes the next window key on its own; until then actions go to the frontmost.
        if let front = NSApp.orderedWindows.compactMap({ w in mainWindows.first { $0.window === w } }).first {
            store.activeWindowID = front.windowID
        }
    }

    /// A tab's live page, whichever window holds it.
    func runtime(for tabID: UUID) -> TabRuntime? {
        for w in mainWindows { if let rt = w.browsers.runtime(for: tabID) { return rt } }
        return nil
    }

    /// The browser manager that holds a tab's live page, if any window does.
    func browserManager(for tabID: UUID) -> BrowserManager? {
        mainWindows.first { $0.browsers.runtime(for: tabID) != nil }?.browsers
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for (title, id) in [(L10n.tr("New Window"), "newWindow"), (L10n.tr("New Incognito Window"), "newIncognitoWindow")] {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    /// The key window when it is a page's DevTools undocked into a window of their own (a browser window's tab or a
    /// Little Window's page): titled and hanging from no window, where docked DevTools sit in their page's card (#2150).
    var keyUndockedDevToolsWindow: NSWindow? {
        guard let key = NSApp.keyWindow, key.parent == nil, key.styleMask.contains(.titled) else { return nil }
        let pages = mainWindows.flatMap { $0.browsers.runtimes.values.map(\.browser) } + littleWindows.compactMap(\.browser)
        return pages.contains { $0.devToolsWindow === key } ? key : nil
    }

    // MARK: Little Windows

    /// The little window that owns the key window (the window itself, or its
    /// Chrome-style page window, which is a child).
    var keyLittleWindow: LittleWindowController? {
        if let key = NSApp.keyWindow {
            return littleWindows.first { !$0.isParked && ($0.window === key || key.hangs(on: $0.window) || ($0.window?.drawnIn === key && $0.hasKeysInWindow)) }
        }
        // No key window while the app is inactive (e.g. during a cra:// handoff from a
        // second launch): the frontmost window stands in for it.
        // Never a window no one can see: Chrome's own on the Chromium engine (a page's DevTools window before Cra
        // takes its frontend, the window holding a profile's pages) stays on screen at alpha 0.
        // A Little Window (or Peek) is a panel of its own; other panels (Peek's dimming, tooltips) never count.
        // The window server's order, front to back: NSApp.orderedWindows leaves panels out, so a Little
        // Window was never the front one there and Back (⌘[, cra://action/goBack) sent while Cra wasn't
        // the active app went to the browser window behind it (#495's little-window-typed-back failed so).
        let onScreen = (NSWindow.windowNumbers(options: []) ?? []).compactMap { NSApp.window(withWindowNumber: $0.intValue) }
        guard let front = (onScreen.isEmpty ? NSApp.orderedWindows : onScreen).first(where: { $0.isVisible && $0.alphaValue > 0 && (!($0 is NSPanel) || $0 is LittleWindow) }) else { return nil }
        if let little = littleWindows.first(where: { !$0.isParked && ($0.window === front || $0.window === front.parent) }) { return little }
        // A Peek is a child of the browser window, above it.
        return littleWindows.first { !$0.isParked && $0.window?.isVisible == true && $0.window?.parent === front }
    }

    /// A space a link from outside may name (cra://open, an Air Traffic Control Little Window):
    /// one that exists and isn't incognito, else nil, the space in use.
    func openableSpace(_ id: UUID?) -> UUID? {
        id.flatMap { store.space($0) != nil && !store.isIncognito(space: $0) ? $0 : nil }
    }

    /// Where an archived tab comes back, from the Library's Restore or its row in the command bar: in the space Air Traffic
    /// Control names for its page, or (nil) where it was closed. A rule for a Little Window opens the page in one here and
    /// takes the tab out of the Archive: `opened`, nothing is left to restore (#2320).
    func routeArchived(_ id: UUID) -> (space: UUID?, opened: Bool) {
        guard let url = store.archive.first(where: { $0.id == id })?.previewURL else { return (nil, false) }
        switch store.settings.destination(forRestoredURL: url) {
        case .space(let space)?: return (space, false)
        case .littleWindow(let space)?:
            openLittleWindow(url: url, space: openableSpace(space))
            store.removeFromArchive(id)
            return (nil, true)
        case .mostRecentSpace?, nil: return (nil, false)
        }
    }

    /// Creates a little window without showing it (`url` nil = popup host).
    func makeLittleWindow(url: String?, opener: CraBrowser? = nil, space: UUID? = nil, fromTab: UUID? = nil,
                          fromOtherApp: Bool = false) -> LittleWindowController {
        leaveMenuBarForWindow()
        let w = LittleWindowController(app: self, url: url, opener: opener, fromTab: fromTab, space: space)
        w.originSpaceID = originSpace(space: space, opener: opener, fromTab: fromTab, fromOtherApp: fromOtherApp)
        littleWindows.append(w)
        return w
    }

    func makeHandoffLittleWindow(adopting browser: CraBrowser, handoff: AgentHandoffSession, space: UUID? = nil) -> LittleWindowController {
        let w = LittleWindowController(app: self, url: nil, space: space, adopting: browser, handoff: handoff)
        littleWindows.append(w)
        return w
    }

    /// `fromTab`: the tab a link came from, whose profile and container the window takes (a container's ⌥⌘-click, #1751).
    @discardableResult
    func openLittleWindow(url: String, activate: Bool = true, opener: CraBrowser? = nil, space: UUID? = nil,
                          fromOtherApp: Bool = false, fromTab: UUID? = nil) -> LittleWindowController {
        // The browser windows stay where they were (#607): for a link, where they were before Cra came forward for it.
        // They go back at once, before the Little Window is made, and again as it comes up.
        var behind = BrowserWindowsBehind.none
        if activate {
            let before = fromOtherApp ? beforeComingForward?.forLink(at: store.clock.now, craActive: NSApp.isActive)?.stack : nil
            behind = BrowserWindowsBehind(mainWindows.compactMap(\.window), stack: before ?? StackedWindow.onScreen())
            behind.putBack(clickedIfKey: false)
        }
        let w = makeLittleWindow(url: url, opener: opener, space: space, fromTab: fromTab, fromOtherApp: fromOtherApp)
        // Opened over another app (a link from it, the shortcut pressed in it): it goes back there (#430).
        if activate {
            w.focusReturn = LittleWindowReturn(app: frontmostApps.returnApp(at: store.clock.now))
            w.browsersBehind = behind
            w.show()
        } else {
            w.orderFrontInBackground()
        }
        return w
    }

    /// An easel going (Library ▸ Easels ▸ Delete, or deleted on another Mac): its tabs close through
    /// `closeTab`, and so does every Peek and Little Window showing it. None writes it back.
    func closeEasel(_ id: UUID, closingTabs closeTab: (UUID) -> Void) {
        EaselFiles.closeTabs(of: id, in: store, close: closeTab)
        for w in littleWindows where w.currentURL == Easel(id: id).url { w.closeWindow() }
    }

    /// Arc's Peek: a Little Window over `parent` that closes when a click lands past it.
    /// One per tab (#242): a Peek another tab left waiting stays.
    /// `reopenedAt`: ⇧⌘T brought it back, the pointer there (screen coordinates, #944).
    /// `opener`: a page's pop-up (#1371), which `opener` fills: the Peek hosts it and returns its browser.
    @discardableResult
    /// `fromLibrary`: Library ▸ Boosts' card, with only ✕ and ⤢ beside it as in Arc.
    /// `session`: the page whose link it is, when the Peek starts with a copy of its sessionStorage (#2322).
    /// `history`: the back and forward list the Peek had when it closed, for ⇧⌘T (#2320).
    func openPeek(url: String, over parent: MainWindowController, fromTab tabID: UUID? = nil, reopenedAt: NSPoint? = nil,
                  opener: CraBrowser? = nil, fromLibrary: Bool = false, session: CraBrowser? = nil,
                  history: PageHistory? = nil) -> CraBrowser? {
        // A Peek over an incognito window is incognito too, and Chrome's Settings and its other own pages crash there: they
        // open in the normal window, as from an incognito tab (#412, crash-site-settings-incognito).
        if opener == nil, parent.isIncognito, !IncognitoPages.allows(url) {
            store.createTab(url: url, window: parent.windowID)
            return nil
        }
        for p in littleWindows where p.peekParent === parent && (!p.isParked || p.peekSourceTab == tabID) { p.closeWindow() }
        let w = LittleWindowController(app: self, url: opener == nil ? url : nil, peekOver: parent, opener: opener, fromTab: tabID, session: session,
                                       history: history)
        if opener != nil { w.state.url = url }
        w.originSpaceID = parent.focusedSpaceID
        w.fromLibrary = fromLibrary
        littleWindows.append(w)
        // Arc badges the tab the Peek came from with the peeked page's favicon (modalIcon), also
        // while the Peek waits on it.
        if let tabID { parent.sidebarUI.peekBadges[tabID] = .init(iconKey: FaviconKey.sectionKey(for: url)) }
        w.showAsPeek(fromTab: tabID, reopenedAt: reopenedAt)
        return w.browser
    }

    func removeLittleWindow(_ w: LittleWindowController) {
        littleWindows.removeAll { $0 === w }
        if inMenuBar { DispatchQueue.main.async { [weak self] in self?.settleDockIcon() } }
        if let parent = w.peekParent, let tab = w.peekSourceTab,
           !littleWindows.contains(where: { $0.peekParent === parent && $0.peekSourceTab == tab }) { parent.sidebarUI.peekBadges[tab] = nil }
        // A Peek gone from the list never stands for the sidebar's address field (#706).
        w.peekParent?.syncPeekAddress()
    }

    private func updateLittleWindowArchiveTimer() {
        if littleWindows.isEmpty {
            littleWindowArchiveCheck?.cancel()
            littleWindowArchiveCheck = nil
            littleWindowLastUsed.removeAll()
        } else if littleWindowArchiveCheck == nil {
            littleWindowArchiveCheck = composition.clock.every(60) { [weak self] in self?.archiveIdleLittleWindows() }
        }
    }

    private func archiveIdleLittleWindows() {
        let now = Date(), rule = store.settings.littleWindowArchiveAfter
        let open = Set(littleWindows.map(ObjectIdentifier.init))
        littleWindowLastUsed = littleWindowLastUsed.filter { open.contains($0.key) }
        // A Peek belongs to its tab; only Little Windows of their own are archived (Arc).
        for w in littleWindows where !w.isPeek && !w.isHandoff {
            let id = ObjectIdentifier(w), isKey = w.window?.isKeyWindow == true
            if isKey || littleWindowLastUsed[id] == nil { littleWindowLastUsed[id] = now; continue }
            if rule.expired(lastUsed: littleWindowLastUsed[id]!, now: now, isKey: isKey) {
                CraLog.note("archiving a Little Window left alone for \(rule.label)")
                w.closeWindow()
            }
        }
    }

    func closeLittleWindows() {
        for w in littleWindows { w.closeWindow() }
    }

    /// cra:// URLs any app may send: they do what the user could do from the Dock.
    /// The rest (action, navigate, key, import, debug, open with a file: or javascript:
    /// URL) run scripts, DevTools Protocol and key presses, so a link in a mail or another
    /// browser must not reach them. CRA_COMMAND_FILE and the scriptingURLs default do.
    static func isUserFacing(_ u: URL) -> Bool {
        switch u.host {
        case "commandbar", "dismiss":
            return true
        case "open":
            let target = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
            let scheme = target.flatMap { URL(string: $0)?.scheme?.lowercased() }
            return scheme == "http" || scheme == "https"
        default:
            return false
        }
    }

    /// cra://commandbar?query=…&mode=edit, cra://action/<id>,
    /// cra://open?url=…[&space=<space id>][&background=1|&little=1], cra://dismiss.
    func handleInternalURL(_ u: URL) {
        let comps = URLComponents(url: u, resolvingAgainstBaseURL: false)
        func q(_ name: String) -> String? { comps?.queryItems?.first { $0.name == name }?.value }
        // What comes forward is InternalURLRaise's. A background test instance
        // (CRA_TEST_BACKGROUND) never comes to the front.
        let little = u.host == "open" && q("little") == "1"
        let background = u.host == "open" && q("background") == "1"
        if InternalURLRaise.raises(host: u.host, little: little, background: background, littleWindowIsKey: keyLittleWindow != nil),
           !HitchMonitor.background {
            main.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        switch u.host {
        case "commandbar":
            // With the bar already open a new query is the next keystroke, not a new session.
            if !(main.commandBar.isOpen && q("query") != nil) { main.openCommandBar(q("mode") == "edit" ? .editURL : .newTab) }
            if let text = q("query") { main.commandBar.setQuery(text) }
        case "action":
            perform(String(u.path.dropFirst()))
        case "navigate":
            // Load a URL in the focused tab / split pane (scripting).
            if let url = q("url") { main.loadInSelectedTab(url) }
        case "open":
            guard let url = q("url") else { break }
            // As for a link from another app (openExternalURL): its tab is what the window shows, so the bar
            // that was waiting for a new tab goes. On CEF the new page's window took the bar's key and closed it anyway.
            if !background, !little, store.settings.startOnNewTab, let m = main, m.commandBar.isOpen, m.selectedTab == nil {
                m.commandBar.close()
            }
            // space=<id> (#168): a real, normal space, as Air Traffic Control routes to; an unknown
            // or incognito one opens where it did before, in the space in use.
            let space = openableSpace(q("space").flatMap(UUID.init(uuidString:)))
            if little {
                openLittleWindow(url: url, space: space)
            } else if let space {
                // Held: useNormalWindow(forSpace:) can change which window is main.
                let target = useNormalWindow(forSpace: space)
                let tab = store.createTab(url: url, in: space, select: !background, window: target.windowID, fresh: true)
                if background { store.markUnread(tab.id, true); target.browsers.ensureRuntime(for: tab.id) }
                if !background, !HitchMonitor.background { target.showWindow(nil) }
            } else {
                useNormalWindow()
                let tab = store.createTab(url: url, select: !background, fresh: true)
                if background { store.markUnread(tab.id, true); main.browsers.ensureRuntime(for: tab.id) }
            }
        case "key":
            // Scripted key press through the normal event path (testing). `chars=left|right|up|down` is that
            // arrow key, as AppKit hands it over (function key, numeric pad), e.g. ⌥⌘→ for Next Space (#1082).
            let arrows: [String: (chars: String, code: UInt16)] = ["left": (Shortcut.left, 123), "right": (Shortcut.right, 124),
                                                                   "down": ("\u{F701}", 125), "up": ("\u{F700}", 126)]
            guard let typed = q("chars"), let window = main.window else { break }
            let arrow = arrows[typed]
            let chars = arrow?.chars ?? typed
            var flags: NSEvent.ModifierFlags = arrow == nil ? [] : [.function, .numericPad]
            if q("cmd") == "1" { flags.insert(.command) }
            if q("shift") == "1" { flags.insert(.shift) }
            if q("opt") == "1" { flags.insert(.option) }
            if q("ctrl") == "1" { flags.insert(.control) }
            let codes: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
                                           "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
                                           "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
                                           "k": 40, ";": 41, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "\t": 48, "\r": 36, "\u{1b}": 53]
            let code = arrow?.code ?? codes[chars] ?? 0
            window.makeKeyAndOrderFront(nil)
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let ev = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                             isARepeat: false, keyCode: code) {
                    NSApp.sendEvent(ev)
                }
            }
        case "import":
            // Headless import (scripting): cra://import?source=arc&archive=1&settings=1, source any
            // ImportSource id that reads from disk (arc, dia, yab, ardia, phi, crest, chrome, zen…), or
            // source=bookmarks-file&file=<path> for a bookmarks .html file (#928).
            let source = ImportSource.allCases.first { $0.id == (q("source") ?? "arc") }
            let plan: ImportPlan?
            if source?.kind == .bookmarksFile, let file = q("file") {
                do { plan = try BookmarksFileImporter.read(URL(fileURLWithPath: file)).plan } catch {
                    plan = nil
                    NSLog("Cra: bookmarks file not imported: %@", error.localizedDescription)
                }
            } else {
                plan = try? source.flatMap { $0.needsExportedFile ? nil : try $0.plan() }
            }
            if let plan {
                let r = store.apply(plan, includeArchive: q("archive") != "0", includeSettings: q("settings") != "0")
                BoostStore.shared.adopt(plan.boosts)
                favicons.reset()
                NSLog("Cra: imported %d spaces, %d tabs, %d folders, %d archived, %d of %d tabs copied", r.spaces, r.tabs, r.folders, r.archived,
                      r.report[.tabs].copied, r.report[.tabs].total)
                // What was typed in the browser comes with its spaces, as in the import window (#809).
                if let source, source.kind.keepsTypedHistory {
                    store.importTypedHistory(userData: source.dataDir, sources: r.historySources, kind: source.kind) {
                        NSLog("Cra: imported %d history entries (typed and visited)", $0)
                    }
                }
            }
        case "debug":
            var dict: [String: String] = [:]
            for item in comps?.queryItems ?? [] { if let v = item.value { dict[item.name] = v } }
            // The commands are in AppDelegate+DebugURL1…6.swift, in this order: one case of 4,000 lines made
            // every edit to this file compile all of it.
            if debugURL1(u, dict) || debugURL2(u, dict) || debugURL3(u, dict) || debugURL4(u, dict) || debugURL5(u, dict) || debugURL6(u, dict) { return }
        case "dismiss":
            main.dismissTransientUI()
            settingsWindow?.close()
            DesignGalleryWindow.shared.window?.close()
        // cra://design: the design system's gallery (docs/design-system.md), as typing it in the command bar opens it.
        case "design":
            DesignGalleryWindow.shared.show()
        default:
            break
        }
    }

    /// cra://debug's window=<n>: that browser window (oldest first) instead of the one in use, as for one behind it.
    func debugWindow(_ dict: [String: String]) -> MainWindowController {
        dict["window"].flatMap(Int.init).flatMap { mainWindows.indices.contains($0) ? mainWindows[$0] : nil } ?? main
    }

    // MARK: Actions

    @objc func menuAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        perform(id)
    }

    /// Edit → Paste and Match Style (⇧⌘V) sends AppKit's `pasteAsPlainText:`, which text fields and
    /// WebKit tabs answer themselves. A Chromium page names the same command `pasteAndMatchStyle:`,
    /// so here, at the end of the responder chain, the menu item reaches it (GitHub #192).
    /// AppKit reaches it here only while Cra's AppDelegate is NSApp's delegate: Chrome's AppController took the delegate
    /// once an installed site's window opened, and the row greyed in Google Docs until Cra quit (#2333, kept out since #2069).
    private static let chromiumPasteAndMatchStyle = NSSelectorFromString("pasteAndMatchStyle:")
    /// `window`'s focused page, when a page has the keys there.
    func pageTakingPasteAndMatchStyle(in window: NSWindow?) -> NSResponder? {
        guard let responder = window?.firstResponder, responder.responds(to: Self.chromiumPasteAndMatchStyle) else { return nil }
        return responder
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        guard let page = pageTakingPasteAndMatchStyle(in: NSApp.keyWindow) else { return }
        NSApp.sendAction(Self.chromiumPasteAndMatchStyle, to: page, from: sender)
    }

    /// For cra://debug?pasteMatchStyle= (#2333): what answers Paste and Match Style for `window`'s focused view, found as
    /// AppKit finds a menu row's target (the view and the responders after it, the window's delegate, NSApp, NSApp's
    /// delegate), and whether the row is enabled when Cra's AppDelegate answers. From the window's own first responder,
    /// so a test copy behind other apps can read it.
    func pasteMatchStyleAnswer(in window: NSWindow?) -> String {
        let action = #selector(pasteAsPlainText(_:))
        var chain: [AnyObject] = []
        var next: NSResponder? = window?.firstResponder
        while let responder = next { chain.append(responder); next = responder.nextResponder }
        if let delegate = window?.delegate { chain.append(delegate) }
        chain.append(NSApp)
        if let delegate = NSApp.delegate { chain.append(delegate) }
        let focus = window?.firstResponder.map { NSStringFromClass(type(of: $0)) } ?? "nothing"
        guard let answer = chain.first(where: { $0.responds(to: action) }) else { return "focus \(focus), answered by nobody, off" }
        let on = answer === self ? (pageTakingPasteAndMatchStyle(in: window) != nil ? "on" : "off") : "its own"
        return "focus \(focus), answered by \(NSStringFromClass(type(of: answer))), \(on)"
    }

    /// The title of a menu row that says what it will do, as Arc's do: Hide Sidebar or Show Sidebar.
    private func flippingTitle(_ id: String) -> String? {
        guard let main = self.main else { return nil }
        switch id {
        case "toggleSidebar": return main.sidebarToggle.shows ? L10n.tr("Show Sidebar") : L10n.tr("Hide Sidebar")
        case "toggleToolbar": return store.settings.showToolbar ? L10n.tr("Hide Toolbar") : L10n.tr("Show Toolbar")
        case "collapsePinned": return store.isPinnedCollapsed(main.focusedSpaceID) ? L10n.tr("Expand Pinned Tabs") : L10n.tr("Collapse Pinned Tabs")
        case "readerMode": return main.readerShown ? L10n.tr("Hide Reader") : L10n.tr("Show Reader")
        case SpaceLockCommand.toggle, SpaceLockCommand.remove:
            return L10n.lookup(SpaceLockCommand.name(id, name: "", state: spaceLockInFront.state))
        default: return nil
        }
    }
    private static let flippingRows = ["toggleSidebar", "toggleToolbar", "collapsePinned", SpaceLockCommand.toggle, SpaceLockCommand.remove]

    /// System Settings ▸ Keyboard ▸ App Shortcuts names a menu row by its title, and AppKit looks a
    /// key up among the titles the menu bar has at that moment, before it validates the row. So a
    /// flipping row takes its new title when what it shows changes, not when the menu next opens:
    /// after ⌘S hid the sidebar, a shortcut given to Show Sidebar found only "Hide Sidebar" (#253).
    private func observeFlippingRows() {
        observeChanges(of: { [weak self] in self.map { s in Self.flippingRows.compactMap(s.flippingTitle) } ?? [] }) { [weak self] _ in
            self?.retitleFlippingRows()
        }
    }

    /// Also when another window comes in front (its sidebar may be hidden) and after the menus are rebuilt.
    private func retitleFlippingRows() {
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if let id = item.representedObject as? String, let title = flippingTitle(id), item.title != title { item.title = title }
                if let sub = item.submenu { walk(sub) }
            }
        }
        NSApp.mainMenu.map(walk)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(pasteAsPlainText(_:)) { return pageTakingPasteAndMatchStyle(in: NSApp.keyWindow) != nil }
        if item.action == #selector(autoFillVerificationCode) { return verificationBrowser != nil }
        if let id = item.representedObject as? String, let title = flippingTitle(id), item.title != title { item.title = title }
        // The menu bar's Tabs rows can act only when there is something to act on (CraCore TabsMenu, #622).
        if let id = item.representedObject as? String, item.menu === tabsMenu, let state = tabsMenuState(id) {
            if let title = state.title, item.title != title { item.title = title }
            return state.enabled
        }
        // Behind the lock of a locked space nothing new would show (#929).
        if let id = item.representedObject as? String, waitsForUnlock(id) { return false }
        switch item.representedObject as? String {
        // Not while the space's header is hidden: the pinned tabs show then (#1715).
        case "collapsePinned": return !main.isStandalone && store.canCollapsePinned(main.focusedSpaceID)
        // A Little Window in front answers for itself (#333).
        case "stayOnTop": item.state = (keyLittleWindow?.staysOnTop ?? main.staysOnTop) ? .on : .off
        case "allowAppleEventsJavaScript": item.state = store.settings.allowAppleEventsJavaScript ? .on : .off
        case "appearanceAutomatic", "appearanceLight", "appearanceDark":
            item.state = store.settings.websiteAppearance.actionID == item.representedObject as? String ? .on : .off
        case "toggleDarkWebsites":
            item.state = store.settings.darkenWebsites ? .on : .off
        case "toggleDarkWebsiteForSite":
            let url = keyLittleWindow.map { $0.hasPage ? $0.currentURL : nil } ?? store.selectedTab?.tab?.url
            let dark = store.settings.websiteAppearance.pagesDark(macDark: SystemAppearance.shared.macOSDark)
            let eligible = url.flatMap(AdaptiveDarkPolicy.siteHost(of:)) != nil
                && (store.settings.darkenWebsites || (dark && DarkWebsitesSetting.engineSupportsAdaptiveDark))
            item.state = eligible && url.map { store.settings.darkensSite(url: $0) } == true ? .on : .off
            return eligible
        case "copyURLQuote", "savePageAs", "captureFullPage", "capturePortrait", "share", "installApp":
            if let little = keyLittleWindow { return little.hasPage }
            return store.selectedTabID != nil
        case "revealTab": return store.selectedTabID != nil
        case "unloadTab": return keyLittleWindow == nil && store.selectedTabID != nil
        // Reader reads the window's selected tab; a Little Window in front has none of its own (#1202).
        case "readerMode": return keyLittleWindow == nil && store.selectedTabID != nil
        case "closeTab":
            // Arc shows Close Tab only while a tab is selected; ⌘W still closes the window (#279).
            item.isHidden = !FileMenu.shows("closeTab", tabSelected: store.selectedTabID != nil, cards: store.settings.folderCards)
        case "closeGroup":
            item.isHidden = !FileMenu.shows("closeGroup", tabSelected: store.selectedTabID != nil, cards: store.settings.folderCards)
            return keyLittleWindow == nil && store.selectedTabID.flatMap { store.groupToClose(with: $0) } != nil
        case "newProfile": return !main.isIncognito
        case "clearArchive": return !store.archive.isEmpty
        case "resetSpaceTabs": return !main.isStandalone
        case "toggleDeveloperMode":
            let url = keyLittleWindow.map { $0.hasPage ? $0.currentURL : nil } ?? store.selectedTab?.tab?.url
            let on = url.map { store.settings.isDeveloperMode(url: $0) } ?? false
            item.title = on ? L10n.tr("Turn off Developer Mode for this Site") : L10n.tr("Turn on Developer Mode for this Site")
        case "pinTab":
            item.title = store.selectedTabID.map { store.isPinned($0) ? L10n.tr("Unpin Tab") : L10n.tr("Pin Tab") } ?? L10n.tr("Pin/Unpin Tab")
            return !main.isBlank  // a Blank Window has no pinned section (Arc)
        case "setDefaultBrowser":
            // Only the default browser: the rest of `refresh` held the Cra menu up for seconds on some Macs (#1584).
            SystemIntegration.shared.refreshDefaultBrowser()
            return !SystemIntegration.shared.isDefaultBrowser
        case "pictureInPicture":
            let browser = keyLittleWindow.map { $0.browser } ?? main.currentBrowser
            item.title = browser?.isInPictureInPicture == true ? L10n.tr("Exit Picture in Picture") : L10n.tr("Picture in Picture")
        // Arc: Tabs ▸ "Open in <space>", there only while a Little Window or Peek is in front.
        case TabsMenu.openIn:
            let little = keyLittleWindow.flatMap { $0.hasPage ? $0 : nil }
            item.isHidden = !TabsMenu.showsOpenIn(littleWindowWithPage: little != nil)
            if let space = little?.openInSpace {
                let title = SpaceMenuTitle.named(space.title, in: L10n.tr("Open in \(L10nSlots.at(0))"))
                item.setVisibleImage(SpaceMenuIcon.image(for: space))
                SpaceMenuTitle.apply(title, to: item)
            }
            return little != nil
        case "littleWindowOpenInMenu": return keyLittleWindow?.hasPage ?? false
        case "checkForUpdates": return SoftwareUpdater.shared.validateMenuItem(item)
        case "closeSplitPane", "separateFromSplit", "flipSplitOrientation", "expandSplitPane":
            return store.selectedTabID.flatMap { store.splitContaining($0) } != nil
        case "addSplitView", "addRightSplit", "addBottomSplit": return store.selectedTabID != nil
        case "editTheme", "renameSpace", "deleteSpace", "nextSpace", "previousSpace", "manageSpaces", "changeProfile": return !main.isStandalone
        case let id? where id == SpaceLockCommand.toggle || id == SpaceLockCommand.remove:
            let lock = spaceLockInFront
            return SpaceLockCommand.offers(id, state: lock.state, standalone: lock.standalone)
        // A Blank Window has no favorites or pinned section to put a tab in (Arc).
        case "favoriteTab", "newFolder", "resetTab": return !main.isBlank
        case let id? where LiveFolderPluginStore.shared.entry(forCommand: id) != nil: return !main.isStandalone
        case "joinNextMeeting": return LiveCalendarClient.shared.nextCall()?.meetingURL != nil
        case "closeLittleWindows": return !littleWindows.isEmpty
        case let id? where id.hasPrefix("moveTabToSpace"):
            guard let n = Int(id.dropFirst(14)), n >= 1, n <= store.spaceOrder.count else { return false }
            if let little = keyLittleWindow { return little.hasPage }
            return store.selectedTabID != nil && !main.isIncognito
        default: break
        }
        return true
    }

    /// Testing aid: with CRA_COMMAND_FILE set, every line appended to that file
    /// is handled like a cra:// URL (a second instance run with CRA_DATA_DIR
    /// cannot receive cra:// URLs, which LaunchServices routes to the installed app).
    private var commandFileOffset: UInt64 = 0
    private var commandFilePoll: ScheduledWork?
    private func installCommandFileWatcher() {
        guard let path = ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"], !path.isEmpty else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        commandFileOffset = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        // Emptied now, not when first read: that came after a Copy that writes to the board itself (SelectionTranslator).
        if ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil { _ = Self.pasteboard }
        // A script writes only after this line: the file above starts empty.
        CraLog.note("pid \(getpid()) reads commands from CRA_COMMAND_FILE")
        commandFilePoll = composition.clock.every(0.15) { [weak self] in
            guard let self, let h = FileHandle(forReadingAtPath: path) else { return }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            guard size > self.commandFileOffset else { return }
            try? h.seek(toOffset: self.commandFileOffset)
            let data = h.readDataToEndOfFile()
            self.commandFileOffset = size
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                HitchMonitor.mark(String(line))
                if let u = URL(string: line.trimmingCharacters(in: .whitespaces)) { self.handleInternalURL(u) }
            }
        }
    }

    /// Menu key equivalents match characters, so ⌃⇧= and friends fail on
    /// layouts where "=" lives on another key (Danish: ⇧0). When the key
    /// window is one of ours (sidebar focused, no page), fall back to the
    /// physical-key matching in `Shortcut` for ⌘/⌃ shortcuts the menus missed.
    private var keyFallbackMonitor: Any?
    /// ⌥← / ⌥→ from a mouse whose driver types them (Logi Options+, issue #233).
    private var sideButtonKeyMonitor: Any?
    /// The swipe Logi Options+ posts for its own Back and Forward, and a three-finger swipe.
    private var sideButtonSwipeMonitor: Any?
    private func installKeyFallbackMonitor() {
        guard keyFallbackMonitor == nil else { return }
        keyFallbackMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if let window = event.window, window === self?.bindings.recordingWindow { return event }
            // Esc drops a ⌘/⇧-click tab selection before anything else sees it.
            if event.keyCode == 53, !(event.window is DialogPanel), let ui = self?.main.sidebarUI, !ui.multiSelection.isEmpty {
                ui.clearPicks()
                return nil
            }
            // An overlay drawn in the browser window (#1927) is its own panel here, as when it was a window: its field's ⌘←, ⌘Z…
            // stay its own.
            guard let self, event.modifierFlags.intersection([.command, .control]).isEmpty == false,
                  let window = event.overlayOrWindow else { return event }
            // The command bar keeps editing keys (⌘A, ⌘Z…). A pin shortcut leaves the bar for that tab.
            // ⌘W goes to the bar's window. With no tab the File menu hides Close Tab and the panel has
            // no close button of its own, so ⌘W went nowhere (#644).
            let fromBar = window === self.main?.openCommandPanel
            // Settings, likewise, gets ⌘W from here only: over a window with no tab the hidden Close Tab matched
            // nothing and Settings stayed open (#2021). Its other keys stay its own (⌘F, its fields' ⌘A…).
            let fromSettings = window === self.settingsWindow
            // Clicking Clear can leave the keyboard in the floating sidebar's separate panel.
            // Route undo to its owning browser, not to whichever browser was last key.
            if let panel = window as? FloatingSidebarPanel {
                guard let owner = self.mainWindows.first(where: { $0.floatingSidebar?.panelWindow === panel }) else { return event }
                return self.undoClosedTab(event, in: owner) ? nil : event
            }
            // So does the find bar drawn in this window, as from its panel: ⌘← is its caret's, not Go Back.
            if PeekInWindowHost.around(window.firstResponder as? NSView)?.level == .find { return event }
            let inPanel = fromBar || fromSettings
            guard window.windowController is MainWindowController || window === self.main.window || inPanel else { return event }
            // macOS's key for the next window is AppKit's, whatever it types here (#2530).
            if event.isNextWindowKey { return event }
            if !inPanel, self.undoClosedTab(event) { return nil }
            guard let resolved = self.bindings.resolvedAction(for: event) else { return event }
            let action = resolved.action
            if fromBar, PinnedTabShortcut.tabID(for: action.id) != nil {
                self.perform(action.id)
                return nil
            }
            guard !inPanel || action.id == "closeTab" else { return event }
            // Let the menu bar take it first (normal path); only act when it cannot. A row the menu hides
            // still matches its key and runs nothing: Close Tab with no tab selected, where ⌘W is the
            // window's (FileMenu.shows, #644). When a shared shortcut chose a command behind a menu bar
            // item (e.g. New Group with Tab over Find Next on ⌘G, #2368), skip the menu bar so the earlier
            // item does not steal the key.
            let rowHidden = !FileMenu.shows(action.id, tabSelected: self.store.selectedTabID != nil, cards: self.store.settings.folderCards)
            if !rowHidden, !resolved.bypassesMenuBar, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return nil }
            // A dimmed row's key goes on to an extension that has it, as in Arc: Obsidian Web Clipper's ⌘⇧O in a
            // browser window, where Show Little Window "Open In" Menu can't run (#744).
            if !resolved.bypassesMenuBar, ExtensionCommands.extensionTakes(craMenuRanIt: false, craRowHidden: rowHidden), self.runExtensionCommand(event) { return nil }
            self.perform(action.id)
            return nil
        }
    }

    /// Context for disambiguating commands that share a shortcut (SharedShortcut, #2368).
    private func sharedShortcutContext(for event: NSEvent) -> SharedShortcut.Context {
        let window = event.overlayOrWindow ?? event.window ?? NSApp.keyWindow
        let inLittle = keyLittleWindow != nil
            || ExtensionPopupWindow.isPopup(window)
            || (window != nil && littleWindows.contains { !$0.isParked && ($0.window === window || window?.hangs(on: $0.window) == true || ($0.window?.drawnIn === window && $0.hasKeysInWindow)) })
        if inLittle { return SharedShortcut.Context(littleWindowInFront: true) }
        if window?.firstResponder is NSText { return SharedShortcut.Context() }
        var owner: MainWindowController?
        var cursor = window
        while let w = cursor, owner == nil {
            if let m = mainWindows.first(where: { $0.window === w }) { owner = m; break }
            cursor = w.parent
        }
        guard let browser = owner ?? (window == nil ? main : nil) else { return SharedShortcut.Context() }
        return SharedShortcut.Context(
            canGroupPickedRows: canGroupPickedRows(in: browser),
            findOpen: browser.overlay.findVisible,
            littleWindowInFront: false
        )
    }

    /// Whether the browser window's focused space has picked sidebar rows that can form a new group.
    private func canGroupPickedRows(in browser: MainWindowController) -> Bool {
        let space = browser.focusedSpaceID
        let picked = browser.sidebarUI.multiSelection.filter { store.spaceID(ofItem: $0) == space }
        guard !picked.isEmpty else { return false }
        let order = store.pickableRows(in: space, window: browser.windowID).map(\.id)
        let targets = TabGroupEdits.targetsForNewGroup(picked: picked, order: order, folders: store.folderChain(of:), open: nil)
        switch targets.count {
        case 0: return false
        case 1: return store.newGroupPlace(with: targets[0]) != nil
        default: return store.newGroupPlace(with: targets) != nil
        }
    }

    /// ⌥← and ⌥→, the keystrokes Logi Options+ types for an MX Master's back and forward
    /// buttons (issue #233). A key goes to the focused page, not the view under the pointer,
    /// so the sidebar check is the pointer's. Over the sidebar that is the previous or next
    /// space; over a page it is history back and forward. A text field always keeps the key
    /// (⌥← moves by word, held or not). Other repeats are swallowed: holding the button must
    /// not walk every space.
    private func installSideButtonKeyMonitor() {
        guard sideButtonKeyMonitor == nil else { return }
        sideButtonKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let key = Shortcut.press(event)?.key ?? ""
            guard let offset = MouseButtonSpaceSwitch.offset(key: key, keyCode: event.keyCode,
                                                              modifiers: event.modifierFlags.rawValue) else { return event }
            let which = offset < 0 ? "back" : "forward"
            let editing = self.textFieldHasKey(event)
            let overSidebar = self.mainWindows.contains { $0.pointerOverSidebar() }
            // Typed on the keyboard it is the page's (YouTube's chapters, #714); only a mouse driver's posted one acts.
            let keyboard = MouseButtonSpaceSwitch.typedOnKeyboard(sourcePID: event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0)
            guard let action = MouseButtonSpaceSwitch.action(offset: offset, pointerOverSidebar: overSidebar, editingText: editing,
                                                              isRepeat: event.isARepeat, typedOnKeyboard: keyboard) else {
                if !event.isARepeat { CraLog.note("mouse key \(which): left for \(editing ? "text" : "the page, typed on the keyboard")") }
                return event
            }
            switch action {
            case .swallow:
                return nil
            case .switchSpace(let step):
                if let window = self.mainWindows.first(where: { $0.pointerOverSidebar() }) {
                    window.stepSidebarPage(step)
                }
                CraLog.note("mouse key \(which): switched space")
            case .history(let step):
                guard let browser = self.keyLittleWindow?.browser ?? self.keyMainWindow()?.currentBrowser else {
                    CraLog.note("mouse key \(which): history, no window in front")
                    return event
                }
                if step < 0 { browser.goBack() } else { browser.goForward() }
                CraLog.note("mouse key \(which): history")
            }
            return nil
        }
        // Logi Options+'s own Back and Forward (an MX Ergo's or MX Master's default) and a
        // trackpad's three-finger swipe between pages post a swipe event, not a button or a key.
        // Chromium's page view leaves `swipeWithEvent:` to Chrome's browser window, which Cra's
        // pages don't have, so nothing went back. A swipe goes to the page under the pointer and
        // stays in that page's own history, like Arc's mouse back button: a tab a link opened
        // doesn't close back to its opener here (only the toolbar's Back and ⌘[ do that, #273).
        sideButtonSwipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { [weak self] event in
            guard let self, let offset = MouseButtonSpaceSwitch.offset(swipeDeltaX: event.deltaX, deltaY: event.deltaY),
                  let target = event.window else { return event }
            let which = offset < 0 ? "back" : "forward"
            if let window = self.mainWindows.first(where: { $0.pointerOverSidebar() }) {
                window.stepSidebarPage(offset)
                CraLog.note("mouse swipe \(which): switched space")
                return nil
            }
            if let little = self.littleWindows.first(where: { !$0.isParked && $0.window != nil && (target === $0.window || target.hangs(on: $0.window) || $0.inWindowTakes(event)) }),
               let browser = little.browser {
                if offset < 0 { browser.goBack() } else { browser.goForward() }
            } else if let hit = self.mainWindows.lazy.compactMap({ m in m.pageTab(under: event).map { (main: m, id: $0) } }).first {
                let browser = hit.main.browsers.runtime(for: hit.id)?.browser
                if offset < 0 { browser?.goBack() } else { browser?.goForward() }
            } else {
                return event
            }
            CraLog.note("mouse swipe \(which): history")
            return nil
        }
    }

    /// The main window that owns the key window (itself, or its page's child window).
    private func keyMainWindow() -> MainWindowController? {
        var w = NSApp.keyWindow
        while let window = w {
            if let m = mainWindows.first(where: { $0.window === window }) { return m }
            w = window.parent
        }
        return nil
    }

    /// The clipboard ⌥⌘V reads: the Mac's, or with CRA_TEST_PASTEBOARD a named one of the test copy's own,
    /// so a scenario never touches what the user copied (cra://debug?setPasteboard=). It starts empty: macOS keeps a
    /// named one until logout, with what the scenario's last run left there (capture-menu-stays passed only once, #2154).
    static let pasteboard: NSPasteboard = {
        guard let name = ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] else { return .general }
        let own = NSPasteboard(name: NSPasteboard.Name(name))
        own.clearContents()
        return own
    }()

    /// Pastes ⌥⌘V has made, numbering its log lines for a scenario (#1217).
    private var pasteAndGoPastes = 0

    /// ⌥⌘V: the clipboard as a new tab, an address or a search, or a paste where you type (#610).
    func pasteAndGo(clipboard: String?, in main: MainWindowController) {
        // The key window's field, or with none (Cra in the background) the shown page's.
        let window = NSApp.keyWindow ?? main.currentBrowser?.hostWindow ?? main.window
        switch PasteAndGo.outcome(typing: textFieldHasKey(in: window), clipboard: clipboard) {
        case .paste:
            pasteAndGoPastes += 1
            CraLog.note("paste and go: pasted into the field (\(pasteAndGoPastes))")
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case .open(let text):
            CraLog.note("paste and go: \(main.isAddress(text) ? "address" : "search")")
            main.sidebarActions.openTyped(text)
        case .nothing:
            CraLog.note("paste and go: nothing to open")
            NSSound.beep()
        }
    }

    /// A text field, or a page input, has the key: ⌥← moves by word there, and ⌘Z undoes text
    /// rather than the last closed tab. Chromium's page view reports its ui::TextInputType (0 = none).
    private func textFieldHasKey(_ event: NSEvent) -> Bool { textFieldHasKey(in: event.window ?? NSApp.keyWindow) }

    private func textFieldHasKey(in window: NSWindow?) -> Bool {
        window?.firstResponder is NSText || pageFieldHasKey(in: window)
    }

    /// The key was typed in DevTools: docked in a card or a Little Window, or in a window of their own.
    private func devToolsHaveKeys(_ event: NSEvent) -> Bool {
        guard let window = event.window ?? NSApp.keyWindow, let view = window.firstResponder as? NSView else { return false }
        return EmbeddedDevTools.contains(view) || mainWindows.contains { $0.browsers.isDevToolsWindow(window) }
            || littleWindows.contains { $0.devToolsView?.window === window && $0.window !== window }
    }

    /// A page's own input has the key, not one of Cra's fields.
    private func pageFieldHasKey(in window: NSWindow?) -> Bool {
        // Safari's engine: WebKit gives its view an input context only while something editable has the focus.
        if let web = window?.firstResponder as? CraWebView { return web.inputContext != nil }
        guard let view = window?.firstResponder as? NSView, NSStringFromClass(type(of: view)) == "RenderWidgetHostViewCocoa",
              view.responds(to: NSSelectorFromString("textInputType")) else { return false }
        return (view.value(forKey: "textInputType") as? Int ?? 0) != 0
    }

    /// A key before the page sees it: Cra takes native window commands, the shortcuts that prefer
    /// Cra, and Use Both's second press of a shortcut the page kept (Settings ▸ Shortcuts, #374).
    /// The rest go to the page and come back through handleUnhandledKey if it leaves them alone.
    /// An extension's shortcut (chrome://extensions/shortcuts) pressed in a browser window: the ones that
    /// open its popup run as a click on its button does (#701); its own commands (chrome.commands.onCommand) go to
    /// the extension through the engine, with the page as the active tab. Global ones are the system's hot keys.
    /// Close Tab or Close Window typed in an extension's popup: the popup closes, not the tab behind it (#727). Chrome's
    /// bubble has the keyboard and would take the key before Cra's menu.
    private func closesExtensionPopup(_ event: NSEvent) -> Bool {
        guard !event.isARepeat, let id = bindings.action(for: event)?.id, ["closeTab", "closeWindow"].contains(id),
              ExtensionPopupWindow.closes(forCloseCommandIn: event.window ?? NSApp.keyWindow) else { return false }
        CraLog.note("extension popup: \(id) closes it")
        return true
    }

    /// Returns keyboard focus to a Peek still in front on the browser window an extension's popup hung from (#2304).
    func extensionPopupDismissed(over host: NSWindow?, cause: ExtensionPopupFocus.CloseCause) {
        var current = host, depth = 0
        while let w = current, depth < 8 {
            depth += 1
            if let main = mainWindows.first(where: { $0.window === w }) {
                main.returnFocusToPeekAfterExtensionPopup(cause: cause)
                return
            }
            let drawn = w.drawnIn
            current = drawn !== w ? drawn : w.parent
        }
    }

    /// A key a page in a browser window is about to get (the engine's key hook, before the page): an extension's shortcut
    /// comes first, as in Chrome and Arc. Cra hands ⌘ keys to the page that has the keyboard before the app-wide watch
    /// that runs extensions' shortcuts sees them (CraApplication.sendEvent), so the clipper's ⌘⇧O, and any ⌘ key set for
    /// "Activate the extension", reached only the page and then Cra's own command (#744). A key whose Cra row can run
    /// here stays Cra's.
    func runExtensionCommandBeforePage(_ event: NSEvent) -> Bool {
        // Typing: an extension's shortcut always holds ⌘, ⌥ or ⌃.
        guard !event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        let action = bindings.action(for: event)
        let hidden = action.map { !FileMenu.shows($0.id, tabSelected: store.selectedTabID != nil, cards: store.settings.folderCards) } ?? false
        let canRun = action.map { a in menuRow(a.id).map { validateMenuItem($0) } ?? true }
        guard ExtensionCommands.extensionTakesBeforePage(craRowCanRun: canRun, craRowHidden: hidden) else { return false }
        return runExtensionCommand(event)
    }

    /// The menu bar's row for one of Cra's commands, if it has one.
    private func menuRow(_ id: String) -> NSMenuItem? {
        func find(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.representedObject as? String == id, item.target === self { return item }
                if let sub = item.submenu, let found = find(sub) { return found }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(find)
    }

    /// The key press an extension's shortcut last ran for: the app-wide watch and the page's key hook can both see one.
    private var extensionCommandPress: TimeInterval?

    /// The person ran one of a profile's extensions: what it opens next is theirs, not a start-up page (#1558).
    func noteExtensionUse(profile: String) {
        startUpPages?.extensionUsed(profile: profile, at: Date())
    }

    private func runExtensionCommand(_ event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .option, .control])
        // In the browser window, or in an extension's popup over it: its shortcut there closes it (#1654).
        guard !held.isEmpty, !event.isARepeat, let main,
              event.window === main.window || event.window?.parent === main.window || ExtensionPopupWindow.isPopup(event.window) else { return false }
        if extensionCommandPress == event.timestamp { return true }
        // chrome://extensions/shortcuts records a key by its press: Chrome holds its shortcuts back there.
        if main.selectedTab?.tab?.url.hasPrefix("chrome://extensions") == true { return false }
        let path = store.profilePath(profile: main.focusedSpace.profileID)
        guard let json = CraEngineRuntime.preference("extensions.commands", forProfile: path) else { return false }
        let bindings = ExtensionCommands.bindings(prefJSON: json)
        guard !bindings.isEmpty,
              let binding = ExtensionCommands.binding(in: bindings, characters: event.charactersIgnoringModifiers ?? "",
                                                      keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue) else { return false }
        extensionCommandPress = event.timestamp
        noteExtensionUse(profile: main.profileDirectoryName)
        guard ExtensionCommands.opensPopup(binding.command) else {
            // Its own command: the engine delivers it to the extension with this page as the active tab (engine -19).
            let page = main.currentBrowser
            let sent = page?.responds(to: #selector(CraBrowser.runExtensionCommand(_:extension:))) == true
                && page?.runExtensionCommand(binding.command, extension: binding.extensionID) == true
            CraLog.note("extension command \(binding.extensionID.prefix(8)) \(binding.command): \(sent ? "sent" : "not sent")")
            return sent
        }
        CraLog.note("extension command \(binding.extensionID.prefix(8)): opens its popup")
        main.runExtensionAction(binding.extensionID, withoutButton: true)
        return true
    }

    /// The page Handoff offers: a Little Window's or Peek's while it is in front, else the active window's selected tab.
    private func handoffPage() -> HandoffPublisher.Page? {
        if let little = keyLittleWindow {
            return .init(address: little.state.url, offTheRecord: little.browser?.isIncognito ?? false)
        }
        guard let main else { return nil }
        return .init(address: main.selectedTab?.tab?.url ?? "", offTheRecord: main.isIncognito)
    }

    /// ⌃⌘ and an arrow (SplitPaneFocus) while a split shows and the shortcut prefers Cra: runs it, before the page's view
    /// has the key at all (CraWindow.sendEvent).
    func movesPaneFocusBeforePage(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control),
              let action = bindings.action(for: event), SplitPaneFocus.Direction(action: action.id) != nil,
              bindings.priority(of: action.id) == .preferCra else { return false }
        return handleReservedKey(event)
    }

    func handleReservedKey(_ event: NSEvent) -> Bool {
        if performNativePageShortcut(event) { return true }
        guard let action = bindings.action(for: event) else { return false }
        // With no other pane to go to, a page keeps the keys.
        if SplitPaneFocus.Direction(action: action.id) != nil, store.selectedTabID.flatMap({ store.splitContaining($0) }) == nil { return false }
        let priority = bindings.priority(of: action.id)
        let takes: Bool
        if priority == .useBoth, !event.isARepeat, priority.takesBeforeDevTools(action.id), devToolsHaveKeys(event) {
            takes = true
        } else if priority == .useBoth {
            takes = useBoth.beforePage(action.id, at: event.timestamp, isRepeat: event.isARepeat)
            if !takes, !event.isARepeat { watchUseBoth(action, pressedAt: event.timestamp, window: event.window) }
        } else if ShortcutPriority.pageFieldFirst.contains(action.id) {
            // A page's text field gets these first: ⌥⌘V is Google Sheets' Paste format only (#1217), ⇧⌘↑ selects to its start.
            let pageField = pageFieldHasKey(in: event.window ?? NSApp.keyWindow)
            takes = priority.takesBeforePage(action.id, pageFieldHasKeys: pageField)
            if !takes, pageField, action.id == "pasteAndGo" { CraLog.note("paste and go: the page's field gets it first") }
        } else {
            takes = priority.takesBeforePage()
        }
        guard takes else { return false }
        perform(action.id)
        return true
    }

    /// Quit, Hide, Hide Others, Minimize and Full Screen, as buildMenus makes them (`beforePage`).
    private var nativePageShortcuts: [NSMenuItem] = []

    /// A page can't keep the keys of the app and window commands macOS gives every app: Quit, Hide,
    /// Hide Others and Minimize run before the page sees them, so a page that cancels every key
    /// still lets Cra quit, hide and minimize (#480). Arc does the same with ⌘Q and ⌘M (measured
    /// 17 Nov 2026, Arc 1.172.2). Full Screen's keys go first only to leave full screen: Arc lets a
    /// page keep ⌃⌘F to enter it, and Chrome reserves it only in full screen
    /// (BrowserCommandController::IsReservedCommandOrKey). Keys the user gave a Cra shortcut are
    /// that shortcut's, with its own priority (Settings ▸ Shortcuts, #374).
    private func performNativePageShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, bindings.action(for: event) == nil else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        guard !modifiers.isEmpty else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased()
        let typed = event.characters?.lowercased()
        func matches(_ item: NSMenuItem) -> Bool {
            let equivalent = item.keyEquivalent
            let letter = equivalent.lowercased()
            guard letter == key || letter == typed else { return false }
            // AppKit also lets a menu encode Shift with an uppercase letter.
            var mask = item.keyEquivalentModifierMask
            if equivalent != letter { mask.insert(.shift) }
            return mask == modifiers
        }
        let shortcut = nativePageShortcuts.lazy.compactMap { item -> NSMenuItem? in
            if matches(item) { return item.copy() as? NSMenuItem }
            // macOS also installs an alternate for Full Screen (Fn+F and Control-Command-F).
            guard item.action == #selector(NSWindow.toggleFullScreen(_:)) else { return nil }
            return item.menu?.items.first { $0.action == item.action && matches($0) }?.copy() as? NSMenuItem
        }.first
        guard let shortcut else { return false }
        if shortcut.isAlternate { shortcut.isAlternate = false }

        if shortcut.action == #selector(NSWindow.performMiniaturize(_:)) || shortcut.action == #selector(NSWindow.toggleFullScreen(_:)) {
            // Chromium's page may own the keyboard in a child window. Act on its Cra window.
            // Stop at a Little Window or Peek before reaching the browser window behind it.
            var target = event.window ?? NSApp.keyWindow
            while let parent = target?.parent, !(target is CraWindow), !(target is LittleWindow) {
                target = parent
            }
            guard let target else { return false }
            if shortcut.action == #selector(NSWindow.toggleFullScreen(_:)), !target.styleMask.contains(.fullScreen) { return false }
            shortcut.target = target
        }

        // A menu of its own runs the native item alone, validated as the menu bar's is: Cra's quit
        // rules (Keep in menu bar, Quit Cra?) and whether the window can minimize (a Peek can't).
        let menu = NSMenu()
        menu.addItem(shortcut)
        menu.update()
        guard shortcut.isEnabled else { return false }
        return menu.performKeyEquivalent(with: event)
    }

    /// Use Both: a press the page hasn't handed back by UseBothPresses.offerAfter was the page's. Cra
    /// says so in the window it was pressed in, as Arc's `webContentConsumedHotkey` toast does
    /// ("[⌘S] again to Hide Sidebar", with "Edit the shortcut ↗" under it, #2135), and takes the next press while it shows.
    private func watchUseBoth(_ action: KeyAction, pressedAt: TimeInterval, window: NSWindow?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + UseBothPresses.offerAfter) { [weak self, weak window] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard useBoth.pageKept(action.id, pressedAt: pressedAt, now: now, offerTime: ShinyToast.visibleFor) else { return }
            CraLog.note("shortcut \(action.id): the page kept it, Use Both offers the next press")
            let keys = bindings.action(action.id)?.primary?.display ?? ""
            let edit = ShinyToast.Action(title: ExitShortcut.editTitle) { [weak self] in self?.showShortcutSettings(action.id) }
            let cap = (keys: keys, after: UseBothPresses.againText(L10n.lookup(action.name)))
            // The page is a child window of the browser window or Little Window it shows in.
            var w = window
            while let x = w {
                if let little = littleWindows.first(where: { $0.window === x || ($0.window?.drawnIn === x && $0.hasKeysInWindow) }) { little.showToast("", keyCap: cap, accessory: edit); return }
                if let m = mainWindows.first(where: { $0.window === x }) { m.showToast("", keyCap: cap, accessory: edit); return }
                w = x.parent
            }
            main.showToast("", keyCap: cap, accessory: edit)
        }
    }

    /// A slow page handed back a Use Both press after Cra offered it: Cra runs it now, so the toast that
    /// offered it goes, wherever it shows (#2135).
    private func dropUseBothToast(_ id: String) {
        guard let name = bindings.action(id)?.name else { return }
        let text = UseBothPresses.againText(name)
        let toasts = mainWindows.map(\.toast) + littleWindows.map(\.toast)
        for toast in toasts where toast.isShown && toast.keyCap?.after == text { toast.dismiss() }
        CraLog.note("shortcut \(id): the page handed it back late, its toast goes")
    }

    /// Keys the page let through (the bridge's KeyEvent). Anything we know runs here;
    /// returning false lets the bridge pass the key on to the menu bar (⌘Q, ⌘H…).
    func handleUnhandledKey(_ event: NSEvent) -> Bool {
        if event.isNextWindowKey { return false }
        if undoClosedTab(event) { return true }
        let resolved = bindings.resolvedAction(for: event)
        // Chromium's page view takes every key equivalent before the menu bar, ⌘ or not, and
        // hands one the page left alone back to the menu bar through its own window's command
        // dispatcher (⌘C, ⌘V, ⌘A, ⌘Z exist only as Edit menu items). An embedded page sits in
        // Cra's window, which has none, so it goes to the menu bar here, first: the menu runs
        // the keys it shows, which AppKit fits to the keyboard layout (Turkish Q: Zoom In ⌘.,
        // Stop ⌘ç, Back ⌘ğ), the way the sidebar's keys go (GitHub #212). ⌃, ⌥ and F-keys too:
        // a System Settings App Shortcut such as ⌃` for Hide/Show Sidebar is a menu key (#253).
        // Skip the menu bar when a shared shortcut resolved to a command behind a menu item (#2368).
        if resolved?.bypassesMenuBar != true,
           !event.modifierFlags.intersection([.command, .control, .option, .function]).isEmpty,
           let window = event.window ?? NSApp.keyWindow,
           !window.responds(to: NSSelectorFromString("commandDispatcher")),
           NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
            return true
        }
        if let action = resolved?.action {
            perform(action.id)
            return true
        }
        return false
    }

    /// Arc: ⇧⌘T brings back the tab closed last, whether pinned, archived or a closed Peek. A Peek grows from the
    /// pointer (`pointer`, screen coordinates; the mouse's own unless a test gives one) and closes back into it (#944).
    /// `undo` is ⌘Z's (undoClosedTab): after Delete Folder it brings the folder back with its tabs at once. In an
    /// Incognito window it brings back the tab closed there last, kept in memory only (#1369). After one ⌘W on picked tabs
    /// it brings all of them back as the ⌘W found them: picked, with the one in front in front (ReopenClosedPicks).
    func reopenClosedTab(pointer: NSPoint? = nil, undo: Bool = false, in browser: MainWindowController? = nil) {
        guard let owner = browser ?? main else { return }
        let peek = owner.closedPeek
        let outcome = store.reopenLastClosed(in: owner.windowID, peek: peek, undo: undo)
        // The picks of one ⌘W come back picked, so a second ⌘W closes them together again (ReopenClosedPicks).
        let picks = store.takeReopenedPicks()
        if !picks.isEmpty {
            owner.sidebarUI.clearPicks(anchor: store.selectedTabID(window: owner.windowID))
            owner.sidebarUI.multiSelection = picks
            owner.sidebarUI.openWhenPicked = store.selectedTabID(window: owner.windowID)
        }
        if case .peek(let url, let tabID)? = outcome {
            let history = owner.closedPeek?.history
            owner.closedPeek = nil
            if let tabID, store.item(tabID) != nil { store.selectTab(tabID, window: owner.windowID) }
            openPeek(url: url, over: owner, fromTab: tabID, reopenedAt: pointer ?? NSEvent.mouseLocation, history: history)
        }
    }

    /// Arc: ⌘Z brings back the tab you closed last (closing registers an undo, GitHub #21), undoes
    /// the last Tidy, puts back an empty space Delete Space took (#2320), or a favorite taken off with Remove Favorite
    /// (#806), unless the keyboard
    /// is in something with text to undo: a text field, or an editable element in a page (Chromium's
    /// page view reports its ui::TextInputType, 0 = none). On an Easel, ⌘Z undoes canvas edits instead. On Open folders on
    /// cards, ⌘Z right after New Group with Tab or New Group with N Tabs takes the group back, also from the group's name
    /// field while nothing is typed there (TabGroupEdits.undoesFromNameField).
    private func undoClosedTab(_ event: NSEvent, in browser: MainWindowController? = nil) -> Bool {
        guard Shortcut("z", .command).matches(event), !easelHasKey(event), let owner = browser ?? main else { return false }
        if textFieldHasKey(event) { return undoNewGroupFromNameField(event, in: owner) }
        // The last thing to undo may be a new group or a tidy (Arc's "Undo Tidy Tabs"); a tab closed since comes first.
        if undoNewGroup(in: owner) || store.undoTidy() || undoDeleteSpace(in: owner) || undoRemoveFavorite(in: owner) { return true }
        // ⇧⌘T's reopen, counted as its use, but with ⌘Z's own step after Delete Folder (#1207).
        store.recordCommandUse("reopenClosedTab")
        reopenClosedTab(undo: true, in: owner)
        return true
    }

    /// ⌘Z's undo of New Group with Tab or New Group with N Tabs in the front window, unless a Peek closed since comes back
    /// first. A name field still open on the group closes as Escape closes it, whether or not it has the keyboard.
    private func undoNewGroup(in owner: MainWindowController) -> Bool {
        guard keyLittleWindow == nil else { return false }
        let group = store.groupToUndo
        let peek = owner.closedPeek
        guard store.undoNewGroup(peek: peek) else { return false }
        if owner.sidebarUI.renamingID == group { owner.sidebarUI.renamingID = nil }
        return true
    }

    /// ⌘Z typed in the name field New Group opens, before a name is typed there: the group goes. Any other ⌘Z in a text
    /// field is the field's.
    private func undoNewGroupFromNameField(_ event: NSEvent, in owner: MainWindowController) -> Bool {
        let typed = ((event.window ?? NSApp.keyWindow)?.firstResponder as? NSText)?.string ?? ""
        let group = store.groupToUndo
        return TabGroupEdits.undoesFromNameField(renaming: owner.sidebarUI.renamingID, typed: typed, made: group,
                                                 name: group.flatMap { store.item($0)?.title }) && undoNewGroup(in: owner)
    }

    /// ⌘Z's Delete Space undo in the front window, unless something closed since comes back first.
    private func undoDeleteSpace(in owner: MainWindowController) -> Bool {
        guard keyLittleWindow == nil, !owner.isStandalone else { return false }
        return store.undoDeleteSpace(in: owner.windowID, peek: owner.closedPeek)
    }

    /// ⌘Z's Remove Favorite undo in the front window, unless something closed since comes back first.
    private func undoRemoveFavorite(in owner: MainWindowController) -> Bool {
        guard keyLittleWindow == nil, !owner.isIncognito else { return false }
        let peek = owner.closedPeek
        return store.undoRemoveFavorite(in: owner.windowID, peek: peek)
    }

    private func easelHasKey(_ event: NSEvent) -> Bool { easelHasKey(in: event.window ?? NSApp.keyWindow) }

    private func easelHasKey(in window: NSWindow?) -> Bool {
        let responder = window?.firstResponder
        if responder is EaselSheetView || responder is EaselCanvasView { return true }
        if let view = responder as? NSView {
            var curr: NSView? = view
            while let c = curr {
                if c is EaselSheetView || c is EaselCanvasView { return true }
                curr = c.superview
            }
        }
        if let main = window?.windowController as? MainWindowController, main.currentBrowser is EaselBrowser {
            return true
        }
        if let little = window?.windowController as? LittleWindowController, little.browser is EaselBrowser {
            return true
        }
        return false
    }

    /// The focused space's picked rows in sidebar order, or `open` alone with nothing picked (#2368).
    private func rowsToGroup(open: UUID?) -> [UUID] {
        let space = main.focusedSpaceID
        let picked = main.sidebarUI.multiSelection.filter { store.spaceID(ofItem: $0) == space }
        let order = store.pickableRows(in: space, window: main.windowID).map(\.id)
        return TabGroupEdits.targetsForNewGroup(picked: picked, order: order, folders: store.folderChain(of:), open: open)
    }

    /// A new group on cards holding `rows`. The picks are cleared so Escape reaches its name field.
    private func groupRows(_ rows: [UUID]) {
        let group: UUID? = switch rows.count {
        case 0: nil
        case 1: store.newGroup(with: rows[0])
        default: store.newGroup(with: rows)
        }
        guard let group else { NSSound.beep(); return }
        if !main.sidebarUI.multiSelection.isEmpty { main.sidebarUI.clearPicks() }
        main.sidebarUI.renamingID = group
    }

    func perform(_ id: String) {
        // A Use Both press the page left alone comes back by OnKeyEvent or, redispatched by Chromium,
        // through the menu bar: either way it ends here, so the page didn't keep it (#374).
        if useBoth.pageLeft(id) { dropUseBothToast(id) }
        if let tab = PinnedTabShortcut.tabID(for: id) {
            guard let main, bindings.action(id) != nil, bindings.canSwitchToTab(tab) else { return }
            if main.commandBar.isOpen { main.commandBar.close() }
            store.selectTab(tab, window: main.windowID)
            return
        }
        // A Tabs row dimmed in the menu does nothing from its shortcut or the command bar either, and
        // isn't counted as used (#622).
        if tabsMenuState(id)?.enabled == false { return }
        if let dialog = NSApp.keyWindow as? DialogPanel, ["closeTab", "closeWindow"].contains(id) {
            dialog.close()
            return
        }
        store.recordCommandUse(id)
        // A shortcut that moves the window to another tab closes the command bar over it, as Arc's does when the
        // focus moves (#1428): ⌘Y, ⌘1, ⌃Tab. One that works in the bar keeps it, and so does a space switch, which
        // the bar follows (#721; CommandBarShortcut).
        let barWindow = main
        // ⌃Tab closes it before the switcher comes up, since the tab it picks comes only when ⌃ is let go (#1759).
        if let barWindow, CommandBarShortcut.closesBarAtOnce(action: id, openBefore: barWindow.commandBar.isOpen) {
            CraLog.note("command bar: \(id) brings up the tab switcher, the bar closes")
            barWindow.commandBar.close()
        }
        let barOpen = barWindow?.commandBar.isOpen == true, tabBefore = barWindow?.selectedTab?.id
        let spaceBefore = barWindow?.focusedSpaceID, openingsBefore = barWindow?.commandBar.openings
        defer {
            if let barWindow, CommandBarShortcut.closesBar(openBefore: barOpen, openAfter: barWindow.commandBar.isOpen,
                                                           tabBefore: tabBefore, tabAfter: barWindow.selectedTab?.id,
                                                           spaceChanged: barWindow.focusedSpaceID != spaceBefore,
                                                           openedBar: barWindow.commandBar.openings != openingsBefore) {
                CraLog.note("command bar: \(id) moved to another tab, the bar closes")
                barWindow.commandBar.close()
            }
        }
        // An extension's own window (Arc: BrowserExtensionWindowController.closeCurrentItem:)
        // closes on ⌘W instead of the tab behind it.
        if ["closeTab", "closeWindow"].contains(id), let key = NSApp.keyWindow, CraEngineRuntime.isExtensionWindow(key) {
            key.performClose(nil)
            return
        }
        // DevTools undocked into a window of their own close on ⌘W, as Chrome's and Arc's do, not the tab they
        // inspect: the menu bar takes ⌘W before the window does, and Close Tab closed the page under them (#2150).
        if ["closeTab", "closeWindow"].contains(id), let devTools = keyUndockedDevToolsWindow {
            CraLog.note("close tab: undocked devtools")
            devTools.performClose(nil)
            return
        }
        // Chrome's Task Manager in front closes on ⌘W, not the tab in the browser window behind it (#2571).
        if ["closeTab", "closeWindow"].contains(id), let key = NSApp.keyWindow,
           ChromiumDialog.takesCloseCommand(className: NSStringFromClass(type(of: key)), styleMask: key.styleMask.rawValue,
                                            hasParent: key.parent != nil) {
            CraLog.note("close tab: chrome window")
            key.performClose(nil)
            return
        }
        // An extension's popup in front, its menu item picked (#727).
        if ["closeTab", "closeWindow"].contains(id), ExtensionPopupWindow.closes(forCloseCommandIn: NSApp.keyWindow) { return }
        // Settings in front closes on ⌘W, not the tab in the browser window behind it. With a
        // sheet up (an open panel) nothing closes: the sheet is answered first.
        if ["closeTab", "closeWindow"].contains(id), settingsInFront {
            if let settings = settingsWindow, settings.attachedSheet == nil {
                CraLog.note("close tab: settings")
                settings.performClose(nil)
            }
            return
        }
        // Every page in every window, whichever window is key (#438).
        if id == "pauseAllMedia" { pauseAllMediaFromCommand(); return }
        // A key Little Window takes the page/window actions first (⌘W, ⌘L, ⌘R…).
        if let little = keyLittleWindow, little.handle(action: id) { return }
        if waitsForUnlock(id) { return NSSound.beep() }
        if let entry = LiveFolderPluginStore.shared.entry(forCommand: id) {
            guard !main.isStandalone else { return }
            SidebarMenus.addPluginFolder(entry, space: store.focusedSpace.id, store: store, window: main.window)
            return
        }
        let current = store.selectedTabID
        switch id {
        case "newLittleWindow": openLittleWindow(url: "")
        case "closeLittleWindows": closeLittleWindows()
        case "promoteLittleWindow", "littleWindowOpenInMenu": break  // only meaningful while a little window is key
        case "newTab":
            // A second ⌘T closes the ⌘T bar, as Arc's does (#2010; CommandBarShortcut.newTabClosesBar).
            if CommandBarShortcut.newTabClosesBar(openMode: main.commandBar.isOpen ? main.commandBar.mode : nil,
                                                  overPage: !main.commandBarOnHome && !main.commandBar.compact) {
                CraLog.note("command bar: ⌘T again, the bar closes")
                main.commandBar.close()
            } else {
                main.openCommandBar(.newTab)
            }
        case "newWindow": openNewWindow()
        case "newIncognitoWindow": openNewWindow(incognito: true)
        case "newBlankWindow": openNewWindow(blank: true)
        case "editURL": main.openCommandBar(.editURL)
        case "newFolder":
            guard !main.isBlank else { break }
            // Picked tabs go in the new folder, as in Arc 1.152.0 (real clicks, #2516).
            let picks = rowsToGroup(open: nil)
            if store.settings.folderCards, !picks.isEmpty { groupRows(picks); break }
            // On Open folders on cards Dia's New Group: an empty Group N at the top of Today, its name ready to type.
            if store.settings.folderCards {
                if let group = store.newGroup(inSpace: store.focusedSpace.id) { main.sidebarUI.renamingID = group } else { NSSound.beep() }
                break
            }
            // Arc's New Folder: at the end of Pinned, its name ready to type (#1649).
            guard let f = store.newFolder(inSpace: store.focusedSpace.id) else { break }
            if !picks.isEmpty {
                store.withPinningWindow(main.windowID) { store.moveItems(picks, to: f.id, index: nil) }
                main.sidebarUI.clearPicks()
            }
            main.sidebarUI.renamingID = f.id
        case "newSpace": main.beginSpaceCreation()
        case "newProfile": if !main.isIncognito, let w = main.window { main.showNewProfileDialog(over: w) }
        case "share": main.shareSelectedPage()
        case "newBoost": main.openBoostEditor()
        case "newEasel":
            guard !main.isIncognito else { break }
            let easel = EaselFiles.create()
            _ = store.createTab(url: easel.url, title: easel.title, select: true, window: main.windowID)
        case SafariEngineCommand.id: main.runSafariEngineCommand()
        case ReplacePinCommand.id:
            // The tab in front's page becomes its pinned page, as the context menu's Replace Pinned URL with Current (#1537).
            if let id = main.selectedTabID { store.setPinnedHomeToCurrent(id) }
        case NewDocumentApp.commandID:
            // The profile's "New documents" app, in a new tab of the current space (#375).
            guard !main.isIncognito,
                  let doc = store.settings.newDocumentApp(profileID: store.profileID(space: main.focusedSpaceID)) else { break }
            _ = store.createTab(url: doc.url, select: true, window: main.windowID)
        // From the menu bar or the command bar the theme editor grows from its middle, not from where the click was.
        case "editTheme": if !main.isStandalone { main.showSpaceStyleEditor(space: store.focusedSpace, click: nil) }
        case "renameSpace": if !main.isStandalone { main.showRenameSpaceDialog(space: store.focusedSpace) }
        case "changeProfile": if !main.isStandalone { main.showChangeProfileDialog(forSpace: store.focusedSpace.id) }
        case "deleteSpace": if !main.isStandalone { confirmDeleteSpace(store.focusedSpace) }
        case SpaceLockCommand.toggle, SpaceLockCommand.remove: performSpaceLock(id)
        case "manageSpaces": if !main.isStandalone { main.showManageSpaces() }
        case "closeTab":
            // Arc: "Close current tab or window". With the command bar open over a tab, ⌘W closes the bar,
            // as Escape does, and the tab stays (#497); a window with no tab closes, bar and all (#644).
            // On the home page the bar is the page's own search, so the tab goes at once.
            let target = FileMenu.closeTab(commandBarOpen: main.commandBar.isOpen, tabSelected: current != nil,
                                           barInPage: main.commandBarOnHome,
                                           spaceLocked: store.isLocked(space: main.focusedSpaceID))
            CraLog.note("close tab: \(target.rawValue)")
            switch target {
            case .commandBar: main.commandBar.close()
            case .tab: main.closeCurrentTab()
            case .window: main.window?.performClose(nil)
            case .nothing: break
            }
        case "closeWindow": main.window?.performClose(nil)
        case "reopenClosedTab": reopenClosedTab()
        case "copyURL":
            // With the command bar open on a page's row, that page's address, and the bar closes, as Arc's (#1758).
            let bar = main.commandBar
            let row = bar.isOpen && bar.result.items.indices.contains(bar.selectedIndex) ? bar.result.items[bar.selectedIndex] : nil
            if case .commandBarRow(let url) = CopyURL.source(commandBarOpen: bar.isOpen, rowURL: row?.url, rowIsPage: row?.isPage == true) {
                let clean = CleanURL.withoutTrackers(url)
                CopyURL.put(clean, on: Self.pasteboard)
                CraLog.note("copy url: the command bar's row, \(CraLog.host(clean))")
                bar.close()
                main.showToast(L10n.tr("Copied Current URL"), action: .share(clean))
                break
            }
            // Arc: "Copy the current tab's URL without trackers"; with tabs picked in the sidebar,
            // every picked tab's, one per line ("Copied item links", #322).
            let ids = CleanURL.tabsToCopy(picked: main.sidebarUI.multiSelection,
                                          listed: store.listedTabIDs(in: main.focusedSpaceID, window: main.windowID), open: current)
            let urls = ids.compactMap { store.item($0)?.tab?.url }
            if urls.count > 1 {
                copy(CleanURL.links(urls))
                main.showToast(L10n.tr("Copied item links"))  // Arc's wording, lower case as in Arc
            } else if let url = urls.first.map(CleanURL.withoutTrackers) {
                CopyURL.put(url, on: Self.pasteboard)
                main.showToast(L10n.tr("Copied Current URL"), action: .share(url))
            }
        case "copyURLMarkdown":
            if let c = current, let it = store.item(c), let url = it.tab?.url {
                copy(CleanURL.markdown(title: it.displayTitle, url: url))
                main.showToast(L10n.tr("Copied URL as Markdown"))
            }
        case "copyURLQuote": main.copyURLAsQuote()
        case "pasteAndGo":
            // Read on the press: the user asked for the paste, so macOS lets it through or asks once.
            pasteAndGo(clipboard: Self.pasteboard.string(forType: .string), in: main)
        case "savePageAs": main.savePageAs()
        case "installApp": main.installPageAsApp()
        case PageWatchCommand.id: main.showNotifyMe()
        case "captureFullPage": main.captureFullPage()
        case "capturePortrait": main.capturePortrait()
        case "collapsePinned": if !main.isStandalone { store.togglePinnedCollapsed(main.focusedSpaceID) }
        case "revealTab": main.revealCurrentTab()
        case "resetSpaceTabs": main.resetAllPinnedTabs()
        case "collapseAllFolders": store.setAllFoldersExpanded(false, inSpace: main.focusedSpaceID, window: main.windowID)
        case "expandAllFolders": store.setAllFoldersExpanded(true, inSpace: main.focusedSpaceID, window: main.windowID)
        case "openExtensions":
            // From the keyboard with ⌘ held: Arc's picker (#709). The command bar's Return and a click carry no ⌘.
            let held = NSApp.currentEvent.map { $0.type == .keyDown && $0.modifierFlags.contains(.command) } ?? false
            main.openExtensions(commandHeld: held) { [bindings] e in bindings.action(for: e)?.id == "openExtensions" }
        case "manageExtensions": main.openExtensionsPage()
        case "cast": if main.currentBrowser?.runChromeCommand("IDC_ROUTE_MEDIA") != true { main.showToast(L10n.tr("Nothing to Cast")) }
        case "taskManager": openTaskManager()
        case "showArchive": main.showLibrary(.archive)
        case "clearArchive": SidebarMenus.confirmClearArchive(store)
        case "stayOnTop": main.toggleStayOnTop()
        case "allowAppleEventsJavaScript": store.settings.allowAppleEventsJavaScript.toggle()
        case "appearanceAutomatic": store.settings.websiteAppearance = .automatic
        case "appearanceLight": store.settings.websiteAppearance = .light
        case "appearanceDark": store.settings.websiteAppearance = .dark
        case "toggleDarkWebsites": store.settings.darkenWebsites.toggle()
        case "toggleDarkWebsiteForSite":
            let url = keyLittleWindow.map { $0.hasPage ? $0.currentURL : nil } ?? store.selectedTab?.tab?.url
            if let url, AdaptiveDarkPolicy.siteHost(of: url) != nil {
                store.settings.toggleAdaptiveDarkWebsite(url: url)
            }
        case "essentialShortcuts":
            EssentialShortcutsWindow.shared.show(bindings: bindings) { [weak self] in
                self?.showSettingsWindow()
                self?.settingsController?.show(SettingsPlace(.shortcuts))
            }
        case "revealData": NSWorkspace.shared.activateFileViewerSelecting([AppPaths.supportDir])
        // Arc's Release Notes (#1025): Cra's, in a new tab, from the Help menu or the ⌘T bar.
        case "releaseNotes":
            useNormalWindow()
            store.createTab(url: SiteLinks.tagged("https://crabrowser.app/release-notes", from: .helpMenu), select: true)
            main.showWindow(nil)
        case "copyAppInfo":
            copy(appInfo())
            main.showToast(L10n.tr("Copied Cra Info!"))  // Arc's `basicInfoCopied` toast, "Copied Arc Info!"
        case "print": main.currentBrowser?.print()
        case "capturePage": main.capturePage()
        case ChatGPTCommandBar.actionID: main.newChatGPTMessage()
        case "find": main.showFindBarForCommand()
        case "findNext": main.findNext(forward: true)
        case "findPrevious": main.findNext(forward: false)
        case "useSelectionForFind": main.useSelectionForFind()
        case "jumpToSelection": main.jumpToSelection()
        case "toggleSidebar": main.toggleSidebar()
        case "toggleToolbar": store.settings.showToolbar.toggle()
        case "toggleDeveloperMode": if let url = store.selectedTab?.tab?.url { store.settings.toggleDeveloperMode(url: url) }
        // A site picked to refresh ignoring the cache in Developer Mode's ⌄ menu does so on ⌘R and ↻ too (#942).
        case "reload":
            if store.selectedTab?.tab.map({ store.settings.refreshesIgnoringCache(url: $0.url) }) == true {
                CraLog.note("reload: ignoring the cache, as picked for this site")
                main.currentBrowser?.reloadIgnoringCache()
            } else {
                main.currentBrowser?.reload()
            }
        case "hardReload": main.currentBrowser?.reloadIgnoringCache()
        case "clearCache": main.currentBrowser?.clearSiteDataAndReload(.cache)
        case "clearCookies": main.currentBrowser?.clearSiteDataAndReload(.cookies)
        case "openPasswords":
            // The space's profile's passwords, searched for the site in front; from an incognito window, Default's whole
            // list in a normal one (#905).
            let page = PasswordManagerPage.address(forPage: main.selectedTab?.tab?.url, incognito: main.isIncognito)
            let profile = main.isIncognito ? "Default" : store.profileDirectoryName(space: main.focusedSpace.id)
            let window = useNormalWindow()
            openExtensionPage(page, window: window.windowID, profile: profile, singleton: true)
            window.showWindow(nil)
        case "clearSiteData": main.currentBrowser?.clearSiteDataAndReload(.siteData)
        // View ▸ Stop Loading while an agent's pill is up in the window: its Take Over (AgentPill).
        case "stop": if !main.takeOverFromAgent() { main.currentBrowser?.stopLoading() }
        case "zoomIn": main.zoom(in: true)
        case "zoomOut": main.zoom(in: false)
        case "resetZoom": main.resetPageZoom()
        case "viewSource": main.currentBrowser?.viewSource()
        // Like Arc: ⌥⌘I closes open DevTools; ⌥⌘J and Network switch to their panel and close
        // DevTools only when that panel already shows (DevToolsToggle.run).
        case "devTools": main.browsers.runDevTools(.toggle)
        case "jsConsole": main.browsers.runDevTools(.console)
        case "networkPanel": main.browsers.runDevTools(.network)
        case "inspectElement": main.browsers.runDevTools(.inspect)
        // Arc's Library is a mode of the window's sidebar; ⇧⌘J opens it on Downloads.
        case "openLibrary": main.toggleLibrary()
        // Arc's View History (⌘Y): Chromium's page in the space's profile, not the archive (#590).
        case HistoryPage.action:
            let fromIncognito = store.isIncognito(space: store.focusedSpaceID(window: main.windowID))
            let normal = useNormalWindow()
            let space = store.focusedSpaceID(window: normal.windowID)
            let open = fromIncognito ? store.visibleTabs(in: space).compactMap { t in
                t.tab.map { (id: t.id, url: $0.url, lastActive: $0.timeLastActiveAt ?? t.createdAt) }
            } : []
            if let tab = HistoryPage.reused(fromIncognito: fromIncognito, tabs: open) {
                store.selectTab(tab, in: space, window: normal.windowID)
            } else {
                _ = store.createTab(url: HistoryPage.url, select: true)
            }
            normal.showWindow(nil)
        // View Downloads (⇧⌘J) is a show/hide toggle like Open Library, as in Arc (LibraryShortcut, #649). The other
        // pages' commands (no key of their own) show their page: the command bar and scripts ask for a page.
        case "viewDownloads": main.toggleLibrary(.downloads)
        case "viewMedia": main.showLibrary(.media)
        case "viewEasels": main.showLibrary(.easels)
        case "viewBoosts": main.showLibrary(.boosts)
        case "goBack": main.goBack()
        case "goForward": main.currentBrowser?.goForward()
        case "pinTab":
            // With other tabs picked along with the open one, they all go (#1018).
            if let c = current, !main.isBlank {
                let was = store.isPinned(c)
                let picks = main.sidebarUI.group(for: c, in: store)
                if picks.count > 1 { store.togglePinned(picks, following: c) } else { store.togglePinned(c) }
                // Arc's toast says where it went (#1503).
                if store.isPinned(c) != was {
                    let title = store.spaceID(ofItem: c).flatMap { store.space($0)?.title } ?? ""
                    main.showToast(PinTabToast.text(pinned: !was, spaceTitle: title))
                }
            }
        case "favoriteTab":
            if let c = current, !main.isBlank { store.isFavorite(c) ? store.removeFromFavorites(c) : store.addToFavorites(c) }
        case "joinNextMeeting":
            if let url = LiveCalendarClient.shared.nextCall()?.meetingURL { main.sidebarActions.openURL(url) } else { NSSound.beep() }
        // A pane has no row of its own: its split's name is edited.
        // A favorite has no row to rename in: Arc's Rename Tab… dialog (#1372).
        case "renameTab":
            let target = current.map { store.splitContaining($0)?.id ?? $0 }
            if let target, TabRenameDialog.asks(isFavorite: store.isFavorite(target)) {
                main.showRenameTabDialog(target)
            } else {
                main.sidebarUI.renamingID = target
            }
        // Arc's Duplicate Current Tab (command bar) leaves the copy in the background too (#600).
        case "duplicateTab": if let c = current { store.duplicateTab(c, window: main.windowID) }
        case OpenTabInLittleWindow.action:
            guard let c = current, OpenTabInLittleWindow.opens(tabHasPage: store.item(c)?.isEmptyTab == false,
                                                               littleWindowInFront: keyLittleWindow != nil) else { break }
            main.openTabInLittleWindow(c)
        // New Group with Tab on Open folders on cards: with rows picked in the sidebar, group every pick in sidebar
        // order (as ⌘W, ⇧⌘C and ⌘D act on the picks) and clear the picks so Escape reaches the group's name field;
        // otherwise group the open tab alone (#2368).
        case "newGroupWithTab": groupRows(rowsToGroup(open: current))
        // Dia's New Tab in Group (⌥⌘T): ⌘T's bar for the open tab's group, as the group's menu opens it; the address typed
        // there opens at the group's end.
        case "newTabInGroup":
            if let group = current.flatMap({ store.groupForNewTab(of: $0) }) { main.openCommandBar(.newTab, group: group) } else { NSSound.beep() }
        // Close in the menu of the open tab's group, and the group's ✕: each page is asked first, and one ⇧⌘T brings it back.
        case "closeGroup":
            if let group = current.flatMap({ store.groupToClose(with: $0) }) { main.closeGroupAsking(group, closing: true) } else { NSSound.beep() }
        case "resetTab": if let c = current { main.resetPinnedTab(c) }
        case "unloadTab": if let c = current { main.unloadTab(c) }
        case "muteTab":
            if let c = current, let t = store.item(c)?.tab {
                store.setMuted(c, !t.muted)
                runtime(for: c)?.browser.setAudioMuted(!t.muted)
            }
        case "clearToday": main.clearToday()
        case "pictureInPicture": main.currentBrowser?.requestPictureInPicture(automatic: false)
        case "readerMode": main.toggleReader()
        case "nextTab": main.cycleTab(1)
        case "previousTab": main.cycleTab(-1)
        // ⌃Tab lists every space's recent tabs, as Arc 1.177's does, unless "⌃Tab stays in the current Space" (#1526).
        case "recentTab", "recentTabBackward", "recentTabAllSpaces", "recentTabAllSpacesBackward":
            main.cycleRecentTabs(id.hasSuffix("Backward") ? -1 : 1, event: NSApp.currentEvent,
                                 allSpaces: TabSwitcherScope.allSpaces(action: id, inCurrentSpace: store.settings.recentTabsInCurrentSpace),
                                 labelsSpaces: TabSwitcherScope.labelsSpaces(action: id))
        // The Library is the page before the first space, as for a swipe or a mouse's back button (#707).
        case "nextSpace": main.stepSidebarPage(1, menu: true)
        case "previousSpace": main.stepSidebarPage(-1, menu: true)
        case "addSplitView": main.addSplitPane()
        case "addRightSplit": main.addSplitPane(on: .right)
        case "addBottomSplit": main.addSplitPane(on: .bottom)
        case "closeSplitPane": if let c = current { main.closeSplitPane(c) }
        case "separateFromSplit": if let c = current { main.separatePane(c) }
        case "expandSplitPane": if let c = current { main.expandSplitPane(c) }
        case "flipSplitOrientation": if let c = current, let s = store.splitContaining(c) { store.flipSplitOrientation(s.id) }
        case "nextSplitPane": main.cycleSplitPane(1)
        case "previousSplitPane": main.cycleSplitPane(-1)
        case "focusPaneLeft", "focusPaneRight", "focusPaneUp", "focusPaneDown":
            if let direction = SplitPaneFocus.Direction(action: id) { main.focusSplitPane(direction) }
        case "settings": showSettingsWindow()
        case "quickActions":
            showSettingsWindow()
            settingsController?.showQuickActions()
        case "editAdBlockFilters": editAdBlockFilters()
        // Arc's Share Arc opens "Share Arc with a friend" on the browser window; Cra's opens Share Cra with a Friend on a
        // normal one (a Little Window or an incognito window has no Library or Settings to share from).
        case "shareCra":
            let normal = useNormalWindow()
            normal.showWindow(nil)
            normal.showShareCra()
        case "importData": main.showImport()
        case "connectAgent": showSettingsWindow(on: SettingsPlace(.agents))
        case "rebuildArcProfiles": ArcProfileRebuilder.run(store: store) { [weak self] in self?.relaunch() }
        case "setDefaultBrowser": Task { await SystemIntegration.shared.makeDefaultBrowser() }
        case "checkForUpdates": SoftwareUpdater.shared.checkForUpdates(nil)
        case "languageSettings":
            // Chromium's page edits the profile of the space it opens in.
            let normal = useNormalWindow()
            _ = store.createTab(url: BrowserLanguages.settingsPage, select: true)
            normal.showWindow(nil)
        case "clearBrowsingData":
            // Chrome's dialog, in a normal window: what it deletes from history leaves the command bar too.
            let normal = useNormalWindow()
            _ = store.createTab(url: BrowsingDataClear.pageURL, select: true)
            normal.showWindow(nil)
        default:
            if id.hasPrefix("item"), let n = Int(id.dropFirst(4)) {
                let tabs = store.numberedTabs(in: main.focusedSpaceID, window: main.windowID)
                // ⌘9 is the last one (Arc's "Go to last Sidebar Item").
                if n == 9, let last = tabs.last { store.selectTab(last, window: main.windowID) } else if n - 1 < tabs.count { store.selectTab(tabs[n - 1], window: main.windowID) }
            } else if id.hasPrefix("splitPane"), let n = Int(id.dropFirst(9)) {
                main.selectSplitPane(n)
            } else if id.hasPrefix("space"), let n = Int(id.dropFirst(5)) {
                if n - 1 < store.spaceOrder.count { store.focusSpace(store.spaceOrder[n - 1]) }
            } else if id.hasPrefix("moveTabToSpace"), let n = Int(id.dropFirst(14)) {
                if n - 1 < store.spaceOrder.count { main.moveOpenTab(toSpace: store.spaceOrder[n - 1]) }
            }
        }
    }

    /// Help ▸ Troubleshooting ▸ Copy Cra Info: what a bug report needs about this copy.
    private func appInfo() -> String {
        let info = Bundle.main.infoDictionary
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return """
        Cra \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))
        \(EngineVersion.label(chromium: CraEngineRuntime.chromiumVersion()))
        macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
        """
    }

    /// Settings ▸ Advanced ▸ About: a click on the version copies it on one line (GitHub #461) and says so with
    /// Arc's `didCopyVersionToClipboard` toast, "Arc version copied to clipboard".
    private func copyVersion() {
        let info = Bundle.main.infoDictionary
        copy(CraVersion.line(short: info?["CFBundleShortVersionString"] as? String ?? "dev",
                             build: info?["CFBundleVersion"] as? String ?? "",
                             engine: EngineVersion.label(chromium: CraEngineRuntime.chromiumVersion())))
        settingsController?.showToast(L10n.tr("Cra version copied to clipboard"), colors: ShinyToast.colors(main.focusedSpace.theme))
    }

    /// The clipboard, or a test copy's own (CRA_TEST_PASTEBOARD), so a scenario's Copy URL never replaces what the
    /// user copied.
    private func copy(_ s: String) {
        Self.pasteboard.clearContents()
        Self.pasteboard.setString(s, forType: .string)
    }

    func confirmDeleteSpace(_ space: Space, in window: NSWindow? = nil) {
        // Its tabs would go to the Archive, in sight (#929).
        if store.isLocked(space: space.id) {
            return unlockSpace(space.id) { [weak self] in
                guard let self, let space = self.store.space(space.id), !self.store.isLocked(space: space.id) else { return }
                self.confirmDeleteSpace(space, in: window)
            }
        }
        let window = window ?? main?.window ?? AppDialog.parentWindow
        guard store.spaceOrder.count > 1 else {
            let a = AppDialog(title: L10n.tr("You need at least one space."))
            a.runModal(over: window)
            return
        }
        // Arc deletes an empty space without asking (#1944): only one with tabs or folders to archive asks.
        let count = { (id: UUID) in self.store.item(id)?.children.count ?? 0 }
        guard SpaceDeletion.asksFirst(pinned: count(space.pinnedContainerID), today: count(space.todayContainerID),
                                      favorites: count(space.favoritesContainerID), sharedFavorites: store.settings.sharedFavorites) else {
            if store.deleteEmptySpace(space.id) {
                (window?.windowController as? MainWindowController ?? main)?
                    .showToast(L10n.tr("Space deleted! Use"), keyCap: ("⌘Z", L10n.tr("to undo.")))
            }
            return
        }
        let a = AppDialog(title: L10n.tr("Delete your “\(space.title)” Space?"),
                          message: L10n.tr("This will archive all the tabs and folders inside it."),
                          actions: [DialogAction(L10n.tr("Delete"), role: .destructive), .cancel])
        if a.runModal(over: window) == .alertFirstButtonReturn { store.deleteSpace(space.id) }
    }

    // MARK: Windows

    /// Settings opened on `tab` (the command bar's Search Settings… opens Profiles, where the engine and the
    /// suggestions switch are since #372; it opened Advanced before, #314).
    func showSettingsWindow(on place: SettingsPlace) {
        showSettingsWindow()
        settingsController?.show(place)
    }

    /// Edit Ad Block Filters…: the filters of the ad blocker in use, ready to type in (AdBlockFilters).
    private func editAdBlockFilters() {
        switch AdBlockFilters.destination(for: store.settings.adBlocker, copies: UBlockOriginInstall.shared.copies) {
        case .myFilters:
            showSettingsWindow()
            settingsController?.editFilters()
        case .page(let url):
            openInNormalWindow(url)
        case .adBlockerSetting:
            CraLog.note("ad block filters: uBlock Origin isn't installed")
            showSettingsWindow()
            settingsController?.showAdBlocker()
        }
    }

    /// Settings ▸ Shortcuts with `action` chosen (Use Both's "Edit the shortcut", #374).
    func showShortcutSettings(_ action: String) {
        CraLog.note("settings: Shortcuts on \(action)")
        showSettingsWindow()
        settingsController?.showShortcut(action)
    }

    /// Settings is the window in front: the key window, or the frontmost one while Cra isn't
    /// active (as keyLittleWindow reads it). A sheet on Settings (an open panel) counts as Settings.
    var settingsInFront: Bool {
        guard let settings = settingsWindow, settings.isVisible else { return false }
        let front = NSApp.keyWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.alphaValue > 0 && !($0 is NSPanel) }
        return front === settings || front?.sheetParent === settings
    }

    /// Scenario readout: the Settings pane on screen, nil while Settings is closed.
    var debugSettingsPane: String? { settingsWindow?.isVisible == true ? settingsController?.debugPane : nil }

    /// A page opened in a new tab of a normal window, from a Little Window too.
    func openInNormalWindow(_ url: String) {
        let window = useNormalWindow()
        _ = store.createTab(url: url, select: true, window: window.windowID)
        window.showWindow(nil)
    }

    func showSettingsWindow() {
        if settingsController == nil {
            let actions = SettingsActions(
                importData: { [weak self] in self?.main.showImport() },
                rebuildArcProfiles: { [weak self] in
                    // Once the click is over: its questions run modal, and their buttons take no click inside the SwiftUI
                    // button's action that asked (#2650).
                    DispatchQueue.main.async {
                        guard let self else { return }
                        ArcProfileRebuilder.run(store: self.store) { [weak self] in self?.relaunch() }
                    }
                },
                openURL: { [weak self] url in
                    guard let self else { return }
                    self.useNormalWindow()
                    _ = self.store.createTab(url: url, select: true)
                    self.settingsWindow?.close()
                    self.main.showWindow(nil)
                },
                openProfilePage: { [weak self] url, profileID in
                    guard let self else { return }
                    let window = self.openProfilePage(url, profileID: profileID)
                    self.settingsWindow?.close()
                    window.showWindow(nil)
                },
                installCrx: { [weak self] url in self?.installCrx(url) },
                clearContainerData: { [weak self] id in
                    guard let self else { return }
                    self.openContainerClearData(id)
                    self.settingsWindow?.close()
                },
                exportDiagnostics: { [weak self] in self?.exportDiagnostics() },
                newProfile: { [weak self] in
                    guard let self, let w = self.settingsWindow else { return }
                    self.main.showNewProfileDialog(over: w)
                },
                resetTranslatedSitePrompts: { [weak self] in
                    guard let self else { return }
                    TranslatedSitePrompts.reset(store: self.store)
                },
                essentialShortcuts: { [weak self] in self?.perform("essentialShortcuts") },
                copyVersion: { [weak self] in self?.copyVersion() })
            let c = SettingsWindowController(store: store, bindings: bindings, sync: composition.sync, actions: actions)
            settingsController = c
            settingsWindow = c.window
            // Settings opened from the menu bar item: closing it puts Cra back in the menu bar.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: c.window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard self?.inMenuBar == true else { return }
                    DispatchQueue.main.async { self?.settleDockIcon() }
                }
            }
        }
        leaveMenuBarForWindow()
        settingsController?.showFirstTabIfClosed()
        settingsController?.didShow()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Menus (Arc's layout)

    /// The menu bar's Tabs menu, as last built: its decided rows follow CraCore TabsMenu (#622).
    private weak var tabsMenu: NSMenu?

    /// Whether a Tabs row can act now, and its title: the same answer for the menu and the action (#622).
    private func tabsMenuState(_ id: String) -> TabsMenu.RowState? {
        guard TabsMenu.decides(id) else { return nil }
        return TabsMenu.state(of: id, main.tabsMenuFacts(littleWindowInFront: keyLittleWindow != nil))
    }

    private func item(_ id: String) -> NSMenuItem {
        guard let a = bindings.action(id) else { return NSMenuItem() }
        let m = NSMenuItem(title: L10n.lookup(a.name), action: #selector(menuAction(_:)), keyEquivalent: "")
        m.representedObject = a.id
        m.target = self
        m.showShortcut(of: id)
        return m
    }

    private func std(_ title: String, _ sel: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                     beforePage: Bool = false) -> NSMenuItem {
        let m = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        m.keyEquivalentModifierMask = mods
        if beforePage { nativePageShortcuts.append(m) }
        return m
    }

    /// Cra ▸ Services, AppKit's Services menu (#2205): one for the app's life, as AppKit keeps the first it is given.
    private static let servicesMenu = NSMenu(title: AppMenu.servicesTitle)

    func buildMenus() {
        nativePageShortcuts.removeAll()
        let menubar = NSMenu()

        let appMenu = NSMenu(title: "Cra")
        appMenu.addItem(withTitle: L10n.tr("About Cra"), action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        // Arc's rows and sections (AppMenu): Settings…, Share Arc, Set as Default Browser, then the import and updates.
        for (i, section) in AppMenu.sections.enumerated() {
            for id in section {
                let row = item(id)
                if id == "setDefaultBrowser", row.keyEquivalent.isEmpty { row.keyEquivalent = "♡"; row.keyEquivalentModifierMask = .command }
                appMenu.addItem(row)
            }
            if i == AppMenu.servicesAfterSection {
                // Arc's Services row (#2205). AppKit fills it, and routes Services and Shortcuts-app keyboard
                // shortcuts through NSApp.servicesMenu: without one they did nothing in Cra. AppKit keeps the
                // first menu it is given, so every rebuild moves that one menu into the new row.
                let services = Self.servicesMenu
                services.supermenu?.items.first { $0.submenu === services }?.submenu = nil
                appMenu.addItem(withTitle: AppMenu.servicesTitle, action: nil, keyEquivalent: "").submenu = services
                if NSApp.servicesMenu !== services { NSApp.servicesMenu = services }
            }
            appMenu.addItem(.separator())
        }
        appMenu.addItem(std(L10n.tr("Hide Cra"), #selector(NSApplication.hide(_:)), "h", beforePage: true))
        appMenu.addItem(std(L10n.tr("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], beforePage: true))
        appMenu.addItem(std(L10n.tr("Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(std(L10n.tr("Quit Cra"), #selector(NSApplication.terminate(_:)), "q", beforePage: true))
        menubar.addItem(submenu: appMenu, title: "Cra")

        // Arc's File menu, its sections and rows (FileMenu, #279).
        let file = NSMenu(title: L10n.tr("File"))
        for (i, section) in FileMenu.sections.enumerated() {
            if i > 0 { file.addItem(.separator()) }
            for id in section { file.addItem(item(id)) }
        }
        menubar.addItem(submenu: file, title: L10n.tr("File"))

        let editTitle = L10n.lookup(L10n.key("Edit (menu)"), english: L10n.tr("Edit"))
        let edit = NSMenu(title: editTitle)
        edit.addItem(std(L10n.tr("Undo"), Selector(("undo:")), "z"))
        edit.addItem(std(L10n.tr("Redo"), Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(std(L10n.tr("Cut"), #selector(NSText.cut(_:)), "x"))
        edit.addItem(std(L10n.tr("Copy"), #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("copyURL")); edit.addItem(item("copyURLMarkdown")); edit.addItem(item("copyURLQuote"))
        edit.addItem(item("pasteAndGo"))
        edit.addItem(std(L10n.tr("Paste"), #selector(NSText.paste(_:)), "v"))
        edit.addItem(std(L10n.tr("Paste and Match Style"), #selector(pasteAsPlainText(_:)), "v", [.command, .shift]))
        edit.addItem(withTitle: L10n.tr("AutoFill Verification Code…"), action: #selector(autoFillVerificationCode), keyEquivalent: "").target = self
        edit.addItem(std(L10n.tr("Delete"), #selector(NSText.delete(_:))))
        edit.addItem(std(L10n.tr("Select All"), #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        let find = NSMenu(title: L10n.tr("Find"))
        for id in ["find", "findNext", "findPrevious", "useSelectionForFind", "jumpToSelection"] { find.addItem(item(id)) }
        edit.addItem(submenu: find, title: L10n.tr("Find"))
        menubar.addItem(submenu: edit, title: editTitle)

        let view = NSMenu(title: L10n.tr("View"))
        // Arc: View ▸ Appearance ▸ "Websites, Easels, and Notes will use:" Automatic / Light / Dark.
        let appearance = NSMenu(title: L10n.tr("Appearance"))
        appearance.addItem(withTitle: L10n.tr("Websites will use:"), action: nil, keyEquivalent: "").isEnabled = false
        for a in WebsiteAppearance.allCases {
            let m = item(a.actionID)
            m.title = a.title
            appearance.addItem(m)
        }
        appearance.addItem(.separator())
        appearance.addItem(item("toggleDarkWebsites"))
        appearance.addItem(item("toggleDarkWebsiteForSite"))
        view.addItem(submenu: appearance, title: L10n.tr("Appearance"))
        view.addItem(.separator())
        view.addItem(item("toggleSidebar")); view.addItem(item("toggleToolbar")); view.addItem(item("collapsePinned"))
        view.addItem(.separator())
        view.addItem(item("stop")); view.addItem(item("reload")); view.addItem(item("hardReload"))
        // Arc's View menu order: cookies, then cache.
        // Cra's Clear Site Data and Refresh (#853) sits with them.
        view.addItem(item("clearCookies")); view.addItem(item("clearCache")); view.addItem(item("clearSiteData"))
        view.addItem(.separator())
        view.addItem(item("resetZoom")); view.addItem(item("zoomIn")); view.addItem(item("zoomOut"))
        view.addItem(.separator())
        view.addItem(item("readerMode"))
        view.addItem(.separator())
        view.addItem(item("pictureInPicture")); view.addItem(item("cast"))
        view.addItem(.separator())
        // Arc's order: Add, Close, Separate, Expand Current Split (Cra's Right and Bottom after Add, its Flip last).
        for id in ["addSplitView", "addRightSplit", "addBottomSplit", "closeSplitPane", "separateFromSplit", "expandSplitPane", "flipSplitOrientation"] { view.addItem(item(id)) }
        view.addItem(.separator())
        let dev = NSMenu(title: L10n.tr("Developer"))
        for id in ["viewSource", "devTools", "inspectElement", "jsConsole"] { dev.addItem(item(id)) }
        dev.addItem(item("allowAppleEventsJavaScript"))
        dev.addItem(.separator())
        dev.addItem(item("toggleDeveloperMode"))
        view.addItem(submenu: dev, title: L10n.tr("Developer"))
        view.addItem(.separator())
        view.addItem(std(L10n.tr("Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], beforePage: true))
        menubar.addItem(submenu: view, title: L10n.tr("View"))

        menubar.addItem(submenu: spacesMenu.makeMenu(), title: L10n.tr("Spaces"))

        let tabs = NSMenu(title: L10n.tr("Tabs"))
        tabsMenu = tabs
        // Arc's three groups (#622); Open in <space> shows only while a Little Window or Peek is in front (#279).
        for (i, section) in TabsMenu.sections.enumerated() {
            if i > 0 { tabs.addItem(.separator()) }
            for id in section {
                let row = item(id)
                if id == "newFolder" { row.title = L10n.tr("New Folder…") }
                tabs.addItem(row)
            }
        }
        // The rows Cra had and Arc keeps out of its menu; hidden, they still take their shortcuts (⌃⇥, ⌘1–⌘9,
        // any set in Settings ▸ Shortcuts) through the menu bar.
        for id in TabsMenu.hidden {
            let row = item(id)
            row.isHidden = true
            row.allowsKeyEquivalentWhenHidden = true
            tabs.addItem(row)
        }
        menubar.addItem(submenu: tabs, title: L10n.tr("Tabs"))

        let archive = NSMenu(title: L10n.tr("Archive"))
        archive.addItem(item("goBack")); archive.addItem(item("goForward"))
        archive.addItem(.separator())
        for id in ["viewArchive", "showArchive", "clearArchive"] { archive.addItem(item(id)) }
        menubar.addItem(submenu: archive, title: L10n.tr("Archive"))

        // Dia: Extensions sits just before Window.
        menubar.addItem(submenu: extensionsMenu.makeMenu(), title: L10n.tr("Extensions"))

        let window = NSMenu(title: L10n.tr("Window"))
        window.addItem(item("stayOnTop"))
        window.addItem(std(L10n.tr("Minimize Window"), #selector(NSWindow.performMiniaturize(_:)), "m", beforePage: true))
        window.addItem(std(L10n.tr("Zoom"), #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("openLibrary")); window.addItem(item("viewDownloads")); window.addItem(item("viewEasels")); window.addItem(item("viewMedia")); window.addItem(item("viewBoosts"))
        window.addItem(.separator())
        window.addItem(item("littleWindowOpenInMenu")); window.addItem(item("closeLittleWindows"))
        window.addItem(.separator())
        window.addItem(std(L10n.tr("Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))))
        menubar.addItem(submenu: window, title: L10n.tr("Window"))
        NSApp.windowsMenu = window

        let help = NSMenu(title: L10n.tr("Help"))
        help.addItem(withTitle: EngineVersion.label(chromium: CraEngineRuntime.chromiumVersion()), action: nil, keyEquivalent: "")
        help.addItem(.separator())
        help.addItem(item("essentialShortcuts"))
        for entry in HelpMenuLinks.all {
            // Release Notes is a command, so the ⌘T bar finds it too (#1025).
            guard let url = entry.url else { help.addItem(item("releaseNotes")); continue }
            let link = NSMenuItem(title: entry.title, action: #selector(openHelpLink(_:)), keyEquivalent: "")
            link.target = self
            link.representedObject = url
            help.addItem(link)
        }
        help.addItem(.separator())
        // Arc: Help ▸ Troubleshooting.
        let trouble = NSMenu(title: L10n.tr("Troubleshooting"))
        trouble.addItem(withTitle: L10n.tr("Export Diagnostics…"), action: #selector(exportDiagnostics), keyEquivalent: "").target = self
        trouble.addItem(.separator())
        trouble.addItem(item("taskManager")); trouble.addItem(item("revealData")); trouble.addItem(item("copyAppInfo"))
        help.addItem(submenu: trouble, title: L10n.tr("Troubleshooting"))
        menubar.addItem(submenu: help, title: L10n.tr("Help"))
        NSApp.helpMenu = help

        NSApp.mainMenu = menubar
        retitleFlippingRows()
    }

    /// Help menu links open as a tab in the normal window in use, like Arc's.
    @objc private func openHelpLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? String else { return }
        useNormalWindow()
        store.createTab(url: url, select: true)
        main.showWindow(nil)
    }

    /// A zip of logs and page state for a bug report (Diagnostics.swift).
    @objc private func exportDiagnostics() {
        Diagnostics.export(windows: mainWindows, store: store)
    }

    @objc private func showAbout() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Cra",
            .applicationVersion: version,
            .version: "\(build) · Chromium \(CraEngineRuntime.chromiumVersion())",
        ])
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}
