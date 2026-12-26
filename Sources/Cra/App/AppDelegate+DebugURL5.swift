import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

/// cra://debug, part 5 of 6 (AppDelegate.handleInternalURL runs them in order). One long case,
/// split so that an edit compiles one part, not all of AppDelegate (docs/development.md).
extension AppDelegate {
    /// True when one of its commands took the URL, false to go on to the next part.
    func debugURL5(_ u: URL, _ dict: [String: String]) -> Bool {
        // selectTab=<tab id, or text in the tab's address>[&pinned=1]: that tab selected in the front window; with pinned=1 a
        // pinned tab or favorite, not a Today tab with the same address (#2004).
        if let v = dict["selectTab"] {
            let pool = store.allTabs().filter { dict["pinned"] != "1" || store.isPinned($0.id) }
            let t = UUID(uuidString: v) ?? pool.first { $0.tab?.url.contains(v) == true }?.id
            // window=<n> (oldest first): that browser window's selection instead of the front one's (#1499).
            let target = dict["window"] != nil ? debugWindow(dict) : main!
            if let t { store.selectTab(t, window: target.windowID) } else { CraLog.note("selectTab: no tab \(v)") }
            return true
        }
        // focusSpace=<title>&window=<n> (#1802): that browser window (oldest first) switches to the space, as a swipe in its
        // sidebar does.
        if let title = dict["focusSpace"] {
            if let id = store.orderedSpaces.first(where: { $0.title == title })?.id {
                let target = debugWindow(dict)
                store.focusSpace(id, window: target.windowID)
            } else { CraLog.note("focusSpace: no space \(title)") }
            return true
        }
        // pagesElsewhere=<label> (#1499): each browser window (oldest first), the pages it shows live and those it shows
        // as a blurred snapshot because another window has them: "pages elsewhere <label>: w0 live=n=one blurred=- | w1 …",
        // each page by its address's query.
        // activeWindow=<label> (#1499): the browser window in use, the one ⌘T and menu commands go to: "active window <label>: w<n>".
        if let label = dict["activeWindow"] {
            CraLog.note("active window \(label): w\(mainWindows.firstIndex { $0.windowID == store.activeWindowID }.map(String.init) ?? "-")")
            return true
        }
        // elsewhereCard=<label> (#2290): each browser window's pages with a card over the dimmed page, "elsewhere card <label>:
        // w0 cards=- | w1 cards=-". `&here=<n>` first brings window n's pages back to it, as a click in that window does.
        if let label = dict["elsewhereCard"] {
            if let n = dict["here"].flatMap(Int.init), mainWindows.indices.contains(n) { mainWindows[n].showPageHere() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                let line = self.mainWindows.enumerated().map { i, w in "w\(i) \(w.debugElsewhereCards)" }.joined(separator: " | ")
                CraLog.note("elsewhere card \(label): \(line)")
            }
            return true
        }
        // elsewhereLook=<label> (#2290): how each browser window draws a page another window has, "elsewhere look <label>:
        // w0 n=one:opacity=0.60 blur=0 fill=0.00 snapshot=1 | w1 -" (the snapshot's opacity, blurred, the page fill's alpha).
        if let label = dict["elsewhereLook"] {
            let line = mainWindows.enumerated().map { i, w in "w\(i) \(w.debugElsewhereLook)" }.joined(separator: " | ")
            CraLog.note("elsewhere look \(label): \(line)")
            return true
        }
        if let label = dict["pagesElsewhere"] {
            let line = mainWindows.enumerated().map { i, w in "w\(i) \(w.debugPagesElsewhere)" }.joined(separator: " | ")
            CraLog.note("pages elsewhere \(label): \(line)")
            return true
        }
        // closeRow=<tab id, or text in the tab's address>: what a click on the ✕ of that tab's row in the front
        // window does, whichever tab is open there ("Reopen tabs without switching to them").
        if let v = dict["closeRow"] {
            let t = UUID(uuidString: v) ?? store.allTabs().first { $0.tab?.url.contains(v) == true }?.id
            if let t { main.sidebarActions.archiveTab(t) } else { CraLog.note("closeRow: no tab \(v)") }
            return true
        }
        // Tab freezing with a short threshold (seconds) from now on, so it can be tried without
        // waiting: the minute's pass would otherwise take the votes back.
        if dict["freezingState"] != nil { for w in mainWindows { w.browsers.logFreezingStates() }; return true }
        if let s = dict["freezeTabs"].flatMap(Double.init) {
            freezeAfter = s
            let recent = BrowserManager.recentlyShown(in: mainWindows.map { $0.browsers })
            for w in mainWindows { w.browsers.freezeIdleTabs(hiddenLongerThan: s, recent: recent) }
            return true
        }
        // One tab-sleeping pass with a short threshold (seconds), so it can be tried without waiting
        // or opening 11 tabs: the 10 tabs used last aren't kept.
        if let s = dict["sleepTabs"].flatMap(Double.init) {
            for w in mainWindows { w.browsers.sleepIdleTabs(TabSleepPolicy(hiddenFor: s, keepsRecentTabs: false)) }
            return true
        }
        // closeSleptPages=1: the slept-page budget's pass now, not at the next minute (#616).
        if dict["closeSleptPages"] != nil { for w in mainWindows { w.browsers.closeSleptPages() }; return true }
        // windowsHeld=<label>: browser windows and Little Windows in memory, beside those open (ObserverBag.alive).
        if let label = dict["windowsHeld"] {
            CraLog.note("windows held \(label): \(ObserverBag.alive) in memory, \(mainWindows.count + littleWindows.count) open")
            return true
        }
        // What waking the Mac does (#275), without sleeping it: the cards re-read, one pass.
        if dict["sleep"] != nil { systemWillSleep(); return true }
        if dict["wake"] != nil { systemDidWake(); return true }
        // One memory-pressure sweep as if macOS reported this level (warning, critical), without
        // filling memory or waiting out the last sweep. The setting still decides.
        if let level = dict["memoryPressure"].flatMap(PerfSystemSample.Pressure.init(rawValue:)) {
            lastPressureSweep = nil
            sweepForMemoryPressure(level)
            return true
        }
        // Opens what normally needs a pointer or a held key, for screenshots.
        if let v = dict["downloads"] { main.sidebarUI.downloadsListOpen = v == "1"; return true }
        // downloadsHover=1|0: the pointer on the Library button or off it, as its tracking area tells the downloads list (#1747).
        if let v = dict["downloadsHover"] {
            main.sidebarUI.libraryHovered = v == "1"
            main.sidebarUI.downloadsHoverChanged()
            return true
        }
        // downloadsFolderFile=<name>: a file (a folder for a name ending in "/") in a test run's Downloads folder, as another
        // app leaves one; =-<name> deletes it (#1747); &in=desktop: on the Desktop of its throwaway home (`home`). downloadsHide=<name>: Hide from Cra on the hover list's row of that name.
        if let name = dict["downloadsFolderFile"] { DownloadsFolderWatcher.writeTestFile(named: name, onDesktop: dict["in"] == "desktop"); return true }
        if let name = dict["downloadsHide"] {
            guard let row = DownloadHistory.shared.recent().first(where: { $0.name == name }) else {
                CraLog.note("downloads hide \(name): no such row"); return true
            }
            DownloadHistory.shared.hide(row)
            CraLog.note("downloads hide \(name): hidden")
            return true
        }
        // downloadDestination=cancel: the downloads CRA_TEST_HOLD_DOWNLOAD_DESTINATION held answered as
        // a save panel's Cancel is (#491); =save&path=<file>: as a panel that saved there (#1091).
        if dict["downloadDestination"] == "cancel" { DownloadDestinations.debugAnswerHeld(nil); return true }
        if dict["downloadDestination"] == "save", let path = dict["path"] {
            DownloadDestinations.debugAnswerHeld(URL(fileURLWithPath: path)); return true
        }
        // downloadFinishLate=<seconds>: Chromium's "finished" reports reach the windows that much later (#1948).
        if let v = dict["downloadFinishLate"].flatMap(TimeInterval.init) { MainWindowController.debugFinishLate = v; return true }
        // What a running download's menu does (pause, resume, cancel), to the newest one in
        // progress; `downloadState` logs how the rows read (#272).
        if let v = dict["download"] {
            // hide: Hide from Arc on the newest download still listed as live, cancelled or failed ones too (#1172).
            if v == "hide" {
                if let l = DownloadHistory.shared.live.last { DownloadHistory.shared.hide(.live(l)) }
                return true
            }
            let actions: [String: CraDownloadControl] = ["pause": .pause, "resume": .resume, "cancel": .cancel]
            if let action = actions[v], let l = DownloadHistory.shared.live.last(where: \.running) {
                DownloadHistory.shared.control(l.id, action)
            }
            return true
        }
        // deleteTestZone: a test copy's CloudKit zone (CRA_SYNC_CLOUDKIT_ZONE) goes, never CraSync (#1670).
        if dict["sync"] == "deleteTestZone" {
            Task { @MainActor [weak self] in
                guard let self else { return }
                CraLog.note("sync deleteTestZone: \(await composition.sync.deleteTestZone())")
            }
            return true
        }
        // What the Dock tile and the ⌘-Tab switcher show for Cra (#319).
        // What the last look at the sync folder found, and whether a mix is being waited out (#378).
        if let label = dict["sync"] { CraLog.note("sync \(label): \(composition.sync.readout())"); return true }
        // handoff=<label>: the page Handoff offers the user's iPhone now (#745).
        if let label = dict["handoff"] { CraLog.note("handoff \(label): \(handoff.offered?.absoluteString ?? "none")"); return true }
        if let label = dict["dockTile"] {
            let readout = AppIconManager.shared.dockTileReadout()
            CraLog.note("dock tile \(label): \(readout)")
            // The same readout once more, ending at the badge's count, as web-store-install-dock-badge (#491) reads it:
            // the icon fields after it (sets, given: app-icon-segments-dock, #739) end the line above.
            if let icon = readout.range(of: " sets=") { CraLog.note("dock tile \(label): \(readout[..<icon.lowerBound])") }
            return true
        }
        // dockTileArt=<label>: whether the Dock was given the pick as macOS draws it in the icon style (#1399);
        // iconStyleChanged=1: what a change of the icon style in System Settings does.
        if let label = dict["dockTileArt"] { CraLog.note("dock tile art \(label): \(AppIconManager.shared.dockTileArtReadout())"); return true }
        // appIconSystemDark=1|0: macOS's Light or Dark as a pick on the Auto background sees it (#1399).
        if let v = dict["appIconSystemDark"] {
            AppIconManager.shared.systemDarkForTest = v == "1"
            AppIconManager.shared.systemAppearanceChanged()
            return true
        }
        // dockTileKept=<label>: whether the pick's drawing is kept for the Dock tile plug-in, and whether Cra's defaults,
        // which the plug-in reads, name it: "1 record=leave" for a pick that isn't remembered (#1399).
        if let label = dict["dockTileKept"] { AppIconManager.shared.logKeptDrawing(label); return true }
        // settingsIconTiles=<label>: Settings ▸ Icon's tiles, and how many lie outside its window (PR #1410).
        if let label = dict["settingsIconTiles"] { CraLog.note(AppIconPickerLayout.readout(label, window: settingsWindow)); return true }
        if dict["iconStyleChanged"] != nil { AppIconManager.shared.iconStyleChanged(); return true }
        // appIcon=<id>: picks an icon without remembering it; bundleIcon=<label>: Finder's icon on the app.
        if let id = dict["appIcon"] { AppIconManager.shared.select(id, remember: false); return true }
        // appIconMark=<mark>, appIconBackground=<background>: Settings ▸ Icon's two rows, also without remembering;
        // appIconSelected=<label>: "app icon <label>: <id>", the icon in use (#1399).
        if let mark = dict["appIconMark"] { AppIconManager.shared.pick(mark: mark, remember: false); return true }
        if let background = dict["appIconBackground"] { AppIconManager.shared.pick(background: background, remember: false); return true }
        if let label = dict["appIconSelected"] { CraLog.note("app icon \(label): \(AppIconManager.shared.selectedID)"); return true }
        if let label = dict["bundleIcon"] { AppIconManager.shared.logBundleIcon(label); return true }
        // bundleIconPut=<id>: that icon on Cra.app as 0.1.54 put it, for a launch to take off (#724).
        if let id = dict["bundleIconPut"] { AppIconManager.shared.putBundleIconForTest(id); return true }
        // How far the open downloads list's hover reaches below its rows, and what a press there hits (#575).
        // fakeScreenshot=<name>: a small picture in ~/Pictures carrying macOS's screen-capture mark, as
        // ⇧⌘4 leaves one, for Spotlight to find; fakeScreenshot=-<name> deletes it again.
        if let name = dict["fakeScreenshot"] {
            ScreenshotWatcher.writeFakeScreenshot(named: name)
            return true
        }
        // spotlitScreenshot=<name>: a screenshot as Spotlight reports one, given to the list without Spotlight, which doesn't
        // index a scenario's files on every Mac (#1468). mediaLibraryOn=1|0: Library ▸ Media's Show Media pressed, or not.
        if let name = dict["spotlitScreenshot"] {
            ScreenshotWatcher.shared.addSpotlitForTests(named: name)
            return true
        }
        // mediaIntroduction=<label>[&close=1]: "media introduction <label>: card=1|0 empty=<title> search=<alpha>", what
        // Library ▸ Media shows, half a second after its × with close=1 (#2320).
        if let label = dict["mediaIntroduction"] {
            let list = (main.shell.sidebarHost as? SidebarView)?.debugLibrary
            if dict["close"] == "1" { _ = list?.debugMediaIntroduction(close: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                CraLog.note("media introduction \(label): \(list?.debugMediaIntroduction(close: false) ?? "no library")")
            }
            return true
        }
        if let v = dict["mediaLibraryOn"] { store.settings.mediaLibraryEnabled = v == "1"; return true }
        // screenshotQuery=<label>: "screenshot query <label>: scope=<folders> values=<attributes> results=<n> read=<n>",
        // where Spotlight looks for screenshots, the dates it gathers with its results, and how many of them the list read.
        if let label = dict["screenshotQuery"] { ScreenshotWatcher.shared.logQuery(label); return true }
        // libraryDownloads=<label>: Library ▸ Downloads' finished rows, newest first, as "name: line under it" (#898).
        if let label = dict["libraryDownloads"] {
            // &incognito=1: an incognito window's list (#899).
            let rows = DownloadHistory.shared.library(query: "", incognito: dict["incognito"] == "1").compactMap { row -> String? in
                guard case .finished(let e) = row else { return nil }
                return e.name + ": " + DownloadRowMenu.libraryDetail(for: e)
            }
            CraLog.note("library downloads \(label): \(rows.joined(separator: " | "))")
            return true
        }
        // downloadsList=<label>: the hover list's rows, oldest first, screenshots and the Downloads folder's files marked
        // (Arc's Library button); &incognito=1: an incognito window's.
        if let label = dict["downloadsList"] {
            let rows = DownloadHistory.shared.recent(incognito: dict["incognito"] == "1").map { row -> String in
                if case .finished(let e) = row, DownloadHistory.shared.isScreenshot(e) { return "screenshot:" + row.name }
                if case .finished(let e) = row, DownloadHistory.shared.isFolderFile(e) { return "folder:" + row.name }
                return row.name
            }
            CraLog.note("downloads list \(label): \(rows.joined(separator: " | "))")
            return true
        }
        // downloadBadge=<label> (#1747): the Library button's badge through a download that runs and finishes with a file,
        // and whether it marks the finish with a check (Arc's doesn't).
        if let label = dict["downloadBadge"] {
            CraLog.note("download badge \(label): \((main.sidebarUI.libraryAnchor as? LibraryButtonView)?.debugFinishBadge() ?? "no button")")
            return true
        }
        // downloadMotion=<label> (#1747): how the download on the Library button last came or went, whether it shows there
        // or in the open list, and whether that list is open.
        if let label = dict["downloadMotion"] {
            let motion = (main.sidebarUI.libraryAnchor as? LibraryButtonView)?.motionReadout ?? "no button"
            CraLog.note("download motion \(label): \(motion) list=\(main.sidebarUI.downloadsListOpen ? "open" : "closed")")
            return true
        }
        if let hold = dict["downloadLandingHold"] { DownloadLandingPanel.debugHeld = hold == "1"; return true }
        // downloadLanding=<label>[&press=1] (#2320): the Library button over the page while the sidebar is hidden, from the
        // window's left and bottom, then a click on it.
        if let label = dict["downloadLanding"] {
            CraLog.note("download landing \(label): \(main.downloadLanding?.readout ?? "none")")
            if dict["press"] == "1" { main.downloadLanding?.press() }
            return true
        }
        // sidebarSlow=<n> (#1747): the sidebar's window plays its animations n times slower (1 is back to normal), so
        // windowPicture= can catch what lies between two states.
        if let times = dict["sidebarSlow"].flatMap(Float.init) {
            main.sidebarUI.libraryAnchor?.window?.contentView?.layer?.speed = 1 / max(times, 1)
            return true
        }
        // downloadsDockWait=<label> (#1747): the hover checks see the pointer on the Library button, then in the bar beside it,
        // and "downloads dock wait <label>: open=<0|1> after0.3=<open|closed> after0.8=<open|closed>" says whether the list
        // opened and how long it stayed. The real pointer comes back after.
        if let label = dict["downloadsDockWait"] {
            guard let library = main.sidebarUI.libraryAnchor, let dock = library.superview, let w = library.window else {
                CraLog.note("downloads dock wait \(label): no button"); return true
            }
            let ui = main.sidebarUI
            func put(_ p: NSPoint) {
                PointerHover.pointer = { win in win === w ? p : win.convertPoint(fromScreen: w.convertPoint(toScreen: p)) }
                PointerHover.sweep(window: w)
            }
            put(library.convert(NSPoint(x: library.bounds.midX, y: library.bounds.midY), to: nil))
            let after: (Double, @escaping @MainActor () -> Void) -> Void = { s, run in
                DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { run() } }
            }
            after(0.6) {
                let opened = ui.downloadsListOpen
                put(dock.convert(NSPoint(x: dock.bounds.midX, y: dock.bounds.midY), to: nil))
                after(0.3) {
                    let soon = ui.downloadsListOpen
                    after(0.5) {
                        CraLog.note("downloads dock wait \(label): open=\(opened ? 1 : 0) after0.3=\(soon ? "open" : "closed") after0.8=\(ui.downloadsListOpen ? "open" : "closed")")
                        PointerHover.useRealPointer()
                        PointerHover.sweep(window: w)
                    }
                }
            }
            return true
        }
        if let label = dict["downloadsTray"] {
            let trayView = main.sidebarUI.downloadsTray as? DownloadsTrayView
            let tray = trayView?.hoverReadout ?? "none"
            // &row=hover|press|release|leave (#896): the first row after that pointer event, and its fill.
            let row = dict["row"].map { " " + (trayView?.debugFirstRow($0) ?? "row=none") } ?? ""
                + (dict["running"].map { " " + (trayView?.debugLiveRow($0) ?? "live row=none") } ?? "")
                + (dict["drag"].map { " " + (trayView?.debugDragImage(to: $0) ?? "drag=none") } ?? "")
            // &cover=1 (#1747): where the list ends, and whether the player and the banner show under it.
            let cover = dict["cover"] == "1" ? "; " + ((main.shell.sidebarHost as? SidebarView)?.debugTrayCover ?? "no sidebar") : ""
            CraLog.note("downloads tray \(label): open=\(main.sidebarUI.downloadsListOpen) \(tray)\(row)\(cover)")
            return true
        }
        if let label = dict["downloadState"] {
            // until=progress: once a download has bytes in (10 s at most), as GitHub's virtual Mac took the readout
            // before the first 64 KB had come.
            if dict["until"] == "progress", (DownloadHistory.shared.progress() ?? 0) == 0, (Int(dict["tries"] ?? "50") ?? 0) > 0 {
                var next = dict
                next["tries"] = String((Int(dict["tries"] ?? "50") ?? 0) - 1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    MainActor.assumeIsolated { _ = self.debugURL5(u, next) }
                }
                return true
            }
            let rows = DownloadHistory.shared.live.map { DownloadRow.subtitle($0.row, now: Date(), host: $0.host) }
            // &hosts=1 (#1747): where each listed download came from, as the bridge reported its address.
            let hosts = DownloadHistory.shared.live.map { $0.host ?? "none" }
            let progress = DownloadHistory.shared.progress().map { String(format: "%.3f", $0) } ?? "none"
            // finished: downloads reported finished in this launch, across windows (an old one from the
            // profile's history must not be one).
            let finished = mainWindows.reduce(0) { $0 + $1.finishedDownloadCount }
            // bin: the file over the Library button, and what its edge takes (#491).
            let bin = (main.sidebarUI.libraryAnchor as? LibraryButtonView)?.binReadout ?? "none"
            CraLog.note("download state \(label): running=\(DownloadHistory.shared.hasRunningDownloads) progress=\(progress) rows=\(rows) bin=\(bin) finished=\(finished)\(dict["hosts"] == "1" ? " hosts=\(hosts)" : "")")
            return true
        }
        // What the guards a running download holds would do now: ⌘Q's question, the automatic update
        // restart's wait and Install and Relaunch's question (#272). Downloads Cra doesn't list must
        // hold none of them (#491).
        // updaterRelaunch=<button>: Install and Relaunch clicked in the updater window and <button> of its
        // question clicked, see SoftwareUpdater.debugRelaunchClick (X, 17 Nov 2026).
        if let button = dict["updaterRelaunch"] { SoftwareUpdater.shared.debugRelaunchClick(answer: button); return true }
        // updaterPlace=<label>&step=…: where the updater window opens and stays, see SoftwareUpdater.debugPlace (#2749).
        if let label = dict["updaterPlace"] { SoftwareUpdater.shared.debugPlace(dict["step"] ?? "read", label: label); return true }
        // updaterOffer=<label>&phase=offer|checking: the updater window's size in that state (#1890).
        if let label = dict["updaterOffer"] {
            SoftwareUpdater.shared.debugUpdaterWindow(label: label, offer: dict["phase"] != "checking"); return true
        }
        if let label = dict["downloadGuards"] {
            // What a download holds: "Quit Cra?", asked with no download too (#1999), is quitPrompt's readout.
            let quit = Self.debugName(quitPrompt(source: .appMenu, downloadsOnly: true))
            let relaunch = SoftwareUpdater.shared.relaunchAsksAboutDownloads ? "asks" : "none"
            CraLog.note("download guards \(label): quit=\(quit) autoUpdate=\(autoUpdateBlocker() ?? "none") installAndRelaunch=\(relaunch)")
            return true
        }
        // quitPrompt=<label>: what each way of quitting asks first, and the setting (#1999). ⌘Q and Cra ▸ Quit ask
        // "Quit Cra?" while Warn before quitting is on; a quit Apple Event and the menu bar item's Quit don't.
        if let label = dict["quitPrompt"] {
            let sources: [(String, MenuBarMode.QuitSource)] = [("appMenu", .appMenu), ("appleEvent", .appleEvent), ("menuBarItem", .menuBarItem)]
            let asks = sources.map { "\($0.0)=\(Self.debugName(quitPrompt(source: $0.1)))" }.joined(separator: " ")
            CraLog.note("quit prompt \(label): \(asks) warn=\(store.settings.warnBeforeQuitting ? 1 : 0)")
            return true
        }
        // The sidebar as if Cra were in front (1) or behind (0), until the app's next activation change:
        // a background test copy is in either state depending on what it was sent.
        if let v = dict["appActive"] { main.sidebarUI.appActive = v == "1"; return true }
        // raise=firstResponderAfterResigning: AppKit's "-_newFirstResponderAfterResigning is not a valid
        // message outside of …" from the run loop, as a focus change raised it in 0.1.53's crash reports
        // (crash-first-responder-after-resigning); Cra logs it and keeps running.
        if dict["raise"] == "firstResponderAfterResigning" {
            let window = main.window
            RunLoop.main.perform(inModes: [.common]) {
                _ = window?.perform(NSSelectorFromString("_newFirstResponderAfterResigning"))
            }
            return true
        }
        // staleFilePromise=1: a file promise on the drag pasteboard whose delegate is gone, as a drag that wrote one
        // (NSFilePromiseProvider) leaves it after the drop; quitting must not crash on it (crash-quit-file-promise).
        if dict["staleFilePromise"] != nil {
            let gone = DragPasteboardPromises.leaveStalePromise()
            CraLog.note("stale file promise: on the drag pasteboard, delegate \(gone ? "gone" : "still there")")
            return true
        }
        // prewarmCopy=whole|refused|helper-failed: a clone of this app run as a staged update is (UpdatePrewarmer),
        // whole, with an empty Cra Framework that can't load, or with a renderer helper that doesn't start (as one macOS
        // refused the framework to dies). A whole copy must come out warm with its files kept, the others with their
        // files swapped for fresh ones, as a staged update macOS refused is before Sparkle installs it
        // (crash-update-relaunch-library-denied).
        if let kind = dict["prewarmCopy"] {
            debugPrewarmCopy(emptyFramework: kind == "refused", failingHelper: kind == "helper-failed", label: kind)
            return true
        }
        // Settings ▸ Privacy sharing now, not in 30 s or tomorrow (only with CRA_SHARING_ENDPOINT
        // in a test copy): stats sends the usage report, checkin the daily install check-in,
        // crash looks for new crash reports, on and off tick and untick onboarding's
        // "Help improve Cra" row, send-on and send-off flip "Send anonymous data to Cra".
        if let v = dict["sharing"] {
            if v == "stats" { SharingService.shared.sendStatsIfDue(force: true) }
            if v == "checkin" { SharingService.shared.sendCheckInIfDue(force: true) }
            if v == "crash" { SharingService.shared.checkCrashReports() }
            if v == "on" { store.settings.setSharesToImproveCra(true) }
            if v == "card-share" { SharingCard.answer(share: true) }
            if v == "card-close" { SharingCard.answer(share: false) }
            if v == "off" { store.settings.setSharesToImproveCra(false) }
            if v == "send-on" { store.settings.sendAnonymousData = true }
            if v == "send-off" { store.settings.sendAnonymousData = false }
            return true
        }
        // Settings ▸ Privacy ▸ Fingerprinting protection on or off, as its switch sets it.
        if let v = dict["fingerprinting"] { store.settings.fingerprintingProtection = v == "on"; return true }
        // Settings ▸ Privacy without the pointer (#507): blockLists=<address,…>|none sets the added
        // block lists, blockAds=on|off both offline sources.
        if let url = dict["toggleSiteFilters"], let host = AppSettings.filterHost(url) {
            store.settings.toggleFilters(on: host)
            return true
        }
        if let v = dict["blockLists"] { store.settings.customBlocklists = v == "none" ? [] : v.split(separator: ",").map(String.init); return true }
        if let v = dict["blockAds"] {
            store.settings.blockAdsAndTrackers = v == "on"
            CraLog.note("block ads and trackers: \(v == "on" ? "on" : "off")")
            return true
        }
        // adBlocker=cra|uBlockOrigin: Settings ▸ Privacy ▸ Ad blocker, as its picker sets it.
        if let choice = dict["adBlocker"].flatMap(AdBlocker.init(rawValue:)) {
            store.settings.adBlocker = choice
            CraLog.note("ad blocker: \(choice.rawValue)")
            return true
        }
        // uBlockOrigin=<label>: what the Privacy pane's uBlock Origin row shows ("ublock origin <label>: …"); run=install,
        // =replace and =removeOld press its Install…, Replace… and Remove Old Copy.
        if let label = dict["uBlockOrigin"] {
            let install = UBlockOriginInstall.shared
            switch dict["run"] {
            case "install": install.install(using: { [weak self] in self?.installCrx($0) })
            case "replace": install.replaceOldCopy(using: { [weak self] in self?.installCrx($0) })
            case "removeOld": install.removeOldCopy(from: install.profilesWithBoth)
            default: break
            }
            CraLog.note("ublock origin \(label): installed=\(install.installed?.version ?? "-") copies=\(install.copies) phase=\(install.phase) "
                        + "adBlocker=\(store.settings.adBlocker.rawValue) craBlocking=\(store.settings.craBlocks(on: .chromium) ? 1 : 0) "
                        + "safariEngine=\(store.settings.craBlocks(on: .webKit) ? 1 : 0)")
            return true
        }
        // personalFilters=<text, \n between lines>|none: Settings ▸ Privacy ▸ Advanced… ▸ My filters, saved and in use.
        if let v = dict["personalFilters"] {
            store.settings.personalBlockFilters = v == "none" ? nil : v.replacingOccurrences(of: "\\n", with: "\n")
            store.settings.personalFiltersEnabled = v != "none"
            return true
        }
        // blockFilters=<label>: the Block lists sheet's My filters, "block filters <label>: pane=privacy sheet=1 editing=1 keys=1
        // cursor=<at>/<length> visible=1 saved=<filters, ⏎ between lines>" (keys: the editor has them; visible: it is inside the
        // sheet's scroll view). type=<text> types it there first; press=done|cancel|save is that button.
        if let label = dict["blockFilters"] {
            let window = settingsWindow?.attachedSheet
            let editor = window?.firstResponder as? FilterTextView
            if let text = dict["type"] { editor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            let lists = settingsController?.blockLists
            switch dict["press"] {
            case "done": lists?.done(store)
            case "cancel": lists?.draft = nil
            case "save": lists?.save(store)
            default: break
            }
            let clip = editor?.enclosingScrollView?.superview?.enclosingScrollView?.contentView
            let visible = editor.flatMap { e in clip.map { $0.bounds.contains(e.convert(e.visibleRect, to: $0)) && !e.visibleRect.isEmpty } }
            CraLog.note("block filters \(label): pane=\(debugSettingsPane ?? "-") sheet=\(window == nil ? 0 : 1) "
                        + "editing=\(lists?.draft == nil ? 0 : 1) keys=\(editor == nil ? 0 : 1) "
                        + "cursor=\(editor.map { "\($0.selectedRange().location)/\(($0.string as NSString).length)" } ?? "-") "
                        + "visible=\(visible == true ? 1 : 0) "
                        + "saved=\((store.settings.personalBlockFilters ?? "-").replacingOccurrences(of: "\n", with: "⏎"))")
            return true
        }
        // blockListCounts=<label>: the rule counts the Privacy pane and its Advanced… sheet show, as they read them.
        if let label = dict["blockListCounts"] {
            let lists = BlockLists.shared
            var parts = ["inUse=" + (lists.inUse.map { BlockListCount.inUse(rules: $0.rules, lists: $0.lists) } ?? "-")]
            for source in BlockLists.builtInSources { parts.append("\(source)=\(lists.builtInCounts[source]?.summary ?? "-")") }
            for address in store.settings.customBlocklists {
                parts.append("\(URL(string: address)?.lastPathComponent ?? "?")=\(lists.count(address)?.summary ?? "-")")
            }
            parts.append("mine=\(lists.personalCount(store.settings.personalBlockFilters).summary)")
            CraLog.note("block list counts \(label): " + parts.joined(separator: " | "))
            return true
        }
        if let v = dict["banner"] { SoftwareUpdater.shared.debugUpdated(v == "none" ? nil : v); return true }
        // updatedCard=<label>: the "Cra updated!" card's rows ("updated card <label>: …"); press=<row>
        // (whatsNew, star, sponsor) presses one as a click does.
        if let label = dict["updatedCard"] {
            let u = SoftwareUpdater.shared
            if let press = dict["press"] {
                switch UpdatedCardRow(rawValue: press) {
                case .whatsNew?: u.openReleaseNotes()
                case .star?: u.openRepository()
                case .sponsor?: u.openSponsors()
                case nil: CraLog.note("updated card \(label): no row \(press)")
                }
                return true
            }
            let rows = u.updatedTo == nil ? "none" : u.updatedRows.map(\.title).joined(separator: " | ")
            CraLog.note("updated card \(label): \(rows) (height \(UpdatedCard.height(rows: u.updatedRows.count)))")
            return true
        }
        if let v = dict["bannerReady"] { SoftwareUpdater.shared.debugReady(v == "none" ? nil : v); return true }
        // bannerFound=<version>|none: "New Cra Version Available", as a scheduled check found it with Sparkle's session over (#2002).
        if let v = dict["bannerFound"] { SoftwareUpdater.shared.debugFound(v == "none" ? nil : v); return true }
        // updateNotice=<label>: what the update banner says ("update notice <label>: …"); =click clicks it, as
        // for a Cra.app replaced while it runs (app-replaced-while-running); =check reads Cra.app's Info.plist on disk
        // as Cra coming forward does (a test copy in the background is never active, so the 30 s check skips it).
        if let v = dict["updateNotice"] {
            let u = SoftwareUpdater.shared
            if v == "check" { u.checkInstalledBundle(); return true }
            if v == "click" { if let n = u.notice { u.act(on: n) } else { CraLog.note("update notice click: none") }; return true }
            // =hover: whether the banner's ✕ shows with the pointer away and over it; =close also clicks it (#2002).
            // =motion: what moved as the banner came in and moves in it now: "path,transform.scale,…", or "none".
            if v == "motion" {
                CraLog.note("update banner motion: " + ((main.shell.sidebarHost as? SidebarView)?.debugUpdateBannerMotion ?? "no sidebar"))
                return true
            }
            if v == "hover" || v == "close" {
                let line = (main.shell.sidebarHost as? SidebarView)?.debugUpdateBannerClose(press: v == "close") ?? "no sidebar"
                CraLog.note("update banner \(v): \(line)")
                return true
            }
            CraLog.note("update notice \(v): \(u.notice.map { "\($0.title) \($0.subtitle) (\($0.version))" } ?? "none")")
            return true
        }
        // switcher=held: open as from ⌃Tab with ⌃ held, so keys go to it and letting go switches (#696);
        // hold=command: with ⌘ instead, as Next Recent Tab set to ⌘D is (#2366). switcher=state logs the selected card.
        // switcherEscapeDown=1|0: Esc down or up as the keyboard's state has it, with no key press coming to Cra (#2366).
        // switcherKeysHeld=control: the next ⌃Tab finds ⌃ held, as a hand on it does, until the switcher closes (#1759).
        if let held = dict["switcherKeysHeld"] { TabSwitcher.debugKeysHeld = held == "control" ? .control : nil; return true }
        if let v = dict["switcherEscapeDown"] { TabSwitcher.debugEscapeDown = v == "1"; return true }
        // switcherPoint=<n>: the pointer moves over that card, the first being 0 (#2320).
        if let n = dict["switcherPoint"].flatMap(Int.init) { main.tabSwitcher.point(at: n); return true }
        if dict["switcher"] == "state" { main.debugTabSwitcherState(); return true }
        // switcher=slide: how the cards slid after the last one closed (#2473), "tab switcher slide: 01111 moving=01111".
        if dict["switcher"] == "slide" {
            CraLog.note("tab switcher slide: \((main.tabSwitcherPanelIfLoaded?.contentView as? TabSwitcherView)?.lastSlide ?? "none")")
            return true
        }
        // window=<n> (oldest first, #1910): that browser window's switcher instead of the front one's.
        if let mode = dict["switcher"] {
            let target = dict["window"] != nil ? debugWindow(dict) : main!
            target.debugTabSwitcher(action: mode == "all" ? "recentTabAllSpaces" : "recentTab", held: mode != "held" ? [] : dict["hold"] == "command" ? .command : .control)
            return true
        }
        // modifierFlags=<bits>: keys held or let go, a flagsChanged event through the app's queue.
        if let bits = dict["modifierFlags"].flatMap(UInt.init), let w = main.window {
            TestGesture.flags(NSEvent.ModifierFlags(rawValue: bits), in: w)
            return true
        }
        // The Site Control Center's Safari's Engine switch for the focused page, without the pointer.
        if let v = dict["safariEngine"] { main.debugChooseSafariEngine(v == "on"); return true }
        // siteEngines=<label> logs Settings ▸ Advanced's list of sites with a chosen engine (#1203), "site engines
        // <label>: github.com=webkit,netflix.com=chromium"; with forget=<site> its row's remove button first.
        if let label = dict["siteEngines"] {
            if let site = dict["forget"] { PageEngines.forget(site) }
            let rows = PageEngines.choices.siteEngines.map { "\($0.site)=\($0.engine == .webKit ? "webkit" : "chromium")" }
            CraLog.note("site engines \(label): \(rows.isEmpty ? "none" : rows.joined(separator: ","))")
            return true
        }
        // webEngine=<label> logs Settings ▸ General's Web engine, "web engine <label>: setting webkit, menu WebKit,
        // items Chromium 21x16,WebKit 21x16" (each item's image size, the logo and the gap after it, or "no logo"; menu none while General isn't
        // showing); with pick=<title> that menu item is chosen first, as a click in the open menu would.
        // settingsRows=<label>&find=<title>|<title>…: "settings rows <label>: <title>=shown|hidden, …", whether the open
        // Settings pane holds a row by that title (SettingsShownRows; SettingsGate hides rows, 10 Dec 2026).
        if let label = dict["settingsRows"] {
            let titles = (dict["find"] ?? "").split(separator: "|").map(String.init)
            CraLog.note("settings rows \(label): " + titles.map { "\($0)=\(SettingsShownRows.contains($0) ? "shown" : "hidden")" }.joined(separator: ", "))
            return true
        }
        // settingsPictures=<label>&find=<title>|<title>…: "settings pictures <label>: <title>=picture|none|hidden", whether
        // each shown row of the open Settings page carries a picture (Victor, 11 Dec 2026).
        if let label = dict["settingsPictures"] {
            let titles = (dict["find"] ?? "").split(separator: "|").map(String.init)
            CraLog.note("settings pictures \(label): " + titles.map {
                "\($0)=\(!SettingsShownRows.contains($0) ? "hidden" : SettingsShownRows.hasPicture($0) ? "picture" : "none")"
            }.joined(separator: ", "))
            return true
        }
        // settingsLayout=<label>: "settings layout <label>: ok" when every shown row of the open Settings page starts at the
        // page's left edge and no card mixes rows with and without pictures, the rows out of line otherwise.
        if let label = dict["settingsLayout"] {
            let problems = SettingsRowLayout.problems()
            CraLog.note("settings layout \(label): " + (problems.isEmpty ? "ok, \(SettingsRowLayout.rows.count) rows" : problems.joined(separator: "; ")))
            return true
        }
        // densityRedraws=<label>: "density redraws <label>: <n>, <m> rows made", how many sidebar lists took a new tab size
        // since Cra started (SpaceListView.densityChanged): the ones in sight, not every space's in every window. And how
        // many rows they made again for it: the rest took it in place.
        if let label = dict["densityRedraws"] {
            CraLog.note("density redraws \(label): \(SpaceListView.densityRedraws), \(SpaceListView.densityRowsMade) rows made")
            return true
        }
        // tilesPainted=reset, then tilesPainted=<label>: "tiles painted <label>: <n>", how many favorite tiles a sync has
        // painted since: a settings change that shows in none paints none.
        if let label = dict["tilesPainted"] {
            if label == "reset" { FavoriteTileView.painted = 0; return true }
            CraLog.note("tiles painted \(label): \(FavoriteTileView.painted)")
            return true
        }
        // rowsAsNew=<label>: "rows as new <label>: same=<n> different=<n> …", the shown list's rows against rows made now.
        if let label = dict["rowsAsNew"] {
            CraLog.note("rows as new \(label): \(SpaceListView.debugRowsAsNew(ui: main.sidebarUI))")
            return true
        }
        // settingsMount=<label>: "settings mount <label>: 7 of 20 rows at first, all drawn", how many rows the Settings page
        // opened last had at first (SettingsRowStaging), and whether the rest have come.
        if let label = dict["settingsMount"] {
            CraLog.note("settings mount \(label): \(SettingsRowMount.latest?.readout ?? "no page")")
            return true
        }
        // settingsPageDrawn=<label>: "settings page drawn <label>: 1", 0 once the Settings window has closed.
        if let label = dict["settingsPageDrawn"] {
            let drawn = (settingsWindow?.windowController as? SettingsWindowController)?.debugDrawsPage == true
            CraLog.note("settings page drawn \(label): \(drawn ? 1 : 0)")
            return true
        }
        // settingsBuilds=reset, then settingsBuilds=<label>: "settings builds <label>: <n> rows: <title>, …", the rows of the
        // open Settings page built since (SettingsRowBuilds). One change builds only the rows it shows in.
        if let label = dict["settingsBuilds"] {
            if label == "reset" { SettingsRowBuilds.reset(); return true }
            let built = SettingsRowBuilds.counts.keys.sorted()
            CraLog.note("settings builds \(label): \(built.count) rows\(built.isEmpty ? "" : ": " + built.joined(separator: ", "))")
            return true
        }
        // settingsLabels=<label>: "settings labels <label>: Corners 1, Height 1, Text 1", how many lines each probed label on
        // the open Settings page takes (SettingsLabelLines), by name.
        if let label = dict["settingsLabels"] {
            let lines = SettingsLabelLines.lines.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
            CraLog.note("settings labels \(label): " + (lines.isEmpty ? "none" : lines.joined(separator: ", ")))
            return true
        }
        // settingsSwitches=<label>: "settings switches <label>: <n> macOS switches, <m> on", the system's own switches on the
        // open Settings page (#1772); Cra drew its own before, so there were none.
        if let label = dict["settingsSwitches"] {
            func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
            let switches = settingsWindow?.contentView.map { views($0).compactMap { $0 as? NSSwitch } } ?? []
            CraLog.note("settings switches \(label): \(switches.count) macOS switches, \(switches.filter { $0.state == .on }.count) on")
            return true
        }
        // maxReason=<label>: "max reason <label>: in view at 300-330 of 600, <why>", whether the open Max page shows why its
        // switches can't turn on without scrolling (#1964); "none" while Apple Intelligence runs.
        if let label = dict["maxReason"] {
            CraLog.note(MaxReasonProbe.readout(label, height: settingsWindow?.contentView?.bounds.height ?? 0))
            return true
        }
        if let label = dict["webEngine"] {
            func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
            let menu = settingsWindow?.contentView.flatMap { root in
                views(root).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "Web engine" }
            }
            if let pick = dict["pick"], let menu, let item = menu.item(withTitle: pick) {
                menu.select(item)
                if let action = menu.action { NSApp.sendAction(action, to: menu.target, from: menu) }
            }
            let items = menu?.itemArray.map { "\($0.title) \($0.image.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "no logo")" }
            CraLog.note("web engine \(label): setting \(PageEngines.defaultEngine == .webKit ? "webkit" : "chromium"), "
                + "menu \(menu?.titleOfSelectedItem ?? "none")" + (items.map { ", items " + $0.joined(separator: ",") } ?? ""))
            return true
        }
        // languageMenu=<label>: "language menu <label>: running en, setting none, menu Same as Mac, restart 0, items …" of
        // Settings ▸ General's Language (#2539); with pick=<title> that item is chosen first, as a click would.
        if let label = dict["languageMenu"] {
            func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
            let menu = settingsWindow?.contentView.flatMap { root in
                views(root).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == L10n.tr("Language") }
            }
            if let pick = dict["pick"], let menu, let item = menu.item(withTitle: pick) {
                menu.select(item)
                if let action = menu.action { NSApp.sendAction(action, to: menu.target, from: menu) }
            }
            let items = menu?.itemArray.filter { !$0.isSeparatorItem }.map(\.title) ?? []
            CraLog.note("language menu \(label): running \(L10n.language), setting \(store.settings.language ?? "none"), "
                + "menu \(menu?.titleOfSelectedItem ?? "none"), restart \(CraLocalization.needsRestart(chosen: store.settings.language) ? 1 : 0), "
                + "items \(items.joined(separator: ","))")
            return true
        }
        // The protected video prompt of a mixed site's page: state, Once, Always, close, row.
        if let step = dict["protectedVideo"] { main.debugProtectedVideo(step, label: dict["step"] ?? ""); return true }
        // Script in Cra's isolated world of the focused page: "Cra isolatedJS → <result>" on stdout.
        if let js = dict["isolatedJS"] {
            let params = String(decoding: (try? JSONSerialization.data(withJSONObject: ["expression": js, "returnByValue": true])) ?? Data(), as: UTF8.self)
            main.currentBrowser?.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, error in
                NSLog("Cra isolatedJS → %@", result ?? "error: \(error ?? "?")")
            }
            return true
        }
        // pipBackToTab=1: the ↖ (back to tab) button of the system's Picture in Picture window, as
        // WebKit reports it for the WebKit page whose video is out (#585).
        if dict["pipBackToTab"] != nil {
            for rt in main.browsers.runtimes.values { (rt.browser as? WebKitBrowser)?.debugPressPictureInPictureBackToTab() }
            return true
        }
        // nowPlayingHits=<label>: what a click on the front island's artwork, title, artist, times and bottom edge lands on,
        // "island hits <label>: cover=NowPlayingCoverView title=card artist=card times=card edge=card moves=0" when the card
        // takes every click its controls don't (#1657). nowPlayingClick=<spot>: a click on one of those spots through the
        // event queue, as clickAt's.
        if let label = dict["nowPlayingHits"] {
            CraLog.note("island hits \(label): \((main.shell.sidebarHost as? SidebarView)?.debugIslandHits ?? "none")")
            return true
        }
        if let spot = dict["nowPlayingClick"] {
            guard let sidebar = main.shell.sidebarHost as? SidebarView, let w = sidebar.window, let p = sidebar.debugIslandSpot(spot) else {
                CraLog.note("island click \(spot): no island")
                return true
            }
            CraLog.note("island click \(spot) at \(Int(p.x)),\(Int(p.y))")
            TestGesture.click(at: p, in: w)
            return true
        }
        // The sidebar player without the pointer: play/pause/next/previous/pip on the newest
        // card ("state" only logs), then its cards: "Cra nowPlaying[<label>] <host> playing=… prev=… next=… video=… pip=…".
        if let op = dict["nowPlaying"], let np = main.browsers.nowPlaying {
            let label = dict["label"].map { "[\($0)]" } ?? ""
            // mic and camera: the call card's buttons (#1054).
            let actions: [String: NowPlaying.Action] = ["toggle": .togglePlayback, "next": .next, "previous": .previous,
                                                       "pip": .pictureInPicture, "dismiss": .dismiss, "mic": .call(.microphone),
                                                       "camera": .call(.camera)]
            if let action = actions[op], let id = np.entries.last?.id { main.browsers.performNowPlaying(id, action) }
            // open and fold: the stack as a hover opens and folds it.
            if op == "open" || op == "fold" {
                (main.shell.sidebarHost as? SidebarView)?.debugSetPlayerOpen(op == "open")
                // sample=<seconds>: the title rows again that long after, partway through: "… title alpha=… drop=… at=<ms>ms".
                // A second command can't: the command file is read every 0.15 s, so both can run before a frame (#1818).
                if let s = dict["sample"].flatMap(Double.init) {
                    let start = CACurrentMediaTime()
                    DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
                        let ms = Int(((CACurrentMediaTime() - start) * 1000).rounded())
                        let sidebar = self?.main.shell.sidebarHost as? SidebarView
                        // The text as the window server shows it, pictured first: "… title ink=… alpha=… lit=… at=<ms>ms"
                        // (#1818). The row's opacity faded while the text itself was gone from the fold's first frame.
                        let texts = sidebar?.debugPlayerTitleTexts ?? []
                        let window = self?.main.window
                        let picture = WindowPicture.image(window)
                        for t in sidebar?.debugPlayerTitles ?? [] {
                            NSLog("Cra nowPlaying%@ title %@ at=%dms", label, t, ms)
                        }
                        if let picture, let window {
                            for line in Self.playerTitleInk(texts, picture: picture, window: window) {
                                NSLog("Cra nowPlaying%@ title %@ at=%dms", label, line, ms)
                            }
                        }
                    }
                }
            }
            // nowPlaying=volume: drive the visible controls through AppKit and read the player model after the action.
            if op == "volume" {
                let controls = (main.shell.sidebarHost.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
                if let button = controls.first(where: { $0.accessibilityRole() == .button && $0.accessibilityLabel() == "Adjust Tab Volume" }),
                   dict["action"] == "press" {
                    CraLog.note("player volume\(label) press=\(button.accessibilityPerformPress())")
                } else if let slider = controls.first(where: { $0.accessibilityRole() == .slider && $0.accessibilityLabel() == "Volume" }) {
                    switch dict["action"] {
                    case "up": _ = slider.accessibilityPerformIncrement()
                    case "down": _ = slider.accessibilityPerformDecrement()
                    default: if let value = dict["value"].flatMap(Double.init) { slider.setAccessibilityValue(NSNumber(value: value)) }
                    }
                    let level = slider.accessibilityValueDescription() ?? "?"
                    CraLog.note(String(format: "player volume%@ slider=%@ tab=%.2f", label, level, np.entries.last?.volume ?? -1))
                } else { CraLog.note("player volume: no control") }
                return true
            }
            // watch=<seconds>: every change in the cards as drawn over that time, read every 10 ms, then "… watch done":
            // "Cra nowPlaying[<label>] watch cards=<n> <front card> at=<ms>ms". A card that comes and goes between two
            // commands (the command file is read every 0.15 s) shows here: the one a tab left playing showed until its
            // Picture in Picture opened (#1818).
            if let s = dict["watch"].flatMap(Double.init) {
                let start = CACurrentMediaTime()
                var last: [String]? = nil
                func look() {
                    let ms = Int(((CACurrentMediaTime() - start) * 1000).rounded())
                    let cards = (main.shell.sidebarHost as? SidebarView)?.debugPlayerCards ?? []
                    if cards != last {
                        last = cards
                        NSLog("Cra nowPlaying%@ watch cards=%d %@ at=%dms", label, cards.count, cards.first.map { "card " + $0 } ?? "", ms)
                    }
                    guard CACurrentMediaTime() - start < s else { return NSLog("Cra nowPlaying%@ watch done", label) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { look() }
                }
                look()
            }
            // skip=<seconds> and seek=<seconds>: the island's skip buttons and progress bar (Discussion #761).
            if op == "skip", let s = dict["seconds"].flatMap(Double.init), let id = np.entries.last?.id { main.browsers.performNowPlaying(id, .skip(s)) }
            if op == "seek", let s = dict["seconds"].flatMap(Double.init), let id = np.entries.last?.id { main.browsers.performNowPlaying(id, .seek(s)) }
            if store.settings.nowPlayingStyle == .arc, store.settings.nowPlayingArtworkGradient {
                let artwork = np.compactArtwork
                let images = artwork.urls.values.filter { NowPlayingArtwork.shared.picture($0)?.image != nil }.count
                let clocks = np.entries.filter { $0.mediaReadAt != 0 }.count
                CraLog.note("compact artwork\(label) requested=\(artwork.visible.count) images=\(images) clocks=\(clocks)")
            }
            // What the island read: "Cra nowPlaying[<label>] media <host> title="…" artist="…" pos=… dur=… art=<WxH|loading|failed|none>".
            for e in np.entries where store.settings.nowPlayingStyle == .island {
                let host = CraLog.host(main.browsers.runtime(for: e.id)?.browser.currentURL ?? "")
                let m = e.media
                let dur = m?.duration.map { $0.isFinite ? String(format: "%.0f", $0) : "live" } ?? "none"
                let pos = e.clock.map { String(format: "%.0f", $0.position(at: Date().timeIntervalSinceReferenceDate)) } ?? "none"
                NSLog("Cra nowPlaying%@ media %@ title=\"%@\" artist=\"%@\" pos=%@ dur=%@ art=%@", label, host, m?.title ?? "", m?.artist ?? "",
                      pos, dur, NowPlayingArtwork.shared.debugState(m?.artworkURL(forPixels: NowPlayingArtwork.pixels)))
            }
            // The cards as drawn, front first: "Cra nowPlaying[<label>] card island h=30 open=0 line=… art=… tint=#… …".
            for c in (main.shell.sidebarHost as? SidebarView)?.debugPlayerCards ?? [] { NSLog("Cra nowPlaying%@ card %@", label, c) }
            // The player's layout passes since the last count: "Cra nowPlaying[<label>] layouts=<n>", the tray's and each
            // island card's, its times too. A poll's read that changes nothing on screen adds none.
            if let sidebar = main.shell.sidebarHost as? SidebarView { NSLog("Cra nowPlaying%@ layouts=%d", label, sidebar.debugPlayerLayouts) }
            // The Arc cards' title rows as drawn, front first: "Cra nowPlaying[<label>] title alpha=…" (#1818).
            for t in (main.shell.sidebarHost as? SidebarView)?.debugPlayerTitles ?? [] { NSLog("Cra nowPlaying%@ title %@", label, t) }
            // And the text itself as the window server shows it: "Cra nowPlaying[<label>] title ink=… alpha=… lit=…". Only
            // for state: an open or a fold waits for the picture, and sample= reads its own.
            if op == "state", let sidebar = main.shell.sidebarHost as? SidebarView, let picture = WindowPicture.image(main.window),
               let window = main.window {
                for line in Self.playerTitleInk(sidebar.debugPlayerTitleTexts, picture: picture, window: window) {
                    NSLog("Cra nowPlaying%@ title %@", label, line)
                }
            }
            for e in np.entries {
                let host = CraLog.host(main.browsers.runtime(for: e.id)?.browser.currentURL ?? "")
                // call=none, or the call's buttons: "call=mic:on,camera:off", "-dimmed" where the page has no handler (#1054).
                let call = e.call.map { c in PlayerCall.Button.allCases.map { b in
                    (b == .microphone ? "mic:" + (c.microphoneOn ? "on" : "off") : "camera:" + (c.cameraOn ? "on" : "off"))
                        + (c.enabled(b) ? "" : "-dimmed")
                }.joined(separator: ",") } ?? "none"
                NSLog("Cra nowPlaying%@ %@ playing=%d prev=%d next=%d video=%d pip=%d call=%@", label, host, e.playing ? 1 : 0, e.hasPrevious ? 1 : 0,
                      e.hasNext ? 1 : 0, e.hasVideo ? 1 : 0, np.pictureInPicture.contains(e.id) ? 1 : 0, call)
            }
            if np.entries.isEmpty { NSLog("Cra nowPlaying%@ none", label) }
            if op == "lastHiddenFill" {
                NSLog("Cra nowPlaying%@ last-hidden-fill=%@", label,
                      (main.shell.sidebarHost as? SidebarView)?.debugPlayerLastHiddenFill ?? "none")
                return true
            }
            // The cards' colour: "Cra nowPlaying[<label>] tint=<arc|theme> fill=#RRGGBB" (Ideas #366).
            NSLog("Cra nowPlaying%@ tint=%@ fill=%@", label, store.settings.nowPlayingTint.rawValue,
                  (main.shell.sidebarHost as? SidebarView)?.debugPlayerFill ?? "none")
            // Tabs whose speaker shows, card or not: "Cra nowPlaying[<label>] sounding <host> uncontrollable=…" (#411).
            for rt in main.browsers.runtimes.values where rt.isAudible {
                NSLog("Cra nowPlaying%@ sounding %@ uncontrollable=%d", label, CraLog.host(rt.browser.currentURL),
                      rt.browser.hasUncontrollableSound ? 1 : 0)
            }
            return true
        }
        // pasteAndGo=<text>: ⌥⌘V with that text in place of the clipboard, which a test copy shares with the Mac (#610).
        if let text = dict["pasteAndGo"] { pasteAndGo(clipboard: text, in: main); return true }
        // pasteboard=<label>: "pasteboard <label>: <text>", what the CRA_TEST_PASTEBOARD board holds (#1758).
        if let label = dict["pasteboard"], ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil {
            CraLog.note("pasteboard \(label): \(Self.pasteboard.string(forType: .string) ?? "nothing")")
            return true
        }
        // pasteboardURL=<label>: "pasteboard url <label>: <url>|none", what an app that takes only links would paste.
        if let label = dict["pasteboardURL"], ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil {
            let url = (Self.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first
            CraLog.note("pasteboard url \(label): \(url?.absoluteString ?? "none")")
            return true
        }
        // pasteboardImage=<label>: "pasteboard image <label>: <w>x<h>" for an image on the CRA_TEST_PASTEBOARD board,
        // which Chromium's Copy Image writes too, or "none" (#2058).
        if let label = dict["pasteboardImage"], ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil {
            let size = NSImage(pasteboard: Self.pasteboard).map { "\(Int($0.size.width))x\(Int($0.size.height))" }
            CraLog.note("pasteboard image \(label): \(size ?? "none")")
            return true
        }
        // pasteboardItems=<label>: "pasteboard items <label>: 1 files=a.png", how many things a paste gets, and the files.
        if let label = dict["pasteboardItems"], ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil {
            let files = Self.pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            CraLog.note("pasteboard items \(label): \(Self.pasteboard.pasteboardItems?.count ?? 0) files=\(files.map(\.lastPathComponent).joined(separator: ","))")
            return true
        }
        // chromeToast=<label>: "Cra chrome toast <label>: none" or "showing <ToastId>", Chrome's own toast over a
        // page (its "Image copied" pill, which Cra keeps off as Arc does, #2058).
        if let label = dict["chromeToast"] {
            let state = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.chromeToastState))
                ? CraEngineRuntime.chromeToastState() : "unknown"
            CraLog.note("Cra chrome toast \(label): \(state)")
            return true
        }
        // setPasteboard=<text>: what ⌥⌘V reads next, on the CRA_TEST_PASTEBOARD board only (#610).
        if let text = dict["setPasteboard"], ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil {
            Self.pasteboard.clearContents()
            Self.pasteboard.setString(text, forType: .string)
            return true
        }
        // themeEditor=1 opens it; themeEditor=intensity:<0…1> or noise:<0…1> moves its slider or
        // dial as a drag would, and logs how many ticks that played; swatch:<page><index>, add:1 and
        // remove:1 press a swatch, + or −, page:1 or page:-1 a paging arrow, sliding the swatch row as Arc does (#2206),
        // rowEnds:1 logs how the row fades at its ends (#2320),
        // press:<pt> presses the pad that far right of its centre (#754), and
        // log "theme editor pad <n>: wheel=… key=…" (#632).
        if let step = dict["themeEditor"] {
            let parts = step.split(separator: ":").map(String.init)
            // themeEditor=at:<y>: opened by a click <y> pt below the window's top (#942).
            if parts.count == 2, parts[0] == "at", let y = Double(parts[1]), let w = main.window {
                main.showSpaceStyleEditor(space: store.focusedSpace, click: NSPoint(x: w.frame.minX + 20, y: w.frame.maxY - y))
                return true
            }
            // themeEditor=hex:<codes>: codes entered in the hex field, without # (a URL's # starts its fragment), apart by
            // commas; hexField:<label>: "theme editor hex field <label>: <text>", what the field shows (#1454).
            if parts.count == 2, parts[0] == "hex" || parts[0] == "hexField" {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: [parts[0]: parts[1]])
                return true
            }
            // themeEditor=controls:<label>: "theme editor controls <label>: on|off slider=… dial=… ticks=…", where the
            // slider and the dial stand (#1214).
            if parts.count == 2, parts[0] == "controls" {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["controls": parts[1]])
                return true
            }
            // themeEditor=pad:<label>: "theme editor pad <label>: wheel=… key=… knobs=<dx,dy> …", the pad as it stands (#1330).
            if parts.count == 2, parts[0] == "pad" {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["pad": parts[1]])
                return true
            }
            // themeEditor=texture:next: a click on the dial's centre, the next texture (#1293).
            if parts.count == 2, parts[0] == "texture" {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["texture": parts[1]])
                return true
            }
            // themeEditor=appearance:light|dark|auto: the sun, the moon or Auto pressed (#1144).
            if parts.count == 2, parts[0] == "appearance" {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["appearance": parts[1]])
                return true
            }
            // themeEditor=glyphs: which of Auto, the sun and the moon moves on its own, and how (#1220).
            if parts == ["glyphs"] {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["glyphs": true])
                return true
            }
            // themeEditor=look: what the slider and the dial draw, lit or Arc's empty no-colour look (#1214).
            if parts == ["look"] {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["look": true])
                return true
            }
            // themeEditor=hoverToggle:light|dark|auto|none: the pointer on the sun, the moon or Auto, or off them (#1220).
            if parts.count == 2, parts[0] == "hoverToggle" {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["hoverToggle": parts[1]])
                return true
            }
            // themeEditor=hoverKnob:<n>: the pointer on the pad's nth knob, -1 off them (#1220).
            if parts.count == 2, parts[0] == "hoverKnob", let n = Double(parts[1]) {
                NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: ["hoverKnob": n])
                return true
            }
            guard parts.count == 2, let v = Double(parts[1]) else { main.showSpaceStyleEditor(space: store.focusedSpace, click: nil); return true }
            let before = SpaceStyleTick.count
            NotificationCenter.default.post(name: SpaceStyleTick.debugSet, object: nil, userInfo: [parts[0]: v])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                CraLog.note("theme editor \(parts[0]) \(parts[1]): ticks +\(SpaceStyleTick.count - before) controls=\(SpaceStyleTick.controlsOn ? "on" : "off") "
                    + String(format: "intensity=%.2f noise=%.2f", SpaceStyleTick.shownIntensity, SpaceStyleTick.shownNoise))
            }
            return true
        }
        if dict["jumpPill"] != nil { SpaceListView.jumpToSelected(for: main.sidebarUI, space: store.focusedSpaceID); return true }
        // jumpButton=<label>[&jumpHover=1][&jumpPress=1][&jumpClick=1] (#1747): Arc's disc back to the open tab, its scale
        // and tip. (A bare hover= is DebugURL2's own command.)
        if let label = dict["jumpButton"] {
            let r = SpaceListView.debugJumpButton(for: main.sidebarUI, space: store.focusedSpaceID, hover: dict["jumpHover"] == "1",
                                                  press: dict["jumpPress"] == "1", click: dict["jumpClick"] == "1")
            CraLog.note("jump button \(label): \(r)")
            return true
        }
        // The open folder preview: the pointer resting on a row, the list scrolled under it, and
        // "Cra folderPreview <label>: lit=<rows> top=<pt>", the rows with the pointer's highlight and how far
        // the list is scrolled (#544).
        if let n = dict["folderPreviewPointer"].flatMap(Int.init) { FolderPreviewController.shared.preview?.debugPointer(onRow: n); return true }
        if let n = dict["folderPreviewScroll"].flatMap(Int.init) { FolderPreviewController.shared.preview?.debugScroll(rows: n); return true }
        // folderPreviewRows=<label>: "Cra folderPreview <label>: rows=<title>, …", the open preview's rows as drawn, a
        // group's + row (Open folders on cards) as "+ New Tab". folderPreviewClick=<n>: a click on the nth row.
        if let label = dict["folderPreviewRows"] {
            guard let preview = FolderPreviewController.shared.preview else { NSLog("Cra folderPreview %@: closed", label); return true }
            NSLog("Cra folderPreview %@: rows=%@", label, preview.debugRows.joined(separator: ", "))
            return true
        }
        if let n = dict["folderPreviewClick"].flatMap(Int.init) { FolderPreviewController.shared.preview?.debugClick(row: n); return true }
        // folderPreviewMenu=<n>&label=<label>[&press=<title>]: "Cra folderPreview <label>: menu=<title>, …", the nth row's (#2488).
        if let n = dict["folderPreviewMenu"].flatMap(Int.init) {
            let menu = FolderPreviewController.shared.preview?.debugMenu(row: n, press: dict["press"]) ?? "closed"
            NSLog("Cra folderPreview %@: menu=%@", dict["label"] ?? "", menu)
            return true
        }
        // folderPreviewSelected=<label>: "Cra folderPreview <label>: selected=<n>", the row ↑↓ and ↩ act on (#1879).
        if let label = dict["folderPreviewSelected"] {
            guard let preview = FolderPreviewController.shared.preview else { NSLog("Cra folderPreview %@: closed", label); return true }
            NSLog("Cra folderPreview %@: selected=%d", label, preview.debugSelected)
            return true
        }
        // folderPreviewTips=<label>: "Cra folderPreview <label>: tips=<tip> | …", each row's macOS tooltip, "-" without one.
        if let label = dict["folderPreviewTips"] {
            guard let preview = FolderPreviewController.shared.preview else { NSLog("Cra folderPreview %@: closed", label); return true }
            NSLog("Cra folderPreview %@: tips=%@", label, preview.debugTips.joined(separator: " | "))
            return true
        }
        if let label = dict["folderPreviewLit"] {
            guard let preview = FolderPreviewController.shared.preview else { NSLog("Cra folderPreview %@: closed", label); return true }
            NSLog("Cra folderPreview %@: lit=%@ top=%.0f", label, preview.debugLit.map(String.init).joined(separator: ","), preview.debugTop)
            return true
        }
        // pressRow=<id>&label=<label>: a press on that item's sidebar row through the event queue, held, then let go:
        // "press row <label>: held picks=<n> group=<n> open=<url>" and "… released picks=<n> open=<url>".
        if let r = dict["pressRow"] {
            let label = dict["label"] ?? r
            guard let id = UUID(uuidString: r), let (p, w) = SpaceListView.debugRowWindowPoint(id, ui: main.sidebarUI) else {
                CraLog.note("press row \(label): none"); return true
            }
            let ui = main.sidebarUI, store = store
            let open = { store.selectedTabID(window: ui.windowID).flatMap { store.item($0)?.tab?.url } ?? "-" }
            TestGesture.button(.leftMouseDown, at: p, in: w)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                CraLog.note("press row \(label): held picks=\(ui.multiSelection.count) group=\(ui.group(for: id, in: store).count) open=\(open())")
                TestGesture.button(.leftMouseUp, at: p, in: w)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    CraLog.note("press row \(label): released picks=\(ui.multiSelection.count) open=\(open())")
                }
            }
            return true
        }
        // picks=<label>: "picks <label>: <n>[ <url>, …]", the tabs picked with ⌘/⇧-click now, by address (PicksAfterDrop),
        // and a picked folder as "folder:<name>" (#1972).
        if let label = dict["picks"] {
            let urls = main.sidebarUI.multiSelection.compactMap { id in
                store.item(id).flatMap { $0.isFolder ? "folder:\($0.title ?? "")" : $0.tab?.url }
            }.sorted()
            CraLog.note("picks \(label): \(urls.count)" + (urls.isEmpty ? "" : " " + urls.joined(separator: ", ")))
            return true
        }
        // clickRow=<id>&mods=<modifier bits>: a click on the middle of that item's sidebar row through the event
        // queue, as clickAt's (524288, Option: the tab opens in Split View with the open one, as in Arc). A favorite's tile
        // when it is one (#2589).
        if let r = dict["clickRow"] {
            guard let id = UUID(uuidString: r), let (p, w) = SpaceListView.debugRowWindowPoint(id, ui: main.sidebarUI)
                    ?? FavoritesGridView.debugTileWindowPoint(id, ui: main.sidebarUI) else {
                CraLog.note("click row: none"); return true
            }
            CraLog.note("click row: \(store.item(id)?.displayTitle ?? "?")")
            TestGesture.click(at: p, in: w, modifiers: NSEvent.ModifierFlags(rawValue: dict["mods"].flatMap(UInt.init) ?? 0))
            return true
        }
        // splitPaneButtons=<label>: the first split row in the sidebar with the pointer on it, as "split pane buttons <label>: <title>
        // <xmark|separate|none> | …", what each pane's button draws (⌥ turns ✕ into Arc's separate button, #1539).
        // paneCorners=1 also reads the geometry of the pane and close-button fills.
        // press=<n>&mods=<modifier bits>: then the n-th pane's button pressed with those keys held (a background copy's
        // window turns down a posted first click on it, as on every sidebar button).
        if let label = dict["splitPaneButtons"] {
            guard let cells = SpaceListView.debugSplitPaneButtons(ui: main.sidebarUI) else { CraLog.note("split pane buttons \(label): none"); return true }
            CraLog.note("split pane buttons \(label): " + cells.map(\.debugReadout).joined(separator: " | "))
            if dict["paneCorners"] == "1" {
                CraLog.note("split pane corners \(label): " + cells.map(\.debugPillCorner).joined(separator: " | "))
                CraLog.note("split pane close fills \(label): " + cells.map(\.debugCloseFill).joined(separator: " | "))
            }
            if let n = dict["press"].flatMap(Int.init), cells.indices.contains(n - 1) {
                let mods = NSEvent.ModifierFlags(rawValue: dict["mods"].flatMap(UInt.init) ?? 0)
                cells[n - 1].pressButton(option: mods.contains(.option))
            }
            return true
        }
        // dividerCursor=<label>: the real pointer on a split's first divider, as a hand uses it (#1417): a click on the left
        // pane's page (so the page window is key, as it is while you read), then onto the divider in steps, then a drag
        // 100 pt right, back to 8 pt from the middle (the 50/50 snap) and far left past the left pane's minimum. Logs
        // "divider cursor <label>: hover=… drag=… snapped=… clamped=… after=… ticks=<n> lengths=<a>|<b>", the cursor macOS
        // showed at each step (resize|arrow|other) and the snaps the drag ticked. Moves the pointer and clicks: screen only.
        if let label = dict["dividerCursor"], let window = main.window, let shell = main.shell {
            guard let handle = shell.dividerHandles.first, let left = shell.paneCards.first else { CraLog.note("divider cursor \(label): no divider"); return true }
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            func screen(_ v: NSView, _ p: NSPoint) -> CGPoint {
                let s = window.convertPoint(toScreen: v.convert(p, to: nil))
                return CGPoint(x: s.x, y: top - s.y)
            }
            let mid = screen(handle, NSPoint(x: handle.bounds.midX, y: handle.bounds.midY))
            let page = screen(left, NSPoint(x: left.bounds.midX, y: left.bounds.midY))
            func post(_ type: CGEventType, _ p: CGPoint) {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            func cursor() -> String {
                func same(_ a: NSCursor?, _ b: NSCursor) -> Bool { a.map { $0.hotSpot == b.hotSpot && $0.image.size == b.image.size } ?? false }
                let c = NSCursor.currentSystem
                return same(c, .resizeLeftRight) ? "resize" : same(c, .arrow) ? "arrow" : "other"
            }
            let ticks = shell.dividerSnapTicks
            var steps: [(TimeInterval, () -> Void)] = []
            var t: TimeInterval = 0
            func at(_ dt: TimeInterval, _ run: @escaping () -> Void) { t += dt; steps.append((t, run)) }
            var seen: [String] = []
            at(0) { post(.mouseMoved, page) }
            at(0.1) { post(.leftMouseDown, page) }
            at(0.05) { post(.leftMouseUp, page) }
            // Sample the whole gap, including motion after AppKit's initial cursor update.
            if dict["sweep"] == "1" {
                let width = Int(handle.bounds.width)
                for x in 0..<width {
                    let point = CGPoint(x: mid.x - CGFloat(width) / 2 + CGFloat(x), y: mid.y)
                    at(0.02) { post(.mouseMoved, point) }
                    at(0.08) { seen.append(cursor()) }
                }
                at(0.05) { CraLog.note("divider sweep \(label): \(seen.filter { $0 == "resize" }.count)/\(width)") }
                for (when, run) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + when, execute: run) }
                return true
            }
            // Onto the divider from the page, as a hand moves.
            for dx in stride(from: -160.0, through: 0, by: 20) { at(0.03) { post(.mouseMoved, CGPoint(x: mid.x + dx, y: mid.y)) } }
            at(0.4) { seen.append("hover=\(cursor())") }
            at(0.05) { post(.leftMouseDown, mid) }
            for dx in stride(from: 10.0, through: 100, by: 10) { at(0.03) { post(.leftMouseDragged, CGPoint(x: mid.x + dx, y: mid.y)) } }
            at(0.3) { seen.append("drag=\(cursor())") }
            for dx in stride(from: 90.0, through: 8, by: -10) { at(0.03) { post(.leftMouseDragged, CGPoint(x: mid.x + dx, y: mid.y)) } }
            at(0.03) { post(.leftMouseDragged, CGPoint(x: mid.x + 8, y: mid.y)) }
            at(0.3) { seen.append("snapped=\(cursor())") }
            for dx in stride(from: -50.0, through: -1500, by: -50) { at(0.02) { post(.leftMouseDragged, CGPoint(x: mid.x + dx, y: mid.y)) } }
            at(0.3) { seen.append("clamped=\(cursor())") }
            at(0.05) { post(.leftMouseUp, CGPoint(x: mid.x - 1500, y: mid.y)) }
            at(0.4) { seen.append("after=\(cursor())") }
            at(0.05) {
                let lengths = shell.paneCards.map { String(format: "%.0f", $0.frame.width) }.joined(separator: "|")
                CraLog.note("divider cursor \(label): \(seen.joined(separator: " ")) ticks=\(shell.dividerSnapTicks - ticks) lengths=\(lengths)")
            }
            for (when, run) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + when, execute: run) }
            return true
        }
        // pointerCursor=<label>: the real pointer moved from 200 pt to its left onto the middle of the side panel's grab strip, where it is or was
        // (shown or not), then "pointer cursor <label>: resize|arrow|other strip=shown|hidden", the cursor macOS shows
        // there (#994: a closed panel's strip kept its resize cursor over the page). Moves the pointer: screen only.
        if let label = dict["pointerCursor"], let window = main.window, let shell = main.shell {
            let strip = shell.sidePanelHandle
            let mid = strip.convert(NSPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: nil)
            let screen = window.convertPoint(toScreen: mid)
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            func move(_ dx: CGFloat) {
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: screen.x + dx, y: top - screen.y),
                        mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            func cursor() -> String {
                func same(_ a: NSCursor?, _ b: NSCursor) -> Bool { a.map { $0.hotSpot == b.hotSpot && $0.image.size == b.image.size } ?? false }
                let c = NSCursor.currentSystem
                return same(c, .resizeLeftRight) ? "resize" : same(c, .arrow) ? "arrow" : "other"
            }
            // To 200 pt left of it (the page), a little there, then onto it in steps, as a hand moves it.
            move(-210)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { move(-200) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let before = cursor()
                for (i, dx) in stride(from: -180.0, through: 0, by: 20).enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(i + 1)) { move(dx) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    let n = NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)
                    let under = NSApp.window(withWindowNumber: n).map { w in "\(type(of: w))\(w === window ? "(main)" : "")" } ?? "none"
                    let hit = window.contentView?.hitTest(window.contentView!.convert(mid, from: nil)).map { "\(type(of: $0))" } ?? "none"
                    CraLog.note("pointer cursor \(label): \(cursor()) strip=\(strip.isHidden ? "hidden" : "shown") left=\(before) window=\(under) hit=\(hit) key=\(NSApp.keyWindow.map { "\(type(of: $0))" } ?? "none")")
                }
            }
            return true
        }
        // sectionTabs=<label>: "section tabs <label>: pinned=<a>|<b> today=<c>|…", the focused space's Pinned and Today
        // tabs in order, each by its address's query (or the address), for ⌘D on picked tabs (#1018).
        if let label = dict["sectionTabs"] {
            let space = main.focusedSpace
            func names(_ c: UUID) -> String {
                let urls = store.tabs(under: c).compactMap { $0.tab?.savedURL ?? $0.tab?.url }
                return urls.isEmpty ? "-" : urls.map { URL(string: $0)?.query ?? $0 }.joined(separator: "|")
            }
            CraLog.note("section tabs \(label): pinned=\(names(space.pinnedContainerID)) today=\(names(space.todayContainerID))")
            return true
        }
        // rowAx=<id>&label=<l>[&action=Expand|Collapse|Press]: "row ax <l>: role=… selected=… expanded=… actions=… label=…" (#1084 #1085).
        if let r = dict["rowAx"], let id = UUID(uuidString: r) {
            let label = dict["label"] ?? r
            CraLog.note("row ax \(label): " + (SpaceListView.debugRowAccessibility(id, action: dict["action"], ui: main.sidebarUI) ?? "no row"))
            return true
        }
        // themePadPoint=<dx>,<dy>: "theme pad point: <x> <y>", top-left screen points <dx>, <dy> from the open theme
        // editor pad's centre, where scenario.sh's `drag theme-pad` presses and lets go (#1196).
        // slider:<dx>,<dy> and dial:<dx>,<dy> measure from the slider's or the dial's centre instead (#1214).
        if let v = dict["themePadPoint"] {
            let control = v.hasPrefix("slider:") ? "slider" : v.hasPrefix("dial:") ? "dial" : "pad"
            let frame = control == "slider" ? SpaceStyleTick.sliderFrame : control == "dial" ? SpaceStyleTick.dialFrame : SpaceStyleTick.padFrame
            let d = (control == "pad" ? Substring(v) : v.drop { $0 != ":" }.dropFirst()).split(separator: ",").compactMap { Double($0) }
            guard d.count == 2, let f = frame, let top = NSScreen.screens.first?.frame.maxY,
                  let panel = main.window?.childWindows?.first(where: { $0 is StyleEditorPanel && $0.isVisible }),
                  let content = panel.contentView else { CraLog.note("theme pad point: none"); return true }
            let inWindow = NSPoint(x: f.midX + d[0], y: content.frame.maxY - (f.midY + d[1]))
            let p = panel.convertPoint(toScreen: inWindow)
            CraLog.note("theme pad point: \(Int(p.x.rounded())) \(Int((top - p.y).rounded()))")
            return true
        }
        // rowPoint=<id>: "row point: <x> <y>", where scenario.sh's `click row <id> move` rests the real pointer (#743).
        // rowPoint=open: the focused space's open tab. A favorite's tile when it is one (#1124).
        if let r = dict["rowPoint"] {
            let row = r == "open" ? store.selectedTabID(in: store.focusedSpaceID) : UUID(uuidString: r)
            guard let id = row, let p = SpaceListView.debugRowPoint(id, ui: main.sidebarUI)
                    ?? FavoritesGridView.debugTilePoint(id, ui: main.sidebarUI) else {
                CraLog.note("row point: none"); return true
            }
            CraLog.note("row point: \(Int(p.x)) \(Int(p.y))")
            return true
        }
        // rowLook=<id>&label=<label> (#831): "row look <label>: fill=<selected|hover|clear|box|other> lifted=<0|1>
        // panel=<floating|docked>", what that item's sidebar row draws now, or "none" where no row shows it.
        // corner=1 also reports the fill layer's corner in points.
        if let r = dict["rowLook"] {
            let look = UUID(uuidString: r).flatMap {
                SpaceListView.debugRowLook($0, ui: main.sidebarUI, includeFillCorner: dict["corner"] == "1")
            }
            CraLog.note("row look \(dict["label"] ?? r): \(look ?? "none")")
            return true
        }
        // splitLine=<id>&label=<label> (#1817): "split line <label>: row=<h> line=<y>+<h> icon=<y>+<h>", the line between that
        // split row's panes and its first pane's site icon, or "none" where no row shows it.
        if let r = dict["splitLine"] {
            let line = UUID(uuidString: r).flatMap { SpaceListView.debugSplitLine($0, ui: main.sidebarUI) }
            CraLog.note("split line \(dict["label"] ?? r): \(line ?? "none")")
            return true
        }
        // rowShadow=<id>&label=<label> (#831): "row shadow <label>: opacity=<o> radius=<r> drop=<points below the row>"
        // or "none", the shadow that item's sidebar row casts now; "absent" where no row shows it.
        if let r = dict["rowShadow"] {
            let shadow = UUID(uuidString: r).flatMap { SpaceListView.debugRowShadow($0, ui: main.sidebarUI) }
            CraLog.note("row shadow \(dict["label"] ?? r): \(shadow ?? "absent")")
            return true
        }
        // rowGlowFade=<id>&label=<label> (#2102): "row glow fade <label>: top=<clear>-><full>|none bottom=…", where that
        // item's open row's Selected tab glow fades at the list's edges; "absent" without a row.
        if let r = dict["rowGlowFade"] {
            let fade = UUID(uuidString: r).flatMap { SpaceListView.debugRowGlowFade($0, ui: main.sidebarUI) }
            CraLog.note("row glow fade \(dict["label"] ?? r): \(fade ?? "absent")")
            return true
        }
        // rowShadowFalls=<id>&label=<label> (#831): "row shadow falls <label>: inside=<yes|no> below=<yes|no>", whether
        // that item's row shadow can fall on the middle of its fill and just below it; "none", or "absent" without a row.
        if let r = dict["rowShadowFalls"] {
            let falls = UUID(uuidString: r).flatMap { SpaceListView.debugRowShadowFalls($0, ui: main.sidebarUI) }
            CraLog.note("row shadow falls \(dict["label"] ?? r): \(falls ?? "absent")")
            return true
        }
        // reorder=<label>&drag=<id>&path=<row id>:<f>,…[&hold=<s>][&apply=1]: the row dragged over each row f of the
        // way down (gap:<f>: f of the way down Dia's gap as drawn, on Open folders on cards; placeholder:<f>: f of the
        // way down an empty Pinned's Drop to Pin as drawn), as a drag would, resting `hold` seconds at each (Arc's split
        // wait unless given; 0 passes over without stopping, #942);
        // "reorder <label>: ticks=<n> places=<…>" (#883). apply=1 drops it on the last place;
        // option=1 as with ⌥ held, which copies a tab there (#1067). keep=1 holds it over the last place, drawn as a drag
        // over it is, until dragDrop=<label> lets go there: "drag drop <label>: <place>|none|nothing kept".
        // dragGap=<label>: "drag gap <label>: gap <pitch>|pin box d<depth> after <row> before <row> moved=<row><dy>,…
        // [box=<folder> <h> <color> slide=<s>] float=l<left> r<right> h<height> [fill=<fill> [stack=<count> cards=<n>
        // badge=red|clear|other [title="<words>"]] [key=row|icon|rows=<drawn>/<rows> kept=<views>]] line=none" for Dia's gap
        // on Open folders on cards ("pin box": an empty Pinned's Drop to Pin takes the drop, and no gap opens), or "none
        // line=shown|none". stack= is picked tabs' stack with their count, and title= the words its row shows in its
        // title's place.
        if let label = dict["dragDrop"] {
            CraLog.note("drag drop \(label): \(SpaceListView.debugDropKept(ui: main.sidebarUI))")
            return true
        }
        // dragRest=<label>: "drag rest <label>: nudged=<row><dy>,…|none hover=<row>|none", the rows drawn off their place
        // beside Arc's line and the hovered row under a kept drag (SidebarDragStill, #1760).
        if let label = dict["dragRest"] {
            CraLog.note("drag rest \(label): \(SpaceListView.debugDragRest(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        if let label = dict["dragGap"] {
            CraLog.note("drag gap \(label): \(SpaceListView.debugDragGap(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // dragOver=<label>&drag=<id>&path=<row id>:<f>: the kept drag goes on over the shown list of the window in use,
        // another Space's or another window's, onto that row f of the way down: "drag over <label>: <place>|none|no row".
        // dragItem=<label>: "drag item <label>: l<left> r<right> h<height> key=<key> space=<title> window=this|other
        // [stack=<count> cards=<n> badge=red|clear|other [title="<words>"]]", the frame the kept drag's item was last
        // given, from the left and right of the list that gave it, or "none". stack= is picked tabs' stack off Open
        // folders on cards.
        if let label = dict["dragOver"] {
            let step = (dict["path"] ?? "").split(separator: ":")
            guard let id = dict["drag"].flatMap(UUID.init(uuidString:)), step.count == 2,
                  let row = UUID(uuidString: String(step[0])), let f = Double(step[1]),
                  let place = SpaceListView.debugDragOver(id, row: row, f: CGFloat(f), ui: main.sidebarUI) else {
                CraLog.note("drag over \(label): no row"); return true
            }
            CraLog.note("drag over \(label): \(place)")
            return true
        }
        // springRest=<label>&drag=<id>|file=<path>&path=<row id>:<f>,…[&drop=1|blink]: a sidebar row or a file rests on
        // each row of the shown list until it springs open, and is let go outside the list, on the last row (drop=1) or on
        // the last row while it blinks (drop=blink; SidebarSpring): "spring rest <label>: opens <title>, stays <title>
        // open=<folders of the path still open>|none", or "no row". SpaceListView.debugSpringRest has the other words.
        if let label = dict["springRest"] {
            let path = (dict["path"] ?? "").split(separator: ",").compactMap { step -> (row: UUID, f: CGFloat)? in
                let parts = step.split(separator: ":")
                guard parts.count == 2, let row = UUID(uuidString: String(parts[0])), let f = Double(parts[1]) else { return nil }
                return (row, CGFloat(f))
            }
            let drag = dict["drag"].flatMap(UUID.init(uuidString:)), file = dict["file"]
            let release: SpaceListView.SpringRelease = switch dict["drop"] {
            case "1": .onLast
            case "blink": .whileItBlinks
            default: .outside
            }
            let ui = main.sidebarUI
            Task { @MainActor in
                let rest = await SpaceListView.debugSpringRest(drag, file: file, path: path, release: release, ui: ui)
                CraLog.note("spring rest \(label): \(rest ?? "no row")")
            }
            return true
        }
        if let label = dict["dragItem"] {
            CraLog.note("drag item \(label): \(SpaceListView.debugDragItem(ui: main.sidebarUI))")
            return true
        }
        if let label = dict["reorder"] {
            let path = (dict["path"] ?? "").split(separator: ",").compactMap { step -> (row: SpaceListView.RowKey, f: CGFloat)? in
                let parts = step.split(separator: ":")
                guard parts.count == 2, let f = Double(parts[1]) else { return nil }
                if parts[0] == "gap" { return (.gap, CGFloat(f)) }
                if parts[0] == "placeholder" { return (.placeholder, CGFloat(f)) }
                guard let id = UUID(uuidString: String(parts[0])) else { return nil }
                return (.item(id), CGFloat(f))
            }
            guard let id = dict["drag"].flatMap(UUID.init(uuidString:)),
                  let r = SpaceListView.debugReorder(id, path: path, hold: dict["hold"].flatMap(Double.init) ?? SidebarSplitHold.delay,
                                                     apply: dict["apply"] == "1", option: dict["option"] == "1",
                                                     keep: dict["keep"] == "1", ui: main.sidebarUI) else {
                CraLog.note("reorder \(label): no row"); return true
            }
            CraLog.note("reorder \(label): ticks=\(r.ticks) places=\(r.places.joined(separator: ","))")
            return true
        }
        // folderPreviewOpen=<label>: "Cra folderPreview <label>: open=<folder id>" or "open=none" (#743).
        if let label = dict["folderPreviewOpen"] {
            let open = FolderPreviewController.shared.isOpen ? FolderPreviewController.shared.folderID?.uuidString ?? "none" : "none"
            NSLog("Cra folderPreview %@: open=%@", label, open)
            FolderPreviewController.shared.preview?.debugLogTones(label)
            return true
        }
        // folderPreviewPanel=<label>: "Cra folderPreview <label>: open=<0|1> attached=<0|1> visible=<0|1>" (#1527).
        if let label = dict["folderPreviewPanel"] {
            NSLog("Cra folderPreview %@: %@", label, FolderPreviewController.shared.debugPanelState)
            return true
        }
        // folderPreviewRest=<folder id>: the pointer comes to rest on that folder's row, as the real one would, and stays
        // there; anything else takes it away (#2431).
        if let f = dict["folderPreviewRest"] {
            if let id = UUID(uuidString: f) { SpaceListView.debugRest(on: id, ui: main.sidebarUI) } else { SpaceListView.endCardRest() }
            return true
        }
        if let f = dict["folderPreview"] {
            if let id = UUID(uuidString: f) { SpaceListView.debugFolderPreview(id, ui: main.sidebarUI) }
            else { FolderPreviewController.shared.debugClose() }
            return true
        }
        if let t = dict["expandFolder"] {
            for item in store.items.values where item.isFolder && item.title == t { store.setExpanded(item.id, true) }
            return true
        }
        if dict["littlePopup"] != nil { littleWindows.first?.togglePopup(); return true }
        if let c = dict["combine"], let content = main.window?.contentView {
            let tabs = store.children(of: store.focusedSpace.todayContainerID).filter { $0.tab != nil }
            guard tabs.count > 1 else { return true }
            let pal = store.focusedSpace.theme.palette
            let v = CombineDropPreview(leading: c == "leading", target: tabs[0], palette: pal, favicons: favicons)
            v.frame = NSRect(x: 10, y: content.bounds.height - 420, width: 300, height: CraMetrics.rowHeight - 2 * SidebarRowView.fillInset)
            content.addSubview(v)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { v.removeFromSuperview() }
            return true
        }
        if let bannerAction = dict["headerBanner"] {
            let targetOwners: Set<UUID>? = dict["tab"].flatMap(UUID.init(uuidString:)).map { tabID in
                BrowserHeadersService.shared.bannerSummary(forTab: tabID)?.ownerIDs ?? []
            }
            switch bannerAction {
            case "dismiss": BrowserHeadersService.shared.dismissBanner(owners: targetOwners)
            case "expand": BrowserHeadersService.shared.expandBanner(owners: targetOwners)
            case "pause": BrowserHeadersService.shared.pauseOwners(targetOwners)
            case "resume": BrowserHeadersService.shared.resumeOwners(targetOwners)
            case "togglePause": BrowserHeadersService.shared.togglePause(owners: targetOwners)
            case "abort": BrowserHeadersService.shared.abortFromBanner(owners: targetOwners)
            case "state":
                let windowsPayload: [[String: Any]] = mainWindows.map { win in
                    let panesPayload: [[String: Any]] = win.shell.paneCards.map { card in
                        let shown: String
                        if card.headerBannerViewIfLoaded?.isHidden == false {
                            shown = "banner"
                        } else if card.headerStripViewIfLoaded?.isHidden == false {
                            shown = "strip"
                        } else {
                            shown = "none"
                        }
                        var row: [String: Any] = [
                            "tabId": card.tabID.uuidString,
                            "shown": shown,
                            "paused": card.headerBannerSummary?.isPaused == true,
                            "inset": Int(card.headerBannerInset),
                        ]
                        if let banner = card.headerBannerViewIfLoaded, !banner.isHidden {
                            row["text"] = banner.displayedText
                        }
                        if let sessions = card.headerBannerSummary?.sessionNames, !sessions.isEmpty {
                            row["sessions"] = sessions
                        }
                        return row
                    }
                    return [
                        "windowId": win.windowID.uuidString,
                        "incognito": win.isIncognito,
                        "panes": panesPayload,
                    ]
                }
                let littlePayload: [[String: Any]] = littleWindows.map { lw in
                    let shown: String
                    if !lw.shell.headerBannerView.isHidden {
                        shown = "banner"
                    } else if !lw.shell.headerStripView.isHidden {
                        shown = "strip"
                    } else {
                        shown = "none"
                    }
                    return [
                        "isPeek": lw.isPeek,
                        "incognito": lw.isIncognito,
                        "shown": shown,
                        "paused": lw.shell.headerBannerSummary?.isPaused == true,
                    ]
                }
                let payload: [String: Any] = [
                    "windows": windowsPayload,
                    "littleWindows": littlePayload,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                   let json = String(data: data, encoding: .utf8) {
                    CraLog.note("headerBanner state: \(json)")
                }
            default: break
            }
            return true
        }
        if dict["siteControls"] != nil { main.debugSiteControls(); return true }
        // siteControlsRead=1, siteControlsPress=<label>[&accessory=1]: the open Site Control
        // Center's action buttons and Boost rows, read or pressed (#478).
        if let label = dict["siteControlsRead"] { main.debugSiteControlsRead(label: label); return true }
        // engineNotice=<label>, engineCompass=<label>: the Safari engine notice under the compass in the address field and
        // the compass itself; engineCompassPress=1: a click on the compass, which opens the Safari part alone.
        if let label = dict["engineNotice"] { main.debugEngineNotice(label); return true }
        if let label = dict["engineCompass"] { main.debugEngineCompass(label); return true }
        if dict["engineCompassPress"] != nil { main.debugPressEngineCompass(); return true }
        if let label = dict["siteControlsPress"] { main.debugSiteControlsPress(label, accessory: dict["accessory"] == "1"); return true }
        // The sidebar's URL field (toolbar hidden): hovered, and a press on one of its buttons (#226).
        if let v = dict["urlFieldHover"] { main.debugURLFieldHover(v == "1"); return true }
        if let v = dict["sidebarHover"] {
            if v.hasPrefix("state-") { main.debugSidebarHover(nil, label: String(v.dropFirst(6))) } else { main.debugSidebarHover(v == "1") }
            return true
        }
        // hoverReveal=<label>[&leave=1][&refresh=1]: "hover reveal <label>: field=shown|leaving|hidden masked=0|1
        // clear=hidden|shown|leaving line=cut|whole lineEnd=<x>/<width>", the URL field's buttons and the line's Clear as they
        // come and go (#1748). leave=1 first takes the pointer off the sidebar, so the fades are read while they run;
        // refresh=1 then runs the sidebar header's update, as any change it watches does.
        if let label = dict["hoverReveal"] {
            if dict["leave"] == "1" { _ = (main.shell.sidebarHost as? SidebarView)?.debugSidebarHover(false) }
            let field = (main.shell.sidebarHost as? SidebarView)?.debugURLFieldReveal(refresh: dict["refresh"] == "1") ?? "no field"
            CraLog.note("hover reveal \(label): \(field) " + SpaceListView.debugHoverReveal(ui: main.sidebarUI))
            return true
        }
        // buttonPress=<name>: a press on the sidebar's button, handed to it as the pointer's would be (#1750): back, forward,
        // reload, toggle, plus, library or space (the dock's first Space; its press goes to the dock, which tracks it).
        // Logs "button press <name> held: fill=<scale> nudge=<pt>" while it is held, then lets go and logs "button press
        // <name> let go: …", well before Back's history menu would open on the hold (ButtonHold.delay). The events go to
        // the view itself: a scenario's window isn't key, and AppKit spends a click on bringing it forward.
        if let name = dict["buttonPress"] {
            guard let w = main.window, let t = (main.shell.sidebarHost as? SidebarView)?.debugPressTarget(name) else {
                CraLog.note("button press \(name): missing")
                return true
            }
            let r = t.view.convert(t.view.bounds, to: nil)
            let at = NSPoint(x: r.midX, y: r.midY)
            let receiver = name == "space" ? (t.view.superview ?? t.view) : t.view
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                   pressure: type == .leftMouseDown ? 1 : 0)
            }
            if let down = event(.leftMouseDown) { receiver.mouseDown(with: down) }
            if dict["motion"] == "1", let layer = t.view.subviews.compactMap({ $0 as? NSImageView }).first?.layer {
                let slides = layer.animation(forKey: "transform.translation.x") is CASpringAnimation
                // The additive turn crosses zero when the glyph swings past its resting angle.
                let animations = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) }
                let turnsPastRest = animations.contains { animation in
                    guard let turn = animation as? CAKeyframeAnimation, turn.keyPath == "transform",
                          let frames = turn.values as? [NSValue], let first = frames.first else { return false }
                    return frames.contains { $0.caTransform3DValue.m12 * first.caTransform3DValue.m12 < -0.02 }
                }
                CraLog.note("button motion \(name): slideSpring=\(slides) turnPastRest=\(turnsPastRest) crossfade=\(animations.contains { $0 is CATransition })")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                // The glyph's ink on a line of its own (#1750: nearly opaque while held).
                func ink() -> String {
                    (t.view as? SidebarGlyphButton)?.debugGlyphInk ?? (t.view as? LibraryButtonView)?.debugGlyphInk ?? "-"
                }
                func logScale(_ phase: String) {
                    let scale = t.view.layer?.transform.m11 ?? 1
                    CraLog.note("button scale \(name) \(phase): " + String(format: "%.2f", Double(scale)))
                }
                logScale("held")
                CraLog.note("button press \(name) held: " + t.readout())
                CraLog.note("button press \(name) ink held: \(ink())")
                if let up = event(.leftMouseUp) { receiver.mouseUp(with: up) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    logScale("let go")
                    CraLog.note("button press \(name) let go: " + t.readout())
                    CraLog.note("button press \(name) ink let go: \(ink())")
                }
            }
            return true
        }
        if let name = dict["urlFieldPress"] { main.debugURLFieldPress(name); return true }
        // The URL field edited in place (#344): a click on it, then typing and Return or Escape.
        if let step = dict["urlFieldEdit"] { main.debugURLFieldEdit(step); return true }
        // The toolbar's address edited in place (Settings ▸ Tabs, with the toolbar shown).
        if let step = dict["toolbarAddressEdit"] { main.debugToolbarAddressEdit(step); return true }
        // The sidebar header's address row (#648): "sidebar address <label>: url=… back=… forward=…",
        // and a press on its back, forward or reload.
        if let label = dict["sidebarAddress"] {
            CraLog.note("sidebar address \(label): " + ((main.shell.sidebarHost as? SidebarView)?.debugAddressRow ?? "none"))
            return true
        }
        if let key = dict["sidebarAddressPress"] {
            let pressed = (main.shell.sidebarHost as? SidebarView)?.debugPressAddressRow(key) == true
            CraLog.note("sidebar address press \(key): \(pressed ? "pressed" : "not pressed")")
            return true
        }
        if let step = dict["commandBarNotice"] { main.debugCommandBarNotice(step); return true }
        if let step = dict["commandBarScope"] { main.debugCommandBarScope(step); return true }
        // keywordSpace=<label>[&set=true|false]: the Default profile's "Activate keyword shortcuts with" (Space or Tab is
        // true), set as the settings page sets it, then as Chromium holds it (#944).
        if let label = dict["keywordSpace"] {
            if let v = dict["set"] { CraEngineRuntime.setPreference(SiteSearch.spaceTriggersPref, json: v, forProfile: nil) }
            CraLog.note("keyword space \(label): \(CraEngineRuntime.preference(SiteSearch.spaceTriggersPref, forProfile: nil) ?? "not loaded")")
            return true
        }
        // Arc's translate UI (#310): what shows, and a press on its parts.
        if let step = dict["translate"] { main.debugTranslate(step); return true }
        // Selection translation popover (#2131): state readout, copy, or close for scenarios.
        if let step = dict["selectionTranslate"] {
            switch step {
            case "copy":
                let copied = SelectionTranslator.shared.copyTranslation()
                CraLog.note("selection translate copy: \(copied ? "copied" : "none")")
            case "close":
                SelectionTranslator.shared.dismiss()
                CraLog.note("selection translate: closed")
            case "layout":
                CraLog.note("selection translate layout: \(SelectionTranslator.shared.debugLayout)")
            case "scroll":
                SelectionTranslator.shared.debugScrollText(by: -10_000)
                CraLog.note("selection translate scroll: \(SelectionTranslator.shared.debugLayout)")
            default:
                CraLog.note("selection translate \(step): \(SelectionTranslator.shared.debugReadout)")
            }
            return true
        }
        // Notify Me's popover, checks and what they found (Tests/Scenarios/page-watch.scenario; NotifyMeDebug.swift).
        if let step = dict["pageWatch"] { main.debugPageWatch(step, label: dict["label"] ?? "now"); return true }
        // notifications=<label>: Cra's notification center, which Notify Me and Chromium's page banners share, and the
        // relay that keeps both on it (GitHub #1310; Tests/Scenarios/page-notification-center.scenario).
        if let label = dict["notifications"] {
            Task { @MainActor in CraLog.note("notifications \(label): \(await PageWatchNotifier.debugSystemCenter())") }
            return true
        }
        // The n-th space icon's tip, without a pointer.
        if let n = dict["spaceTip"].flatMap({ Int($0) }), let content = main.window?.contentView {
            ArcTooltipController.shared.debugShowSpaceTip(n, in: content)
            return true
        }
        // tooltipShown=<label>: whether a tip is on screen.
        // sidebarMenus=<label>: the rows of the right-click menus on the sidebar's top bar and on its URL field (#942).
        if let label = dict["sidebarMenus"] {
            let menus = (main.shell.sidebarHost as? SidebarView)?.debugTopMenus
            CraLog.note("sidebar menus \(label): bar=\(menus?.bar.joined(separator: ";") ?? "-") field=\(menus?.field.joined(separator: ";") ?? "-")")
            return true
        }
        // sidebarMore=<label>[&open=1]: the rows of the narrow sidebar header's ••• for the selected tab, and with open=1
        // the ••• opened as a click opens it, for a snapshot (Discussion #1336); state=1 adds whether it, the site control center, are open and
        // how many browser windows are (#1938).
        if let label = dict["sidebarMore"] {
            let sidebar = main.shell.sidebarHost as? SidebarView
            let opened = dict["open"] != nil ? " opened=\(sidebar?.debugOpenMore() == true ? 1 : 0)" : ""
            let state = dict["state"] != nil ? " shown=\(sidebar?.debugMoreShown == true ? 1 : 0) siteControls=\(main.siteControlCenter.isShown ? 1 : 0) windows=\(mainWindows.filter { $0.window?.isVisible == true }.count)" : ""
            CraLog.note("sidebar more \(label): \(sidebar?.debugMoreRows.joined(separator: ";") ?? "-")\(opened)\(state)")
            return true
        }
        // devRefresh=<label>[&pick=reload|hardReload]: a row picked in Developer Mode's ⌄ menu as a click picks it (it
        // sticks to the site), then the menu's checked row and the sidebar's ↻ (#942).
        if let label = dict["devRefresh"] {
            let a = main.sidebarActions
            if let pick = dict["pick"] { a.setRefreshIgnoresCache(pick == "hardReload") }
            let menu = ReloadMenu.make(a, developerMode: true, ignoresCache: a.refreshIgnoresCache(), choose: a.setRefreshIgnoresCache)
            let checked = menu.items.filter { $0.state == .on }.map(\.title).joined(separator: ",")
            let sidebar = main.shell.sidebarHost as? SidebarView
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let glyph = sidebar?.debugReloadGlyph ?? "-"
                CraLog.note("dev refresh \(label): checked=\(checked) glyph=\(glyph)")
                // The ⌄'s rows as the menu draws them, a separator as "—" (#1544).
                let rows = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: "|")
                CraLog.note("dev refresh \(label) menu: chevron=\(sidebar?.debugDevChevron == true) rows=\(rows)")
            }
            return true
        }
        // developerGlyph=<label>: the focused pane's developer bar glyph (lock or "i") clicked, which opens the Site
        // Control Center as Arc's does (#942, #944).
        // devExtensions=<label>[&press=1][&pin=<extension id>][&run=<extension id>]: the developer bar's puzzle piece and
        // Arc's Extensions popover under it (#944): its symbol, the button pressed, a row's pin or the row pressed, then
        // what the popover shows, and how far its arrow is from the puzzle piece.
        if let label = dict["devExtensions"] {
            let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView
            var did = ""
            if dict["press"] != nil { did += " pressed=\(bar?.debugPressExtensions() == true ? 1 : 0)" }
            if let id = dict["pin"] { did += " pin=\(main.developerExtensions.debugPress(id, pin: true) ? 1 : 0)" }
            if let id = dict["run"] { did += " run=\(main.developerExtensions.debugPress(id, pin: false) ? 1 : 0)" }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak main, did] in
                let pins = (main?.shell.focusedCard?.toolbarHost as? PaneToolbarView)?.debugPinnedExtensionIDs.joined(separator: ",") ?? "-"
                CraLog.note("dev extensions \(label):\(did) symbol=\(bar?.debugExtensionsSymbol ?? "no bar") "
                    + "popover=\(main?.developerExtensions.debugReadout ?? "-") barPins=\(pins.isEmpty ? "none" : pins)")
                let puzzle = (main?.shell.focusedCard?.toolbarHost as? PaneToolbarView)?.buttonFrameOnScreen("extensions")
                CraLog.note("dev extensions \(label) arrow: off=\(main?.developerExtensions.debugArrowOffset(from: puzzle) ?? "-") "
                    + "keys=\(main?.developerExtensions.debugHasKeys == true ? "menu" : NSApp.keyWindow == nil ? "none" : "window")")
            }
            return true
        }
        // devExtensionsPoint=add|manage|<extension id>|pin:<extension id> (#2375): where that row of the puzzle piece's menu
        // is, in top-left screen points, for scenario.sh's `click dev-extensions <row>`: "dev extensions point: <x> <y>".
        if let target = dict["devExtensionsPoint"] {
            if let p = main.developerExtensions.debugPoint(target), let top = NSScreen.screens.first?.frame.maxY {
                CraLog.note("dev extensions point: \(Int(p.x)) \(Int(top - p.y))")
            } else { CraLog.note("dev extensions point: none") }
            return true
        }
        // barsShown=<label>: whether the window lays out its pages' bars (the toolbar, or the developer bar on a Developer
        // Mode site with the toolbar hidden) and the focused pane's bar's height: 40 for the developer bar (#2142).
        if let label = dict["barsShown"] {
            CraLog.note("bars shown \(label): \(main.shell.panesShowBars ? 1 : 0) height=\(Int(main.shell.focusedCard?.toolbarHeight ?? 0))")
            return true
        }
        // developerBar=<label>: the focused pane's developer bar: its glyph, the hover it shows with the pointer on it, the
        // URL's font size and its tooltip (#1731).
        if let label = dict["developerBar"] {
            let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView
            CraLog.note("developer bar \(label): \(bar?.debugDeveloperBar() ?? "no bar")")
            return true
        }
        // devHeader=<label>: a Developer Mode site's title row in the sidebar, ← → ↻ ⌄ as x,width,height from the sidebar's
        // left edge, and whether the ⌄ shows its hover fill (#1730).
        if let label = dict["devHeader"] {
            let sidebar = main.shell.sidebarHost as? SidebarView
            CraLog.note("dev header \(label): \(sidebar?.debugDevHeader ?? "no sidebar")")
            return true
        }
        if let label = dict["developerGlyph"] {
            let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView
            CraLog.note("developer glyph \(label): \(bar?.debugPressDeveloperGlyph() ?? "no bar")")
            return true
        }
        // attachThrows=<n>[&window=<class>]: the next n windows (of that class) ordered in by an addChildWindow throw there
        // (crash-child-window-attach-exception).
        if let count = dict["attachThrows"].flatMap(Int.init) {
            DockedWindowAccessibility.debugAttachThrows(count, windowClass: dict["window"]); return true
        }
        // tooltipAttachThrows=<n>: the next n tips throw while AppKit orders them in (crash-tooltip-attach-exception).
        if let count = dict["tooltipAttachThrows"].flatMap(Int.init) { ArcTooltipController.shared.debugAttachThrows(count); return true }
        // settingsShortcut=<id>: Settings ▸ Shortcuts with that action chosen (#2348).
        if let id = dict["settingsShortcut"] { showShortcutSettings(id); return true }
        // shortcutKeyCaps=<label>: the big key caps Settings ▸ Shortcuts drew for the chosen action (#2348).
        if let label = dict["shortcutKeyCaps"] {
            CraLog.note(ShortcutsDetailProbe.readout(label))
            return true
        }
        // recordShortcut=<id>: a click on that action's key chip in Settings ▸ Shortcuts. recordKeys=<held>[&key=<character>&code=<n>]:
        // keys pressed in Settings, <held> of c(ontrol) o(ption) s(hift) m(⌘), "-" for none (#2156).
        if let id = dict["recordShortcut"] { ShortcutsDetailProbe.record?(id); return true }
        if let held = dict["recordKeys"] {
            let all: [(Character, NSEvent.ModifierFlags)] = [("c", .control), ("o", .option), ("s", .shift), ("m", .command)]
            let flags = all.filter { held.contains($0.0) }.reduce(into: NSEvent.ModifierFlags()) { $0.insert($1.1) }
            ShortcutRecorder.debugPress(dict["key"], keyCode: dict["code"].flatMap(UInt16.init) ?? 0, modifiers: flags)
            return true
        }
        // shortcutWarning=<label>: why Settings ▸ Shortcuts didn't take the keys pressed last (#2439).
        if let label = dict["shortcutWarning"] {
            CraLog.note("shortcut warning \(label): \(ShortcutRecorder.current?.warning ?? "-")")
            return true
        }
        // shortcutsPane=<label>: Settings ▸ Shortcuts' width, how often the big key's face came alive, the action recording
        // now, what Capture Full Page's key chip drew, and every action marked for sharing its keys, as id:keys:whose (#2156).
        if let label = dict["shortcutsPane"] {
            let all = bindings.actions.filter { TabGroupEdits.offers(action: $0.id, cards: store.settings.folderCards) }
            let shared = ShortcutConflicts(all.map { ($0.id, $0.name, $0.shortcuts) })
            let marked = all.compactMap { a in shared.conflict(of: a.id, shortcuts: a.shortcuts).map { "\(a.id):\($0.shortcut.display):\($0.name)" } }
            CraLog.note("shortcuts pane \(label): width=\(Int(ShortcutsDetailProbe.pane)) face=\(ShortcutsDetailProbe.facePlays) " +
                        "recording=\(ShortcutRecorder.current?.recording?.action ?? "-") drawn=\(ShortcutsDetailProbe.chips["captureFullPage"] ?? "-") marked=\(marked.isEmpty ? "-" : marked.joined(separator: ","))")
            return true
        }
        // shortcutRings=<label>: how many rings have left the chip that records now, 0 with none recording (#2156).
        if let label = dict["shortcutRings"] {
            CraLog.note("shortcut rings \(label): \(ShortcutsDetailProbe.rings)")
            return true
        }
        // keycapColours=<label>: Settings ▸ Shortcuts' big keys' colours and the Mac's accent colour (#2156).
        if let label = dict["keycapColours"] {
            func hex(_ c: RGB) -> String { String(format: "#%02X%02X%02X", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded())) }
            let keys = BigKeyCap.colors
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB).map { RGB(Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)) }
            CraLog.note("keycap colours \(label): accent=\(accent.map(hex) ?? "-") rim=\(hex(keys.rim)) glyph=\(hex(keys.glyph)) top=\(hex(keys.capTop)) bottom=\(hex(keys.capBottom))")
            // The list's key chips for Settings' appearance now (#2156): dark ones in dark mode.
            let dark = (settingsWindow?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let chip = ShortcutChipStyle.style(dark: dark)
            CraLog.note("keycap chips \(label): dark=\(dark ? 1 : 0) fill=\(chip.fill.white)/\(chip.fill.alpha) keys=\(chip.keys.white)/\(chip.keys.alpha)")
            return true
        }
        if let label = dict["tooltipShown"] {
            CraLog.note("tooltip \(label): shown=\(ArcTooltipController.shared.debugShown ? 1 : 0) pointing=\(ArcTooltipController.shared.debugPointing)")
            return true
        }
        // tooltipKeys=<label>: the shown tip's key caps, the pressed ones in brackets, and whether its control may show it
        // again; tooltipLeave=1: the pointer leaves that control (#2154).
        if let label = dict["tooltipKeys"] {
            CraLog.note("tooltip keys \(label): \(ArcTooltipController.shared.debugKeys)")
            return true
        }
        // tooltipSink=<label>: what the caps' last change moved, "none" when they jumped (#2154).
        if let label = dict["tooltipSink"] {
            CraLog.note("tooltip sink \(label): \(ArcTooltipController.shared.debugSink)")
            return true
        }
        if dict["tooltipLeave"] == "1" { ArcTooltipController.shared.debugLeave(); return true }
        // tooltipOutline=<label>: whether the shown tip's pointed outline covers all of it ("fits"), or its size
        // against the tip's; "none" for a tip with every corner round.
        if let label = dict["tooltipOutline"] {
            CraLog.note("tooltip outline \(label): \(ArcTooltipController.shared.debugOutline)")
            return true
        }
        // tooltipRow=<url part>: that tab row's tip, as the pointer resting on it shows it (#944).
        if let part = dict["tooltipRow"] {
            if let row = main.debugTabRow(part) {
                _ = ArcTooltipController.shared.debugShow(for: row)
                // A tab's tip: what it reads, how long it waits and whether it waits after another tip (#944).
                CraLog.note("tab tip \(part): \(ArcTooltipController.shared.debugText) delay=\(row.idleDelay) waits=\(row.alwaysWaits ? 1 : 0)")
                CraLog.note("tab tip tones \(part): \(ArcTooltipController.shared.debugTones)")
            }
            return true
        }
        if let t = dict["tooltip"], let content = main.window?.contentView {
            ArcTooltipController.shared.debugShow(t, in: content, at: NSRect(x: 380, y: content.bounds.height - 120, width: 28, height: 28))
            return true
        }
        // newSpacePull=<pt>: Arc's "+" with the list overscrolled that far past the last space, and
        // what it shows; newSpacePull=lift lets go, and &lift=1 lets go in the same breath.
        if let pull = dict["newSpacePull"] {
            main.debugNewSpacePull(Double(pull).map { CGFloat($0) }, lift: pull == "lift" || dict["lift"] != nil)
            return true
        }
        // spaceCreation=state|type:<name>|icon:<emoji>|symbol:<name>|theme:<n>|profile:<n>|engine:<keyword>|create|cancel: Arc's
        // Create a Space page, one step on it, and what it and the dock then show.
        // plusMenu=<label>: the colours the sidebar's + menu opens with (#822: dark or light with the Mac's appearance).
        // open=1 opens it first as a click on the + does, state=1 adds whether it is open (#1981), geometry=1 where it
        // hangs: its edges from the window's and its tail from the +'s centre (#2279).
        if let label = dict["plusMenu"] {
            let sidebar = main.shell.sidebarHost as? SidebarView
            if dict["open"] == "1" { sidebar?.debugOpenCreationMenu() }
            let state = dict["state"] == "1" ? " open=\(sidebar?.debugCreationMenuOpen == true ? 1 : 0)" : ""
            let geometry = dict["geometry"] == "1" ? " " + (sidebar?.debugCreationMenuGeometry ?? "closed") : ""
            CraLog.note("plus menu \(label): " + (sidebar?.debugCreationMenuColors() ?? "no sidebar") + state + geometry)
            return true
        }
        // arcMenus=<label>: the colours the capture menu, Back's history menu and the ••• menu open with (#822).
        if let label = dict["arcMenus"] { CraLog.note(main.debugArcMenuColors(label)); return true }
        if let step = dict["spaceCreation"] { main.debugSpaceCreation(step); return true }
        if let g = dict["swipe"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2 {
            // &releaseStall=<ms>: the main thread held that long after the release, as a busy space switch holds it (#613).
            main.debugSpaceSwipe(dx: g[0], steps: Int(g[1]), stall: Int(dict["releaseStall"] ?? "") ?? 0,
                                 dockRelease: dict["dockRelease"],
                                 interruptVeil: Int(dict["interruptVeil"] ?? ""),
                                 hold: min(2000, max(0, Int(dict["holdSwipe"] ?? "") ?? 0)))
            return true
        }
        // libraryReveal=<reveal>: the Library held that far in from a docked sidebar, and where it, the space's
        // content and the rail are; libraryReveal=lift lets go (#942). swipeTicks=<label>: the sidebar swipes'
        // trackpad ticks so far.
        if let r = dict["libraryReveal"] {
            main.debugLibraryReveal(CGFloat(Double(r) ?? 0), lift: r == "lift")
            return true
        }
        // libraryRevealPixels=<label>: the shrink the space's content shows under the Library swipe held there, and how
        // many of its drawn layers are off the window's contents scale (each one redrawn at every step of a swipe).
        if let label = dict["libraryRevealPixels"] {
            CraLog.note("library reveal pixels \(label): " + ((main.shell.sidebarHost as? SidebarView)?.debugRecedePixels() ?? "no sidebar"))
            return true
        }
        // swipePages=<label>: "swipe pages <label>: spacesAndLibrary|libraryOnly|none", what a sideways swipe over the
        // window's sidebar pages (#1003: none with Settings' Swipe between spaces off).
        if let label = dict["swipePages"] { CraLog.note("swipe pages \(label): \(main.debugSwipePages)"); return true }
        // wheelPages=<label>: "wheel pages <label>: <lines>|none", what a mouse's sideways wheel flick pages by over
        // the window's sidebar (#1003: none with Swipe between spaces off).
        if let label = dict["wheelPages"] { CraLog.note("wheel pages \(label): \(main.debugWheelPages)"); return true }
        if let label = dict["swipeTicks"] { CraLog.note("swipe ticks \(label): \(SidebarSwipeTick.count)"); return true }
        // swipeTicksLifted=<label>: those of them asked for once the fingers were off, which a trackpad can't play (#1392).
        if let label = dict["swipeTicksLifted"] { CraLog.note("swipe ticks lifted \(label): \(SidebarSwipeTick.lifted)"); return true }
        return false
    }

    /// For the prewarmCopy hook: clones the running app into a temporary folder, empties its Cra Framework or makes its
    /// renderer helper a program that exits 1, or neither, warms it up as a staged update and logs how that ended.
    private func debugPrewarmCopy(emptyFramework: Bool, failingHelper: Bool, label: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-prewarm-\(label)-\(getpid())")
        let copy = dir.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent).path
        let framework = copy + "/Contents/Frameworks/Cra Framework.framework/Cra Framework"
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard clonefile(Bundle.main.bundlePath, copy, UInt32(CLONE_NOFOLLOW)) == 0,
              !emptyFramework || (try? Data().write(to: URL(fileURLWithPath: framework).resolvingSymlinksInPath())) != nil,
              !failingHelper || Self.debugBreakHelper(inCopy: copy) else {
            CraLog.note("prewarm \(label) copy: couldn't make the copy")
            return
        }
        let real = URL(fileURLWithPath: framework).resolvingSymlinksInPath().path
        let before = StagedUpdateFiles.fileNumber(real)
        let prewarmer = UpdatePrewarmer(clock: LiveScheduler.shared)
        prewarmer.prewarm(copy) { outcome, renewed in
            let fresh = StagedUpdateFiles.fileNumber(real).map { $0 != before } ?? false
            CraLog.note("prewarm \(label) copy: outcome=\(outcome.rawValue) renewed=\(renewed) fresh files=\(fresh)")
            withExtendedLifetime(prewarmer) {}
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// The copy's renderer helper becomes a script that exits 1: a helper that doesn't end warm, without a crash report.
    private static func debugBreakHelper(inCopy copy: String) -> Bool {
        let name = "Cra Helper (Aperitif Renderer)"
        let exe = copy + "/Contents/Frameworks/Cra Framework.framework/Versions/Current/Helpers/\(name).app/Contents/MacOS/\(name)"
        let fm = FileManager.default
        guard fm.fileExists(atPath: exe), (try? fm.removeItem(atPath: exe)) != nil else { return false }
        return fm.createFile(atPath: exe, contents: Data("#!/bin/sh\nexit 1\n".utf8), attributes: [.posixPermissions: 0o755])
    }

    /// A quit question as the scenario readouts name it.
    static func debugName(_ prompt: QuitPrompt) -> String {
        switch prompt {
        case .downloadsInProgress: "downloads in progress"
        case .confirmQuit: "Quit Cra?"
        case .none: "none"
        }
    }

    /// The player cards' titles as the window server shows them (#1818): "ink=<0…1> alpha=<row> lit=<ink per alpha>",
    /// lit "-" while the row is under half lit or too little of it shows to tell. A title drawn reads 0.4 to 0.9 (the
    /// picture can be a frame ahead of the opacity read, which a 70 ms fade outruns); one that isn't drawn reads 0.
    static func playerTitleInk(_ texts: [(rect: CGRect, alpha: Double)], picture: CGImage, window: NSWindow) -> [String] {
        zip(texts, WindowPicture.ink(in: texts.map(\.rect), of: picture, window: window)).map { text, ink in
            let lit = text.alpha >= 0.5 && text.rect.height >= 4 ? String(format: "%.2f", ink / text.alpha) : "-"
            return String(format: "ink=%.2f alpha=%.2f lit=%@", ink, text.alpha, lit)
        }
    }
}
