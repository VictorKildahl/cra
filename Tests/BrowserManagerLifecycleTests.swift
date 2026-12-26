import AppKit
import CraEngine
import JavaScriptCore
import Observation

@main
enum BrowserManagerLifecycleTests {
    private static let idleReply = #"{"result":{"type":"string","value":""}}"#
    private static let isolatedProbe = "cra:Runtime.evaluate"
    private static var checks = 0

    /// An Option-clicked link, which Chromium makes a download, opens in Split View instead
    /// (#298); other downloads, and a closed page's, go ahead as downloads.
    // promise: #298
    @MainActor
    private static func optionClickSplitCase(_ manager: BrowserManager, _ observer: Observer, live: CraBrowser, closed: CraBrowser, tab: UUID) async {
        let option = UInt(NSEvent.ModifierFlags.option.rawValue)
        let before = observer.splitLinks.count
        expect(manager.browser(live, opensSplitForDownloadURL: "https://example.test/option", clickModifiers: option, clickAge: 0.05),
               "an Option-clicked link's download becomes a split pane")
        expect(!manager.browser(live, opensSplitForDownloadURL: "https://example.test/plain.zip", clickModifiers: 0, clickAge: 0.05)
               && !manager.browser(live, opensSplitForDownloadURL: "https://example.test/later.zip", clickModifiers: option, clickAge: -1)
               && !manager.browser(closed, opensSplitForDownloadURL: "https://example.test/stale-option", clickModifiers: option, clickAge: 0.05),
               "a plain click's download, one with no click, and a closed page's stay downloads")
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        expect(observer.splitLinks.dropFirst(before).map(\.url) == ["https://example.test/option"] && observer.splitLinks.last?.tab == tab,
               "the Option-clicked link opens beside the live page's tab, once Chromium's call has returned")
    }

    /// A two-finger swipe back over a page asks for the tab its view belongs to (#370): the page's
    /// own embedded container, its Chrome window, or the views moved out of that window into a card.
    // promise: #370
    @MainActor
    private static func pageViewTabCase(_ manager: BrowserManager, _ runtime: TabRuntime, tab: UUID) {
        let inContainer = NSView()
        runtime.browser.containerView.addSubview(inContainer)
        let host = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        let page = NSView(), inPage = NSView()
        page.addSubview(inPage)
        runtime.browser.hostWindow = host
        EmbeddedPages.viewsByHost[ObjectIdentifier(host)] = [page]
        defer {
            inContainer.removeFromSuperview()
            runtime.browser.hostWindow = nil
            EmbeddedPages.viewsByHost[ObjectIdentifier(host)] = nil
        }
        expect(manager.visibleTabID(ofPageView: inContainer) == tab && manager.visibleTabID(ofPageView: inPage) == tab,
               "a page view in the tab's container, or in its page moved into a card, is the tab's")
        expect(manager.visibleTabID(ofPageView: NSView()) == nil, "a view of no page on screen is no tab's")
    }

    /// A page window.open made and its opener holds stays the page Chromium made, wherever Cra shows it (a tab, a pinned
    /// tab's Peek), so the opener can still drive it: Lexware Office sends its print page on to the PDF (#1530). A page
    /// that is no tab's any more keeps nothing.
    // promise: #1530
    @MainActor
    private static func openedPageKeptCase(_ manager: BrowserManager, live: CraBrowser, closed: CraBrowser) {
        expect(manager.browser(live, keepsOpenedPageForURL: "https://example.test/print-placeholder"),
               "a tab's page keeps the page it opened and holds (#1530)")
        expect(!manager.browser(closed, keepsOpenedPageForURL: "https://example.test/print-placeholder"),
               "a closed page's opens nothing to keep")
    }

    // promise: #2524
    /// macOS asks to download a language first: the popover steps aside, which ends nothing, and comes back at the same
    /// place with the translation. Closed meanwhile, it stays away.
    @MainActor
    private static func selectionTranslationAsksCase(_ manager: BrowserManager, live: CraBrowser) {
        let translator = SelectionTranslator.shared
        var shown: [SelectionTranslation.PopoverAnchor] = []
        var pendingDone: ((String?) -> Void)?
        translator.showPopoverHandler = { _, anchor, _ in shown.append(anchor); return true }
        translator.translateHandler = { _, _, done in pendingDone = done }
        defer {
            translator.dismiss()
            translator.showPopoverHandler = nil
            translator.translateHandler = nil
        }
        live.containerView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let selection = NSRect(x: 50, y: 60, width: 150, height: 20)
        manager.browser(live, requestsTranslationOfText: "Добрий день", at: selection)
        translator.stepAside()
        expect(translator.activeState?.status == .asking && shown.count == 1, "the popover waits while macOS asks")
        pendingDone?("Good day")
        expect(shown.count == 2 && shown[0] == shown[1] && translator.activeState?.status == .translated("Good day"),
               "the popover comes back where it was, with the translation")
        manager.browser(live, requestsTranslationOfText: "Добрий день", at: selection)
        translator.stepAside()
        translator.dismiss()
        pendingDone?("Good day")
        expect(shown.count == 3 && translator.activeState == nil, "dismissed while macOS asks: nothing comes back")

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(live.containerView)
        manager.browser(live, requestsTranslationOfText: "Добрий день", at: selection)
        translator.stepAside()
        translator.scrolled(at: NSPoint(x: 600, y: 400), in: window)
        expect(translator.activeState?.status == .asking, "the page scrolls behind macOS's sheet: the translation goes on")
        pendingDone?("Good day")
        translator.scrolled(at: NSPoint(x: 600, y: 400), in: window)
        expect(translator.activeState == nil, "with the popover back, scrolling the page closes it")
        live.containerView.removeFromSuperview()
        window.close()
    }

    // promise: #2131
    @MainActor
    private static func selectionTranslationCase(_ manager: BrowserManager, _ store: SidebarStore, live: CraBrowser, closed: CraBrowser, tab: UUID) {
        let translator = SelectionTranslator.shared
        var shownAnchors: [SelectionTranslation.PopoverAnchor] = []
        var pendingDone: ((String?) -> Void)?
        var copiedTexts: [String] = []
        translator.showPopoverHandler = { _, anchor, _ in
            shownAnchors.append(anchor)
            return true
        }
        translator.translateHandler = { _, _, done in
            pendingDone = done
        }
        translator.copyHandler = { text in
            copiedTexts.append(text)
        }
        defer {
            translator.dismiss()
            translator.showPopoverHandler = nil
            translator.translateHandler = nil
            translator.copyHandler = nil
        }

        live.containerView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        closed.containerView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)

        // Closed pages and whitespace-only selections do not show a popover.
        manager.browser(closed, requestsTranslationOfText: "Bonjour", at: NSRect(x: 40, y: 60, width: 100, height: 20))
        manager.browser(live, requestsTranslationOfText: "  \n\t ", at: NSRect(x: 40, y: 60, width: 100, height: 20))
        expect(shownAnchors.isEmpty && translator.activeState == nil && translator.debugReadout == "closed",
               "selection translate ignores closed pages and whitespace-only selections")

        // Live page: trims whitespace, flips page coordinates, translates on-device, and Copy copies + closes.
        manager.browser(live, requestsTranslationOfText: "  Bonjour le monde  ", at: NSRect(x: 50, y: 60, width: 150, height: 20))
        expect(shownAnchors.count == 1
               && shownAnchors[0].side == .right
               && shownAnchors[0].rect.midX == 200
               && shownAnchors[0].rect.midY == 730
               && translator.activeState?.status == .loading
               && !translator.copyTranslation(),
               "selection translate opens loading popover anchored next to the selection")
        pendingDone?("Hello world")
        expect(translator.activeState?.status == .translated("Hello world")
               && translator.debugReadout.contains("translated:Hello world"),
               "on-device translation populates the popover")
        expect(translator.copyTranslation() && copiedTexts == ["Hello world"] && translator.activeState == nil,
               "Copy writes the translated text and closes the popover")

        // Failed translation updates status and keeps Copy disabled; a second request replaces the first.
        manager.browser(live, requestsTranslationOfText: "Hola", at: NSRect(x: 1000, y: 60, width: 150, height: 20))
        let firstDone = pendingDone
        manager.browser(live, requestsTranslationOfText: "Ciao", at: NSRect(x: 200, y: 60, width: 800, height: 20))
        firstDone?("Stale")
        expect(translator.activeState?.sourceText == "Ciao" && translator.activeState?.status == .loading,
               "a stale translation callback cannot overwrite a newer popover")
        pendingDone?(nil)
        expect(translator.activeState?.status == .note("Couldn’t translate selection.") && !translator.copyTranslation(),
               "a failed translation shows an error state and disables Copy")

        // Navigating to another page closes the active popover.
        manager.browser(live, didChangeURL: "https://example.test/next")
        expect(translator.activeState == nil, "navigating to another page closes the selection translation popover")

        // Switching to another tab closes the previous tab's active popover.
        let otherTabID = store.createTab(url: "https://example.test/other").id
        manager.browser(live, requestsTranslationOfText: "Merci", at: NSRect(x: 50, y: 60, width: 100, height: 20))
        expect(translator.activeState?.sourceText == "Merci", "popover opens before switching tabs")
        manager.show(otherTabID, focus: true)
        expect(translator.activeState == nil, "switching tabs closes the selection translation popover")

        // Closing/unloading the tab closes its active popover.
        let otherBrowser = manager.runtime(for: otherTabID)!.browser
        otherBrowser.containerView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        manager.browser(otherBrowser, requestsTranslationOfText: "Danke", at: NSRect(x: 50, y: 60, width: 100, height: 20))
        expect(translator.activeState?.sourceText == "Danke", "popover opens on the active tab")
        manager.unload(otherTabID)
        expect(translator.activeState == nil, "closing a tab closes its selection translation popover")
        otherBrowser.finishClose()
        manager.show(tab, focus: true)

        // Closing the host window closes the active popover.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        live.containerView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        window.contentView?.addSubview(live.containerView)
        manager.browser(live, requestsTranslationOfText: "Salut", at: NSRect(x: 50, y: 60, width: 100, height: 20))
        expect(translator.activeState?.sourceText == "Salut", "popover tracks active state in a window")
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        expect(translator.activeState == nil, "closing the window dismisses the selection translation popover")
        live.containerView.removeFromSuperview()

        // AppKit edge mapping covers all 4 sides.
        expect(SelectionTranslator.rectEdge(.below) == .minY
               && SelectionTranslator.rectEdge(.above) == .maxY
               && SelectionTranslator.rectEdge(.right) == .maxX
               && SelectionTranslator.rectEdge(.left) == .minX,
               "popover side maps cleanly to AppKit NSRectEdge")

        // The real OnDeviceTranslator.translateSelection: closing the popover stops it before Apple is asked anything.
        translator.translateHandler = nil
        let subviewCountBefore = live.containerView.subviews.count
        manager.browser(live, requestsTranslationOfText: "Bonjour", at: NSRect(x: 50, y: 60, width: 100, height: 20))
        expect(translator.activeState?.status == .loading, "a selection being translated says so")
        translator.dismiss()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        expect(live.containerView.subviews.count == subviewCountBefore && translator.activeState == nil,
               "dismissing while translating stops the work and leaves no TranslationSession view in the page")
    }

    /// Arc's ⌥⌘-click opens a link in a Little Window (#373): only when the switch is on and the page's own
    /// last click had ⌥⌘, not a click made with other keys while ⌥⌘ are down by the time Chromium asks.
    // promise: #373
    @MainActor
    private static func optionCommandLittleWindowCase(_ manager: BrowserManager, _ store: SidebarStore, _ observer: Observer,
                                                      live: CraBrowser, closed: CraBrowser, tab: UUID) {
        let optionCommand = UInt(NSEvent.ModifierFlags([.option, .command]).rawValue)
        let command = UInt(NSEvent.ModifierFlags.command.rawValue)
        let link = "https://example.test/little"
        let before = observer.littleWindowLinks.count
        store.settings.littleWindowOnOptionCommandClick = false
        expect(!manager.browser(live, opensLittleWindowForURL: link, clickModifiers: optionCommand, clickAge: 0.05),
               "with the switch off a ⌥⌘-click stays Chromium's split view click (#298)")
        store.settings.littleWindowOnOptionCommandClick = true
        expect(!manager.browser(live, opensLittleWindowForURL: link, clickModifiers: command, clickAge: 0.05)
               && !manager.browser(live, opensLittleWindowForURL: link, clickModifiers: 0, clickAge: 0.05)
               && !manager.browser(live, opensLittleWindowForURL: link, clickModifiers: optionCommand, clickAge: -1)
               && !manager.browser(closed, opensLittleWindowForURL: link, clickModifiers: optionCommand, clickAge: 0.05),
               "a ⌘-click, a plain click, no click in this page and a closed page's open no Little Window")
        expect(manager.browser(live, opensLittleWindowForURL: link, clickModifiers: optionCommand, clickAge: 0.05),
               "a ⌥⌘-click with the switch on opens one")
        expect(observer.littleWindowLinks.dropFirst(before).map(\.url) == [link] && observer.littleWindowLinks.last?.tab == tab,
               "from the live page's tab, once")
        store.settings.littleWindowOnOptionCommandClick = false
    }

    /// A page's full screen ends with its tab (#636): ⌘W on a video in full screen, or the tab moved to another
    /// window, tells the window the page left full screen, so a window the video took full screen comes back.
    /// Chromium's own "left" for a closed page comes too late, once the tab is no longer the window's.
    // promise: #636
    @MainActor
    private static func fullscreenTabClosedCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let video = store.createTab(url: "https://example.test/video").id
        manager.show(video, focus: false)
        let page = manager.runtime(for: video)!.browser
        manager.browser(page, didChangeFullscreen: true)
        expect(observer.fullscreenChanges.map(\.fullscreen) == [true] && observer.fullscreenChanges.last?.tab == video,
               "a page going full screen reaches the window")
        manager.unload(video)
        expect(observer.fullscreenChanges.map(\.fullscreen) == [true, false] && observer.fullscreenChanges.last?.tab == video,
               "closing the tab whose page is in full screen tells the window it left full screen")
        manager.browser(page, didChangeFullscreen: false)
        page.finishClose()
        expect(observer.fullscreenChanges.count == 2, "the closed page's own late answer changes nothing more")

        let plain = store.createTab(url: "https://example.test/plain").id
        manager.show(plain, focus: false)
        manager.unload(plain)
        expect(observer.fullscreenChanges.count == 2, "closing a tab that was never in full screen says nothing about full screen")

        let left = store.createTab(url: "https://example.test/left").id
        manager.show(left, focus: false)
        let leftPage = manager.runtime(for: left)!.browser
        manager.browser(leftPage, didChangeFullscreen: true)
        manager.browser(leftPage, didChangeFullscreen: false)
        manager.unload(left)
        expect(observer.fullscreenChanges.map(\.fullscreen) == [true, false, true, false],
               "a page that already left full screen says nothing more when its tab closes")

        let moved = store.createTab(url: "https://example.test/moved").id
        manager.show(moved, focus: false)
        let movedPage = manager.runtime(for: moved)!.browser
        manager.browser(movedPage, didChangeFullscreen: true)
        let handedOff = manager.release(moved)
        expect(handedOff?.browser === movedPage && observer.fullscreenChanges.last.map { !$0.fullscreen && $0.tab == moved } == true,
               "a tab moved to another window takes its page out of this window's full screen")
        expect(movedPage.exitFullscreenRequests == 1, "and its page leaves full screen, as Chrome's does when a tab is dragged out")
        handedOff?.browser.close()
    }

    // promise: #1425
    @MainActor
    private static func askedPageCloseCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/asked").id
        manager.show(id, focus: false)
        let page = manager.runtime(for: id)!.browser
        let snapshot = manager.runtime(for: id)!.snapshotWork!
        store.updateTab(id, title: "Loading failed", errorPage: true)
        var closed: [UUID] = []
        manager.pageClosed = { closed.append($0) }
        var outcome: PageCloseAsk.Outcome?
        _ = manager.askBeforeClosing(id) { outcome = $0 }
        page.finishClose()
        expect(outcome == .closed && manager.runtime(for: id) == nil && snapshot.isCancelled,
               "a page permitting close retires its runtime and cancels its pending work")
        expect(closed == [id] && !page.closeRequested,
               "a page permitting close clears its extension action state without requesting another engine close")
        expect(store.errorPageTitles[id] == nil, "a closed page leaves no error title on the tab")
        manager.unload(id)
        manager.show(id, focus: false)
        store.updateTab(id, title: "Replacement error", errorPage: true)
        page.finishClose()
        expect(closed == [id] && store.errorPageTitles[id] == "Replacement error",
               "a late close cannot clear the replacement page's state")
        manager.closeAll()
    }

    /// A page's full screen ends when its tab goes out of sight, as in Arc and Chrome: ⌘T and Return from a video in
    /// full screen opens the new page out of full screen, and the video goes to Picture in Picture. The window stayed
    /// full screen with the new page in it and the sidebar hidden, because nothing told the page or the window.
    /// A space switch, which opens no Picture in Picture (#703), takes the page out of full screen too.
    /// The scenario half is page-fullscreen-new-tab.
    @MainActor
    private static func fullscreenTabLeftCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        store.settings.autoPictureInPicture = true
        let video = store.createTab(url: "https://example.test/video").id
        manager.show(video, focus: false)
        let page = manager.runtime(for: video)!.browser
        manager.browser(page, didChangeFullscreen: true)
        let typed = store.createTab(url: "https://example.test/typed").id
        manager.show(typed, focus: false)
        expect(page.exitFullscreenRequests == 1, "the video's page leaves its full screen as a new tab comes to the front")
        expect(observer.fullscreenChanges.map(\.fullscreen) == [true, false] && observer.fullscreenChanges.last?.tab == video,
               "and the window hears it at once, so a window the video took full screen comes back")
        expect(page.hasPending("Runtime.evaluate") && page.lastParams.contains("})(true, false)"),
               "the video is still asked for Picture in Picture as its tab is left")

        manager.show(video, focus: false)
        manager.show(typed, focus: false)
        expect(page.exitFullscreenRequests == 1 && observer.fullscreenChanges.count == 2,
               "a tab no longer in full screen is not asked to leave it again")

        manager.show(video, focus: false)
        manager.browser(page, didChangeFullscreen: true)
        manager.show([typed], focused: typed, focus: false, autoPictureInPicture: false)
        expect(page.exitFullscreenRequests == 2 && observer.fullscreenChanges.last.map { !$0.fullscreen && $0.tab == video } == true,
               "a space switch takes the page out of full screen too")
        manager.closeAll()
    }

    /// Settings ▸ Advanced ▸ "Full-screen videos in their own Space" (Discord #ideas, 9 Dec 2026, not in Arc): the video's
    /// page goes into a window of its own and stays there, playing, while other tabs and spaces are shown in the
    /// browser window; Esc brings it back into its tab, and ⌘W on its tab closes its Space. The decision is
    /// FullscreenVideoSpacesTests; the scenario half is fullscreen-video-own-space.
    @MainActor
    private static func fullscreenVideoOwnSpaceCase() {
        let store = SidebarStore()
        let pane = NSView()
        let container = NSView()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: container)
        manager.paneHost = { _ in pane }
        let observer = Observer()
        manager.delegate = observer
        store.settings.autoPictureInPicture = true
        store.settings.fullscreenVideosOwnSpace = true
        let video = store.createTab(url: "https://example.test/video").id
        manager.show(video, focus: false)
        let page = manager.runtime(for: video)!.browser
        manager.browser(page, didChangeFullscreen: true)
        expect(observer.videoSpaces.map(\.opens) == [true] && observer.fullscreenChanges.isEmpty,
               "the video's page goes into a Space of its own, and the browser window doesn't go full screen")
        expect(page.containerView.superview === observer.videoSpaceHost, "the page is in its Space's window")

        let other = store.createTab(url: "https://example.test/other").id
        manager.show(other, focus: false)
        expect(page.exitFullscreenRequests == 0 && observer.fullscreenChanges.isEmpty,
               "another tab shown in the browser window leaves the video full screen in its Space")
        expect(!page.hasPending("Runtime.evaluate"), "and asks it for no Picture in Picture: it is on screen")
        expect(page.containerView.superview === observer.videoSpaceHost && !page.containerView.isHidden,
               "its page stays in its Space's window, shown")
        manager.show([other], focused: other, focus: false, autoPictureInPicture: false)
        manager.windowVisibilityChanged(covered: true)
        expect(page.exitFullscreenRequests == 0 && !page.hasPending("Runtime.evaluate"),
               "a space switch, or its Space covering the browser window, leaves it there too")
        manager.windowVisibilityChanged(covered: false)

        manager.show(video, focus: false)
        expect(page.containerView.superview === observer.videoSpaceHost,
               "its tab shown again doesn't take the page out of its Space: the card stands in for it")

        // Esc or the player's button: the page leaves its full screen and comes back into its shown tab.
        manager.browser(page, didChangeFullscreen: false)
        expect(observer.videoSpaces.last.map { !$0.opens && $0.tab == video && $0.pageStays } == true,
               "its Space closes as the page leaves its full screen")
        manager.bringPageHome(video)
        expect(page.containerView.superview === pane && !page.containerView.isHidden, "and the page is back in its tab's pane")

        // Its Space's window left full screen another way (its green button): the page leaves its full screen too.
        manager.browser(page, didChangeFullscreen: true)
        manager.show(other, focus: false)
        manager.videoSpaceLeft(video)
        expect(page.exitFullscreenRequests == 1, "leaving the Space's full screen takes the page out of its own")
        expect(page.containerView.superview === container && page.containerView.isHidden,
               "and the page goes back into its hidden tab")

        // ⌘W on its tab: the Space closes with it.
        manager.show(video, focus: false)
        manager.browser(page, didChangeFullscreen: true)
        manager.show(other, focus: false)
        _ = manager.release(video)
        expect(observer.videoSpaces.last.map { !$0.opens && $0.tab == video && !$0.pageStays } == true
               && observer.fullscreenChanges.isEmpty,
               "a tab closed or moved away closes its video's Space, and the browser window is left as it was")
        page.close()

        // Off, as in Arc: the browser window takes the page full screen.
        store.settings.fullscreenVideosOwnSpace = false
        let arc = store.createTab(url: "https://example.test/arc").id
        manager.show(arc, focus: false)
        let arcPage = manager.runtime(for: arc)!.browser
        let spaces = observer.videoSpaces.count
        manager.browser(arcPage, didChangeFullscreen: true)
        expect(observer.videoSpaces.count == spaces && observer.fullscreenChanges.last.map { $0.fullscreen && $0.tab == arc } == true,
               "with the setting off the window goes full screen with the page")
        manager.closeAll()
    }

    @MainActor
    static func main() async {
        reuseExistingTabsCase()
        commandPeriodFromPageCase()
        mainDocumentLoadingCase()
        fullscreenVideoOwnSpaceCase()
        downloadSourceAdoptionCase()
        downloadOpenedByAddressCase()
        fullscreenTabClosedCase()
        askedPageCloseCase()
        fullscreenTabLeftCase()
        await sparePagesCase()
        duplicatePageCase()
        await tabFaviconsCase()
        sameFaviconStoresNothingCase()
        unchangedFaviconCase()
        toolbarSamplerDecodeCase()
        await snapshotMemoryAndFreshnessCase()
        await firstSnapshotIsTakenAgainCase()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let id = store.createTab(url: "https://example.test/pinned").id
        manager.show(id, focus: false)
        let old = manager.runtime(for: id)!
        let snapshotWork = old.snapshotWork!
        old.browser.onClose = {
            expect(manager.runtime(for: id) == nil, "active ownership is retired before CEF close starts")
        }
        manager.unload(id)
        expect(old.browser.closeRequested && snapshotWork.isCancelled, "unloading requests close and cancels queued snapshot work")
        expect(manager.visibleTabID == nil && old.browser.containerView.superview == nil, "retired page is removed from the visible shell immediately")
        manager.show(id, focus: false)
        let replacement = manager.runtime(for: id)!
        expect(replacement !== old && !replacement.browser.closeRequested, "reopening before CEF close completes creates a live replacement")
        old.browser.navigate(to: "https://example.test/stale")
        expect(store.item(id)?.tab?.url == "https://example.test/pinned", "late navigation from the retired browser cannot change the replacement URL")
        old.browser.closedByPage = true
        old.browser.finishClose()
        expect(manager.runtime(for: id) === replacement && manager.visibleTabID == id && manager.visibleTabIDs == [id],
               "late close cannot remove or deselect the replacement")
        expect(observer.closedTabs.isEmpty, "late page-close cannot archive the replacement tab")
        manager.browserRequestsActivation(old.browser, byPage: false)
        manager.browserRequestsActivation(replacement.browser, byPage: false)
        expect(observer.activatedTabs == [id], "an extension's tabs.update activation reaches only the live page's tab")
        manager.browserRequestsActivation(replacement.browser, byPage: true)
        expect(observer.activatedTabs == [id, id] && observer.activatedByPage == [false, true],
               "a page's own focus request (a notification click) arrives marked as the page's")

        // The page's context menu: Open Link in New Window / Little Window / Incognito Window and
        // Capture Image… go to the window, with the tab's space; a closed page's requests don't.
        manager.browser(replacement.browser, requestsWindowWithURL: "https://example.test/link", kind: .little)
        manager.browser(old.browser, requestsWindowWithURL: "https://example.test/stale", kind: .new)
        expect(observer.openedLinks.map(\.url) == ["https://example.test/link"] && observer.openedLinks.first?.kind == .little
               && observer.openedLinks.first?.space == store.spaceID(ofItem: id) && observer.openedLinks.first?.incognito == false,
               "Open Link in Little Window reaches the window with the tab's space")
        manager.browser(replacement.browser, requestsCaptureOfImageAt: NSPoint(x: 12, y: 34))
        manager.browser(old.browser, requestsCaptureOfImageAt: NSPoint(x: 1, y: 1))
        expect(observer.capturedImages.count == 1 && observer.capturedImages.first?.tab == id
               && observer.capturedImages.first?.point == NSPoint(x: 12, y: 34),
               "Capture Image… reaches the window for the live page's tab only")
        manager.browser(replacement.browser, requestsSplitPaneWithURL: "https://example.test/entry")
        manager.browser(old.browser, requestsSplitPaneWithURL: "https://example.test/stale-entry")
        expect(observer.splitLinks.map(\.url) == ["https://example.test/entry"] && observer.splitLinks.first?.tab == id,
               "Open Link in Split View reaches the window with the live page's tab, a closed page's doesn't")
        selectionTranslationCase(manager, store, live: replacement.browser, closed: old.browser, tab: id)
        selectionTranslationAsksCase(manager, live: replacement.browser)
        await optionClickSplitCase(manager, observer, live: replacement.browser, closed: old.browser, tab: id)
        pageViewTabCase(manager, replacement, tab: id)
        optionCommandLittleWindowCase(manager, store, observer, live: replacement.browser, closed: old.browser, tab: id)
        openedPageKeptCase(manager, live: replacement.browser, closed: old.browser)

        let retainedID = store.createTab(url: "https://example.test/retained").id
        weak var retainedBrowser = manager.ensureRuntime(for: retainedID)?.browser
        manager.unload(retainedID)
        expect(retainedBrowser != nil, "CEF's weak owner remains alive while asynchronous close is pending")
        retainedBrowser?.finishClose()
        expect(retainedBrowser == nil, "completed teardown releases the retired browser")
        retainedBrowser = nil

        let synchronousID = store.createTab(url: "https://example.test/pending-creation").id
        let synchronous = manager.ensureRuntime(for: synchronousID)!.browser
        synchronous.onClose = { [weak synchronous] in synchronous?.finishClose() }
        manager.unload(synchronousID)
        expect(manager.runtime(for: synchronousID) == nil, "a never-created browser can close synchronously without leaving ownership behind")

        replacement.browser.closedByPage = true
        replacement.browser.finishClose()
        expect(manager.runtime(for: id) == nil && manager.visibleTabID == nil && observer.closedTabs == [id],
               "the active page's own close still removes its runtime and reports the tab close")

        embeddedPageHandoffCase()
        unloadWhileAskingCase(profileChanged: false)
        unloadWhileAskingCase(profileChanged: true)
        moveWhileAskingCase(explicitHandoff: false)
        moveWhileAskingCase(explicitHandoff: true)
        splitCopyWhileAskingCase()
        separatePinnedTabKeepsLivePageCase()
        separatedTabKeepsMuteCase()
        await snapshotCase()
        await crossSiteHandoverCase()
        loadingTabCase()
        linkPreviewClearsCase()
        themeDataCase()
        adoptedStyleCase()
        adoptBatchOrderCase()
        pageStyleRefreshCase()
        await canvasFallbackAfterBoostOffCase()
        keptLightCase()
        keptLightSkippedWhenEngineHandlesAdaptiveDarkCase()
        boostAfterLateAddressCase()
        boostAfterRedirectCase()
        await boostSizeCase()
        await sleepCase("an unchanged idle page sleeps", shouldSleep: true) { _, _ in }
        await sleepCase("loading started while the probe was pending stays awake") { _, rt in rt.browser.setLoading(true) }
        await sleepCase("a completed same-URL reload invalidates the old probe") { _, rt in
            rt.browser.setLoading(true); rt.browser.setLoading(false)
        }
        await sleepCase("navigation invalidates the old document's idle reply") { _, rt in
            rt.browser.navigate(to: "https://example.test/new-document")
        }
        await sleepCase("media capture started while the probe was pending stays awake") { _, rt in rt.browser.isCapturingMedia = true }
        await sleepCase("DevTools opened while the probe was pending stays awake") { _, rt in rt.browser.hasDevTools = true }
        await sleepCase("Picture in Picture started while the probe was pending stays awake") { _, rt in rt.browser.isInPictureInPicture = true }
        await sleepCase("a tab shown before the idle reply stays awake") { manager, rt in manager.show(rt.tabID, focus: false) }
        await sleepCase("a tab shown then hidden again has a fresh idle interval") { manager, rt in
            manager.show(rt.tabID, focus: false); manager.show(nil, focus: false)
        }
        await sleepCase("an old probe cannot unload a replacement runtime") { manager, rt in
            manager.unload(rt.tabID)
            manager.ensureRuntime(for: rt.tabID)?.hiddenAt = Date.distantPast
        }
        await sleepCase("an exception reply cannot authorize sleeping", reply: #"{"exceptionDetails":{},"result":{"value":""}}"#) { _, _ in }
        await sleepCase("a page holding typed text stays awake", reply: #"{"result":{"type":"string","value":"typed"}}"#) { _, _ in }
        await refusalBackoffCase()
        recentTabsCase()
        recentTabsOverAllWindowsCase()
        sleptPagesBudgetCase()
        timerAsksSixteenCase()
        freezingVoteCase()
        await freezingErrorCase()
        await keepActiveSitesCase()
        await sleepClockCase()
        await pressureSweepCase()
        await discardCase()
        await failedPageSleepsWithoutItsErrorTitleCase()
        pageHistoryUnchangedCase()
        pageHistoryForgetCase()
        await pageHistoryPrunePreservesLaunchAutoArchivedCase()
        await pageHistoryClosedCase()
        pageHistoryStoreDebouncesAndFlushesCase()
        reclaimMemoryNowCancelsDelayedReclaimCase()
        await discardReclaimsMemoryAndKeepsSparesCase()
        await discardedPageLoadCase()
        await discardedPageColoursCase()
        await sleepCountsCase()
        shortTimerCase()
        recentlyAudibleCase()
        soundStartsCase()
        speakerHoldsQuietGapsCase()
        speakerHoldMovesWithItsTabCase()
        adoptedPlayingPageHoldsItsFirstPauseCase()
        await audiblePageStaysAwakeCase()
        await suspendedMediaSleepsCase()
        await sweepThatClosesNothingCase()
        devToolsCase()
        undockedDevToolsWindowCase()
        devToolsFrontendCase()
        devToolsPickerKeysCase()
        extensionTabActivationCase()
        await translationCase()
        await beforeUnloadCase()
        nowPlayingCase()
        await visibleVideoPlaybackCase()
        await nowPlayingAfterSleepCase()
        await nowPlayingResumeWithinHoldCase()
        musicNotesPauseWithinHoldCase()
        await nowPlayingPictureInPictureCase()
        nowPlayingSkipsPictureInPictureCase()
        nowPlayingSkipsUncontrollableSoundCase()
        nowPlayingFollowsMediaSessionCase()
        await nowPlayingIslandReadsMediaCase()
        await nowPlayingIslandPausesWhileHiddenOrOccludedCase()
        await playerArtworkCacheCase()
        await leaveVideoTabPictureInPictureCase()
        await returnTakesBackUnheardPictureInPictureCase()
        lostPictureInPictureWindowCase()
        await webKitPictureInPictureCase()
        webKitPictureInPictureBackToTabCase()
        webKitPictureInPictureReturnLiftCase()
        await pictureInPicturePerSiteCase()
        await splitCopySleepsPinnedTabCase()
        await coveredWindowPictureInPictureCase()
        autoPiPCandidateCase()
        await userPictureInPictureStaysOnReturnCase()
        pictureInPictureMinimizeCase()
        pictureInPictureMinimizeSilentCase()
        lockedSpacePagesCase()
        pictureInPictureBackToTabSpaceCase()
        await agentCallFocusCase()
        agentFocusAcrossWindowsCase()
        await callPictureInPictureCase()
        callAskedOnceHiddenCase()
        await playerMediaSessionCase()
        await playerCallCase()
        await playerPausesOutsideDocumentCase()
        await islandHidesOutsideDocumentTimeCase()
        frameLoadKeepsReadingCase()
        await subframeDuringToolbarReadCase()
        hiddenFrameLoadsCase()
        await frameLoadReadsAskOnPageAgainCase()
        captureAfterAGonePageCase()
        failedReadingReadsAgainCase()
        uncommittedLoadSkipsCapturesCase()
        await captureFreezeOverlayCase()
        pageColoursCase()
        await toolbarSampleCase()
        await pagePictureCopyCase()
        await toolbarDirectSampleCase()
        await toolbarLiveAppearanceCase()
        syncedDocumentKeepsLivePagesCase()
        extensionPageRetryCase()
        heldPageRetryCase()
        heldPageFocusCase()
        await sleepCase("malformed or missing replies cannot authorize sleeping", reply: nil) { _, _ in }
        await pageProbeCase()
        await pageEngineCase()
        await temporaryEngineCase()
        await protectedVideoCase()
        closedVideoStateCase()
        await widevineFailureCase()
        liveTabOpenerCase()
        await backgroundTabToastCase()
        agentKeepsTabsBehindCase()
        popupFilterCase()
        uBlockOriginChosenCase()
        backgroundTabsBelowCurrentCase()
        tidyGroupLinkCase()
        pinnedFolderLinkCase()
        optionShiftClickInGroupCase()
        linkRouteCase()
        backgroundPageStartsHiddenCase()
        heldSparesCase()
        pageHistoryCase()
        await permissionWaitsForItsTabCase()
        permissionPopoverStepsAsideCase()
        await permissionBlockerQueueAndWithdrawalCase()
        await askOnPageQuoteCase()
        await askOnPageSnapshotCase()
        findCorrelationCase()
        findAfterLoadCase()
        findBarLeavesWithThePageCase()
        await linkAndRedirectSpaceRoutingCase()
        await linkTabLeftBehindCase()
        blockedPopupsFromSharedFavoriteCase()
        popUpPeekAskCase()
        await deferredBackgroundReaderProbeCase()
        readerProbeWhileFramesLoadCase()
        print("Browser manager lifecycle: \(checks) checks passed")
    }

    // Duplicate Tab copies the live page (its session storage and history) in a page of its own (#1893).
    // promise: #1893
    @MainActor
    private static func duplicatePageCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let url = "https://example.test/duplicate"
        let source = manager.ensureRuntime(for: store.createTab(url: url).id)!.browser
        let copy = store.createTab(url: url, select: false).id
        manager.duplicatePage(source, into: copy)
        let page = manager.runtime(for: copy)?.browser
        expect(page?.duplicatedFrom === source && page?.startedHidden == true,
               "Duplicate snapshots the live source in a separate hidden page before selection")
        manager.closeAll()
    }

    // A link that loads another page under the open find bar ends the bar's search as the load starts (#440), and once
    // that load ends the window is told once, so the bar searches the new page for its words (FindAfterLoad, #1510).
    @MainActor
    private static func findAfterLoadCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let tab = store.createTab(url: "https://example.test/find").id
        manager.show(tab, focus: false)
        let browser = manager.visibleRuntime!.browser
        manager.find("link", forward: true)
        expect(manager.findState.request != nil, "the bar searches the page")
        // An ad or a widget loading again and again in a frame is the same page: the search and its count stand, and
        // nothing is searched again as each of those loads ends.
        browser.setFrameLoading(true)
        browser.setFrameLoading(false)
        browser.setFrameLoading(true)
        browser.setFrameLoading(false)
        expect(manager.findState.request != nil, "a frame's load leaves the bar's search running")
        expect(observer.findPagesLoaded.isEmpty, "and asks for no search again")
        browser.setLoading(true)
        expect(manager.findState.request == nil, "a load in the bar's tab ends its search (#440)")
        expect(observer.findPagesLoaded.isEmpty, "nothing is searched while the new page loads")
        browser.setLoading(false)
        expect(observer.findPagesLoaded == [tab], "once the page has loaded, the window is told to search it again")
        manager.browser(browser, didChangeLoading: false, canGoBack: true, canGoForward: false)
        expect(observer.findPagesLoaded == [tab], "a frame that ends loading again asks for no more searches")
        manager.browser(browser, didChangeURL: "https://example.test/next")
        manager.find("link", forward: true)
        manager.browser(browser, didChangeLoading: false, canGoBack: true, canGoForward: false)
        expect(observer.findPagesLoaded == [tab], "a search started after the load stopped one stands: the load's end searches nothing")
        // A link's load starts before its navigation counts (Chromium turns loading as the request goes out and counts the
        // navigation with the new address), and the page answers the search in between. The search stands until the
        // address changes, and the new page is searched once it has loaded. The load's start alone made that answer end
        // the search unmarked, so the bar never searched the new page (find-bar-new-page).
        let request = manager.findState.request!
        browser.setFrameLoading(true)
        manager.browser(browser, didFindMatches: 3, activeMatch: 1, generation: request.id, quote: false, identifier: 9, finalUpdate: true)
        expect(manager.findState.request == request && manager.findState.count == 3,
               "the page's answer as a link's load starts still counts: the search is the bar's until the address changes")
        manager.find("link", forward: true)
        expect(manager.findState.request == request, "and the bar's next ⌘G goes on with the same search")
        browser.navigationStarts += 1
        browser.navigate(to: "https://example.test/linked")
        expect(manager.findState.request == nil, "the new address ends the search")
        browser.setFrameLoading(true)
        browser.setFrameLoading(false)
        expect(observer.findPagesLoaded == [tab, tab], "once the linked page has loaded, the window is told to search it again")
    }

    // promise: #2149
    // Arc's find bar closes when its tab's address changes, an anchor on the same page included, and stays through a
    // reload: the window is told when the tab it searched changes address, not for a reload.
    @MainActor
    private static func findBarLeavesWithThePageCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let tab = store.createTab(url: "https://example.test/find").id
        manager.show(tab, focus: false)
        let browser = manager.visibleRuntime!.browser
        manager.find("link", forward: true)
        manager.browser(browser, didChangeURL: "https://example.test/find")
        expect(observer.findPagesLeft.isEmpty, "a reload keeps the bar")
        manager.browser(browser, didChangeURL: "https://example.test/find#section")
        expect(observer.findPagesLeft == [tab], "an anchor on the same page: the window is told, as Arc closes its bar")
        manager.browser(browser, didChangeURL: "https://example.test/next")
        expect(observer.findPagesLeft == [tab, tab], "another page in the tab: the window is told, and closes the bar")
        let other = store.createTab(url: "https://example.test/other", select: false).id
        let otherPage = manager.ensureRuntime(for: other)!.browser
        manager.browser(otherPage, didChangeURL: "https://example.test/elsewhere")
        expect(observer.findPagesLeft == [tab, tab, other], "every tab is reported; the window closes the bar only over its own")
        manager.closeAll()
    }

    @MainActor
    private static func findCorrelationCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let tab = store.createTab(url: "https://example.test/find").id
        let other = store.createTab(url: "https://example.test/other").id
        manager.show(tab, focus: false)
        let original = manager.visibleRuntime!.browser
        manager.find("absent", forward: true)
        let old = manager.findState.request!
        // A native callback already captured its tag before delivery was queued.
        let oldDelivery = {
            manager.browser(original, didFindMatches: 0, activeMatch: 0, generation: old.id, quote: false, identifier: 1, finalUpdate: true)
        }
        manager.prepareFind("matching")
        oldDelivery()
        expect(manager.findState.count == nil && !manager.canAskFind(query: "matching", enabled: true, forward: true),
               "an old final zero delivered after a synchronous edit cannot authorize Ask")
        let current = manager.findState.request!
        manager.browser(original, didFindMatches: 3, activeMatch: 1, generation: current.id, quote: false, identifier: 2, finalUpdate: true)
        expect(observer.findStates.last?.count == 3 && manager.findState.activeMatch == 1,
               "the current browser's tagged native final updates accepted ordinary Find state")
        manager.find("matching", forward: false)
        expect(manager.findState.request?.id == current.id, "next/previous preserve the current native query session")
        for change in 0..<7 {
            manager.find("absent", forward: true)
            let browser = manager.visibleRuntime!.browser
            let request = manager.findState.request!
            manager.browser(browser, didFindMatches: 0, activeMatch: 0, generation: request.id, quote: false, identifier: 3, finalUpdate: true)
            expect(manager.canAskFind(query: "absent", enabled: true, forward: true), "current final zero is eligible before owner changes")
            switch change {
            case 0: browser.setLoading(true); browser.setLoading(false)
            case 1: manager.show(other, focus: false); manager.show(tab, focus: false)
            case 2: store.profilePaths[tab] = "/different-profile"
            case 3: manager.unload(tab); manager.show(tab, focus: false)
            case 4: manager.show([tab, other], focused: other, focus: false)
            case 5: manager.stopFinding(true)
            default: browser.navigate(to: "https://example.test/find")
            }
            manager.browser(browser, didFindMatches: 0, activeMatch: 0, generation: request.id, quote: false, identifier: 3, finalUpdate: true)
            expect(!manager.canAskFind(query: "absent", enabled: true, forward: true),
                   "late final zero cannot survive reload, focus, profile, runtime, split, close or same-URL change (\(change))")
            store.profilePaths[tab] = nil
            manager.show(tab, focus: false)
        }
        manager.find("absent", forward: true, purpose: .quote)
        let quote = manager.findState.request!
        manager.browser(manager.visibleRuntime!.browser, didFindMatches: 0, activeMatch: 0, generation: quote.id, quote: true, identifier: 4, finalUpdate: true)
        expect(manager.findState.count == 0 && !manager.canAskFind(query: "absent", enabled: true, forward: true),
               "quote navigation has results but cannot complete ordinary Find")
        manager.browser(original, requestsFindAction: .show)
        expect(observer.findActions.isEmpty, "retired browser's native command cannot open the current panel")
        manager.browser(manager.visibleRuntime!.browser, requestsFindAction: .next)
        expect(observer.findActions == [.next], "current native Chrome Find is routed to the app Find owner")
        manager.closeAll()
    }

    @MainActor
    private static func resolveAskDocument(_ manager: BrowserManager, mime: String = "text/html") async {
        manager.refreshAskOnPageDocument()
        guard manager.askOnPageDocumentRead != nil, let browser = manager.visibleRuntime?.browser else { return }
        let reply = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": [
            "url": browser.currentURL, "contentType": mime]]]), encoding: .utf8)!
        browser.replies.removeLast().completion(reply, nil)
        // The production native callback enqueues its complete mutation before this FIFO marker.
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    // promise: #393
    @MainActor
    private static func askOnPageQuoteCase() async {
        let store = SidebarStore(), observer = Observer()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.delegate = observer
        let tab = store.createTab(url: "https://example.test/article").id
        manager.show(tab, focus: false)
        await resolveAskDocument(manager)
        let browser = manager.visibleRuntime!.browser
        let text = "The café opens at 09:30."
        let hit = #"{"result":{"value":{"found":true,"startNode":0,"startOffset":0,"endNode":0,"endOffset":24}}}"#
        let yes = #"{"result":{"value":{"found":true}}}"#, no = #"{"result":{"value":{"found":false}}}"#
        func turn() async { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } }
        var results: [Bool?] = [], usable = true
        func start() -> AskOnPage.FindRequest {
            manager.clearAskOnPageQuote()
            let request = manager.prepareFind(text, matchCase: true, purpose: .quote)!
            manager.findAskOnPageQuote(text, in: manager.askOnPageContext()!, request: request,
                                      isCurrent: { usable }) { results.append($0) }
            return request
        }
        let request = start()
        expect(browser.guardedEvaluations.removeFirst()(), "current lookup passes its final setup authorization")
        browser.replies.removeLast().completion(hit, nil); await turn()
        expect(results.isEmpty && manager.findState.request == request, "lookup alone cannot report found or replace quote generation")
        manager.browser(browser, didFindMatches: 99, activeMatch: 1, generation: request.id, quote: true, identifier: 7, finalUpdate: true)
        expect(results.isEmpty, "generic native Find counts never complete a quote DOM operation")
        expect(browser.guardedEvaluations.removeFirst()(), "current effect passes its final setup authorization")
        browser.replies.removeLast().completion(yes, nil); await turn()
        expect(results.count == 1 && results[0] == true && manager.findState.request == request,
               "only the completed current effect reports found using the same quote generation")
        manager.find("ordinary input", forward: false)
        let ordinary = manager.findState.request!
        manager.find("ordinary input", forward: true)
        expect(ordinary.purpose == .ordinary && manager.findState.request == ordinary,
               "ordinary input restores its own generation and repeated next/previous keeps it")
        results.removeAll()
        _ = start(); _ = browser.guardedEvaluations.removeFirst()()
        browser.replies.removeLast().completion(no, nil); await turn()
        expect(results.count == 1 && results[0] == false && browser.guardedEvaluations.isEmpty,
               "a completed exact not-found lookup has no effect phase or native highlight")
        results.removeAll()
        _ = start(); _ = browser.guardedEvaluations.removeFirst()()
        browser.replies.removeLast().completion(hit, nil); await turn()
        usable = false
        expect(!browser.guardedEvaluations.removeFirst()(), "revoked service authority rejects a late effect setup before dispatch")
        await turn()
        expect(results.count == 1 && results[0] == nil, "unavailable/disabled authority retires status rather than inventing not-found")
        usable = true; results.removeAll()
        _ = start(); _ = browser.guardedEvaluations.removeFirst()()
        browser.replies.removeLast().completion(hit, nil); await turn()
        _ = browser.guardedEvaluations.removeFirst()()
        let committedEffect = browser.replies.removeLast().completion
        manager.find("current ordinary", forward: true)
        let afterCommit = manager.findState
        committedEffect(yes, nil); await turn()
        expect(results.count == 1 && results[0] == nil && manager.findState == afterCommit,
               "invalidation after IPC commit still rejects status/native Find and cannot steal ordinary ownership")
        results.removeAll()
        _ = start(); _ = browser.guardedEvaluations.removeFirst()()
        let late = browser.replies.removeLast().completion
        manager.find("restored question", forward: true)
        let restored = manager.findState
        late(hit, nil); await turn()
        expect(results.count == 1 && results[0] == nil && manager.findState == restored && browser.guardedEvaluations.isEmpty,
               "ordinary Find retires pending quote effects and late lookup cannot steal restored ownership")
        results.removeAll()
        _ = start(); _ = browser.guardedEvaluations.removeFirst()()
        browser.replies.removeLast().completion(hit, nil); await turn()
        browser.setLoading(true); browser.setLoading(false)
        expect(!browser.guardedEvaluations.removeFirst()(), "same-URL new navigation invalidates effect setup")
        await turn()
        expect(results.count == 1 && results[0] == nil, "a retired document never publishes quote status")
        manager.closeAll()
    }

    @MainActor
    private static func askOnPageSnapshotCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let tab = store.createTab(url: "https://example.test/article").id
        let other = store.createTab(url: "https://example.test/other").id
        manager.show(tab, focus: false)
        let text = "A complete synthetic article sentence that can be used as page context and quoted."
        let reply = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": [
            "url": "https://example.test/article", "title": "Article", "text": text,
            "contentType": "text/html", "truncated": false]]]), encoding: .utf8)!
        let browser = manager.visibleRuntime!.browser
        expect(manager.askOnPageContext() == nil, "Ask remains disabled before actual current document type resolves")
        await resolveAskDocument(manager)
        let context = manager.askOnPageContext()!
        var received: [AskOnPagePrompt.Page?] = []
        manager.askOnPageSnapshot(context) { received.append($0) }
        browser.replies.removeLast().completion(reply, nil)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        expect(received.count == 1 && received[0]?.text == text, "Ask context is returned from the captured current browser")

        for change in 0..<5 {
            await resolveAskDocument(manager)
            let current = manager.askOnPageContext()!
            let active = manager.visibleRuntime!.browser
            received.removeAll()
            manager.askOnPageSnapshot(current) { received.append($0) }
            let complete = active.replies.removeLast().completion
            switch change {
            case 0: active.setLoading(true); active.setLoading(false)
            case 1: manager.show(other, focus: false); manager.show(tab, focus: false)
            case 2: store.profilePaths[tab] = "/different-profile"
            case 3: manager.unload(tab); manager.show(tab, focus: false)
            default: manager.show([tab, other], focused: other, focus: false)
            }
            complete(reply, nil)
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            expect(received.count == 1 && received[0] == nil,
                   "Ask rejects an obsolete snapshot after reload, focus away/back, profile change, replacement or split focus (case \(change))")
            store.profilePaths[tab] = nil
            manager.show(tab, focus: false)
        }
        received.removeAll()
        manager.askOnPageSnapshot(context) { received.append($0) }
        expect(received.count == 1 && received[0] == nil, "an obsolete request is rejected before page evaluation")
        let internalPage = store.createTab(url: "cra://settings").id
        manager.show(internalPage, focus: false)
        expect(manager.askOnPageContext() == nil, "internal browser pages are ineligible before extraction")
        for (url, mime, privatePage) in [
            ("https://example.test/extensionless-pdf", "application/pdf", false),
            ("https://example.test/extensionless-image", "image/svg+xml", false),
            ("https://example.test/extensionless-movie", "video/mp4", false),
            ("https://search.arc.net/article", "text/html", false),
            ("file:///tmp/article.html", "text/html", false),
            ("https://example.test/private", "text/html", true)] {
            let id = store.createTab(url: url).id
            if privatePage { store.incognitoItems.insert(id) }
            manager.show(id, focus: false)
            await resolveAskDocument(manager, mime: mime)
            expect(manager.askOnPageContext() == nil && manager.findPageContext() != nil,
                   "resolved PDF/image/movie, Arc Search, file and private eligibility never disables ordinary Find: \(url)")
        }
        let disguisedHTML = store.createTab(url: "https://example.test/page.pdf").id
        manager.show(disguisedHTML, focus: false)
        await resolveAskDocument(manager, mime: "text/html")
        expect(manager.askOnPageContext() != nil,
               "actual HTML MIME takes precedence over a misleading .pdf suffix")
        expect(AskOnPageDocument.kind(url: URL(string: "https://example.test/document")!, mimeType: "application/pdf") == .pdf
            && AskOnPageDocument.kind(url: URL(string: "https://example.test/document")!, mimeType: "image/svg+xml") == .image
            && AskOnPageDocument.kind(url: URL(string: "https://example.test/document")!, mimeType: "video/mp4") == .movie,
            "resolved UTType conformance rejects MIME subtypes without relying on filename suffixes")
        manager.invalidateAskOnPageDocument()
        manager.refreshAskOnPageDocument()
        let oldTypeReply = manager.visibleRuntime!.browser.replies.removeLast().completion
        manager.visibleRuntime!.browser.setLoading(true)
        manager.visibleRuntime!.browser.setLoading(false)
        manager.refreshAskOnPageDocument()
        let newTypeReply = manager.visibleRuntime!.browser.replies.removeLast().completion
        let oldType = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": [
            "url": "https://example.test/page.pdf", "contentType": "text/html"]]]), encoding: .utf8)!
        oldTypeReply(oldType, nil)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        expect(manager.askOnPageContext() == nil && manager.askOnPageDocumentRead != nil,
               "a late same-URL old type probe cannot enable Ask or consume the current type request")
        let newType = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": [
            "url": "https://example.test/page.pdf", "contentType": "application/pdf"]]]), encoding: .utf8)!
        newTypeReply(newType, nil)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        expect(manager.askOnPageContext() == nil && manager.askOnPageDocumentRead == nil,
               "current extensionless/resolved PDF evidence stays ineligible after a stale HTML probe")
        for malformed in ["{}", "not JSON", String(repeating: "x", count: 20_001),
            #"{"result":{"value":{"url":"https://example.test/other","contentType":"text/html"}}}"#,
            #"{"result":{"value":{"url":"https://example.test/page.pdf","contentType":""}}}"#,
            #"{"result":{"value":{}},"exceptionDetails":{}}"#] {
            manager.invalidateAskOnPageDocument()
            manager.refreshAskOnPageDocument()
            manager.visibleRuntime!.browser.replies.removeLast().completion(malformed, nil)
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            expect(manager.askOnPageContext() == nil && manager.askOnPageDocument == nil,
                   "malformed, oversized, exception and wrong-document type metadata cannot enable Ask")
        }
        manager.closeAll()
    }

    @MainActor
    private static func tabFaviconsCase() async {
        let store = SidebarStore()
        let cache = FaviconCache()
        let manager = BrowserManager(store: store, favicons: cache, container: NSView())
        defer { manager.closeAll() }
        let first = store.createTab(url: "https://gitlab.com/projects/pr1").id
        let second = store.createTab(url: "https://gitlab.com/projects/pr2").id
        let firstBrowser = manager.ensureRuntime(for: first)!.browser
        let secondBrowser = manager.ensureRuntime(for: second)!.browser
        let orange = NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-orange.png")!
        let blue = NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-blue.png")!
        let iconURL = "https://gitlab.com/favicon.ico"
        manager.browser(firstBrowser, didLoadFavicon: orange, forURL: iconURL)
        manager.browser(secondBrowser, didLoadFavicon: blue, forURL: iconURL)
        let firstKey = store.item(first)!.tab!.faviconKey!
        let secondKey = store.item(second)!.tab!.faviconKey!
        expect(firstKey != secondKey, "tabs with the same favicon URL have independent cache entries")
        expect(cache.image(forKey: firstKey) === orange && cache.image(forKey: secondKey) === blue,
               "loading the second project preserves the first project's icon")
        let orangeColor = cache.dominantColor(forKey: firstKey)
        let blueColor = cache.dominantColor(forKey: secondKey)
        expect(orangeColor != nil && blueColor != nil && orangeColor != blueColor, "the fixture icons have different colors")
        manager.browser(firstBrowser, didLoadFavicon: blue, forURL: "data:image/png;base64,blue")
        expect(store.item(first)?.tab?.faviconKey == firstKey, "a dynamic favicon reuses the tab's cache entry")
        expect(cache.dominantColor(forKey: firstKey) == blueColor, "an updated favicon refreshes its cached color")
        manager.browser(secondBrowser, didLoadFavicon: orange, forURL: iconURL)
        expect(cache.image(forKey: firstKey) === blue && cache.image(forKey: secondKey) === orange,
               "updating a pipeline icon leaves the other project's icon unchanged")

        let privateTab = store.createTab(url: "https://gitlab.com/projects/private").id
        store.incognitoItems.insert(privateTab)
        let privateBrowser = manager.ensureRuntime(for: privateTab)!.browser
        manager.browser(privateBrowser, didLoadFavicon: blue, forURL: iconURL)
        let privateKey = store.item(privateTab)!.tab!.faviconKey!
        expect(privateKey != firstKey && privateKey != secondKey, "an incognito tab has its own favicon")
        let disk = FaviconCache()
        for _ in 0..<100 {
            disk.reset()
            if disk.dominantColor(forKey: firstKey) == blueColor && disk.dominantColor(forKey: secondKey) == orangeColor { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        expect(disk.dominantColor(forKey: firstKey) == blueColor && disk.dominantColor(forKey: secondKey) == orangeColor,
               "a fresh cache restores each project's last icon, including a dynamic favicon")
        expect([firstKey, secondKey].allSatisfy { FileManager.default.fileExists(atPath: AppPaths.favicons.appendingPathComponent(FaviconCache.fileName($0)).path) },
               "each project has its own persisted favicon instead of relying on the host fallback")
        expect(!FileManager.default.fileExists(atPath: AppPaths.favicons.appendingPathComponent(FaviconCache.fileName(privateKey)).path),
               "an incognito favicon is never written to disk")
        manager.unload(first)
        manager.browser(firstBrowser, didLoadFavicon: orange, forURL: iconURL)
        expect(cache.image(forKey: firstKey) === blue, "a retired browser cannot replace a tab's favicon")
    }

    // promise: #1374
    /// Chromium reports a page's icon on every load and for each icon candidate. Storing the same pixels again
    /// notified every reader of the cache (each sidebar list rebuilt) and wrote the file again.
    @MainActor
    private static func sameFaviconStoresNothingCase() {
        let store = SidebarStore()
        let cache = FaviconCache()
        let manager = BrowserManager(store: store, favicons: cache, container: NSView())
        defer { manager.closeAll() }
        let id = store.createTab(url: "https://gitlab.com/projects/pr1").id
        let browser = manager.ensureRuntime(for: id)!.browser
        let iconURL = "https://gitlab.com/favicon.ico"
        let blue = NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-blue.png")!
        manager.browser(browser, didLoadFavicon: blue, forURL: iconURL)
        let key = store.item(id)!.tab!.faviconKey!
        let changes = NSMutableArray()
        withObservationTracking { _ = cache.images } onChange: { changes.add(1) }
        manager.browser(browser, didLoadFavicon: NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-blue.png")!, forURL: iconURL)
        expect(changes.count == 0 && cache.image(forKey: key) === blue, "the same icon reported again stores nothing")
        manager.browser(browser, didLoadFavicon: NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-orange.png")!, forURL: iconURL)
        expect(changes.count == 1 && cache.image(forKey: key) !== blue, "a new icon is stored")

        // The same pixels still reach the disk when they aren't there yet (Greptile on #1375).
        func onDisk(_ key: String) -> Bool {
            FaviconCache.waitForWrites()
            return FileManager.default.fileExists(atPath: AppPaths.favicons.appendingPathComponent(FaviconCache.fileName(key)).path)
        }
        let memoryOnly = "test-1374-memory-only"
        cache.store(blue, forKey: memoryOnly, persist: false)
        expect(!onDisk(memoryOnly), "an icon held in memory only isn't written")
        cache.store(NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-blue.png")!, forKey: memoryOnly)
        expect(onDisk(memoryOnly), "the same icon to be saved is written")
        let lost = "test-1374-lost-file"
        cache.store(blue, forKey: lost)
        expect(onDisk(lost), "a new icon is written")
        try? FileManager.default.removeItem(at: AppPaths.favicons.appendingPathComponent(FaviconCache.fileName(lost)))
        cache.store(NSImage(contentsOfFile: "Tests/Fixtures/Pages/icon-blue.png")!, forKey: lost)
        expect(onDisk(lost), "the same icon is written again when its file isn't there (a write that failed)")
    }

    // promise: #1374
    /// Chromium reports a page's icon on every load and for each candidate it tries, mostly the same pixels again. Those
    /// keep the icon already held, so no sidebar list is told of a change, and its file isn't written again. New pixels
    /// still replace it, and pixels first kept only in memory for an incognito page reach the disk once a normal page
    /// reports them.
    @MainActor
    private static func unchangedFaviconCase() {
        let store = SidebarStore()
        let cache = FaviconCache()
        let manager = BrowserManager(store: store, favicons: cache, container: NSView())
        defer { manager.closeAll() }
        func file(_ key: String) -> String { AppPaths.favicons.appendingPathComponent(FaviconCache.fileName(key)).path }
        func exists(_ key: String) -> Bool { FileManager.default.fileExists(atPath: file(key)) }
        func settle(_ done: () -> Bool) { FaviconCache.waitForWrites() }
        // A file not written again keeps what was put there; a write of the icon would replace it.
        let marker = Data("not written again".utf8)
        func untouched(_ key: String) -> Bool { FileManager.default.contents(atPath: file(key)) == marker }
        let orangePath = "Tests/Fixtures/Pages/icon-orange.png", bluePath = "Tests/Fixtures/Pages/icon-blue.png"
        let iconURL = "https://unchanged-icon.test/favicon.ico"

        // An incognito page first: its icon is kept in memory only, under the host's key too.
        let privateTab = store.createTab(url: "https://unchanged-icon.test/private").id
        store.incognitoItems.insert(privateTab)
        manager.browser(manager.ensureRuntime(for: privateTab)!.browser, didLoadFavicon: NSImage(contentsOfFile: orangePath)!,
                        forURL: iconURL)

        let id = store.createTab(url: "https://unchanged-icon.test/inbox").id
        let browser = manager.ensureRuntime(for: id)!.browser
        let first = NSImage(contentsOfFile: orangePath)!
        manager.browser(browser, didLoadFavicon: first, forURL: iconURL)
        let keys = FaviconKey.chain(of: store.item(id)!.tab!.faviconKey!)
        settle { keys.allSatisfy(exists) }
        expect(keys.allSatisfy(exists), "a normal page's icon is written under its own, its section's and its host's keys, "
               + "the host's too although an incognito page showed the same pixels first")
        let held = keys.map { cache.storedImage($0) }
        for k in keys { FileManager.default.createFile(atPath: file(k), contents: marker) }

        // The same pixels again, in a new image as the bridge hands over each report.
        for _ in 0..<3 { manager.browser(browser, didLoadFavicon: NSImage(contentsOfFile: orangePath)!, forURL: iconURL) }
        expect(zip(keys, held).allSatisfy { cache.storedImage($0) === $1 },
               "the same pixels again keep the icon already held, so its readers aren't told of a change")
        // Chromium hands the same icon over in another bitmap layout by turns (GitHub's: alpha first, then last).
        let relaid = alphaFirst(NSImage(contentsOfFile: orangePath)!)
        expect(relaid.tiffRepresentation != first.tiffRepresentation, "the icon in another layout encodes differently")
        manager.browser(browser, didLoadFavicon: relaid, forURL: iconURL)
        expect(zip(keys, held).allSatisfy { cache.storedImage($0) === $1 },
               "the same pixels in another bitmap layout keep the icon already held")
        FaviconCache.waitForWrites()
        expect(keys.allSatisfy(untouched), "the same pixels again aren't written again")

        // New pixels replace the icon and are written.
        let blue = NSImage(contentsOfFile: bluePath)!
        manager.browser(browser, didLoadFavicon: blue, forURL: iconURL)
        expect(keys.allSatisfy { cache.storedImage($0) === blue }, "new pixels replace the icon")
        settle { keys.allSatisfy(exists) }
        expect(keys.allSatisfy(exists), "new pixels are written")

        // Soft edges (partial alpha): unpremultiplied alpha last, as Chromium decodes a PNG, then the same picture
        // premultiplied alpha first.
        let soft = softIcon()
        let softTab = store.createTab(url: "https://soft-icon.test/").id
        let softBrowser = manager.ensureRuntime(for: softTab)!.browser
        manager.browser(softBrowser, didLoadFavicon: soft, forURL: "https://soft-icon.test/favicon.ico")
        let softKeys = FaviconKey.chain(of: store.item(softTab)!.tab!.faviconKey!)
        let softHeld = softKeys.map { cache.storedImage($0) }
        expect(softHeld.allSatisfy { $0 === soft }, "an icon with soft edges is stored")
        let softRelaid = alphaFirst(soft)
        expect(softRelaid.tiffRepresentation != soft.tiffRepresentation, "the soft icon in another layout encodes differently")
        manager.browser(softBrowser, didLoadFavicon: softRelaid, forURL: "https://soft-icon.test/favicon.ico")
        expect(zip(softKeys, softHeld).allSatisfy { cache.storedImage($0) === $1 },
               "an icon with soft edges in another bitmap layout keeps the icon already held")
    }

    @MainActor
    private static func toolbarSamplerDecodeCase() {
        func pngData(header: (Int, Int, Int), below: (Int, Int, Int)) -> Data {
            let w = 800, h = 400
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            func fill(_ c: (Int, Int, Int), _ rect: CGRect) {
                ctx.setFillColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
                ctx.fill(rect)
            }
            fill(below, CGRect(x: 0, y: 0, width: w, height: h))
            fill(header, CGRect(x: 0, y: h - 128, width: w, height: 128))
            let data = NSMutableData()
            let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
            CGImageDestinationFinalize(dest)
            return data as Data
        }

        let darkHeader = ToolbarSampler.decode(png: pngData(header: (0x0D, 0x11, 0x17), below: (0xFF, 0xFF, 0xFF)),
                                               scale: 2, scrollbarWidth: 0, canvas: "#FFFFFF")
        expect(darkHeader?.hex == "#0D1117" && darkHeader?.painted == true,
               "non-canvas header decodes exact hex and reports painted without full-frame scan")

        let whiteHeaderColoredBody = ToolbarSampler.decode(png: pngData(header: (0xFF, 0xFF, 0xFF), below: (0xEA, 0xD3, 0xBE)),
                                                           scale: 2, scrollbarWidth: 0, canvas: "#FFFFFF")
        expect(whiteHeaderColoredBody?.hex == "#FFFFFF" && whiteHeaderColoredBody?.painted == true,
               "canvas-matching header over painted body detects painted frame")

        let blankCanvas = ToolbarSampler.decode(png: pngData(header: (0xFF, 0xFF, 0xFF), below: (0xFF, 0xFF, 0xFF)),
                                                scale: 2, scrollbarWidth: 0, canvas: "#FFFFFF")
        expect(blankCanvas?.hex == "#FFFFFF" && blankCanvas?.painted == false,
               "all-canvas frame reports unpainted so canvas retry runs")
    }

    @MainActor
    private static func snapshotMemoryAndFreshnessCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        defer { manager.closeAll() }
        let a = store.createTab(url: "https://example.test/snap-a").id
        let b = store.createTab(url: "https://example.test/snap-b").id
        manager.show(a, focus: false)
        let ra = manager.runtime(for: a)!

        // Large 2560x1600 JPEG viewport downscales cleanly to thumbnail scale.
        let ctx = CGContext(data: nil, width: 2560, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 2560, height: 1600))
        let jpeg = NSMutableData()
        let dest = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        CGImageDestinationFinalize(dest)
        let encoded = (jpeg as Data).base64EncodedString()
        await withCheckedContinuation { continuation in
            manager.captureSnapshot(a) { continuation.resume() }
            ra.browser.reply(to: "Page.captureScreenshot", with: "{\"data\":\"\(encoded)\"}")
        }
        let thumb = TabSwitcherMetrics.thumbnail
        expect(ra.snapshot != nil && (ra.snapshot?.size.width ?? 0) <= thumb.width * 2 + 1
               && (ra.snapshot?.size.height ?? 0) <= thumb.height * 2 + 1,
               "large viewport screenshot decodes down to thumbnail dimensions")
        // #2290: a window showing the page while another window has it draws its whole viewport, sharp, at full size.
        var viewport: NSImage?
        await withCheckedContinuation { continuation in
            BrowserManager.captureViewport(of: ra) { viewport = $0; continuation.resume() }
            ra.browser.reply(to: "Page.captureScreenshot", with: "{\"data\":\"\(encoded)\"}")
        }
        expect(viewport?.size == NSSize(width: 2560, height: 1600), "the viewport capture keeps the page's full size")
        var broken: NSImage? = NSImage()
        await withCheckedContinuation { continuation in
            BrowserManager.captureViewport(of: ra) { broken = $0; continuation.resume() }
            ra.browser.reply(to: "Page.captureScreenshot", with: "{\"data\":\"bm90IGFuIGltYWdl\"}")
        }
        expect(broken == nil, "a reply that isn't an image gives no viewport")

        // Switching away and back within the freshness window does not schedule a redundant snapshot.
        manager.show(b, focus: false)
        let rb = manager.runtime(for: b)!
        let bWork = rb.snapshotWork
        manager.show(a, focus: false)
        expect(bWork?.isCancelled == true && rb.snapshotWork == nil, "leaving a tab cancels its pending snapshot work")
        expect(ra.snapshotWork == nil, "returning to a tab with a fresh snapshot skips redundant capture")

        // Advancing past freshness schedules a refresh on show.
        manager.show(b, focus: false)
        clock.advance(by: 35)
        manager.show(a, focus: false)
        expect(ra.snapshotWork != nil, "returning after snapshot expires schedules a fresh capture")
        ra.snapshotWork?.cancel()
        ra.snapshotWork = nil

        // clearHiddenSnapshots clears hidden tabs while keeping the visible tab's snapshot.
        rb.snapshot = ra.snapshot
        manager.clearHiddenSnapshots()
        expect(ra.snapshot != nil && rb.snapshot == nil, "clearHiddenSnapshots keeps visible snapshot and drops hidden ones")

        // Discarding a hidden tab clears its snapshot and pending snapshotWork.
        manager.show(b, focus: false)
        expect(manager.sleepRunaway(a), "hidden tab starts runaway discard")
        await finishSleep(ra.browser)
        expect(ra.discarded && ra.snapshot == nil && ra.snapshotWork == nil,
               "discarding a tab clears its snapshot and cancels pending snapshot work")
    }

    /// A 32 px icon whose alpha runs from clear to opaque, in an unpremultiplied alpha-last bitmap.
    private static func softIcon() -> NSImage {
        let side = 32
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bitmapFormat: [.alphaNonpremultiplied], bytesPerRow: side * 4, bitsPerPixel: 32)!
        let data = rep.bitmapData!
        for y in 0..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4
                data[i] = UInt8(40 + x * 6); data[i + 1] = UInt8(200 - y * 5); data[i + 2] = 90
                data[i + 3] = UInt8(min(255, (x + y) * 4))
            }
        }
        let image = NSImage(size: NSSize(width: side, height: side))
        image.addRepresentation(rep)
        return image
    }

    /// The image's pixels in an alpha-first bitmap: the same picture, encoded differently.
    private static func alphaFirst(_ image: NSImage) -> NSImage {
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cg.width, pixelsHigh: cg.height, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bitmapFormat: [.alphaFirst], bytesPerRow: cg.width * 4, bitsPerPixel: 32)!
        let context = CGContext(data: rep.bitmapData, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let out = NSImage(size: image.size)
        out.addRepresentation(rep)
        return out
    }

    // promise: #80
    /// The line cra.log gets about a page on screen (#80): how many frames the page was asked
    /// for, and which display's refresh rate its window follows.
    @MainActor
    private static func pageProbeCase() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let runtime = manager.ensureRuntime(for: store.createTab(url: "https://example.test/probe").id)!
        var line: String?
        PageProbe.run(runtime.browser) { line = $0 }
        expect(runtime.browser.lastParams.contains(#""awaitPromise":true"#) && runtime.browser.lastParams.contains("frameRate"),
               "the probe waits for the page to count its frames")
        let page = #"{"blank":false,"ready":"complete","visibility":"visible","painted":false,"frameRate":0}"#
        let reply = try! JSONSerialization.data(withJSONObject: ["result": ["type": "string", "value": page]])
        runtime.browser.reply(to: "Runtime.evaluate", with: String(decoding: reply, as: UTF8.self))
        await drainMainQueue()
        expect(line?.hasSuffix("visibility=visible viewport=? scrollHeight=? elements=? children=? painted=0 frameRate=0 video=?") == true,
               "a visible page that was never asked to draw reads frameRate=0")

        // Off every screen, as in a headless run: the window follows no display.
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView!.addSubview(runtime.browser.containerView)
        expect(PageProbe.viewState(runtime).hasSuffix(" display=none"), "the view state names the display the page's window is on")
        manager.closeAll()
    }

    // promise: #1747
    /// A download an address started isn't thrown from the pointer: nothing was clicked. One from a page's link is, and
    /// so is the next one from a page that stayed.
    @MainActor
    private static func downloadOpenedByAddressCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        var byAddress: [Bool] = []
        observer.onDownload = { _ in byAddress.append(manager.takeDownloadOpenedByAddress()) }
        func download(_ id: UUID) -> Bool {
            let browser = manager.runtime(for: id)!.browser
            byAddress = []
            browser.delegate?.browser(browser, didUpdateDownload: CraDownloadInfo())
            return byAddress == [true]
        }

        let typed = store.createTab(url: "https://example.test/file.zip").id
        _ = manager.ensureRuntime(for: typed)
        expect(download(typed), "a tab opened for an address that turns out to be a file")
        expect(!download(typed), "the next download from it is a click's again")
        manager.noteExplicitNavigation(typed)
        expect(download(typed), "an address typed into an open tab")
        manager.noteExplicitNavigation(typed)
        let page = manager.runtime(for: typed)!.browser
        page.hasCommittedLoad = true
        manager.browser(page, didChangeCommittedLoad: true)
        expect(!download(typed), "a click on the page an address brought up")

        let link = store.createTab(url: "https://example.test/linked.zip", referrer: typed).id
        _ = manager.ensureRuntime(for: link)
        expect(!download(link), "a tab a page's link opened for a file")
        expect(!manager.takeDownloadOpenedByAddress(), "no download is being reported")
        manager.closeAll()
    }

    /// Both runtime handoff paths notify the destination before its delegate takes reports.
    @MainActor
    private static func downloadSourceAdoptionCase() {
        for explicitAdoption in [false, true] {
            let store = SidebarStore()
            let tab = store.createTab(url: "https://example.test/downloading").id
            let source = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
            let destination = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
            source.windowID = UUID()
            destination.windowID = UUID()
            let sourceObserver = Observer(), destinationObserver = Observer()
            source.delegate = sourceObserver
            destination.delegate = destinationObserver
            let runtime = source.ensureRuntime(for: tab)!
            var arrivals: [(UUID, UUID)] = []
            destination.pageAdopted = { id, previousWindow in
                expect(runtime.browser.delegate === source, "the original download owner is known before the delegate is redirected")
                arrivals.append((id, previousWindow))
            }
            var reportedTabs: [UUID?] = []
            destinationObserver.onDownload = { _ in reportedTabs.append(destination.downloadSourceTab) }
            var staleReports = 0
            sourceObserver.onDownload = { _ in staleReports += 1 }
            if explicitAdoption {
                _ = source.release(tab)
                _ = destination.adopt(runtime.browser, for: tab, from: "a downloading window's")
            } else {
                destination.takeRuntimeFromOtherWindow = { source.release($0) }
                _ = destination.ensureRuntime(for: tab)
            }
            expect(arrivals.count == 1 && arrivals[0].0 == tab && arrivals[0].1 == source.windowID,
                   "runtime reparenting delivers the exact tab and old window once for source migration")
            runtime.browser.delegate?.browser(runtime.browser, didUpdateDownload: CraDownloadInfo())
            runtime.browser.delegate?.browser(runtime.browser, didUpdateDownload: CraDownloadInfo())
            expect(reportedTabs == [tab, tab] && staleReports == 0 && destination.downloadSourceTab == nil,
                   "progress and terminal reports follow the adopted page's manager with its stable tab identity")
            _ = destination.ensureRuntime(for: tab)
            expect(arrivals.count == 1, "reusing an already-owned runtime must not transfer or recapture its source")
            destination.closeAll()
            runtime.browser.finishClose()
            source.closeAll()
        }
    }

    // promise: #1423
    @MainActor
    private static func unloadWhileAskingCase(profileChanged: Bool) {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/draft").id
        let old = manager.ensureRuntime(for: id)!.browser
        var answers = 0
        _ = manager.askBeforeClosing(id) { _ in answers += 1 }
        let deliverOldEvent = old.devToolsEventHandler
        deliverOldEvent?("Page.javascriptDialogOpening", #"{"type":"beforeunload"}"#)
        if profileChanged {
            store.profilePaths[id] = "/different-profile"
            manager.pruneMissingTabs()
        } else {
            manager.unload(id)
        }
        expect(!manager.isAskingBeforeClosing(id), "unloading a page with a Leave dialog releases its pending question")
        let next = manager.ensureRuntime(for: id)!.browser
        _ = manager.askBeforeClosing(id) { _ in answers += 1 }
        deliverOldEvent?("Page.javascriptDialogClosed", #"{"result":false}"#)
        old.finishClose()
        expect(answers == 0 && manager.isAskingBeforeClosing(id), "a retired page cannot answer a reopened tab's question")
        next.finishClose()
        expect(answers == 1, "the reopened tab handles its own close once")
    }

    // promise: #1423
    @MainActor
    private static func moveWhileAskingCase(explicitHandoff: Bool) {
        let store = SidebarStore()
        let source = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let destination = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/draft").id
        let page = source.ensureRuntime(for: id)!.browser
        var outcome: PageCloseAsk.Outcome?
        _ = source.askBeforeClosing(id) { outcome = $0 }
        if explicitHandoff {
            destination.adopt(source.release(id)!)
        } else {
            destination.takeRuntimeFromOtherWindow = { source.release($0) }
            _ = destination.ensureRuntime(for: id)
        }
        expect(!source.isAskingBeforeClosing(id) && destination.isAskingBeforeClosing(id),
               "a pending close follows its live page to the new window")
        page.finishClose()
        expect(outcome == .closed && destination.runtime(for: id) == nil,
               "the new window handles the page's close and completes the original request")
    }

    // promise: #1423
    @MainActor
    private static func splitCopyWhileAskingCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let pinned = store.createTab(url: "https://example.test/draft").id
        manager.show(pinned, focus: false)
        var split = TestItem(id: UUID(), tab: nil, isSplit: true)
        var copy = store.createTab(url: "https://example.test/draft")
        copy.tab?.activeTabBeforeCreationID = pinned
        copy.parentID = split.id
        store.items[copy.id] = copy
        let empty = store.createTab(url: "").id
        store.items[empty]?.parentID = split.id
        split.children = [copy.id, empty]
        store.items[split.id] = split

        let original = manager.runtime(for: pinned)!.browser
        var answer: PageCloseAsk.Outcome?
        _ = manager.askBeforeClosing(pinned) { answer = $0 }
        manager.show([copy.id, empty], focused: empty, focus: false)
        expect(manager.runtime(for: pinned)?.browser === original && manager.runtime(for: copy.id)?.browser !== original,
               "a split copy leaves a page with a pending close in its original tab")
        original.finishClose()
        expect(answer == .closed && manager.runtime(for: copy.id) != nil, "closing the original preserves the split copy")
        manager.closeAll()
    }

    // promise: #2457
    @MainActor
    private static func separatePinnedTabKeepsLivePageCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let pinned = store.createTab(url: "https://example.test/away").id
        manager.show(pinned, focus: true)
        let originalRT = manager.runtime(for: pinned)!
        let originalBrowser = originalRT.browser
        originalRT.themeColor = "#112233"
        originalRT.backgroundColor = "#445566"

        let separated = store.createTab(url: "https://example.test/away").id
        let moved = manager.separatePage(from: pinned, to: separated)
        expect(moved, "separating a live pinned tab hands its page over")
        expect(manager.runtime(for: pinned) == nil, "the pinned tab gives up its live page so it loads home fresh")
        expect(manager.runtime(for: separated)?.browser === originalBrowser,
               "the separated Today tab keeps the exact same live browser instance without reloading")
        expect(manager.runtime(for: separated)?.themeColor == "#112233"
               && manager.runtime(for: separated)?.backgroundColor == "#445566",
               "the separated Today tab preserves the live page's theme and background colour")
        expect(originalBrowser.containerView.isHidden, "the separated Today tab stays hidden in the background")

        // Showing the pinned tab again creates a fresh browser, leaving the separated tab's live browser intact.
        manager.show(pinned, focus: true)
        expect(manager.runtime(for: pinned)?.browser !== originalBrowser
               && manager.runtime(for: separated)?.browser === originalBrowser,
               "the pinned tab loads a fresh browser while the separated Today tab keeps the original page")

        // Cross-window handoff moves the live page from the window holding it into the separating window.
        let other = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let crossSeparated = store.createTab(url: "https://example.test/away").id
        expect(other.separatePage(from: separated, to: crossSeparated, source: manager),
               "separating from another window transfers the live page across browser managers")
        expect(manager.runtime(for: separated) == nil && other.runtime(for: crossSeparated)?.browser === originalBrowser,
               "cross-window separation moves ownership of the live browser")

        // A page with a pending beforeunload close dialog stays with its pinned tab.
        let asking = store.createTab(url: "https://example.test/draft").id
        manager.show(asking, focus: false)
        let askingBrowser = manager.runtime(for: asking)!.browser
        var closeAnswer: PageCloseAsk.Outcome?
        _ = manager.askBeforeClosing(asking) { closeAnswer = $0 }
        let askingSeparated = store.createTab(url: "https://example.test/draft").id
        expect(!manager.separatePage(from: asking, to: askingSeparated),
               "a pinned tab with a pending close dialog does not hand its page over")
        expect(manager.runtime(for: asking)?.browser === askingBrowser && manager.runtime(for: askingSeparated) == nil,
               "pending close keeps the original page with its pinned tab")
        askingBrowser.finishClose()
        expect(closeAnswer == .closed, "the original pinned tab still completes its pending close")

        // A discarded/slept pinned tab has nothing live to hand over.
        let slept = store.createTab(url: "https://example.test/slept").id
        let sleptRT = manager.ensureRuntime(for: slept)!
        sleptRT.discarded = true
        let sleptSeparated = store.createTab(url: "https://example.test/slept").id
        expect(!manager.separatePage(from: slept, to: sleptSeparated),
               "a discarded pinned tab falls back to loading the separated tab fresh")

        other.closeAll()
        manager.closeAll()
    }

    // promise: #2457
    @MainActor
    private static func separatedTabKeepsMuteCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        for muted in [true, false] {
            let pinned = store.createTab(url: "https://example.test/away").id
            store.setMuted(pinned, muted)
            manager.show(pinned, focus: true)
            let separated = store.createTab(url: "https://example.test/away").id
            expect(manager.separatePage(from: pinned, to: separated), "the pinned tab's page moves, muted or not")
            expect(store.item(separated)?.tab?.muted == muted, "the separated tab is \(muted ? "muted" : "not muted"), as the page it took is")
        }
        manager.closeAll()
    }

    @MainActor
    private static func liveTabOpenerCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { manager.closeAll() }
        let url = "https://example.test/same"
        let source = store.createTab(url: url).id
        let other = store.createTab(url: url).id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        manager.show(other, focus: false)
        let popup = manager.browser(page, popupHostForURL: url, inBackground: false)!
        let child = manager.tabID(of: popup)!
        let observer = Observer()
        manager.delegate = observer
        manager.browser(page, requestsNewTabWithURL: url, inBackground: true)
        let link = observer.backgroundTabs.last!
        func opener(_ id: UUID) -> UUID? {
            manager.runtime(for: id)?.liveOpener(in: store, runtime: manager.runtime(for:))
        }
        expect(opener(child) == source, "the popup keeps its actual source even with identical URLs")
        expect(opener(link) == source, "the background link keeps its page's source")
        expect(opener(other) == nil, "an unrelated tab has no opener")
        store.profilePaths[source] = "/tmp/other-profile"
        expect(opener(child) == nil, "a profile change hides the relationship before the old page unloads")
        store.profilePaths[source] = nil
        let old = manager.runtime(for: source)!
        old.discarded = true
        expect(opener(link) == nil, "a discarded page cannot be a live source")
        old.discarded = false
        expect(opener(link) == nil, "reloading a discarded source cannot restore the relationship")
        manager.browser(page, requestsNewTabWithURL: url, inBackground: true)
        let fresh = observer.backgroundTabs.last!
        expect(opener(fresh) == source, "a reloaded source can open new links")
        let newLink = manager.runtime(for: fresh)!
        newLink.discarded = true
        newLink.discarded = false
        expect(opener(fresh) == nil, "reloading a discarded child cannot restore the relationship")
        manager.browser(page, requestsNewTabWithURL: url, inBackground: true)
        let surviving = observer.backgroundTabs.last!
        expect(opener(surviving) == source, "a new link still names its source before unload")
        manager.unload(child)
        manager.show(child, focus: false)
        expect(opener(child) == nil, "restoring a page does not recreate its opener")
        manager.unload(source)
        manager.show(source, focus: false)
        withExtendedLifetime(old) {
            expect(opener(surviving) == nil, "a restored source is a different page even if the original still exists")
        }
        let secret = store.createTab(url: url).id
        store.incognitoItems.insert(secret)
        manager.show(secret, focus: false)
        manager.browser(manager.runtime(for: secret)!.browser, requestsNewTabWithURL: url, inBackground: true)
        expect(opener(observer.backgroundTabs.last!) == nil, "a private page is never a source")
    }

    // promise: #543
    /// Every tab a page opens behind it reaches the window, which toasts it while the sidebar is hidden
    /// (BackgroundTabToast): a ⌘-click or middle click (Chromium's new page, popupHostForURL) and Open
    /// Link in New Tab (requestsNewTabWithURL), not only ⌘Return in the bar. A tab in front says nothing.
    @MainActor
    private static func backgroundTabToastCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let source = store.createTab(url: "https://example.test/source").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser

        _ = manager.browser(page, popupHostForURL: "https://example.test/clicked", inBackground: true)
        let clicked = store.items.values.first { $0.tab?.url == "https://example.test/clicked" }?.id
        expect(clicked != nil && observer.backgroundTabs == [clicked!], "a ⌘-clicked link's background tab reaches the window")

        manager.browser(page, requestsNewTabWithURL: "https://example.test/menu", inBackground: true)
        let menu = store.items.values.first { $0.tab?.url == "https://example.test/menu" }?.id
        expect(menu != nil && observer.backgroundTabs == [clicked!, menu!], "Open Link in New Tab's background tab reaches the window")

        _ = manager.browser(page, popupHostForURL: "https://example.test/front", inBackground: false)
        manager.browser(page, requestsNewTabWithURL: "https://example.test/front2", inBackground: false)
        expect(observer.backgroundTabs.count == 2, "a tab opened in front is no background tab")
        manager.browser(page, requestsNewTabWithURL: "cra://action/nextTab", inBackground: true)
        expect(observer.backgroundTabs.count == 2, "a cra:// link opens nothing, so nothing is said")
        manager.closeAll()
    }

    /// Settings ▸ AI ▸ Agents ▸ Show what agents do ▸ In the background: a tab the page of an agent's hidden tab opens in front
    /// (target=_blank, window.open) opens behind, and one already open isn't switched to. Any other page's tab still shows.
    @MainActor
    private static func agentKeepsTabsBehindCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        defer { store.settings.reuseExistingTabs = false; manager.closeAll() }
        store.settings.reuseExistingTabs = false
        let agents = store.createTab(url: "https://example.test/agents").id
        let reused = store.createTab(url: "https://example.test/agent-reuse").id
        let mine = store.createTab(url: "https://example.test/mine", select: true).id
        manager.show(mine, focus: false)
        let page = manager.ensureRuntime(for: agents)!.browser
        manager.agentKeepsTabsBehind = { tab, onScreen in tab == agents && !onScreen }
        let stays = { store.selectedTabID(window: nil) == mine && manager.visibleTabID == mine }
        var inFront: [UUID?] = []
        manager.pageOpensInFront = { inFront.append($0) }

        let host = manager.browser(page, popupHostForURL: "https://example.test/agent-popup", inBackground: false)
        expect(host != nil && stays() && observer.backgroundTabs.count == 1, "an agent's hidden page opens its pop-up behind the user's tab")
        manager.browser(page, requestsNewTabWithURL: "https://example.test/agent-link", inBackground: false)
        expect(stays() && observer.backgroundTabs.count == 2, "and its link's new tab")

        store.settings.reuseExistingTabs = true
        let count = store.items.count
        _ = manager.browser(page, popupHostForURL: "https://example.test/agent-reuse", inBackground: false)
        manager.browser(page, requestsNewTabWithURL: "https://example.test/agent-reuse", inBackground: false)
        expect(stays() && store.items.count == count && store.item(reused) != nil, "and doesn't switch to a tab already open there")
        store.settings.reuseExistingTabs = false

        store.selectTab(agents, window: nil)
        manager.show(agents, focus: false)
        _ = manager.browser(page, popupHostForURL: "https://example.test/agent-watched", inBackground: false)
        expect(store.selectedTabID(window: nil) != agents, "with the agent's tab on screen its pop-up shows, as any page's")
        // #2714: only a tab that opens in front asks for Cra to come forward.
        expect(inFront == [agents], "Cra is asked forward for the pop-up in front, never for one behind: \(inFront.count)")
        _ = manager.browser(page, popupHostForURL: "https://example.test/agent-command-click", inBackground: true)
        expect(inFront == [agents], "nor for a ⌘-click's")
    }

    /// uBlock Origin chosen in Settings ▸ Privacy: a Chromium page gets none of Cra's lists, neither hiding nor `$popup` rules,
    /// and loses what they hid when the choice changes.
    @MainActor
    private static func uBlockOriginChosenCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let lists = BlockLists.shared
        defer { lists.adBlocker = .cra; lists.styles = [:]; lists.stoppedPopups = []; manager.closeAll() }
        lists.styles["ubo.test"] = ".promo-slot { display: none !important; }"
        lists.stoppedPopups = ["https://popads.example/serve"]
        let page = manager.ensureRuntime(for: store.createTab(url: "https://ubo.test/a").id)!.browser
        page.navigate(to: "https://ubo.test/a")
        manager.browser(page, didChangeCommittedLoad: true)
        let sheets = { page.isolatedParams.filter { $0.contains("__craListFilters") } }
        expect(sheets().count == 1 && sheets()[0].contains(".promo-slot"), "Cra's lists hide on the page while Cra blocks")
        lists.adBlocker = .uBlockOrigin
        manager.refreshElementHiding()
        expect(sheets().count == 2 && !sheets()[1].contains(".promo-slot"), "uBlock Origin chosen takes Cra's hiding back")
        expect(manager.browser(page, popupHostForURL: "https://popads.example/serve", inBackground: false) != nil,
               "and leaves pop-ups to uBlock Origin")
    }

    /// A page that opens an ad in a new tab on any click: Chromium's pop-up blocker lets it through, since a click asked, and
    /// the lists' `$popup` rules stop it (PopupFilters). No tab opens and Chromium gets no host, so it drops the page; the
    /// rules are asked with the address of the page that opened it. A tab the rules allow opens as before.
    @MainActor
    private static func popupFilterCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let source = store.createTab(url: "https://streams.example/watch").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        let lists = BlockLists.shared
        lists.stoppedPopups = ["https://popads.example/serve"]
        defer { lists.stoppedPopups = [] }
        let before = store.items.count

        let host = manager.browser(page, popupHostForURL: "https://popads.example/serve", inBackground: false)
        expect(host == nil, "a pop-up a $popup rule stops gets no host, so Chromium drops it")
        expect(store.items.count == before, "and no tab opens for it")
        expect(lists.popupOpeners.last == page.currentURL, "the rules are asked with the opening page's address")

        expect(manager.browser(page, popupHostForURL: "https://streams.example/next", inBackground: false) != nil,
               "a pop-up no rule stops opens as before")
        expect(store.items.values.contains { $0.tab?.url == "https://streams.example/next" }, "in a tab of its own")
        manager.closeAll()
    }

    // promise: #2179
    @MainActor
    private static func reuseExistingTabsCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        defer { manager.closeAll() }
        let source = store.createTab(url: "https://example.test/source").id
        let existing = store.createTab(url: "https://example.test/reuse").id
        manager.show(existing, focus: false)
        let page = manager.runtime(for: existing)!.browser
        manager.show(source, focus: false)
        let opener = manager.runtime(for: source)!.browser
        store.settings.reuseExistingTabs = true
        let count = store.items.count

        manager.browser(opener, requestsNewTabWithURL: "https://example.test/reuse", inBackground: true)
        expect(store.items.count == count && store.selectedTabID(window: nil) == existing && manager.visibleTabID == existing,
               "a background new-tab link selects the existing tab without making a duplicate")
        expect(manager.runtime(for: existing)?.browser === page && observer.backgroundTabs.isEmpty,
               "reuse keeps the live page and does not announce a new background tab")
        expect(manager.runtime(for: existing)?.liveOpener(in: store, runtime: manager.runtime(for:)) == nil,
               "reuse does not change the existing tab's opener")

        manager.show(source, focus: false)
        let host = manager.browser(opener, popupHostForURL: "https://example.test/reuse", inBackground: false)
        expect(host == nil && store.items.count == count && manager.visibleTabID == existing
               && manager.runtime(for: existing)?.browser === page,
               "a target=_blank page is discarded instead of replacing the existing tab's page")

        manager.show(source, focus: false)
        expect(manager.browser(opener, popupHostForURL: "https://example.test/reuse", inBackground: true) == nil
               && store.items.count == count && manager.visibleTabID == existing,
               "a command-click also switches tabs and discards Chromium's duplicate page")

        manager.openLinkTab("https://example.test/reuse", from: existing, inBackground: true)
        expect(store.items.count == count && manager.runtime(for: existing)?.browser === page,
               "a link to its own page reuses the opener without replacing its runtime")

        manager.openLinkTab("https://example.test/reuse?other=1", from: source, inBackground: true)
        expect(store.items.count == count + 1, "a different query still opens a new tab")
        store.settings.reuseExistingTabs = false
        manager.openLinkTab("https://example.test/reuse", from: source, inBackground: true)
        expect(store.items.count == count + 2, "with the setting off duplicate links keep opening new tabs")

        // A popup accepted as a Peek keeps its own host instead of selecting the matching tab.
        store.settings.reuseExistingTabs = true
        manager.show(source, focus: false)
        observer.peekPopupHost = opener
        let peekHost = manager.browser(opener, popupHostForURL: "https://example.test/reuse", inBackground: false)
        expect(peekHost === opener && manager.visibleTabID == source && store.items.count == count + 2,
               "Peek takes priority over reusing another tab with the same address")
        observer.peekPopupHost = nil

        // Both page-opening paths search the routed Space before creating a tab.
        let destination = UUID()
        store.spaces.insert(destination)
        store.spaceProfiles[destination] = "/tmp/reuse-profile"
        store.settings.linkRoutes = [LinkRoute(match: .contains, text: "routed.test", destination: .space(destination))]
        let routed = store.createTab(url: "https://routed.test/page", in: destination).id
        manager.show(routed, focus: false)
        let routedPage = manager.runtime(for: routed)!.browser
        manager.show(source, focus: false)
        let routedCount = store.items.count
        manager.openLinkTab("https://routed.test/page", from: source, inBackground: true)
        expect(store.items.count == routedCount && manager.visibleTabID == routed
               && manager.runtime(for: routed)?.browser === routedPage,
               "a routed link reuses the destination Space's live tab across profiles")
        manager.show(source, focus: false)
        expect(manager.browser(opener, popupHostForURL: "https://routed.test/page", inBackground: true) == nil
               && store.items.count == routedCount && manager.visibleTabID == routed,
               "a routed Chromium popup reuses the destination without adopting a source-profile page")

        // A private page must still create its own tab instead of selecting a normal one.
        let privateSource = store.createTab(url: "https://example.test/private").id
        store.incognitoItems.insert(privateSource)
        manager.openLinkTab("https://example.test/reuse", from: privateSource, inBackground: true)
        expect(store.items.count == routedCount + 2, "an incognito source bypasses normal tab reuse")
    }

    // promise: #532
    /// Settings ▸ Links ▸ "Open background tabs below the current tab" decides where a link's background tab goes,
    /// read at each click, and on by default, as Arc places every link's tab (PR #953 asked for it; Victor kept it off on
    /// 18 and 30 Nov 2026). Off, a
    /// ⌘-click or middle click (Chromium's new page) goes where new tabs go, and Open Link in New Tab straight
    /// under its page. On, both go below the page after the tabs it opened before. A tab opened in front (a
    /// target=_blank click, window.open, ⇧⌘-click) goes below its page after the tabs it opened before either way, as
    /// Arc 1.175 puts every tab a page opens (#1106).
    @MainActor
    private static func backgroundTabsBelowCurrentCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let source = store.createTab(url: "https://example.test/source").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        let below = SidebarStore.LinkSlot(parent: UUID(), index: 3)
        store.linkSlot = below
        func opened(_ url: String) -> (parent: UUID?, index: Int?)? {
            store.items.values.first { $0.tab?.url == url }.flatMap { store.createdAt[$0.id] }
        }
        expect(store.settings.backgroundTabsBelowCurrent, "on by default, as Arc places every link's tab")
        store.settings.backgroundTabsBelowCurrent = false

        _ = manager.browser(page, popupHostForURL: "https://example.test/off-click", inBackground: true)
        expect(store.linkSlotRequests.isEmpty && opened("https://example.test/off-click").map { $0.parent == nil && $0.index == nil } == true,
               "off: a ⌘-clicked link's tab goes where new tabs go")
        manager.browser(page, requestsNewTabWithURL: "https://example.test/off-menu", inBackground: true)
        expect(store.linkSlotRequests.last.map { $0.source == source && !$0.afterEarlierLinks } == true,
               "off: Open Link in New Tab goes straight under its page, as before #532")

        store.settings.backgroundTabsBelowCurrent = true
        store.linkSlotRequests = []
        _ = manager.browser(page, popupHostForURL: "https://example.test/on-click", inBackground: true)
        expect(store.linkSlotRequests.count == 1 && store.linkSlotRequests[0].source == source && store.linkSlotRequests[0].afterEarlierLinks,
               "on: a ⌘-clicked link asks for the slot below its page, after the tabs it opened before")
        expect(opened("https://example.test/on-click").map { $0.parent == below.parent && $0.index == below.index } == true,
               "on: the ⌘-clicked link's tab is created in that slot")
        manager.browser(page, requestsNewTabWithURL: "https://example.test/on-menu", inBackground: true)
        expect(store.linkSlotRequests.last.map { $0.afterEarlierLinks } == true
               && opened("https://example.test/on-menu").map { $0.parent == below.parent && $0.index == below.index } == true,
               "on: Open Link in New Tab behind the page lines up after the earlier links too")

        store.linkSlotRequests = []
        _ = manager.browser(page, popupHostForURL: "https://example.test/front", inBackground: false)
        expect(store.linkSlotRequests.count == 1 && store.linkSlotRequests[0].source == source && store.linkSlotRequests[0].afterEarlierLinks
               && opened("https://example.test/front").map { $0.parent == below.parent && $0.index == below.index } == true,
               "on: a tab opened in front goes below its page, after the tabs it opened before (#1106)")
        store.linkSlotRequests = []

        store.settings.backgroundTabsBelowCurrent = false
        _ = manager.browser(page, popupHostForURL: "https://example.test/off-again", inBackground: true)
        expect(store.linkSlotRequests.isEmpty && opened("https://example.test/off-again").map { $0.parent == nil } == true,
               "turned off again, the next ⌘-click follows it")
        _ = manager.browser(page, popupHostForURL: "https://example.test/off-front", inBackground: false)
        expect(store.linkSlotRequests.count == 1 && store.linkSlotRequests[0].source == source && store.linkSlotRequests[0].afterEarlierLinks
               && opened("https://example.test/off-front").map { $0.parent == below.parent && $0.index == below.index } == true,
               "off: a tab opened in front goes below its page too, as in Arc (#1106)")
        manager.closeAll()
    }

    /// A link from a tab in a Tidy Tabs group stays in the group (Discord, EPIC Cy, 1 Dec 2026): with "Open background
    /// tabs below the current tab" off, a ⌘-click went to the top of Today, out of the group. A link opened in front
    /// (a target=_blank click, ⇧⌘-click) joins it too. With the setting on, the default, the slot below the source wins,
    /// and that is in the group already (LinkTabPlacementTests).
    @MainActor
    private static func tidyGroupLinkCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let source = store.createTab(url: "https://example.test/grouped").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        let group = SidebarStore.LinkSlot(parent: UUID(), index: 0)
        store.tabGroupSlot = group
        func opened(_ url: String) -> (parent: UUID?, index: Int?)? {
            store.items.values.first { $0.tab?.url == url }.flatMap { store.createdAt[$0.id] }
        }
        func inGroup(_ url: String) -> Bool { opened(url).map { $0.parent == group.parent && $0.index == group.index } == true }
        store.settings.backgroundTabsBelowCurrent = false

        _ = manager.browser(page, popupHostForURL: "https://example.test/cmd-click", inBackground: true)
        expect(store.tabGroupSlotRequests == [source] && inGroup("https://example.test/cmd-click"),
               "a ⌘-clicked link's tab goes into its source's Tidy group")
        _ = manager.browser(page, popupHostForURL: "https://example.test/blank-target", inBackground: false)
        expect(inGroup("https://example.test/blank-target"), "a link opened in front joins the group too")

        store.tabGroupSlot = nil
        _ = manager.browser(page, popupHostForURL: "https://example.test/loose", inBackground: true)
        expect(opened("https://example.test/loose").map { $0.parent == nil && $0.index == nil } == true,
               "a source in no group: where new tabs go, as before")

        store.tabGroupSlot = group
        store.settings.backgroundTabsBelowCurrent = true
        let below = SidebarStore.LinkSlot(parent: UUID(), index: 3)
        store.linkSlot = below
        _ = manager.browser(page, popupHostForURL: "https://example.test/below", inBackground: true)
        expect(opened("https://example.test/below").map { $0.parent == below.parent && $0.index == below.index } == true,
               "with the setting on, the slot below the source wins")
        store.settings.backgroundTabsBelowCurrent = false
        store.linkSlot = nil
        manager.closeAll()
    }

    /// Settings ▸ Links ▸ "Keep links in pinned folders": with it on, a ⌘-clicked link and one opened in front from a tab
    /// in a pinned folder go into the folder's slot, ahead of the slot below the source (Today, for a pinned tab); a source
    /// in no pinned folder falls through to that slot. With it off the folder isn't asked.
    @MainActor
    private static func pinnedFolderLinkCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let source = store.createTab(url: "https://example.test/pinned").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        let folder = SidebarStore.LinkSlot(parent: UUID(), index: 2), below = SidebarStore.LinkSlot(parent: UUID(), index: 0)
        store.pinnedFolderSlot = folder
        store.linkSlot = below
        func at(_ url: String, _ slot: SidebarStore.LinkSlot) -> Bool {
            store.items.values.first { $0.tab?.url == url }.flatMap { store.createdAt[$0.id] }
                .map { $0.parent == slot.parent && $0.index == slot.index } == true
        }

        _ = manager.browser(page, popupHostForURL: "https://example.test/off", inBackground: true)
        expect(store.pinnedFolderSlotRequests.isEmpty && at("https://example.test/off", below), "off: the folder isn't asked")

        store.settings.linksStayInPinnedFolders = true
        _ = manager.browser(page, popupHostForURL: "https://example.test/cmd-click", inBackground: true)
        expect(store.pinnedFolderSlotRequests == [source] && at("https://example.test/cmd-click", folder),
               "on: a ⌘-clicked link's tab goes into its source's pinned folder")
        _ = manager.browser(page, popupHostForURL: "https://example.test/front", inBackground: false)
        expect(at("https://example.test/front", folder), "a link opened in front goes there too")
        manager.openLinkTab("https://example.test/menu", from: source, inBackground: true)
        expect(at("https://example.test/menu", folder), "and Open Link in New Tab")

        store.pinnedFolderSlot = nil
        _ = manager.browser(page, popupHostForURL: "https://example.test/loose", inBackground: true)
        expect(at("https://example.test/loose", below), "a source in no pinned folder: the slot below it, as before")
        store.settings.linksStayInPinnedFolders = false
        store.linkSlot = nil
        manager.closeAll()
    }

    /// A target=_blank link's page is Chromium's, asked for with the referrer its click gives it; popupHostForURL puts it
    /// in the Peek (#1545: a pinned Reddit tab's comment picture, loaded afresh by the Peek, came back as the comment).
    // promise: #1545
    @MainActor
    private static func newTabLinkPageCase(_ manager: BrowserManager, _ page: CraBrowser, _ store: SidebarStore, _ observer: Observer) {
        let peeks = observer.peekLinks.count
        expect(!manager.browser(page, opensPeekForURL: "https://example.test/new-tab", shiftClick: false, newTab: true)
               && store.groupLinkClickRequests.isEmpty && observer.peekLinks.count == peeks,
               "a target=_blank link is left to Chromium, which makes its page, and no Peek loads it afresh")
    }

    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group" (after Dia): a Shift-click the store places at the end of the page's
    /// group (SidebarStore.groupLinkClickSlot, decided by CraCore's GroupLinkClick) opens the link as a tab in that slot,
    /// behind the page, and no Peek. One it doesn't place, and a click that isn't a Shift-click, go to the Peek as before.
    @MainActor
    private static func optionShiftClickInGroupCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let source = store.createTab(url: "https://example.test/grouped").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        func opened(_ url: String) -> [UUID] { store.items.values.filter { $0.tab?.url == url }.map(\.id) }

        expect(manager.browser(page, opensPeekForURL: "https://example.test/peek", shiftClick: true, newTab: false),
               "a Shift-click the store places in no group is the Peek's")
        expect(store.groupLinkClickRequests.count == 1 && store.groupLinkClickRequests[0].url == "https://example.test/peek"
               && store.groupLinkClickRequests[0].source == source && store.groupLinkClickRequests[0].clickAge == -1,
               "the store is asked about the page's tab, with the page's own last click: none here")
        expect(observer.peekLinks.map(\.url) == ["https://example.test/peek"] && observer.peekLinks.last?.tab == source
               && opened("https://example.test/peek").isEmpty, "and the Peek opens it, with no tab")

        let end = SidebarStore.LinkSlot(parent: UUID(), index: 4)
        store.groupLinkClick = end
        store.groupLinkClickRequests = []
        expect(manager.browser(page, opensPeekForURL: "https://example.test/plain", shiftClick: false, newTab: false)
               && store.groupLinkClickRequests.isEmpty && observer.peekLinks.last?.url == "https://example.test/plain",
               "a click that isn't a Shift-click never asks the store, and stays the Peek's")
        newTabLinkPageCase(manager, page, store, observer)

        let peeks = observer.peekLinks.count
        expect(manager.browser(page, opensPeekForURL: "https://example.test/in-group", shiftClick: true, newTab: false),
               "a Shift-click the store places at its group's end is taken")
        let tab = opened("https://example.test/in-group")
        expect(tab.count == 1 && store.createdAt[tab[0]].map { $0.parent == end.parent && $0.index == end.index } == true,
               "its tab is created once, at the end of the group")
        expect(store.unreadItems.contains(tab[0]) && observer.backgroundTabs == tab && manager.visibleTabID == source,
               "behind the page, which stays shown")
        expect(observer.peekLinks.count == peeks, "and no Peek opens")
        manager.closeAll()
    }

    // promise: #868
    /// A link a page opens in a new tab goes through Air Traffic Control like one from another app: once the
    /// new page's address matches a route to another space (after Google's /url?q= hop or a redirect), the
    /// tab moves there. The page that opened it stays; a tab that has finished loading and settled stays put.
    @MainActor
    private static func linkRouteCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let personal = UUID(), pro = UUID()
        store.spaces = [pro, personal]
        store.settings.linkRoutes = [
            LinkRoute(match: .equals, text: "www.scaler.test", destination: .space(personal)),
            LinkRoute(match: .contains, text: "scaler.test/problems", destination: .space(personal)),
        ]
        let source = store.createTab(url: "https://sheets.test/dsa", in: pro).id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser

        let host = manager.browser(page, popupHostForURL: "", inBackground: false)!
        let opened = manager.tabID(of: host)!
        host.navigate(to: "https://www.google.com/url?q=https://scaler.test")
        expect(store.spaceID(ofItem: opened) == pro, "the redirector's address matches no route")
        host.navigate(to: "https://www.scaler.test")
        expect(store.spaceID(ofItem: opened) == personal && store.spaceID(ofItem: source) == pro,
               "the routed site's tab moves to its space, the page that opened it stays")

        let settled = manager.browser(page, popupHostForURL: "https://example.test/a", inBackground: false)!
        let other = manager.tabID(of: settled)!
        settled.navigate(to: "https://example.test/a")
        settled.setLoading(false)
        clock.advance(by: LinkRedirectState.clientRedirectGrace + 1.0)
        settled.navigate(to: "https://www.scaler.test")
        expect(store.spaceID(ofItem: other) == pro, "a tab that has loaded a page and settled stays where it is")

        // A link straight to the routed site: its tab is made with that address, so no address change follows.
        let direct = manager.browser(page, popupHostForURL: "https://www.scaler.test/problems/1", inBackground: false)!
        expect(store.spaceID(ofItem: manager.tabID(of: direct)!) == personal,
               "a pop-up made with the routed site's address goes to its space at once")
        let before = Set(store.items.keys)
        manager.openLinkTab("https://www.scaler.test/problems/2", from: source, inBackground: true)
        let linked = Set(store.items.keys).subtracting(before).first!
        expect(store.spaceID(ofItem: linked) == personal && store.spaceID(ofItem: source) == pro,
               "so does a tab a link opens with the routed site's address")
        manager.closeAll()
    }

    /// Filter changes wake every profile's sleeping filter worker through the pages Cra holds,
    /// spares included (#2145): a spare made ahead is listed as held, and one a tab took isn't.
    @MainActor
    private static func heldSparesCase() {
        SparePages.shared.dropAll()
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let source = store.createTab(url: "https://example.test/source").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        manager.browser(page, requestsNewTabWithURL: "https://example.test/behind", inBackground: true)
        clock.advance(by: SparePage.refillDelay)
        let held = SparePages.shared.allSpares
        expect(held.count == 1 && held.first?.isClosed == false, "the spare made ahead is among the pages a filter change can wake")
        let spare = SparePages.shared.take(profilePath: nil)
        expect(spare.map { taken in !SparePages.shared.allSpares.contains { $0 === taken } } == true,
               "a spare a tab took is no longer listed as held")
        spare?.close()
        manager.closeAll()
        SparePages.shared.dropAll()
    }

    // promise: #552
    /// A link opened behind the page (Open Link in New Tab with links opening in the background) gets a page
    /// that starts hidden, so its video waits until its tab is shown, as in Arc 1.173.1 (Chromium's ⌘-click
    /// already makes such a page hidden). Every other page starts shown, as Chromium makes it: a tab shown
    /// in front, a link opened in front, a tab an agent opens without showing it, and a spare made ahead.
    /// A background tab that takes a spare has it hidden before it loads.
    @MainActor
    private static func backgroundPageStartsHiddenCase() {
        SparePages.shared.dropAll()
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let source = store.createTab(url: "https://example.test/source").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser
        expect(!page.startedHidden, "a tab shown in front starts shown")
        func tab(_ url: String) -> UUID? { store.items.values.first { $0.tab?.url == url }?.id }
        func opened(_ url: String) -> CraBrowser? { tab(url).flatMap { manager.runtime(for: $0)?.browser } }

        manager.browser(page, requestsNewTabWithURL: "https://example.test/behind", inBackground: true)
        let behind = opened("https://example.test/behind")
        expect(behind?.startedHidden == true && behind?.takenURL == nil, "Open Link in New Tab behind the page makes its page hidden")

        clock.advance(by: SparePage.refillDelay)
        manager.browser(page, requestsNewTabWithURL: "https://example.test/behind-spare", inBackground: true)
        let spared = opened("https://example.test/behind-spare")
        expect(spared?.takenURL == "https://example.test/behind-spare" && spared?.startedHidden == true,
               "a background link that takes a spare hides it before it loads")

        clock.advance(by: SparePage.refillDelay)
        manager.browser(page, requestsNewTabWithURL: "https://example.test/front", inBackground: false)
        let front = tab("https://example.test/front")
        expect(front != nil, "a link opened in front makes a tab")
        if let front { manager.show(front, focus: true) }
        let frontPage = front.flatMap { manager.runtime(for: $0)?.browser }
        expect(frontPage?.takenURL == "https://example.test/front" && frontPage?.startedHidden == false,
               "a link opened in front takes the spare shown")

        clock.advance(by: SparePage.refillDelay)
        let spare = SparePages.shared.take(profilePath: nil)
        expect(spare != nil && spare?.startedHidden == false, "a spare is made shown: the tab that takes it decides")
        spare?.close()

        let agent = store.createTab(url: "https://example.test/agent", select: false).id
        expect(manager.ensureRuntime(for: agent)?.browser.startedHidden == false,
               "a tab whose page is made without being shown (an agent's tab_open) starts shown")
        let restored = store.createTab(url: "https://example.test/restored").id
        manager.show(restored, focus: true)
        expect(manager.runtime(for: restored)?.browser.startedHidden == false, "a restored tab selected later starts shown")
        manager.closeAll()
        SparePages.shared.dropAll()
    }

    @MainActor
    private static func temporaryEngineCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let url = "https://example.test/temporary"
        let tab = store.createTab(url: url).id
        let other = store.createTab(url: url + "-other").id
        manager.show([tab, other], focused: tab, focus: false)
        let sibling = manager.runtime(for: other)!.browser
        let saved = PageEngines.choices
        manager.choosePageEngine(.webKit, for: tab, at: url)
        await drainMainQueue()
        let page = manager.runtime(for: tab)!.browser
        expect(page is WebKitBrowser && page.currentURL == url, "this page reopened in WebKit")
        expect(manager.visibleTabID == tab && manager.runtime(for: other)?.browser === sibling, "the split stayed in place")
        expect(PageEngines.engine(for: url, tab: other) == .chromium, "the same URL elsewhere keeps its own engine")
        manager.choosePageEngine(.webKit, for: tab, at: url)
        expect(manager.runtime(for: tab)?.browser === page, "selecting the current engine does not reload")
        manager.choosePageEngine(.chromium, for: tab, at: url)
        await drainMainQueue()
        expect(!(manager.runtime(for: tab)?.browser is WebKitBrowser), "the page can move back")
        let background = store.createTab(url: url + "/background").id
        manager.choosePageEngine(.webKit, for: background, at: url + "/background")
        expect(manager.runtime(for: background) == nil, "an unloaded tab stays unloaded")
        let awake = manager.ensureRuntime(for: background)!.browser
        expect(awake is WebKitBrowser, "the selected engine is used on wake")
        manager.choosePageEngine(.chromium, for: background, at: url)
        expect(manager.runtime(for: background)?.browser === awake, "a stale menu cannot replace another page")
        manager.choosePageEngine(.chromium, for: background, at: url + "/background")
        expect(manager.visibleTabID == tab && manager.runtime(for: other)?.browser === sibling, "a background switch leaves focus alone")
        let netflix = "https://www.netflix.com/browse"
        let movie = store.createTab(url: netflix).id
        manager.show([movie], focused: movie, focus: false)
        manager.choosePageEngine(.chromium, for: movie, at: netflix)
        await drainMainQueue()
        let chrome = manager.runtime(for: movie)!.browser
        expect(!(chrome is WebKitBrowser), "this page takes precedence over the site")
        expect(!manager.browser(chrome, handsOffNavigationToURL: netflix, method: "GET"), "the initial GET stays in Chromium")
        expect(PageEngines.choices == saved, "neither switch writes a site preference")
        manager.closeAll()
    }

    /// DRM services open in WebKit (ProtectedMediaSites); a popup keeps its opener's engine; a
    /// navigation the other engine has to show reopens the tab's page there, in its place on screen.
    @MainActor
    private static func pageEngineCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let player = store.createTab(url: "https://open.spotify.com/").id
        let site = store.createTab(url: "https://example.test/a").id
        let other = store.createTab(url: "https://example.test/b").id
        manager.show([site, other], focused: other, focus: false)
        expect(manager.ensureRuntime(for: player)?.browser is WebKitBrowser, "a DRM service's tab opens in WebKit")
        let chromium = manager.runtime(for: site)!.browser
        expect(!(chromium is WebKitBrowser), "any other site opens in Chromium")

        // window.open keeps its opener's engine: WebKit can only fill a web view it made.
        let fromWebKit = manager.browser(manager.runtime(for: player)!.browser, popupHostForURL: "https://example.test/signin", inBackground: true)
        expect(fromWebKit is WebKitBrowser, "a WebKit page's popup host is a WebKit page, whatever its address")
        let fromChromium = manager.browser(chromium, popupHostForURL: "https://open.spotify.com/", inBackground: true)
        expect(fromChromium.map { !($0 is WebKitBrowser) } == true, "a Chromium page's popup host is Chromium's, whatever its address")

        // A POST, or a site Chromium shows: the navigation goes on in Chromium.
        expect(!manager.browser(chromium, handsOffNavigationToURL: "https://www.netflix.com/login", method: "POST"),
               "a POST to a service stays: its body can't move")
        expect(!manager.browser(chromium, handsOffNavigationToURL: "https://example.test/c", method: "GET"), "a Chromium site stays in Chromium")
        await drainMainQueue()
        expect(manager.runtime(for: site)?.browser === chromium, "nothing moved")

        // A link in the left pane to Netflix: the pane's page reopens in WebKit, same split, same focus.
        expect(manager.browser(chromium, handsOffNavigationToURL: "https://www.netflix.com/browse", method: "GET"),
               "Chromium's navigation to a service stops before its request goes out")
        expect(manager.runtime(for: site)?.browser === chromium, "the page moves a turn later, not inside Chromium's callback")
        await drainMainQueue()
        let moved = manager.runtime(for: site)?.browser
        expect(moved is WebKitBrowser && moved?.currentURL == "https://www.netflix.com/browse", "the pane's page opens in WebKit at the address")
        expect(chromium.closeRequested && store.item(site)?.tab?.url == "https://www.netflix.com/browse", "the Chromium page closes; the tab has the new address")
        expect(manager.visibleTabIDs == [site, other] && manager.visibleTabID == other, "the split keeps its panes, order and focus")
        chromium.finishClose()

        // Cra's own navigation in a WebKit page (the URL bar) to another site goes back to Chromium.
        expect(manager.browser(moved!, handsOffNavigationToURL: "https://example.test/typed", method: "GET"),
               "a typed address WebKit doesn't show moves to Chromium")
        expect(!manager.browser(moved!, handsOffNavigationToURL: "https://www.netflix.com/title/1", method: "GET"),
               "a typed address of a service stays in WebKit")
        await drainMainQueue()
        expect(!(manager.runtime(for: site)?.browser is WebKitBrowser) && manager.visibleTabIDs == [site, other], "back in Chromium, in its pane")

        // A tab out of sight gets its page in the other engine at once, so its title and favicon fill in.
        let hidden = manager.ensureRuntime(for: store.createTab(url: "https://t.example.test/x").id)!
        expect(manager.browser(hidden.browser, handsOffNavigationToURL: "https://www.disneyplus.com/", method: "GET"), "a background redirect moves too")
        await drainMainQueue()
        expect(manager.runtime(for: hidden.tabID)?.browser is WebKitBrowser && !manager.visibleTabIDs.contains(hidden.tabID),
               "a hidden tab is reopened in WebKit and stays hidden")

        // WebKit's own fullscreen window covers Cra's: the video is on screen, so no Picture in Picture.
        store.settings.autoPictureInPicture = true
        let player2 = store.createTab(url: "https://www.netflix.com/watch/1").id
        manager.show(player2, focus: false)
        let fullscreen = manager.runtime(for: player2)!.browser as! WebKitBrowser
        fullscreen.isAudible = true
        fullscreen.isContentFullscreen = true
        manager.windowVisibilityChanged(covered: true)
        expect(!fullscreen.replies.contains { $0.method == "Runtime.evaluate" }, "a WebKit page in its own fullscreen isn't sent to Picture in Picture")
        manager.windowVisibilityChanged(covered: false)
        fullscreen.isContentFullscreen = false
        manager.windowVisibilityChanged(covered: true)
        expect(fullscreen.replies.contains { $0.method == "Runtime.evaluate" }, "out of fullscreen, a covered window's playing WebKit page is asked as before")
        manager.windowVisibilityChanged(covered: false)
        store.settings.autoPictureInPicture = false

        // The Site Control Center's Safari's Engine switch: a site off the list moves to WebKit, in its
        // place on screen, and back; the choice holds for the next page of that site.
        let chosen = store.createTab(url: "https://stream.example.test/film").id
        manager.show([chosen, other], focused: chosen, focus: false)
        let before = manager.runtime(for: chosen)!.browser
        manager.reopenInItsEngine(chosen)
        expect(manager.runtime(for: chosen)?.browser === before, "without a choice the page stays where it is")
        PageEngines.choose(.webKit, for: "https://stream.example.test/film")
        manager.reopenInItsEngine(chosen)
        await drainMainQueue()
        expect(manager.runtime(for: chosen)?.browser is WebKitBrowser && manager.visibleTabIDs == [chosen, other] && manager.visibleTabID == chosen,
               "chosen for Safari's engine, the page opens in WebKit in its pane")
        expect(PageEngines.sites.engine(for: "https://stream.example.test/other") == .webKit, "the choice holds for the site")
        PageEngines.choose(.chromium, for: "https://stream.example.test/film")
        manager.reopenInItsEngine(chosen)
        await drainMainQueue()
        expect(!(manager.runtime(for: chosen)?.browser is WebKitBrowser), "chosen back, the page opens in Chromium")
        expect(PageEngines.choices.added.isEmpty && PageEngines.choices.removed.isEmpty, "chosen back, nothing is left on the lists")

        // A late request from a page that already moved changes nothing.
        expect(!manager.browser(chromium, handsOffNavigationToURL: "https://www.netflix.com/", method: "GET"), "a retired page can't move its tab again")
        manager.closeAll()
    }

    /// Widevine that fails on an ordinary site (WidevineSignal's failure watch): the site is chosen
    /// for Safari's engine, the cookies its page sends go to the profile's WebKit store, and the
    /// page opens in WebKit in its pane. A site taken back to Chromium (kept) isn't watched.
    @MainActor
    private static func widevineFailureCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let url = "https://drm.example.test/watch/1"
        let tab = store.createTab(url: url).id
        let other = store.createTab(url: "https://example.test/b").id
        manager.show([tab, other], focused: other, focus: false)
        func pending(_ browser: CraBrowser, _ method: String) -> Int { browser.replies.filter { $0.method == method }.count }
        let page = manager.runtime(for: tab)!.browser
        page.navigate(to: url)
        expect(!(page is WebKitBrowser) && pending(page, "cra:Runtime.evaluate") == 1 && page.lastIsolatedParams.contains("drmFailNext"),
               "an ordinary site's page opens in Chromium, watched for Widevine that fails")

        // Nothing failed (the page went away, the watch answered empty): nothing moves.
        page.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"string","value":""}}"#)
        await drainMainQueue()
        expect(manager.runtime(for: tab)?.browser === page && PageEngines.sites.engine(for: url) != .webKit, "an empty answer moves nothing")

        // It failed: the site plays in WebKit from now on, signed in, in its pane.
        page.navigate(to: url)
        page.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"string","value":"\#(url)"}}"#)
        await drainMainQueue()
        expect(PageEngines.sites.engine(for: "https://drm.example.test/other") == .webKit, "the site is chosen for Safari's engine")
        expect(pending(page, "Network.getAllCookies") == 1, "the page is asked for the cookies it sends")
        page.reply(to: "Network.getAllCookies", with: #"{"cookies":[{"name":"session","value":"s","domain":".example.test","path":"/","expires":-1,"session":true},{"name":"other","value":"o","domain":".bank.example","path":"/","expires":-1,"session":true}]}"#)
        await drainMainQueue()
        let moved = manager.runtime(for: tab)?.browser
        expect(moved is WebKitBrowser && moved?.currentURL == url, "the page opens in WebKit at its address")
        expect(WebKitStores.added.last?.cookies.map(\.domain) == [".example.test"], "only the cookies the page sends go along")
        expect(manager.visibleTabIDs == [tab, other] && manager.visibleTabID == other, "the split keeps its panes, order and focus")

        // Taken back to Chromium, the site stays there and isn't watched again.
        PageEngines.choose(.chromium, for: url)
        manager.reopenInItsEngine(tab)
        await drainMainQueue()
        let back = manager.runtime(for: tab)!.browser
        back.navigate(to: url)
        expect(!(back is WebKitBrowser) && !back.lastIsolatedParams.contains("drmFailNext"), "a site taken back to Chromium isn't watched")
        manager.closeAll()
    }

    /// A mixed site's page (YouTube) that asks for Widevine (ProtectedVideoPages): the window is told to
    /// ask; Once moves that page to WebKit with its place in the video and the site's cookies, in its
    /// pane; the tab's next video goes back to Chromium; with Always the page moves unasked; the Site
    /// Control Center's row takes it back.
    @MainActor
    private static func protectedVideoCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let film = "https://www.youtube.com/watch?v=film1"
        let tab = store.createTab(url: film).id
        let other = store.createTab(url: "https://example.test/b").id
        manager.show([tab, other], focused: other, focus: false)
        func answer(_ value: String) -> String { #"{"result":{"type":"string","value":"\#(value)"}}"# }
        func pending(_ browser: CraBrowser, _ method: String) -> Int { browser.replies.filter { $0.method == method }.count }
        let sites = PageEngines.sites

        // Only a mixed site's Chromium page is asked to tell when it wants Widevine; an ordinary
        // site's is only watched for Widevine that fails (widevineFailureCase).
        let plain = manager.runtime(for: other)!.browser
        plain.navigate(to: "https://example.test/c")
        expect(pending(plain, "cra:Runtime.evaluate") == 1 && !plain.lastIsolatedParams.contains("drmNext") && plain.lastIsolatedParams.contains("drmFailNext"),
               "an ordinary site's page isn't asked about Widevine, only watched for Widevine that fails")
        let chromium = manager.runtime(for: tab)!.browser
        expect(!(chromium is WebKitBrowser), "a mixed site's page opens in Chromium")
        chromium.navigate(to: film)
        expect(pending(chromium, "cra:Runtime.evaluate") == 1 && chromium.lastIsolatedParams.contains("drmNext"),
               "a mixed site's page is asked to tell when it wants Widevine, and left waiting")

        // It asks: the window is told, and the page is asked for its next request.
        observer.protectedVideoPrompts = []
        chromium.reply(to: "cra:Runtime.evaluate", with: answer(film))
        await drainMainQueue()
        expect(observer.protectedVideoPrompts == [tab], "the window is told a prompt is due")
        expect(PageEngines.videoPages.prompt(tab: tab, url: film, incognito: false, sites: sites)?.choices == [.once, .always], "Once and Always")
        expect(pending(chromium, "cra:Runtime.evaluate") == 1, "the page is asked for the request after this one")
        expect(manager.runtime(for: tab)?.browser === chromium, "nothing moves before the answer")

        // Once: its place in the video and the site's cookies go along, and the pane keeps its place.
        chromium.reply(to: "cra:Runtime.evaluate", with: answer(""))  // the waiting ask, taken over
        manager.switchToSafariEngine(tab, how: .once)
        manager.switchToSafariEngine(tab, how: .once)
        expect(pending(chromium, "cra:Runtime.evaluate") == 1 && pending(chromium, "Network.getAllCookies") == 1, "asked once for its time and its cookies")
        chromium.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"number","value":754.6}}"#)
        chromium.reply(to: "Network.getAllCookies", with: #"{"cookies":[{"name":"SID","value":"s","domain":".youtube.com","path":"/","expires":-1,"session":true},{"name":"SID","value":"g","domain":".google.com","path":"/","expires":-1,"session":true},{"name":"bank","value":"b","domain":".bank.example","path":"/","expires":-1,"session":true}]}"#)
        await drainMainQueue()
        let moved = manager.runtime(for: tab)?.browser
        expect(moved is WebKitBrowser && moved?.currentURL == film + "&t=754s", "Once opens the page in WebKit at its address and time")
        expect(WebKitStores.added.last?.cookies.map(\.domain) == [".youtube.com"] && WebKitStores.added.last?.incognito == false,
               "the site's own cookies are copied to the profile's WebKit store, not Google's or any other site's")
        expect(chromium.closeRequested && manager.visibleTabIDs == [tab, other] && manager.visibleTabID == other, "the split keeps its panes, order and focus")
        expect(PageEngines.choices.protectedVideos.isEmpty, "Once keeps nothing for the site")
        chromium.finishClose()

        // The same video and the sign-in stay; an address typed for the same video stays too.
        moved!.navigate(to: film + "&t=800s")
        moved!.navigate(to: "https://accounts.google.com/ServiceLogin?service=youtube")
        await drainMainQueue()
        expect(manager.runtime(for: tab)?.browser === moved, "the switched page stays in WebKit for its video and the sign-in")
        expect(!manager.browser(moved!, handsOffNavigationToURL: film, method: "GET"), "its own address typed again stays in WebKit")

        // The next video (YouTube changes the address without a navigation): back to Chromium, in its pane.
        moved!.navigate(to: "https://www.youtube.com/watch?v=cat")
        expect(manager.runtime(for: tab)?.browser === moved, "the page moves a turn later, not inside WebKit's callback")
        await drainMainQueue()
        let back = manager.runtime(for: tab)!.browser
        expect(!(back is WebKitBrowser) && back.currentURL == "https://www.youtube.com/watch?v=cat", "another video is Chromium's again")
        expect(PageEngines.videoPages.switched[tab] == nil && manager.visibleTabIDs == [tab, other], "the switch was that page's only")

        // Always, kept for the site: the next page that asks moves without a prompt.
        let youTube = sites.mixedSite(for: film)!
        PageEngines.switchProtectedVideos(true, on: youTube)
        back.navigate(to: film)
        observer.protectedVideoPrompts = []
        back.reply(to: "cra:Runtime.evaluate", with: answer(film))
        await drainMainQueue()
        expect(PageEngines.videoPages.prompt(tab: tab, url: film, incognito: false, sites: sites) == nil, "with Always there is no prompt")
        back.reply(to: "cra:Runtime.evaluate", with: answer(""))
        back.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"number","value":-1}}"#)
        back.fail("Network.getAllCookies", with: "no cookies today")
        await drainMainQueue()
        let always = manager.runtime(for: tab)?.browser
        expect(always is WebKitBrowser && always?.currentURL == film, "with Always the page moves by itself, even when its cookies can't be copied")
        expect(PageEngines.videoPages.switched[tab]?.how == .always, "it is a page switched for the site's Always")

        // The row turned off on the switched page: back to Chromium, and that page isn't asked about again.
        PageEngines.switchProtectedVideos(false, on: youTube)
        manager.returnToChromium(tab)
        always!.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"number","value":90}}"#)
        await drainMainQueue()
        let returned = manager.runtime(for: tab)!.browser
        expect(!(returned is WebKitBrowser) && returned.currentURL == film + "&t=90s", "turned off, the page is Chromium's again, at its time")
        returned.navigate(to: film + "&t=90s")
        returned.reply(to: "cra:Runtime.evaluate", with: answer(film))
        await drainMainQueue()
        expect(PageEngines.videoPages.prompt(tab: tab, url: film, incognito: false, sites: sites) == nil && manager.runtime(for: tab)?.browser === returned,
               "a page taken back isn't asked about again")
        expect(PageEngines.choices.protectedVideos.isEmpty, "nothing is left of the choice")
        manager.closeAll()
    }

    // promise: #1424
    @MainActor
    private static func closedVideoStateCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let film = "https://www.youtube.com/watch?v=film"
        let archived = store.createTab(url: film).id
        let kept = store.createTab(url: film).id
        for id in [archived, kept] {
            manager.show(id, focus: false)
            _ = PageEngines.videoPages.switching(tab: id, url: film, how: .once, sites: PageEngines.sites)
            manager.unload(id)
        }
        store.items[archived] = nil
        manager.pruneMissingTabs()
        expect(PageEngines.videoPages.switched[archived] == nil && PageEngines.videoPages.switched[kept] != nil,
               "archiving after unload forgets the video's engine choice while a surviving tab keeps its choice")
        PageEngines.videoPages.forget(tab: kept)
    }

    // promise: #2 #4
    /// A tab open in another window moves its page over without reloading it (#2), and back to the
    /// first window when that one is used again (#4): the same runtime, its views reattached.
    @MainActor
    private static func embeddedPageHandoffCase() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let host = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                            styleMask: .borderless, backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        defer { EmbeddedPages.viewsByHost[ObjectIdentifier(host)] = nil; host.close() }
        let sourcePane = NSView(), destinationPane = NSView()
        let compositor = NSView(), input = NSView()
        sourcePane.addSubview(compositor)
        host.contentView!.addSubview(input)
        EmbeddedPages.viewsByHost[ObjectIdentifier(host)] = [compositor, input]
        let store = SidebarStore()
        let id = store.createTab(url: "https://example.test/handoff").id
        let source = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let runtime = source.ensureRuntime(for: id)!
        runtime.browser.hostWindow = host
        let released = source.release(id)!
        expect(compositor.superview == nil, "release detaches moved-out compositor/input views before CEF closes")
        expect(input.superview === host.contentView, "release preserves views already in their native host")
        expect(EmbeddedPages.isHost(host) && EmbeddedPages.pageViews(of: host)?.first === compositor,
               "release preserves embedded host and cached view identity")
        let destination = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        observer.onPageWindowsChanged = {
            // Model the existing shell callback: reattach cached views to the new pane.
            guard destination.runtime(for: id) === runtime else { return }
            for view in EmbeddedPages.pageViews(of: host) ?? [] { destinationPane.addSubview(view) }
        }
        destination.delegate = observer
        destination.takeRuntimeFromOtherWindow = { _ in released }
        expect(destination.ensureRuntime(for: id) === runtime && compositor.superview === destinationPane
               && input.superview === destinationPane, "a handoff reuses the same runtime and reattaches its cached views")
        destination.unload(id)
        expect(compositor.superview == nil && input.superview == nil, "unload immediately removes both moved-out drawing and hit-test views")
        runtime.browser.finishClose()
    }

    @MainActor
    private static func snapshotCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/thumbnail").id
        manager.show(id, focus: false)
        let old = manager.runtime(for: id)!
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        let pixels = bitmap.representation(using: .png, properties: [:])!.base64EncodedString()
        await withCheckedContinuation { continuation in
            manager.captureSnapshot(id) { continuation.resume() }
            old.browser.reply(to: "Page.captureScreenshot", with: "{\"data\":\"\(pixels)\"}")
        }
        expect(old.snapshot != nil, "a live page still receives its rendered thumbnail")
        await withCheckedContinuation { continuation in
            manager.captureSnapshot(id) { continuation.resume() }
            manager.unload(id)
            manager.show(id, focus: false)
            old.browser.reply(to: "Page.captureScreenshot", with: "{\"data\":\"\(pixels)\"}")
        }
        expect(manager.runtime(for: id)?.snapshot == nil, "a late thumbnail cannot overwrite the replacement page's snapshot")
        manager.closeAll()
    }

    // promise: #1955
    /// Chrome hands a page's ⌘. back as a plain Esc it makes itself, before the page and after it: the app gets the ⌘.
    /// the window saw go down, so a shortcut on ⌘. runs and full screen doesn't take it for Exit. A real Esc stays Esc.
    @MainActor
    private static func commandPeriodFromPageCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let browser = manager.ensureRuntime(for: store.createTab(url: "https://example.test/keys").id)!.browser
        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags, at time: TimeInterval) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: time, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        let now = ProcessInfo.processInfo.systemUptime
        let chromeEscape = key("\u{1b}", 53, [], at: 0)
        BrowserManager.lastKeyDown = key(".", 47, .command, at: now)
        _ = manager.browser(browser, handleKeyEvent: chromeEscape)
        _ = manager.browser(browser, handleUnhandledKeyEvent: chromeEscape)
        expect(observer.handledKeys.map(\.keyCode) == [47, 47] && observer.handledKeys.allSatisfy { $0.modifierFlags.contains(.command) },
               "⌘. over a page reaches the app as ⌘., before the page and after it")
        observer.handledKeys = []
        let realEscape = key("\u{1b}", 53, [], at: now)
        BrowserManager.lastKeyDown = realEscape
        _ = manager.browser(browser, handleKeyEvent: realEscape)
        expect(observer.handledKeys.map(\.keyCode) == [53], "a real Esc stays Esc")
        observer.handledKeys = []
        BrowserManager.lastKeyDown = key(".", 47, .command, at: now - 30)
        _ = manager.browser(browser, handleUnhandledKeyEvent: chromeEscape)
        expect(observer.handledKeys.map(\.keyCode) == [53], "an Esc long after a ⌘. is its own")
        BrowserManager.lastKeyDown = nil
        manager.closeAll()
    }

    // promise: #1155
    @MainActor
    private static func mainDocumentLoadingCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let url = "https://example.test/document"
        let browser = manager.ensureRuntime(for: store.createTab(url: url).id)!.browser
        browser.hasCommittedLoad = true
        browser.setLoading(true)
        expect(browser.showsPageLoading, "a committed document still loading shows the bar")
        manager.browser(browser, didFinishLoadingURL: url, title: "Ready", statusCode: 200)
        expect(browser.isLoading && !browser.showsPageLoading, "main document completion clears the bar while a child loads")

        browser.hasCommittedLoad = false
        manager.browser(browser, didChangeCommittedLoad: false)
        manager.browser(browser, didFinishLoadingURL: url, title: "Previous", statusCode: 200)
        expect(browser.showsPageLoading, "a late finish cannot hide a replacement navigation to the same URL")
        browser.hasCommittedLoad = true
        expect(browser.showsPageLoading, "the replacement keeps the bar through commit")
        browser.setLoading(false)
        browser.setLoading(true)
        expect(!browser.showsPageLoading, "a restored document stays finished when a child starts loading")
        manager.closeAll()
    }

    /// A link preview belongs to the visible page under the pointer: it goes when that page navigates, starts another
    /// document, leaves the screen or is handed to another window, and when the window stops being key. A hidden page's
    /// late hover can't bring it back, and a split pane that leaves its link doesn't clear the other pane's preview.
    @MainActor
    private static func linkPreviewClearsCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let left = store.createTab(url: "https://example.test/left").id
        let right = store.createTab(url: "https://example.test/right").id
        let hidden = store.createTab(url: "https://example.test/hidden", select: false).id
        manager.show([left, right], focused: left, focus: false)
        let leftPage = manager.runtime(for: left)!.browser, rightPage = manager.runtime(for: right)!.browser
        let hiddenPage = manager.ensureRuntime(for: hidden)!.browser
        func last() -> (message: String, tab: UUID?)? { observer.statuses.last }
        func hover(_ page: CraBrowser, _ link: String) { manager.browser(page, didChangeStatusMessage: link) }

        observer.statuses.removeAll()
        hover(hiddenPage, "https://example.test/late")
        expect(observer.statuses.isEmpty, "a hidden page's late hover shows no link preview")

        hover(leftPage, "https://example.test/a")
        expect(last()?.message == "https://example.test/a" && last()?.tab == left, "a visible page's hover shows its link")
        hover(rightPage, "https://example.test/b")
        expect(last()?.tab == right, "the other pane's hover takes the preview")
        let count = observer.statuses.count
        hover(leftPage, "")
        expect(observer.statuses.count == count, "the first pane leaving its link doesn't clear the other pane's preview")
        hover(rightPage, "")
        expect(last()?.message == "" && last()?.tab == right, "the pane under the pointer leaving its link clears it")
        hover(rightPage, "")
        expect(observer.statuses.count == count + 1, "an empty status with no preview showing changes nothing")

        hover(leftPage, "https://example.test/a")
        manager.browser(leftPage, didChangeURL: "https://example.test/next")
        expect(last()?.message == "" && last()?.tab == left, "the page navigating clears its preview")

        hover(leftPage, "https://example.test/a")
        manager.browser(leftPage, didChangeCommittedLoad: false)
        expect(last()?.message == "", "another document starting clears the preview")

        hover(rightPage, "https://example.test/b")
        manager.browser(leftPage, didChangeURL: "https://example.test/other")
        expect(last()?.message == "https://example.test/b", "another page navigating leaves this preview")

        manager.show(right, focus: false)
        expect(last()?.message == "" && last()?.tab == right, "the visible pages changing clears the preview")

        hover(rightPage, "https://example.test/b")
        manager.clearLinkStatus()
        expect(last()?.message == "", "the window resigning key clears the preview")

        hover(rightPage, "https://example.test/b")
        let handed = manager.release(right)
        expect(last()?.message == "" && last()?.tab == right, "handing the page to another window clears its preview")
        handed?.browser.close()
        manager.closeAll()
    }

    // promise: #136
    /// A tab shown while its page loads is neither captured nor probed until the load is over
    /// (#136): both ask the renderer for work in the busiest second of the page.
    @MainActor
    private static func loadingTabCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/loading").id
        let rt = manager.ensureRuntime(for: id)!
        rt.browser.isLoading = true
        manager.show(id, focus: false)
        let probe = rt.probeWork
        expect(rt.snapshotWork == nil && probe != nil, "a page shown while loading gets no thumbnail yet, and a pending probe")
        rt.browser.setLoading(false)
        expect(rt.snapshotWork != nil, "its thumbnail is taken once it has loaded")
        expect(probe?.isCancelled == true && rt.probeWork != nil && rt.probeWork !== probe, "its probe moves to after the load")
        manager.unload(id)
        expect(rt.probeWork == nil && rt.snapshotWork == nil, "unloading drops the pending probe")
        manager.closeAll()
    }

    /// A boosted site's page opened from a link through a redirect (google.com/url?q=…) or as a popup gets its
    /// boost (#869): Chromium reports the commit before the page's new address, so the page was styled for the
    /// redirect's site (or no site at all) and the boosted site's address that came right after was ignored.
    // promise: #869
    @MainActor
    private static func boostAfterLateAddressCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        // By the page's host, as BoostStore matches a boost's site.
        BrowserManager.boostFor = { url, engineTints in
            switch URL(string: url)?.host {
            case "example.test": (css: "h1 { color: red }", js: "window.boosted = 1", tint: engineTints ? "0.7,0.125,0.27,0.5,0.108,0.838" : nil)
            case "www.google.com": (css: "p { color: blue }", js: "", tint: nil)
            default: nil
            }
        }
        // The boost stylesheet a page was last given.
        func boostSheet(_ page: CraBrowser) -> String? { page.isolatedParams.last { $0.contains("__craBoost") } }
        defer { BrowserManager.boostFor = nil; manager.closeAll() }

        // A link through Google's redirect: the commit comes while the page still shows the redirect's address.
        let redirected = manager.ensureRuntime(for: store.createTab(url: "https://www.google.com/url?q=https://example.test/linked").id)!.browser
        manager.browser(redirected, didChangeCommittedLoad: true)
        redirected.navigate(to: "https://example.test/linked")
        expect(boostSheet(redirected)?.contains("h1 { color: red }") == true && redirected.scripts.map(boostBody) == ["window.boosted = 1"],
               "a page reached through a redirect gets its own site's boost once its address arrives")
        expect(redirected.boostTint == "0.7,0.125,0.27,0.5,0.108,0.838", "and the engine the boosted site's colours")

        // Within the page, an address of its own (pushState) styles nothing again: the boost's script runs once.
        let sheets = redirected.isolatedParams.filter { $0.contains("adoptedStyleSheets") }.count
        redirected.navigate(to: "https://example.test/linked#more")
        expect(redirected.scripts.map(boostBody) == ["window.boosted = 1"] && redirected.isolatedParams.filter { $0.contains("adoptedStyleSheets") }.count == sheets,
               "the page's own address change on its site doesn't run the boost again")

        // A new load's address before it commits (a typed address) waits for that load's commit.
        manager.browser(redirected, didChangeCommittedLoad: false)
        redirected.navigate(to: "https://www.google.com/search?q=next")
        expect(redirected.isolatedParams.filter { $0.contains("adoptedStyleSheets") }.count == sheets,
               "an address that hasn't committed yet styles nothing")

        // A link's popup: its host page has no address at all when its first page commits.
        let popup = manager.ensureRuntime(for: store.createTab(url: "https://example.test/popup").id)!.browser
        popup.currentURL = ""
        manager.browser(popup, didChangeCommittedLoad: true)
        popup.navigate(to: "https://example.test/popup")
        expect(boostSheet(popup)?.contains("h1 { color: red }") == true && popup.scripts.map(boostBody) == ["window.boosted = 1"],
               "a link's popup on a boosted site gets the boost")
    }


    /// Dark websites' sites kept light (#1452): a committed page on a listed site gets the stylesheet that opts it out
    /// of force dark; a page on another site gets nothing; the list or the switch changing puts it on or takes it off
    /// the open pages, live, and a page that never had it isn't touched.
    // promise: #1452
    @MainActor
    private static func keptLightCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let listed = manager.ensureRuntime(for: store.createTab(url: "https://light.test/a").id)!
        let other = manager.ensureRuntime(for: store.createTab(url: "https://other.test/b").id)!
        let sheets = { (rt: TabRuntime) in rt.browser.isolatedParams.filter { $0.contains("__craKeptLight") } }
        store.settings.darkenWebsites = true
        store.settings.keptLightHosts = ["light.test"]
        manager.browser(listed.browser, didChangeCommittedLoad: true)
        manager.browser(other.browser, didChangeCommittedLoad: true)
        expect(sheets(listed).count == 1 && sheets(listed)[0].contains("only light"), "a committed page on a kept-light site gets the stylesheet")
        expect(sheets(other).isEmpty, "a page on another site gets nothing")
        expect(manager.keptLightHosts == ["light.test"], "the readout names the page that has it")
        // The site leaves the list: the open page's sheet is emptied, live; the other page still isn't touched.
        store.settings.keptLightHosts = []
        manager.refreshKeptLight()
        expect(sheets(listed).count == 2 && !sheets(listed)[1].contains("only light"), "leaving the list empties the page's sheet")
        expect(sheets(other).isEmpty && manager.keptLightHosts.isEmpty, "and pages that never had it stay untouched")
        manager.refreshKeptLight()
        expect(sheets(listed).count == 2, "once emptied, a refresh runs nothing more")
        // Back on the list, then the switch off: on, then off again.
        store.settings.keptLightHosts = ["light.test"]
        manager.refreshKeptLight()
        expect(sheets(listed).count == 3 && sheets(listed)[2].contains("only light"), "joining the list puts it on the open page")
        store.settings.darkenWebsites = false
        manager.refreshKeptLight()
        expect(sheets(listed).count == 4 && !sheets(listed)[3].contains("only light"), "Dark websites off takes it off")
        manager.closeAll()
    }

    @MainActor
    private static func keptLightSkippedWhenEngineHandlesAdaptiveDarkCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.engineHandlesAdaptiveDark = true
        let listed = manager.ensureRuntime(for: store.createTab(url: "https://light.test/a").id)!
        let sheets = { (rt: TabRuntime) in rt.browser.isolatedParams.filter { $0.contains("__craKeptLight") } }
        store.settings.darkenWebsites = true
        store.settings.keptLightHosts = ["light.test"]
        manager.browser(listed.browser, didChangeCommittedLoad: true)
        expect(sheets(listed).isEmpty, "engine-level adaptive dark injects no stylesheet into the page DOM")
        expect(manager.keptLightHosts.isEmpty, "no page holds a kept-light stylesheet when the engine handles it")
        manager.refreshKeptLight()
        expect(sheets(listed).isEmpty, "refreshing still injects nothing")
        manager.closeAll()
    }

    /// A boost's script as the page got it, without the line in front that keeps it to its own site (Boost.script, #1740).
    private static func boostBody(_ script: String) -> String {
        script.hasPrefix("if ((h => h.startsWith(") ? String(script.drop { $0 != "\n" }.dropFirst()) : script
    }

    /// Arc's "Allow websites to get your theme data" (on by default): each page that commits gets the
    /// space's palette as `--arc-palette-*` variables from Cra's world; off, pages get none.
    @MainActor
    private static func themeDataCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/themed").id
        let rt = manager.ensureRuntime(for: id)!
        let themed = { rt.browser.replies.filter { $0.method == isolatedProbe }.count }
        let before = themed()
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        expect(themed() == before + 1 && rt.browser.lastIsolatedParams.contains("--arc-palette-title: #")
               && rt.browser.lastIsolatedParams.contains("adoptedStyleSheets"), "a committed page gets the theme's variables")
        manager.browser(rt.browser, didChangeCommittedLoad: false)
        expect(themed() == before + 1, "a load that hasn't committed gets nothing yet")
        store.settings.shareThemeWithWebsites = false
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        expect(themed() == before + 1, "with the setting off, pages get none")
        // Arc's "Block Cookie Banners", off by default: on, a committed page gets the banner rules.
        store.settings.blockCookieBanners = true
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        expect(themed() == before + 2 && rt.browser.lastIsolatedParams.contains("__craCookieBanners")
               && rt.browser.lastIsolatedParams.contains("#onetrust-banner-sdk"), "blocking cookie banners hides them on every committed page")
        // Arc's Boosts: a committed page on a boosted site gets the boost's stylesheet and script.
        BrowserManager.boostFor = { url, engineTints in
            url.contains("example.test") ? (css: "h1 { color: red }", js: "window.boosted = 1", tint: engineTints ? "0.7,0.125,0.27,0.5,0.108,0.838" : nil) : nil
        }
        store.settings.blockCookieBanners = false
        rt.browser.navigate(to: "https://example.test/themed")
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        expect(rt.browser.replies.contains { $0.method == isolatedProbe }
               && rt.browser.isolatedParams.contains { $0.contains("__craBoost") && $0.contains("h1 { color: red }") }
               && !rt.browser.isolatedParams.contains { $0.contains("__craBoostCanvas") }
               && rt.browser.scripts.last.map(boostBody) == "window.boosted = 1",
               "a boosted site's page gets its CSS and script (run only on its own site, #1740), with no Canvas fallback for a boost without a filter")
        expect(rt.browser.boostTint == "0.7,0.125,0.27,0.5,0.108,0.838", "and the engine its colours, drawn around images (#602)")
        BrowserManager.boostFor = nil
        manager.closeAll()
    }

    /// Batching stylesheet adoption on commit leaves the exact same adopted sheets, in the exact same order,
    /// as adopting element hiding, theme, boost, and cookie-banner CSS one by one.
    @MainActor
    private static func adoptBatchOrderCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { BlockLists.shared.styles = [:]; BlockLists.shared.procedurals = [:]; BrowserManager.boostFor = nil; manager.closeAll() }

        func evalSheets(_ expressions: [String]) -> [[String]] {
            let ctx = JSContext()!
            ctx.evaluateScript("""
            var window = this;
            class CSSStyleSheet { constructor() { this.text = ''; } replaceSync(c) { this.text = c; } }
            var document = { adoptedStyleSheets: [] };
            function snapshot() {
                var names = ['__craListFilters', '__craArcTheme', '__craBoost', '__craCookieBanners'];
                return document.adoptedStyleSheets.map(function(s) {
                    var name = names.find(function(n) { return window[n] === s; }) || '?';
                    return [name, s.text];
                });
            }
            """)
            for expr in expressions { ctx.evaluateScript(expr) }
            let result = ctx.evaluateScript("snapshot()")!.toArray() as? [[String]] ?? []
            return result
        }
        func separateAdopt(_ name: String, _ css: String) -> String {
            let literal = String(data: try! JSONSerialization.data(withJSONObject: [css]), encoding: .utf8)!
            return "(()=>{let s=window.\(name);if(!s){s=window.\(name)=new CSSStyleSheet();"
                + "document.adoptedStyleSheets=[...document.adoptedStyleSheets,s];}s.replaceSync(\(literal)[0]);})()"
        }
        func expression(from params: String) -> String? {
            guard let data = params.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return obj["expression"] as? String
        }

        let hiding = ".ad-banner { display: none !important; }"
        let layeredHiding = "@layer cra-list-filters {\n" + hiding + "\n}"
        let theme = ":root { --arc-palette-title: #211A00FF; }"
        let cookies = "#onetrust-banner-sdk { display: none !important; }"
        let boost = "h1 { color: red }"

        store.settings.shareThemeWithWebsites = true
        store.settings.blockCookieBanners = true
        BlockLists.shared.styles["batch.test"] = hiding
        let id = store.createTab(url: "https://batch.test/a").id
        let rt = manager.ensureRuntime(for: id)!
        rt.browser.navigate(to: "https://batch.test/a")
        manager.browser(rt.browser, didChangeCommittedLoad: true)

        let threeBatch = rt.browser.isolatedParams.filter { $0.contains("adoptedStyleSheets") }
        expect(threeBatch.count == 1, "theme, element hiding, and cookie-banner CSS adopt in one batch")
        let actualThree = evalSheets(threeBatch.compactMap(expression))
        let expectedThree = evalSheets([
            separateAdopt("__craListFilters", layeredHiding),
            separateAdopt("__craArcTheme", theme),
            separateAdopt("__craCookieBanners", cookies),
        ])
        expect(actualThree == expectedThree, "batched sheets match separate adopts in order and text")

        BrowserManager.boostFor = { url, _ in url.contains("batch.test") ? (css: boost, js: "", tint: nil) : nil }
        let beforeFour = rt.browser.isolatedParams.count
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        let fourBatch = rt.browser.isolatedParams.dropFirst(beforeFour).filter { $0.contains("adoptedStyleSheets") }
        expect(fourBatch.count == 1, "adding a boost still adopts in one batch")
        let actualFour = evalSheets(fourBatch.compactMap(expression))
        let expectedFour = evalSheets([
            separateAdopt("__craListFilters", layeredHiding),
            separateAdopt("__craArcTheme", theme),
            separateAdopt("__craBoost", boost),
            separateAdopt("__craCookieBanners", cookies),
        ])
        expect(actualFour == expectedFour, "batched sheets with a boost match separate adopts in order and text")

        // Updating an already-adopted sheet keeps its slot instead of duplicating or reordering.
        let updatedHiding = ".other-ad { display: none !important; }"
        let reapplied = evalSheets(fourBatch.compactMap(expression) + [separateAdopt("__craListFilters", "@layer cra-list-filters {\n" + updatedHiding + "\n}")])
        expect(reapplied.map { $0[0] } == ["__craListFilters", "__craArcTheme", "__craBoost", "__craCookieBanners"]
               && reapplied[0][1].contains(updatedHiding),
               "updating a sheet after batch adoption keeps its original slot")
    }

    // promise: #1739
    /// What the filter lists hide follows them live (refreshElementHiding), and a boost's edits reach its site's pages
    /// and no others (reapplyBoosts): PageStyle, which a Little Window's page shares with a tab's.
    @MainActor
    private static func pageStyleRefreshCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { BlockLists.shared.styles = [:]; BlockLists.shared.procedurals = [:]; BrowserManager.boostFor = nil; manager.closeAll() }
        let rt = manager.ensureRuntime(for: store.createTab(url: "https://hide.test/a").id)!
        rt.browser.navigate(to: "https://hide.test/a")
        let sheets = { rt.browser.isolatedParams.filter { $0.contains("__craListFilters") } }
        let procedural = { rt.browser.isolatedParams.filter { $0.contains("cra-procedural:") } }
        BlockLists.shared.styles["hide.test"] = ".promo-slot { display: none !important; }"
        BlockLists.shared.procedurals["hide.test"] = ["div:has-text(Sponsored)"]
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        expect(sheets().count == 1 && sheets()[0].contains("@layer cra-list-filters") && sheets()[0].contains(".promo-slot"),
               "a committed page gets its site's hiding, in Cra's layer")
        expect(procedural().count == 1 && procedural()[0].contains("Sponsored"), "and its procedural hiding")
        BlockLists.shared.styles = [:]
        BlockLists.shared.procedurals = [:]
        manager.refreshElementHiding()
        expect(sheets().count == 2 && !sheets()[1].contains(".promo-slot"), "lists that no longer hide anything there take the sheet back")
        expect(procedural().count == 2 && !procedural()[1].contains("Sponsored"), "and the procedural hiding")
        manager.refreshElementHiding()
        expect(sheets().count == 2 && procedural().count == 2, "once taken back, a refresh runs nothing more")
        BrowserManager.boostFor = { url, _ in url.contains("hide.test") ? (css: "html { filter: invert(1) }", js: "", tint: nil) : nil }
        manager.reapplyBoosts(host: "other.test")
        expect(!rt.browser.isolatedParams.contains { $0.contains("__craBoost") }, "another site's boost leaves the page alone")
        manager.reapplyBoosts(host: "hide.test")
        expect(rt.browser.isolatedParams.contains { $0.contains("__craBoost") && $0.contains("invert(1)") }, "its site's boost goes on the page")
        expect(rt.browser.isolatedParams.contains { $0.contains("__craBoostCanvas") }, "and a filter asks whether the page needs the Canvas background")
    }

    // promise: #1741
    /// A filtered boost asks once whether the page needs Cra's Canvas background, and the answer can come seconds later
    /// (after the page's load). If the boost was switched off, or edited to drop its filter, by then, the answer adds no
    /// Canvas background to a page that no longer has the boost. It's kept for the document, so the filter coming back
    /// gets the background without asking again (#846).
    @MainActor
    private static func canvasFallbackAfterBoostOffCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { BrowserManager.boostFor = nil; manager.closeAll() }
        let rt = manager.ensureRuntime(for: store.createTab(url: "https://slow.test/a").id)!
        let filtered: (String, Bool) -> (css: String, js: String, tint: String?)? = { url, _ in
            url.contains("slow.test") ? (css: "html { filter: invert(1) }", js: "", tint: nil) : nil
        }
        let canvasOn = { rt.browser.isolatedParams.filter { $0.contains("__craBoostCanvas") && $0.contains("Canvas !important") }.count }
        let probes = { rt.browser.isolatedParams.filter { $0.contains("__craBoostCanvas") && $0.contains("getComputedStyle") }.count }
        for (change, later) in [("switched off", nil), ("edited to drop its filter", "h1 { color: red }")] as [(String, String?)] {
            BrowserManager.boostFor = nil
            rt.browser.navigate(to: "https://slow.test/a")
            manager.browser(rt.browser, didChangeCommittedLoad: true)
            BrowserManager.boostFor = filtered
            manager.reapplyBoosts(host: "slow.test")
            guard let probe = rt.browser.replies.firstIndex(where: { $0.params.contains("__craBoostCanvas") && $0.params.contains("getComputedStyle") }) else {
                expect(false, "a filtered boost asks whether the page needs the Canvas background"); return
            }
            let before = canvasOn(), asked = probes()
            BrowserManager.boostFor = later.map { css in { url, _ in url.contains("slow.test") ? (css: css, js: "", tint: nil) : nil } }
            manager.reapplyBoosts(host: "slow.test")
            rt.browser.replies.remove(at: probe).completion(#"{"result":{"type":"string","value":"yes"}}"#, nil)
            await drainMainQueue()
            expect(canvasOn() == before, "a boost \(change) before the Canvas check answered gets no Canvas background")
            BrowserManager.boostFor = filtered
            manager.reapplyBoosts(host: "slow.test")
            expect(canvasOn() == before + 1 && probes() == asked, "its filter back, the page gets the background from the kept answer")
        }
    }

    // promise: #1739
    /// A Little Window's page moved into a tab brings what was put on it (PageStyle): its boost's script doesn't run
    /// again, and its theme data becomes the tab's space's, which takes back what the Little Window's space gave it.
    @MainActor
    private static func adoptedStyleCase() {
        let store = SidebarStore()
        let origin = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        BrowserManager.boostFor = { url, _ in url.contains("example.test") ? (css: "h1 { color: red }", js: "window.boosted = 1", tint: nil) : nil }
        defer { BrowserManager.boostFor = nil; store.settings.shareThemeWithWebsites = true; manager.closeAll(); origin.closeAll() }
        let id = store.createTab(url: "https://example.test/moved").id
        let browser = origin.ensureRuntime(for: id)!.browser
        _ = origin.release(id)
        browser.navigate(to: "https://example.test/moved")
        let style = PageStyle()
        style.committed(browser, settings: PageStyle.Settings(blockCookieBanners: false, removesAdblockWarnings: false, keptLightCSS: { _ in "" },
                                                              cookieBannerCSS: { nil }, themeCSS: { ":root { --arc-palette-title: #0A0D4BFF; }" }))
        expect(browser.scripts.map(boostBody).filter { $0 == "window.boosted = 1" }.count == 1, "the Little Window's page ran its boost's script")
        store.settings.shareThemeWithWebsites = false
        let rt = manager.adopt(browser, for: id, style: style)
        expect(rt.style === style, "the tab keeps the page's PageStyle")
        expect(browser.scripts.map(boostBody).filter { $0 == "window.boosted = 1" }.count == 1, "and doesn't run the boost's script again")
        expect(browser.lastIsolatedParams.contains("__craArcTheme") && !browser.lastIsolatedParams.contains("--arc-palette-title"),
               "the tab's space gives no theme data here, so what the Little Window's gave is taken back")
    }

    // promise: #2320
    /// A Boost's Size zooms the page's site, once the page has said which site it is on: at a redirect's commit Cra can
    /// still hold the boosted site's address, and the zoom would go to the site it led to. Taken away, it is 100 % again.
    @MainActor
    private static func boostSizeCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        var size: Double? = 1.5
        BrowserManager.boostSizeFor = { url in url.contains("sized.test") ? size : nil }
        defer { BrowserManager.boostSizeFor = nil; manager.closeAll() }
        let browser = manager.ensureRuntime(for: store.createTab(url: "https://sized.test/a").id)!.browser
        browser.navigate(to: "https://sized.test/a")
        @MainActor func answer(_ host: String) async -> Bool {
            guard let i = browser.replies.lastIndex(where: { $0.params.contains("location.hostname") }) else { return false }
            browser.replies.remove(at: i).completion(#"{"result":{"type":"string","value":"\#(host)"}}"#, nil)
            await drainMainQueue()
            return true
        }
        manager.browser(browser, didChangeCommittedLoad: true)
        let asked = await answer("elsewhere.test")
        expect(asked && browser.zoomLevels.isEmpty, "a page that is on another site by now isn't zoomed")
        manager.reapplyBoosts(host: "sized.test")
        // Another click on Size while the page is asked: the newest size is the one it gets.
        size = 1.25
        _ = await answer("sized.test")
        expect(browser.zoomLevels == [PageZoomSteps.level(factor: 1.25)], "the site is zoomed to the Boost's Size: \(browser.zoomLevels)")
        manager.reapplyBoosts(host: "sized.test")
        let again = await answer("sized.test")
        expect(!again, "a site that has its size isn't asked again")
        size = nil
        manager.reapplyBoosts(host: "sized.test")
        _ = await answer("sized.test")
        expect(browser.zoomLevels.count == 2 && browser.zoomLevels.last == 0, "the size taken away, the site is at 100 % again")
    }

    /// #869: a page opened from a link (a pop-up with no address yet, or Google's `/url?q=` hop)
    /// commits before the engine names its address. Once the address comes, the boosted site's
    /// page gets its boost; later addresses on the same site don't run its script again.
    // promise: #869
    @MainActor
    private static func boostAfterRedirectCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://www.google.com/url?q=x").id
        let rt = manager.ensureRuntime(for: id)!
        BrowserManager.boostFor = { url, _ in
            url.contains("scaler.test") ? (css: ".day { display: none !important; }", js: "window.boosted = 1", tint: nil) : nil
        }
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        // The boost sheet among the page's isolated calls: other probes (DRM) can run after it on a navigation.
        func boostSheet() -> String? { rt.browser.isolatedParams.last { $0.contains("__craBoost") } }
        expect(boostSheet() == nil, "the redirector's page gets no boost")
        rt.browser.navigate(to: "https://www.scaler.test/problems/151")
        expect(boostSheet()?.contains(".day { display: none") == true
               && rt.browser.scripts.map(boostBody).filter { $0 == "window.boosted = 1" }.count == 1,
               "the boosted site's page gets its zaps once its address comes")
        rt.browser.navigate(to: "https://www.scaler.test/problems/49")
        expect(rt.browser.scripts.map(boostBody).filter { $0 == "window.boosted = 1" }.count == 1, "a later address on the same site doesn't run the script again")
        BrowserManager.boostFor = nil
        manager.closeAll()
    }

    @MainActor
    private static func sleepCase(_ message: String, shouldSleep: Bool = false, reply: String? = idleReply,
                                  mutate: (BrowserManager, TabRuntime) -> Void) async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0  // one page alone; the 10 most recent are kept (recentTabsCase)
        let id = store.createTab(url: "https://example.test/sleep").id
        let runtime = manager.ensureRuntime(for: id)!
        runtime.hiddenAt = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        expect(runtime.browser.replies.contains { $0.method == isolatedProbe }, "eligible page receives an asynchronous sleep probe")
        mutate(manager, runtime)
        runtime.browser.reply(to: isolatedProbe, with: reply)
        await drainMainQueue()
        // The page's own onbeforeunload is asked second, in the page's world.
        if runtime.browser.replies.contains(where: { $0.method == "Runtime.evaluate" }) {
            runtime.browser.reply(to: "Runtime.evaluate", with: idleReply)
            await drainMainQueue()
        }
        await finishSleep(runtime.browser)
        expect(asleep(manager, id) == shouldSleep, message)
        manager.closeAll()
    }

    private static let discardedReply = #"{"discarded":true,"processEnded":true}"#

    /// Answers the steps after the page's own probes: Chromium's freezing reasons, then the discard.
    @MainActor
    private static func finishSleep(_ browser: CraBrowser, reasons: String = #"{"reasons":[]}"#,
                                    discard: String? = discardedReply, discardError: String? = nil) async {
        if browser.replies.contains(where: { $0.method == "Cra.getFreezingState" }) {
            browser.reply(to: "Cra.getFreezingState", with: reasons)
            await drainMainQueue()
        }
        if browser.replies.contains(where: { $0.method == "Cra.discard" }) {
            if let discardError { browser.fail("Cra.discard", with: discardError) } else { browser.reply(to: "Cra.discard", with: discard) }
            await drainMainQueue()
        }
    }

    /// Discarded in place, or closed when Cra.discard answers an error.
    @MainActor
    private static func asleep(_ manager: BrowserManager, _ id: UUID) -> Bool {
        manager.runtime(for: id).map(\.discarded) ?? true
    }

    // promise: #616
    /// Hundreds of pages crossing the four-hour line in one minute were all asked at once, three page
    /// evaluations each. The clock's pass asks 16; the rest are asked on the next passes.
    @MainActor
    private static func timerAsksSixteenCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let ids = (0..<24).map { store.createTab(url: "https://example.test/timer\($0)").id }
        let runtimes = ids.map { manager.ensureRuntime(for: $0)! }
        for rt in runtimes { rt.hiddenAt = Date.distantPast }
        manager.sleepIdleTabs(.timer(.fifteenMinutes))
        let asked = runtimes.filter { $0.browser.replies.contains { $0.method == isolatedProbe } }.count
        expect(asked == 16, "one pass of the clock asks 16 pages, not all 24 (#616), asked \(asked)")
        manager.closeAll()
    }

    // promise: #616
    /// Slept pages kept their browser and window for the whole session. Past the window's budget the ones
    /// hidden longest close, a few a pass; the page on screen, pages not slept and busy ones stay, and a
    /// closed one gets a new page when its tab is shown.
    @MainActor
    private static func sleptPagesBudgetCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let ids = (0..<8).map { store.createTab(url: "https://example.test/slept\($0)").id }
        let runtimes = ids.map { manager.ensureRuntime(for: $0)! }
        manager.show(ids[7], focus: false)
        for (n, rt) in runtimes.dropLast().enumerated() {
            rt.hiddenAt = Date(timeIntervalSince1970: Double(n))
            rt.discarded = n != 6  // the one hidden last is still awake
        }
        let closed = manager.closeSleptPages(budget: 3, limit: 2)
        expect(closed == 2 && manager.runtime(for: ids[0]) == nil && manager.runtime(for: ids[1]) == nil,
               "the two slept pages hidden longest close first (#616)")
        expect(manager.closeSleptPages(budget: 3, limit: 2) == 1 && manager.runtime(for: ids[2]) == nil,
               "the next pass closes the rest past the budget")
        expect(manager.closeSleptPages(budget: 3, limit: 2) == 0, "three slept pages are kept")
        expect([3, 4, 5, 6, 7].allSatisfy { manager.runtime(for: ids[$0]) != nil },
               "the latest slept pages, the page not slept and the page on screen keep their pages")
        let again = manager.ensureRuntime(for: ids[0])
        expect(again != nil && again !== runtimes[0] && again?.discarded == false, "a closed page's tab gets a new page when shown")
        manager.closeAll()
    }

    // promise: #136
    /// Like Arc, the 10 tabs used last keep their pages however long they have been hidden (#136).
    @MainActor
    private static func recentTabsCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let ids = (0..<13).map { store.createTab(url: "https://example.test/recent\($0)").id }
        let runtimes = ids.map { manager.ensureRuntime(for: $0)! }
        manager.show(ids[12], focus: false)
        for (n, rt) in runtimes.dropLast().enumerated() { rt.hiddenAt = Date(timeIntervalSince1970: Double(n)) }
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        let probed = runtimes.map { $0.browser.replies.contains { $0.method == isolatedProbe } }
        expect(probed == [true, true, true] + Array(repeating: false, count: 10),
               "the visible tab and the 9 hidden most recently stay awake; only older pages are asked")
        manager.closeAll()
    }

    /// The 10 tabs used last are counted once over all windows, not 10 in each: freezing and the clock keep the same ones.
    @MainActor
    private static func recentTabsOverAllWindowsCase() {
        let store = SidebarStore()
        let managers = (0..<2).map { _ in BrowserManager(store: store, favicons: FaviconCache(), container: NSView()) }
        let windows = managers.enumerated().map { w, manager in
            let runtimes = (0..<(8 - w)).map { n in
                manager.ensureRuntime(for: store.createTab(url: "https://example.test/window\(w)-\(n)").id)!
            }
            manager.show(runtimes[0].tabID, focus: false)
            for (n, rt) in runtimes.enumerated().dropFirst() { rt.hiddenAt = Date(timeIntervalSince1970: Double(2 * n + w)) }
            return runtimes
        }
        let recent = BrowserManager.recentlyShown(in: managers)
        for manager in managers {
            manager.freezeIdleTabs(hiddenLongerThan: 60, recent: recent)
            manager.sleepIdleTabs(.timer(.fourHours), recent: recent)
        }
        let kept = [[0, 4, 5, 6, 7], [0, 3, 4, 5, 6]]
        expect(windows.map { tabs in tabs.indices.filter { !tabs[$0].freezeVoted } } == kept,
               "the tab on screen in each window and the 8 hidden most recently in either get no freezing vote")
        let asked = { (rt: TabRuntime) in rt.browser.replies.contains { $0.method == isolatedProbe } }
        expect(windows.map { tabs in tabs.indices.filter { !asked(tabs[$0]) } } == kept, "the same 10 tabs aren't asked to sleep")
        managers.forEach { $0.closeAll() }
    }

    // promise: #136
    @MainActor
    private static func freezingErrorCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let pages = (0..<2).map { index in
            manager.ensureRuntime(for: store.createTab(url: "https://freeze.test/\(index)").id)!
        }
        for page in pages { page.hiddenAt = .distantPast }
        manager.freezeIdleTabs(hiddenLongerThan: 60)
        let replies = pages.compactMap { page in
            page.browser.replies.first { $0.method == "Cra.setFreezingVote" }?.completion
        }
        expect(replies.count == 2, "both hidden pages got a freezing vote")

        CraLog.flush()
        CraLog.startSession(owner: false)
        // Hold the main queue until both bridge replies finish; the flag and the log belong to the main actor.
        let delivered = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            for (index, reply) in replies.enumerated() { reply(nil, "unsupported vote \(index)") }
            delivered.signal()
        }
        expect(delivered.wait(timeout: .now() + 5) == .success, "both freezing failures returned from the bridge")
        expect(!BrowserManager.loggedFreezingError, "the bridge replies leave the shared freezing warning to the main actor")
        await drainMainQueue()
        CraLog.flush()
        let log = (try? String(contentsOf: CraLog.file, encoding: .utf8)) ?? ""
        let warnings = log.split(separator: "\n").filter { $0.contains("tab freezing unavailable:") }
        expect(BrowserManager.loggedFreezingError && warnings.count == 1 && warnings[0].hasSuffix("unsupported vote 0"),
               "the main actor logs only the first freezing failure")
        manager.closeAll()
    }

    // promise: #136
    /// Like Arc, a page out of sight past the threshold is voted to freeze unless it is one of
    /// the 10 tabs used last; showing it drops the vote (#136).
    @MainActor
    private static func freezingVoteCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let ids = (0..<12).map { store.createTab(url: "https://example.test/freeze\($0)").id }
        let runtimes = ids.map { manager.ensureRuntime(for: $0)! }
        manager.show(ids[11], focus: false)
        for (n, rt) in runtimes.dropLast().enumerated() { rt.hiddenAt = Date(timeIntervalSince1970: Double(n)) }
        let votes = { runtimes.map { rt in rt.browser.replies.filter { $0.method == "Cra.setFreezingVote" }.count } }
        manager.freezeIdleTabs(hiddenLongerThan: 60)
        expect(votes() == [1, 1] + Array(repeating: 0, count: 10) && runtimes[0].freezeVoted && !runtimes[2].freezeVoted,
               "only pages beyond the 10 tabs used last are voted to freeze")
        expect(runtimes[0].browser.lastParams.contains("true") || runtimes[1].browser.lastParams.contains("true"), "the vote says true")
        manager.freezeIdleTabs(hiddenLongerThan: 60)
        expect(votes() == [1, 1] + Array(repeating: 0, count: 10), "a vote already cast is not sent again")
        manager.show(ids[0], focus: false)
        expect(!runtimes[0].freezeVoted && votes()[0] == 2 && runtimes[0].browser.lastParams.contains("false"),
               "showing a frozen tab drops its vote")
        manager.closeAll()
    }

    // promise: #458
    /// Settings ▸ Tabs ▸ "Always keep these sites active" (#458): a quiet page on a listed site
    /// outlasts the clock and gets no freezing vote, while one on another site sleeps and is voted
    /// to freeze. Under memory pressure it goes after the others. Taking the site off the list makes
    /// it a candidate again on the next pass.
    @MainActor
    private static func keepActiveSitesCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        manager.protectedRecentTabs = 0
        store.settings.keepActiveHosts = ["dashboard.example.test"]
        let keptID = store.createTab(url: "https://dashboard.example.test/live").id
        let otherID = store.createTab(url: "https://news.example.test/").id
        let kept = manager.ensureRuntime(for: keptID)!, other = manager.ensureRuntime(for: otherID)!
        kept.hiddenAt = clock.now
        other.hiddenAt = clock.now.addingTimeInterval(10)
        clock.advance(by: 9 * 3600)
        func probed(_ rt: TabRuntime) -> Bool { rt.browser.replies.contains { $0.method == isolatedProbe } }
        manager.sleepIdleTabs(.timer(.fifteenMinutes))
        expect(!probed(kept) && probed(other), "past the idle time, the kept site's page isn't asked to sleep; the other site's is")
        manager.freezeIdleTabs(hiddenLongerThan: 60)
        expect(!kept.freezeVoted && other.freezeVoted, "the kept site's page gets no freezing vote; the other one does")
        other.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        other.browser.reply(to: "Runtime.evaluate", with: idleReply)
        await drainMainQueue()
        await finishSleep(other.browser)
        expect(asleep(manager, otherID) && !asleep(manager, keptID), "the other site's page sleeps; the kept one stays loaded")
        manager.sleepIdleTabs(.memoryPressure(.critical))
        expect(probed(kept), "under memory pressure, with no other page left to ask, the kept site's page is asked last")
        kept.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"typed"}}"#)
        await drainMainQueue()
        kept.sleepProbeAfter = nil
        store.settings.keepActiveHosts = []
        manager.freezeIdleTabs(hiddenLongerThan: 60)
        expect(kept.freezeVoted, "taken off the list, its page is voted to freeze on the next pass")
        manager.sleepIdleTabs(.timer(.fifteenMinutes))
        expect(probed(kept), "and the clock asks it to sleep again")
        manager.closeAll()
    }

    // promise: #32
    /// A page that refused isn't probed again every minute, only after the back-off or once shown again.
    @MainActor
    private static func refusalBackoffCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0  // one page alone; the 10 most recent are kept (recentTabsCase)
        let id = store.createTab(url: "https://example.test/typed").id
        let runtime = manager.ensureRuntime(for: id)!
        runtime.hiddenAt = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        runtime.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"typed"}}"#)
        await drainMainQueue()
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        expect(!runtime.browser.replies.contains { $0.method == isolatedProbe }, "a refused page is not probed again before the back-off")
        runtime.sleepProbeAfter = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        expect(runtime.browser.replies.contains { $0.method == isolatedProbe }, "a refused page is probed again after the back-off")
        manager.closeAll()
    }

    /// Pages made ahead (SparePages): a tab that needs a page takes its profile's spare, made
    /// SparePage.refillDelay after the last page was made, instead of waiting for one to be made.
    @MainActor
    private static func sparePagesCase() async {
        SparePages.shared.dropAll()
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let first = store.createTab(url: "https://example.test/one").id
        let one = manager.ensureRuntime(for: first)!
        expect(one.browser.takenURL == nil && !one.browser.isSpare, "with no spare yet, the page is made on the spot")
        expect(SparePages.shared.take(profilePath: nil) == nil, "the next spare isn't made on the same click")
        clock.advance(by: SparePage.refillDelay)
        let second = store.createTab(url: "https://example.test/two").id
        let two = manager.ensureRuntime(for: second)!
        expect(two.browser.takenURL == "https://example.test/two", "the next tab takes the spare made after the first and loads its address")
        expect(two.browser.delegate === manager && manager.runtime(for: second)?.browser === two.browser,
               "the taken spare is the tab's page, reporting to its window")
        expect(SparePages.shared.take(profilePath: nil) == nil, "a taken spare is no longer kept")
        clock.advance(by: SparePage.refillDelay)
        let spare = SparePages.shared.take(profilePath: nil)
        expect(spare?.isSpare == true, "another spare is made after it was taken")
        spare?.close()
        // Pre-navigation network capture defers initial URL loading while still preserving and driving the runtime cleanly.
        func verifyDeferred(initialURL: String, finalURL: String, expectsSpare: Bool) {
            let id = store.createTab(url: initialURL).id
            let rt = manager.ensureRuntime(for: id, loadInitialURL: false)!
            expect(rt.browser.currentURL == "about:blank" && rt.browser.loads.isEmpty && !rt.browser.isSpare && rt.browser.restoredHistory == nil
                   && (expectsSpare ? rt.browser.takenURL == "about:blank" : rt.browser.takenURL == nil),
                   "ensureRuntime(..., loadInitialURL: false) stages about:blank without loading the tab URL or restoring history")
            manager.show(id, focus: false)
            expect(manager.runtime(for: id) === rt && rt.browser.currentURL == "about:blank" && rt.browser.loads.isEmpty,
                   "showing a deferred tab keeps its staged runtime without triggering an early initial URL load")
            manager.browser(rt.browser, didChangeURL: "about:blank")
            expect(store.item(id)?.tab?.url == initialURL && rt.browser.currentURL == "about:blank",
                   "committing about:blank keeps the target tab URL intact until loadURL runs")
            rt.browser.loadURL(finalURL)
            expect(rt.browser.loads == [finalURL], "explicit loadURL drives the deferred target load on the staged browser")
            rt.browser.currentURL = finalURL
            manager.browser(rt.browser, didChangeURL: finalURL)
            expect(manager.runtime(for: id) === rt && store.item(id)?.tab?.url == finalURL,
                   "final load updates SidebarStore on the same staged runtime")
        }
        verifyDeferred(initialURL: "https://example.test/deferred-direct", finalURL: "https://example.test/deferred-direct-loaded", expectsSpare: false)
        clock.advance(by: SparePage.refillDelay)
        verifyDeferred(initialURL: "https://example.test/deferred-spare", finalURL: "https://example.test/deferred-spare-loaded", expectsSpare: true)
        manager.closeAll()
        SparePages.shared.dropAll()
    }

    // promise: #32
    /// Tab sleeping on the manager's clock: an hour's threshold and the 10-minute back-off run
    /// in no time, and nothing is asked a second early.
    @MainActor
    private static func sleepClockCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        manager.protectedRecentTabs = 0  // one page alone; the 10 most recent are kept (recentTabsCase)
        let id = store.createTab(url: "https://example.test/clock").id
        let runtime = manager.ensureRuntime(for: id)!
        func probed() -> Bool { runtime.browser.replies.contains { $0.method == isolatedProbe } }
        clock.advance(by: 3599)
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 3600))
        expect(!probed(), "a page hidden a second short of the threshold is not asked")
        clock.advance(by: 2)
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 3600))
        expect(probed(), "a page hidden past the threshold is asked")
        runtime.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"typed"}}"#)
        await drainMainQueue()
        clock.advance(by: BrowserManager.refusalBackoff - 1)
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 3600))
        expect(!probed(), "a refused page is not asked again inside the back-off")
        clock.advance(by: 1)
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 3600))
        expect(probed(), "a refused page is asked again once the back-off ends")
        manager.closeAll()
    }

    // promise: #153
    /// Under memory pressure (#153) the 3 pages hidden longest are asked, the 10 tabs used last
    /// included; a page refusing inside its back-off doesn't take one of the 3, and a page left
    /// less than 5 minutes ago isn't asked.
    @MainActor
    private static func pressureSweepCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let ids = (0..<6).map { store.createTab(url: "https://example.test/pressure\($0)").id }
        let runtimes = ids.map { manager.ensureRuntime(for: $0)! }
        for (n, rt) in runtimes.enumerated() { rt.hiddenAt = clock.now.addingTimeInterval(-3600 + Double(n) * 60) }
        runtimes[5].hiddenAt = clock.now.addingTimeInterval(-4 * 60)
        runtimes[0].sleepProbeAfter = clock.now.addingTimeInterval(60)
        func probed() -> [Bool] { runtimes.map { rt in rt.browser.replies.contains { $0.method == isolatedProbe } } }
        manager.sleepIdleTabs(.memoryPressure(.warning))
        expect(probed() == [false, true, true, true, false, false],
               "the 3 pages hidden longest are asked, past a refusing page, none of the 10 used last kept")
        for rt in runtimes[1...3] {
            rt.browser.reply(to: isolatedProbe, with: idleReply)
            await drainMainQueue()
            rt.browser.reply(to: "Runtime.evaluate", with: idleReply)
            await drainMainQueue()
            await finishSleep(rt.browser)
        }
        expect(ids.map { asleep(manager, $0) } == [false, true, true, true, false, false], "the 3 pages are discarded")
        manager.sleepIdleTabs(.memoryPressure(.warning))
        expect(probed()[4] && !probed()[5], "the next sweep takes the next page, not one left 4 minutes ago")
        manager.closeAll()
    }

    // promise: #153
    /// Sleeping discards the page in place (#153): the runtime stays with Chromium's history and
    /// scroll position, showing the tab loads it now, and it holds none of the 10 recent places.
    /// A call with camera and microphone off, or a device, keeps the page awake; when
    /// Cra.discard answers an error (CEF had none), the page closes as before.
    @MainActor
    private static func discardCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        func sleepOne(_ reasons: String = #"{"reasons":[]}"#, discard: String? = discardedReply, error: String? = nil) async -> (UUID, TabRuntime) {
            let id = store.createTab(url: "https://example.test/discard").id
            let rt = manager.ensureRuntime(for: id)!
            rt.hiddenAt = Date.distantPast
            manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
            rt.browser.reply(to: isolatedProbe, with: idleReply)
            await drainMainQueue()
            rt.browser.reply(to: "Runtime.evaluate", with: idleReply)
            await drainMainQueue()
            await finishSleep(rt.browser, reasons: reasons, discard: discard, discardError: error)
            return (id, rt)
        }

        let (id, rt) = await sleepOne()
        expect(manager.runtime(for: id) === rt && rt.discarded && manager.sleptTabs.contains(id) && !rt.browser.closeRequested,
               "a discarded page keeps its runtime and browser")
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        expect(!rt.browser.replies.contains { $0.method == isolatedProbe }, "a discarded page isn't asked again")
        manager.show(id, focus: false)
        expect(!rt.discarded && !manager.sleptTabs.contains(id) && rt.browser.replies.contains { $0.method == "Cra.load" },
               "showing a discarded tab loads its page at once")

        let (call, callRT) = await sleepOne(#"{"reasons":["has an active WebRTC connection"],"connectedReasons":[]}"#)
        expect(!callRT.discarded && manager.runtime(for: call) === callRT && callRT.sleepRefusal == "call",
               "a page in a call with camera and microphone off stays awake")
        let (popup, popupRT) = await sleepOne(#"{"reasons":[],"connectedReasons":["connected to HID device"]}"#)
        expect(!popupRT.discarded && manager.runtime(for: popup) === popupRT && popupRT.sleepRefusal == "device",
               "a page whose connected page uses a device stays awake")
        let (old, _) = await sleepOne(error: "'Cra.discard' wasn't found")
        expect(manager.runtime(for: old) == nil && manager.sleptTabs.contains(old), "a CEF without Cra.discard closes the page as before")
        let (busy, busyRT) = await sleepOne(discard: #"{"discarded":false}"#)
        expect(!busyRT.discarded && manager.runtime(for: busy) === busyRT && busyRT.sleepRefusal == "navigating",
               "a page Chromium wouldn't discard is asked again later")
        manager.closeAll()
    }

    /// A page that failed to load shows the error page's title, its host, in its row only (ErrorPageTitle, PR #1263). When
    /// tab sleeping discards the page or closes it, the error page goes too: the sleeping row shows the saved title of the
    /// last page that loaded, not the host.
    @MainActor
    private static func failedPageSleepsWithoutItsErrorTitleCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        func failedTab() -> (UUID, TabRuntime) {
            let id = store.createTab(url: "http://127.0.0.1:9/notes").id
            store.items[id]?.tab?.savedTitle = "Notes"
            let rt = manager.ensureRuntime(for: id)!
            manager.browser(rt.browser, didFailLoadingURL: "http://127.0.0.1:9/notes", errorCode: -102)
            return (id, rt)
        }
        let (slept, rt) = failedTab()
        expect(store.errorPageTitles[slept] == "127.0.0.1" && store.items[slept]?.tab?.savedTitle == "Notes",
               "the row shows the host, the tab keeps its name: \(store.errorPageTitles[slept] ?? "-")")
        rt.hiddenAt = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        rt.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        rt.browser.reply(to: "Runtime.evaluate", with: idleReply)
        await drainMainQueue()
        await finishSleep(rt.browser)
        expect(rt.discarded && store.errorPageTitles[slept] == nil, "a discarded page's row shows its saved title again")
        let (closed, _) = failedTab()
        manager.unload(closed)
        expect(store.errorPageTitles[closed] == nil, "a closed page's row shows its saved title again")
        manager.closeAll()
    }

    // promise: #1383
    /// Any frame's load ending asks for the back and forward list again (#1383): the same list, saved later, writes no
    /// file, and one that changed is written.
    @MainActor
    private static func pageHistoryUnchangedCase() {
        let id = UUID()
        var writes = 0
        Perf.attach { fact in if case .count(.fileSaved, let key, _, _) = fact, key == "\(id.uuidString).json" { writes += 1 } }
        defer {
            Perf.attach(nil)
            try? FileManager.default.removeItem(at: AppPaths.file("\(PageHistoryStore.folder)/\(id.uuidString).json"))
        }
        let pages = PageHistoryStore()
        var history = PageHistory(engine: .chromium, url: "https://example.test/", state: Data("list".utf8), savedAt: Date())
        pages.save(history, for: id, now: true)
        history.savedAt += 5
        pages.save(history, for: id, now: true)
        expect(writes == 1, "the same list saved again writes nothing (\(writes) writes)")
        history.index = 1
        pages.save(history, for: id, now: true)
        expect(writes == 2, "a list that changed is written")
    }

    // promise: #1476
    /// ⌘W on a pinned tab on its pinned page forgets the tab's back and forward list (#1476), so its next page loads
    /// from the server: the file and its .bak go, a save still waiting out its delay never writes it again, and the
    /// tab has no list to open with.
    @MainActor
    private static func pageHistoryForgetCase() {
        let id = UUID()
        let file = AppPaths.file("\(PageHistoryStore.folder)/\(id.uuidString).json")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: file.appendingPathExtension("bak")) }
        let pages = PageHistoryStore()
        var history = PageHistory(engine: .chromium, url: "https://example.test/inbox", state: Data("list".utf8), savedAt: Date())
        pages.save(history, for: id, now: true)
        history.index = 1
        pages.save(history, for: id, now: true)
        expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("bak").path), "a second save keeps a .bak")
        history.index = 2
        pages.save(history, for: id)
        pages.forget(id)
        Thread.sleep(forTimeInterval: 0.7)
        waitForPersistenceWrites()
        expect(!FileManager.default.fileExists(atPath: file.path), "the list's file is gone, the waiting save never wrote it")
        expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("bak").path), "its .bak too")
        expect(pages.load(id) == nil, "the tab has no list to open with")
    }

    /// A closed tab's back and forward list leaves memory once it is on disk (one stayed for every tab of the session),
    /// and is read back when the tab opens again (⇧⌘T), also before it was written.
    @MainActor
    private static func pageHistoryClosedCase() async {
        let id = UUID()
        let file = AppPaths.file("\(PageHistoryStore.folder)/\(id.uuidString).json")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: file.appendingPathExtension("bak")) }
        func written() async {
            waitForPersistenceWrites()
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
        let pages = PageHistoryStore()
        var history = PageHistory(engine: .chromium, url: "https://example.test/closed", state: Data("list".utf8), savedAt: Date(timeIntervalSince1970: 1_800_000_000))
        pages.save(history, for: id)
        pages.closed(id)
        expect(pages.load(id)?.state == history.state, "opened again before the write, the tab has its list")
        await written()
        expect(pages.held == 0, "written, it isn't kept in memory (\(pages.held) held)")
        expect(pages.load(id)?.state == history.state, "opened again later, the list comes from its file")
        // Closed, opened and browsed on before the write is done: the new save isn't dropped.
        pages.closed(id)
        history.index = 1
        pages.save(history, for: id)
        await written()
        expect(pages.held == 1 && pages.load(id)?.index == 1, "a tab opened again meanwhile keeps its new list")
        pages.closed(id)
        await written()
        expect(pages.held == 0 && pages.load(id)?.index == 1, "which is written when it closes")
    }

    @MainActor
    private static func pageHistoryStoreDebouncesAndFlushesCase() {
        let id = UUID()
        let file = AppPaths.file("\(PageHistoryStore.folder)/\(id.uuidString).json")
        var writes = 0
        Perf.attach { fact in
            if case .count(.fileSaved, let key, _, _) = fact, key == "\(id.uuidString).json" { writes += 1 }
        }
        defer {
            Perf.attach(nil)
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.appendingPathExtension("bak"))
        }

        let pages = PageHistoryStore()
        let first = PageHistory(engine: .chromium, url: "https://example.test/page-a", state: Data("a1".utf8), savedAt: Date())
        pages.save(first, for: id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        waitForPersistenceWrites()
        expect(writes == 1, "a new page address writes after the short delay (\(writes) writes)")
        expect(PageHistoryStore().load(id)?.url == "https://example.test/page-a", "the new page is on disk")

        // Same page saved again (scroll position): waits out the 20 s window instead of writing immediately.
        let scrolled = PageHistory(engine: .chromium, url: "https://example.test/page-a", state: Data("a2".utf8), savedAt: Date())
        pages.save(scrolled, for: id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        waitForPersistenceWrites()
        expect(writes == 1, "a same-page update waits for the 20 s window (\(writes) writes)")
        pages.flushAllAsync()
        waitForPersistenceWrites()
        expect(writes == 2 && PageHistoryStore().load(id)?.state == Data("a2".utf8), "flushAllAsync writes waiting same-page state")

        // A same-page update waiting out its 20 s window is superseded by a new address after the short delay.
        let scrolledAgain = PageHistory(engine: .chromium, url: "https://example.test/page-a", state: Data("a3".utf8), savedAt: Date())
        let navigated = PageHistory(engine: .chromium, url: "https://example.test/page-b", state: Data("b1".utf8), savedAt: Date())
        pages.save(scrolledAgain, for: id)
        pages.save(navigated, for: id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        waitForPersistenceWrites()
        expect(writes == 3 && PageHistoryStore().load(id)?.url == "https://example.test/page-b",
               "saving a new address supersedes a waiting same-page delay and writes after the short delay (\(writes))")

        let sameB = PageHistory(engine: .chromium, url: "https://example.test/page-b", state: Data("b2".utf8), savedAt: Date())
        pages.save(sameB, for: id)
        pages.flushAll()
        expect(writes == 4 && PageHistoryStore().load(id)?.state == Data("b2".utf8), "flushAll writes pending same-page state synchronously")
    }

    @MainActor
    private static func pageHistoryPrunePreservesLaunchAutoArchivedCase() async {
        let pages = PageHistoryStore()
        let now = Date()
        // More than PageHistory.reopenable (25) tabs auto-archived during launch: the pre-auto-archive sidebar
        // snapshot must keep every one of their Back lists while pruning truly removed tabs.
        let launchSidebarTabs = (0..<(PageHistory.reopenable + 5)).map { _ in UUID() }
        let staleID = UUID()
        defer {
            for id in launchSidebarTabs + [staleID] {
                let file = AppPaths.file("\(PageHistoryStore.folder)/\(id.uuidString).json")
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: file.appendingPathExtension("bak"))
            }
        }
        for (i, id) in launchSidebarTabs.enumerated() {
            pages.save(PageHistory(engine: .chromium, url: "https://launch-auto-archive.test/\(i)",
                                   state: Data("state-\(i)".utf8), savedAt: now), for: id, now: true)
        }
        pages.save(PageHistory(engine: .chromium, url: "https://stale.test/", state: Data("stale".utf8), savedAt: now),
                   for: staleID, now: true)

        // After launch auto-archive empties the sidebar and puts all 30 tabs in the archive, unioning the
        // pre-auto-archive sidebar snapshot preserves all 30 Back lists (not just archive.prefix(25)).
        let kept = PageHistory.kept(sidebarTabs: Set(launchSidebarTabs), archive: launchSidebarTabs)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pages.prune(keeping: kept) { continuation.resume() }
        }
        for id in launchSidebarTabs {
            expect(pages.load(id) != nil, "Back list preserved for launch auto-archived tab \(id)")
        }
        expect(pages.load(staleID) == nil, "stale removed tab's Back list is pruned")
        let staleFile = AppPaths.file("\(PageHistoryStore.folder)/\(staleID.uuidString).json")
        expect(!FileManager.default.fileExists(atPath: staleFile.path), "stale Back list file removed from disk")

        // A tab opened while the pruning runs isn't in `kept`: its list was saved after the pruning was asked for.
        let opened = UUID()
        let asked = Date()
        pages.save(PageHistory(engine: .chromium, url: "https://opened.test/", state: Data("opened".utf8), savedAt: now), for: opened, now: true)
        let folder = AppPaths.file(PageHistoryStore.folder)
        let openedFile = folder.appendingPathComponent("\(opened.uuidString).json")
        expect(FileManager.default.fileExists(atPath: openedFile.path), "the new tab's Back list is on disk")
        expect(!PageHistoryStore.prune(folder, keeping: kept, savedBefore: asked).contains(opened)
               && FileManager.default.fileExists(atPath: openedFile.path), "a Back list saved while pruning runs stays")
        expect(PageHistoryStore.prune(folder, keeping: kept, savedBefore: Date()).contains(opened)
               && !FileManager.default.fileExists(atPath: openedFile.path), "and goes at a later launch once its tab is gone")
    }

    @MainActor
    private static func reclaimMemoryNowCancelsDelayedReclaimCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        expect(!manager.reclaimMemoryNow(), "reclaimMemoryNow returns false without a live carrier")

        let tab = store.createTab(url: "https://example.com").id
        let rt = manager.ensureRuntime(for: tab)!
        manager.scheduleMemoryReclaim(after: 10)
        expect(manager.reclaimMemoryNow(), "reclaimMemoryNow finds a live carrier")
        let reclaimReplies = { rt.browser.replies.filter { $0.method == "Cra.reclaimMemory" } }
        expect(reclaimReplies().count == 1, "reclaimMemoryNow sends Cra.reclaimMemory immediately")
        expect(reclaimReplies().first?.params == "{\"pressure\":true}",
               "reclaimMemoryNow marks Cra.reclaimMemory as memory pressure")

        clock.advance(by: 20)
        expect(reclaimReplies().count == 1, "reclaimMemoryNow cancels the pending delayed reclaim")
        manager.closeAll()
    }

    @MainActor
    private static func discardReclaimsMemoryAndKeepsSparesCase() async {
        SparePages.shared.dropAll()
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        manager.protectedRecentTabs = 0
        manager.secondsSinceInput = { MemoryReclaim.quietInput + 5 }

        let a = store.createTab(url: "https://example.test/sleep-reclaim").id
        let b = store.createTab(url: "https://example.test/carrier").id
        manager.show(a, focus: false)
        let ra = manager.runtime(for: a)!
        clock.advance(by: SparePage.refillDelay)
        expect(SparePages.shared.allSpares.count == 1, "warm spare exists before tab sleep")

        manager.show(b, focus: false)
        let rb = manager.runtime(for: b)!
        clock.advance(by: 120)
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        ra.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        ra.browser.reply(to: "Runtime.evaluate", with: idleReply)
        await drainMainQueue()
        await finishSleep(ra.browser)

        expect(ra.discarded && ra.snapshot == nil, "discard marks tab discarded and clears thumbnail")
        expect(SparePages.shared.allSpares.count == 1, "normal tab discard keeps warm SparePages spare alive")

        let reclaimReplies = {
            [ra, rb].flatMap { $0.browser.replies.filter { $0.method == "Cra.reclaimMemory" } }
        }
        let reclaimBefore = reclaimReplies().count
        clock.advance(by: MemoryReclaim.settle)
        let afterReplies = reclaimReplies()
        expect(afterReplies.count == reclaimBefore + 1, "discard schedules Cra.reclaimMemory on a live carrier")
        expect(afterReplies.last?.params == "{}",
               "non-pressure post-discard Cra.reclaimMemory keeps empty params")

        manager.closeAll()
        SparePages.shared.dropAll()
    }

    // promise: #214
    /// A load end may come for the page a discard just ended (CEF sent one, #214). That page isn't there: the
    /// log says nothing, history gets no visit and no Web Store install starts. Loaded again on
    /// waking, it counts.
    @MainActor
    private static func discardedPageLoadCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let url = "https://example.test/discarded-load"
        let id = store.createTab(url: url).id
        let rt = manager.ensureRuntime(for: id)!
        rt.hiddenAt = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        rt.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        rt.browser.reply(to: "Runtime.evaluate", with: idleReply)
        await drainMainQueue()
        await finishSleep(rt.browser)
        let installs = ExtensionStore.shared.webStoreProfiles.count
        expect(rt.discarded, "the page is discarded")
        manager.browser(rt.browser, didFinishLoadingURL: url, title: "Discarded", statusCode: 200)
        expect(store.visits.isEmpty && ExtensionStore.shared.webStoreProfiles.count == installs,
               "a discarded page's load end is no visit and starts no Web Store install")
        manager.show(id, focus: false)
        manager.browser(rt.browser, didFinishLoadingURL: url, title: "Woken", statusCode: 200)
        expect(store.visits == [url] && ExtensionStore.shared.webStoreProfiles.count == installs + 1,
               "the page loaded again on waking is a visit")
        manager.closeAll()
    }

    // promise: #2070
    /// Following a link to another site keeps the page left on screen until the next one draws (#2070): the page's
    /// background is the colour the engine shows between them, and Cra's toolbar capture, which makes Chromium draw
    /// the new page at once, waits for its first contentful paint. An engine without the hold captures as before.
    @MainActor
    private static func crossSiteHandoverCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/light").id
        let rt = manager.ensureRuntime(for: id)!
        let browser = rt.browser
        func captures() -> Int { browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }
        func paintAsks() -> [Int] {
            browser.replies.indices.filter { browser.replies[$0].method == "Runtime.evaluate" && browser.replies[$0].params.contains("first-contentful-paint") }
        }
        func answerPaint(_ painted: Bool) {
            guard let index = paintAsks().first else { return }
            browser.replies.remove(at: index).completion(#"{"result":{"type":"boolean","value":\#(painted)}}"#, nil)
        }
        func wait(_ done: () -> Bool) async {
            for _ in 0..<200 {
                if done() { return }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        manager.browser(browser, didReportBackgroundColor: "#F2F2F2")
        expect(browser.handoverColor == nil, "an engine without the hold is given no colour")
        manager.show(id, focus: false)
        browser.setLoading(true)
        browser.setLoading(false)
        rt.snapshotWork?.cancel()
        expect(captures() == 1 && paintAsks().isEmpty, "an engine without the hold captures the toolbar at the load's end")
        browser.reply(to: "Page.captureScreenshot", with: nil)
        await drainMainQueue()

        browser.respondsTo = ["setHandoverColor:"]
        manager.browser(browser, didReportBackgroundColor: "#f2f2f2")
        expect(browser.handoverColor == "#F2F2F2", "the page's background is the colour between it and the next page")
        manager.browser(browser, didReportBackgroundColor: "")
        expect(browser.handoverColor == "#F2F2F2", "a new document that reports nothing yet keeps the page left's colour")
        browser.setLoading(true)
        browser.setLoading(false)
        rt.snapshotWork?.cancel()
        expect(captures() == 0 && paintAsks().count == 1, "the toolbar capture first asks whether the page has drawn")
        answerPaint(false)
        await wait { paintAsks().count == 1 }
        expect(captures() == 0 && paintAsks().count == 1, "a page that hasn't drawn isn't captured, and is asked again")
        answerPaint(true)
        await wait { captures() == 1 }
        expect(captures() == 1, "once the page has drawn, the toolbar is captured")
        manager.closeAll()
    }

    // promise: #237
    /// The blank document a discard leaves answers the load end's colour probes with white (#237:
    /// every discarded YouTube or GitHub tab saved #FFFFFF, a 2 MB sidebar.json write each, and
    /// woke with a white toolbar). The tab keeps the colours its page reported; woken, the page
    /// reports again.
    @MainActor
    private static func discardedPageColoursCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let id = store.createTab(url: "https://example.test/dark-site").id
        let rt = manager.ensureRuntime(for: id)!
        manager.browser(rt.browser, didReportThemeColor: "#212121")
        manager.browser(rt.browser, didReportBackgroundColor: "#0F0F0F")
        rt.hiddenAt = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        rt.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        rt.browser.reply(to: "Runtime.evaluate", with: idleReply)
        await drainMainQueue()
        await finishSleep(rt.browser)
        expect(rt.discarded, "the page is discarded")
        manager.browser(rt.browser, didReportThemeColor: "#FFFFFF")
        manager.browser(rt.browser, didReportBackgroundColor: "#FFFFFF")
        expect(store.item(id)?.tab?.themeColor == "#212121" && rt.themeColor == "#212121" && rt.backgroundColor == "#0F0F0F",
               "a discarded page's blank document doesn't replace the tab's colours")
        manager.show(id, focus: false)
        manager.browser(rt.browser, didReportThemeColor: "#303030")
        expect(store.item(id)?.tab?.themeColor == "#303030", "the page loaded again on waking reports its colour")
        manager.closeAll()
    }

    // promise: #214
    /// What the recorder says about tab sleeping (#214): a candidate passed over counts once per
    /// reason (the first that holds, TabSleepPolicy.hold), and a page refusing again after the
    /// back-off counts as a retry of the same page, not as another page.
    @MainActor
    private static func sleepCountsCase() async {
        var facts: [(PerfCounter, String)] = []
        Perf.attach { fact in if case .count(let c, let key, _, _) = fact { facts.append((c, key)) } }
        defer { Perf.attach(nil) }
        facts = []  // what earlier cases left in the recorder's start-up buffer
        func counted(_ c: PerfCounter) -> [String] { facts.filter { $0.0 == c }.map(\.1) }
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0

        let loadingID = store.createTab(url: "https://example.test/loading").id
        let loading = manager.ensureRuntime(for: loadingID)!
        loading.hiddenAt = Date.distantPast
        loading.browser.setLoading(true)
        for _ in 0..<3 { manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60)) }
        expect(counted(.sleepSkip) == ["loading"] && !loading.browser.replies.contains { $0.method == isolatedProbe },
               "a loading page passed over three times counts once, as loading")
        loading.browser.setLoading(false)
        loading.browser.hasDevTools = true
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        expect(counted(.sleepSkip) == ["loading", "devTools"], "a new reason counts again")
        loading.browser.hasDevTools = false
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        expect(loading.browser.replies.contains { $0.method == isolatedProbe }, "with nothing holding it the page is asked")
        loading.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"typed"}}"#)
        await drainMainQueue()
        for _ in 0..<2 {
            loading.sleepProbeAfter = Date.distantPast
            manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
            loading.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"typed"}}"#)
            await drainMainQueue()
        }
        expect(counted(.sleepRefusal) == ["typed"] && counted(.sleepRetry) == ["typed", "typed"],
               "one page refusing three times is one refusal and two retries")
        manager.closeAll()
    }

    // promise: #153
    /// "Force tabs out of memory after:" below Arc's 4 hours closes the 10 tabs used last too;
    /// 4 hours and more keep them (#153).
    @MainActor
    private static func shortTimerCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let id = store.createTab(url: "https://example.test/short").id
        let runtime = manager.ensureRuntime(for: id)!
        clock.advance(by: 9 * 3600)
        manager.sleepIdleTabs(.timer(.fourHours))
        manager.sleepIdleTabs(.timer(.eightHours))
        expect(!runtime.browser.replies.contains { $0.method == isolatedProbe }, "at 4 hours or more the tab used last stays")
        manager.sleepIdleTabs(.timer(.twoHours))
        expect(runtime.browser.replies.contains { $0.method == isolatedProbe }, "below 4 hours it is asked")
        manager.closeAll()
    }

    /// The window hears that a page begins to make sound, and then looks for clear windows over it
    /// (lookAtWindowsUsedThrough): only a page in sight counts, also with its video in Picture in Picture.
    @MainActor
    private static func soundStartsCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let video = store.createTab(url: "https://example.test/video").id
        let other = store.createTab(url: "https://example.test/other").id
        manager.show(video, focus: false)
        let page = manager.runtime(for: video)!.browser
        expect(!manager.hasSoundInSight, "a quiet page")
        page.isAudible = true
        manager.browser(page, didChangeAudible: true)
        expect(observer.soundStarts == 1 && manager.hasSoundInSight, "the window hears that the sound began")
        page.isInPictureInPicture = true
        expect(manager.hasSoundInSight && !manager.hasAutoPiPCandidate, "its video coming home from Picture in Picture still counts")
        page.isInPictureInPicture = false
        manager.show(other, focus: false)
        expect(!manager.hasSoundInSight, "a tab out of sight playing doesn't")
        page.isAudible = false
        manager.browser(page, didChangeAudible: false)
        expect(observer.soundStarts == 1, "going quiet is no start")
        manager.closeAll()
    }

    // promise: #153
    /// A page that played sound counts as in use: tab sleeping waits as long after it went quiet
    /// as after it went out of sight (#153).
    @MainActor
    private static func recentlyAudibleCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        manager.protectedRecentTabs = 0
        let id = store.createTab(url: "https://example.test/audible").id
        let runtime = manager.ensureRuntime(for: id)!
        clock.advance(by: 3600)
        manager.browser(runtime.browser, didChangeAudible: true)
        clock.advance(by: 120)
        manager.browser(runtime.browser, didChangeAudible: false)
        clock.advance(by: 14 * 60)
        manager.sleepIdleTabs(.timer(.fifteenMinutes))
        expect(!runtime.browser.replies.contains { $0.method == isolatedProbe }, "a page quiet for 14 minutes isn't asked at 15")
        clock.advance(by: 2 * 60)
        manager.sleepIdleTabs(.timer(.fifteenMinutes))
        expect(runtime.browser.replies.contains { $0.method == isolatedProbe }, "quiet for 16 minutes it is")
        manager.closeAll()
    }

    /// A tab's audible state, as its row's speaker reads it, holds 2 s after the page goes quiet, as Chrome's tab
    /// speaker does. The engine says a page's sound as it is, so a video of someone talking blinked the speaker
    /// on and off with every pause. A WebKit page holds its own 2 s and gets no more.
    @MainActor
    private static func speakerHoldsQuietGapsCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let observer = Observer()
        manager.delegate = observer
        let id = store.createTab(url: "https://example.test/talk").id
        let runtime = manager.ensureRuntime(for: id)!
        // A page of Chrome's framework, the engine that reports the media session.
        runtime.browser.reportsMediaSession = true
        // As the engine's bridge does it: its own state, then its delegate.
        func sound(_ rt: TabRuntime, _ on: Bool) {
            rt.browser.isAudible = on
            manager.browser(rt.browser, didChangeAudible: on)
        }
        sound(runtime, true)
        expect(runtime.isAudible, "a page making sound is audible")
        sound(runtime, false)
        expect(runtime.isAudible, "a page that goes quiet stays audible: its tab's speaker holds 2 s, it doesn't blink with every pause")
        clock.advance(by: 1.9)
        expect(runtime.isAudible, "and 1.9 s into the quiet")
        sound(runtime, true)
        clock.advance(by: 1)
        expect(runtime.isAudible, "sound coming back calls the wait off: playing on, it stays audible")
        sound(runtime, false)
        clock.advance(by: 1.9)
        expect(runtime.isAudible, "the 2 s count from when it last went quiet")
        observer.updatedTabs = []
        clock.advance(by: 0.2)
        expect(!runtime.isAudible && observer.updatedTabs == [id], "quiet for 2 s it no longer is, and the window hears of it")

        let player = store.createTab(url: "https://open.spotify.com/").id
        let webKit = manager.ensureRuntime(for: player)!
        expect(webKit.browser is WebKitBrowser, "a DRM service's tab opens in WebKit")
        sound(webKit, true)
        sound(webKit, false)
        expect(!webKit.isAudible, "a WebKit page says it is quiet after its own 2 s: the manager adds none")
        let cef = manager.ensureRuntime(for: store.createTab(url: "https://example.test/cef").id)!
        sound(cef, true)
        sound(cef, false)
        expect(!cef.isAudible, "as the bridge on CEF does")
        manager.closeAll()
    }

    /// A tab that goes quiet and is shown in another window within its 2 s still goes quiet 2 s after its page did.
    /// The window it left stops the wait (release), and nothing started it again where it arrived, so its speaker
    /// stayed on, and tab sleeping passed it over, until it played and stopped again (review of #962).
    @MainActor
    private static func speakerHoldMovesWithItsTabCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let source = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let destination = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let sourceObserver = Observer(), destinationObserver = Observer()
        source.delegate = sourceObserver
        destination.delegate = destinationObserver
        destination.takeRuntimeFromOtherWindow = { source.release($0) }
        source.takeRuntimeFromOtherWindow = { destination.release($0) }
        let id = store.createTab(url: "https://example.test/talk").id
        let runtime = source.ensureRuntime(for: id)!
        runtime.browser.reportsMediaSession = true
        // As the engine's bridge does it, to whichever window the page is in now.
        func sound(_ on: Bool) {
            runtime.browser.isAudible = on
            (runtime.browser.delegate as? BrowserManager)?.browser(runtime.browser, didChangeAudible: on)
        }
        sound(true)
        sound(false)
        clock.advance(by: 1)
        expect(destination.ensureRuntime(for: id) === runtime, "the page moves to the other window")
        expect(runtime.isAudible, "1 s into the quiet, shown in another window, it is still audible")
        sourceObserver.updatedTabs = []
        destinationObserver.updatedTabs = []
        clock.advance(by: 0.9)
        expect(runtime.isAudible, "and just under the 2 s since it went quiet")
        clock.advance(by: 0.2)
        expect(!runtime.isAudible, "a tab that went quiet and moved to another window loses its speaker 2 s after its page went quiet")
        expect(destinationObserver.updatedTabs == [id] && !sourceObserver.updatedTabs.contains(id),
               "the window it arrived in hears of it, once; the one it left does not")

        sound(true)
        sound(false)
        clock.advance(by: 1)
        expect(source.ensureRuntime(for: id) === runtime, "and moves back")
        clock.advance(by: 0.5)
        sound(true)
        clock.advance(by: 3)
        expect(runtime.isAudible, "sound coming back in the new window calls the rest of the wait off")
        sound(false)
        clock.advance(by: 1.9)
        expect(runtime.isAudible, "a later stop holds 2 s again")
        clock.advance(by: 0.2)
        expect(!runtime.isAudible, "and then goes quiet")
        source.closeAll()
        destination.closeAll()
    }

    /// A page that is playing as it becomes a tab (a Little Window made one, a page handed over by a window that
    /// closes) keeps its speaker through its first pause. Its new runtime's hold began empty, so the first pause
    /// had nothing to hold and the speaker went at once: the blink the 2 s are there to stop (review of #962).
    @MainActor
    private static func adoptedPlayingPageHoldsItsFirstPauseCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let origin = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let observer = Observer()
        manager.delegate = observer
        // A live page from elsewhere, already in the state its engine left it; this window heard none of it.
        func page(_ url: String, mediaSession: Bool, audible: Bool) -> (UUID, CraBrowser) {
            let id = store.createTab(url: url).id
            let browser = origin.ensureRuntime(for: id)!.browser
            _ = origin.release(id)
            browser.reportsMediaSession = mediaSession
            browser.isAudible = audible
            return (id, browser)
        }
        func sound(_ rt: TabRuntime, _ on: Bool) {
            rt.browser.isAudible = on
            manager.browser(rt.browser, didChangeAudible: on)
        }
        let (id, playing) = page("https://example.test/talk", mediaSession: true, audible: true)
        let runtime = manager.adopt(playing, for: id, from: "a Little Window's")
        expect(runtime.isAudible, "a page playing as it becomes a tab is audible")
        sound(runtime, false)
        expect(runtime.isAudible, "a page that was playing as it became a tab keeps its speaker through its first pause: 2 s, as any other")
        clock.advance(by: 1.9)
        expect(runtime.isAudible, "and 1.9 s into it")
        observer.updatedTabs = []
        clock.advance(by: 0.1)
        expect(!runtime.isAudible && observer.updatedTabs == [id], "quiet for 2 s it no longer is, and the window hears of it once")

        let (quietID, quiet) = page("https://example.test/quiet", mediaSession: true, audible: false)
        expect(!manager.adopt(quiet, for: quietID).isAudible, "a page that arrives quiet shows no speaker")
        let (cefID, cef) = page("https://example.test/cef", mediaSession: false, audible: true)
        let cefRuntime = manager.adopt(cef, for: cefID)
        sound(cefRuntime, false)
        expect(!cefRuntime.isAudible, "a page whose engine holds its own 2 s gets none added here")
        origin.closeAll()
        manager.closeAll()
    }

    // promise: #28
    /// A tab playing sound, Web Audio included (Chromium's own audible state, #28), is never put
    /// to sleep, however long it has been out of sight, and one that starts playing while it is
    /// being asked stays awake too.
    @MainActor
    private static func audiblePageStaysAwakeCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let id = store.createTab(url: "https://example.test/playing").id
        let runtime = manager.ensureRuntime(for: id)!
        runtime.hiddenAt = Date.distantPast
        runtime.browser.isAudible = true
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        manager.sleepIdleTabs(.memoryPressure(.warning))
        expect(!runtime.browser.replies.contains { $0.method == isolatedProbe } && !asleep(manager, id),
               "a page playing sound is never asked to sleep, on the timer or under memory pressure")
        manager.closeAll()
        await sleepCase("a page that starts playing while it is asked stays awake") { _, rt in rt.browser.isAudible = true }
    }

    // promise: #275
    /// Chromium suspends a video in a hidden tab without pausing it: `paused` stays false, nothing
    /// is heard, and Chromium says the tab is silent. Its page sleeps like any quiet one (#275: 35
    /// YouTube tabs refused as "playing" all night while none made a sound). The probe that runs
    /// here is the real one, on a page with such a video.
    @MainActor
    private static func suspendedMediaSleepsCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let id = store.createTab(url: "https://example.test/watch").id
        let runtime = manager.ensureRuntime(for: id)!
        runtime.hiddenAt = Date.distantPast
        runtime.browser.isAudible = false
        manager.sleepIdleTabs(.memoryPressure(.warning))
        let answer = runProbe(runtime.browser.lastIsolatedParams, media: "[{paused: false, ended: false, muted: false, volume: 1}]")
        runtime.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"\#(answer)"}}"#)
        await drainMainQueue()
        if runtime.browser.replies.contains(where: { $0.method == "Runtime.evaluate" }) {
            runtime.browser.reply(to: "Runtime.evaluate", with: idleReply)
            await drainMainQueue()
        }
        await finishSleep(runtime.browser)
        expect(asleep(manager, id) && runtime.sleepRefusal == nil, "a page whose suspended video makes no sound sleeps under memory pressure")
        manager.closeAll()
    }

    /// The isolated probe's expression, run in JavaScriptCore on a page with these media elements
    /// and nothing typed.
    private static func runProbe(_ params: String, media: String) -> String {
        let json = try! JSONSerialization.jsonObject(with: Data(params.utf8)) as! [String: Any]
        let context = JSContext()!
        context.evaluateScript("var window = {}; var location = {href: 'https://example.test/watch'}; "
            + "var document = {querySelectorAll: () => \(media)};")
        return context.evaluateScript(json["expression"] as? String)?.toString() ?? "no reply"
    }

    // promise: #275
    /// A pressure sweep whose pages all refuse says so once they have answered (#275: after a
    /// wake, twelve sweeps asked 3 pages each and the log had only their headers).
    @MainActor
    private static func sweepThatClosesNothingCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        var logged: [String] = []
        manager.sleepPassLogged = { logged += $0.lines }
        let runtimes = (0..<3).map { n in manager.ensureRuntime(for: store.createTab(url: "https://example.test/editor\(n)").id)! }
        for rt in runtimes { rt.hiddenAt = Date.distantPast }
        manager.sleepIdleTabs(.memoryPressure(.warning))
        for rt in runtimes {
            rt.browser.reply(to: isolatedProbe, with: #"{"result":{"type":"string","value":"typed"}}"#)
            await drainMainQueue()
        }
        await drainMainQueue()
        expect(logged == ["tab sleep for memory pressure closes nothing: 3 pages refused (typed 3)"],
               "a sweep whose 3 pages refused says why it closed nothing")
        manager.closeAll()
    }

    /// #38: an extension's chrome.tabs.update({active: true}) (SwitchyOmega's Options on its open
    /// settings tab) selects that Cra tab, and only while its page is the tab's live one.
    // promise: #38
    @MainActor
    private static func extensionTabActivationCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let options = store.createTab(url: "chrome-extension://abcdefghijklmnopabcdefghijklmnop/options.html").id
        let other = store.createTab(url: "https://example.test/other").id
        manager.show(options, focus: false)
        let page = manager.runtime(for: options)!.browser
        manager.show(other, focus: false)
        manager.browserRequestsActivation(page, byPage: false)
        expect(observer.activatedTabs == [options] && observer.activatedByPage == [false],
               "the extension's activation asks for its options tab, not the one in front")
        manager.unload(options)
        manager.browserRequestsActivation(page, byPage: false)
        expect(observer.activatedTabs == [options], "a page already closing selects nothing")
        manager.closeAll()
    }

    /// #310: Chromium's translate state reaches the page's runtime (Arc's button and popover read
    /// it there), Arc's toasts go to the window, and Show Original says where the page went back to.
    /// Cra.getTranslateState's languages survive the pushed states, which don't carry them.
    // promise: #310
    @MainActor
    private static func translationCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let id = store.createTab(url: "https://lenta.test/").id
        manager.show(id, focus: false)
        let rt = manager.runtime(for: id)!
        manager.browser(rt.browser, didChangeTranslateState: #"{"url":"https://lenta.test/","source":"ru","current":"ru","target":"en","available":true,"step":"offer"}"#)
        expect(rt.translation?.offersTranslation == true && observer.translationToasts.isEmpty,
               "Chromium's offer gives the page its translate button, with no toast")
        manager.refreshTranslation(id)
        rt.browser.reply(to: "Cra.getTranslateState", with: #"{"url":"https://lenta.test/","source":"ru","current":"ru","target":"en","available":true,"languages":["de","en","ru"]}"#)
        await drainMainQueue()
        manager.translatePage(id, to: "de")
        expect(rt.browser.lastParams == #"{"target":"de"}"#, "Choose Another Language translates to the one picked")
        rt.browser.reply(to: "Cra.translatePage", with: #"{"url":"https://lenta.test/","source":"ru","current":"ru","target":"en","available":true,"pending":true}"#)
        await drainMainQueue()
        manager.browser(rt.browser, didChangeTranslateState: #"{"url":"https://lenta.test/","source":"ru","current":"de","target":"en","available":true,"translated":true,"step":"translated"}"#)
        expect(observer.translationToasts == ["Translated to German"], "a finished translation gets Arc's toast")
        expect(rt.translation?.languages == ["de", "en", "ru"], "the languages outlive the pushed state")
        manager.revertTranslation(id)
        rt.browser.reply(to: "Cra.revertTranslation", with: #"{"url":"https://lenta.test/","source":"ru","current":"ru","target":"en","available":true}"#)
        await drainMainQueue()
        expect(observer.translationToasts.last == "Translated back to Russian" && rt.translation?.translated == false,
               "Show Original goes back to the page's language, with Arc's toast")
        manager.browser(rt.browser, didChangeTranslateState: "{}")
        expect(rt.translation?.offersTranslation == true, "a page with no translate client's empty state changes nothing")
        manager.closeAll()
    }

    /// Developer Tools' own shortcut typed in undocked DevTools closes them (#2414): their window is known as DevTools'.
    // promise: #2414
    @MainActor
    private static func undockedDevToolsWindowCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/undocked").id
        manager.show(id, focus: false)
        let undocked = NSWindow(), other = NSWindow()
        expect(!manager.isDevToolsWindow(undocked), "a tab without DevTools has no DevTools window")
        manager.runtime(for: id)!.browser.devToolsWindow = undocked
        expect(manager.isDevToolsWindow(undocked) && !manager.isDevToolsWindow(other), "only the window its DevTools are in")
    }

    /// ⌥⌘I pressed again while Chromium is still closing DevTools opens them once they are gone,
    /// instead of closing them a second time. Console and Network switch panels on open DevTools.
    // promise: #138
    @MainActor
    private static func devToolsCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/devtools").id
        manager.show(id, focus: false)
        let browser = manager.runtime(for: id)!.browser
        manager.runDevTools(.toggle)
        manager.browser(browser, didCreateDevToolsView: NSView())
        manager.runDevTools(.toggle)
        manager.runDevTools(.console)
        expect(browser.devToolsRequests == ["show", "close"], "a press while DevTools close asks CEF for nothing yet")
        manager.browserDidCloseDevTools(browser)
        expect(browser.devToolsRequests == ["show", "close", "show"] && browser.devToolsAction == "console",
               "once CEF reports them closed, the press opens them again, on the Console (#88)")
        manager.browser(browser, didCreateDevToolsView: NSView())
        manager.runDevTools(.inspect)
        expect(browser.devToolsRequests.last == "show" && manager.runtime(for: id)!.devTools.state == .open
               && browser.devToolsAction == "inspect", "Inspect Element on open DevTools keeps them open and arms the picker")
        manager.browser(browser, devToolsShowsPanel: "console")
        manager.runDevTools(.network)
        expect(browser.devToolsRequests.last == "apply network" && manager.runtime(for: id)!.devTools.state == .open,
               "Network on the Console switches the open frontend to Network (#138)")
        manager.browser(browser, devToolsShowsPanel: "network")
        manager.runDevTools(.network)
        expect(browser.devToolsRequests.last == "close" && browser.devToolsAction == nil, "Network on the Network panel closes them")
        manager.closeAll()
    }

    // promise: #776
    /// The developer bar's Network and Inspect on closed DevTools (#88), and the keys: the engine opens them, the
    /// frontend switches to Network or arms the picker once it says its first panel, and DevTools take the keys
    /// then, and whenever a command keeps them shown (DevToolsFrontendCalls).
    @MainActor
    private static func devToolsFrontendCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let id = store.createTab(url: "https://example.test/devtools").id
        manager.show(id, focus: false)
        let browser = manager.runtime(for: id)!.browser
        manager.runDevTools(.network)
        manager.browser(browser, didCreateDevToolsView: NSView())
        expect(browser.devToolsRequests == ["show"] && browser.devToolsScripts.isEmpty && observer.devToolsKeys.isEmpty,
               "Network opens DevTools and waits for the frontend")
        manager.browser(browser, devToolsShowsPanel: "elements")
        expect(browser.devToolsScripts == ["InspectorFrontendAPI.showPanel('network')"] && observer.devToolsKeys == [id],
               "once it says its first panel, it switches to Network and takes the keys")
        manager.browser(browser, devToolsShowsPanel: "network")
        expect(browser.devToolsScripts.count == 1 && observer.devToolsKeys == [id], "the switch it reports asks nothing more")
        manager.runDevTools(.console)
        expect(browser.devToolsScripts.last == "InspectorFrontendAPI.showPanel('console')" && observer.devToolsKeys == [id, id],
               "Console on open DevTools switches at once, with the keys")
        manager.runDevTools(.toggle)
        manager.browserDidCloseDevTools(browser)
        manager.runDevTools(.inspect)
        expect(browser.devToolsAction == "elements", "Inspect on closed DevTools opens them on Elements")
        manager.browser(browser, didCreateDevToolsView: NSView())
        manager.browser(browser, devToolsShowsPanel: "elements")
        expect(browser.devToolsScripts.last == DevToolsFrontendCalls.armPicker && observer.devToolsKeys.count == 3,
               "and arms the picker once the frontend is up")
        manager.closeAll()
    }

    // promise: #778
    /// The element picker letting go after a pick (the frontend's bringToFront, or the picker's action turning off)
    /// gives DevTools the keys back from the page the pick clicked.
    @MainActor
    private static func devToolsPickerKeysCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let id = store.createTab(url: "https://example.test/devtools").id
        manager.show(id, focus: false)
        let browser = manager.runtime(for: id)!.browser
        manager.runDevTools(.inspect)
        manager.browser(browser, didCreateDevToolsView: NSView())
        manager.browser(browser, devToolsShowsPanel: "elements")
        let before = observer.devToolsKeys
        manager.browserDevToolsWantsKeys(browser)
        expect(observer.devToolsKeys == before + [id], "the frontend asking for the keys gets them")
        manager.closeAll()
    }

    // promise: #32
    /// The page's own onbeforeunload, asked in its world after the isolated probe, keeps it awake.
    @MainActor
    private static func beforeUnloadCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0  // one page alone; the 10 most recent are kept (recentTabsCase)
        let id = store.createTab(url: "https://example.test/editor").id
        let runtime = manager.ensureRuntime(for: id)!
        runtime.hiddenAt = Date.distantPast
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        runtime.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        runtime.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"beforeunload"}}"#)
        await drainMainQueue()
        expect(manager.runtime(for: id) != nil, "a page with its own onbeforeunload stays awake")
        manager.closeAll()
    }

    // promise: #303
    /// Pausing hides music notes before the speaker's recently-audible hold expires.
    @MainActor
    private static func musicNotesPauseWithinHoldCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://music.youtube.com/watch?v=test").id
        let runtime = manager.ensureRuntime(for: id)!
        runtime.browser.isAudible = true
        runtime.soundPlaying = true

        manager.browser(runtime.browser, didChangeSoundPlaying: false)
        expect(!runtime.soundPlaying && runtime.browser.isAudible,
               "music notes stop on pause while the speaker is still recently audible")
        manager.browser(runtime.browser, didChangeSoundPlaying: true)
        expect(runtime.soundPlaying, "music notes resume within the audible hold without a player card")

        manager.unload(id)
        let replacement = manager.ensureRuntime(for: id)!
        manager.browser(runtime.browser, didChangeSoundPlaying: true)
        expect(!replacement.soundPlaying, "a retired page's sound cannot start the replacement's notes")
        manager.closeAll()
    }

    /// Discussion #761: with the island player chosen, a card's page is asked what plays (its media session and
    /// media element, in PageScript's world), the answer lands on the card with the time it was read, it is
    /// asked again every 2 s while a card shows, and skipping moves the page's media. Arc's cards ask nothing by default.
    @MainActor
    private static func nowPlayingIslandReadsMediaCase() async {
        let store = SidebarStore()
        let clock = ManualScheduler()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/music").id, b = store.createTab(url: "https://example.test/b").id
        let ra = manager.ensureRuntime(for: a)!
        _ = manager.ensureRuntime(for: b)
        let mediaScript = "navigator.mediaSession ? navigator.mediaSession.metadata"
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeAudible: true)
        manager.show(b, focus: false)
        manager.performNowPlaying(a, .refreshMedia)
        expect(!ra.browser.lastIsolatedParams.contains(mediaScript), "Arc's cards ignore the media session by default")

        store.settings.nowPlayingStyle = .island
        manager.performNowPlaying(a, .refreshMedia)
        expect(ra.browser.lastIsolatedParams.contains(mediaScript), "the island asks the card's page what plays")
        let media = #"{"title":"Slow Tides","artist":"Harbour Lights","album":"","artwork":[],"position":12,"duration":120,"rate":1,"paused":false}"#
        let answer = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": media]]), encoding: .utf8)!
        // The controls' read and the media read are both waiting; the media read is the newest.
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") {
            ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: answer)
        }
        await drainMainQueue()
        let read = np.entries.first { $0.id == a }
        expect(read?.media?.title == "Slow Tides" && read?.media?.artist == "Harbour Lights", "the answer lands on the card")
        expect(read?.clock?.position(at: clock.now.timeIntervalSinceReferenceDate + 3) == 15, "the card's time moves on from the read")

        clock.advance(by: 2)
        expect(ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "the island reads again 2 s later while the card shows")
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") { ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil) }

        manager.performNowPlaying(a, .skip(15))
        expect(ra.browser.lastIsolatedParams.contains("(15.0, null)"), "skipping moves the page's media 15 s on")
        manager.performNowPlaying(a, .seek(42))
        expect(ra.browser.lastIsolatedParams.contains("(0.0, 42.0)"), "the progress bar puts it at 42 s")
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") { ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil) }

        store.settings.nowPlayingStyle = .arc
        await drainMainQueue() // Finish both seeks' refreshes before requesting the compact cover.
        let before = ra.browser.lastIsolatedParams
        clock.advance(by: 4)
        manager.performNowPlaying(a, .refreshMedia)
        expect(ra.browser.lastIsolatedParams == before, "back on Arc's cards, nothing is read")

        store.settings.nowPlayingArtworkGradient = true
        manager.performNowPlaying(a, .refreshMedia)
        expect(ra.browser.lastIsolatedParams == before, "folded Arc cards still ask for nothing")
        _ = np.compactArtwork.show([a])
        manager.performNowPlaying(a, .refreshMedia)
        expect(ra.browser.lastIsolatedParams.contains(mediaScript), "the expanded card asks for artwork")
        let world = "\(PageScript.world):Runtime.evaluate"
        let cover = #"{"artwork":[{"src":"cover.png"}]}"#
        let reply = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": cover]]), encoding: .utf8)!
        while ra.browser.hasPending(world) { ra.browser.reply(to: world, with: reply) }
        await drainMainQueue()
        expect(np.compactArtwork.urls[a] == "cover.png", "the visible card receives its artwork")
        expect(np.entries.first { $0.id == a }?.mediaReadAt == read?.mediaReadAt, "reading a cover leaves the playback clock alone")
        // The controls also use this world, so count only requests for the media session.
        func reads() -> Int { ra.browser.isolatedParams.filter { $0.contains(mediaScript) }.count }
        let initial = reads()
        clock.advance(by: 2)
        expect(reads() == initial + 1, "expanded cards poll for cover changes")
        _ = np.compactArtwork.show([])
        while ra.browser.hasPending(world) { ra.browser.reply(to: world, with: reply) }
        await drainMainQueue()
        clock.advance(by: 2)
        expect(np.compactArtwork.urls[a] == nil && reads() == initial + 1, "folding drops the late reply and stops polling")
        manager.closeAll()
    }

    @MainActor
    private static func nowPlayingIslandPausesWhileHiddenOrOccludedCase() async {
        let store = SidebarStore()
        let clock = ManualScheduler()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/music").id
        let b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        _ = manager.ensureRuntime(for: b)
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeAudible: true)
        manager.show(b, focus: false)
        store.settings.nowPlayingStyle = .island
        manager.performNowPlaying(a, .refreshMedia)
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") {
            ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil)
        }
        await drainMainQueue()

        // App hidden pauses the 2 s media poll.
        NotificationCenter.default.post(name: NSApplication.didHideNotification, object: NSApp)
        clock.advance(by: 6)
        expect(!ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "island media poll pauses while app is hidden")

        // Unhiding refreshes immediately and resumes the 2 s timer.
        NotificationCenter.default.post(name: NSApplication.willUnhideNotification, object: NSApp)
        expect(ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "unhiding refreshes island media immediately")
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") {
            ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil)
        }
        await drainMainQueue()
        clock.advance(by: 2)
        expect(ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "2 s island poll runs again after unhide")
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") {
            ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil)
        }
        await drainMainQueue()

        // Window occlusion also pauses the 2 s poll and resumes on visibility.
        manager.windowOcclusionChanged(occluded: true)
        clock.advance(by: 6)
        expect(!ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "island media poll pauses while window is occluded")
        manager.windowOcclusionChanged(occluded: false)
        expect(ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "becoming visible refreshes island media immediately")
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") {
            ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil)
        }
        await drainMainQueue()
        clock.advance(by: 2)
        expect(ra.browser.hasPending("\(PageScript.world):Runtime.evaluate"), "2 s island poll runs again after window becomes visible")
        while ra.browser.hasPending("\(PageScript.world):Runtime.evaluate") {
            ra.browser.reply(to: "\(PageScript.world):Runtime.evaluate", with: nil)
        }
        await drainMainQueue()
        manager.closeAll()
    }

    /// A compact card needs only colours. Switching to the artwork player for the same track also needs a thumbnail.
    @MainActor
    private static func playerArtworkCacheCase() async {
        let browser = CraBrowser(frame: .zero, url: nil, delegate: nil, incognito: false, profilePath: nil)
        let png = try! Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/Pages/icon-orange.png"))
        let cover = "data:image/png;base64," + png.base64EncodedString()
        let cache = NowPlayingArtwork()
        func loadCover(paletteOnly: Bool) async -> NowPlayingArtwork.Picture? {
            cache.load(cover, through: browser, paletteOnly: paletteOnly)
            for _ in 0..<100 {
                if let picture = cache.picture(cover), paletteOnly || picture.image != nil { return picture }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return nil
        }

        let compact = await loadCover(paletteOnly: true)
        expect(compact?.palette.width == 2 && compact?.palette.height == 2 && compact?.image == nil,
               "a compact card keeps the cover's palette without retaining a thumbnail")

        let island = await loadCover(paletteOnly: false)
        expect(island?.image?.size == NSSize(width: 32, height: 32),
               "a palette-only cache entry does not hide the cover when switching to the artwork player")
    }

    // promise: #1007
    @MainActor
    private static func visibleVideoPlaybackCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let left = store.createTab(url: "https://example.test/left").id
        let right = store.createTab(url: "https://example.test/right").id
        manager.show([left, right], focused: left, focus: false)
        let a = manager.runtime(for: left)!.browser, b = manager.runtime(for: right)!.browser
        func videoReply(_ page: CraBrowser) -> (String?, String?) -> Void {
            // The harness records every isolated expression and its callback in the same order.
            // Other page features also leave a watch pending after a load.
            guard let index = page.isolatedParams.lastIndex(where: { $0.contains("__craVideo") }) else {
                expect(false, "the visible page watches playback after it loads")
                return { _, _ in }
            }
            return page.replies.filter { $0.method.hasSuffix(":Runtime.evaluate") }[index].completion
        }
        let playing = #"{"result":{"type":"string","value":"playing"}}"#
        let idle = #"{"result":{"type":"string","value":"idle"}}"#
        @MainActor final class Changes { var values: [Bool] = [] }
        let changes = Changes()
        let token = NotificationCenter.default.addObserver(forName: BrowserManager.visibleVideoPlaybackDidChange,
                                                            object: manager, queue: nil) { _ in
            MainActor.assumeIsolated { changes.values.append(manager.isShowingPlayingVideo) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        expect(!manager.isShowingPlayingVideo, "a newly shown page has no playing video")
        for page in [a, b] {
            manager.browser(page, didFinishLoadingURL: page.currentURL, title: "Page", statusCode: 200)
        }
        videoReply(b)(playing, nil)
        await drainMainQueue()
        expect(manager.isShowingPlayingVideo, "video in the unfocused split pane protects the window")
        videoReply(a)(playing, nil)
        await drainMainQueue()
        manager.show([left], focused: left, focus: false, autoPictureInPicture: false)
        expect(changes.values == [true], "a second player and hiding the first leave the window playing")
        videoReply(a)(idle, nil)
        await drainMainQueue()
        expect(!manager.isShowingPlayingVideo, "a video in a hidden tab does not protect the window")
        manager.show([right], focused: right, focus: false, autoPictureInPicture: false)
        expect(manager.isShowingPlayingVideo, "showing the playing tab protects the window again")
        let oldDocument = videoReply(b)
        manager.browser(b, didChangeCommittedLoad: true)
        oldDocument(playing, nil)
        await drainMainQueue()
        expect(changes.values == [true, false, true, false] && !manager.isShowingPlayingVideo,
               "navigation clears playback and a late answer from the old document cannot restore it")
        manager.closeAll()
    }

    // promise: #33
    /// The sidebar player lists pages that played sound, keeps paused ones, hides the one on
    /// screen, and drops a page that navigates while quiet or closes.
    @MainActor
    private static func nowPlayingCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/a").id, b = store.createTab(url: "https://example.test/b").id
        let ra = manager.ensureRuntime(for: a)!, rb = manager.ensureRuntime(for: b)!
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeAudible: true)
        expect(np.entries.map(\.id) == [a] && np.entries[0].playing, "a page that starts playing gets a card")
        manager.show(a, focus: false)
        expect(np.shown.isEmpty, "the card of the page on screen is hidden")
        manager.show(b, focus: false)
        expect(np.shown.map(\.id) == [a], "leaving the page shows its card")
        ra.browser.isAudible = false
        manager.browser(ra.browser, didChangeAudible: false)
        expect(np.entries.first?.playing == false, "a paused page keeps its card, marked paused")
        rb.browser.isAudible = true
        manager.browser(rb.browser, didChangeAudible: true)
        expect(np.entries.map(\.id) == [a, b], "cards stack oldest first")
        ra.browser.navigate(to: "https://example.test/elsewhere")
        expect(np.entries.map(\.id) == [b], "a quiet page that navigates leaves the player")
        rb.browser.navigate(to: "https://example.test/next-track")
        expect(np.entries.map(\.id) == [b], "a playing page that navigates (a playlist) keeps its card")
        manager.unload(b)
        expect(np.entries.isEmpty, "closing the page removes its card")
        manager.closeAll()
    }

    // promise: #275
    /// A card follows its page through a sleep (#275): a discarded page leaves the player, as a
    /// closed one does, and on waking the Mac a card reads the tab's sound again, so one Chromium
    /// stopped hearing in the night doesn't stay on "playing".
    @MainActor
    private static func nowPlayingAfterSleepCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.protectedRecentTabs = 0
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/a").id, b = store.createTab(url: "https://example.test/b").id
        let ra = manager.ensureRuntime(for: a)!, rb = manager.ensureRuntime(for: b)!
        for rt in [ra, rb] {
            rt.browser.isAudible = true
            manager.browser(rt.browser, didChangeAudible: true)
        }
        ra.browser.isAudible = false
        manager.browser(ra.browser, didChangeAudible: false)
        ra.audibleAt = Date.distantPast
        ra.hiddenAt = Date.distantPast
        ra.browser.replies.removeAll()  // the card's media-controls questions
        manager.sleepIdleTabs(TabSleepPolicy(hiddenFor: 60))
        ra.browser.reply(to: isolatedProbe, with: idleReply)
        await drainMainQueue()
        ra.browser.reply(to: "Runtime.evaluate", with: idleReply)
        await drainMainQueue()
        await finishSleep(ra.browser)
        expect(ra.discarded && np.entries.map(\.id) == [b], "a discarded page leaves the player")
        rb.browser.isAudible = false
        manager.systemDidWake()
        expect(np.entries.map(\.id) == [b] && np.entries[0].playing == false,
               "after a wake, a card whose tab no longer sounds reads paused")
        manager.closeAll()
    }

    /// Paused from the sidebar's card, then played again on the page within the 2 s the engine
    /// holds a quiet tab audible: the tab never went quiet, so only its sound starting tells the
    /// card. Before, the card stayed on paused while the page played (Chromium and WebKit, 7 Nov 2026).
    @MainActor
    private static func nowPlayingResumeWithinHoldCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://music.example.test/").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!, rb = manager.ensureRuntime(for: b)!
        manager.show(b, focus: false)
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        manager.browser(ra.browser, didChangeAudible: true)
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"actions":["play","pause"],"pictureInPicture":false}"#)
        await drainMainQueue()
        ra.browser.replies.removeAll()
        manager.performNowPlaying(a, .togglePlayback)
        ra.browser.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"string","value":"playing"}}"#)
        await drainMainQueue()
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(np.entries.first?.playing == false, "paused from the card, the card shows paused")
        manager.browser(ra.browser, didChangeSoundPlaying: false)
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        expect(np.entries.first?.playing == true, "the page playing again within the hold shows on the card")
        manager.browser(rb.browser, didChangeSoundPlaying: true)
        expect(np.entries.map(\.id) == [a], "sound alone doesn't make a card: the held audible state does")
        manager.closeAll()
    }

    // promise: #411
    /// A notification ding (a sound under 5 s) or Web Audio alone makes no player card (#411):
    /// Arc's player follows Chromium's media session, which Chrome's media controls only offer
    /// once it is controllable. Media that starts in the same tab, even within the ding's 2 s
    /// hold, gets its card.
    @MainActor
    private static func nowPlayingSkipsUncontrollableSoundCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://chat.example.test/").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        manager.show(b, focus: false)
        ra.browser.hasUncontrollableSound = true
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        manager.browser(ra.browser, didChangeAudible: true)
        expect(np.entries.isEmpty, "a notification ding makes no card")
        manager.browser(ra.browser, didChangeSoundPlaying: false)
        ra.browser.hasUncontrollableSound = false
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        expect(np.entries.map(\.id) == [a] && np.entries.first?.playing == true,
               "a video that starts within the ding's hold gets its card")
        manager.closeAll()
    }

    // promise: #411
    /// On Chrome's framework the sidebar player follows the page's media session, as Arc's (#411):
    /// a track that ends leaves 2.5 s later, a pause keeps its card, a next track within the wait
    /// keeps it, and a ding or Web Audio sound (its speaker shows) neither plays a paused card nor
    /// makes one.
    @MainActor
    private static func nowPlayingFollowsMediaSessionCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://music.example.test/").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        manager.show(b, focus: false)
        ra.browser.reportsMediaSession = true
        let card = { np.entries.first { $0.id == a } }

        // A ding or Web Audio: the speaker, no card.
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        manager.browser(ra.browser, didChangeAudible: true)
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: false)
        expect(np.entries.isEmpty, "a ding makes no card")
        manager.browser(ra.browser, didChangeMediaSessionState: .inactive, controllable: false)
        manager.browser(ra.browser, didChangeSoundPlaying: false)
        manager.browser(ra.browser, didChangeAudible: false)

        // A track plays, then pauses for longer than any hold.
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: true)
        expect(card()?.playing == true, "media playing makes a playing card")
        manager.browser(ra.browser, didChangeMediaSessionState: .suspended, controllable: true)
        clock.advance(by: 60)
        expect(card()?.playing == false, "a paused track keeps its card, paused")

        // A ding in the paused tab: the speaker shows it, the card stays paused.
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        manager.browser(ra.browser, didChangeAudible: true)
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: false)
        expect(card()?.playing == false, "a ding doesn't play a paused card")
        manager.browser(ra.browser, didChangeMediaSessionState: .inactive, controllable: false)
        manager.browser(ra.browser, didChangeSoundPlaying: false)
        manager.browser(ra.browser, didChangeAudible: false)
        clock.advance(by: 10)
        expect(card()?.playing == false, "the ding's session ending leaves the paused card")

        // Played again, then the track ends; the next one starts within the wait.
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: true)
        manager.browser(ra.browser, didChangeMediaSessionState: .inactive, controllable: false)
        clock.advance(by: 1)
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: true)
        clock.advance(by: 5)
        expect(card()?.playing == true, "a next track within the wait keeps the card; the old wait can't remove it")

        // The last track ends, a ding plays within the wait: the card goes all the same.
        manager.browser(ra.browser, didChangeMediaSessionState: .inactive, controllable: false)
        clock.advance(by: 1)
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: false)
        expect(card() != nil, "the card waits before it goes")
        clock.advance(by: 2)
        expect(card() == nil, "a track that ended leaves the player 2.5 s later, a ding or not")
        manager.browser(ra.browser, didChangeMediaSessionState: .inactive, controllable: false)
        expect(np.entries.isEmpty, "the ding's end makes no card")
        manager.closeAll()
    }

    // promise: #33
    /// The sidebar player (#33) has no card for a tab whose video is in Picture in Picture; the
    /// card comes back when the video leaves it.
    @MainActor
    private static func nowPlayingSkipsPictureInPictureCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/video").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        manager.show(b, focus: false)
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeAudible: true)
        expect(np.shown.map(\.id) == [a], "a tab playing out of sight has a card")
        ra.browser.isInPictureInPicture = true
        manager.browser(ra.browser, didChangePictureInPicture: true)
        expect(np.shown.isEmpty && np.entries.map(\.id) == [a], "its video in Picture in Picture: no card")
        ra.browser.isInPictureInPicture = false
        manager.browser(ra.browser, didChangePictureInPicture: false)
        expect(np.shown.map(\.id) == [a], "back from Picture in Picture, the card is back")
        manager.closeAll()
    }

    /// The player's Picture in Picture button asks the off-screen page through the protocol, as a
    /// user gesture; only a page with no video of its own (a player in an iframe) gets the
    /// context menu's request. The gesture goes only to a page that has a video: a first look runs
    /// without one, since a gesture also lets the page open pop-ups for a few seconds (#357).
    @MainActor
    private static func nowPlayingPictureInPictureCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.nowPlaying = NowPlaying()
        let a = store.createTab(url: "https://example.test/video").id
        let ra = manager.ensureRuntime(for: a)!
        for (answer, fallback, label) in [("ok", 0, "a page that entered Picture in Picture"),
                                          ("NotAllowedError: denied", 0, "a page that refused"),
                                          ("none", 1, "a page with no video of its own")] {
            let before = ra.browser.pictureInPictureRequests
            manager.performNowPlaying(a, .pictureInPicture)
            expect(ra.browser.lastParams.contains(#""userGesture":false"#), "the first look at the page runs with no user gesture")
            if answer == "none" {
                ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
                await drainMainQueue()
                expect(ra.browser.lastParams.contains(#""userGesture":false"#), "a page with no video gets no user gesture")
            } else {
                ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"video"}}"#)
                await drainMainQueue()
                expect(ra.browser.lastParams.contains(#""userGesture":true"#), "the player's request runs as a user gesture")
                ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"\#(answer)"}}"#)
                await drainMainQueue()
            }
            expect(ra.browser.pictureInPictureRequests - before == fallback,
                   "\(label) \(fallback == 1 ? "falls back to" : "does not also get") the page request")
        }
        manager.closeAll()
    }

    /// The page's videos (JavaScript object literals) as the look in these Runtime.evaluate params
    /// finds them: "video" when there is one to ask, "none" otherwise.
    private static func runLook(_ params: String, videos: String) -> String {
        let json = try! JSONSerialization.jsonObject(with: Data(params.utf8)) as! [String: Any]
        let context = JSContext()!
        context.evaluateScript("var document = {pictureInPictureElement: null, querySelectorAll: () => \(videos)};")
        return context.evaluateScript(json["expression"] as? String)?.toString() ?? "no reply"
    }

    /// A service in WebKit whose player made its video with `disablePictureInPicture`, as Netflix's
    /// does: the sidebar player's Picture in Picture button found no video and did nothing, and a
    /// WebKit page has no engine request to fall back on (#585). The user's ask takes the video, and
    /// so does leaving its tab. A Chromium page's opted-out video is taken the same way, as in Arc (#2320).
    // promise: #585
    @MainActor
    private static func webKitPictureInPictureCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.nowPlaying = NowPlaying()
        let service = store.createTab(url: "https://www.netflix.com/watch/1").id, plain = store.createTab(url: "https://example.test/video").id
        let webKit = manager.ensureRuntime(for: service)!.browser, chromium = manager.ensureRuntime(for: plain)!.browser
        expect(webKit is WebKitBrowser && !(chromium is WebKitBrowser), "the service's page is WebKit's, the other Chromium's")
        let film = "[{disablePictureInPicture: true, readyState: 4, paused: false, ended: false, muted: false, volume: 1, videoWidth: 1920, "
            + "getBoundingClientRect: () => ({width: 1280, height: 720})}]"

        manager.performNowPlaying(service, .pictureInPicture)
        expect(runLook(webKit.lastParams, videos: film) == "video", "the player's button finds a WebKit page's video whose player opted out")
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"video"}}"#)
        await drainMainQueue()
        expect(webKit.lastParams.contains(#""userGesture":true"#) && webKit.lastParams.contains("webkitSetPresentationMode"),
               "and asks it, with WebKit's own presentation mode behind the standard request")
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"ok"}}"#)
        await drainMainQueue()

        manager.performNowPlaying(service, .pictureInPicture)
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
        await drainMainQueue()
        expect(webKit.pictureInPictureRequests == 1, "a WebKit page whose look finds no video goes on to the tab's own request (WebKit's toggle)")
        manager.performNowPlaying(service, .pictureInPicture)
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"video"}}"#)
        await drainMainQueue()
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"NotAllowedError: no gesture"}}"#)
        await drainMainQueue()
        expect(webKit.pictureInPictureRequests == 2, "and so does one that turns the page's request down")

        manager.performNowPlaying(plain, .pictureInPicture)
        expect(runLook(chromium.lastParams, videos: film) == "video", "the player's button finds a Chromium page's video whose player opted out")
        expect(runLook(chromium.lastParams, videos: "[]") == "none", "and none on a page without a video")
        chromium.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
        await drainMainQueue()
        expect(chromium.pictureInPictureRequests == 1, "a Chromium page with no video of its own still gets the request in its frames")

        store.settings.autoPictureInPicture = true
        manager.show(service, focus: false)
        manager.show(plain, focus: false)
        expect(webKit.lastParams.contains("})(true, false)") && runLook(webKit.lastParams, videos: film) == "video",
               "leaving the tab finds the WebKit page's video whose player opted out")
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"video"}}"#)
        await drainMainQueue()
        expect(webKit.lastParams.contains("})(true, true)") && webKit.lastParams.contains(#""userGesture":true"#), "and asks it for Picture in Picture")
        webKit.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"ok"}}"#)
        await drainMainQueue()
        manager.show(plain, focus: false)
        manager.show(service, focus: false)
        expect(runLook(chromium.lastParams, videos: film) == "video", "leaving a Chromium tab finds its video whose player opted out")
        chromium.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
        await drainMainQueue()
        store.settings.autoPictureInPicture = false
        manager.closeAll()
    }

    /// A WebKit page's video is in the system's Picture in Picture window. Its back-to-tab button
    /// did nothing, because WebKit asks for the page to be shown first and its tab stayed hidden.
    /// WebKit says when the button is pressed, and the tab is selected as Back to Tab on Cra's own
    /// window selects a Chromium page's (#585). WebKit moves the video itself.
    // promise: #585
    @MainActor
    private static func webKitPictureInPictureBackToTabCase() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let service = store.createTab(url: "https://www.netflix.com/watch/1").id, other = store.createTab(url: "https://example.test/other").id
        let webKit = manager.ensureRuntime(for: service)!.browser
        manager.show(service, focus: false)
        manager.show(other, focus: false)
        webKit.isInPictureInPicture = true
        manager.browser(webKit, didChangePictureInPicture: true)
        let before = store.selections
        (manager as WebKitPageDelegate).webKitPageReturnsFromPictureInPicture(webKit)
        expect(store.selections == before + [service], "the system window's back to tab selects the WebKit page's tab")
        expect(webKit.isInPictureInPicture, "and leaves moving the video to WebKit, which is doing it")
        manager.closeAll()
    }

    /// While the system's window grows back into the page, the floating sidebar goes over it: from the back-to-tab press
    /// until the page has its video again, or at most PictureInPictureReturn.longest when it never says so (#1844).
    // promise: #1844
    @MainActor
    private static func webKitPictureInPictureReturnLiftCase() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        var calls: [Bool] = []
        manager.pictureInPictureReturning = { calls.append($0) }
        let service = store.createTab(url: "https://www.netflix.com/watch/2").id, other = store.createTab(url: "https://example.test/other").id
        let webKit = manager.ensureRuntime(for: service)!.browser
        manager.show(service, focus: false)
        manager.show(other, focus: false)
        webKit.isInPictureInPicture = true
        manager.browser(webKit, didChangePictureInPicture: true)
        expect(calls.isEmpty, "going into Picture in Picture lifts nothing")
        (manager as WebKitPageDelegate).webKitPageReturnsFromPictureInPicture(webKit)
        expect(calls == [true], "the back-to-tab press lifts the floating sidebar")
        webKit.isInPictureInPicture = false
        manager.browser(webKit, didChangePictureInPicture: false)
        expect(calls == [true, false], "the video home puts it back")
        clock.advance(by: PictureInPictureReturn.longest + 0.1)
        expect(calls == [true, false], "and the time limit of that return does nothing more")

        webKit.isInPictureInPicture = true
        manager.browser(webKit, didChangePictureInPicture: true)
        manager.show(other, focus: false)
        calls = []
        (manager as WebKitPageDelegate).webKitPageReturnsFromPictureInPicture(webKit)
        clock.advance(by: PictureInPictureReturn.longest + 0.1)
        expect(calls == [true, false], "a page that never says its video is home puts it back after the time limit")
        manager.closeAll()
    }

    /// Leaving a video tab (Arc's automatic Picture in Picture) asks the page through the protocol as
    /// a user gesture, for an audible playing video only. The key press the page path lends the page
    /// raced the tab going hidden, so PiP sometimes never opened (X report, 2 Nov 2026). Only a page
    /// with such a video gets the gesture: leaving any tab handed one out, and with it the right to
    /// open pop-ups for a few seconds (#357).
    // promise: #357
    @MainActor
    private static func leaveVideoTabPictureInPictureCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let a = store.createTab(url: "https://example.test/video").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        store.settings.autoPictureInPicture = true
        manager.show(a, focus: false)
        for (answer, fallback, label) in [("ok", 0, "a page that entered Picture in Picture"),
                                          ("none", 1, "a page with no video of its own"),
                                          (nil, 1, "a page whose answer was lost")] as [(String?, Int, String)] {
            let before = ra.browser.automaticPictureInPictureRequests
            manager.show(b, focus: false)
            expect(!ra.browser.replies.contains { $0.method == "Cra.autoPictureInPicture" }, "a page that isn't capturing goes straight to the video request")
            expect(ra.browser.lastParams.contains(#""userGesture":false"#), "leaving a tab looks for a video with no user gesture")
            expect(ra.browser.lastParams.contains("})(true, false)"), "leaving a video tab takes only an audible, playing video")
            if answer == "ok" {
                ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"video"}}"#)
                await drainMainQueue()
                expect(ra.browser.lastParams.contains(#""userGesture":true"#), "a page with such a video is asked as a user gesture")
                expect(ra.browser.lastParams.contains("})(true, true)"), "and asked for Picture in Picture")
            }
            let reply = answer.map { #"{"result":{"type":"string","value":"\#($0)"}}"# }
            ra.browser.reply(to: "Runtime.evaluate", with: reply)
            await drainMainQueue()
            if answer != "ok" {
                expect(ra.browser.lastParams.contains(#""userGesture":false"#), "\(label) gets no user gesture")
            }
            expect(ra.browser.automaticPictureInPictureRequests - before == fallback,
                   "\(label) \(fallback == 1 ? "falls back to" : "does not also get") the page request")
            manager.show(a, focus: false)
        }
        store.settings.autoPictureInPicture = false
        manager.show(b, focus: false)
        expect(!ra.browser.replies.contains { $0.method.hasSuffix("Runtime.evaluate") }, "with the setting off, leaving the tab asks nothing")
        manager.closeAll()
    }

    /// A tab whose Picture in Picture window closed without Chromium saying so (Hotstar's next episode, #2210) still
    /// says it's in Picture in Picture. Left again, it asked for nothing, ever: now, with no window up once the window
    /// had time to come, it leaves Picture in Picture and asks again. With the window up, or just entered, it doesn't.
    // promise: #2210
    @MainActor
    private static func lostPictureInPictureWindowCase() {
        let store = SidebarStore()
        let clock = ManualScheduler()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let a = store.createTab(url: "https://example.test/video").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        store.settings.autoPictureInPicture = true
        manager.show(a, focus: false)
        func inPictureInPicture(_ active: Bool) {
            ra.browser.isInPictureInPicture = active
            manager.browser(ra.browser, didChangePictureInPicture: active)
        }
        /// Whether leaving the tab looked for its video, and back on the tab after.
        func leavingAsks() -> Bool {
            let before = ra.browser.replies.filter { $0.method == "Runtime.evaluate" }.count
            manager.show(b, focus: false)
            let asked = ra.browser.replies.filter { $0.method == "Runtime.evaluate" }.count > before
            manager.show(a, focus: false)
            return asked
        }

        inPictureInPicture(true)
        PictureInPictureChrome.shared.windowUp = true
        clock.advance(by: AutoPictureInPictureMoment.windowGrace)
        expect(!leavingAsks() && ra.browser.isInPictureInPicture, "a video in its window stays there, and leaving asks nothing")

        PictureInPictureChrome.shared.windowUp = false
        inPictureInPicture(false)
        inPictureInPicture(true)
        expect(!leavingAsks() && ra.browser.isInPictureInPicture, "just entered, its window may still be on its way")

        clock.advance(by: AutoPictureInPictureMoment.windowGrace)
        expect(leavingAsks(), "its window gone unheard, leaving the tab looks for the video again")
        expect(!ra.browser.isInPictureInPicture, "and the tab no longer says it's in Picture in Picture")

        // cra://debug?pipLoseWindow=1 puts a tab in that state for the scenario.
        inPictureInPicture(true)
        let exits = ra.browser.pictureInPictureExits
        manager.debugLosePictureInPictureWindow()
        expect(ra.browser.pictureInPictureExits == exits + 1 && ra.browser.delegate == nil, "the video leaves its window unheard")
        clock.advance(by: 1)
        expect(ra.browser.isInPictureInPicture && ra.browser.delegate === manager,
               "and the tab still says it's in Picture in Picture, with Cra listening again")
        manager.closeAll()
    }

    /// Back on a tab Cra asked for its video on leaving, the video comes out of Picture in Picture even when Cra
    /// never heard the window open (#1061: YouTube stayed on "Playing in picture-in-picture" after a few switches).
    /// Once the tab is in front the page is asked, through a guarded evaluation, what it has in Picture in Picture;
    /// "out" is logged and every frame gets the exit. A tab left again before the page answers is left alone, and
    /// a tab Cra never asked isn't asked on the way back.
    // promise: #1061
    @MainActor
    private static func returnTakesBackUnheardPictureInPictureCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let a = store.createTab(url: "https://example.test/video").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!, rb = manager.ensureRuntime(for: b)!
        store.settings.autoPictureInPicture = true
        manager.show(a, focus: false)
        await drainMainQueue()
        let world = "\(PageScript.world):Runtime.evaluate"
        rb.browser.guardedEvaluations.removeAll()

        // Left: Cra asks for the video. The window opens, but Cra never hears it.
        manager.show(b, focus: false)
        expect(ra.browser.automaticPictureInPictureRequests == 0 && ra.browser.hasPending("Runtime.evaluate"),
               "leaving the tab looks for its video")
        let exits = ra.browser.pictureInPictureExits
        manager.show(a, focus: false)
        expect(ra.browser.pictureInPictureExits == exits && ra.browser.guardedEvaluations.isEmpty,
               "the page is asked only once the switch back has finished")
        await drainMainQueue()
        expect(ra.browser.guardedEvaluations.count == 1, "back in front, the page is asked what it has in Picture in Picture")
        expect(ra.browser.guardedEvaluations.removeFirst()(), "the tab is in front, so the question goes")
        expect(ra.browser.hasPending(world) && ra.browser.lastIsolatedParams.contains("exitPictureInPicture"),
               "the page's own world checks for a video in Picture in Picture and lets it go")
        ra.browser.reply(to: world, with: #"{"result":{"type":"string","value":"out"}}"#)
        await drainMainQueue()
        expect(ra.browser.pictureInPictureExits == exits + 1, "a video Cra never heard enter Picture in Picture comes home")

        // Left and back again, then left once more before the page is asked: the video stays in its window.
        manager.show(b, focus: false)
        manager.show(a, focus: false)
        await drainMainQueue()
        manager.show(b, focus: false)
        expect(ra.browser.guardedEvaluations.count == 1 && !ra.browser.guardedEvaluations.removeFirst()(),
               "a tab out of sight again by the time the page is asked isn't asked")
        await drainMainQueue()
        expect(ra.browser.pictureInPictureExits == exits + 1, "and its video stays in Picture in Picture")

        // A tab Cra didn't ask on leaving (the setting off) isn't asked on the way back.
        store.settings.autoPictureInPicture = false
        manager.show(a, focus: false)
        await drainMainQueue()
        ra.browser.guardedEvaluations.removeAll()   // the return from the leave above, which did ask
        manager.show(b, focus: false)
        manager.show(a, focus: false)
        await drainMainQueue()
        expect(ra.browser.guardedEvaluations.isEmpty, "a tab Cra didn't ask on leaving isn't asked on the way back")

        // cra://debug?pipForget=1 forgets a window Cra heard open, as if it never had (the scenario's way in).
        ra.browser.isInPictureInPicture = true
        manager.browser(ra.browser, didChangePictureInPicture: true)
        manager.debugForgetPictureInPicture()
        expect(manager.nowPlaying?.pictureInPicture.contains(a) != true, "forgetting drops the player's Picture in Picture mark")
        manager.closeAll()
    }

    /// The Site Control Center's Automatic Picture-In-Picture switch is per site (GitHub #326): a tab
    /// on a site turned off goes out of sight without Picture in Picture, and a tab on another site
    /// still opens it.
    // promise: #326
    @MainActor
    private static func pictureInPicturePerSiteCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let music = store.createTab(url: "https://music.example.test/song").id, video = store.createTab(url: "https://video.example.test/film").id
        let other = store.createTab(url: "https://example.test/other").id
        let rm = manager.ensureRuntime(for: music)!, rv = manager.ensureRuntime(for: video)!
        store.settings.autoPictureInPicture = true
        store.settings.autoPictureInPictureOff = ["music.example.test"]
        manager.show(music, focus: false)
        manager.show(other, focus: false)
        expect(!rm.browser.replies.contains { $0.method == "Runtime.evaluate" }, "a site turned off isn't asked for Picture in Picture")
        manager.show(video, focus: false)
        manager.show(other, focus: false)
        expect(rv.browser.replies.contains { $0.method == "Runtime.evaluate" }, "another site still is")
        manager.closeAll()
    }

    /// ⌥Return in the command bar (or Add Split View) on a pinned video tab: the split's Today copy takes over the
    /// pinned tab's live page, so one video plays, in the split, and nothing opens in Picture in Picture (Arc; X
    /// report, 4 Nov 2026). The copy loaded the page anew and the pinned tab's page slept until #1113 (Discord,
    /// 2 Dec 2026), which lost its history, sessionStorage and a sign-in held there. A plain tab switch still opens it.
    // promise: #1113
    @MainActor
    private static func splitCopySleepsPinnedTabCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        store.settings.autoPictureInPicture = true
        let pinned = store.createTab(url: "https://example.test/video").id
        let rp = manager.ensureRuntime(for: pinned)!
        manager.show(pinned, focus: false)
        var split = TestItem(id: UUID(), tab: nil, isSplit: true)
        var copy = store.createTab(url: "https://example.test/video")
        copy.tab?.activeTabBeforeCreationID = pinned
        copy.parentID = split.id
        store.items[copy.id] = copy
        let empty = store.createTab(url: "").id
        store.items[empty]?.parentID = split.id
        split.children = [copy.id, empty]
        store.items[split.id] = split
        manager.show([copy.id, empty], focused: empty, focus: false)
        expect(!rp.browser.replies.contains { $0.method == "Runtime.evaluate" }, "the pinned tab's video doesn't open in Picture in Picture")
        expect(manager.runtime(for: copy.id)?.browser === rp.browser, "the split's copy shows the pinned tab's own page, not a new one")
        expect(manager.runtime(for: pinned) == nil, "the pinned tab is left without a page")
        expect(!rp.browser.replies.contains { $0.method == "Cra.discard" }, "the page the copy took isn't put to sleep")
        await drainMainQueue()
        expect(manager.sleptTabs.contains(pinned), "the pinned tab is asleep, its page loads again when selected")

        // A video tab left for another tab (not its copy) still opens Picture in Picture.
        let video = store.createTab(url: "https://example.test/video2").id
        let rv = manager.ensureRuntime(for: video)!
        manager.show(video, focus: false)
        manager.show(copy.id, focus: false)
        expect(rv.browser.replies.contains { $0.method.hasSuffix("Runtime.evaluate") }, "leaving another video tab still asks for Picture in Picture")
        expect(!rv.browser.replies.contains { $0.method == "Cra.discard" }, "and doesn't put it to sleep")
        manager.closeAll()
    }

    // promise: #1044
    @MainActor
    private static func agentCallFocusCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: ManualScheduler())
        defer { manager.closeAll() }
        let call = store.createTab(url: "https://meet.example.test/call").id
        let other = store.createTab(url: "https://example.test/other").id
        manager.show(call, focus: false)
        let page = manager.runtime(for: call)!.browser
        let focus = "Emulation.setFocusEmulationEnabled", automatic = "Cra.autoPictureInPicture"
        let off = #"{"enabled":false}"#, on = #"{"enabled":true}"#
        let focusCommands = { page.replies.filter { $0.method == focus }.map(\.params) }
        page.agentFocus.attached = true
        page.isCapturingMedia = true
        store.settings.autoPictureInPicture = true
        store.settings.autoPictureInPictureOff = ["meet.example.test"]
        manager.show(other, focus: false)
        expect(focusCommands().isEmpty && !page.hasPending(automatic), "a site with automatic PiP off keeps agent focus")
        store.settings.autoPictureInPictureOff = []
        manager.show(call, focus: false)
        manager.show(other, focus: false)
        manager.show(call, focus: false)
        manager.show(other, focus: false)
        expect(focusCommands() == [off, on, off], "each eligible tab switch releases focus before the call opens; returning restores it")
        let refused = #"{"asked":false,"pictureInPicture":false,"chromeSetting":"block"}"#
        page.reply(to: automatic, with: refused)
        await drainMainQueue()
        expect(focusCommands() == [off, on, off] && !page.hasPending("Runtime.evaluate"),
               "the first refusal cannot refocus the next hidden call or request its fallback video")
        page.reply(to: automatic, with: refused)
        await drainMainQueue()
        expect(focusCommands() == [off, on, off, on] && page.hasPending("Runtime.evaluate"),
               "when Chrome declines the current call window, agent focus returns and the normal video fallback runs")

        page.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
        await drainMainQueue()
        manager.show(call, focus: false)
        let alreadyOpen = #"{"asked":false,"pictureInPicture":true}"#
        let opened = #"{"asked":true,"pictureInPicture":false}"#
        let shown = #"{"tab":"shown"}"#
        for (firstOpened, latestAnswersFirst) in [(false, false), (true, false), (true, true)] {
            manager.show(other, focus: false)
            let firstReply = page.replies.remove(at: page.replies.firstIndex { $0.method == automatic }!).completion
            manager.show(call, focus: false)
            manager.show(other, focus: false)
            if !latestAnswersFirst { firstReply(firstOpened ? opened : alreadyOpen, nil) }
            page.reply(to: automatic, with: alreadyOpen)
            if latestAnswersFirst { firstReply(opened, nil) }
            await drainMainQueue()
            expect(!page.hasPending(automatic), "while the user is away, the call keeps its open window")
            manager.show(call, focus: false)
            let commands = page.replies.filter { $0.method == automatic }.map(\.params)
            expect(commands == (firstOpened ? [shown] : []),
                   "returning closes the window an earlier leave opened, and leaves a manual window alone")
            if firstOpened { page.reply(to: automatic, with: "{}") }
        }
    }

    // promise: #1044
    @MainActor
    private static func agentFocusAcrossWindowsCase() {
        let store = SidebarStore()
        let from = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let to = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { from.closeAll(); to.closeAll() }
        let call = store.createTab(url: "https://meet.example.test/call").id
        let other = store.createTab(url: "https://example.test/other").id
        from.show(call, focus: false)
        let page = from.runtime(for: call)!.browser
        let attachment = page.agentFocus
        attachment.attached = true
        page.isCapturingMedia = true
        store.settings.autoPictureInPicture = true
        _ = from.release(call)
        to.adopt(page, for: call)
        to.show(call, focus: false)
        to.show(other, focus: false)
        let focusCommands = { page.replies.filter { $0.method == "Emulation.setFocusEmulationEnabled" }.map(\.params) }
        expect(focusCommands() == [#"{"enabled":false}"#], "the same attached page releases agent focus in its new window")
        attachment.attached = false
        to.show(call, focus: false)
        expect(focusCommands() == [#"{"enabled":false}"#], "a client detached during the transfer cannot re-enable focus")
    }

    /// Meet opens its automatic Picture in Picture window only from a hidden page: a call left by a tab or space switch is
    /// asked (Chrome's `enterpictureinpicture`, through `Cra.autoPictureInPicture`) only once its page is out of sight.
    /// Asked before, it heard the ask while it still said visible, and a switch to a space with another profile's page on
    /// screen opened no window (Brady Sewall's exports, 0.1.66 and 0.1.67).
    // promise: #1044
    @MainActor
    private static func callAskedOnceHiddenCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: ManualScheduler())
        defer { manager.closeAll() }
        let call = store.createTab(url: "https://meet.example.test/call").id
        let other = store.createTab(url: "https://example.test/other").id
        store.settings.autoPictureInPicture = true
        manager.show(call, focus: false)
        let page = manager.runtime(for: call)!.browser
        page.isCapturingMedia = true
        manager.show(other, focus: false)
        expect(page.hiddenWhenAskedForCall == [true], "the call is asked once its page is hidden: \(page.hiddenWhenAskedForCall)")
        manager.show(call, focus: false)
        manager.show([], focused: nil, focus: false)
        expect(page.hiddenWhenAskedForCall == [true, true], "a switch to a space with nothing on screen too: \(page.hiddenWhenAskedForCall)")
    }

    /// A call (Google Meet with "Automatic picture-in-picture" on) registers its own
    /// `enterpictureinpicture` media session handler, which opens a Document Picture in Picture
    /// window of the call. Leaving its tab while it uses the camera or microphone, or its window
    /// going out of sight, drives Chrome's automatic Picture in Picture (`Cra.autoPictureInPicture`),
    /// as Chrome's tab strip and Arc do; coming back has Chrome close the window (GitHub #198).
    /// A page Chrome doesn't ask gets the video request.
    // promise: #198
    @MainActor
    private static func callPictureInPictureCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let a = store.createTab(url: "https://meet.example.test/abc").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        store.settings.autoPictureInPicture = true
        ra.browser.isCapturingMedia = true
        manager.show(a, focus: false)
        let asked = #"{"asked":true,"pictureInPicture":false}"#, notAsked = #"{"asked":false,"pictureInPicture":false}"#
        let hidden = #"{"tab":"hidden"}"#, shown = #"{"tab":"shown"}"#
        let evaluations = { ra.browser.replies.filter { $0.method == "Runtime.evaluate" }.count }
        let calls = { ra.browser.replies.filter { $0.method == "Cra.autoPictureInPicture" }.count }
        let settle = { while ra.browser.replies.contains(where: { $0.method == "Cra.autoPictureInPicture" }) {
            ra.browser.reply(to: "Cra.autoPictureInPicture", with: "{}") } }

        manager.show(b, focus: false)
        expect(calls() == 1 && ra.browser.lastParams == hidden, "leaving a call's tab drives Chrome's automatic Picture in Picture")
        ra.browser.reply(to: "Cra.autoPictureInPicture", with: asked)
        await drainMainQueue()
        expect(evaluations() == 0 && ra.browser.automaticPictureInPictureRequests == 0, "the page was asked: no video request too")
        clock.advance(by: 30)
        manager.show(a, focus: false)
        expect(calls() == 1 && ra.browser.lastParams == shown, "back on the call's tab, Chrome closes its window")
        settle()
        clock.advance(by: 2)
        expect(calls() == 0, "once: the window was up long before")
        manager.show(b, focus: false)
        manager.show(a, focus: false)
        expect(calls() == 1 && ra.browser.lastParams == hidden, "coming back again closes nothing: the window it opened is gone")
        ra.browser.reply(to: "Cra.autoPictureInPicture", with: asked)
        await drainMainQueue()
        expect(calls() == 1 && ra.browser.lastParams == shown, "back before Chromium answered: the window is closed")
        settle()
        clock.advance(by: 1)
        expect(calls() == 1 && ra.browser.lastParams == shown, "and again a second later, in case it was still opening")
        settle()

        // A Picture in Picture window this page already has stays when the user comes back.
        manager.show(b, focus: false)
        ra.browser.reply(to: "Cra.autoPictureInPicture", with: #"{"asked":false,"pictureInPicture":true}"#)
        await drainMainQueue()
        manager.show(a, focus: false)
        expect(calls() == 0 && evaluations() == 0 && ra.browser.automaticPictureInPictureRequests == 0, "a Picture in Picture already open is left alone")

        // A page Chrome doesn't ask (no handler, no permission), or a Chromium without the method,
        // gets the video request.
        for reply in [notAsked, nil] {
            manager.show(b, focus: false)
            if let reply { ra.browser.reply(to: "Cra.autoPictureInPicture", with: reply) } else { ra.browser.fail("Cra.autoPictureInPicture", with: "not found") }
            await drainMainQueue()
            expect(evaluations() == 1 && ra.browser.lastParams.contains("})(true, false)"), "leaving its tab falls back to the video request")
            ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
            await drainMainQueue()
            manager.show(a, focus: false)
        }

        // The window going out of sight: a silent call is asked through Chrome, and never gets the
        // video request, which would send the page the activation key.
        manager.windowVisibilityChanged(covered: true)
        ra.browser.reply(to: "Cra.autoPictureInPicture", with: notAsked)
        await drainMainQueue()
        expect(evaluations() == 0, "a silent call Chrome didn't ask gets no video request on an app switch")
        manager.windowVisibilityChanged(covered: false)
        manager.windowVisibilityChanged(covered: true)
        ra.browser.reply(to: "Cra.autoPictureInPicture", with: asked)
        await drainMainQueue()
        clock.advance(by: 30)
        manager.windowVisibilityChanged(covered: false)
        expect(calls() == 1 && ra.browser.lastParams == shown, "the window back in sight closes the call's window")
        settle()

        ra.browser.isCapturingMedia = false
        manager.show(b, focus: false)
        expect(calls() == 0, "a page not using the camera or microphone isn't driven through Chrome")
        manager.closeAll()
    }

    // promise: #33
    /// The sidebar player in a Chromium tab: Chromium runs the page's media session handlers
    /// (`Cra.mediaSession`, like Arc's media actions) and reports which it has, however early the
    /// page registered them; a page without a play/pause handler has its media elements played or
    /// paused.
    @MainActor
    private static func playerMediaSessionCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://music.example.test/").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        manager.show(b, focus: false)
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeAudible: true)
        expect(ra.browser.replies.contains { $0.method == "Cra.mediaSession" } && ra.browser.lastParams == "{}",
               "a page that starts playing is asked which media session actions it has")
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"actions":["play","pause","nexttrack"],"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(np.entries.first?.hasNext == true && np.entries.first?.hasPrevious == false, "the card offers the track buttons the page answers")
        ra.browser.replies.removeAll()

        manager.performNowPlaying(a, .next)
        expect(ra.browser.lastParams == #"{"action":"nexttrack"}"#, "next track runs the page's handler")
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(!ra.browser.replies.contains { $0.method == "cra:Runtime.evaluate" }, "and nothing else")

        manager.performNowPlaying(a, .togglePlayback)
        expect(ra.browser.lastIsolatedParams.contains(#"(\"state\")"#), "play/pause first reads whether the page plays")
        ra.browser.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"string","value":"playing"}}"#)
        await drainMainQueue()
        expect(ra.browser.lastParams == #"{"action":"pause"}"#, "a playing page is paused through its handler")
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(np.entries.first?.playing == false && ra.browser.replies.isEmpty, "the card shows it paused")

        manager.performNowPlaying(a, .togglePlayback)
        ra.browser.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"string","value":"paused"}}"#)
        await drainMainQueue()
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"handled":false,"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(ra.browser.lastIsolatedParams.contains(#"(\"play\")"#), "without a handler the page's media elements play")
        ra.browser.reply(to: "cra:Runtime.evaluate", with: #"{"result":{"type":"string","value":"playing"}}"#)
        await drainMainQueue()
        expect(np.entries.first?.playing == true, "the card shows it playing")
        manager.closeAll()
    }

    // promise: #1054
    /// A tab in a call (Google Meet) gets a card in the sidebar player with the call's microphone and camera,
    /// as Arc's (#1054): the capture makes it, though a call's sound makes no music card; it reads the call from
    /// Chromium's media session (`Cra.mediaSession`), again when the engine says the call changed; its buttons
    /// run the page's own handlers, and the card goes when the call ends.
    @MainActor
    private static func playerCallCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://meet.example.test/abc-defg-hij").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        manager.show(b, focus: false)
        ra.browser.reportsMediaSession = true
        let call = #"{"actions":["togglemicrophone","togglecamera","hangup"],"pictureInPicture":false,"microphone":"on","camera":"on"}"#
        let both = PlayerCall(microphoneOn: true, cameraOn: true, canToggleMicrophone: true, canToggleCamera: true)

        // The call's sound (WebRTC) is no controllable media session: no music card.
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: false)
        expect(np.entries.isEmpty, "a call's sound alone makes no card")
        ra.browser.isCapturingMedia = true
        manager.browser(ra.browser, didChangeMediaCapture: true)
        expect(np.entries.map(\.id) == [a], "the capture makes the call's card")
        ra.browser.reply(to: "Cra.mediaSession", with: call)
        await drainMainQueue()
        expect(np.entries.first?.call == both, "with the call's microphone and camera, both on")
        ra.browser.replies.removeAll()

        manager.performNowPlaying(a, .call(.microphone))
        expect(ra.browser.lastParams == #"{"action":"togglemicrophone"}"#, "the microphone button runs the page's own handler")
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(ra.browser.lastParams == "{}", "and the card reads the call again")
        ra.browser.reply(to: "Cra.mediaSession", with: call.replacingOccurrences(of: #""microphone":"on""#, with: #""microphone":"off""#))
        await drainMainQueue()
        expect(np.entries.first?.call?.microphoneOn == false, "the card shows the microphone muted, as the page says")
        ra.browser.replies.removeAll()

        // Turned off in the page itself (Meet's own button): the engine says the call changed.
        manager.browserDidChangeMediaSessionCall(ra.browser)
        expect(ra.browser.lastParams == "{}", "a change of the call reads it again")
        ra.browser.reply(to: "Cra.mediaSession", with: call.replacingOccurrences(of: #""camera":"on""#, with: #""camera":"off""#))
        await drainMainQueue()
        expect(np.entries.first?.call == PlayerCall(microphoneOn: true, cameraOn: false, canToggleMicrophone: true, canToggleCamera: true),
               "the card follows the page")
        ra.browser.replies.removeAll()

        manager.performNowPlaying(a, .call(.camera))
        expect(ra.browser.lastParams == #"{"action":"togglecamera"}"#, "the camera button runs the page's handler")
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        ra.browser.replies.removeAll()

        // A session ending under the call doesn't take its card.
        manager.browser(ra.browser, didChangeMediaSessionState: .inactive, controllable: false)
        expect(np.entries.map(\.id) == [a], "the call keeps its card")

        // The call ends: its card goes.
        ra.browser.isCapturingMedia = false
        manager.browser(ra.browser, didChangeMediaCapture: false)
        expect(np.entries.isEmpty, "the call's card leaves with the call")

        // Music that played before the call keeps its card after it, as a music card.
        manager.browser(ra.browser, didChangeMediaSessionState: .active, controllable: true)
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"actions":["play","pause"],"pictureInPicture":false}"#)
        await drainMainQueue()
        ra.browser.isCapturingMedia = true
        manager.browser(ra.browser, didChangeMediaCapture: true)
        ra.browser.reply(to: "Cra.mediaSession", with: #"{"actions":["play","pause"],"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(np.entries.first?.call == PlayerCall(canToggleMicrophone: false, canToggleCamera: false),
               "a capture without call handlers shows both buttons, dimmed")
        ra.browser.isCapturingMedia = false
        manager.browser(ra.browser, didChangeMediaCapture: false)
        expect(np.entries.map(\.id) == [a] && np.entries.first?.call == nil, "the music card stays, a music card again")
        ra.browser.replies.removeAll()

        // A tab with no card: a call change has nothing to read.
        let c = store.createTab(url: "https://meet.example.test/other").id
        let rc = manager.ensureRuntime(for: c)!
        manager.show(b, focus: false)
        manager.browserDidChangeMediaSessionCall(rc.browser)
        expect(!rc.browser.replies.contains { $0.method == "Cra.mediaSession" }, "no card, nothing read")
        manager.closeAll()
    }

    // promise: #1188
    /// Pause on the card of a page that plays outside the document (#1188): Spotify (a WebKit page)
    /// and SoundCloud play from an element they never add to it, and set no media session state, so
    /// the playing card decides and Pause pauses. Before, the page read as paused and Pause played
    /// it again. A page whose media session says it is paused is played, whatever the card shows.
    @MainActor
    private static func playerPausesOutsideDocumentCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let spotify = store.createTab(url: "https://open.spotify.com/").id
        let cloud = store.createTab(url: "https://soundcloud.example.test/").id
        let other = store.createTab(url: "https://example.test/other").id
        manager.show(other, focus: false)
        let rs = manager.ensureRuntime(for: spotify)!, rc = manager.ensureRuntime(for: cloud)!
        expect(rs.browser is WebKitBrowser && !(rc.browser is WebKitBrowser), "Spotify plays in WebKit, the other page in Chromium")
        let world = "\(PageScript.world):Runtime.evaluate", state = "navigator.mediaSession.playbackState"
        func answer(_ s: String) -> String { #"{"result":{"type":"string","value":"\#(s)"}}"# }
        for rt in [rs, rc] {
            rt.browser.isAudible = true
            manager.browser(rt.browser, didChangeSoundPlaying: true)
            manager.browser(rt.browser, didChangeAudible: true)
            while rt.browser.hasPending("Cra.mediaSession") {
                rt.browser.reply(to: "Cra.mediaSession", with: #"{"actions":["play","pause","nexttrack"],"pictureInPicture":false}"#)
            }
            while rt.browser.hasPending(world) { rt.browser.reply(to: world, with: nil) }
        }
        await drainMainQueue()
        expect(np.entries.map(\.id) == [spotify, cloud] && np.entries.allSatisfy(\.playing), "both cards play")
        rs.browser.replies.removeAll()
        rc.browser.replies.removeAll()

        manager.performNowPlaying(spotify, .togglePlayback)
        expect(rs.browser.lastIsolatedParams.contains(state), "Pause first reads the WebKit page's session and elements")
        rs.browser.reply(to: world, with: answer("none paused"))
        await drainMainQueue()
        expect(rs.browser.lastIsolatedParams.contains(#"(\"pause\")"#), "a page with only a paused clip in it is paused, through its handler")
        rs.browser.reply(to: world, with: answer("paused"))
        await drainMainQueue()
        expect(np.entries.first { $0.id == spotify }?.playing == false, "the Spotify card shows paused")

        manager.performNowPlaying(spotify, .togglePlayback)
        rs.browser.reply(to: world, with: answer("none paused"))
        await drainMainQueue()
        expect(rs.browser.lastIsolatedParams.contains(#"(\"play\")"#), "pressed again, it plays")
        rs.browser.reply(to: world, with: answer("playing"))
        await drainMainQueue()

        manager.performNowPlaying(cloud, .togglePlayback)
        expect(rc.browser.lastIsolatedParams.contains(state), "Pause first reads the Chromium page's session and elements")
        rc.browser.reply(to: world, with: answer("none none"))
        await drainMainQueue()
        expect(rc.browser.lastParams == #"{"action":"pause"}"#, "a page with no element at all is paused through its handler")
        rc.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        expect(np.entries.first { $0.id == cloud }?.playing == false, "the SoundCloud card shows paused")

        np.update(cloud) { $0.playing = true }
        manager.performNowPlaying(cloud, .togglePlayback)
        rc.browser.reply(to: world, with: answer("paused none"))
        await drainMainQueue()
        expect(rc.browser.lastParams == #"{"action":"play"}"#, "a page whose session says paused is played, though the card shows playing")
        rc.browser.reply(to: "Cra.mediaSession", with: #"{"handled":true,"pictureInPicture":false}"#)
        await drainMainQueue()
        manager.closeAll()
    }

    // promise: #1188
    /// The island's time for a page that plays outside the document (#1188): Spotify's page holds a
    /// paused 7 s clip, whose 0:04 stood on the playing card. The card shows the track's title and
    /// no time, playing or paused, until an element of the page plays.
    @MainActor
    private static func islandHidesOutsideDocumentTimeCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        store.settings.nowPlayingStyle = .island
        defer { store.settings.nowPlayingStyle = .arc }
        let a = store.createTab(url: "https://music.example.test/").id, b = store.createTab(url: "https://example.test/b").id
        manager.show(b, focus: false)
        let ra = manager.ensureRuntime(for: a)!
        ra.browser.isAudible = true
        manager.browser(ra.browser, didChangeSoundPlaying: true)
        manager.browser(ra.browser, didChangeAudible: true)
        let world = "\(PageScript.world):Runtime.evaluate"
        func read(paused: Bool, position: Double) async {
            let media = #"{"title":"Say So","artist":"Doja Cat","album":"","artwork":[],"position":\#(position),"duration":7,"rate":1,"paused":\#(paused)}"#
            let answer = String(data: try! JSONSerialization.data(withJSONObject: ["result": ["value": media]]), encoding: .utf8)!
            manager.performNowPlaying(a, .refreshMedia)
            while ra.browser.hasPending("Cra.mediaSession") { ra.browser.reply(to: "Cra.mediaSession", with: #"{"actions":[],"pictureInPicture":false}"#) }
            while ra.browser.hasPending(world) { ra.browser.reply(to: world, with: answer) }
            await drainMainQueue()
        }
        await read(paused: true, position: 4)
        var card = np.entries.first { $0.id == a }
        expect(card?.playing == true && card?.media?.title == "Say So", "the playing card shows the track")
        expect(card?.media?.position == nil && card?.media?.duration == nil && card?.clock == nil,
               "and not the time of the paused clip in the page")
        np.update(a) { $0.playing = false }
        await read(paused: true, position: 4)
        card = np.entries.first { $0.id == a }
        expect(card?.media?.position == nil, "paused, the clip's time stays hidden")
        np.update(a) { $0.playing = true }
        await read(paused: false, position: 5)
        card = np.entries.first { $0.id == a }
        expect(card?.media?.position == 5 && card?.media?.duration == 7, "an element that plays shows its time")
        manager.closeAll()
    }

    /// A window out of sight and not key (another app or desktop in front) leaves its video tab
    /// like a tab switch, as Arc's presentPipForOccludedWindow does, and the video comes back when
    /// the window is key again (X report, 1 Nov 2026). Silent pages aren't asked, and a Picture in
    /// Picture the user opened stays.
    @MainActor
    private static func coveredWindowPictureInPictureCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let a = store.createTab(url: "https://example.test/video").id
        let ra = manager.ensureRuntime(for: a)!
        store.settings.autoPictureInPicture = true
        manager.show(a, focus: false)

        manager.windowVisibilityChanged(covered: true)
        expect(ra.browser.replies.isEmpty, "a covered window doesn't ask a silent page")
        manager.windowVisibilityChanged(covered: false)

        ra.browser.isAudible = true
        manager.windowVisibilityChanged(covered: true)
        expect(ra.browser.lastParams.contains(#""userGesture":false"#) && ra.browser.lastParams.contains("})(true, false)"),
               "a covered window asks its playing page for automatic Picture in Picture")
        ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"ok"}}"#)
        await drainMainQueue()
        ra.browser.isInPictureInPicture = true
        manager.browser(ra.browser, didChangePictureInPicture: true)
        expect(ra.browser.isInPictureInPicture, "the tab is still the one in front, but out of sight: the video stays out")
        manager.windowVisibilityChanged(covered: false)
        expect(!ra.browser.isInPictureInPicture, "the window back in sight brings the video home")
        manager.browser(ra.browser, didChangePictureInPicture: false)

        ra.browser.isInPictureInPicture = true
        manager.browser(ra.browser, didChangePictureInPicture: true)
        manager.windowVisibilityChanged(covered: true)
        expect(!ra.browser.replies.contains { $0.method.hasSuffix("Runtime.evaluate") }, "a page already in Picture in Picture isn't asked again")
        manager.windowVisibilityChanged(covered: false)
        expect(ra.browser.isInPictureInPicture, "Picture in Picture the user opened stays when the window shows again")
        PictureInPictureChrome.shared.actions?.close()
        expect(ra.browser.pictureInPictureCloses == 1 && !ra.browser.isInPictureInPicture,
               "the window's close button pauses the video as it comes home (Arc)")
        manager.closeAll()
    }

    /// Window coverage rechecks only run when a visible tab is eligible for automatic Picture in Picture.
    @MainActor
    private static func autoPiPCandidateCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        store.settings.autoPictureInPicture = true
        let video = store.createTab(url: "https://video.example.test/watch").id
        let other = store.createTab(url: "https://example.test/doc").id
        let rv = manager.ensureRuntime(for: video)!
        manager.show(video, focus: false)

        expect(!manager.hasAutoPiPCandidate, "silent visible tab is not an auto-PiP candidate")

        rv.browser.isAudible = true
        expect(manager.hasAutoPiPCandidate, "audible visible tab is an auto-PiP candidate")

        store.settings.autoPictureInPicture = false
        expect(!manager.hasAutoPiPCandidate, "global auto-PiP off disables candidate")
        store.settings.autoPictureInPicture = true

        store.settings.autoPictureInPictureOff = ["video.example.test"]
        expect(!manager.hasAutoPiPCandidate, "per-site auto-PiP off disables candidate")
        store.settings.autoPictureInPictureOff = []

        rv.browser.isInPictureInPicture = true
        expect(!manager.hasAutoPiPCandidate, "tab already in Picture in Picture is not a candidate")
        rv.browser.isInPictureInPicture = false

        manager.show([other], focused: other, focus: false, autoPictureInPicture: false)
        expect(!manager.hasAutoPiPCandidate, "hidden audible tab is not a window-coverage candidate")

        manager.show([other, video], focused: other, focus: false, autoPictureInPicture: false)
        expect(manager.hasAutoPiPCandidate, "audible tab in a split view makes the window a candidate")

        rv.browser.isAudible = false
        rv.browser.isCapturingMedia = true
        expect(manager.hasAutoPiPCandidate, "silent visible call capturing media is a candidate")
        rv.browser.isCapturingMedia = false

        rv.pendingAutoPictureInPicture = true
        expect(manager.hasAutoPiPCandidate, "pending auto-PiP request keeps the window a candidate")
        rv.pendingAutoPictureInPicture = false

        let observer = Observer()
        manager.delegate = observer
        store.settings.fullscreenVideosOwnSpace = true
        manager.show([video], focused: video, focus: false, autoPictureInPicture: false)
        rv.browser.isAudible = true
        manager.browser(rv.browser, didChangeFullscreen: true)
        expect(!manager.hasAutoPiPCandidate, "tab in its own fullscreen video Space is not a candidate")
        manager.browser(rv.browser, didChangeFullscreen: false)
        manager.bringPageHome(video)
        expect(manager.hasAutoPiPCandidate, "tab back from its video Space is a candidate again")
        rv.browser.isAudible = false

        let webKit = store.createTab(url: "https://www.netflix.com/watch/1").id
        manager.show([webKit], focused: webKit, focus: false, autoPictureInPicture: false)
        let wk = manager.runtime(for: webKit)!.browser as! WebKitBrowser
        wk.isAudible = true
        wk.isContentFullscreen = true
        expect(!manager.hasAutoPiPCandidate, "WebKit tab in its own fullscreen is not a candidate")
        wk.isContentFullscreen = false
        expect(manager.hasAutoPiPCandidate, "audible WebKit tab out of fullscreen is a candidate")

        manager.closeAll()
    }

    /// Going back to a tab whose video the user put in Picture in Picture (the page's button, the sidebar player's)
    /// leaves the video in its window, with automatic Picture in Picture on or off: a click on the tab, meant or not,
    /// no longer undoes the user's own pop-out. Only the one Cra opened on leaving the tab comes home, as Chrome's
    /// automatic Picture in Picture does. Arc 1.168 closed both.
    // promise: #2017
    @MainActor
    private static func userPictureInPictureStaysOnReturnCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let a = store.createTab(url: "https://example.test/video").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        func enter() { ra.browser.isInPictureInPicture = true; manager.browser(ra.browser, didChangePictureInPicture: true) }
        func leave() { ra.browser.isInPictureInPicture = false; manager.browser(ra.browser, didChangePictureInPicture: false) }

        for auto in [false, true] {
            store.settings.autoPictureInPicture = auto
            manager.show(a, focus: false)
            enter()
            let exits = ra.browser.pictureInPictureExits
            manager.show(b, focus: false)
            manager.show(a, focus: false)
            await drainMainQueue()
            expect(ra.browser.isInPictureInPicture && ra.browser.pictureInPictureExits == exits,
                   "Picture in Picture opened on its tab stays open back on the tab (automatic \(auto ? "on" : "off"))")
            leave()
        }

        // Left with the setting on and no video to take, then opened from the sidebar player while away: the user's.
        ra.browser.replies.removeAll()
        manager.show(b, focus: false)
        ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"none"}}"#)
        await drainMainQueue()
        manager.performNowPlaying(a, .pictureInPicture)
        enter()
        let exits = ra.browser.pictureInPictureExits
        manager.show(a, focus: false)
        await drainMainQueue()
        expect(ra.browser.isInPictureInPicture && ra.browser.pictureInPictureExits == exits,
               "Picture in Picture opened from the sidebar player stays open back on the tab")
        leave()

        // The automatic one, which Cra opened on leaving, still comes home.
        ra.browser.replies.removeAll()
        ra.browser.isAudible = true
        manager.show(b, focus: false)
        ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"video"}}"#)
        await drainMainQueue()
        ra.browser.reply(to: "Runtime.evaluate", with: #"{"result":{"type":"string","value":"ok"}}"#)
        await drainMainQueue()
        enter()
        manager.show(a, focus: false)
        expect(!ra.browser.isInPictureInPicture && ra.browser.pictureInPictureExits == exits + 1,
               "automatic Picture in Picture comes home when its tab is back")
        manager.closeAll()
    }

    // promise: #434
    /// Arc's Minimize takes the video out of Picture in Picture without pausing it and without
    /// going to its tab, and the sidebar player has the tab again (#434). Close pauses it.
    @MainActor
    private static func pictureInPictureMinimizeCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/video").id
        let ra = manager.ensureRuntime(for: a)!
        np.entries.append(.init(id: a, playing: true))
        ra.browser.isInPictureInPicture = true
        manager.browser(ra.browser, didChangePictureInPicture: true)
        expect(np.shown.isEmpty, "a video in Picture in Picture has no card (Arc)")
        let selected = store.selections.count
        PictureInPictureChrome.shared.actions?.minimize()
        expect(!ra.browser.isInPictureInPicture && ra.browser.pictureInPictureCloses == 0,
               "Minimize leaves Picture in Picture without pausing the video")
        expect(store.selections.count == selected, "Minimize doesn't go to the video's tab")
        manager.browser(ra.browser, didChangePictureInPicture: false)
        expect(np.shown.map(\.id) == [a], "the minimized video is in the sidebar player")
        manager.closeAll()
    }

    // promise: #434
    /// A video in Picture in Picture whose tab has no player card (the engine drops it after the media
    /// session ends): Minimize makes it, with the Picture in Picture button, or the video would be left
    /// with no way back but its tab (#475, Peter Nielsen).
    @MainActor
    private static func pictureInPictureMinimizeSilentCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let a = store.createTab(url: "https://example.test/muted").id
        let ra = manager.ensureRuntime(for: a)!
        ra.browser.isInPictureInPicture = true
        manager.browser(ra.browser, didChangePictureInPicture: true)
        PictureInPictureChrome.shared.actions?.minimize()
        expect(!ra.browser.isInPictureInPicture, "Minimize leaves Picture in Picture")
        manager.browser(ra.browser, didChangePictureInPicture: false)
        expect(np.shown.map(\.id) == [a], "a minimized video without a card gets one in the sidebar player")
        expect(np.shown.first?.hasVideo == true, "its card has the Picture in Picture button to bring it back")
        manager.closeAll()
    }

    // promise: #929
    /// A locked space's tab (Discussion #929): nobody puts its page on screen, its video leaves Picture in Picture and can't
    /// go back in, its player card is hidden, and its page's Save password? is answered Not Now instead of shown.
    @MainActor
    private static func lockedSpacePagesCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let np = NowPlaying()
        manager.nowPlaying = np
        let secret = store.createTab(url: "https://example.test/secret").id
        let other = store.createTab(url: "https://example.test/other").id
        let rs = manager.ensureRuntime(for: secret)!
        rs.browser.isInPictureInPicture = true
        manager.browser(rs.browser, didChangePictureInPicture: true)
        np.entries = [.init(id: secret, playing: true, hasVideo: true)]
        store.lockedItems = [secret]
        np.locked = [secret]
        manager.quietForLock(secret)
        expect(!rs.browser.isInPictureInPicture, "its video leaves Picture in Picture as the space locks")
        expect(np.shown.isEmpty, "its player card is hidden")
        expect(rs.browser.audioMuted, "and the page is muted, which takes its title out of macOS's media controls")
        manager.show(secret, focus: true)
        expect(manager.visibleTabIDs.isEmpty, "a page of a locked space isn't put on screen")
        manager.show([secret, other], focused: secret, focus: false)
        expect(manager.visibleTabIDs == [other], "nor beside one that may show")
        rs.browser.isInPictureInPicture = true
        manager.browser(rs.browser, didChangePictureInPicture: true)
        expect(!rs.browser.isInPictureInPicture, "a Picture in Picture asked for before the lock closes as it opens")
        rs.browser.setAudioMuted(false)
        rs.browser.isCapturingMedia = true
        manager.quietForLock(secret)
        expect(!rs.browser.audioMuted, "a call goes on while its space is locked")
        rs.browser.isCapturingMedia = false
        manager.browser(rs.browser, didChangeMediaCapture: false)
        expect(rs.browser.audioMuted, "and its page goes quiet once the call ends")
        manager.endLockQuiet()
        expect(rs.browser.audioMuted, "another space opening leaves it quiet")
        store.lockedItems = []
        np.locked = []
        manager.endLockQuiet()
        expect(!rs.browser.audioMuted, "unlocked, it has its sound back")
        store.setMuted(secret, true)
        manager.quietForLock(secret)
        manager.endLockQuiet()
        expect(rs.browser.audioMuted, "unless the tab was muted by hand")
        manager.show(secret, focus: false)
        expect(manager.visibleTabIDs == [secret], "unlocked, its page shows again")
        manager.closeAll()
    }

    // promise: #843
    /// Back to Tab on a shared favorite's Picture in Picture returns to the space the video came
    /// from, rather than letting `spaceID(ofItem:)` fall back to the current space or the first
    /// space that shares the favorite (#843). Covers manual PiP, delayed auto-PiP, PiP started
    /// from a background tab (including after staying visible across a space switch), and WebKit PiP.
    @MainActor
    private static func pictureInPictureBackToTabSpaceCase() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let hostWindow = NSWindow(contentRect: NSRect(x: -12000, y: -10000, width: 800, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        hostWindow.isReleasedWhenClosed = false
        defer { hostWindow.close() }
        let container = NSView(frame: hostWindow.contentView!.bounds)
        hostWindow.contentView!.addSubview(container)
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: container)
        let home = UUID(), entertainment = UUID(), work = UUID()
        let video = store.createTab(url: "https://example.test/video").id
        let other = store.createTab(url: "https://example.test/other").id
        let workTab = store.createTab(url: "https://example.test/work").id
        let rv = manager.ensureRuntime(for: video)!

        // 1. Manual PiP started while visible in Entertainment, then user switches to Work.
        store.focusedSpace = entertainment
        manager.show(video, focus: false)
        rv.browser.isInPictureInPicture = true
        manager.browser(rv.browser, didChangePictureInPicture: true)
        store.focusedSpace = work
        manager.show([workTab], focused: workTab, focus: false, autoPictureInPicture: false)
        hostWindow.orderOut(nil)
        PictureInPictureChrome.shared.actions?.backToTab()
        expect(store.selections.last == video && store.selectedSpaces.last == entertainment
               && !rv.browser.isInPictureInPicture && rv.browser.pictureInPictureCloses == 0 && hostWindow.isVisible,
               "Back to Tab returns to the space where Picture in Picture started, exits PiP and raises the window")
        manager.browser(rv.browser, didChangePictureInPicture: false)
        expect(rv.pictureInPictureSpaceID == nil, "leaving Picture in Picture clears its origin space")

        // 2. Same-space tab switch triggers auto-PiP in Entertainment, and user switches to Work
        //    before didChangePictureInPicture(true) lands.
        store.focusedSpace = entertainment
        manager.show(video, focus: false)
        manager.show([other], focused: other, focus: false, autoPictureInPicture: true)
        store.focusedSpace = work
        manager.show([workTab], focused: workTab, focus: false, autoPictureInPicture: false)
        rv.browser.isInPictureInPicture = true
        manager.browser(rv.browser, didChangePictureInPicture: true)
        hostWindow.orderOut(nil)
        PictureInPictureChrome.shared.actions?.backToTab()
        expect(store.selections.last == video && store.selectedSpaces.last == entertainment
               && !rv.browser.isInPictureInPicture && hostWindow.isVisible,
               "delayed auto-PiP still remembers the space the tab was left from")
        manager.browser(rv.browser, didChangePictureInPicture: false)

        // 3. Background tab's PiP started (e.g. Now Playing) after switching away to Work.
        rv.browser.isInPictureInPicture = true
        manager.browser(rv.browser, didChangePictureInPicture: true)
        hostWindow.orderOut(nil)
        PictureInPictureChrome.shared.actions?.backToTab()
        expect(store.selections.last == video && store.selectedSpaces.last == entertainment
               && !rv.browser.isInPictureInPicture && hostWindow.isVisible,
               "PiP started from a hidden tab remembers the space it was last shown in")
        manager.browser(rv.browser, didChangePictureInPicture: false)

        // 4. Shared favorite stayed visible across Entertainment -> Home (MainWindowController
        //    skips show and notifies spaceChanged), then moved Home -> Work and started PiP from
        //    the hidden tab (Now Playing): Back to Tab returns to Home, not stale Entertainment.
        store.focusedSpace = entertainment
        manager.show(video, focus: false)
        store.focusedSpace = home
        manager.spaceChanged(to: home)
        expect(rv.lastShownSpaceID == home, "keeping a visible tab across a space switch updates its remembered space")
        store.focusedSpace = work
        manager.show([workTab], focused: workTab, focus: false, autoPictureInPicture: false)
        rv.browser.isInPictureInPicture = true
        manager.browser(rv.browser, didChangePictureInPicture: true)
        hostWindow.orderOut(nil)
        PictureInPictureChrome.shared.actions?.backToTab()
        expect(store.selections.last == video && store.selectedSpaces.last == home
               && !rv.browser.isInPictureInPicture && hostWindow.isVisible,
               "PiP started after a tab stayed visible in Home and then moved to Work returns to Home")
        manager.browser(rv.browser, didChangePictureInPicture: false)

        // 5. WebKit Picture in Picture Back to Tab also returns to the origin space and raises the window.
        let service = store.createTab(url: "https://www.netflix.com/watch/843").id
        let webKitRuntime = manager.ensureRuntime(for: service)!
        let webKit = webKitRuntime.browser
        store.focusedSpace = entertainment
        manager.show(service, focus: false)
        webKit.isInPictureInPicture = true
        manager.browser(webKit, didChangePictureInPicture: true)
        store.focusedSpace = work
        manager.show([workTab], focused: workTab, focus: false, autoPictureInPicture: false)
        hostWindow.orderOut(nil)
        (manager as WebKitPageDelegate).webKitPageReturnsFromPictureInPicture(webKit)
        expect(store.selections.last == service && store.selectedSpaces.last == entertainment
               && webKit.isInPictureInPicture && hostWindow.isVisible,
               "WebKit Back to Tab returns to the origin space, raises the window and lets WebKit move the video")
        manager.browser(webKit, didChangePictureInPicture: false)
        manager.closeAll()
    }

    // promise: #46 #84
    /// A woken page's toolbar starts in the colour its page last reported (Arc, #46), and a tab
    /// coming on screen asks its page for its background again unless the page is still loading.
    @MainActor
    private static func pageColoursCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let a = store.createTab(url: "https://example.test/dark").id, b = store.createTab(url: "https://example.test/other").id
        let ra = manager.ensureRuntime(for: a)!
        expect(ra.themeColor.isEmpty, "a page that never reported has no toolbar colour")
        manager.browser(ra.browser, didReportThemeColor: "#203040")
        expect(store.item(a)?.tab?.themeColor == "#203040", "the reported toolbar colour is kept on the tab")
        manager.unload(a)
        let woken = manager.ensureRuntime(for: a)!
        expect(woken !== ra && woken.themeColor == "#203040", "the woken page's toolbar starts in its saved colour")
        let rb = manager.ensureRuntime(for: b)!
        rb.browser.setLoading(true)
        manager.show(b, focus: false)
        expect(rb.browser.backgroundProbes == 0, "a page still loading is not asked: it has no styles yet")
        manager.show(a, focus: false)
        expect(woken.browser.backgroundProbes == 1, "a loaded page coming on screen is asked for its background")
        manager.show(a, focus: false)
        expect(woken.browser.backgroundProbes == 1, "one already on screen is not asked again")
        manager.closeAll()
    }

    // promise: #629
    /// The toolbar takes its colour from the page's pixels when the load ends, as Arc does
    /// (GitHub's light header under its dark theme-color gave Cra a dark bar, #629). A page that
    /// loads behind is read when it comes on screen (a hidden page paints nothing to read), and
    /// a reading that lands after the page moved on is dropped.
    @MainActor
    private static func toolbarSampleCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let a = store.createTab(url: "https://example.test/issues").id, b = store.createTab(url: "https://example.test/dark").id
        let ra = manager.ensureRuntime(for: a)!, rb = manager.ensureRuntime(for: b)!
        func captures(_ rt: TabRuntime) -> Int { rt.browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }
        func settle(_ rt: TabRuntime, to hex: String) async {
            for _ in 0..<200 where rt.themeColor != hex {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        manager.show(a, focus: false)
        ra.browser.setLoading(true)
        ra.browser.setLoading(false)
        expect(captures(ra) == 1, "a page on screen is read when its load ends")
        ra.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0xF6, 0xF8, 0xFA), below: (0xFF, 0xFF, 0xFF)))
        await settle(ra, to: "#F6F8FA")
        expect(ra.themeColor == "#F6F8FA" && store.item(a)?.tab?.themeColor == "#F6F8FA",
               "the bar is the page's top-right corner (got \(ra.themeColor))")

        rb.browser.setLoading(true)
        rb.browser.setLoading(false)
        expect(captures(rb) == 0, "a page loading behind isn't read: it paints nothing")
        manager.show(b, focus: false)
        expect(captures(rb) == 1, "it is read when it comes on screen")
        rb.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        await settle(rb, to: "#203040")
        expect(rb.themeColor == "#203040", "the page read on screen gives its bar (got \(rb.themeColor))")
        manager.show(a, focus: false)
        manager.show(b, focus: false)
        expect(captures(rb) == 0, "a page already read isn't read again when it comes back")

        rb.browser.setLoading(true)
        rb.browser.setLoading(false)
        rb.browser.setLoading(true)
        rb.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0xFF, 0x00, 0x00), below: (0xFF, 0x00, 0x00)))
        await settle(rb, to: "#FF0000")
        expect(rb.themeColor == "#203040", "a reading of the page before a new load doesn't colour the new one")
        manager.closeAll()
    }

    /// The toolbar's colour and the switcher's thumbnail copied from the frame on screen, no screenshot taken; a copy
    /// that comes back empty falls back to the screenshot, so an odd page loses nothing.
    // promise: #2230
    @MainActor
    private static func pagePictureCopyCase() async {
        func solid(_ c: (Int, Int, Int), _ w: Int, _ h: Int) -> CGImage {
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()!
        }
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { manager.closeAll() }
        let id = store.createTab(url: "https://example.test/picture").id
        let rt = manager.ensureRuntime(for: id)!
        let page = rt.browser
        page.pictureSize = NSSize(width: 1200, height: 800)
        expect(page.copyablePictureSize == .zero, "an engine without the copy has nothing to copy")
        page.respondsTo.insert("pictureSize")
        func screenshots() -> Int { page.replies.filter { $0.method == "Page.captureScreenshot" }.count }
        func settle(_ done: () -> Bool) async {
            for _ in 0..<200 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
        }

        manager.show(id, focus: false)
        page.setLoading(true)
        page.setLoading(false)
        rt.snapshotWork?.cancel()
        expect(page.pictureCopies.count == 1 && screenshots() == 0, "the bar's colour is copied, no screenshot taken")
        expect(page.pictureCopies.first?.rect.size == NSSize(width: 2, height: 12) && page.pictureCopies.first?.rect.minY == 0,
               "only the corner is copied (got \(String(describing: page.pictureCopies.first?.rect)))")
        page.answerCopy(with: solid((0x20, 0x30, 0x40), 4, 24))
        await settle { rt.themeColor == "#203040" }
        expect(rt.themeColor == "#203040", "the copied corner gives the bar its colour (got \(rt.themeColor))")

        // A copy with nothing in it: the screenshot reads the page, as before.
        page.setLoading(true)
        page.setLoading(false)
        rt.snapshotWork?.cancel()
        page.answerCopy(with: nil)
        expect(screenshots() == 1, "an empty copy falls back to a screenshot")
        page.reply(to: "Page.captureScreenshot", with: screenshot(header: (0xF6, 0xF8, 0xFA), below: (0xFF, 0xFF, 0xFF)))
        await settle { rt.themeColor == "#F6F8FA" }
        expect(rt.themeColor == "#F6F8FA", "the screenshot gives the bar its colour (got \(rt.themeColor))")

        // The thumbnail, at its own size.
        await withCheckedContinuation { continuation in
            manager.captureSnapshot(id) { continuation.resume() }
            let pixels = page.pictureCopies.first?.pixels ?? .zero
            expect(pixels.width > 0 && pixels.width <= TabSwitcherMetrics.thumbnail.width * 2 && screenshots() == 0,
                   "the thumbnail is copied at its own size (got \(pixels))")
            page.answerCopy(with: solid((1, 2, 3), Int(pixels.width), Int(pixels.height)))
        }
        expect(rt.snapshot != nil, "the copy is the tab's thumbnail")

        // One capture at a time on a page (#1180): a copy waits for the screenshot before it.
        page.captureScreenshot(params: "{}") { _, _ in }
        var copied = false
        page.copyPicture(.init(rect: CGRect(x: 0, y: 0, width: 1, height: 1), pixels: .zero)) { _ in copied = true }
        expect(page.pictureCopies.isEmpty, "a copy waits for the page's running capture")
        page.reply(to: "Page.captureScreenshot", with: "{}")
        await settle { !page.pictureCopies.isEmpty }
        page.answerCopy(with: nil)
        expect(copied, "and runs once it has been answered")
    }

    /// Direct C++ SkBitmap toolbar readback skips CGImage and skips the overview pass when page background matches canvas.
    @MainActor
    private static func toolbarDirectSampleCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { manager.closeAll() }
        let id = store.createTab(url: "https://example.test/direct-toolbar").id
        let rt = manager.ensureRuntime(for: id)!
        let page = rt.browser
        page.pictureSize = NSSize(width: 1200, height: 800)
        page.respondsTo.insert("pictureSize")
        page.respondsTo.insert("sampleToolbarInRect:overviewRect:overviewPixels:canvasHex:completion:")
        func screenshots() -> Int { page.replies.filter { $0.method == "Page.captureScreenshot" }.count }
        func settle(_ done: () -> Bool) async {
            for _ in 0..<200 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
        }

        manager.show(id, focus: false)
        page.setLoading(true)
        page.setLoading(false)
        rt.snapshotWork?.cancel()
        expect(page.toolbarSamples.count == 1 && page.pictureCopies.isEmpty && screenshots() == 0,
               "direct toolbar sample runs without CGImage copy or screenshot")
        let first = page.toolbarSamples.first!
        expect(first.corner.size == NSSize(width: 2, height: 12) && first.corner.minY == 0 && first.overview != .zero,
               "direct sample requests the corner and overview when background is unknown")
        page.answerToolbarSample(hex: "#304050", painted: true)
        await settle { rt.themeColor == "#304050" }
        expect(rt.themeColor == "#304050", "direct sample updates the toolbar colour")

        manager.browser(page, didReportBackgroundColor: ToolbarSampler.canvasHex)
        page.setLoading(true)
        page.setLoading(false)
        rt.snapshotWork?.cancel()
        expect(page.toolbarSamples.count == 1 && page.toolbarSamples.first?.overview == .zero,
               "direct sample skips overview when page background already matches canvas")
        page.answerToolbarSample(hex: ToolbarSampler.canvasHex, painted: false)
        await settle { rt.themeColor.caseInsensitiveCompare(ToolbarSampler.canvasHex) == .orderedSame }
        expect(rt.themeColor.caseInsensitiveCompare(ToolbarSampler.canvasHex) == .orderedSame,
               "canvas colour holds without retrying when background matches canvas")

        page.setLoading(true)
        page.setLoading(false)
        rt.snapshotWork?.cancel()
        page.answerToolbarSample(hex: nil, painted: false)
        expect(screenshots() == 1, "nil direct sample falls back to screenshot")
        page.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x12, 0x34, 0x56), below: (0xFF, 0xFF, 0xFF)))
        await settle { rt.themeColor == "#123456" }
        expect(rt.themeColor == "#123456", "fallback screenshot sets toolbar colour")

        page.captureScreenshot(params: "{}") { _, _ in }
        var finished = false
        let corner = PagePicture.toolbarCorner(page: page.copyablePictureSize)!
        page.sampleToolbar(corner: corner, overview: nil, canvasHex: ToolbarSampler.canvasHex) { _ in finished = true }
        expect(page.toolbarSamples.isEmpty, "direct sample waits for an in-flight screenshot")
        page.reply(to: "Page.captureScreenshot", with: "{}")
        await settle { !page.toolbarSamples.isEmpty }
        page.answerToolbarSample(hex: "#112233", painted: true)
        expect(finished, "and runs once the screenshot completes")
    }

    /// Repaints need no navigation. A capture from the previous appearance must not tint the
    /// toolbar, and if the new capture still sees the old colour it gets exactly one retry.
    @MainActor
    private static func toolbarLiveAppearanceCase() async {
        let store = SidebarStore()
        let clock = ManualScheduler()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let id = store.createTab(url: "https://example.test/appearance").id
        let rt = manager.ensureRuntime(for: id)!
        func captures() -> Int { rt.browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }
        func reply(_ color: (Int, Int, Int)) {
            rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: color, below: color))
        }
        func wait(_ done: () -> Bool) async {
            for _ in 0..<200 {
                if done() { return }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        manager.show(id, focus: false)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        // This is the toolbar path, not the unrelated thumbnail scheduled after a load.
        rt.snapshotWork?.cancel()
        expect(captures() == 1, "initial load starts a toolbar capture")
        reply((0xF6, 0xF8, 0xFA))
        await wait { rt.themeColor == "#F6F8FA" }
        expect(rt.themeColor == "#F6F8FA", "initial toolbar capture paints a light tint")

        let navigationStarts = rt.browser.navigationStarts
        manager.websiteAppearanceDidChangeForToolbar()
        clock.advance(by: 0.21)
        expect(captures() == 1, "a live appearance change starts a toolbar capture without navigation")
        manager.websiteAppearanceDidChangeForToolbar()
        reply((0x16, 0x1B, 0x22))
        // ToolbarSampler decodes screenshots on a utility queue. Leave the second capture
        // unanswered while the stale reading has time to arrive.
        await wait { rt.themeColor == "#161B22" }
        expect(rt.themeColor == "#F6F8FA", "a late capture from the previous appearance does not set the toolbar colour")
        expect(captures() == 0, "the newer appearance has not captured before its paint delay")
        clock.advance(by: 0.21)
        expect(captures() == 1, "only the current appearance is captured")
        let queuedWork = clock.pendingCount
        reply((0xF6, 0xF8, 0xFA))
        await wait { clock.pendingCount > queuedWork }
        expect(clock.pendingCount == queuedWork + 1, "an unchanged capture schedules one repaint retry")
        clock.advance(by: 0.56)
        expect(captures() == 1, "an unchanged capture retries once the page has had more time to repaint")
        reply((0xF6, 0xF8, 0xFA))
        await wait { clock.pendingCount > queuedWork }
        clock.advance(by: 0.56)
        expect(captures() == 0, "an unchanged retry does not schedule another capture")
        expect(rt.browser.navigationStarts == navigationStarts, "live resampling does not navigate the page")
        manager.closeAll()
    }

    // promise: #1366
    /// A frame's load (an ad, a widget) ends the page's loading too, every second or two on some sites, and each
    /// reading copied the whole page off the GPU: the battery drained while the page sat there. Only a new page is
    /// read again, and a frame's load leaves the page's colour standing for its group (GroupAutoColor.swatch).
    @MainActor
    private static func frameLoadKeepsReadingCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/docs").id
        let rt = manager.ensureRuntime(for: id)!
        func captures() -> Int { rt.browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }

        manager.show(id, focus: false)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        expect(captures() == 1, "the page is read when its load ends")
        manager.browser(rt.browser, didReportThemeColor: "#203040")
        for _ in 0..<3 {
            rt.browser.setFrameLoading(true)
            rt.browser.setFrameLoading(false)
        }
        expect(rt.toolbarReadLoad == rt.browser.navigationStarts, "the colour read on the page is still the page's")
        rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        expect(captures() == 0, "a frame's load doesn't read the page again (\(captures()) more)")
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        expect(captures() == 1, "a new page is read")
        rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        expect(rt.toolbarReadLoad != rt.browser.navigationStarts, "the last page's colour isn't the new page's")
        manager.closeAll()
    }

    @MainActor
    private static func subframeDuringToolbarReadCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let id = store.createTab(url: "https://example.test/speedometer").id
        let rt = manager.ensureRuntime(for: id)!
        func captures() -> Int { rt.browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }

        manager.show(id, focus: false)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        rt.snapshotWork?.cancel()
        expect(captures() == 1, "main page load ends and starts toolbar read")

        // A child iframe starts loading while the toolbar screenshot is still in flight.
        rt.browser.setFrameLoading(true)
        rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        for _ in 0..<200 where rt.themeColor != "#203040" {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        expect(rt.themeColor == "#203040", "subframe load does not discard a valid main-page toolbar reading")
        rt.browser.setFrameLoading(false)
        expect(captures() == 0, "subframe load end does not trigger another toolbar capture")

        observer.updatedTabs = []
        rt.browser.setFrameLoading(true)
        rt.browser.setFrameLoading(false)
        expect(observer.updatedTabs.isEmpty, "subframe loads after main document finish do not spam browserManagerDidUpdate")
        manager.closeAll()
    }

    /// A page behind isn't read for the toolbar until it is on screen, so its frames' loads (a refreshing ad) each
    /// updated the window and read its history again, for as long as it stayed behind.
    @MainActor
    private static func hiddenFrameLoadsCase() {
        let store = SidebarStore(), clock = ManualScheduler(), observer = Observer()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        manager.delegate = observer
        defer { manager.closeAll() }
        let id = store.createTab(url: "https://example.test/behind", select: false).id
        let rt = manager.ensureRuntime(for: id)!, browser = rt.browser
        func count(_ method: String) -> Int { browser.replies.filter { $0.method == method }.count }
        func loadFrame() {
            browser.setFrameLoading(true)
            browser.setFrameLoading(false)
            clock.advance(by: 1)
        }

        browser.setLoading(true)
        browser.setLoading(false)
        clock.advance(by: 1)
        expect(observer.updatedTabs.contains(id) && count("Cra.getHistory") == 1, "a page loaded behind is told and saved")

        observer.updatedTabs = []
        for _ in 0..<10 { loadFrame() }
        expect(observer.updatedTabs.isEmpty, "its frames' loads update nothing (\(observer.updatedTabs.count) updates)")
        expect(count("Cra.getHistory") == 1, "nor read its history again (\(count("Cra.getHistory") - 1) more)")

        browser.setLoading(true)
        browser.setLoading(false)
        clock.advance(by: 1)
        expect(observer.updatedTabs.contains(id) && count("Cra.getHistory") == 2, "its next page is told and saved")

        // loadURL: the navigation counts, the load it replaces ends, then the new document starts.
        browser.navigationStarts += 1
        browser.setFrameLoading(false)
        clock.advance(by: 1)
        manager.browser(browser, didChangeCommittedLoad: false)
        browser.setFrameLoading(true)
        observer.updatedTabs = []
        let saved = count("Cra.getHistory")
        browser.setFrameLoading(false)
        clock.advance(by: 1)
        expect(observer.updatedTabs == [id] && count("Cra.getHistory") == saved + 1,
               "the end of the load it replaced doesn't stand for the new page's")

        observer.updatedTabs = []
        manager.browser(browser, didChangeLoading: false, canGoBack: true, canGoForward: false)
        clock.advance(by: 1)
        expect(observer.updatedTabs == [id] && count("Cra.getHistory") == saved + 2, "a frame's new history entry is told and saved")
        manager.browser(browser, didChangeLoading: false, canGoBack: false, canGoForward: false)

        loadFrame()
        expect(count("Page.captureScreenshot") == 0, "a page behind isn't read for the toolbar")
        manager.show(id, focus: false)
        rt.snapshotWork?.cancel()
        expect(count("Page.captureScreenshot") == 1, "coming on screen reads it")
        loadFrame()
        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        expect(count("Page.captureScreenshot") == 0, "once, whatever its frames load")
    }

    /// A frame's load drops what Ask on Page read of the page; its end tells the window, which reads the page again.
    @MainActor
    private static func frameLoadReadsAskOnPageAgainCase() async {
        let store = SidebarStore(), observer = Observer()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        manager.delegate = observer
        defer { manager.closeAll() }
        let id = store.createTab(url: "https://example.test/article").id
        manager.show(id, focus: false)
        let browser = manager.visibleRuntime!.browser
        browser.setLoading(true)
        browser.setLoading(false)
        manager.runtime(for: id)?.snapshotWork?.cancel()
        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        for _ in 0..<200 where manager.runtime(for: id)?.themeColor != "#203040" { try? await Task.sleep(nanoseconds: 10_000_000) }
        await resolveAskDocument(manager)
        expect(manager.askOnPageContext() != nil, "the loaded page can be asked about")

        observer.updatedTabs = []
        browser.setFrameLoading(true)
        expect(manager.askOnPageContext() == nil, "a frame's load drops the read document")
        browser.setFrameLoading(false)
        expect(observer.updatedTabs == [id], "the end of a frame's load tells the window to read the page for Ask on Page again")
        await resolveAskDocument(manager)
        expect(manager.askOnPageContext() != nil, "and the page can be asked about again")

        // The card opened while a frame loads: nothing was read yet, and the load's end has the page read.
        manager.invalidateAskOnPageDocument()
        browser.setFrameLoading(true)
        manager.refreshAskOnPageDocument()
        observer.updatedTabs = []
        browser.setFrameLoading(false)
        expect(observer.updatedTabs == [id], "a card opened during a frame's load gets the page once it ends")

        observer.updatedTabs = []
        manager.invalidateAskOnPageDocument()
        browser.setFrameLoading(true)
        browser.setFrameLoading(false)
        expect(observer.updatedTabs.isEmpty, "without Ask on Page a frame's load still updates nothing")
    }

    // promise: crash-capture-queue-reused-page
    /// A page's captures wait for its last one (PageCaptures, #1180), up to a minute when Chromium never answers. A page
    /// closed with one unanswered left its place in the queue to the next page made where it lay in memory, which then
    /// captured nothing for that minute: no thumbnail, no toolbar colour.
    @MainActor
    private static func captureAfterAGonePageCase() {
        func page() -> CraBrowser {
            CraBrowser(frame: .zero, url: nil, delegate: nil, incognito: false, profilePath: nil)
        }
        var stuck = 0
        for _ in 0..<50 {
            do {
                let gone = page()
                gone.captureScreenshot(params: "{}") { _, _ in }
                gone.close()
            }
            let next = page()
            next.captureScreenshot(params: "{}") { _, _ in }
            if next.replies.filter({ $0.method == "Page.captureScreenshot" }).count != 1 { stuck += 1 }
        }
        expect(stuck == 0, "a new page captures at once, whatever page was closed before it (\(stuck) of 50 waited)")
    }

    // promise: #1366
    /// A frame's load doesn't read a page whose reading has started (frameLoadKeepsReadingCase), so a reading that
    /// failed has to say so: the next load end reads again, or the bar kept the last page's colour.
    @MainActor
    private static func failedReadingReadsAgainCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let id = store.createTab(url: "https://example.test/docs").id
        let rt = manager.ensureRuntime(for: id)!
        func captures() -> Int { rt.browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }

        manager.show(id, focus: false)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        expect(captures() == 1, "the page is read when its load ends")
        rt.browser.fail("Page.captureScreenshot", with: "No page")
        rt.browser.setFrameLoading(true)
        rt.browser.setFrameLoading(false)
        expect(captures() == 1, "a failed reading is taken again at the next load end")
        rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        manager.closeAll()
    }

    /// A new tab's first preview is taken as its content paints, so leaving at once keeps one (#2369). A page that stays
    /// is captured again once it has settled: that first one may show it half drawn.
    @MainActor
    private static func firstSnapshotIsTakenAgainCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        defer { manager.closeAll() }
        func load(_ path: String) async -> TabRuntime {
            let id = store.createTab(url: "https://example.test/\(path)").id
            manager.show(id, focus: false)
            let rt = manager.runtime(for: id)!
            rt.browser.setLoading(true)
            rt.browser.setLoading(false)
            let deadline = Date().addingTimeInterval(1.5)
            while rt.snapshot == nil, Date() < deadline {
                if rt.browser.hasPending("Page.captureScreenshot") {
                    rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return rt
        }
        let first = await load("first")
        expect(first.snapshot != nil, "a new page has a preview before the two seconds it takes to settle")
        let settled = Date().addingTimeInterval(1.5)
        while first.snapshotWork == nil, Date() < settled { try? await Task.sleep(for: .milliseconds(10)) }
        expect(first.snapshotWork != nil, "a page that stays on screen is captured again once it has settled")
        _ = await load("second")
        expect(first.snapshot != nil && first.snapshotWork == nil, "a page left early keeps its first preview and isn't captured again")
    }

    // promise: #1554
    /// An uncommitted navigation (such as an initial download or HTTP 204 response) must not invoke
    /// `Page.captureScreenshot`, which leaves Chromium's `"Capturing"` display-sleep assertion stuck.
    @MainActor
    private static func uncommittedLoadSkipsCapturesCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let id = store.createTab(url: "https://example.test/download.bin").id
        let rt = manager.ensureRuntime(for: id)!
        func captures() -> Int { rt.browser.replies.filter { $0.method == "Page.captureScreenshot" }.count }

        rt.browser.hasCommittedLoad = false
        manager.browser(rt.browser, didChangeCommittedLoad: false)
        manager.show(id, focus: false)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        clock.advance(by: 3)
        manager.captureSnapshot(id) {}
        expect(captures() == 0 && !rt.toolbarSamplePending,
               "an initial uncommitted load skips toolbar sampling and thumbnails")

        var explicitError: String?
        rt.browser.captureScreenshot(params: "{}") { _, error in explicitError = error }
        expect(captures() == 0 && explicitError != nil,
               "explicit capture rejects an uncommitted document without asking Chromium")

        rt.browser.hasCommittedLoad = true
        manager.browser(rt.browser, didChangeCommittedLoad: true)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        expect(captures() == 1, "a committed load still samples its toolbar colour")
        rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))

        rt.browser.hasCommittedLoad = false
        manager.browser(rt.browser, didChangeCommittedLoad: false)
        rt.browser.setLoading(true)
        rt.browser.setLoading(false)
        clock.advance(by: 3)
        manager.captureSnapshot(id) {}
        expect(captures() == 0, "a subsequent uncommitted download skips automatic thumbnail and toolbar captures")

        var priorDocError: String? = "unexpected"
        rt.browser.captureScreenshot(params: "{}") { _, error in priorDocError = error }
        expect(captures() == 1,
               "an already-committed page still allows explicit captures after a subsequent download")
        var queuedError: String?
        rt.browser.captureScreenshot(params: "{}") { _, error in queuedError = error }
        rt.browser.isClosed = true
        rt.browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x20, 0x30, 0x40)))
        expect(priorDocError == nil, "explicit capture completes cleanly once Chromium answers")
        expect(captures() == 0 && queuedError == PageCaptureReadiness.message(for: .closed),
               "a queued capture whose page closed while waiting fails without calling Chromium")
        manager.closeAll()
    }

    // promise: #1834
    /// Beyond-viewport `Page.captureScreenshot` on a visible host freezes the viewport over the host view before
    /// sending the clipped capture, tracks host resizes, keeps the overlay through the post-capture restore barrier
    /// before releasing `PageCaptureQueue`, skips windowless/hidden/agent/alpha-0 hosts, and tears down on
    /// hide, navigation, tab switch, or window close.
    @MainActor
    private static func captureFreezeOverlayCase() async {
        @MainActor
        func waitUntil(_ message: String, timeout: TimeInterval = 5.0, _ condition: () -> Bool) async {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while !condition(), Date() < deadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
            expect(condition(), message)
        }

        let store = SidebarStore()
        let hostRoot = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostRoot
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: ManualScheduler())
        manager.paneHost = { _ in hostRoot }
        let id = store.createTab(url: "https://example.test/freeze").id
        manager.show(id, focus: false)
        let rt = manager.ensureRuntime(for: id)!
        rt.snapshotWork?.cancel()
        rt.snapshotWork = nil
        rt.probeWork?.cancel()
        rt.probeWork = nil
        let browser = rt.browser
        let view = browser.containerView
        view.frame = hostRoot.bounds

        var firstResult: String?
        var queuedResult: String?
        let beyondParams = #"{"format":"png","captureBeyondViewport":true,"clip":{"x":0,"y":0,"width":200,"height":800,"scale":1}}"#
        browser.captureScreenshot(params: beyondParams) { result, _ in firstResult = result }
        browser.captureScreenshot(params: #"{"format":"jpeg","captureBeyondViewport":false}"#) { result, _ in queuedResult = result }

        expect(browser.replies.count == 1 && !PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[0].params),
               "visible beyond-viewport capture first requests an unclipped viewport pre-snapshot")
        expect(!browser.isCaptureFrozen && queuedResult == nil,
               "queued capture waits while pre-snapshot runs")

        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x22, 0x66, 0xCC)))
        await waitUntil("freeze overlay mounts above host view once pre-snapshot decodes") { browser.isCaptureFrozen }
        expect(hostRoot.subviews.contains { $0 is PageCaptureFreezeView } && hostRoot.subviews.last is PageCaptureFreezeView,
               "freeze view sits above the host container in superview")
        expect(browser.replies.count == 1 && PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[0].params),
               "clipped beyond-viewport capture runs only after the freeze overlay is mounted")

        view.frame = NSRect(x: 0, y: 0, width: 420, height: 220)
        let freezeView = hostRoot.subviews.first { $0 is PageCaptureFreezeView }!
        expect(freezeView.frame == view.frame, "freeze overlay follows host container resize during capture")

        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"clipped-ok"}"#)
        expect(firstResult == #"{"data":"clipped-ok"}"#, "clipped capture answer is delivered immediately")
        expect(browser.isCaptureFrozen && queuedResult == nil && browser.replies.count == 1
               && !PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[0].params),
               "freeze overlay and PageCaptureQueue hold across the post-capture Viz restore barrier")

        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"barrier"}"#)
        expect(!browser.isCaptureFrozen && !(hostRoot.subviews.contains { $0 is PageCaptureFreezeView }),
               "freeze overlay removes cleanly once the restore barrier finishes")
        expect(browser.replies.count == 1, "queued second capture starts after unfreeze releases the queue")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"second-ok"}"#)
        expect(queuedResult == #"{"data":"second-ok"}"#, "queued capture completes normally")
        expect(browser.replies.isEmpty, "first capture step drains all CDP requests")

        // Pre-capture failure still executes the clipped capture without hanging.
        var fallbackResult: String?
        browser.captureScreenshot(params: beyondParams) { result, _ in fallbackResult = result }
        browser.fail("Page.captureScreenshot", with: "pre-capture failed")
        expect(!browser.isCaptureFrozen && browser.replies.count == 1
               && PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[0].params),
               "pre-capture error falls back cleanly to clipped capture")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"fallback-ok"}"#)
        expect(fallbackResult == #"{"data":"fallback-ok"}"#, "clipped capture completes after pre-capture failure")
        expect(browser.replies.isEmpty, "fallback step drains all CDP requests")

        // Cleanup on navigation (!committed) and on host view hide.
        browser.captureScreenshot(params: beyondParams) { _, _ in }
        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x22, 0x66, 0xCC)))
        await waitUntil("freeze overlay active before navigation test") { browser.isCaptureFrozen }
        manager.browser(browser, didChangeCommittedLoad: false)
        expect(!browser.isCaptureFrozen, "navigation clears active freeze overlay immediately")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"after-nav"}"#)
        expect(!browser.isCaptureFrozen && browser.replies.isEmpty, "navigation step drains all CDP requests")

        // Cleanup when host view hides while capture is active.
        browser.captureScreenshot(params: beyondParams) { _, _ in }
        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x22, 0x66, 0xCC)))
        await waitUntil("freeze overlay active before hide test") { browser.isCaptureFrozen }
        view.isHidden = true
        expect(!browser.isCaptureFrozen, "hiding host view tears down freeze overlay immediately")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"after-hide"}"#)
        expect(!browser.isCaptureFrozen && browser.replies.isEmpty, "hide step drains all CDP requests")
        view.isHidden = false

        // Parked Peek (alphaValue == 0) and agent/windowless browsers skip freeze completely.
        window.alphaValue = 0
        browser.captureScreenshot(params: beyondParams) { _, _ in }
        expect(browser.replies.count == 1 && PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[0].params)
               && !browser.isCaptureFrozen,
               "alpha-0 parked window skips pre-capture and freeze")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"parked-ok"}"#)
        expect(browser.replies.isEmpty, "parked Peek step drains all CDP requests")
        window.alphaValue = 1

        let agent = CraBrowser(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), url: nil, delegate: nil, incognito: false, profilePath: nil)
        agent.isAgent = true
        agent.captureScreenshot(params: beyondParams) { _, _ in }
        expect(agent.replies.count == 1 && PageCaptureFreeze.capturesBeyondViewport(paramsJSON: agent.replies[0].params)
               && !agent.isCaptureFrozen,
               "windowless agent browser skips pre-capture and freeze")
        agent.reply(to: "Page.captureScreenshot", with: #"{"data":"agent-ok"}"#)
        expect(agent.replies.isEmpty, "agent step drains all CDP requests")

        // Restore barrier timeout (0.5 s) and PageCaptures.clearFreeze clean up any mounted freeze view.
        var barrierTimeoutDone = false
        browser.captureScreenshot(params: beyondParams) { _, _ in barrierTimeoutDone = true }
        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x22, 0x66, 0xCC)))
        await waitUntil("freeze mounts before barrier timeout test") { browser.isCaptureFrozen }
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"clipped-barrier-timeout"}"#)
        expect(barrierTimeoutDone && browser.isCaptureFrozen, "clipped capture returns while restore barrier waits")
        await waitUntil("restore barrier timeout unfreezes the host view even if barrier never replies") { !browser.isCaptureFrozen }
        expect(!(hostRoot.subviews.contains { $0 is PageCaptureFreezeView }),
               "restore barrier timeout removes the freeze view even if barrier never replies")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"late-barrier"}"#)
        expect(!browser.isCaptureFrozen && browser.replies.isEmpty, "barrier timeout step drains all CDP requests")

        // PageCaptures.clearFreeze removes any freeze view left attached to a container.
        browser.captureScreenshot(params: beyondParams) { _, _ in }
        browser.reply(to: "Page.captureScreenshot", with: screenshot(header: (0x20, 0x30, 0x40), below: (0x22, 0x66, 0xCC)))
        await waitUntil("freeze mounts before clearFreeze test") { browser.isCaptureFrozen }
        PageCaptures.clearFreeze(in: hostRoot)
        expect(!(hostRoot.subviews.contains { $0 is PageCaptureFreezeView }),
               "PageCaptures.clearFreeze drops any freeze subview attached to the container")
        browser.endCaptureFreeze()
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"after-clear"}"#)
        expect(!browser.isCaptureFrozen && browser.replies.isEmpty, "clearFreeze step drains all CDP requests")

        // Pre-capture timeout (2.0 s) still proceeds to the main beyond-viewport capture without wedging the queue.
        var afterPreTimeout: String?
        browser.captureScreenshot(params: beyondParams) { result, _ in afterPreTimeout = result }
        expect(browser.replies.count == 1 && !PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[0].params),
               "pre-capture starts before timeout fallback")
        await waitUntil("pre-capture timeout falls through to the beyond-viewport capture", timeout: 6.0) { browser.replies.count >= 2 }
        expect(browser.replies.count == 2 && PageCaptureFreeze.capturesBeyondViewport(paramsJSON: browser.replies[1].params),
               "pre-capture timeout only appends the main beyond-viewport capture")
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"late-pre"}"#)
        browser.reply(to: "Page.captureScreenshot", with: #"{"data":"after-pre-timeout"}"#)
        expect(afterPreTimeout == #"{"data":"after-pre-timeout"}"# && browser.replies.isEmpty,
               "main capture finishes and drains all CDP requests after pre-capture timeout")

        manager.closeAll()
    }

    /// Page.captureScreenshot's answer: a 2x viewport 400×200 points, a 64-point header over the page.
    private static func screenshot(header: (Int, Int, Int), below: (Int, Int, Int)) -> String {
        let w = 800, h = 400
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func fill(_ c: (Int, Int, Int), _ rect: CGRect) {
            ctx.setFillColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
            ctx.fill(rect)
        }
        fill(below, CGRect(x: 0, y: 0, width: w, height: h))
        fill(header, CGRect(x: 0, y: h - 128, width: w, height: 128))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        let json = try! JSONSerialization.data(withJSONObject: ["data": (data as Data).base64EncodedString()])
        return String(decoding: json, as: UTF8.self)
    }

    /// A synced sidebar from the other Mac replaced the document while this Mac's page stayed
    /// where it was: the bar showed the other Mac's address over this page (seen once, 13 Nov
    /// 2026). The page's own address and title go back into its tab. A tab asleep has no page:
    /// the bundle's address is what it loads when it wakes.
    @MainActor
    private static func syncedDocumentKeepsLivePagesCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: ManualScheduler())
        let id = store.createTab(url: "https://example.test/here").id
        let rt = manager.ensureRuntime(for: id)!
        rt.browser.currentURL = "https://example.test/here"
        rt.browser.currentTitle = "Here"
        manager.browser(rt.browser, didChangeURL: "https://example.test/here")
        let asleep = store.createTab(url: "https://example.test/sleep").id
        let sleeping = manager.ensureRuntime(for: asleep)!
        sleeping.browser.currentURL = "https://example.test/sleep"
        sleeping.discarded = true
        // The other Mac's bundle has both tabs elsewhere.
        store.items[id]?.tab?.url = "https://example.test/there"
        store.items[id]?.tab?.savedTitle = "There"
        store.items[asleep]?.tab?.url = "https://example.test/sleep-there"
        NotificationCenter.default.post(name: SidebarStore.documentReplaced, object: store)
        expect(store.item(id)?.tab?.url == "https://example.test/here", "a page on screen keeps its own address in the bar after a synced sidebar")
        expect(store.item(id)?.tab?.savedTitle == "Here", "and its own title")
        expect(store.item(asleep)?.tab?.url == "https://example.test/sleep-there", "a tab asleep takes the synced address: it loads that when it wakes")
        manager.closeAll()
    }

    /// A restored tab asked for an extension's page before --load-extension loaded it: Chromium
    /// blocked it (ERR_BLOCKED_BY_CLIENT), and the page is loaded again while the extension comes up.
    @MainActor
    private static func extensionPageRetryCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let ext = "abcdefghijklmnopabcdefghijklmnop", url = "chrome-extension://\(ext)/options.html"
        ExtensionStore.shared.entries = [.init(extensionID: ext)]
        let rt = manager.ensureRuntime(for: store.createTab(url: url).id)!
        manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 0.2)
        expect(rt.browser.loads.isEmpty, "the page is not loaded again before the first wait ends")
        clock.advance(by: 0.1)
        expect(rt.browser.loads == [url], "the blocked page is loaded again once")
        for _ in 1..<ExtensionPageRetry.attempts {
            manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
            clock.advance(by: 4)
        }
        expect(rt.browser.loads.count == ExtensionPageRetry.attempts, "every attempt loads it again")
        manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 60)
        expect(rt.browser.loads.count == ExtensionPageRetry.attempts, "after the last attempt the error page stays")
        ExtensionStore.shared.webStoreProfiles = []
        ExtensionStore.shared.sharedProfiles = []
        manager.browser(rt.browser, didFinishLoadingURL: url, title: "Options", statusCode: 200)
        expect(ExtensionStore.shared.webStoreProfiles == ["Default"],
               "a loaded page lets its profile's imported Web Store copies install from the store (#203)")
        expect(ExtensionStore.shared.sharedProfiles == ["Default"],
               "and brings its profile's shared extensions up to date: one a profile lacks is installed as it loads (#595)")
        // A container tab's page (#1535): its container's one folder gets the profiles' extensions (Macstein23, Discord 15 Dec
        // 2026: 1Password in a container), and the profile's own steps are left to the profile's tabs.
        let work = TabContainer(name: "Work", color: .orange)
        let boxed = store.createTab(url: url).id
        store.itemContainers[boxed] = work
        let inBox = manager.ensureRuntime(for: boxed)!
        ExtensionStore.shared.webStoreProfiles = []
        ExtensionStore.shared.sharedProfiles = []
        manager.browser(inBox.browser, didFinishLoadingURL: url, title: "Options", statusCode: 200)
        expect(ExtensionStore.shared.containerFolders == [work.directoryName],
               "a container tab's loaded page brings the container's folder the profiles' extensions")
        expect(ExtensionStore.shared.webStoreProfiles.isEmpty && ExtensionStore.shared.sharedProfiles.isEmpty,
               "and leaves the profile's imported copies and shared extensions to the profile's own tabs")
        store.itemContainers = [:]
        manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 0.25)
        expect(rt.browser.loads.count == ExtensionPageRetry.attempts + 1, "a page that loaded starts counting again")

        let other = manager.ensureRuntime(for: store.createTab(url: url).id)!
        manager.browser(other.browser, didFailLoadingURL: url, errorCode: -20)
        other.browser.navigate(to: "https://example.test/")
        clock.advance(by: 1)
        expect(other.browser.loads.isEmpty, "a tab that went elsewhere meanwhile stays there")
        ExtensionStore.shared.entries = []
        other.browser.navigate(to: url)
        manager.browser(other.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 60)
        expect(other.browser.loads.isEmpty, "an extension that is off in the tab's profile is not retried")
        manager.closeAll()
    }

    /// A tab focused while the engine held its first page for the ad filter is focused again as that page commits, once;
    /// not when something else has the keys by then, nor for a page that was already loading (#574).
    @MainActor
    private static func heldPageFocusCase() {
        func focuses(loading: Bool, keysElsewhere: Bool) -> [Int] {
            let store = SidebarStore()
            let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: ManualScheduler())
            let observer = Observer()
            observer.keysElsewhere = keysElsewhere
            manager.delegate = observer
            defer { manager.closeAll() }
            let id = store.createTab(url: "https://held.example.test/").id
            let page = manager.ensureRuntime(for: id)!.browser
            page.isLoading = loading
            page.hasCommittedLoad = false
            manager.show(id, focus: true)
            var seen = [page.focusRequests]
            for _ in 1...2 {
                page.hasCommittedLoad = true
                manager.browser(page, didChangeCommittedLoad: true)
                seen.append(page.focusRequests)
            }
            return seen
        }
        expect(focuses(loading: false, keysElsewhere: false) == [1, 2, 2], "a page focused while held is focused again as it comes, once (#574)")
        expect(focuses(loading: false, keysElsewhere: true) == [1, 1, 1], "a command bar opened meanwhile keeps the keys")
        expect(focuses(loading: true, keysElsewhere: false) == [1, 1, 1], "a page already loading keeps its focus itself")
    }

    /// The engine held a new profile's first page for the ad filter and gave up after 20 s, so the page was never asked
    /// for: Cra asks again and the row keeps its title. A site that a filter blocks keeps its error.
    @MainActor
    private static func heldPageRetryCase() {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let url = "https://held.example.test/"
        let id = store.createTab(url: url).id
        store.updateTab(id, title: "Held")
        let rt = manager.ensureRuntime(for: id)!
        for n in 1...HeldPageRetry.attempts {
            manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
            clock.advance(by: 1)
            expect(rt.browser.loads.count == n, "a page the engine never sent is asked for again")
        }
        expect(store.item(id)?.tab?.savedTitle == "Held", "and its row shows no error meanwhile")
        manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 60)
        expect(rt.browser.loads.count == HeldPageRetry.attempts, "after the last attempt the error is shown")
        manager.browser(rt.browser, didFinishLoadingURL: url, title: "Held", statusCode: 200)
        manager.browser(rt.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 1)
        expect(rt.browser.loads.count == HeldPageRetry.attempts + 1, "a page that loaded starts counting again")

        let blocked = manager.ensureRuntime(for: store.createTab(url: url).id)!
        blocked.browser.navigatingURL = url
        manager.browser(blocked.browser, didFailLoadingURL: url, errorCode: -20)
        clock.advance(by: 60)
        expect(blocked.browser.loads.isEmpty, "a site a filter blocks is not asked for again")
        manager.closeAll()
    }

    // promise: #286
    /// A page behind the tab in front asks nothing until its tab is shown, as in Chrome, and
    /// sheets come one at a time (#286: a page reconnecting after the Mac woke put its
    /// microphone sheet over the tab being read).
    @MainActor
    private static func permissionWaitsForItsTabCase() async {
        AppDialog.presented = []
        let store = SidebarStore()
        let container = NSView()
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView!.addSubview(container)
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: container)
        let behind = store.createTab(url: "https://meet.example/call").id
        let front = store.createTab(url: "https://example.test/front").id
        manager.show(behind, focus: false)
        let caller = manager.runtime(for: behind)!.browser
        manager.show(front, focus: false)
        var answers: [String] = []
        manager.browser(caller, requestsPermissionForOrigin: "https://meet.example", kinds: 2) { answers.append("mic \($0)") }
        expect(AppDialog.presented.isEmpty && answers.isEmpty, "a page behind the tab in front asks nothing while it is behind")
        manager.show(behind, focus: false)
        expect(AppDialog.presented.map(\.title) == ["https://meet.example wants to use your microphone"],
               "its tab coming to the front puts its sheet up")
        manager.browser(caller, requestsPermissionForOrigin: "https://meet.example", kinds: 8) { answers.append("notifications \($0)") }
        expect(AppDialog.presented.count == 1, "a second request waits for the sheet before it")
        AppDialog.presented[0].answer(.alertFirstButtonReturn)
        expect(answers == ["mic true"] && AppDialog.presented.map(\.title).last == "https://meet.example wants to show notifications",
               "Allow answers the first request, and the next one asks")
        AppDialog.presented[1].answer(.alertSecondButtonReturn)
        expect(answers == ["mic true", "notifications false"], "Block answers the second")

        // A request whose tab closes (or sleeps) before it is shown is dropped, never answered:
        // Chromium forgets it with the page, and an answer would be remembered for the site.
        let other = manager.ensureRuntime(for: front)!.browser
        manager.browser(other, requestsPermissionForOrigin: "https://example.test", kinds: 1) { answers.append("camera \($0)") }
        manager.unload(front)
        await drainMainQueue()
        manager.show(front, focus: false)
        expect(AppDialog.presented.count == 2 && answers.count == 2, "a closed tab's waiting request never asks or answers")

        // A page that moves to another window takes its waiting request along, and asks there
        // once its tab is in front.
        let mover = store.createTab(url: "https://call.example/room").id
        manager.show(mover, focus: false)
        let moving = manager.runtime(for: mover)!.browser
        manager.show(front, focus: false)
        manager.browser(moving, requestsPermissionForOrigin: "https://call.example", kinds: 1 | 2) { answers.append("call \($0)") }
        let otherContainer = NSView()
        let otherWindow = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                                   styleMask: .borderless, backing: .buffered, defer: true)
        otherWindow.isReleasedWhenClosed = false
        defer { otherWindow.close() }
        otherWindow.contentView!.addSubview(otherContainer)
        let otherManager = BrowserManager(store: store, favicons: FaviconCache(), container: otherContainer)
        otherManager.takeRuntimeFromOtherWindow = { manager.release($0) }
        otherManager.show(mover, focus: false)
        await drainMainQueue()
        expect(otherManager.runtime(for: mover)?.browser === moving
               && AppDialog.presented.map(\.title).last == "https://call.example wants to use your camera and microphone",
               "a page moved to another window asks there")
        AppDialog.presented.last!.answer(.alertFirstButtonReturn)
        expect(answers.last == "call true", "and its answer reaches the page")

        // Chromium withdrew the request (the page navigated): its sheet goes and nothing answers.
        manager.browser(page(manager, front), requestsPermissionForOrigin: "https://example.test", kinds: 4) { answers.append("location \($0)") }
        let sheet = AppDialog.presented.last!
        expect(sheet.title == "https://example.test wants to use your location" && sheet.isUp, "the tab in front asks at once")
        manager.browserWithdrewPermissionRequest(page(manager, front))
        expect(!sheet.isUp && answers.last == "call true", "a withdrawn request's sheet goes, unanswered")
        manager.browser(caller, requestsPermissionForOrigin: "https://meet.example", kinds: 2) { answers.append("mic again \($0)") }
        let before = AppDialog.presented.count
        manager.browser(page(manager, front), requestsPermissionForOrigin: "https://example.test", kinds: 1) { answers.append("camera again \($0)") }
        AppDialog.presented.last!.answer(.alertSecondButtonReturn)
        manager.browserWithdrewPermissionRequest(caller)
        manager.show(behind, focus: false)
        expect(AppDialog.presented.count == before + 1 && answers.last == "camera again false",
               "a withdrawn request waiting behind never asks")
        manager.closeAll()
        otherManager.closeAll()
    }

    // promise: #371
    /// A page's permission request asks in Arc's card over the top left corner of its tab's page,
    /// not a sheet over the window (#371: "wants to access other devices on your network" took
    /// the whole window). The window stays usable, so a tab switch takes the card down
    /// unanswered, and it asks again when its tab is back.
    @MainActor
    private static func permissionPopoverStepsAsideCase() {
        AppDialog.presented = []
        let store = SidebarStore()
        let container = NSView()
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView!.addSubview(container)
        let webArea = NSView()
        container.addSubview(webArea)
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: container)
        manager.paneHost = { _ in webArea }
        let asking = store.createTab(url: "https://router.example/").id
        let other = store.createTab(url: "https://example.test/").id
        manager.show(asking, focus: false)
        var answers: [Bool] = []
        manager.browser(page(manager, asking), requestsPermissionForOrigin: "https://router.example", kinds: 1 << 7) { answers.append($0) }
        let first = AppDialog.presented.last
        expect(first?.title == "https://router.example wants to access other devices on your local network"
               && first?.anchor === webArea && first?.isUp == true,
               "the request asks in a card on its tab's page")
        manager.show(other, focus: false)
        expect(first?.isUp == false && answers.isEmpty, "switching tabs takes the card down, unanswered")
        manager.show(asking, focus: false)
        let again = AppDialog.presented.last
        expect(AppDialog.presented.count == 2 && again !== first && again?.isUp == true && again?.title == first?.title,
               "its tab back in front asks again")
        again?.answer(.alertFirstButtonReturn)
        expect(answers == [true], "Allow answers it once")
        manager.closeAll()
    }

    @MainActor
    private static func permissionBlockerQueueAndWithdrawalCase() async {
        AppDialog.presented = []
        let store = SidebarStore()
        let container = NSView()
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView!.addSubview(container)
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: container)

        let tabA = store.createTab(url: "https://meet.example/call").id
        let tabB = store.createTab(url: "https://example.test/front").id
        manager.show(tabA, focus: false)
        let browserA = page(manager, tabA)

        // Same-tab FIFO queuing without overwriting head + promotion + terminal denied state.
        var answers: [String] = []
        manager.browser(browserA, requestsPermissionForOrigin: "https://meet.example", kinds: 2) { answers.append("mic \($0)") }
        expect(MCPPage.blocker(of: browserA)?.kind == .permission
               && MCPPage.blocker(of: browserA)?.state == .waiting
               && MCPPage.blocker(of: browserA)?.origin == "meet.example"
               && MCPPage.blocker(of: browserA)?.detail == "microphone",
               "first permission request sets waiting blocker with origin and detail")
        manager.browser(browserA, requestsPermissionForOrigin: "https://meet.example", kinds: 8) { answers.append("notifications \($0)") }
        expect(MCPPage.blocker(of: browserA)?.state == .waiting
               && MCPPage.blocker(of: browserA)?.detail == "microphone",
               "second concurrent request stays queued behind active head blocker")
        AppDialog.presented[0].answer(.alertFirstButtonReturn)
        expect(answers == ["mic true"]
               && MCPPage.blocker(of: browserA)?.state == .waiting
               && MCPPage.blocker(of: browserA)?.detail == "notifications",
               "allowing head promotes queued blocker in BrowserManager")
        AppDialog.presented[1].answer(.alertSecondButtonReturn)
        expect(answers == ["mic true", "notifications false"]
               && MCPPage.blocker(of: browserA)?.state == .denied
               && MCPPage.blocker(of: browserA)?.detail == "notifications",
               "denying second permission sets terminal denied blocker")

        // Subframe/non-committed load preserves blocker; main-frame committed load clears it.
        manager.browser(browserA, didChangeCommittedLoad: false)
        expect(MCPPage.blocker(of: browserA)?.state == .denied, "non-committed load keeps blocker")
        manager.browser(browserA, didChangeCommittedLoad: true)
        expect(MCPPage.blocker(of: browserA) == nil, "main-frame committed load clears blocker")

        // Tab unload drops queued permission blocker cleanly.
        manager.show(tabB, focus: false)
        let browserB = page(manager, tabB)
        manager.browser(browserB, requestsPermissionForOrigin: "https://example.test", kinds: 1) { answers.append("unload \($0)") }
        expect(MCPPage.blocker(of: browserB)?.detail == "camera", "front tab permission sets camera blocker")
        manager.unload(tabB)
        await drainMainQueue()
        expect(MCPPage.blocker(of: browserB) == nil, "unloading tab removes its blocker")

        // Window handoff preserves blocker semantics and clears on answer.
        let mover = store.createTab(url: "https://call.example/room").id
        manager.show(mover, focus: false)
        let moving = page(manager, mover)
        manager.show(tabA, focus: false)
        manager.browser(moving, requestsPermissionForOrigin: "https://call.example", kinds: 1 | 2) { answers.append("handoff \($0)") }
        expect(MCPPage.blocker(of: moving)?.state == .waiting && MCPPage.blocker(of: moving)?.detail == "camera,microphone",
               "behind-tab request surfaces waiting blocker before window move")
        let otherContainer = NSView()
        let otherWindow = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 20, height: 20),
                                   styleMask: .borderless, backing: .buffered, defer: true)
        otherWindow.isReleasedWhenClosed = false
        defer { otherWindow.close() }
        otherWindow.contentView!.addSubview(otherContainer)
        let otherManager = BrowserManager(store: store, favicons: FaviconCache(), container: otherContainer)
        otherManager.takeRuntimeFromOtherWindow = { manager.release($0) }
        otherManager.show(mover, focus: false)
        await drainMainQueue()
        expect(MCPPage.blocker(of: moving)?.state == .waiting
               && MCPPage.blocker(of: moving)?.origin == "call.example"
               && MCPPage.blocker(of: moving)?.detail == "camera,microphone",
               "moving page to another window retains its waiting permission blocker")
        AppDialog.presented.last!.answer(.alertFirstButtonReturn)
        expect(answers.last == "handoff true" && MCPPage.blocker(of: moving) == nil,
               "answering blocker after handoff clears it")

        // Chromium withdrawal clears both active front and queued behind blockers.
        manager.browser(browserA, requestsPermissionForOrigin: "https://meet.example", kinds: 4) { answers.append("withdrawn \($0)") }
        expect(MCPPage.blocker(of: browserA)?.detail == "location", "location blocker active before withdrawal")
        manager.browserWithdrewPermissionRequest(browserA)
        expect(MCPPage.blocker(of: browserA) == nil, "withdrawing active request clears blocker")

        // Queued behind-tab withdrawal also clears blocker without surfacing when switched back.
        let tabC = store.createTab(url: "https://example.org/c").id
        manager.show(tabC, focus: false)
        manager.browser(browserA, requestsPermissionForOrigin: "https://meet.example", kinds: 2) { answers.append("behind \($0)") }
        expect(MCPPage.blocker(of: browserA)?.state == .waiting && MCPPage.blocker(of: browserA)?.detail == "microphone",
               "behind-tab queued request sets waiting blocker")
        manager.browserWithdrewPermissionRequest(browserA)
        expect(MCPPage.blocker(of: browserA) == nil, "withdrawing behind-tab queued request clears blocker")

        // Incognito tab omits origin from permission blocker.
        let privateTab = store.createTab(url: "https://private.example/").id
        store.incognitoItems.insert(privateTab)
        manager.show(privateTab, focus: false)
        let privateBrowser = page(manager, privateTab)
        manager.browser(privateBrowser, requestsPermissionForOrigin: "https://private.example", kinds: 8) { _ in }
        expect(MCPPage.blocker(of: privateBrowser)?.state == .waiting
               && MCPPage.blocker(of: privateBrowser)?.origin == nil
               && MCPPage.blocker(of: privateBrowser)?.detail == "notifications",
               "incognito permission blocker omits origin")
        manager.browserWithdrewPermissionRequest(privateBrowser)
        expect(MCPPage.blocker(of: privateBrowser) == nil, "withdrawing incognito blocker clears it")

        manager.closeAll()
        otherManager.closeAll()
    }

    @MainActor
    private static func page(_ manager: BrowserManager, _ id: UUID) -> CraBrowser { manager.runtime(for: id)!.browser }

    /// #273: a tab's back and forward list comes from its page a second after it settles and when
    /// it goes off screen, and a new page for the tab (after a relaunch, a close, a wake) opens with
    /// it, as Arc's do. Not once the tab has moved elsewhere, and never for an incognito page.
    // promise: #273
    @MainActor
    private static func pageHistoryCase() {
        let store = SidebarStore()
        let clock = ManualScheduler()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let id = store.createTab(url: "https://example.test/a").id
        manager.show(id, focus: false)
        let first = manager.runtime(for: id)!.browser
        expect(first.restoredHistory == nil, "a tab with nothing saved opens at its address")
        first.navigate(to: "https://example.test/b")
        first.setLoading(true)
        first.setLoading(false)
        clock.advance(by: 1)
        expect(first.replies.contains { $0.method == "Cra.getHistory" }, "a second after the page settles, Cra asks for its list")
        let list = Data([9, 8, 7]).base64EncodedString()
        first.reply(to: "Cra.getHistory", with: #"{"history":"\#(list)","index":1,"url":"https://example.test/b"}"#)

        manager.unload(id)
        manager.show(id, focus: false)
        let second = manager.runtime(for: id)!.browser
        expect(second.restoredHistory?["history"] as? String == list && second.restoredHistory?["index"] as? Int == 1,
               "the tab's next page opens with the saved list, at the entry it was on")

        store.updateTab(id, url: "https://example.test/elsewhere")
        manager.unload(id)
        manager.show(id, focus: false)
        expect(manager.runtime(for: id)!.browser.restoredHistory == nil, "a tab that moved on since opens fresh at its address")

        let secret = store.createTab(url: "https://example.test/secret").id
        store.incognitoItems.insert(secret)
        manager.show(secret, focus: false)
        let page = manager.runtime(for: secret)!.browser
        page.setLoading(false)
        clock.advance(by: 1)
        manager.show(id, focus: false)
        expect(!page.replies.contains { $0.method == "Cra.getHistory" }, "an incognito page's history is never asked for")
        manager.closeAll()
    }

    // promise: #868
    /// Air Traffic Control routes a page's new-tab links and their redirect chains (google.com/url?q=…, HTTP
    /// 30x, <meta refresh>, JS location.replace) into the configured target space (#868) without pairing
    /// cross-profile popup hosts, leaving the source space's selection blank or looping across spaces.
    /// Navigations inside settled, pinned, favorite and split tabs stay in their tab and space, as in Arc.
    @MainActor
    private static func linkAndRedirectSpaceRoutingCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let pro = UUID(), personal = UUID(), work = UUID(), deleted = UUID(), standalone = UUID()
        store.spaces = [pro, personal, work]
        store.standaloneSpaces = [standalone]
        store.spaceProfiles[personal] = "/tmp/profile-personal"
        store.focusedSpace = pro
        store.settings.linkRoutes = [
            LinkRoute(match: .contains, text: "scaler", destination: .space(personal)),
            LinkRoute(match: .contains, text: "pro.example", destination: .space(pro)),
            LinkRoute(match: .contains, text: "work.example", destination: .space(work)),
            LinkRoute(match: .contains, text: "deleted.example", destination: .space(deleted)),
        ]

        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let observer = Observer()
        manager.delegate = observer

        // 1. Origin tab (DSA Sheet, pinned in Pro) stays selected in Pro.
        let sheet = store.createTab(url: "https://docs.google.com/spreadsheets/d/1", in: pro, select: true).id
        store.pinnedItems.insert(sheet)
        manager.show(sheet, focus: false)
        let sheetBrowser = manager.runtime(for: sheet)!.browser

        // 2. Direct match via openLinkTab (foreground & background, cross-profile).
        manager.openLinkTab("https://www.scaler.com/problems/direct-fg", from: sheet, inBackground: false)
        let directFG = store.items.values.first { $0.tab?.url == "https://www.scaler.com/problems/direct-fg" }
        expect(directFG != nil && store.spaceID(ofItem: directFG!.id) == personal && store.focusedSpace == personal,
               "openLinkTab foreground match opens directly in Personal")

        store.focusedSpace = pro
        store.selectedTabPerSpace[pro] = sheet
        manager.show(sheet, focus: false)
        let bgCountBefore = observer.backgroundTabs.count
        manager.openLinkTab("https://www.scaler.com/problems/direct-bg", from: sheet, inBackground: true)
        let directBG = store.items.values.first { $0.tab?.url == "https://www.scaler.com/problems/direct-bg" }
        expect(directBG != nil && store.spaceID(ofItem: directBG!.id) == personal && store.focusedSpace == pro,
               "openLinkTab background match opens in Personal without stealing Pro focus")
        expect(store.unreadItems.contains(directBG!.id) && observer.backgroundTabs.count == bgCountBefore + 1
               && manager.runtime(for: directBG!.id)?.browser.profilePath == "/tmp/profile-personal",
               "background direct match loads behind in Personal's profile and marks unread")

        // 3. Cross-profile popupHostForURL returns nil so adoptContents never pairs mismatched profiles.
        let crossPopup = manager.browser(sheetBrowser, popupHostForURL: "https://www.scaler.com/problems/popup-cross", inBackground: false)
        let crossTab = store.items.values.first { $0.tab?.url == "https://www.scaler.com/problems/popup-cross" }
        expect(crossPopup == nil && crossTab != nil && store.spaceID(ofItem: crossTab!.id) == personal
               && manager.runtime(for: crossTab!.id)?.browser.profilePath == "/tmp/profile-personal",
               "cross-profile popupHostForURL returns nil and opens directly in Personal's profile")

        // Same-profile popupHostForURL returns a host in Work's profile.
        let workPopup = manager.browser(sheetBrowser, popupHostForURL: "https://work.example/app", inBackground: false)
        let workTab = store.items.values.first { $0.tab?.url == "https://work.example/app" }
        expect(workPopup != nil && workTab != nil && store.spaceID(ofItem: workTab!.id) == work
               && workPopup?.profilePath == nil,
               "same-profile popupHostForURL returns host directly in Work")

        // 4. Redirect chain on transient popup tab: google.com/url?q=... -> HTTP/meta/JS redirect within grace.
        store.focusedSpace = pro
        store.selectedTabPerSpace[pro] = sheet
        manager.show(sheet, focus: false)
        let redirectHost = manager.browser(sheetBrowser, popupHostForURL: "https://www.google.com/url?q=encoded", inBackground: false)
        let redirectTab = store.items.values.first { $0.tab?.url == "https://www.google.com/url?q=encoded" }!.id
        expect(redirectHost != nil && store.spaceID(ofItem: redirectTab) == pro,
               "unmatched redirector initially starts in Pro")
        // The 200 OK redirector page finishes loading, then a JS/meta redirect within the 2 s grace.
        redirectHost!.navigate(to: "https://www.google.com/url?q=encoded")
        redirectHost!.setLoading(true)
        redirectHost!.setLoading(false)
        clock.advance(by: 1.0)
        redirectHost!.navigate(to: "https://www.scaler.com/problems/js-redirect")
        await drainMainQueue()
        expect(store.spaceID(ofItem: redirectTab) == personal && store.focusedSpace == personal,
               "JS/meta redirect within grace window moves transient tab to Personal")
        expect(store.selectedTabPerSpace[pro] == sheet,
               "moving transient tab preserves DSA Sheet selected in Pro")
        let recreated = manager.runtime(for: redirectTab)?.browser
        expect(recreated != nil && recreated !== redirectHost && recreated?.profilePath == "/tmp/profile-personal"
               && redirectHost!.closeRequested,
               "cross-profile redirect closes Pro browser and recreates runtime in Personal's profile")

        // Loop guard: destination redirecting back to Pro stays in Personal.
        recreated!.navigate(to: "https://pro.example/bounce")
        await drainMainQueue()
        expect(store.spaceID(ofItem: redirectTab) == personal, "loop guard blocks Space A -> Space B -> Space A bounce")

        // 5. Background redirector that finishes redirect in background stays unselected and marks unread.
        store.focusedSpace = pro
        store.selectedTabPerSpace[pro] = sheet
        manager.show(sheet, focus: false)
        let bgRedirHost = manager.browser(sheetBrowser, popupHostForURL: "https://short.example/bg", inBackground: true)!
        let bgRedirTab = store.items.values.first { $0.tab?.url == "https://short.example/bg" }!.id
        bgRedirHost.navigate(to: "https://www.scaler.com/problems/bg-redir")
        await drainMainQueue()
        expect(store.spaceID(ofItem: bgRedirTab) == personal && store.focusedSpace == pro
               && store.unreadItems.contains(bgRedirTab)
               && manager.runtime(for: bgRedirTab)?.browser.profilePath == "/tmp/profile-personal",
               "background redirect moves to Personal quietly, keeps Pro focused, and loads behind in Personal's profile")

        // 6. A settled tab (past the grace) and pinned, favorite and split tabs: a navigation to a routed address
        // stays in the tab and its space, and opens nothing elsewhere (Arc never routes in-tab navigation).
        func staysInItsTab(_ id: UUID, _ url: String, _ what: String) async {
            let count = store.items.count
            manager.runtime(for: id)!.browser.navigate(to: url)
            await drainMainQueue()
            expect(store.spaceID(ofItem: id) == pro && store.item(id)?.tab?.url == url && store.items.count == count
                   && store.focusedSpace == pro, "\(what): the navigation stays in its tab in Pro and opens no tab in Personal")
        }
        store.focusedSpace = pro
        let settled = store.createTab(url: "https://short.example/settled", in: pro, select: true).id
        manager.beginRedirectRouting(for: settled, space: pro)
        manager.show(settled, focus: false)
        let settledBrowser = manager.runtime(for: settled)!.browser
        settledBrowser.navigate(to: "https://short.example/settled")
        settledBrowser.setLoading(true)
        settledBrowser.setLoading(false)
        clock.advance(by: LinkRedirectState.clientRedirectGrace + 1)
        await staysInItsTab(settled, "https://www.scaler.com/problems/after-grace", "a settled tab")

        manager.show(sheet, focus: false)
        await staysInItsTab(sheet, "https://www.scaler.com/problems/p1", "the pinned DSA Sheet")
        await staysInItsTab(sheet, "https://www.scaler.com/problems/p2", "the pinned DSA Sheet, again")

        let fav = store.createTab(url: "https://news.example/", in: pro, select: false).id
        store.favoriteItems.insert(fav)
        manager.show(fav, focus: false)
        await staysInItsTab(fav, "https://www.scaler.com/problems/fav", "a favorite")

        let splitID = UUID(), pane = store.createTab(url: "https://notes.example/", in: pro, select: false).id
        store.items[splitID] = TestItem(id: splitID, tab: nil, parentID: nil, children: [pane], isSplit: true)
        store.items[pane]?.parentID = splitID
        manager.show(pane, focus: false)
        await staysInItsTab(pane, "https://www.scaler.com/problems/split", "a split's pane")

        // A tab whose address the user typed (⌘L) is done with Air Traffic Control too.
        let typed = store.createTab(url: "https://www.google.com/url?q=typed", in: pro, select: true).id
        manager.beginRedirectRouting(for: typed, space: pro)
        manager.noteExplicitNavigation(typed)
        manager.show(typed, focus: false)
        await staysInItsTab(typed, "https://www.scaler.com/problems/typed", "a tab given an address with ⌘L")

        // 7. beginRedirectRouting for ⌘T / external redirects.
        store.focusedSpace = pro
        let cmdT = store.createTab(url: "https://www.google.com/url?q=cmdt", in: pro, select: true).id
        manager.beginRedirectRouting(for: cmdT, space: pro)
        manager.show(cmdT, focus: false)
        manager.runtime(for: cmdT)!.browser.navigate(to: "https://www.scaler.com/problems/cmdt")
        await drainMainQueue()
        expect(store.spaceID(ofItem: cmdT) == personal, "⌘T / external tab enrolled via beginRedirectRouting moves on redirect")

        // 8. Incognito, standalone, deleted target space, and non-http(s) guards.
        let secret = store.createTab(url: "https://docs.google.com/", in: pro, select: false).id
        store.incognitoItems.insert(secret)
        manager.show(secret, focus: false)
        let secretBrowser = manager.runtime(for: secret)!.browser
        expect(manager.browser(secretBrowser, popupHostForURL: "https://www.scaler.com/secret", inBackground: false) != nil,
               "incognito opener keeps popup in incognito")
        secretBrowser.navigate(to: "https://www.scaler.com/secret2")
        await drainMainQueue()
        expect(store.spaceID(ofItem: secret) == pro, "incognito tab never moves spaces")

        let blankTab = store.createTab(url: "https://docs.google.com/", in: standalone, select: false).id
        manager.beginRedirectRouting(for: blankTab, space: standalone)
        manager.show(blankTab, focus: false)
        manager.runtime(for: blankTab)!.browser.navigate(to: "https://www.scaler.com/blank")
        await drainMainQueue()
        expect(store.spaceID(ofItem: blankTab) == standalone, "standalone space tab never routes")

        store.focusedSpace = pro
        manager.openLinkTab("https://deleted.example/x", from: sheet, inBackground: false)
        let deletedTab = store.items.values.first { $0.tab?.url == "https://deleted.example/x" }!
        expect(store.spaceID(ofItem: deletedTab.id) == pro, "missing/deleted target space stays in source space")

        let aboutBefore = store.items.count
        manager.openLinkTab("cra://open?url=scaler.com", from: sheet, inBackground: false)
        expect(store.items.count == aboutBefore, "cra:// links are ignored")
        manager.openLinkTab("about:blank", from: sheet, inBackground: false)
        let blankURLTab = store.items.values.first { $0.tab?.url == "about:blank" }!
        expect(store.spaceID(ofItem: blankURLTab.id) == pro, "non-http(s) about:blank stays in source space")
        manager.openLinkTab("data:text/html,scaler", from: sheet, inBackground: false)
        let dataURLTab = store.items.values.first { $0.tab?.url == "data:text/html,scaler" }!
        expect(store.spaceID(ofItem: dataURLTab.id) == pro, "non-http(s) data: stays in source space")

        manager.closeAll()
    }

    // promise: #868
    /// A link's tab opened in front whose redirect lands after the user went back to another tab: it moves to
    /// the route's space on its own, marked unread as one opened behind is, and the window stays on the tab the
    /// user picked instead of showing a page from another space under it (#868).
    @MainActor
    private static func linkTabLeftBehindCase() async {
        let clock = ManualScheduler()
        let store = SidebarStore()
        let pro = UUID(), personal = UUID()
        store.spaces = [pro, personal]
        store.focusedSpace = pro
        store.settings.linkRoutes = [LinkRoute(match: .contains, text: "scaler", destination: .space(personal))]
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView(), clock: clock)
        let sheet = store.createTab(url: "https://docs.google.com/spreadsheets/d/1", in: pro, select: true).id
        manager.show(sheet, focus: false)
        let page = manager.runtime(for: sheet)!.browser

        let host = manager.browser(page, popupHostForURL: "https://www.google.com/url?q=left", inBackground: false)!
        let opened = manager.tabID(of: host)!
        host.navigate(to: "https://www.google.com/url?q=left")
        host.setLoading(true)
        host.setLoading(false)
        expect(store.selectedTabPerSpace[pro] == opened && manager.visibleTabID == opened, "the link's tab opens in front")

        // The user goes back to the sheet before the redirector's script moves on, inside the grace.
        store.selectTab(sheet, in: pro, window: nil)
        manager.show(sheet, focus: true)
        clock.advance(by: 1)
        host.navigate(to: "https://www.scaler.com/problems/left")
        await drainMainQueue()
        expect(store.spaceID(ofItem: opened) == personal, "the redirect still takes the link's tab to Personal")
        expect(store.focusedSpace == pro && store.selectedTabPerSpace[pro] == sheet && manager.visibleTabID == sheet,
               "the window stays on the sheet the user went back to, not on the tab that moved away")
        expect(store.unreadItems.contains(opened), "the tab that moved on its own is marked unread")
        manager.closeAll()
    }

    /// Open All on a favorite that Home and Work share, with new tabs at the bottom: the pop-ups open first to last,
    /// so the first, which a route sends to Work, is shown before the others open and takes the window to Work. The
    /// others still open in Home, the space the page was in when Open All began, not in the one a shared favorite
    /// reads as once the window has moved, and their slots line up in Home's Today.
    @MainActor
    private static func blockedPopupsFromSharedFavoriteCase() {
        let store = SidebarStore()
        let home = UUID(), work = UUID()
        store.spaces = [home, work]
        store.focusedSpace = home
        store.settings.newTabsAtTop = false
        store.settings.linkRoutes = [LinkRoute(match: .contains, text: "work.example", destination: .space(work))]
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let favorite = store.createTab(url: "https://news.example/", in: home, select: true).id
        store.favoriteItems.insert(favorite)
        store.sharedFavoriteItems.insert(favorite)
        manager.show(favorite, focus: false)
        let urls = ["https://work.example/p1", "https://news.example/p2", "https://news.example/p3"]
        manager.browser(manager.runtime(for: favorite)!.browser, didChangeBlockedPopups: [1, 2, 3].map { NSNumber(value: $0) }, urls: urls)
        manager.openBlockedPopups(favorite)
        let spaces = urls.map { url in store.items.values.first { $0.tab?.url == url }.flatMap { store.spaceID(ofItem: $0.id) } }
        expect(spaces[0] == work && store.focusedSpace == work, "Open All shows the routed pop-up first, in Work")
        expect(spaces[1] == home && spaces[2] == home,
               "the pop-ups with no route open in Home, where the shared favorite was when Open All began, not in Work")
        expect(store.linkSlotRequests.count >= 2 && store.linkSlotRequests.allSatisfy { $0.source == favorite && $0.space == home },
               "p2's and p3's slots are asked for in Home's Today, not in Work's")
        manager.closeAll()
    }

    // promise: #1371
    /// A page's pop-up in front of it asks the window whether it peeks (a pinned tab's sign-in window, #1371), with the
    /// page it came from, and says when the blocked pop-ups button opened it; a page opened behind never asks. Here the
    /// window says no, so each still becomes a tab.
    @MainActor
    private static func popUpPeekAskCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer
        let source = store.createTab(url: "https://example.test/source").id
        manager.show(source, focus: false)
        let page = manager.runtime(for: source)!.browser

        _ = manager.browser(page, popupHostForURL: "https://accounts.example/signin", inBackground: false)
        expect(observer.peekPopups.map(\.url) == ["https://accounts.example/signin"] && observer.peekPopups[0].tab == source
               && !observer.peekPopups[0].reopened, "a pop-up in front asks the window for a Peek, from its tab")
        expect(store.items.values.contains { $0.tab?.url == "https://accounts.example/signin" }, "refused, it is a tab")

        _ = manager.browser(page, popupHostForURL: "https://example.test/behind", inBackground: true)
        expect(observer.peekPopups.count == 1, "a page opened behind never asks")

        manager.browser(page, didChangeBlockedPopups: [NSNumber(value: 7)], urls: ["https://example.test/blocked"])
        _ = manager.browser(page, popupHostForURL: "https://example.test/blocked", inBackground: false)
        expect(observer.peekPopups.count == 2 && observer.peekPopups[1].reopened,
               "a pop-up the blocked pop-ups button opens says so")
        manager.closeAll()
    }

    /// Background tabs finishing a load defer Reader article probing until shown, and non-article probe results
    /// avoid redundant UI updates.
    @MainActor
    private static func deferredBackgroundReaderProbeCase() async {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let observer = Observer()
        manager.delegate = observer

        let front = store.createTab(url: "https://example.test/front", select: true).id
        manager.show(front, focus: false)
        let bg = store.createTab(url: "https://example.test/article", select: false).id
        manager.loadInBackground(bg)
        let bgRT = manager.runtime(for: bg)!
        let bgPage = bgRT.browser
        bgPage.setLoading(false)
        manager.browser(bgPage, didFinishLoadingURL: "https://example.test/article", title: "Article", statusCode: 200)

        let isReaderProbe: (String) -> Bool = { params in
            guard let data = params.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let expr = obj["expression"] as? String else { return false }
            return expr == ReaderArticle.probeScript
        }
        let initialProbes = bgPage.isolatedParams.filter(isReaderProbe).count
        expect(initialProbes == 0 && bgRT.readerProbePending,
               "background tab load defers Reader probe until shown (probes=\(initialProbes), pending=\(bgRT.readerProbePending))")

        // Showing the background tab triggers the deferred Reader probe.
        manager.show(bg, focus: false)
        let afterShowProbes = bgPage.isolatedParams.filter(isReaderProbe).count
        expect(afterShowProbes == 1 && !bgRT.readerProbePending,
               "showing the tab runs the deferred Reader probe once (probes=\(afterShowProbes), pending=\(bgRT.readerProbePending))")

        // A non-article score (0) does not trigger a redundant delegate update; an article score does.
        let updatesBeforeZero = observer.updatedTabs.filter { $0 == bg }.count
        while let idx = bgPage.replies.firstIndex(where: { $0.method == "cra:Runtime.evaluate" && isReaderProbe($0.params) }) {
            bgPage.replies.remove(at: idx).completion(#"{"result":{"type":"number","value":0}}"#, nil)
        }
        await drainMainQueue()
        let updatesAfterZero = observer.updatedTabs.filter { $0 == bg }.count
        expect(updatesAfterZero == updatesBeforeZero,
               "non-article probe score 0 avoids redundant delegate updates (\(updatesBeforeZero) -> \(updatesAfterZero))")

        // Probing again with an article score above threshold notifies the delegate.
        manager.probeReader(bg, bgPage)
        while let idx = bgPage.replies.firstIndex(where: { $0.method == "cra:Runtime.evaluate" && isReaderProbe($0.params) }) {
            bgPage.replies.remove(at: idx).completion(#"{"result":{"type":"number","value":5000}}"#, nil)
        }
        await drainMainQueue()
        let updatesAfterArticle = observer.updatedTabs.filter { $0 == bg }.count
        expect(updatesAfterArticle == updatesAfterZero + 1 && ReaderArticle.offersReader(score: bgRT.readerScore),
               "article score notifies delegate once and offers Reader")

        // Leaving the page clears pending probe state and score.
        manager.leaveReader(bg)
        expect(bgRT.readerScore == nil && !bgRT.readerProbePending, "leaveReader clears score and pending flag")
        manager.closeAll()
    }

    /// An article finished loading hidden, then one of its frames (an ad) loads as the tab is shown: the page is
    /// "loading" again, but its text is there, so Reader looks at it now. No later event would ask again.
    @MainActor
    private static func readerProbeWhileFramesLoadCase() {
        let store = SidebarStore()
        let manager = BrowserManager(store: store, favicons: FaviconCache(), container: NSView())
        let front = store.createTab(url: "https://example.test/front", select: true).id
        manager.show(front, focus: false)
        let article = store.createTab(url: "https://example.test/article", select: false).id
        manager.loadInBackground(article)
        let rt = manager.runtime(for: article)!
        rt.browser.setLoading(false)
        manager.browser(rt.browser, didFinishLoadingURL: "https://example.test/article", title: "Article", statusCode: 200)
        expect(rt.readerProbePending, "the hidden article waits for its tab to be shown")
        rt.browser.setLoading(true)
        manager.show(article, focus: false)
        expect(!rt.readerProbePending, "a frame loading as the tab is shown doesn't keep Reader from looking at the article")
        manager.closeAll()
    }

    @MainActor
    private static func drainMainQueue() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}

@MainActor
private final class Observer: BrowserManagerDelegate {
    var closedTabs: [UUID] = []
    var activatedTabs: [UUID] = []
    var activatedByPage: [Bool] = []
    var onPageWindowsChanged: (() -> Void)?
    var onDownload: ((CraDownloadInfo) -> Void)?
    var updatedTabs: [UUID] = []
    func browserManagerDidUpdate(_ tabID: UUID) { updatedTabs.append(tabID) }
    var statuses: [(message: String, tab: UUID?)] = []
    func browserManager(statusMessage: String, tabID: UUID?) { statuses.append((statusMessage, tabID)) }
    var findStates: [AskOnPage.FindState] = []
    var findActions: [CraFindAction] = []
    func browserManager(findState state: AskOnPage.FindState) { findStates.append(state) }
    var findPagesLoaded: [UUID] = []
    func browserManager(findPageLoaded tabID: UUID) { findPagesLoaded.append(tabID) }
    var findPagesLeft: [UUID] = []
    func browserManager(findPageLeft tabID: UUID) { findPagesLeft.append(tabID) }
    func browserManager(findAction action: CraFindAction) { findActions.append(action) }
    func browserManager(download: CraDownloadInfo) { onDownload?(download) }
    var fullscreenChanges: [(fullscreen: Bool, tab: UUID)] = []
    func browserManager(fullscreen: Bool, tabID: UUID) { fullscreenChanges.append((fullscreen, tabID)) }
    func browserManager(exclusiveAccessToast toast: ExclusiveAccessNotice.Toast, tabID: UUID) {}
    var videoSpaces: [(opens: Bool, tab: UUID, pageStays: Bool)] = []
    /// Where the window puts a page that goes into its own Space.
    let videoSpaceHost = NSView()
    func browserManager(videoSpaceOpens tabID: UUID, page: NSView) {
        videoSpaces.append((true, tabID, true))
        page.removeFromSuperview()
        videoSpaceHost.addSubview(page)
    }
    func browserManager(videoSpaceCloses tabID: UUID, pageStays: Bool) { videoSpaces.append((false, tabID, pageStays)) }
    func browserManagerDevToolsHost(for tabID: UUID) -> NSView? { nil }
    func browserManagerDevToolsChanged() {}
    var devToolsKeys: [UUID] = []
    func browserManagerDevToolsTakeKeys(_ tabID: UUID) { devToolsKeys.append(tabID) }
    func browserManagerTabSharingChanged() {}
    var soundStarts = 0
    func browserManagerSoundStarted() { soundStarts += 1 }
    func browserManagerDevToolsPageBoundsChanged() {}
    func browserManagerPageWindowsChanged(focus: Bool) { onPageWindowsChanged?() }
    var handledKeys: [NSEvent] = []
    func browserManagerHandleKey(_ event: NSEvent) -> Bool { handledKeys.append(event); return false }
    func browserManagerHandleUnhandledKey(_ event: NSEvent) -> Bool { handledKeys.append(event); return false }
    func browserManagerFocusedBrowser(_ tabID: UUID) {}
    var keysElsewhere = false
    func browserManagerKeysAreElsewhere(than tabID: UUID) -> Bool { keysElsewhere }
    func browserManagerPageClosedTab(_ tabID: UUID) { closedTabs.append(tabID) }
    var translationToasts: [String] = []
    func browserManagerTranslationToast(_ tabID: UUID, text: String) { translationToasts.append(text) }
    var protectedVideoPrompts: [UUID] = []
    func browserManagerProtectedVideoPromptChanged(_ tabID: UUID) { protectedVideoPrompts.append(tabID) }
    func browserManagerActivationRequested(_ tabID: UUID, byPage: Bool) {
        activatedTabs.append(tabID)
        activatedByPage.append(byPage)
    }
    /// The links that reached the Peek, in order; the window opens each.
    var peekLinks: [(url: String, tab: UUID)] = []
    func browserManagerOpensPeek(url: String, fromTab tabID: UUID, pageURL: String, shiftClick: Bool, newTab: Bool) -> Bool {
        peekLinks.append((url, tabID))
        return true
    }
    /// The pop-ups asked about for a Peek (#1371), in order; by default each still becomes a tab.
    var peekPopups: [(url: String, tab: UUID, reopened: Bool)] = []
    var peekPopupHost: CraBrowser?
    func browserManagerPeekPopupHost(url: String, fromTab tabID: UUID, pageURL: String, reopenedFromBlocked: Bool,
                                     opener: CraBrowser) -> CraBrowser? {
        peekPopups.append((url, tabID, reopenedFromBlocked))
        return peekPopupHost
    }
    var littleWindowLinks: [(url: String, tab: UUID)] = []
    func browserManagerOpensLittleWindow(url: String, fromTab tabID: UUID) -> Bool {
        littleWindowLinks.append((url, tabID))
        return true
    }
    var openedLinks: [(url: String, kind: CraLinkWindow, space: UUID?, incognito: Bool)] = []
    var capturedImages: [(point: NSPoint, tab: UUID)] = []
    func browserManagerOpenLink(_ url: String, in kind: CraLinkWindow, space: UUID?, fromIncognito: Bool) {
        openedLinks.append((url, kind, space, fromIncognito))
    }
    func browserManagerCaptureImage(at point: NSPoint, tabID: UUID) { capturedImages.append((point, tabID)) }
    var splitLinks: [(url: String, tab: UUID)] = []
    func browserManagerOpenLinkInSplit(_ url: String, fromTab tabID: UUID) { splitLinks.append((url, tabID)) }
    var backgroundTabs: [UUID] = []
    func browserManagerOpenedInBackground(_ tabID: UUID) { backgroundTabs.append(tabID) }
}
