import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

/// What a view answers AppKit's title bar gesture with, `_opaqueRectForWindowMoveWhenInTitlebar`: the part a double click
/// there leaves to the view instead of zooming the window (NSControl, the toolbar's and sidebar header's buttons, #1671).
/// nil when the view doesn't answer it.
@MainActor private func titlebarExclusion(of view: NSView) -> NSRect? {
    let opaque = NSSelectorFromString("_opaqueRectForWindowMoveWhenInTitlebar")
    guard view.responds(to: opaque) else { return nil }
    return unsafeBitCast(view.method(for: opaque), to: (@convention(c) (AnyObject, Selector) -> NSRect).self)(view, opaque)
}

/// cra://debug, part 3 of 6 (AppDelegate.handleInternalURL runs them in order). One long case,
/// split so that an edit compiles one part, not all of AppDelegate (docs/development.md).
extension AppDelegate {
    /// True when one of its commands took the URL, false to go on to the next part.
    func debugURL3(_ u: URL, _ dict: [String: String]) -> Bool {
        // spaceIconImage=<file>[&tint=0|1]: the current space's picture, as Change Space Icon… ▸ Image sets it, then its
        // Tint with theme switch.
        if let path = dict["spaceIconImage"] {
            let id = store.focusedSpaceID(window: main.windowID)
            guard let data = SpaceIconImage.normalized(from: URL(fileURLWithPath: path)) else {
                CraLog.note("space icon image: unreadable")
                return true
            }
            SpaceIconImage.setPicture(data, space: id, in: store)
            if let tint = dict["tint"], var s = store.space(id) { s.iconImageTinted = tint == "1" ? true : nil; store.updateSpace(s) }
            CraLog.note("space icon image: tinted=\(store.space(id)?.tintsIconImage == true)")
            return true
        }
        // spaceEmoji=<emoji>: the current space's icon, as Change Space Icon… ▸ Emoji sets it.
        if let emoji = dict["spaceEmoji"], var s = store.space(store.focusedSpaceID(window: main.windowID)) {
            s.icon = .emoji(emoji)
            store.updateSpace(s)
            return true
        }
        // spaceDockPictures=<label>: "space dock pictures <label>: <space> <mark>[ picture[ tinted]], …", what each dock
        // cell shows, its picture only while it's on screen.
        if let label = dict["spaceDockPictures"] {
            CraLog.note("space dock pictures \(label): \(SpaceDockView.debugPictures(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // favoriteBadges=<label>: the favorite tiles wearing a Peek's favicon badge, in grid order,
        // with the badge's frame in the tile and how far it sticks out past the tile's right edge (#381).
        if let label = dict["favoriteBadges"] {
            var tiles: [FavoriteTileView] = []
            func collect(_ v: NSView) {
                if let t = v as? FavoriteTileView, !t.isHiddenOrHasHiddenAncestor { tiles.append(t) }
                v.subviews.forEach(collect)
            }
            main.window?.contentView.map(collect)
            tiles.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            let badges = tiles.enumerated().compactMap { i, t in t.peekBadgeReadout.map { "tile\(i + 1) \($0)" } }
            NSLog("Cra favorite badges %@: %@", label, badges.isEmpty ? "none" : badges.joined(separator: ", "))
            return true
        }
        // favoriteBadgeSlow=<n>: the Peek badges move n times slower, and favoriteBadges= tells where one is on its way (#1767).
        if let n = dict["favoriteBadgeSlow"].flatMap(Float.init) {
            FavoritePeekBadge.debugSlow = n
            func slow(_ v: NSView) {
                if let b = v as? FavoritePeekBadge { b.layer?.speed = 1 / max(n, 1) }
                v.subviews.forEach(slow)
            }
            main.window?.contentView.map(slow)
            CraLog.note("favorite badges slowed \(n)x")
            return true
        }
        // peekBadgeKeys=<label>: the icon each Peek badge shows, by the site's key (#1767).
        if let label = dict["peekBadgeKeys"] {
            let keys = main.sidebarUI.peekBadges.values.map { $0.iconKey ?? "-" }.sorted()
            NSLog("Cra peek badge keys %@: %@", label, keys.isEmpty ? "none" : keys.joined(separator: ", "))
            return true
        }
        // favoriteBadgeHost=<host>:<gmail|x|whatsApp|messenger>: the test server's host counts as one of the badged apps
        // (FavoriteBadge); set before the page's favorite is made.
        if let spec = dict["favoriteBadgeHost"] {
            let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, let app = FavoriteBadge.App(rawValue: parts[1]) {
                FavoriteTileView.badgeHostsForScenarios[parts[0]] = app
                CraLog.note("favorite badge host \(parts[0]) counts as \(app.rawValue)")
            }
            return true
        }
        // favoriteBadgeDots=<label>: the favorite tiles wearing Arc's Top App badge, in grid order, with its frame in the
        // tile, how far in from the bottom right, and its colour.
        if let label = dict["favoriteBadgeDots"] {
            var tiles: [FavoriteTileView] = []
            func collect(_ v: NSView) {
                if let t = v as? FavoriteTileView, !t.isHiddenOrHasHiddenAncestor { tiles.append(t) }
                v.subviews.forEach(collect)
            }
            main.window?.contentView?.layoutSubtreeIfNeeded()
            main.window?.contentView.map(collect)
            tiles.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            let dots = tiles.enumerated().compactMap { i, t in t.badgeDotReadout.map { "tile\(i + 1) \($0)" } }
            NSLog("Cra favorite badge dots %@: %@", label, dots.isEmpty ? "none" : dots.joined(separator: ", "))
            return true
        }
        // favoriteBadgeFade=<label>: the first favorite tile's dot sampled for a second as it fades (FavoriteBadge).
        if let label = dict["favoriteBadgeFade"] {
            var tiles: [FavoriteTileView] = []
            func collect(_ v: NSView) {
                if let t = v as? FavoriteTileView, !t.isHiddenOrHasHiddenAncestor { tiles.append(t) }
                v.subviews.forEach(collect)
            }
            main.window?.contentView.map(collect)
            tiles.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            guard let tile = tiles.first else { CraLog.note("favorite badge fade \(label): no tile"); return true }
            tile.sampleBadgeFade { CraLog.note("favorite badge fade \(label): \($0)") }
            return true
        }
        // favoriteAgentFaces=<label>: the favorite tiles wearing an agent's face, in grid order, with the face's frame in
        // the tile, how far in from its bottom right, whether it keeps clear of the icons, and what a click on it reaches.
        if let label = dict["favoriteAgentFaces"] {
            var tiles: [FavoriteTileView] = []
            func collect(_ v: NSView) {
                if let t = v as? FavoriteTileView, !t.isHiddenOrHasHiddenAncestor { tiles.append(t) }
                v.subviews.forEach(collect)
            }
            main.window?.contentView?.layoutSubtreeIfNeeded()
            main.window?.contentView.map(collect)
            tiles.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            let faces = tiles.enumerated().compactMap { i, t in t.agentFaceReadout.map { "tile\(i + 1) \($0)" } }
            NSLog("Cra favorite agent faces %@: %@", label, faces.isEmpty ? "none" : faces.joined(separator: ", "))
            return true
        }
        // minimize=1: Window ▸ Minimize Window as ⌘M runs it (performMiniaturize, which AppKit refuses
        // when the minimize button can't take a click: alpha 0, or hidden lights out of the window, #449).
        if dict["minimize"] == "1", let w = main.window {
            w.performMiniaturize(nil)
            return true
        }
        // frameAfterMove=1: the window server's report of a drag onto another display.
        if dict["frameAfterMove"] != nil, let w = main.window as? CraWindow {
            CraLog.note(w.frameAfterMoveReadout())
            return true
        }
        if let size = dict["windowSize"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2, let w = main.window {
            w.setFrame(NSRect(x: w.frame.minX, y: w.frame.maxY - size[1], width: size[0], height: size[1]), display: true)
            return true
        }
        // windowAtTop=1: the window's top edge right under the menu bar, where a shadow reaching above it would be under it.
        if dict["windowAtTop"] == "1", let w = main.window, let visible = w.screen?.visibleFrame {
            w.setFrameTopLeftPoint(NSPoint(x: w.frame.minX, y: visible.maxY))
            return true
        }
        // windowAtEdge=left|right: the window against that edge of its screen; at the right a Spaces page card's theme
        // editor has no room on the card's right (#1984).
        if let edge = dict["windowAtEdge"], let w = main.window, let visible = w.screen?.visibleFrame {
            w.setFrameOrigin(NSPoint(x: edge == "right" ? visible.maxX - w.frame.width : visible.minX, y: w.frame.minY))
            CraLog.note("window at the screen's \(edge): \(Int(w.frame.minX))–\(Int(w.frame.maxX)) of \(Int(visible.minX))–\(Int(visible.maxX))")
            return true
        }
        // macOS' appearance as the app sees it (light, dark, or system to undo): Auto space
        // themes switch halves without changing the Mac's own setting (#155).
        if let v = dict["systemAppearance"] {
            NSApp.appearance = v == "system" ? nil : NSAppearance(named: v == "dark" ? .darkAqua : .aqua)
            return true
        }
        // externalURL=<url>: a link as another app hands it over (Air Traffic Control, #258);
        // the installed Cra would get one sent with `open`.
        if let url = dict["externalURL"] { openExternalURL(url); return true }
        // appLinkOwnedByCra=<scheme>: Cra stands as the Mac's app for it (#821; AppLinkPrompt).
        if let scheme = dict["appLinkOwnedByCra"] {
            AppLinkPrompt.debugSchemesOwnedByCra = scheme.isEmpty ? [] : [scheme.lowercased()]
            return true
        }
        // appLinkOpenedByApp=<scheme>: another app stands as the Mac's app for it, and opens nothing (AppLinkPrompt).
        if let scheme = dict["appLinkOpenedByApp"] {
            AppLinkPrompt.debugSchemesOpenedByApp = scheme.isEmpty ? [] : [scheme.lowercased()]
            return true
        }
        // airTrafficControl=<png path>: the Air Traffic Control sheet with the current routes,
        // drawn off screen (#258), so its popups can be checked without taking the screen.
        if let out = dict["airTrafficControl"] {
            // Focus/type into a real URL field, or click a control, for the multi-address editing scenario (#2648).
            let focus = dict["airTrafficControlFocus"].flatMap(Int.init)
            let click = (dict["airTrafficControlClick"] ?? "").split(separator: ":").compactMap { Double($0) }
            let editing = focus != nil || click.count == 2
            let host = NSHostingView(rootView: AirTrafficControlView().environment(store).background(Color.settingsWindow))
            host.frame = NSRect(x: 0, y: 0, width: 508, height: 440)
            let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 508, height: 440),
                                  styleMask: editing ? .titled : .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            // &airTrafficControlDrag=<y>:<to y>[:<held seconds>]: a route's handle dragged from one height to another, in
            // points from the top, drawn while it is held; then the routes in their new order. &airTrafficControlEscape=1
            // presses Escape before the button is let go.
            let drag = (dict["airTrafficControlDrag"] ?? "").split(separator: ":").compactMap { Double($0) }
            let held = drag.count >= 2
            func mouse(_ type: NSEvent.EventType, _ y: Double, x: Double = 38) {
                guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: host.bounds.height - y), modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
                TestGesture.post(e)
            }
            if editing {
                window.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if let focus {
                        func fields(_ view: NSView) -> [NSTextField] {
                            view.subviews.flatMap { child in
                                if let field = child as? NSTextField, field.isEditable { return [field] }
                                return fields(child)
                            }
                        }
                        let sorted = fields(host).sorted {
                            let a = host.convert($0.bounds, from: $0), b = host.convert($1.bounds, from: $1)
                            return host.isFlipped ? a.midY < b.midY : a.midY > b.midY
                        }
                        if sorted.indices.contains(focus) {
                            window.makeFirstResponder(sorted[focus])
                            if let text = dict["airTrafficControlText"], let editor = sorted[focus].currentEditor() as? NSTextView {
                                editor.string = text
                                editor.didChangeText()
                            }
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    if click.count == 2 {
                        mouse(.leftMouseDown, click[1], x: click[0])
                        mouse(.leftMouseUp, click[1], x: click[0])
                    }
                }
            }
            let seconds = (drag.count > 2 ? drag[2] : 1) + (dict["airTrafficControlMoves"].flatMap(Double.init) ?? 0) / 60 + 0.3
            let handles = {
                func all(_ v: NSView) -> [RouteHandleView] { v.subviews.flatMap { ($0 as? RouteHandleView).map { [$0] } ?? all($0) } }
                return all(host)
            }
            if held {
                window.orderBack(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { mouse(.leftMouseDown, drag[0]) }
                // &airTrafficControlMoves=<n>: in n moves a 60th of a second apart, with what each cost the main thread and
                // how many rows were built again meanwhile.
                let moves = dict["airTrafficControlMoves"].flatMap(Int.init) ?? 10
                var cpu: UInt64 = 0, built = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.51) {
                    mouse(.leftMouseDragged, drag[0] + (drag[1] < drag[0] ? -3 : 3))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    (cpu, built) = (MainLoopObserver.threadCPU(), RouteFields.debugBuilt)
                }
                for i in 1...moves {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + Double(i) / 60) {
                        mouse(.leftMouseDragged, drag[0] + (drag[1] - drag[0]) * Double(i) / Double(moves))
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85 + Double(moves) / 60) {
                    let each = Double(MainLoopObserver.threadCPU() - cpu) / 1_000_000 / Double(moves)
                    CraLog.note("air traffic control moves: \(moves), \(String(format: "%.2f", each)) ms each, rows built \(RouteFields.debugBuilt - built)")
                }
                // Closed once the drag has ended: with the release still in the queue (a slow Mac), AppKit kept waiting for
                // it, and in that run loop mode Cra reads no more commands.
                var monitor: Any?
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [store] event in
                    guard event.windowNumber == window.windowNumber else { return event }
                    monitor.map(NSEvent.removeMonitor)
                    RunLoop.main.perform(inModes: [.default]) {
                        MainActor.assumeIsolated {
                            CraLog.note("air traffic control dragged: \(store.settings.linkRoutes.map(\.text).joined(separator: " "))")
                            window.close()
                        }
                    }
                    return event
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9 + seconds) {
                    CraLog.note("air traffic control handle: \(handles().first(where: \.isHeld)?.debugState ?? "none held")")
                    guard dict["airTrafficControlEscape"] == "1",
                          let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                   charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) else { return }
                    TestGesture.post(e)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1 + seconds) {
                    let before = MainLoopObserver.threadCPU()
                    mouse(.leftMouseUp, drag[1])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        CraLog.note("air traffic control drop: \((MainLoopObserver.threadCPU() - before) / 1_000_000) ms")
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (held ? 0.8 + seconds : editing ? 1 : 0.5)) {
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                }
                CraLog.note("air traffic control drawn to \(out)")
                if editing {
                    CraLog.note("air traffic control addresses: \(self.store.settings.linkRoutes.map { $0.texts.joined(separator: " | ") }.joined(separator: " ; "))")
                }
                if !held { window.close() }
            }
            return true
        }
        // littleShown=<label>: the newest Little Window's "Open in" space, page profile, its address
        // pill's padlock and text (#330), how many browser windows are in front of it on screen (#500) and how many
        // windows of other apps are over it.
        // littleCommit=<typed>: the newest Little Window's command bar commits its "Switch to"
        // row for what was typed, as ↩ on it does (#316).
        if let typed = dict["littleCommit"] { littleWindows.last?.debugCommit(typed); return true }
        // littleProfile=<name>: the newest Little Window's page moved to the profile of that name
        // ("Default"), as a pick in its address pill's menu with "Don't ask again" on.
        if let name = dict["littleProfile"] { littleWindows.last?.debugChangeProfile(named: name); return true }
        // littleKey=<n>: the nth Little Window (oldest first) picked as Mission Control picks one (#581);
        // littleOrder=<label>: Cra's browser and Little Windows, front to back, as the window server has them.
        if let n = dict["littleKey"].flatMap(Int.init), littleWindows.indices.contains(n) { littleWindows[n].debugPick(); return true }
        // mainFrame=x,y,w,h / littleFrame=x,y,w,h: the browser window or the newest Little Window placed at that
        // frame, in points from the top left of its screen's visible area, so a scenario can keep them apart
        // (#659). littleClose=point: where the newest Little Window's close button is, in the top-left screen
        // points scenario.sh's `click` uses: "little close point: <x> <y>".
        if let spec = dict["mainFrame"] ?? dict["littleFrame"] {
            let n = spec.split(separator: ",").compactMap { Double($0) }
            let target = dict["mainFrame"] != nil ? main.window : littleWindows.last(where: { !$0.isPeek })?.window
            if n.count == 4, let w = target, let screen = w.screen ?? NSScreen.main {
                let v = screen.visibleFrame
                w.setFrame(NSRect(x: v.minX + n[0], y: v.maxY - n[1] - n[3], width: n[2], height: n[3]), display: true)
            }
            return true
        }
        // littleGlyphs=<label>: the weights the newest Little Window's puzzle piece and Copy Link are drawn in (PR #1905):
        // "little glyphs <label>: puzzle=<weight> link=<weight>".
        if let label = dict["littleGlyphs"] {
            CraLog.note("little glyphs \(label): \(littleWindows.last(where: { !$0.isPeek })?.debugGlyphs ?? "none")")
            return true
        }
        // littlePuzzle=point: where the newest Little Window's puzzle piece is, the same way (#1157).
        if dict["littlePuzzle"] != nil {
            guard let p = littleWindows.last(where: { !$0.isPeek })?.puzzlePointOnScreen, let top = NSScreen.screens.first?.frame.maxY
            else { CraLog.note("little puzzle point: none"); return true }
            CraLog.note("little puzzle point: \(Int(p.x)) \(Int(top - p.y))")
            return true
        }
        // littleNav=<label>: whether the newest Little Window shows its Back arrow, where its address pill starts, whether a
        // press on Back would move the window, what a press there reaches, and its page's address:
        // "little nav <label>: back=<0|1> pillX=<x> pressMoves=<0|1> hitBack=bar url=<url>".
        if let label = dict["littleNav"] {
            let w = littleWindows.last(where: { !$0.isPeek })
            // &click=back: a mouse up where Back sits first, through the bar's own mouseUp; the line says whether it
            // landed (clicked=1) and what the window shows a moment later.
            if dict["click"] == "back", let w {
                let clicked = w.debugClickBack()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak w] in
                    CraLog.note("little nav \(label): clicked=\(clicked ? 1 : 0) \(w.map { "\($0.debugNav) url=\($0.currentURL)" } ?? "closed")")
                }
                return true
            }
            CraLog.note("little nav \(label): \(w.map { "\($0.debugNav) url=\($0.currentURL)" } ?? "none")")
            return true
        }
        // littleEdge=point (#1698): the middle of the newest Little Window's right edge, 1 pt inside, where a press
        // resizes it, the same way: "little edge point: <x> <y>", for scenario.sh's `drag little-edge`.
        if dict["littleEdge"] != nil {
            guard let w = littleWindows.last(where: { !$0.isPeek })?.window, let top = NSScreen.screens.first?.frame.maxY
            else { CraLog.note("little edge point: none"); return true }
            CraLog.note("little edge point: \(Int(w.frame.maxX) - 1) \(Int(top - w.frame.midY))")
            return true
        }
        // windowEdge=point (#2747): the same of the browser window's right edge, "window edge point: <x> <y>", for
        // scenario.sh's `drag window-edge`.
        if dict["windowEdge"] != nil {
            guard let w = main.window, let top = NSScreen.screens.first?.frame.maxY
            else { CraLog.note("window edge point: none"); return true }
            CraLog.note("window edge point: \(Int(w.frame.maxX) - 1) \(Int(top - w.frame.midY))")
            return true
        }
        // littleSpot=bar|page&window=<n> (#1698): where a hand clicks the nth Little Window (oldest first; the newest
        // without &window) back to the front: the empty strip of its bar under the address (the press moves the
        // window, nothing in the bar takes it), or the middle of its page: "little spot point: <x> <y>". littleSpot=peek: the middle of the shown Peek's page (#2594).
        if let spot = dict["littleSpot"] {
            guard let little = spot == "peek" ? littleWindows.last(where: { $0.isPeek && !$0.isParked }) : debugLittle(dict["window"]), let w = little.window,
                  let top = NSScreen.screens.first?.frame.maxY else { CraLog.note("little spot point: none"); return true }
            let view = spot == "bar" ? little.shell.toolbarHost : little.browser?.containerView
            // A Peek's card is drawn in the browser window (PeekInWindowHost).
            guard let view, let shownIn = view.window, shownIn === w.drawnIn else { CraLog.note("little spot point: none"); return true }
            let local = spot == "bar" ? NSPoint(x: view.bounds.midX, y: view.isFlipped ? view.bounds.maxY - 3 : 3)
                : NSPoint(x: view.bounds.midX, y: view.bounds.midY)
            let p = shownIn.convertPoint(toScreen: view.convert(local, to: nil))
            CraLog.note("little spot point: \(Int(p.x)) \(Int(top - p.y))")
            return true
        }
        if dict["littleClose"] != nil {
            guard let w = littleWindows.last(where: { !$0.isPeek })?.window, let button = w.standardWindowButton(.closeButton),
                  let top = NSScreen.screens.first?.frame.maxY else { CraLog.note("little close point: none"); return true }
            let r = w.convertToScreen(button.convert(button.bounds, to: nil))
            CraLog.note("little close point: \(Int(r.midX)) \(Int(top - r.midY))")
            return true
        }
        // keyOnComingForward=1: the browser window made key the next time Cra comes forward, before the window
        // AppKit gives the keyboard back to, as AppKit does by itself at times (#659). &window=<n>: the nth browser
        // window (oldest first) instead, one other than the window in use.
        if dict["keyOnComingForward"] != nil {
            debugKeyOnComingForward = true
            debugKeyOnComingForwardWindow = dict["window"].flatMap(Int.init)
                .flatMap { mainWindows.indices.contains($0) ? mainWindows[$0].window : nil }
            return true
        }
        // linkOnComingForward=1: the next time Cra comes forward counts as for a link clicked in another app (#607).
        // =none: for a link that never arrives (#2596).
        if let link = dict["linkOnComingForward"] {
            debugLinkOnComingForward = link
            return true
        }
        // littleFocus=<label> (#646, #641): whether Cra is the active app, which Little Window (oldest first) has
        // the keys, and how many other apps' windows are over the newest one
        // and (mainOver, #659) the browser window.
        // toolbarDoubleClick=<label> (#685): a double click on the focused page's toolbar where no button is, through the
        // app's event queue as a mouse sends it; cra.log says whether the window zoomed. toolbarDoubleClick=point
        // instead notes where that spot is on screen, top-left points, for scenario.sh's `click toolbar-empty`
        // ("toolbar empty point: <x> <y>"), and toolbarZoom=<label> whether the window has zoomed since.
        // pageTop=point (#685): where scenario.sh's `click page-top` presses, 5 pt into the focused page's top, a third
        // of the way across: "page top point: <x> <y>", top-left screen points. toolbarZoom then says whether it zoomed.
        // sidebarEmpty=point (#722): where scenario.sh's `click sidebar-empty` presses, in the docked sidebar's empty
        // space a third of the way up from its bottom, a spot only the sidebar itself takes: "sidebar empty point: <x> <y>".
        // The floating sidebar's too, in its panel (#1491).
        if dict["sidebarEmpty"] == "point" {
            let host = main.shell.sidebarHost
            guard let w = main.window, let hw = host.window, hw === w || hw.parent === w, !host.isHidden,
                  let frame = hw.contentView?.superview, let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("sidebar empty point: none"); return true
            }
            let inWindow = host.convert(NSPoint(x: host.bounds.midX, y: host.isFlipped ? host.bounds.maxY - host.bounds.height / 3 : host.bounds.minY + host.bounds.height / 3), to: nil)
            let onScreen = hw.convertPoint(toScreen: inWindow)
            let hit = frame.hitTest(frame.convert(inWindow, from: nil))
            CraLog.note("sidebar empty hit: \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
            CraLog.note("sidebar empty point: \(Int(onScreen.x)) \(Int(top - onScreen.y))")
            return true
        }
        // newTabRowPoint=1: where scenario.sh's `click new-tab-row` presses, the middle of the sidebar's New Tab row, in the
        // floating sidebar's panel too: "new tab row point: <x> <y>", top-left screen points.
        if dict["newTabRowPoint"] != nil {
            guard let row = ViewSnapshot.find("NewTabRowView", in: main.shell.sidebarHost.window), let w = row.window,
                  let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("new tab row point: none"); return true
            }
            let p = w.convertPoint(toScreen: row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil))
            CraLog.note("new tab row point: \(Int(p.x)) \(Int(top - p.y))")
            return true
        }
        // todayClearPoint=1 (#1748): where scenario.sh's `click today-clear` presses, the middle of the shown space's Clear
        // above Today, shown while the pointer is in the sidebar: "today clear point: <x> <y>", top-left screen points.
        if dict["todayClearPoint"] != nil {
            guard let clear = ViewSnapshot.find("ClearButton", in: main.shell.sidebarHost.window), let w = clear.window,
                  let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("today clear point: none"); return true
            }
            let p = w.convertPoint(toScreen: clear.convert(NSPoint(x: clear.bounds.midX, y: clear.bounds.midY), to: nil))
            CraLog.note("today clear point: \(Int(p.x)) \(Int(top - p.y))")
            return true
        }
        // sidebarSliders=point (#1514): where scenario.sh's `click sidebar-sliders` presses, the middle of the sidebar's address
        // field's Site Control Center button: "sidebar sliders point: <x> <y>", top-left screen points.
        if dict["sidebarSliders"] == "point" {
            guard let button = (main.shell.sidebarHost as? SidebarView)?.siteControlsButtonFrameOnScreen, !button.isEmpty,
                  let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("sidebar sliders point: none"); return true
            }
            CraLog.note("sidebar sliders point: \(Int(button.midX)) \(Int(top - button.midY))")
            return true
        }
        // paneMiddle=<n> (#1226): where scenario.sh's `click pane <n>` presses, the middle of the n-th pane's page (from 1, left
        // to right): "pane middle point: <x> <y>", top-left screen points.
        if let n = dict["paneMiddle"].flatMap(Int.init) {
            let cards = main.shell.paneCards
            guard cards.indices.contains(n - 1), let w = main.window, let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("pane middle point: none"); return true
            }
            let area = cards[n - 1].webArea.convert(cards[n - 1].webArea.bounds, to: nil)
            let onScreen = w.convertPoint(toScreen: NSPoint(x: area.midX, y: area.midY))
            CraLog.note("pane middle point: \(Int(onScreen.x)) \(Int(top - onScreen.y))")
            return true
        }
        // screenTop=point: the top edge of the key window's screen, in its middle, where a resting pointer makes macOS slide
        // a full-screen window's title bar down (#1651): "screen top point: <x> <y>", top-left screen points.
        if dict["screenTop"] == "point" {
            guard let screen = (NSApp.keyWindow ?? main.window)?.screen, let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("screen top point: none"); return true
            }
            CraLog.note("screen top point: \(Int(screen.frame.midX)) \(Int(top - screen.frame.maxY))")
            return true
        }
        // contentEmpty=point: the middle of the content area beside the sidebar, where a space with no tab open shows
        // nothing (#2278): "content empty point: <x> <y>", top-left screen points.
        if dict["contentEmpty"] == "point" {
            guard let w = main.window, let shell = main.shell, let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("content empty point: none"); return true
            }
            let area = shell.contentContainer.convert(shell.contentContainer.bounds, to: nil)
            let onScreen = w.convertPoint(toScreen: NSPoint(x: area.midX, y: area.midY))
            CraLog.note("content empty point: \(Int(onScreen.x)) \(Int(top - onScreen.y))")
            return true
        }
        // windowFrameSpot=strip|top|right|bottom (#2848): a spot of the browser window's own frame, round its card, for
        // scenario.sh's `click window-frame`: the strip above the card, the top edge AppKit resizes at, and the margin right
        // of and under the card: "window frame spot point: <x> <y>", top-left screen points.
        if let spot = dict["windowFrameSpot"] {
            guard let w = main.window as? CraWindow, let strip = w.debugTitleStripPoints(), let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("window frame spot point: none"); return true
            }
            let inWindow = switch spot {
            case "top": strip.edge
            case "right": NSPoint(x: w.frame.width - 4, y: w.frame.height / 2)
            case "bottom": NSPoint(x: strip.strip.x, y: 4)
            default: strip.strip
            }
            let onScreen = w.convertPoint(toScreen: inWindow)
            CraLog.note("window frame spot point: \(Int(onScreen.x)) \(Int((top - onScreen.y).rounded(.up)))")
            return true
        }
        // windowInUse=<label> (#2848): whether Cra is the active app and its browser window has the keyboard (and is main).
        if let label = dict["windowInUse"] {
            let key = NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none"
            CraLog.note("window in use \(label): craActive=\(NSApp.isActive ? 1 : 0) key=\(main.window?.isKeyWindow == true ? 1 : 0) main=\(main.window?.isMainWindow == true ? 1 : 0) bar=\(main.commandBar.isOpen ? 1 : 0) keyWindow=\(key)")
            return true
        }
        // windowsSideBySide=1: the first two browser windows on the left and right half of the screen, so a click reaches
        // the one that isn't in use (#2290).
        if dict["windowsSideBySide"] == "1" {
            guard mainWindows.count > 1, let visible = main.window?.screen?.visibleFrame else {
                CraLog.note("windows side by side: needs two"); return true
            }
            let half = (visible.width / 2).rounded(.down)
            for (i, w) in mainWindows.prefix(2).enumerated() {
                w.window?.setFrame(NSRect(x: visible.minX + CGFloat(i) * half, y: visible.minY, width: half, height: visible.height), display: true)
            }
            return true
        }
        // elsewherePage=point: the middle of the first page a window shows dimmed because another window has it (#2290):
        // "elsewhere page point: <x> <y>", top-left screen points.
        if dict["elsewherePage"] == "point" {
            guard let (w, card) = mainWindows.lazy.compactMap({ m in m.shell.paneCards.first(where: \.showsElsewhere).flatMap { c in m.window.map { ($0, c) } } }).first,
                  let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("elsewhere page point: none"); return true
            }
            let area = card.webArea.convert(card.webArea.bounds, to: nil)
            let onScreen = w.convertPoint(toScreen: NSPoint(x: area.midX, y: area.midY))
            CraLog.note("elsewhere page point: \(Int(onScreen.x)) \(Int(top - onScreen.y))")
            return true
        }
        if dict["pageTop"] == "point" {
            guard let card = main.shell.focusedCard, let w = main.window, let top = NSScreen.screens.first?.frame.maxY else {
                CraLog.note("page top point: none"); return true
            }
            toolbarDoubleClickFrame = w.frame
            let area = card.webArea.convert(card.webArea.bounds, to: nil)
            let onScreen = w.convertPoint(toScreen: NSPoint(x: area.minX + area.width / 3, y: area.maxY - 5))
            CraLog.note("page top point: \(Int(onScreen.x)) \(Int(top - onScreen.y))")
            return true
        }
        // stripDoubleClick=<label>: the window on the left half of its screen, a click on its top edge, which AppKit takes to
        // resize the window, then a double click on the strip above the card (its first click starts a window drag), all
        // through the app's event queue as a mouse sends them; two seconds later cra.log says whether the window zoomed and
        // stayed so. The release of the double click went on to AppKit's title bar, which had the edge's press, and it
        // zoomed the window straight back (3 Dec 2026, TitleStripPress).
        if let label = dict["stripDoubleClick"] {
            // On the left half of its screen at full height, as Rectangle's ⌃⌥← leaves it: the zoom only widens the window,
            // so the release still lands on the strip.
            guard let w = main.window as? CraWindow, let visible = w.screen?.visibleFrame else {
                CraLog.note("strip double click \(label): no window"); return true
            }
            w.setFrame(NSRect(x: visible.minX, y: visible.minY, width: (visible.width / 2).rounded(), height: visible.height), display: true)
            // The clicks once the window has settled there.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let at = w.debugTitleStripPoints() else { CraLog.note("strip double click \(label): no strip"); return }
                let before = w.frame
                for (location, clicks) in [(at.edge, 1), (at.strip, 1), (at.strip, 2)] {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let e = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) {
                            NSApp.postEvent(e, atStart: false)
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    CraLog.note("strip double click \(label): zoomed=\(w.isZoomed ? 1 : 0) grew=\(w.frame.width > before.width + 1 ? 1 : 0)")
                }
            }
            return true
        }
        if let label = dict["toolbarZoom"], let w = main.window {
            let before = toolbarDoubleClickFrame ?? w.frame
            CraLog.note("toolbar zoom \(label): zoomed=\(w.isZoomed ? 1 : 0) grew=\(w.frame.width > before.width + 1 || w.frame.height > before.height + 1 ? 1 : 0)")
            return true
        }
        // toolbarButton=<key> (#1295): where the focused page's toolbar button for <key> (captureWindow, console, …) is,
        // its centre in top-left screen points, for scenario.sh's `click toolbar-button <key>`: "toolbar button point: <x> <y>".
        if let key = dict["toolbarButton"] {
            let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView
            if let p = bar?.debugButtonPoint(key) { CraLog.note("toolbar button point: \(Int(p.x)) \(Int(p.y))") }
            else { CraLog.note("toolbar button point: none") }
            return true
        }
        // titlebarZoomTargets=<label> (#1671): what in the browser window's hidden title bar band a double click would zoom the
        // window for as well as press. AppKit's title bar double-click gesture (macOS 27) zooms for a view that takes its own
        // clicks there unless it is an NSControl or marks itself out with _opaqueRectForWindowMoveWhenInTitlebar, as the
        // toolbar's buttons do since #1078. Every spot of the band, 2 pt apart, goes through the window's own hit test.
        // "titlebar zoom targets <label>: none", or the classes of the views that would zoom. The bars whose empty part
        // stands in for the title bar (#685) are left out.
        if let label = dict["titlebarZoomTargets"] {
            guard let w = main.window, let frameView = w.contentView?.superview else {
                CraLog.note("titlebar zoom targets \(label): no window"); return true
            }
            let band = max(28, w.frame.height - w.contentLayoutRect.maxY)
            let standIns: [AnyClass] = [PaneToolbarView.self, SidebarTopBarView.self, WindowContentGrabber.self]
            var found: [String] = []
            for y in stride(from: w.frame.height - 1, to: w.frame.height - band, by: -2) {
                for x in stride(from: CGFloat(1), to: w.frame.width - 1, by: 2) {
                    guard let v = frameView.hitTest(frameView.convert(NSPoint(x: x, y: y), from: nil)), !v.mouseDownCanMoveWindow,
                          !(v is NSControl), !standIns.contains(where: { v.isKind(of: $0) }) else { continue }
                    let marked = titlebarExclusion(of: v)?.isEmpty == false
                    let name = String(describing: type(of: v))
                    if !marked, !found.contains(name) { found.append(name) }
                }
            }
            CraLog.note("titlebar zoom targets \(label): \(found.isEmpty ? "none" : found.joined(separator: ","))")
            return true
        }
        // paneBarTitlebarDrag=<label> (#2711): for every visible pane's toolbar, whether it excludes itself from
        // AppKit's title-bar window-move region and whether WindowServer's drag region still covers an empty spot on it.
        if let label = dict["paneBarTitlebarDrag"] {
            guard let w = main.window, let frameView = w.contentView?.superview else {
                CraLog.note("pane bar titlebar drag \(label): no window"); return true
            }
            w.layoutIfNeeded()
            w.displayIfNeeded()
            let dragSel = NSSelectorFromString("_shouldZoomInDragRegionAtLocation:")
            let inDragRegion: (NSPoint) -> Bool = { p in
                guard let method = class_getInstanceMethod(NSWindow.self, dragSel) else { return false }
                let fn = unsafeBitCast(method_getImplementation(method), to: (@convention(c) (NSWindow, Selector, NSPoint) -> Bool).self)
                return fn(w, dragSel, p)
            }
            var excluded: [String] = []
            var dragRegion: [String] = []
            for card in main.shell.paneCards {
                guard let bar = card.toolbarHost as? PaneToolbarView, !bar.isHiddenOrHasHiddenAncestor else { continue }
                let y = bar.bounds.midY
                let emptyX = stride(from: bar.bounds.maxX - 12, to: bar.bounds.minX, by: -4).first { x in
                    let p = bar.convert(NSPoint(x: x, y: y), to: nil)
                    return frameView.hitTest(frameView.convert(p, from: nil)) === bar
                }
                guard let x = emptyX else {
                    excluded.append("?")
                    dragRegion.append("?")
                    continue
                }
                let excl = titlebarExclusion(of: bar)
                excluded.append(excl.map { !$0.isEmpty && $0.contains(NSPoint(x: x, y: y)) } == true ? "1" : "0")
                dragRegion.append(inDragRegion(bar.convert(NSPoint(x: x, y: y), to: nil)) ? "1" : "0")
            }
            CraLog.note("pane bar titlebar drag \(label): panes=\(excluded.count) excluded=\(excluded.joined(separator: ",")) dragRegion=\(dragRegion.joined(separator: ","))")
            return true
        }
        // sidebarDoubleClick=<label>&on=<key> (#1671): a double click on the sidebar header's button for <key> (back,
        // forward, reload…), 2 pt inside its lower edge, through the window's event queue as a mouse sends it; a second
        // later "sidebar double click <label>: zoomed=<0|1> resized=<0|1>": the window the reporter had enlarged shrank.
        if let label = dict["sidebarDoubleClick"] {
            guard let key = dict["on"], let w = main.window,
                  let button = (main.shell.sidebarHost as? SidebarView)?.debugHeaderButtonFrameOnScreen(key) else {
                CraLog.note("sidebar double click \(label): no button"); return true
            }
            let at = w.convertPoint(fromScreen: NSPoint(x: button.midX, y: button.minY + 2))
            let before = w.frame
            for clicks in [1, 2] {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) {
                        NSApp.postEvent(e, atStart: false)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                CraLog.note("sidebar double click \(label): zoomed=\(w.isZoomed ? 1 : 0) resized=\(w.frame.size == before.size ? 0 : 1)")
            }
            return true
        }
        // windowDoubleClick=<label>&at=x,y (#2114): a double click at x,y of the front window (points from its top-left
        // corner) through the app's event queue as a mouse sends it; cra.log names the view hit there and, a second
        // later, whether the window zoomed: "window double click <label>: hit=<view> zoomed=0|1 grew=0|1".
        if let label = dict["windowDoubleClick"], let g = dict["at"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2,
           let w = main.window, let frameView = w.contentView?.superview {
            let at = NSPoint(x: g[0], y: w.frame.height - g[1])
            let hit = frameView.hitTest(frameView.convert(at, from: nil)).map { String(describing: type(of: $0)) } ?? "nil"
            let before = w.frame
            for clicks in [1, 2] {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) {
                        NSApp.postEvent(e, atStart: false)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                CraLog.note("window double click \(label): hit=\(hit) zoomed=\(w.isZoomed ? 1 : 0) grew=\(w.frame.width > before.width + 1 || w.frame.height > before.height + 1 ? 1 : 0)")
            }
            return true
        }
        if let label = dict["toolbarDoubleClick"] {
            guard let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView, let w = main.window,
                  let frameView = w.contentView?.superview else {
                CraLog.note("toolbar double click \(label): no toolbar"); return true
            }
            let y = bar.bounds.midY
            // The window's own hit test, not only the bar's: edge to edge the bar reaches the window's edge, where
            // AppKit's resize edge takes a double click (it grows the window to the screen's edge).
            let empty = stride(from: bar.bounds.maxX - 1, to: bar.bounds.minX, by: -4).first { x in
                let p = bar.convert(NSPoint(x: x, y: y), to: nil)
                return frameView.hitTest(frameView.convert(p, from: nil)) === bar
            }
            let at: NSPoint
            if let key = dict["on"] {
                // &on=<control> (address, back, forward, reload…): the double click lands 2 pt inside that control's lower edge.
                guard let control = bar.debugControlFrameOnScreen(key) else { CraLog.note("toolbar double click \(label): no \(key)"); return true }
                at = w.convertPoint(fromScreen: NSPoint(x: control.midX, y: control.minY + 2))
            } else {
                guard let x = empty else { CraLog.note("toolbar double click \(label): no empty spot"); return true }
                at = bar.convert(NSPoint(x: x, y: y), to: nil)
            }
            let before = w.frame
            toolbarDoubleClickFrame = before
            if label == "point" {
                let onScreen = w.convertPoint(toScreen: at)
                guard let top = NSScreen.screens.first?.frame.maxY else { CraLog.note("toolbar empty point: none"); return true }
                CraLog.note("toolbar empty point: \(Int(onScreen.x)) \(Int(top - onScreen.y))")
                return true
            }
            for clicks in [1, 2] {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) {
                        NSApp.postEvent(e, atStart: false)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                CraLog.note("toolbar double click \(label): zoomed=\(w.isZoomed ? 1 : 0) grew=\(w.frame.width > before.width + 1 || w.frame.height > before.height + 1 ? 1 : 0)")
            }
            return true
        }
        // littleOtherDesktop=<n> (#738): the n-th Little Window (oldest first, Peeks left out) counts as on another
        // desktop, as if opened there; a test copy can't make or switch desktops.
        if let n = dict["littleOtherDesktop"].flatMap(Int.init) {
            let lw = littleWindows.filter { !$0.isPeek }
            if lw.indices.contains(n) { lw[n].debugOnOtherDesktop = true }
            return true
        }
        // mainOtherSpace=1 (#1459): the front browser window counts as on a Space that isn't in front (full screen while
        // a Little Window is used on another desktop); a test copy can't switch Spaces.
        // mainOtherSpace=unlisted (#1930): AppKit still calls it showing, and only the window server's list leaves it out.
        if let off = dict["mainOtherSpace"] {
            main.debugOffActiveSpace = off == "1"
            main.debugUnlisted = off == "unlisted"
            return true
        }
        // littleKeys=<label> (#1698): what in the newest Little Window takes typed keys (⌘C) once it is key, whether or
        // not Cra is in front: "page" when it is the page's own view, else its class; whether the window is key, and its
        // width (a resize by its edge).
        if let label = dict["littleKeys"] {
            guard let little = debugLittle(dict["window"]), let w = little.window else {
                CraLog.note("little keys \(label): no little window"); return true
            }
            let render = little.browser.flatMap { EmbeddedPages.renderView(in: $0.containerView) }
            let to = w.firstResponder.map { $0 === render ? "page" : NSStringFromClass(type(of: $0)) } ?? "nothing"
            CraLog.note("little keys \(label): to \(to) key=\(w.isKeyWindow ? 1 : 0) width=\(Int(w.frame.width))")
            return true
        }
        if let label = dict["littleFocus"] {
            var key = NSApp.keyWindow
            while let parent = key?.parent { key = parent }
            let lw = littleWindows.filter { !$0.isPeek }
            let i = lw.firstIndex { $0.window === key }
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let over = lw.last?.window.map { String(LittleWindowRaise.othersOver($0.windowNumber, in: info)) } ?? "-"
            // mainOver (#659): other apps' windows over the browser window; 0 once it came forward.
            let mainOver = main.window.map { String(LittleWindowRaise.othersOver($0.windowNumber, in: info)) } ?? "-"
            let mainKey = key != nil && key === main.window ? 1 : 0
            CraLog.note("little focus \(label): active=\(NSApp.isActive ? 1 : 0) key=\(i.map { "little\($0)" } ?? (mainKey == 1 ? "main" : "none")) over=\(over) windows=\(lw.count) mainOver=\(mainOver)")
            return true
        }
        if let label = dict["littleOrder"] {
            var names: [Int: String] = [:]
            for (i, m) in mainWindows.enumerated() { if let w = m.window { names[w.windowNumber] = "main\(i)" } }
            for (i, l) in littleWindows.enumerated() where !l.isPeek { if let w = l.window { names[w.windowNumber] = "little\(i)" } }
            let order = (NSWindow.windowNumbers(options: .allSpaces) ?? []).compactMap { names[$0.intValue] }
            CraLog.note("little order \(label): \(order.joined(separator: " "))")
            return true
        }
        // appActivated=1: AppKit's didBecomeActive, as when Cra comes forward (Mission Control's pick of a Little
        // Window, #581); a background test copy is refused the real thing.
        if dict["appActivated"] != nil { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp); return true }
        // appResigned=1: AppKit's didResignActive, as when another app comes forward; a background copy never has the real one.
        if dict["appResigned"] != nil { NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp); return true }
        // littleActivation=<label>: whether the newest Little Window is a non-activating panel (its style and AppKit's
        // own flag, which the WindowServer goes by), and the kind of Space it is on (#581).
        if let label = dict["littleActivation"], let w = littleWindows.last(where: { !$0.isPeek })?.window {
            let prevents = (w as? LittleWindow)?.preventsActivation.map { $0 ? "1" : "0" } ?? "?"
            CraLog.note("little activation \(label): nonactivating=\(w.styleMask.contains(.nonactivatingPanel) ? 1 : 0) prevents=\(prevents) space=\(WindowSpaces.space(of: w))")
            return true
        }
        // littleRow=<text>&typed=<text>: the newest Little Window's ⌘L bar picks the row for that page (#599).
        if let address = dict["littleRow"] { littleWindows.last?.debugPickRow(containing: address, typed: dict["typed"] ?? ""); return true }
        // littleMenu=<step>: the newest Little Window's "Open in" menu, see debugMenu (#331).
        if let step = dict["littleMenu"] { littleWindows.last?.debugMenu(step); return true }
        // littleFind=<label>: the newest Little Window's (or Peek's) find bar: shown, where on its page,
        // the keys, the search and the page's count (#577). key=…&target=littleFind types into it.
        // littleFindQuery=<text>: that text in its field, as typed (each change searches).
        if let q = dict["littleFindQuery"] { littleWindows.last?.finder.overlay.findQuery = q; return true }
        if let label = dict["littleFind"] { CraLog.note(littleWindows.last?.finder.readout(label) ?? "little find \(label): no window"); return true }
        // littleFindPlace=<label>: whether that bar's own window is on screen, and who has the keyboard.
        if let label = dict["littleFindPlace"] {
            let w = littleWindows.last
            CraLog.note(w?.finder.placeReadout(label, page: w?.browser?.containerView) ?? "little find place \(label): no window"); return true
        }
        // Ask on Page in a Peek (#1097), as askOnPage=, askQuery=, ask= and askFindQuote= in a browser window:
        // littleAskOnPage=<label> logs which the panel shows (card, bar or none) and the card's state;
        // littleAskQuery=<text> opens ⌘F, types it and presses Return; littleAsk=<question> asks;
        // littleAskFindQuote=<n> presses the last answer's nth Find on Page; littleFindState=<label> logs
        // the page's search (its count, whether that count is final, ordinary or a quote's).
        if let label = dict["littleAskOnPage"] {
            CraLog.note(littleWindows.last?.finder.askReadout(label) ?? "ask \(label): no window"); return true
        }
        if let label = dict["littleFindState"] {
            CraLog.note(littleWindows.last?.finder.findStateReadout(label) ?? "little find state \(label): no window"); return true
        }
        if let q = dict["littleAskQuery"], let finder = littleWindows.last?.finder {
            finder.show()
            finder.overlay.findQuery = q
            finder.ask?.submit(shift: false)
            return true
        }
        if let q = dict["littleAsk"], let finder = littleWindows.last?.finder { finder.show(); finder.ask?.ask(q); return true }
        if let n = dict["littleAskFindQuote"].flatMap(Int.init) { littleWindows.last?.finder.ask?.debugFindQuote(n); return true }
        // littleCard=<step>: the newest Little Window's card, see debugCardStep (#337).
        if let step = dict["littleCard"] { littleWindows.last?.debugCardStep(step); return true }
        // littleToolbar=<command>: the newest Little Window's floating toolbar, see debugToolbar (#435).
        if let command = dict["littleToolbar"] { littleWindows.last?.debugToolbar(command); return true }
        // littleWindowZoom=<label>: a click on the last Little Window's green button (#1849), then its size before and
        // half a second after: "little window zoom <label>: clicked 1000x700 -> 1728x1084 fills=1" (fills: its screen's
        // visible frame).
        if let label = dict["littleWindowZoom"] {
            let window = littleWindows.last?.window
            let button = window?.standardWindowButton(.zoomButton)
            let before = window?.frame.size ?? .zero
            button?.performClick(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let after = window?.frame ?? .zero
                let fills = window?.screen.map { after.equalTo($0.visibleFrame) } ?? false
                CraLog.note("little window zoom \(label): \(button == nil ? "no button" : "clicked") \(Int(before.width))x\(Int(before.height))"
                    + " -> \(Int(after.width))x\(Int(after.height)) fills=\(fills ? 1 : 0)")
            }
            return true
        }
        // littleExtensions=<label>[&press=1][&click=puzzle][&run=<id>]: the newest Little Window's puzzle piece
        // and Arc's extensions menu under it (#1157).
        if let label = dict["littleExtensions"] {
            let line = littleWindows.last?.debugExtensions(press: dict["press"] == "1", click: dict["click"], run: dict["run"]) ?? "no little window"
            CraLog.note("little extensions \(label): \(line)")
            return true
        }
        // deactivate=<label> (any but 1, which hands activation to Finder above): Cra stops being the
        // active app without bringing another one forward, so nothing of Cra's is key; then logs whether
        // the actions (⌘[, ⌘W…) still find the Little Window in front (keyLittleWindow's front-window
        // path, #495).
        if let label = dict["deactivate"] {
            NSApp.deactivate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                CraLog.note("deactivated \(label): active=\(NSApp.isActive ? 1 : 0) key=\(NSApp.keyWindow == nil ? 0 : 1) little=\(self.keyLittleWindow == nil ? 0 : 1)")
            }
            return true
        }
        // littleBarSwipe=<label>&fingers=right|left[&points=n]: a two-finger swipe over the newest
        // Little Window's address bar (#495).
        if let label = dict["littleBarSwipe"] {
            littleWindows.last?.debugBarSwipe(label, fingersRight: dict["fingers"] != "left",
                                              points: dict["points"].flatMap { Double($0) }.map { CGFloat($0) } ?? 120)
            return true
        }
        // littleSwipeBack=<label>[&go=1]: what Chromium's two-finger swipe asks the newest Little
        // Window's page before a swipe back starts, and with go=1 what it does at the end (#495).
        if let label = dict["littleSwipeBack"] {
            let b = littleWindows.last?.browser
            let root = b?.hostWindow.flatMap { EmbeddedPages.pageViews(of: $0)?.last ?? $0.contentView } ?? b?.containerView
            CraLog.note("little swipe back \(label): \(root.map { ChromiumHistorySwipe.debugSwipeBack(in: $0, perform: dict["go"] == "1") } ?? "no window")")
            return true
        }
        // inspectAt=x,y: Inspect in the page's right-click menu at that point of the page (the
        // newest Little Window's or Peek's with target=little); devToolsShown=<label>: where each
        // Little Window's and Peek's DevTools are, and whether the front tab has any (#348).
        if let g = dict["inspectAt"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2 {
            let b = dict["target"] == "little" ? littleWindows.last?.browser : main.currentBrowser
            b?.showDevToolsInspectingPoint(NSPoint(x: g[0], y: g[1]))
            return true
        }
        // pageFirstMouse=<label>: whether the current tab's page takes the click that brings a background Cra window
        // forward (acceptsFirstMouse). With another app in front it doesn't, as in Arc 1.174.3: that click only
        // brings Cra forward (PageFirstClick, #947).
        if let label = dict["pageFirstMouse"] {
            let b = main.currentBrowser
            let root = b?.hostWindow.flatMap { EmbeddedPages.pageViews(of: $0)?.last ?? $0.contentView } ?? b?.containerView
            let page = root.flatMap { EmbeddedPages.renderView(in: $0) }
            CraLog.note("page first mouse \(label): \(page.map { $0.acceptsFirstMouse(for: nil) ? "1" : "0" } ?? "no page")")
            return true
        }
        // pageUnreadableMouse=<label>: the current tab's page view is handed a mouse event at a point that is not a
        // number, as one reached a Google Doc when Cra came back with ⌘Tab (#1173). The page can't read
        // such an event, and before the engine dropped it the page's renderer dropped its input for good: it painted
        // but took no key or click again. First a move into the page, so Chromium passes the next event on (after an
        // event it took, its ignored-event path sends a leave built from the event).
        if let label = dict["pageUnreadableMouse"] {
            let b = main.currentBrowser
            let root = b?.hostWindow.flatMap { EmbeddedPages.pageViews(of: $0)?.last ?? $0.contentView } ?? b?.containerView
            guard let page = root.flatMap({ EmbeddedPages.renderView(in: $0) }), let w = page.window else {
                CraLog.note("page unreadable mouse \(label): no page")
                return true
            }
            let time = ProcessInfo.processInfo.systemUptime
            let inside = page.convert(NSPoint(x: page.bounds.midX, y: page.bounds.midY), to: nil)
            if let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: inside, modifierFlags: [], timestamp: time,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
                                                  userData: nil) {
                page.mouseEntered(with: enter)
            }
            if let exit = NSEvent.enterExitEvent(with: .mouseExited, location: NSPoint(x: CGFloat.nan, y: CGFloat.nan),
                                                 modifierFlags: [], timestamp: time, windowNumber: w.windowNumber, context: nil,
                                                 eventNumber: 0, trackingNumber: 0, userData: nil) {
                page.mouseExited(with: exit)
            }
            CraLog.note("page unreadable mouse \(label): sent")
            return true
        }
        // renameSelection=<label>: the colours of the window's field editor's selection while a row's name is edited
        // (#944: Arc's is the row's ink at 20 %, not the system's accent colour).
        if let label = dict["renameSelection"] {
            let editor = main.window?.firstResponder as? NSTextView
            let fill = editor?.selectedTextAttributes[.backgroundColor] as? NSColor
            let line = editor == nil ? "no field editor" : fill.map { c -> String in
                let system = c == NSColor.selectedTextBackgroundColor || c == NSColor.unemphasizedSelectedTextBackgroundColor
                return system ? "the system's accent" : "ink at \(Int((c.alphaComponent * 100).rounded())) %"
            } ?? "none"
            CraLog.note("rename selection \(label): \(line)")
            return true
        }
        // front=<label>: the Little Window that takes actions now (keyLittleWindow), and the windows in front-to-back
        // order (class, alpha, visible), for a test copy that has no key window.
        if let label = dict["front"] {
            let little = keyLittleWindow.flatMap { l in littleWindows.firstIndex { $0 === l } }.map { "little\($0)" } ?? "none"
            let order = NSApp.orderedWindows.prefix(6).map { w in
                let name = littleWindows.contains { $0.window === w } ? "Little" : mainWindows.contains { $0.window === w } ? "Main"
                    : String(describing: type(of: w))
                return "\(name)(a=\(w.alphaValue == 0 ? 0 : 1),v=\(w.isVisible ? 1 : 0))"
            }
            CraLog.note("front \(label): key=\(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none") little=\(little) order=\(order.joined(separator: ","))")
            return true
        }
        // devtoolsClick=1: a click in the middle of the current tab's docked DevTools (EmbeddedDevTools.debugClick).
        if dict["devtoolsClick"] != nil {
            if let holder = EmbeddedDevTools.holder(of: main.currentBrowser?.devToolsWindow), holder.superview != nil,
               let page = main.currentBrowser?.containerView {
                EmbeddedDevTools.debugClick(holder, page: page)
            }
            return true
        }
        // devToolsHandle=<label>: "devtools handle <label>: side=… size=… dot=… look=… gap=… moved=…", Arc's handle
        // between the current page and its docked DevTools (#1762). devToolsHandleDrag=<points>: drag it, towards DevTools
        // when positive.
        if let label = dict["devToolsHandle"] {
            let page = main.currentBrowser?.containerView
            CraLog.note("devtools handle \(label): \(page.map(EmbeddedDevTools.debugHandle(page:)) ?? "none")")
            return true
        }
        if let d = dict["devToolsHandleDrag"].flatMap(Double.init), let page = main.currentBrowser?.containerView {
            EmbeddedDevTools.debugDragHandle(page: page, by: CGFloat(d))
            return true
        }
        if let label = dict["devToolsShown"] {
            for (i, l) in littleWindows.enumerated() { CraLog.note("little devtools \(label): little\(i) \(l.debugDevTools)") }
            // drawn: the frontend draws in Cra's window, which then holds the layer its frames come in
            // (Chromium's CALayerHost, as under every page's view). Chrome drew it into its own (never
            // shown) DevTools window, and the card stayed white (#468).
            func drawn(_ layer: CALayer?) -> Int {
                guard let layer else { return 0 }
                let frames = layer.contents != nil || String(describing: type(of: layer)) == "CALayerHost"
                return (frames ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + drawn($1) }
            }
            // The engine's frontend docks in the card (EmbeddedDevTools): docked=1 when it is there, in the main
            // window itself (its own window out of sight), with the page's view over the room it left (smaller than
            // the frontend); side= where DevTools sit beside the page. undocked=1 when it is in a window of its own.
            // shellDock=1: the shell's own dock beside the page shows (white until a frontend covers it).
            let window = main.currentBrowser?.devToolsWindow
            let holder = EmbeddedDevTools.holder(of: window).flatMap { $0.superview != nil ? $0 : nil }
            let dev = holder ?? window?.contentView
            var docked = ""
            if let holder, let page = main.currentBrowser?.containerView, page.superview === holder.superview {
                let h = holder.frame, p = page.frame
                let split = p.width < h.width - 1 || p.height < h.height - 1
                let inside = h.contains(p.insetBy(dx: 0.5, dy: 0.5)) && window?.isVisible != true && holder.window === main.window
                let side = p.height < h.height - 1 ? (p.minY > h.minY + 0.5 ? "bottom" : "top")
                    : p.minX > h.minX + 0.5 ? "left" : "right"
                docked = " docked=\(split && inside ? 1 : 0)" + (split ? " side=\(side)" : "")
                    + (EmbeddedDevTools.debugHits(holder, page: page).map { " hits=\($0)" } ?? "")
                // focus=devtools: the frontend has the keys; key=main: Cra's window is the key one (none: a
                // background test copy has no key window), not Chrome's hidden DevTools window.
                let responder = main.window?.firstResponder as? NSView
                let key = NSApp.keyWindow
                let focus = responder.map { $0.isDescendant(of: holder) } == true ? "devtools"
                    : responder.map { $0.isDescendant(of: page) } == true ? "page" : "other"
                docked += " focus=\(focus) key=\(key == nil ? "none" : key === main.window ? "main" : "other")"
            } else if window != nil {
                docked = " docked=0 undocked=\(window?.isVisible == true && window?.styleMask.contains(.titled) == true ? 1 : 0)"
            }
            docked += " shellDock=\(main.shell.devToolsHost.isHidden ? 0 : 1)"
            // chromeKeyable=1: Chrome's own (hidden) DevTools window could take the keys from Cra's window.
            let hidden = NSApp.windows.filter { $0.title.hasPrefix("DevTools") && $0.alphaValue == 0 && $0 !== window }
            docked += " chromeKeyable=\(hidden.contains { $0.canBecomeKey } ? 1 : 0)"
            // chromeExposed=1: one of them is on screen as a window Mission Control and ⌘` would show (empty).
            docked += " chromeExposed=\(hidden.contains { $0.isVisible && !$0.collectionBehavior.contains(.transient) } ? 1 : 0)"
            // panel=: the panel the frontend last said it shows (DevToolsToggle.panel), - before it says one.
            docked += " panel=\(main.browsers.visibleRuntime?.devTools.panel ?? "-")"
            CraLog.note("tab devtools \(label): windows=\(littleWindows.count) open=\(main.currentBrowser?.hasDevTools == true ? 1 : 0)"
                + (dev.map { " drawn=\(drawn($0.layer) > 0 ? 1 : 0)" } ?? "") + docked)
            // What Chrome's hidden DevTools windows answer window managers as their AXSubrole: AXUnknown, which yabai
            // leaves alone. As AppKit's AXDialog yabai set their opacity and the empty window showed (#1008).
            let subroles = hidden.map { $0.accessibilitySubrole()?.rawValue ?? "none" }
            CraLog.note("tab devtools \(label) chrome subroles: \(subroles.isEmpty ? "-" : subroles.joined(separator: ","))")
            let hostWindows = NSApp.windows.filter { String(describing: type(of: $0)) == "CraDevToolsHostWindow" }.count
            CraLog.note("tab devtools \(label) host windows: \(hostWindows)")
            return true
        }
        // littleContainer=<label> (#1751): "little container <label>: <container or none> folder=<the Chromium folder its
        // page loads in>" for the newest Little Window, as rowContainer reads a tab's.
        if let label = dict["littleContainer"] {
            guard let w = littleWindows.last else { CraLog.note("little container \(label): no window"); return true }
            let folder = w.browser.map { $0.profilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default" } ?? "unloaded"
            let named = store.tabContainers.first { $0.directoryName == folder }.map { "container " + $0.name } ?? folder
            CraLog.note("little container \(label): \(store.container(w.state.containerID)?.name ?? "none") folder=\(named)")
            return true
        }
        // littlePlace=<label>: "little place <label>: dx=… dy=… size=…", how far the newest Little Window that isn't a Peek
        // sits from the middle of its screen's visible frame (x right, y down, #1871).
        if let label = dict["littlePlace"] {
            guard let w = littleWindows.last(where: { !$0.isPeek })?.window, let screen = w.screen ?? NSScreen.main else {
                CraLog.note("little place \(label): none"); return true
            }
            let f = w.frame, v = screen.visibleFrame
            CraLog.note(String(format: "little place %@: dx=%.0f dy=%.0f size=%.0fx%.0f", label, f.midX - v.midX, v.midY - f.midY,
                               f.width, f.height))
            return true
        }
        if let label = dict["littleShown"] {
            var space = "-", profile = "-", shown = ""
            if let w = littleWindows.last {
                w.refreshTarget()   // as when it takes focus
                let state: LittleWindowState = w.state
                space = store.space(state.targetSpaceID)?.title ?? "-"
                profile = store.profileName(state.profileID)
                shown = " \(w.debugCard) \(w.debugReadout)"
                // The window server's order, front to back.
                let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                let order = info.compactMap { $0[kCGWindowNumber as String] as? Int }
                if let mine = w.window.flatMap({ order.firstIndex(of: $0.windowNumber) }) {
                    let browsers = Set(mainWindows.compactMap { $0.window?.windowNumber })
                    shown += " behind=\(order[..<mine].filter { browsers.contains($0) }.count)"
                } else {
                    shown += " behind=-"
                }
                // over=<n>: other apps' windows still in front of the browser window and over it. A Little
                // Window opened from another app left the browser window where it was; it rose over them (#607).
                shown += " over=" + (main.window.map { String(LittleWindowRaise.othersOver($0.windowNumber, in: info)) } ?? "-")
                // under=<n>: other apps' windows in front of the Little Window and over it. It opens in front of the
                // app the link came from.
                shown += " under=" + (w.window.map { String(LittleWindowRaise.othersOver($0.windowNumber, in: info)) } ?? "-")
            }
            CraLog.note("little shown \(label): windows=\(littleWindows.count) space=\(space) profile=\(profile)\(shown)")
            return true
        }
        // windowState=<label>: each window's full screen, Space, traffic lights (#277), whether a
        // drag can move it (#308), where the page card sits in it (#315) and the loading bar over it (#548), whether
        // it floats (Stay On Top) and has a sheet open (#333), and which side its sidebar is on (#464). Lights are "hidden", or
        // their alpha; "-" when a window has none. Then a "window lights" line: with the sidebar out over the page, its own
        // buttons, in its row or taken by AppKit, and where the window's are from it (#1205).
        // titleRow=<label>: how far each shown sidebar glyph in the traffic lights' row sits above (+) or below (−) the
        // lights' centre, in points, left to right (#876; Arc's toggle, ← → ↻ share the lights' centre). Then a
        // "title row <label> boxes" line: the same for each button's box, which on Arc's stands 1 pt above (#1730).
        if let label = dict["titleRow"] {
            for (i, m) in mainWindows.enumerated() {
                guard let w = m.window, let close = w.standardWindowButton(.closeButton), let content = w.contentView else { continue }
                let lights = close.convert(close.bounds, to: nil).midY
                func buttons(_ v: NSView) -> [SidebarGlyphButton] {
                    ((v as? SidebarGlyphButton).flatMap { $0.isHiddenOrHasHiddenAncestor ? nil : [$0] } ?? []) + v.subviews.flatMap(buttons)
                }
                let row = buttons(content).filter { abs($0.convert($0.bounds, to: nil).midY - lights) < 12 }
                    .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
                let glyphs = row.map { String(format: "%+.1f", $0.convert($0.glyphFrame, to: nil).midY - lights) }
                let boxes = row.map { String(format: "%+.1f", $0.convert($0.bounds, to: nil).midY - lights) }
                CraLog.note("title row \(label): main\(i) glyphs=\(glyphs.joined(separator: ","))")
                CraLog.note("title row \(label) boxes: main\(i) boxes=\(boxes.joined(separator: ","))")
            }
        }
        // listHeight=<label>: the shown space's list in the main window, its document's height against the list's and
        // whether its scroller shows (#1319: a short list kept a taller sidebar's height and showed a legacy knob).
        if let label = dict["listHeight"] {
            CraLog.note("list height \(label): \(SpaceListView.heightReadout(in: main.window))")
            return true
        }
        // listLines=<label> (#2839): the lines at the shown space's list's edges: "list lines <label>: top=<0|1> bottom=<0|1>".
        if let label = dict["listLines"] { CraLog.note("list lines \(label): \(SpaceListView.linesReadout(ui: main.sidebarUI))"); return true }
        // listScroll=end|top: the shown space's list scrolled to its end or its top at once. listRow=<id>&label=<label>:
        // "list row <label>: top=<pt> moved=<pt> origin=<pt> end=yes|no held=<pt>", where that item's row shows from the
        // list's top edge and how far it moved since it was read last: a group that closes near the end leaves its header
        // and the rows above it in place, and only the rows below move up. listRow= also takes a part of a tab's address,
        // as selectTab= does, for a tab a ⌘-click made.
        if let to = dict["listScroll"] {
            if !SpaceListView.debugScroll(toEnd: to == "end", ui: main.sidebarUI) { CraLog.note("list scroll: no list") }
            return true
        }
        // listChase=<step>: the list resized and scrolled inside its own fit, as in a 1.0.1 crash report
        // (crash-sidebar-list-fit-recursion): "list chase: depth=<n> doc=<pt> fit=<pt>".
        if let step = dict["listChase"].flatMap(Double.init) {
            CraLog.note("list chase: \(SpaceListView.debugChase(step: CGFloat(step), ui: main.sidebarUI))")
            return true
        }
        if let r = dict["listRow"],
           let id = UUID(uuidString: r) ?? store.allTabs().first(where: { $0.tab?.url.contains(r) == true })?.id {
            CraLog.note("list row \(dict["label"] ?? r): \(SpaceListView.debugRowReadout(id, ui: main.sidebarUI))")
            return true
        }
        // windowButtons=<label>: the pitch AppKit gave each main window's traffic lights (close to minimize, before
        // Cra moves them) and whether that's this macOS's own look. A Cra that records an older SDK than it was
        // built with gets that macOS's buttons: 0.1.59 got macOS 14's on macOS 26 (#876). Then whether the buttons
        // draw in colour, as AppKit's glass buttons ask the window (#1107), and AppKit's own active look for the window,
        // which the sidebar's material follows (#156). Then the floating sidebar's buttons (#1321).
        if let label = dict["windowButtons"] {
            let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
            for (i, m) in mainWindows.enumerated() {
                guard let w = m.window, let close = w.standardWindowButton(.closeButton),
                      let mini = w.standardWindowButton(.miniaturizeButton) else { continue }
                let positions = [close, mini, w.standardWindowButton(.zoomButton)].compactMap { button -> String? in
                    guard let button else { return nil }
                    let rect = button.convert(button.bounds, to: nil)
                    return String(format: "%.0f,%.1f", rect.minX, w.frame.height - rect.midY)
                }
                CraLog.note("window buttons \(label): main\(i) left,centerY=\(positions.joined(separator: " "))")
                let pitch = Double(mini.frame.minX - close.frame.minX)
                let current = TrafficLightLayout.isCurrentLook(pitch: pitch, macOSMajor: major)
                CraLog.note("window buttons \(label): main\(i) pitch=\(String(format: "%.1f", pitch)) macOS=\(major) current=\(current ? "yes" : "no")")
                CraLog.note("window buttons \(label): main\(i) colour=\(WindowLights.drawActive(w) ? "yes" : "no") "
                    + "material=\(m.shell.activeAppearance.isActive.map { $0 ? "active" : "inactive" } ?? "-")")
                // The floating sidebar's buttons, which follow the browser window's (#1321); `-` while it isn't out.
                CraLog.note("window buttons \(label): main\(i) floating colour=\(m.floatingSidebar?.lightsColourReadout ?? "-")")
                // Close, minimize and zoom as three equal discs, the window's and the floating sidebar's (#1548).
                // With the sidebar drawn in the window the window's own buttons are the sidebar's while it is out
                // (windowLightsStandIn): none at the window's corner, and the sidebar's are those.
                let standIn = m.floatingSidebar?.windowLightsStandIn == true
                let floating: NSWindow? = m.floatingSidebar?.isShown == true ? (standIn ? w : m.floatingSidebar?.panelWindow) : nil
                CraLog.note("window buttons \(label): main\(i) discs \(standIn ? "hidden" : Self.discsReadout(w))"
                    + " floating=\(floating.map(Self.discsReadout) ?? "-")")
            }
        }
        // fullScreenSpaces=<label>: the full-screen Spaces the displays have beyond those at `&baseline=1` (other apps'
        // count too, so a scenario takes the baseline first), Cra's windows in full screen and its browser windows open
        // (`full screen spaces <label>: extra=<n> windows=<k> browser=<b>`). A window closed in full screen left its Space behind,
        // black and empty in Mission Control (#1238).
        if let label = dict["fullScreenSpaces"] {
            let spaces = WindowSpaces.fullScreenSpaceCount()
            if dict["baseline"] == "1" { fullScreenSpacesBaseline = spaces ?? 0 }
            let windows = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.fullScreen) }.count
            CraLog.note("full screen spaces \(label): extra=\(spaces.map { String($0 - fullScreenSpacesBaseline) } ?? "-") windows=\(windows) "
                + "browser=\(mainWindows.filter { $0.window?.isVisible == true }.count)")
            return true
        }
        if let label = dict["windowState"] {
            // The window's lights at its corner. With the sidebar drawn in the window they can be out in the sidebar's top
            // row instead, as its lights (FloatingSidebarController.windowLightsStandIn): floatLights reads them then.
            func lights(_ w: NSWindow, standIn: Bool = false) -> String {
                [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { type in
                    guard let b = w.standardWindowButton(type) else { return "-" }
                    return b.isHidden || standIn ? "hidden" : String(format: "%.1f", b.alphaValue)
                }.joined(separator: ",")
            }
            func flag(_ b: Bool) -> Int { b ? 1 : 0 }
            // Where the close button sits in the bar that holds it: its frame and the bar's bounds.
            func lightsPlace(_ w: NSWindow) -> String {
                guard let b = w.standardWindowButton(.closeButton), let bar = b.superview else { return "-" }
                let f = b.frame
                return String(format: "%.0f,%.0f,%.0fx%.0f/%.0fx%.0f/%@", f.minX, f.minY, f.width, f.height,
                              bar.bounds.width, bar.bounds.height, b.window.map { String(describing: type(of: $0)) } ?? "-")
            }
            for (i, m) in mainWindows.enumerated() {
                guard let w = m.window else { continue }
                CraLog.note("window state \(label): main\(i) fullscreen=\(flag(w.styleMask.contains(.fullScreen))) "
                    + "visible=\(flag(w.isVisible)) onSpace=\(flag(w.isOnActiveSpace)) "
                    + "layout=\(flag(m.shell.windowFullscreen)) sidebarUI=\(flag(m.sidebarUI.windowFullscreen)) "
                    + "lightsHidden=\(flag((w as? CraWindow)?.trafficLightsHidden ?? false)) lights=\(lights(w, standIn: m.floatingSidebar?.windowLightsStandIn == true)) "
                    + "movable=\(flag(w.isMovable)) backgroundMovable=\(flag(w.isMovableByWindowBackground)) "
                    + "lightsIn=\(lightsPlace(w)) bar=\(w.styleMask.contains(.fullScreen) ? MainWindowController.fullScreenTitleBarReadout(w).replacingOccurrences(of: " ", with: "_") : "-") barFill=\(MainWindowController.fullScreenTitleBarFill(w).replacingOccurrences(of: " ", with: "_")) card=\(m.shell.cardReadout) sidebar=\(m.shell.sidebarReadout) "
                    + "floating=\(m.floatingSidebar?.edgeReadout ?? "-") shadow=\(m.floatingSidebar?.shadowReadout ?? "-") "
                    + "onTop=\(flag(m.staysOnTop)) sheet=\(flag(w.attachedSheet != nil)) \(m.shell.loadingReadout) \(m.pageCornerReadout) "
                    + "frameAdjust=\(CraWindow.frameAdjustment)")
                CraLog.note("window lights \(label): main\(i) floatLights=\(m.floatingSidebar?.lightsReadout ?? "-") "
                    + "windowLightsFromSidebar=\(m.floatingSidebar?.windowLightsReadout ?? "-") "
                    + "libraryToggle=\((m.shell.sidebarHost as? SidebarView)?.debugLibraryToggle ?? "-")"
                    + " titlePreview=\((m.shell.sidebarHost as? SidebarView)?.debugSpaceTitlePreview ?? "-")"
                    + " lightsHover=\((w as? CraWindow)?.lightsHoverReadout ?? "-")")
            }
            // overMain: in front of every browser window on this Space, 0 when it or they are elsewhere (window server
            // order, panels included); shown: Little Windows and Peeks on screen, counted from NSApp.windows, so one
            // already dropped from `littleWindows` (`little<i>`) still counts (#277).
            let order = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
            let frontMain = mainWindows.compactMap { $0.window.flatMap { order.firstIndex(of: $0.windowNumber) } }.min()
            for (i, l) in littleWindows.enumerated() where !l.isPeek {
                guard let w = l.window else { continue }
                let overMain = order.firstIndex(of: w.windowNumber).flatMap { index in frontMain.map { index < $0 } } ?? false
                CraLog.note("window state \(label): little\(i) fullscreen=\(flag(w.styleMask.contains(.fullScreen))) "
                    + "primary=\(flag(w.collectionBehavior.contains(.fullScreenPrimary))) "
                    + "visible=\(flag(w.isVisible)) onSpace=\(flag(w.isOnActiveSpace)) lights=\(lights(w)) "
                    + "onTop=\(flag(w.level == .floating)) sheet=\(flag(w.attachedSheet != nil)) parent=\(flag(w.parent != nil)) "
                    + "overMain=\(flag(overMain))")
            }
            CraLog.note("window state \(label): little shown=\(NSApp.windows.filter { $0 is LittleWindow && $0.isVisible }.count)")
            if let w = settingsWindow {
                CraLog.note("window state \(label): settings visible=\(flag(w.isVisible)) front=\(flag(settingsInFront)) "
                    + "tab=\(settingsController?.debugPane ?? "-") size=\(Int(w.frame.width))x\(Int(w.frame.height)) "
                    + "resizable=\(flag(w.styleMask.contains(.resizable))) "
                    + "zoom=\(flag(w.standardWindowButton(.zoomButton)?.isEnabled == true)) onSpace=\(flag(w.isOnActiveSpace)) "
                    + "auxiliary=\(flag(w.collectionBehavior.contains(.fullScreenAuxiliary))) "
                    + "movesToActiveSpace=\(flag(w.collectionBehavior.contains(.moveToActiveSpace)))")
                // Other apps' windows over Settings and the browser window, and whether Settings is over it (#1411).
                let stack = StackedWindow.onScreen()
                func place(_ w: NSWindow?) -> Int? { stack.firstIndex { $0.number == w?.windowNumber } }
                func over(_ w: NSWindow?) -> String {
                    w.map { String(LittleWindowRaise.othersOver($0.windowNumber, in: stack, pid: getpid())) } ?? "-"
                }
                let above = place(w).flatMap { s in place(main?.window).map { s < $0 } } ?? false
                CraLog.note("window order \(label): settingsOver=\(over(w)) mainOver=\(over(main?.window)) settingsAboveMain=\(flag(above))")
            }
            for (i, w) in NSApp.windows.filter({ CraEngineRuntime.isExtensionWindow($0) }).enumerated() {
                CraLog.note("window state \(label): extension\(i) visible=\(flag(w.isVisible)) onSpace=\(flag(w.isOnActiveSpace)) "
                    + "auxiliary=\(flag(w.collectionBehavior.contains(.fullScreenAuxiliary))) "
                    + "movesToActiveSpace=\(flag(w.collectionBehavior.contains(.moveToActiveSpace))) "
                    + "primary=\(flag(w.collectionBehavior.contains(.fullScreenPrimary))) "
                    + "fullscreen=\(flag(w.styleMask.contains(.fullScreen))) title=\(w.title)")
            }
            return true
        }
        // videoSpace=<label>: each browser window's video Spaces (Settings ▸ Advanced ▸ "Full-screen videos in their own
        // Space"): `video space <label>: main<i> spaces=<n> standIns=<cards> window fullscreen=<0|1> <tab> fullscreen=<0|1>
        // key=<0|1> page=<0|1>`, then the window that is key and how many video Spaces' windows are on screen in all, those
        // on their way out included (`videoWindows=<n>`; one left behind stayed black and empty, #1538). `&go=1` presses the stand-in's Go to Video for the shown tab,
        // `&exit=1` its Exit Full Screen, `&leave=1` takes the first Space's window out of full screen as its green button does.
        if let label = dict["videoSpace"] {
            guard let m = main else { return true }
            let shown = m.browsers.visibleTabID
            if dict["go"] == "1", let id = shown { m.showVideoSpace(id) }
            if dict["exit"] == "1", let id = shown { m.browsers.runtime(for: id)?.browser.exitFullscreen() }
            if dict["leave"] == "1", let space = m.videoSpaceWindows.values.first { space.window.toggleFullScreen(nil) }
            for (i, w) in mainWindows.enumerated() {
                CraLog.note("video space \(label): main\(i) \(w.videoSpaceReadout())")
            }
            let key = NSApp.keyWindow
            let keyName = key.map { k in m.videoSpaceTab(of: k) != nil ? "video" : mainWindows.contains { $0.window === k } ? "main" : String(describing: type(of: k)) } ?? "none"
            let videoWindows = NSApp.windows.filter { $0.identifier == VideoSpaceWindow.identifier && $0.isVisible }.count
            CraLog.note("video space \(label): key=\(keyName) shownTab=\(shown.map { String($0.uuidString.prefix(8)) } ?? "-") videoWindows=\(videoWindows)")
            return true
        }
        // sidebarColour=<label>: what the window server shows at the middle of the docked sidebar, "RRGGBB", the colour a
        // person sees there with the material, the blur and the theme's fill composited (#1144).
        if let label = dict["sidebarColour"] {
            func sidebar(in v: NSView) -> SidebarView? {
                v as? SidebarView ?? v.subviews.lazy.compactMap { sidebar(in: $0) }.first
            }
            let view = main.window?.contentView.flatMap(sidebar(in:))
            CraLog.note("sidebar colour \(label): \(view.flatMap { WindowColourProbe.colour(at: $0) } ?? "none")")
            return true
        }
        // mcpScreenshot=<label>[&fullPage=1][&thumbnails=1][&selector=<css>][&native=1][&probe=<hex>][&repeat=<n>&intervalMs=<ms>]:
        // MCP's page_screenshot on the shown tab, the page's view (RenderWidgetHostViewCocoa) measured while it runs:
        // "view WxH, smallest WxH, now WxH", plus optional multi-point WindowColourProbe verification during shrinkage (#1834).
        if let label = dict["mcpScreenshot"] {
            runMCPScreenshotDebug(label: label, dict: dict)
            return true
        }
        // mcpStroke=<label>: MCP's page_drag with a path (a stroke from 100,100 to 300,100 in five points) on the shown
        // tab: "<status>; <event>=<count> …", the trusted events it counted, sorted. pointerdown went uncounted (#1251).
        if let label = dict["mcpStroke"] {
            guard let rt = main.browsers.visibleRuntime else { CraLog.note("mcp stroke \(label): no page"); return true }
            let browser = rt.browser, page = MCPPage(browser), cdp = MCPCDP(browser) { true }
            Task { @MainActor in
                await page.attach(cdp)
                let input = MCPInput(browser: browser, position: CGPoint(x: 8, y: 8), canContinue: { true })
                let path = (0..<5).map { ["x": 100 + 50 * $0, "y": 100] }
                let reply = await input.run(name: "page_drag", arguments: ["path": path])
                let text = (reply["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
                let info = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
                let counts = (info["trustedEvents"] as? [String: Int] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                page.detach()
                CraLog.note("mcp stroke \(label): \(info["status"] as? String ?? "failed: " + text); \(counts.joined(separator: " "))")
            }
            return true
        }
        // themeTexture=<label>: "Cra theme texture <label>: space=… saved=<the theme's texture> drawn=<what the window's
        // backdrop draws>", for each browser window (#1293).
        if let label = dict["themeTexture"] {
            func noise(in v: NSView) -> [ThemeNoiseView] { (v as? ThemeNoiseView).map { [$0] } ?? v.subviews.flatMap(noise(in:)) }
            for m in mainWindows {
                let space = m.focusedSpace
                let drawn = m.window?.contentView.map { Set(noise(in: $0).filter { $0.alphaValue > 0 }.map(\.debugTexture.rawValue)).sorted() } ?? []
                CraLog.note("Cra theme texture \(label): space=\(space.title) saved=\(space.theme.texture.rawValue) drawn=\(drawn.joined(separator: ","))")
            }
            return true
        }
        // themeShown=<label>: which half each window draws now (the space's theme, the window content
        // and the sidebar), without redrawing first, so a missed macOS switch shows (#155).
        if let label = dict["themeShown"] {
            func sidebar(in v: NSView) -> SidebarView? {
                v as? SidebarView ?? v.subviews.lazy.compactMap { sidebar(in: $0) }.first
            }
            func side(_ dark: Bool) -> String { dark ? "dark" : "light" }
            for m in mainWindows {
                let space = m.focusedSpace
                let drawn = m.window?.contentView.flatMap(sidebar(in:)).map { side($0.palette.isDark) } ?? "-"
                // material: the one-colour sidebar's material, Arc's light or dark one (#455); "-" for other themes;
                // glass-dark or glass-light with Settings ▸ Tabs ▸ Translucent sidebar (#366), for every theme.
                let material = m.shell.glass ? "glass-" + side(!m.shell.solidLightMaterial)
                    : m.shell.solidBackdrop ? (m.shell.solidDarkGradient && !m.shell.solidLightMaterial ? "dark-gradient" : side(!m.shell.solidLightMaterial)) : "-"
                // seeThrough: the window shows the blurred desktop under the sidebar, through the material
                // (dark vibrant) or the backdrop layer (light vibrant, one colour), not an opaque fill (#643).
                // ground: the backdrop layer's flat grey (0–255) while it draws no capture, an inactive window's (#876);
                // "blur:<b>/<w>" while it blurs, the material over a black and a white backdrop (#876); "tint" in
                // full screen, "-" off the layer path.
                let ground = m.shell.drawnBackdrop.map { b -> String in
                    switch b.source {
                    case .none: return String(format: "%.0f", 255 * b.liftTop)
                    case .blur: return String(format: "blur:%.0f/%.0f", 255 * b.liftTop, 255 * ((1 - b.dim) * (1 - b.liftTop) + b.liftTop))
                    case .desktopTint: return "tint"
                    }
                } ?? "-"
                NSLog("Cra theme shown %@: space=%@ follows=%d theme=%@ shell=%@ sidebar=%@ library=%@ material=%@ seeThrough=%d vibrant=%d intensity=%.2f active=%d ground=%@",
                      label, space.title, space.theme.followsSystem ? 1 : 0,
                      side(space.theme.shown.isDark), side(m.shell.isDarkTheme), drawn, m.sidebarUI.libraryPage.map { "\($0)" } ?? "-", material,
                      m.window?.isOpaque == false && !(m.shell.vibrancy.isHidden && m.shell.backdropHost.isHidden) ? 1 : 0,
                      space.theme.shown.vibrant ? 1 : 0, space.theme.shown.intensity, m.shell.windowActive ? 1 : 0, ground)
                // The gradient's first colour on screen, after an inactive window's shift (#1401).
                // fade: Sidebar follows the page under the glass, the opacity its ground fades to (PageTint.glassFade).
                let background = m.shell.backgroundHost as? SpaceBackgroundView
                NSLog("Cra theme colour %@: space=%@ active=%d top=%@", label, space.title, m.shell.windowActive ? 1 : 0,
                      background?.topColour ?? "-")
                NSLog("Cra theme fade %@: %@", label, background?.fadeReadout ?? "-")
            }
            return true
        }
        // commandBarPick=<text>: the browser window's open bar commits its first row whose address (or, for a row with
        // none, title: a folder's "Pin to …", #1040) holds <text>, as ↩ on that row does (#645); logs the row's kind.
        // paneFocus=<text>: the shown pane whose address holds <text> tells Cra its page took the keyboard focus,
        // as Chromium does for a page focused in a window in front (#923); logs "page focus …".
        if let text = dict["paneFocus"] {
            guard let id = main.browsers.visibleTabIDs.first(where: { store.item($0)?.tab?.url.contains(text) == true }) else {
                CraLog.note("page focus \(text): no such pane"); return true
            }
            main.browserManagerFocusedBrowser(id)
            return true
        }
        return false
    }
}

extension AppDelegate {
    /// The window's three traffic lights (#1548): `equal` or `unequal`, then each one's size and alpha; `hidden` without any.
    static func discsReadout(_ w: NSWindow) -> String {
        let lights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { type -> TrafficLightLayout.Light? in
            guard let b = w.standardWindowButton(type), !b.isHidden else { return nil }
            let f = b.convert(b.bounds, to: nil)
            return TrafficLightLayout.Light(x: f.minX, y: f.minY, width: f.width, height: f.height, alpha: b.alphaValue)
        }
        if lights.isEmpty { return "hidden" }
        let each = lights.map { String(format: "%.0fx%.0f@%.1f", $0.width, $0.height, $0.alpha) }.joined(separator: ",")
        return (TrafficLightLayout.equalDiscs(lights) ? "equal " : "unequal ") + each
    }

    private func runMCPScreenshotDebug(label: String, dict: [String: String]) {
        guard let rt = main.browsers.visibleRuntime, let view = rt.pageViews.last.flatMap(EmbeddedPages.renderView(in:)) else {
            CraLog.note("mcp screenshot \(label): no page view"); return
        }
        let container = rt.browser.containerView
        let full = view.frame.size
        let thumbnailsDuring = dict["thumbnails"] == "1"
        let expectedHex = dict["probe"]
        let repeatCount = max(1, dict["repeat"].flatMap(Int.init) ?? 1)
        let intervalMs = max(0, dict["intervalMs"].flatMap(Int.init) ?? 0)
        var arguments: [String: Any] = [:]
        if dict["fullPage"] == "1" { arguments["fullPage"] = true }
        if let selector = dict["selector"], !selector.isEmpty { arguments["selector"] = selector }
        if dict["native"] == "1" { arguments["nativeResolution"] = true }

        var smallest = full
        var thumbnails = 0
        var shrunkProbes = 0
        var mismatches = 0
        var worstHex = "-"
        var worstDistance = -1
        let sampler = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let s = view.frame.size
                if s.width * s.height < smallest.width * smallest.height { smallest = s }
                if thumbnailsDuring, s != full, thumbnails < 5 {
                    thumbnails += 1
                    self?.main.browsers.captureSnapshot(rt.tabID)
                }
                let probeView = (!rt.browser.isCaptureFrozen && view.window != nil && view.window !== container.window) ? view : container
                if let expectedHex, s != full, let colours = WindowColourProbe.colours(in: probeView, at: WindowColourProbe.fivePoints(in: probeView)) {
                    shrunkProbes += 1
                    for colour in colours {
                        let d = WindowColourProbe.channelDistance(colour, expectedHex)
                        if d > worstDistance { worstDistance = d; worstHex = colour }
                        if d > 40 { mismatches += 1 }
                    }
                }
                try? await Task.sleep(for: .milliseconds(expectedHex == nil ? 4 : 2))
            }
        }
        let browser = rt.browser, page = MCPPage(browser), cdp = MCPCDP(browser) { true }
        Task { @MainActor in
            await page.attach(cdp)
            var outcome = "none"
            for i in 0..<repeatCount {
                if i > 0, intervalMs > 0 { try? await Task.sleep(for: .milliseconds(intervalMs)) }
                do {
                    let reply = try await page.run("page_screenshot", arguments: arguments, cdp: cdp)
                    let parts = reply["content"] as? [[String: Any]] ?? []
                    let info = (parts.last?["text"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
                    let data = (parts.first?["data"] as? String).flatMap { Data(base64Encoded: $0) }
                    let image = data.flatMap { NSBitmapImageRep(data: $0) }
                    outcome = "image \(image?.pixelsWide ?? 0)x\(image?.pixelsHigh ?? 0) says \(info?["width"] ?? 0)x\(info?["height"] ?? 0)"
                } catch {
                    outcome = "failed: \(error.localizedDescription)"
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(thumbnailsDuring ? 1500 : 300))
            sampler.cancel()
            page.detach()
            let frozenAfter = browser.isCaptureFrozen ? 1 : 0
            let suffix = expectedHex == nil ? "" : "; probes=\(shrunkProbes) mismatch=\(mismatches) worst=\(worstHex) frozenAfter=\(frozenAfter)"
            CraLog.note("mcp screenshot \(label): \(outcome); view \(Int(full.width))x\(Int(full.height)), smallest \(Int(smallest.width))x\(Int(smallest.height)), now \(Int(view.frame.width))x\(Int(view.frame.height))\(suffix)")
        }
    }
}

extension AppDelegate {
    /// The nth Little Window that isn't a peek, oldest first, or the newest when `n` is nil (#1698).
    func debugLittle(_ n: String?) -> LittleWindowController? {
        let all = littleWindows.filter { !$0.isPeek }
        guard let n else { return all.last }
        return Int(n).flatMap { all.indices.contains($0) ? all[$0] : nil }
    }
}
