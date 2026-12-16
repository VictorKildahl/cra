import AppKit
import CraCEF
import SwiftUI

/// Settings ▸ Advanced ▸ "Full-screen videos in their own Space" (FullscreenVideoSpaces, Discord #ideas 9 Dec 2026, not
/// in Arc): a page's own full screen goes into a window of its own (VideoSpaceWindow) on a Space of its own, and this
/// window stays as it was. The tab's card shows the page's blurred snapshot, as for a page on screen in another window,
/// with a card that says where the video is and goes to it.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    func browserManager(videoSpaceOpens tabID: UUID, page: NSView) {
        let card = shell.card(for: tabID)
        let from = card.flatMap { c in c.window.map { $0.convertToScreen(c.convert(c.bounds, to: nil)) } }
            ?? window?.frame ?? NSScreen.main?.frame ?? .zero
        let title = browsers.runtime(for: tabID)?.browser.currentTitle ?? store.item(tabID)?.displayTitle ?? ""
        let space = VideoSpaceWindow(tabID: tabID, title: title, from: from, theme: focusedSpace.theme) { [weak self] id in
            self?.videoSpaceLeft(id)
        }
        videoSpaceWindows[tabID] = space
        space.onEntered = { [weak self] in self?.showTabBeforeVideo(tabID) }
        space.open(page: page)
        syncVideoSpaceStandIns()
    }

    func browserManager(videoSpaceCloses tabID: UUID, pageStays: Bool) {
        guard let space = videoSpaceWindows.removeValue(forKey: tabID) else { return }
        let wasKey = space.window.isKeyWindow
        CraLog.note("video space: closes, the page \(pageStays ? "comes back into its tab" : "went with its tab")")
        if pageStays {
            // The user was in the video's Space: the browser window comes forward on its tab.
            // Shown first, so the page comes home into its pane, not hidden (which would ask it for Picture in Picture).
            if FullscreenVideoSpaces.showsTab(afterClosing: wasKey), store.item(tabID) != nil, selectedTabID != tabID {
                store.selectTab(tabID, window: windowID)
                refresh()
            }
            browsers.bringPageHome(tabID)
        }
        space.close()
        syncVideoSpaceStandIns()
        if wasKey, !isTornDown, !isPutAway { comeForward(withKeysFor: pageStays ? tabID : nil) }
    }

    /// The video's Space is on screen: the browser window goes back to the tab shown before the video's, so a swipe back
    /// lands there rather than on the video's card (FullscreenVideoSpaces.tabShown). Switched once the Space has slid in,
    /// so the browser window doesn't change under the video as it grows.
    private func showTabBeforeVideo(_ tabID: UUID) {
        guard selectedTabID == tabID else { return }
        let recent = store.recentTabs(in: focusedSpaceID, limit: 13, window: windowID)
        guard let shown = browsers.videoSpaces.tabShown(whileAway: tabID, recent: recent,
                                                        inSplit: store.splitContaining(tabID) != nil) else { return }
        CraLog.note("video space: the browser window shows the tab before the video's")
        store.selectTab(shown, window: windowID)
        // Not focused: focusing its page would take the keys, and macOS would slide back to this window's Space. Its page
        // is only the window's first responder, so the keys reach it once a swipe brings the window back.
        refresh(focusPageOnSelectionChange: false)
        if let render = browsers.runtime(for: shown)?.pageViews.last.flatMap(EmbeddedPages.renderView(in:)),
           render.window === window { window?.makeFirstResponder(render) }
    }

    /// The browser window comes forward after the user's video Space closed. The page that came home keeps the keys it
    /// had there, as a page does in Chrome after its full screen: Space pauses it, F takes it full screen again.
    private func comeForward(withKeysFor tabID: UUID?) {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        guard let id = tabID, browsers.visibleTabIDs.contains(id), let rt = browsers.runtime(for: id),
              let render = rt.pageViews.last.flatMap(EmbeddedPages.renderView(in:)), render.window === window else { return }
        window.makeFirstResponder(render)
        rt.browser.setFocused(true)
    }

    /// The Space's window left full screen some other way, or closed: the page leaves its full screen and comes home.
    private func videoSpaceLeft(_ tabID: UUID) {
        guard let space = videoSpaceWindows.removeValue(forKey: tabID) else { return }
        CraLog.note("video space: left by the user, the page comes back into its tab")
        // The user was in the video's Space, as for Esc: the browser window comes forward on its tab.
        if !isTornDown, !isPutAway, store.item(tabID) != nil, selectedTabID != tabID {
            store.selectTab(tabID, window: windowID)
            refresh()
        }
        browsers.videoSpaceLeft(tabID)
        space.close()
        syncVideoSpaceStandIns()
        if !isTornDown, !isPutAway { comeForward(withKeysFor: tabID) }
    }

    /// The window is closing or going to the menu bar: every video comes home first, so no Space outlives it.
    func closeVideoSpaces() {
        for id in Array(videoSpaceWindows.keys) { videoSpaceLeft(id) }
    }

    /// The tab whose page is in the Space `window` shows, for keys that reach the page there (Esc).
    func videoSpaceTab(of window: NSWindow?) -> UUID? {
        guard let window else { return nil }
        return videoSpaceWindows.first { $0.value.window === window }?.key
    }

    /// Goes to the video's Space (its card's Go to Video).
    func showVideoSpace(_ tabID: UUID) {
        guard let space = videoSpaceWindows[tabID] else { return }
        NSApp.activate()
        space.window.makeKeyAndOrderFront(nil)
    }

    /// Each card whose tab's page is in its own Space shows its blurred snapshot and the card over it.
    func syncVideoSpaceStandIns() {
        for c in shell.paneCards {
            let away = videoSpaceWindows[c.tabID] != nil
            if away, c.videoAway == nil {
                let id = c.tabID
                c.videoAway = NSHostingView(rootView: VideoSpaceStandIn(
                    goToVideo: { [weak self] in self?.showVideoSpace(id) },
                    exit: { [weak self] in self?.browsers.runtime(for: id)?.browser.exitFullscreen() }))
                c.elsewhereSnapshot = app.runtime(for: id)?.snapshot
            } else if !away, c.videoAway != nil {
                c.videoAway = nil
                if !c.showsElsewhere { c.elsewhereSnapshot = nil }
            }
        }
    }

    /// `cra://debug?videoSpace=<label>`: the window's video Spaces, for the scenario.
    func videoSpaceReadout() -> String {
        let spaces = videoSpaceWindows.values.map { s in
            "\(s.tabID.uuidString.prefix(8)) fullscreen=\(s.window.styleMask.contains(.fullScreen) ? 1 : 0) key=\(s.window.isKeyWindow ? 1 : 0) page=\(s.holdsPage ? 1 : 0) barFill=\(Self.fullScreenTitleBarFill(s.window).replacingOccurrences(of: " ", with: "_"))"
        }
        let standIns = shell.paneCards.filter { $0.videoAway != nil }.count
        return "spaces=\(videoSpaceWindows.count) standIns=\(standIns) window fullscreen=\(window?.styleMask.contains(.fullScreen) == true ? 1 : 0)"
            + (spaces.isEmpty ? "" : " " + spaces.sorted().joined(separator: " "))
    }
}

/// Over the blurred snapshot of a tab whose page is full screen in its own Space: where it is, and the ways to it and
/// back (PageStandInCard).
private struct VideoSpaceStandIn: View {
    let goToVideo: () -> Void
    let exit: () -> Void

    var body: some View {
        PageStandInCard(symbol: "play.rectangle.fill", title: "Playing in full screen",
                        message: "This video has its own Space. Swipe left or right with three fingers, or press ⌃← or ⌃→, to go between them.") {
            DialogButton(title: "Exit Full Screen", key: "", enabled: true, style: .secondary, action: exit)
            DialogButton(title: "Go to Video", key: "", enabled: true, style: .accent, action: goToVideo)
        }
    }
}
