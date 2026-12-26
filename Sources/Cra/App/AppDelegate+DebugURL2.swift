import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

/// cra://debug, part 2 of 6 (AppDelegate.handleInternalURL runs them in order). One long case,
/// split so that an edit compiles one part, not all of AppDelegate (docs/development.md).
extension AppDelegate {
    /// True when one of its commands took the URL, false to go on to the next part.
    func debugURL2(_ u: URL, _ dict: [String: String]) -> Bool {
        // boostPick=1|0|copyThis|copyRelated|zapRelated: the code panel's eyedropper on (the
        // menu answered with that action) or off.
        if let p = dict["boostPick"] { (BoostEditorController.shared.tools ?? main.boostTools).debugPick(p); return true }
        // boostType=<text>: the Code panel's editor clicked and typed into (#478).
        if let t = dict["boostType"] { BoostEditorController.shared.debugType(t); return true }
        // boostAdvanced=1|0 (dark=1: in Dark Mode; lift=<pt>: the editor moved up first): the editor's Advanced color
        // controls popover (#478).
        if let a = dict["boostAdvanced"] {
            BoostEditorController.shared.debugAdvanced(a == "1", dark: dict["dark"] == "1", lift: CGFloat(Double(dict["lift"] ?? "") ?? 0))
            return true
        }
        // boostDrag=x,y: the editor dragged from x,y in it, then closed and opened again (#1045).
        if let g = dict["boostDrag"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2 {
            BoostEditorController.shared.debugDrag(x: g[0], y: g[1]); return true
        }
        // boostHeader=<name>: the boost renamed, then where the header's Done and Undo sit in the panel.
        if let n = dict["boostHeader"] { BoostEditorController.shared.debugHeader(name: n); return true }
        // boostMenu=<label>[&edit=shuffle|reset]: which of the title menu's actions are on, after that edit (#2320).
        if let l = dict["boostMenu"] { BoostEditorController.shared.debugMenu(l, edit: dict["edit"]); return true }
        // boostOpen=<name>: the user's Boost of that name opened in the editor, as a Site Control Center row's chevron does.
        if let n = dict["boostOpen"] {
            guard let b = BoostStore.shared.boosts.first(where: { $0.name == n && !BuiltInBoosts.isBuiltIn($0.id) }) else {
                CraLog.note("boost open \(n): none"); return true
            }
            main.openBoostEditor(b.id)
            CraLog.note("boost open \(n): opened"); return true
        }
        // boostsOn=1|0: every boost of the user's switched on or off, as Library ▸ Boosts' switch does.
        if let on = dict["boostsOn"] {
            for var b in BoostStore.shared.boosts where !BuiltInBoosts.isBuiltIn(b.id) { b.enabled = on == "1"; BoostStore.shared.update(b) }
            CraLog.note("boosts on: \(on)"); return true
        }
        // boostsRead=1: the user's Boosts and their switches, "boosts: My Boost@example.com=on|…" (#1857).
        if dict["boostsRead"] != nil {
            let rows = BoostStore.shared.boosts.filter { !BuiltInBoosts.isBuiltIn($0.id) }.map { "\($0.name)@\($0.host)=\($0.enabled ? "on" : "off")" }
            CraLog.note("boosts: \(rows.joined(separator: "|"))"); return true
        }
        // boostClose=1: the editor closed, as its close button does (#1857).
        if dict["boostClose"] != nil { BoostEditorController.shared.close(); CraLog.note("boost editor closed"); return true }
        // boostSizeClick=<label>[&shuffle=1]: a click on the editor's Size, or its menu's Shuffle (#2320).
        if let label = dict["boostSizeClick"] { BoostEditorController.shared.debugSizeClick(label, shuffle: dict["shuffle"] == "1"); return true }
        // boostFonts=1: how far each font cell's "Aa" sits from the cell's middle (#478).
        if dict["boostFonts"] != nil { BoostFontCell.debugMeasure(); return true }
        // portraitCapture=<label>: "portrait capture <label>: shown=… background=… watermark=… image=WxH", Capture in
        // Portrait Mode's popover and the image its button would copy (#1295).
        if let label = dict["portraitCapture"] { CraLog.note(PortraitCapturePopover.shared.debugState(label)); return true }
        // portraitCapturePick=website|wallpaper|watermark|color:<0…1>|capture: a click on that control of the popover.
        if let what = dict["portraitCapturePick"] {
            if !PortraitCapturePopover.shared.debugPick(what) { CraLog.note("portrait capture pick \(what): not done") }
            return true
        }
        // capturePick=x,y (deeper=1: ⌥ held): what Capture's click would take there (#451).
        if let g = dict["capturePick"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2 {
            main.debugCapturePick(at: NSPoint(x: g[0], y: g[1]), deeper: dict["deeper"] == "1"); return true
        }
        // captureMenu=<typed>&run=<row>: the capture menu beside a capture of the page, <typed> in its
        // field; cra.log lists its rows, then the row titled <row> is chosen.
        if let typed = dict["captureMenu"] { main.debugCaptureMenu(typed: typed == "-" ? "" : typed, run: dict["run"]); return true }
        // captureState=<label> (#2154): "capture state <label>: open=<0|1> away=<0|1>", whether the capture is still up after a
        // menu row, and whether a row's sheet or window holds its keys.
        if let label = dict["captureState"] { CraLog.note("capture state \(label): \(main.debugCaptureState)"); return true }
        // captureEditor=<label>|type:<text>|done (#2154): the capture's editor (CaptureEditorView.debug), "capture editor <label>: closed"
        // when it isn't open.
        if let what = dict["captureEditor"] { CraLog.note("capture editor \(what): \(main.debugCaptureEditor(what))"); return true }
        // captureOverlays=<label>: "capture overlays <label>: shown=<n> slowest=<ms> ms", the capture overlays built so far and
        // the longest one took on the main thread (its page's pixels and grey copy are made off it, CapturePixels).
        if let label = dict["captureOverlays"] {
            let built = CaptureOverlay.built
            CraLog.note("capture overlays \(label): shown=\(built.count) slowest=\(Int((built.slowest * 1000).rounded())) ms")
            return true
        }
        // easelLook=<label>: "easel look <label>: canvas=… title=… tools=… dark=…", the front easel's colours (#1042).
        if let label = dict["easelLook"] {
            func canvas(in v: NSView) -> EaselCanvasView? { (v as? EaselCanvasView) ?? v.subviews.lazy.compactMap { canvas(in: $0) }.first }
            CraLog.note("easel look \(label): \(main.window?.contentView.flatMap(canvas(in:))?.debugLook ?? "no easel")")
            return true
        }
        // easelThumbnails=<label>: "easel thumbnails <label>: drawn=<n> onMain=<n>", Library ▸ Easels' thumbnails drawn
        // so far and how many of them on the main thread (none: EaselThumbnail draws on a queue of its own).
        if let label = dict["easelThumbnails"] {
            let c = EaselThumbnail.counts.withLock { $0 }
            CraLog.note("easel thumbnails \(label): drawn=\(c.drawn) onMain=\(c.onMain)")
            return true
        }
        // easelLives=<label>: "easel lives <label>: running=<n> made=<n>", the live pages running on every open easel
        // and how many were made this session (a page runs only while its easel is on screen).
        if let label = dict["easelLives"] {
            let running = EaselFiles.allCanvases.map(\.sheetView.liveCount).reduce(0, +)
            CraLog.note("easel lives \(label): running=\(running) made=\(EaselLivePage.made)")
            return true
        }
        // easels=list: the easels Library ▸ Easels and the capture menu list, the latest edited first;
        // easels=open (as=<label>): what the open easel shows and what its file holds; easels=tiles: how many
        // tiles Library ▸ Easels shows; easels=titles (as=<label>): the names on them.
        if let what = dict["easels"] {
            if what == "tiles" {
                // The tiles Library ▸ Easels shows now.
                func count(in view: NSView) -> Int {
                    (view is EaselTile && !view.isHiddenOrHasHiddenAncestor ? 1 : 0) + view.subviews.reduce(0) { $0 + count(in: $1) }
                }
                CraLog.note("easel tiles: \(main.window?.contentView.map(count(in:)) ?? 0)")
            } else if what == "titles" {
                // The names on those tiles, in order.
                func titles(in view: NSView) -> [String] {
                    if let tile = view as? EaselTile { return tile.isHiddenOrHasHiddenAncestor ? [] : [tile.accessibilityLabel() ?? ""] }
                    return view.subviews.flatMap(titles(in:))
                }
                CraLog.note("easel tile titles\(dict["as"].map { " " + $0 } ?? ""): \(main.window?.contentView.map(titles(in:))?.joined(separator: "|") ?? "")")
            } else if what == "open", let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
                let id = canvas.document.id
                // as=<label> names the line, for a scenario that reads the easel more than once (#680).
                CraLog.note("easel open\(dict["as"].map { " " + $0 } ?? ""): shown=\(canvas.document.items.count) saved=\(EaselFiles.load(id).items.count) title=\(canvas.document.title)")
            } else {
                let all = EaselFiles.all()
                CraLog.note("easels listed: \(all.count) titles=\(all.map(\.title).joined(separator: "|"))")
            }
            return true
        }
        // captureToEasel=1: the page's screenshot, then the capture menu's New Easel.
        if let how = dict["captureToEasel"] { main.debugCaptureToEasel(send: how == "send"); return true }
        // easelLive=<s>: the open easel's first capture shows the live website; <s> seconds later
        // cra.log says what it holds and how many pictures of the page reached the card.
        if let wait = dict["easelLive"].flatMap(Double.init), let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugLive(after: wait); return true
        }
        // easelLiveEval=<label>&js=<expression>: the expression's value in an open easel's live page, run as from a click on
        // its card (the user's own click reaches that page): "easel live eval <label>: <value>" (#1659).
        if let label = dict["easelLiveEval"], let js = dict["js"] {
            guard let page = EaselLivePage.anyLive else { CraLog.note("easel live eval \(label): no page"); return true }
            let params = (try? JSONSerialization.data(withJSONObject: ["expression": js, "returnByValue": true, "userGesture": true]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            page.sendDevToolsMethod("Runtime.evaluate", params: params) { result, error in
                let value = result.flatMap { $0.data(using: .utf8) }
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                    .flatMap { ($0["result"] as? [String: Any])?["value"] }
                CraLog.note("easel live eval \(label): \(value.map { "\($0)" } ?? error ?? "none")")
            }
            return true
        }
        // easelCaptureButton=<showLive|showScreenshot|->: a click on that button of the open easel's first capture's hover
        // bar, through the canvas's mouse handling; cra.log says the bar's buttons and whether the card is live (#1168).
        if let name = dict["easelCaptureButton"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugCaptureButton(name); return true
        }
        // easelDraw=1: one of each shape on the open easel, as its tools draw them (clips, snapshots).
        if dict["easelDraw"] != nil, let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.sheetView.debugDraw(); return true
        }
        // easelCanvas=<x>,<y>|-: the open easel scrolled to a canvas point; cra.log says its zoom, view and extent (#580).
        if let target = dict["easelCanvas"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugCanvas(target); return true
        }
        // easelPinch=<step>,<step>…: a trackpad pinch on the open easel; cra.log says the zoom and how far off centre the page is (#2307).
        if let steps = dict["easelPinch"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugPinch(steps); return true
        }
        // easelTextColor=<shade>: the open easel's first text (one is added if there is none) picked and given
        // that colour from the picker; cra.log says whether the picker showed over it and the text's ink (#658).
        if let name = dict["easelTextColor"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            CraLog.note("easel text color \(name): " + canvas.sheetView.debugTextColor(name)); return true
        }
        // easelTitle=<text>|-: the open easel's title typed over (- clears it); cra.log says "easel title <text>: typed=… words=…
        // caret=… centred=… dark=…", the ink of what it shows and how far from its first letter the caret is.
        if let text = dict["easelTitle"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            CraLog.note("easel title \(text): " + canvas.sheetView.debugTitle(text)); return true
        }
        // easelPick=<n>: the open easel's n-th item (from 0) picked; cra.log says what shows over it and its menu.
        if let n = dict["easelPick"].flatMap(Int.init), let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugPick(n); return true
        }
        // easelTool=<key>&hover=<tool>: a tool's key pressed on the open easel and the pointer over a
        // toolbar button; cra.log says which tool is picked and which letters show.
        if let key = dict["easelTool"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugTool(key: key, hover: dict["hover"]); return true
        }
        // libraryButtonClick=bin|glyph (#1172): a click on the Library button's download bin or its glyph, through
        // the button's mouseUp; libraryShown then says which page opened.
        if let at = dict["libraryButtonClick"] {
            let done = (main.sidebarUI.libraryAnchor as? LibraryButtonView)?.debugClick(onBin: at == "bin") ?? false
            CraLog.note("library button click \(at): \(done ? "clicked" : "nothing there")")
            return true
        }
        // libraryBinHover=<label> (#1718): the hover checks see the pointer on the download bin's top right, outside the
        // Library button (as hoverPointer), and half a second later "library bin hover <label>: hovered=<0|1> list=<open|closed>"
        // says whether the button took it and the downloads list opened. The real pointer comes back after.
        if let label = dict["libraryBinHover"] {
            guard let library = main.sidebarUI.libraryAnchor as? LibraryButtonView, let w = library.window,
                  let p = library.debugBinCornerInWindow() else { CraLog.note("library bin hover \(label): no bin"); return true }
            PointerHover.pointer = { win in win === w ? p : win.convertPoint(fromScreen: w.convertPoint(toScreen: p)) }
            PointerHover.sweep(window: w)
            let ui = main.sidebarUI
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated {
                    CraLog.note("library bin hover \(label): hovered=\(ui.libraryHovered ? 1 : 0) list=\(ui.downloadsListOpen ? "open" : "closed")")
                    PointerHover.useRealPointer()
                    PointerHover.sweep(window: w)
                }
            }
            return true
        }
        // libraryHover=1|0: the pointer on the sidebar's Library button, or gone; cra.log says where its
        // glyph was drawn once at rest and in how many frames it got there (#608).
        if let on = dict["libraryHover"] {
            guard let library = main.sidebarUI.libraryAnchor as? LibraryButtonView else { CraLog.note("library glyph: none"); return true }
            library.debugHover(on == "1") { CraLog.note("library glyph: \($0)") }
            return true
        }
        // libraryRail=<page>[&hover=1|0][&press=1|0]&as=<label>: the pointer on that page's tile of the
        // Library's rail or gone, the button down or up; a second later cra.log says, under that label,
        // which frame its icon rests on and in how many it got there since it was picked, and the tile's
        // colours and wash.
        // libraryBack=1: the Library rail's back arrow, as its click sends it (#726).
        if dict["libraryBack"] != nil {
            let pressed = (main.shell.sidebarHost as? SidebarView)?.debugLibraryBack() == true
            CraLog.note("library back arrow: \(pressed ? "pressed" : "no library")")
            return true
        }
        // libraryGift=1: the Library rail's gift button, as its click sends it; cra.log says its glyph, tip and
        // place beside the back arrow, and "share cra sheet:" whether the sheet opened on the window.
        if dict["libraryGift"] != nil {
            let readout = (main.shell.sidebarHost as? SidebarView)?.debugLibraryGift()
            CraLog.note("library gift: \(readout.map { "pressed \($0)" } ?? "no library")")
            return true
        }
        // libraryRestore=<text in its address>: Library ▸ Archived Tabs' row for that page, its Restore pressed as the
        // button's click sends it; cra.log says "pressed", "no row" or "no library".
        if let text = dict["libraryRestore"] {
            CraLog.note("library restore \(text): " + ((main.shell.sidebarHost as? SidebarView)?.debugLibraryRestore(text) ?? "no sidebar"))
            return true
        }
        // libraryArchive=<label>: "library archive <label>: <url> | <url>", the archived tabs' pages, newest first, or "empty".
        if let label = dict["libraryArchive"] {
            let urls = store.archive.compactMap { $0.item.tab?.url }
            CraLog.note("library archive \(label): \(urls.isEmpty ? "empty" : urls.joined(separator: " | "))")
            return true
        }
        // archiveMenuClear=1 (#2320): Clear Archive in the menu of the Library rail's Archived Tabs button, picked.
        if dict["archiveMenuClear"] != nil {
            (main.shell.sidebarHost as? SidebarView)?.debugLibrary?.debugPageMenu(.archive)?.performActionForItem(at: 0)
            return true
        }
        // mediaFiles=<label>: "media files <label>: a.png | b.mp4", what Library ▸ Media shows, newest first.
        if let label = dict["mediaFiles"] {
            let files = (main.shell.sidebarHost as? SidebarView)?.debugLibrary?.debugMediaFiles ?? []
            CraLog.note("media files \(label): \(files.map(\.name).joined(separator: " | "))")
            return true
        }
        // mediaPreview=<name>: that Media tile clicked, its preview open.
        if let name = dict["mediaPreview"] {
            let shown = (main.shell.sidebarHost as? SidebarView)?.debugLibrary?.debugMediaPreview(name) ?? false
            CraLog.note("media preview \(name): \(shown ? "open" : "no such tile")")
            return true
        }
        // libraryDownloadClick=<name> (#2320): that row of Library ▸ Downloads clicked. mediaPreviewShows=<label>[&do=next|hide]:
        // the picture the open preview shows and its place, after › or its menu's Hide from Cra.
        if let name = dict["libraryDownloadClick"] {
            let hit = (main.shell.sidebarHost as? SidebarView)?.debugLibrary?.debugDownloadClick(name) ?? false
            CraLog.note("library download click \(name): \(hit ? "clicked" : "no such row")")
            return true
        }
        if let label = dict["mediaPreviewShows"] {
            if dict["do"] == "next" { MediaPreviewController.shared.debugStep(1) }
            if dict["do"] == "hide" { MediaPreviewController.shared.debugHide() }
            CraLog.note("media preview shows \(label): \(MediaPreviewController.shared.readout)")
            return true
        }
        // libraryCopy=<name>&from=media|list: the Copy item of that file's menu, on its Media tile or its row in the
        // downloads list (Library ▸ Downloads' rows have the same menu). Only onto a CRA_TEST_PASTEBOARD board.
        if let name = dict["libraryCopy"], ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"] != nil {
            var menu: NSMenu?
            if dict["from"] == "media" {
                menu = (main.shell.sidebarHost as? SidebarView)?.debugLibrary?.debugMediaMenu(name)
            } else if let row = DownloadHistory.shared.recent().first(where: { $0.name == name }) {
                menu = NSMenu()
                menu.map { DownloadRowMenu.fill($0, for: row) }
            }
            let item = menu?.items.firstIndex { $0.title.hasPrefix("Copy ") }
            if let menu, let item { menu.performActionForItem(at: item) }
            CraLog.note("library copy \(name): \(item.flatMap { menu?.items[$0].title } ?? "no such file")")
            return true
        }
        // libraryFilter=<chip>[&as=<label>]: Library ▸ Archived Tabs' Filter chip clicked (auto, manual, little, space:<id>);
        // cra.log says the chips picked and the rows shown (#2320).
        if let chip = dict["libraryFilter"] {
            CraLog.note("library filter \(dict["as"] ?? chip): " + ((main.shell.sidebarHost as? SidebarView)?.debugLibraryFilter(chip) ?? "no sidebar"))
            return true
        }
        if let name = dict["libraryRail"] {
            guard let page = LibraryPage(rawValue: name), let sidebar = main.shell.sidebarHost as? SidebarView else {
                CraLog.note("library rail: none"); return true
            }
            let label = dict["as"] ?? ""
            sidebar.debugLibraryRail(page: page, hover: dict["hover"].map { $0 == "1" }, press: dict["press"].map { $0 == "1" }) {
                CraLog.note("library rail \(label): \($0)")
            }
            return true
        }
        // easelTileHover=1|0: the pointer over Library ▸ Easels' first tile, or gone; cra.log says
        // how large it is drawn and how bright its backing is. easelTile=open|delete: a click on that
        // tile (its Peek), or its menu's Delete (answered with answerDialog=Delete).
        if dict["easelTileHover"] != nil || dict["easelTile"] != nil {
            func first(in view: NSView) -> EaselTile? {
                if let tile = view as? EaselTile, !tile.isHiddenOrHasHiddenAncestor { return tile }
                for sub in view.subviews { if let found = first(in: sub) { return found } }
                return nil
            }
            guard let tile = main.window?.contentView.flatMap(first(in:)) else { CraLog.note("easel tile: none"); return true }
            if let what = dict["easelTile"] { tile.debugPress(what); return true }
            tile.debugHover(dict["easelTileHover"] == "1") { CraLog.note("easel tile: \($0)") }
            return true
        }
        // easelLink=<url>: the open easel gets a link card for <url>, as a paste does; cra.log says what it read.
        if let url = dict["easelLink"], let canvas = (main.currentBrowser as? EaselBrowser)?.canvasView {
            canvas.debugLink(url); return true
        }
        // mcpAnswer=allow|deny: answers MCP's open "Let … use Cra?" prompt (test copies).
        if let answer = dict["mcpAnswer"] { MCPServer.shared.answerPrompt(allow: answer == "allow"); return true }
        // mcpEnabled=on|off: Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra, through the switch's own call. Only
        // in a copy that keeps it to its own run (-mcpEnabled or CRA_DATA_DIR), so the installed Cra's setting is kept;
        // cra.log says whether the saved setting changed all the same.
        if let on = dict["mcpEnabled"] {
            guard MCPServer.keepsSettingToThisRun else {
                CraLog.note("mcp enabled: start the copy with -mcpEnabled or CRA_DATA_DIR"); return true
            }
            let savedSetting = { UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["mcpEnabled"] as? Bool }
            let before = savedSetting()
            MCPServer.shared.setEnabled(on == "on")
            CraLog.note("mcp enabled \(on): switch=\(MCPServer.shared.enabled ? 1 : 0) "
                + "run=\(UserDefaults.standard.bool(forKey: "mcpEnabled") ? 1 : 0) saved setting \(savedSetting() == before ? "kept" : "changed")")
            return true
        }
        // mcpConnectAgent=<id>: a click on that agent's tile in Settings ▸ AI ▸ Agents (MCPAgentInstaller.connect), in a
        // copy that keeps the switch to its own run (-mcpEnabled or CRA_DATA_DIR) and a throwaway home (`home`), so
        // the real agents' settings are never touched. cra.log says what the click left.
        if let id = dict["mcpConnectAgent"] {
            guard MCPServer.keepsSettingToThisRun else {
                CraLog.note("mcp connect agent: start the copy with -mcpEnabled or CRA_DATA_DIR"); return true
            }
            guard let agent = MCPAgentSetup.agents.first(where: { $0.id == id }) else {
                CraLog.note("mcp connect agent \(id): no such agent"); return true
            }
            let installer = MCPAgentInstaller.shared
            installer.connect(agent)
            CraLog.note("mcp connect agent \(id): state=\(installer.state(agent)) enabled=\(MCPServer.shared.enabled ? 1 : 0) error=\(installer.messageIsError ? 1 : 0)")
            return true
        }
        // mcpScripts=on|off: Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages.
        // mcpUploadsWrite=1|0: page_upload writes its copies out instead of cloning them, as for a file on another disk.
        if let on = dict["mcpUploadsWrite"] { MCPTransfers.writesUploads = on == "1"; return true }
        if let scripts = dict["mcpScripts"] { MCPServer.shared.allowsScripts = scripts == "on"; return true }
        // mcpApprovesAgents=on|off: Settings ▸ AI ▸ Agents ▸ Approve local agents without asking.
        if let approve = dict["mcpApprovesAgents"] { MCPServer.shared.approvesAgents = approve == "on"; return true }
        // mcpHistory=on|off: Settings ▸ AI ▸ Agents ▸ Let agents read your history.
        // historyHas=<text>: how many of Cra's history entries have that text in their address (an incognito Peek's
        // page must leave none, #907).
        if let text = dict["historyHas"] {
            CraLog.note("history has \(text): \(store.history.keys.filter { $0.contains(text) }.count)"); return true
        }
        // historyTitle=<text>: the title of Cra's history entry whose address has that text (HistoryTitle).
        if let text = dict["historyTitle"] {
            CraLog.note("history title \(text): \(store.history.values.first { $0.url.contains(text) }?.title ?? "none")"); return true
        }
        // historyEntries=<text>: every entry of Cra's history whose address has that text, as "address ⟨title⟩".
        if let text = dict["historyEntries"] {
            let entries = store.history.values.filter { $0.url.contains(text) }.sorted { $0.url < $1.url }.map { "\($0.url) ⟨\($0.title)⟩" }
            CraLog.note("history entries \(text): \(entries.isEmpty ? "none" : entries.joined(separator: " | "))"); return true
        }
        // chromiumHistory=<word>: what the Default profile's Chromium history (HistoryTabHelper's) holds for the
        // pages whose address has that word, as "address ⟨title⟩ visits=n", newest first.
        if let word = dict["chromiumHistory"] {
            CraEngineRuntime.searchHistory(word, profilePath: nil, maxCount: 20) { rows in
                let pages = rows.map { "\($0["url"] as? String ?? "?") ⟨\($0["title"] as? String ?? "")⟩ visits=\($0["visitCount"] as? Int ?? -1)" }
                CraLog.note("chromium history \(word): \(pages.isEmpty ? "none" : pages.joined(separator: " | "))")
            }
            return true
        }
        // sidebarBookmarks=<label>: the Default profile's bookmarks bar as chrome://bookmarks lists it, a line a bookmark
        // joined by " | ", a "*" after each that is the sidebar's (SidebarBookmarksMirror).
        if let label = dict["sidebarBookmarks"] {
            let outline = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.sidebarBookmarksOutline(forProfile:)))
                ? CraEngineRuntime.sidebarBookmarksOutline(forProfile: nil) : nil
            CraLog.note("sidebar bookmarks \(label): \(outline.map { $0.isEmpty ? "empty" : $0.replacingOccurrences(of: "\n", with: " | ") } ?? "not loaded")")
            return true
        }
        if let history = dict["mcpHistory"] { MCPServer.shared.allowsHistory = history == "on"; return true }
        // mcpProfile=on|off&profile=all|default|<profile id>: Settings ▸ AI ▸ Agents ▸ Profiles agents can access (#1183).
        if let on = dict["mcpProfile"], let profile = dict["profile"] {
            if profile == "all" { MCPServer.shared.setAllProfiles(on == "on") }
            else if profile == "default" { MCPServer.shared.setProfile(nil, allowed: on == "on") }
            else if let id = UUID(uuidString: profile) { MCPServer.shared.setProfile(id, allowed: on == "on") }
            return true
        }
        // mcpSettings=<label>: what mcp.json loaded as, "mcp settings <label>: profiles=all|<keys> scripts=0|1 history=0|1
        // approves=0|1 agents=<ids>" (#1361: one damaged value no longer throws the rest away).
        if let label = dict["mcpSettings"] {
            let s = MCPServer.shared
            let profiles = s.profileAccess.allowed.map { $0.sorted().joined(separator: ",") } ?? "all"
            let agents = s.agents.map(\.id).joined(separator: ",")
            CraLog.note("mcp settings \(label): profiles=\(profiles) scripts=\(s.allowsScripts ? 1 : 0) history=\(s.allowsHistory ? 1 : 0) "
                        + "approves=\(s.approvesAgents ? 1 : 0) agents=\(agents.isEmpty ? "none" : agents)")
            return true
        }
        // mcpPageGlow=on|off: Settings ▸ AI ▸ Agents ▸ Glow on the page an agent controls.
        if let glow = dict["mcpPageGlow"] { MCPServer.shared.pageGlow = glow == "on"; return true }
        // agentCards=<label>: the agent cards at the bottom of the sidebar, front first, "agent cards <label>: 'words', …" or
        // "none" (Settings ▸ AI ▸ Agents ▸ Agent card in the sidebar).
        if let label = dict["agentCards"] {
            let cards = (main.shell.sidebarHost as? SidebarView)?.debugAgentCards ?? []
            CraLog.note("agent cards \(label): \(cards.isEmpty ? "none" : cards.joined(separator: ", "))")
            return true
        }
        // agentCardLook=<label>&open=1|0: the player's stack opened (as a hover opens it) or folded, then each agent card
        // as drawn, front first: "agent card look <label>: agent h=48 lines=2 drawn=2 mid=1 '…'" or "none".
        if let label = dict["agentCardLook"] {
            let sidebar = main.shell.sidebarHost as? SidebarView
            sidebar?.debugSetPlayerOpen(dict["open"] == "1")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let cards = (sidebar?.debugPlayerCards ?? []).filter { $0.hasPrefix("agent ") }
                CraLog.note("agent card look \(label): \(cards.isEmpty ? "none" : cards.joined(separator: ", "))")
            }
            return true
        }
        // agentCardClick=1: a click on the front agent card (it opens its page; a windowless page's card logs its menu,
        // "agent card menu: 'words' | Take Over", without opening it). agentCardTakeOver=1: that menu's Take Over.
        if dict["agentCardClick"] != nil { (main.shell.sidebarHost as? SidebarView)?.debugClickAgentCard(); return true }
        if dict["agentCardTakeOver"] != nil { (main.shell.sidebarHost as? SidebarView)?.debugTakeOverAgentCard(); return true }
        // agentCardHits=<label>: what a click on the front agent card's face, words, ring and middle lands on, "agent card
        // hits <label>: face=card words=card ring=card mid=card moves=0" when the card takes every click itself.
        if let label = dict["agentCardHits"] {
            CraLog.note("agent card hits \(label): \((main.shell.sidebarHost as? SidebarView)?.debugAgentCardHits ?? "none")")
            return true
        }
        // mcpPillPerPage=on|off, mcpAgentCard=on|off, mcpSidebarMark=none|glow|tint|spaceFace (ring: a saved ring, which is the glow now): Settings ▸ AI ▸ Agents' marks of
        // Discussion #1123 ("Show the pill only on pages the agent works in", "Agent card in the sidebar", "Mark in the
        // sidebar").
        if let v = dict["mcpPillPerPage"] { MCPServer.shared.pillPerPage = v == "on"; CraLog.note("mcp pill per page: \(v)"); return true }
        if let v = dict["mcpAgentCard"] { MCPServer.shared.agentCard = v == "on"; CraLog.note("mcp agent card: \(v)"); return true }
        if let v = dict["mcpSidebarMark"] {
            MCPServer.shared.sidebarMark = MCPAgentPresence.SidebarMark(saved: v)
            CraLog.note("mcp sidebar mark: \(MCPServer.shared.sidebarMark.rawValue)")
            return true
        }
        // mcpGlow=<label>: the front window's glow, "mcp glow <label>: shown fits=1" over the agent's page, "fading"
        // while a fade-out is still on screen, or "none"; " sidebar=below|above" while the hidden sidebar is slid out (#1719).
        // &glowCorners=1 adds the glow's corners and the window's (agentGlowCornersReadout, #1719).
        if let label = dict["mcpGlow"] {
            CraLog.note("mcp glow \(label): \(main.agentGlowState)\(dict["glowCorners"] != nil ? main.agentGlowCornersReadout : "")")
            return true
        }
        // mcpStop=1: the latest pill's Stop (that agent disconnects, MCP stays on).
        if dict["mcpStop"] != nil { MCPServer.shared.stopLatestPill(); return true }
        // mcpForget=<name|id>: Settings ▸ AI ▸ Agents ▸ Forget on a remembered agent.
        if let agent = dict["mcpForget"] {
            CraLog.note(MCPServer.shared.debugForget(agent))
            return true
        }
        if let action = dict["handoffAction"] {
            let tab = dict["tab"].flatMap(UUID.init(uuidString:))
            CraLog.note(MCPServer.shared.debugHandoff(action: action, tab: tab))
            return true
        }
        // mcpPill=close|takeover: a click on the × of the pill over the focused tab, or ⌘. there.
        if let part = dict["mcpPill"] { main.pressAgentPill(part); return true }
        // mcpShowsWork=on|behind|off: Settings ▸ AI ▸ Agents ▸ Show what agents do (#1557). mcpOpen=<url>[&windowless=1][&select=1]:
        // tab_open from a test agent, its reply logged (MCPServer.debugOpenTab).
        if let v = dict["mcpShowsWork"] {
            MCPServer.shared.showsWork = v != "off"
            MCPServer.shared.showsWorkBehind = v == "behind"
            CraLog.note("mcp shows work: \(v)"); return true
        }
        // mcpQuiet=<seconds>: asks quiet agents for their places as it would that many seconds from now (MCPIdleRelease, #459).
        if let seconds = dict["mcpQuiet"].flatMap(Double.init) {
            MCPServer.shared.releaseIdleConnections(now: composition.clock.now.addingTimeInterval(seconds)); return true
        }
        if let url = dict["mcpOpen"] {
            MCPServer.shared.debugOpenTab(url: url, windowless: dict["windowless"] == "1", select: dict["select"] == "1"); return true
        }
        // mcpStep=<tool>&tab=<id, or text in its address>[&agent=<name>]: a step of a test agent in that tab, noted as
        // an MCP call is (the pill, the face on its row), with no agent connected; each agent name is its own session.
        // Without tab=, a step that names no tab (tab_open).
        // With windowless=<url>: in the test agent's windowless page at that address, opened at its first step.
        if let tool = dict["mcpStep"] {
            let agent = dict["agent"] ?? "Test agent"
            if let url = dict["windowless"] { MCPServer.shared.debugWindowlessStep(tool: tool, url: url, agent: agent); return true }
            guard let v = dict["tab"] else { MCPServer.shared.debugStep(tool: tool, tab: nil, agent: agent); return true }
            guard let t = UUID(uuidString: v) ?? store.allTabs().first(where: { $0.tab?.url.contains(v) == true })?.id else {
                CraLog.note("mcpStep: no tab \(v)"); return true
            }
            MCPServer.shared.debugStep(tool: tool, tab: t, agent: agent); return true
        }
        // mcpPillLook=<label>: the pill over the tab with the keys, "mcp pill look <label>: full" or "none".
        if let label = dict["mcpPillLook"] { CraLog.note("mcp pill look \(label): \(main.agentPillLook)"); return true }
        // mcpPills=<label>: each agent tab's pill, "mcp pills <label>: n=agent shown fits=1, n=other away", or "none".
        if let label = dict["mcpPills"] { CraLog.note("mcp pills \(label): \(main.agentPillsReadout)"); return true }
        // mcpPillPanels=<label>: the pill panels on the front window, "mcp pill panels <label>: drawn=1 attached=1",
        // also those no pill holds any more (a pill gone after Take Over or its × must leave none).
        if let label = dict["mcpPillPanels"], let window = main.window {
            CraLog.note("mcp pill panels \(label): \(AgentPill.panelsReadout(over: window))"); return true
        }
        // mcpCursor=<label>[&tab=<text in its address>]: with tab=, the agent's pointer moves in that tab as an MCP click's
        // does, so its cursor shows (mcpWatched=on behind other apps); then "mcp cursor <label>: panels=<n>", the cursor
        // panels on the front window, a dropped cursor's too: a closed tab's must leave none (#2213).
        if let label = dict["mcpCursor"], let window = main.window {
            if let part = dict["tab"], let id = store.allTabs().first(where: { $0.tab?.url.contains(part) == true })?.id {
                main.agentPointer(for: id)?.moved(to: CGPoint(x: 100, y: 100), duration: 0)
            }
            CraLog.note("mcp cursor \(label): panels=\(AgentCursor.panels(over: window).count)"); return true
        }
        // mcpWatched=on|off|never: on, a shown tab counts as watched even while its window is covered; never, no tab
        // counts as watched even while its window is on screen (Tests/mcp_agent.py brings the copy forward); off, as macOS says.
        if let watched = dict["mcpWatched"] {
            MainWindowController.agentTabsWatchedUnseen = watched == "on"
            MainWindowController.agentTabsNeverWatched = watched == "never"
            for window in mainWindows { window.agentGlow?.look() }
            CraLog.note("mcp watched: \(watched)")
            return true
        }
        // agentWorking=<url part>|none: the tab whose address holds it counts as worked in by an agent, as an MCP call that
        // names it makes it, so its row or its favorite's tile wears the face; none: that agent stops and its faces go.
        // For scenarios, which have no MCP client.
        if let part = dict["agentWorking"] { CraLog.note(MCPServer.shared.debugWorking(part)); return true }
        // translatePrompts=never:<host>|block:<lang>|reset|state[&profile=<name>][&label=<label>]: Settings ▸
        // Advanced ▸ Reset Translated-site Prompts and the translate choices it forgets, in every profile.
        if let t = dict["translatePrompts"] {
            TranslatedSitePrompts.debug(t, profile: dict["profile"], label: dict["label"] ?? t, store: store)
            return true
        }
        // settingsTabLook=27|26|system: Settings' tabs drawn as on that macOS (SettingsTabBarLook, #2158); =state&label=<l>
        // logs the look and what the chosen tab drew ("settings tab look <l>: …, drawn glass|outlined").
        if let v = dict["settingsTabLook"] {
            let setting = SettingsTabLookSetting.shared
            if v == "state" {
                CraLog.note("settings tab look \(dict["label"] ?? "-"): \(setting.look.readout), drawn \(setting.drawn)")
            } else {
                setting.forcedMajor = Int(v)
            }
            return true
        }
        // settingsPane=max: Settings opened on that tab (the old pane names open the tab that holds them).
        if let p = dict["settingsPane"].flatMap(SettingsPlace.init(pane:)) {
            showSettingsWindow(on: p)
            return true
        }
        // settingsHeight=<pt>: the Settings window that tall, its top where it was, so a capture holds a whole page
        // or a scenario has it as a drag of its bottom edge leaves it; settingsWidth=<pt> with it asks for a width too,
        // which the window refuses (Discussion #2138). "settings height <pt>", what it got, in cra.log.
        if let h = dict["settingsHeight"].flatMap(Double.init), let w = settingsWindow {
            var frame = w.frame
            frame.origin.y += frame.height - h
            frame.size.height = h
            if let width = dict["settingsWidth"].flatMap(Double.init) { frame.size.width = width }
            w.setFrame(frame, display: true)
            w.layoutIfNeeded()   // the window's limits are its content's constraints
            CraLog.note("settings height \(Int(w.frame.height))")
            return true
        }
        // settingsSegment=<n>: the nth part of the page's segmented control (Reports: Overview, Events, Export), as picked
        // there (#2650).
        if let n = dict["settingsSegment"].flatMap(Int.init), let root = settingsWindow?.contentView {
            func control(_ v: NSView) -> NSSegmentedControl? {
                if let c = v as? NSSegmentedControl, !c.isHiddenOrHasHiddenAncestor { return c }
                return v.subviews.lazy.compactMap(control).first
            }
            guard let c = control(root), (0..<c.segmentCount).contains(n) else { CraLog.note("settings segment \(n): none"); return true }
            c.selectedSegment = n
            c.sendAction(c.action, to: c.target)
            CraLog.note("settings segment \(n): picked")
            return true
        }
        // settingsEnd=1: the page Settings shows scrolled to its end, for a button below the fold (#2650).
        if dict["settingsEnd"] != nil, let root = settingsWindow?.contentView {
            func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
            for s in scrolls(root) {
                guard let page = s.documentView, page.frame.height > s.contentSize.height else { continue }
                s.contentView.scroll(to: NSPoint(x: 0, y: page.isFlipped ? page.frame.height - s.contentSize.height : 0))
                s.reflectScrolledClipView(s.contentView)
            }
            return true
        }
        // settingsClick=<button>: a click on that button of the page Settings shows, as a person's click arrives
        // (DialogClick); "settings click <button>: clicked|not in sight" (#2650).
        if let button = dict["settingsClick"].map({ $0.removingPercentEncoding ?? $0 }) {
            let clicked = settingsWindow.map { DialogClick.post(button, in: $0) } ?? false
            let at = DialogClick.frames[button].map { NSStringFromRect($0) } ?? "no frame"
            CraLog.note("settings click \(button): \(clicked ? "clicked" : "not in sight (\(at) of \(NSStringFromSize(settingsWindow?.frame.size ?? .zero)))")")
            return true
        }
        // shareCra=1: Settings' first tab with its Share Cra with a Friend sheet up, as the card's button opens it;
        // shareTicket=<label>: how many lines that sheet's ticket shows of the message and the link, and which are cut.
        if dict["shareCra"] != nil {
            showSettingsWindow(on: SettingsPlace(.sync))
            settingsController?.showShareCra()
            return true
        }
        if let label = dict["shareTicket"] { CraLog.note(ShareCraSheet.readout(label)); return true }
        // memberCardHover=<x>,<y>|off: the pointer on the first tab's member card at that point (its flat 240 × 360
        // points) or gone; memberCard=<label>: what the card turned to, and the share pictures drawn since the last
        // readout, "member card <label>: yaw=… pitch=… … pictures=<n>". memberCardPoint=<x>,<y>: "member card point:
        // <x> <y>", that card point in top-left screen points, where scenario.sh's `click member-card` puts the pointer.
        if let v = dict["memberCardHover"] { MemberCardHover.move(v); return true }
        // memberCardReduceMotion=1|0|off: Reduce Motion on, off, or the system's, for that card only.
        if let v = dict["memberCardReduceMotion"] { MemberCardHover.shared.reduceMotion = v == "off" ? nil : v == "1"; return true }
        if let label = dict["memberCard"] { CraLog.note(MemberCardHover.readout(label)); return true }
        // memberCardName=<label>: the name on the card last drawn, for the custom-name scenario.
        if let label = dict["memberCardName"] { CraLog.note("member card name \(label): \(MemberCardHover.shared.name)"); return true }
        // settingsTitle=<label>: the Settings window's title as macOS has it (Window menu, Mission Control), which
        // names the tab in front: "settings title <label>: <title>" (Discussion #1585).
        // keyWindow=<label>: which of Cra's windows has the keyboard: settings, main, pip (Chromium's Picture in Picture
        // window) or its class (#1051).
        if let label = dict["keyWindow"] {
            let key = NSApp.keyWindow
            let name = key == nil ? "none" : key === settingsWindow ? "settings" : mainWindows.contains { $0.window === key } ? "main"
                : key?.title == "Picture in Picture" ? "pip" : NSStringFromClass(type(of: key!))
            // in=w<n> (#1802): the browser window (oldest first) the keys are in, the key window itself or the one its page's
            // window hangs from, "-" for none.
            let owner = mainWindows.firstIndex { m in m.window != nil && (key === m.window || key?.parent === m.window) }
            CraLog.note("key window \(label): \(name) active=\(NSApp.isActive ? 1 : 0) in=\(owner.map { "w\($0)" } ?? "-")")
            return true
        }
        if let label = dict["settingsTitle"] { CraLog.note("settings title \(label): \(settingsWindow?.title ?? "none")"); return true }
        // settingsFocus=<label> (#2522): which responder holds keyboard focus in Settings ("window" when nothing is
        // focused) and the title-bar search button's frame and focus-ring fit.
        if let label = dict["settingsFocus"] {
            guard let w = settingsWindow, let c = settingsController else {
                CraLog.note("settings focus \(label): none")
                return true
            }
            let responder = w.firstResponder === w ? "window" : w.firstResponder.map { NSStringFromClass(type(of: $0)) } ?? "none"
            let f = c.debugSearchButtonFrame
            let fits = SettingsWindowFrame.focusRingFits(f, windowWidth: w.frame.width, titleBarHeight: SettingsMetrics.tabBarTop) ? 1 : 0
            CraLog.note(String(format: "settings focus %@: responder=%@ search=%.0f,%.0f,%.0fx%.0f fits=%d",
                               label, responder, f.minX, f.minY, f.width, f.height, fits))
            return true
        }
        if let v = dict["memberCardPoint"] {
            CraLog.note(MemberCardHover.screenPoint(v, in: debugSettingsPane == SettingsTab.sync.rawValue ? settingsWindow : nil))
            return true
        }
        // settingsSearch=<query>[&pick=<n>]: Settings search (Discussion #1089) with that query, and the nth
        // result picked.
        if let q = dict["settingsSearch"] {
            showSettingsWindow()
            settingsController?.debugSearch(q, pick: dict["pick"].flatMap(Int.init))
            return true
        }
        // Scenario hooks (scripts/scenario.sh): what a journey needs without a pointer.
        // checkStore: the sidebar's integrity, a fault line per problem, then "store checked" (scenario.sh waits for it).
        if dict["checkStore"] != nil { logSidebarProblems(); CraLog.note("store checked"); return true }
        // releaseFrames: hidden tabs' page windows release Chromium's evicted frames now (#195).
        if dict["releaseFrames"] != nil { for w in mainWindows { w.releaseHiddenFrames(now: composition.clock.now) }; return true }
        // A main-thread stall of this many milliseconds, for the performance recorder's tests.
        if let ms = dict["stall"].flatMap(Double.init) { usleep(useconds_t(min(max(ms, 0), 30_000) * 1000)); return true }
        if let path = dict["perfReport"] {
            PerfRecorder.shared?.snapshot { report in
                try? PerfReport.encoder().encode(report).write(to: URL(fileURLWithPath: path), options: .atomic)
            }
            return true
        }
        // The page's own script, no click, in either engine (WebKit's evaluateJavaScript would count as one, #1228).
        if let js = dict["pageJS"] {
            if let page = main.currentBrowser as? WebKitBrowser { page.executeJavaScriptWithoutClick(js) } else { main.currentBrowser?.executeJavaScript(js) }
            return true
        }
        // reader=<label>: the selected tab's Reader (#1202), "reader <label>: offered=… open=…".
        if let label = dict["reader"] { CraLog.note("reader \(label): \(main.readerReadout())"); return true }
        // readerEval=<label>&js=<expression>: the expression's value in the selected tab's Reader page.
        if let label = dict["readerEval"], let js = dict["js"] {
            main.readerEvaluate(js) { CraLog.note("reader eval \(label): \($0)") }
            return true
        }
        // readerMenu=<label>: the Aa menu's themes with the settings in use, "reader menu <label>: … cut=…".
        if let label = dict["readerMenu"] {
            let menu = ReaderSettingsController(settings: store.settings.reader) { _ in }
            CraLog.note("reader menu \(label): \(menu.readout)")
            return true
        }
        // readerSettings=font:sans,size:23,width:wide,theme:sepia: what the Aa menu does with those picks.
        if let picks = dict["readerSettings"] {
            var s = store.settings.reader
            for pick in picks.split(separator: ",") {
                let kv = pick.split(separator: ":", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                switch kv[0] {
                case "font": s.font = ReaderSettings.Font(rawValue: kv[1]) ?? s.font
                case "size": s.size = Double(kv[1]) ?? s.size
                case "width": s.width = ReaderSettings.Width(rawValue: kv[1]) ?? s.width
                case "theme": s.theme = ReaderSettings.Theme(rawValue: kv[1]) ?? s.theme
                default: break
                }
            }
            main.changeReaderSettings(s)
            return true
        }
        // agentPage=<url>: a windowless agent page on the front space's profile, as the MCP's tab_open
        // windowless=true makes (#982, #983); the one before it closes.
        if let url = dict["agentPage"] {
            debugAgentPage?.close()
            debugAgentPage = CraBrowser(agentURL: url, profilePath: store.profilePath(space: store.focusedSpaceID(window: main.windowID)))
            return true
        }
        // pageEval=<label>&js=<expression>[&agent=1]: the expression's value in the front tab's page (with
        // agent=1 the agentPage's), run as from a click: "page eval <label>: <value>".
        if let label = dict["pageEval"], let js = dict["js"] {
            guard let page = dict["agent"] == "1" ? debugAgentPage : main.currentBrowser else {
                CraLog.note("page eval \(label): no page"); return true
            }
            let params = (try? JSONSerialization.data(withJSONObject: ["expression": js, "returnByValue": true, "userGesture": true]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            page.sendDevToolsMethod("Runtime.evaluate", params: params) { result, error in
                let value = result.flatMap { $0.data(using: .utf8) }
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                    .flatMap { ($0["result"] as? [String: Any])?["value"] }
                CraLog.note("page eval \(label): \(value.map { "\($0)" } ?? error ?? "none")")
            }
            return true
        }
        if let path = dict["installExtension"] {
            do { try ExtensionStore.shared.add(folder: URL(fileURLWithPath: path, isDirectory: true)) } catch {
                CraLog.note("scenario: extension not installed: \(error.localizedDescription)")
            }
            return true
        }
        // pinExtension=<id>: pinned to the toolbar on the Default profile, as the Extensions menu's pin does.
        if let id = dict["pinExtension"] { ExtensionStore.shared.setPinned(id, true, inProfile: "Default"); return true }
        // extensionRemove=<id>[&profile=<folder>]: Remove from Cra as its menu row does once the dialog says Remove
        // (#695), the menu being that profile's (default: the window's space's).
        if let id = dict["extensionRemove"] {
            let profile = dict["profile"] ?? store.profileDirectoryName(space: main.focusedSpace.id)
            if let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) { ExtensionsMenu.remove(e, profile: profile) }
            // Chromium's own record of the profile's extensions, and Cra's list.
            let chromium = CraEngineRuntime.extensionSettings(forProfile: ExtensionStore.profilePath(profile))?.contains(id) == true
            let cra = ExtensionStore.shared.entries.contains { $0.extensionID == id }
            CraLog.note("extension remove \(id.prefix(8)): in chromium=\(chromium ? 1 : 0) in cra=\(cra ? 1 : 0)")
            return true
        }
        // engineUninstall=<id>&profile=<folder>: the engine asked straight away to uninstall it from that profile, whether
        // or not the profile has it (crash-extension-remove-other-profile).
        if let id = dict["engineUninstall"] {
            let profile = dict["profile"] ?? "Default"
            let removed = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.uninstallExtension(_:profilePath:)))
                && CraEngineRuntime.uninstallExtension(id, profilePath: ExtensionStore.profilePath(profile))
            CraLog.note("engine uninstall \(id.prefix(8)) from \(profile): removed=\(removed ? 1 : 0)")
            return true
        }
        // freeWhileZoneMoves=1: a system block freed while the system zone is out of the zone table, as at load
        // (crash-allocator-zone-swap-race).
        if dict["freeWhileZoneMoves"] != nil {
            let result = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.debugFreeWhileDefaultZoneMoves)) ? CraEngineRuntime.debugFreeWhileDefaultZoneMoves() : "unknown"
            CraLog.note("free while zone moves: \(result)")
            return true
        }
        // fileStreamCloseDropped=1: a file stream's close task deleted unrun, as at quit (crash-quit-file-guard).
        if dict["fileStreamCloseDropped"] != nil {
            let result = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.debugFileStreamCloseDropped)) ? CraEngineRuntime.debugFileStreamCloseDropped() : "unknown"
            CraLog.note("file stream close dropped: \(result)")
            return true
        }
        // pageHostTabAnimations=<label>: tab animations started in Chrome's (never shown) page-host windows since launch
        // (crash-tab-close-animation).
        if let label = dict["pageHostTabAnimations"] {
            let count = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.pageHostTabAnimations)) ? "\(CraEngineRuntime.pageHostTabAnimations())" : "unknown"
            CraLog.note("page host tab animations \(label): \(count)")
            return true
        }
        // spaceList=<label> (#1944): "space list <label>: <titles in order>", what Delete Space left.
        if let label = dict["spaceList"] {
            CraLog.note("space list \(label): \(store.spaceOrder.compactMap { store.space($0)?.title }.joined(separator: ","))")
            return true
        }
        // spaceColumns=<label>: mounted count and readiness of columns on screen or crossed by the current transition.
        if let label = dict["spaceColumns"] {
            let readout = (main.shell.sidebarHost as? SidebarView)?.debugSpaceColumns ?? "none"
            CraLog.note("space columns \(label): \(readout)")
            return true
        }
        // currentSpace=<label>: the window's space and the profile its pages use, so a scenario set up with spaces on
        // other profiles shows it really ran there (#621's scenarios ran on Default while their seed didn't load).
        if let label = dict["currentSpace"] {
            let space = main.focusedSpace
            // Focus changes before the sidebar finishes moving. Report both when a scenario asks.
            let motion = dict["settled"] == "1" ? " settled=\(!main.sidebarUI.spaceSettling)" : ""
            CraLog.note("current space \(label): \(space.title) profile=\(main.store.profileName(space.profileID))\(motion)")
            return true
        }
        // extensionMenu=<id>: the toolbar's right-click menu for that pinned extension (#695); press=<row> chooses one,
        // submenu=<row> lists (and presses in) that row's submenu instead.
        if let id = dict["extensionMenu"], let bar = main.shell.paneCards.first?.toolbarHost as? PaneToolbarView {
            CraLog.note("extension menu \(dict["label"] ?? id): " + bar.debugExtensionMenu(id, press: dict["press"], submenu: dict["submenu"]))
            CraLog.note("extension pinned \(dict["label"] ?? id): \(ExtensionStore.shared.pinnedIDs(inProfile: "Default").contains(id) ? 1 : 0)")
            // Which of the menu's pages the selected tab is now, not its address (cra.log keeps no addresses).
            let url = main.store.selectedTabID(window: main.windowID).flatMap { main.store.item($0)?.tab?.url } ?? ""
            let options = ExtensionStore.shared.entries.first { $0.extensionID == id }?.optionsPath.map { ExtensionActionMenu.optionsPage(id: id, path: $0) }
            let page = url == ExtensionActionMenu.managePage(id: id) ? "manage" : url == options ? "options"
                : url == ExtensionActionMenu.webPermissionsPage(id: id) ? "webPermissions" : "other"
            CraLog.note("extension tab \(dict["label"] ?? id): \(page)")
            return true
        }
        // spaceGradient=<label>: the window's space gradient axis and colour count (#669).
        if let label = dict["spaceGradient"] {
            let progress = dict["backdropProgress"].flatMap(Double.init)
            if progress != nil || dict["backdropState"] == "1" {
                let swipe = main.sidebarUI.spaceSwipe
                let wasTracking = main.sidebarUI.spaceSwipeTracking
                if let progress {
                    main.sidebarUI.spaceSwipeTracking = true
                    main.sidebarUI.spaceSwipe = CGFloat(progress)
                }
                if let backdrop = main.shell.drawnBackdrop {
                    CraLog.note("space backdrop \(label): dim \(String(format: "%.3f", backdrop.dim))"
                                + " lift \(String(format: "%.3f", backdrop.liftTop))")
                    CraLog.note("space backdrop source \(label): \(backdrop.source.rawValue)")
                }
                CraLog.note("space backdrop window \(label): material=\(main.shell.drawnBackdrop == nil ? 0 : 1)"
                            + " opaque=\(main.window?.isOpaque == true ? 1 : 0)")
                if dict["favoritesTint"] == "1", let sidebar = main.shell.sidebarHost as? SidebarView {
                    CraLog.note("shared favorites tint \(label): \(sidebar.debugSharedFavoriteTint)")
                }
                if progress != nil, dict["hold"] != "1" {
                    main.sidebarUI.spaceSwipe = swipe
                    main.sidebarUI.spaceSwipeTracking = wasTracking
                } else if dict["release"] == "1" {
                    // As a lifted swipe does: tracking ends, then the swipe returns to rest (endSpaceSwipe).
                    main.sidebarUI.spaceSwipeTracking = false
                    main.sidebarUI.spaceSwipe = 0
                }
                return true
            }
            func find(_ v: NSView) -> PagedGradientView? {
                if let g = v as? PagedGradientView { return g }
                for c in v.subviews { if let g = find(c) { return g } }
                return nil
            }
            let gradient = main.window?.contentView.flatMap(find)
            if let appearance = dict["gradientAppearance"], ["light", "dark"].contains(appearance) {
                // A detached view has no window appearance or resize to invalidate its layout.
                guard let controller = main else { return true }
                let probe = PagedGradientView(store: controller.store, ui: controller.sidebarUI)
                probe.layout()
                probe.needsLayout = false
                NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    let expected = PagedGradientView.colors([controller.focusedSpace.theme.palette], at: 0)
                    CraLog.note("space gradient \(label): matchesPalette=\(probe.debugColors == expected ? 1 : 0)")
                }
                return true
            }
            // swipeTop=<progress> (#1850): the window gradient's first and last colours with the fingers that far
            // toward a neighbouring Space, as 0-255 sRGB: "space gradient <label>: top=R/G/B bottom=R/G/B".
            if let progress = dict["swipeTop"].flatMap(Double.init) {
                guard let gradient else { CraLog.note("space gradient \(label): none"); return true }
                let swipe = main.sidebarUI.spaceSwipe, wasTracking = main.sidebarUI.spaceSwipeTracking
                main.sidebarUI.spaceSwipeTracking = true
                main.sidebarUI.spaceSwipe = CGFloat(progress)
                gradient.layoutSubtreeIfNeeded()
                func rgb(_ c: CGColor?) -> String {
                    guard let c = c.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return "-" }
                    return [c.redComponent, c.greenComponent, c.blueComponent].map { String(Int(($0 * 255).rounded())) }.joined(separator: "/")
                }
                CraLog.note("space gradient \(label): top=\(rgb(gradient.debugColors.first)) bottom=\(rgb(gradient.debugColors.last))")
                main.sidebarUI.spaceSwipe = swipe
                main.sidebarUI.spaceSwipeTracking = wasTracking
                return true
            }
            if dict["floatingPalette"] == "1" {
                guard let panel = main.floatingSidebar?.contentRoot,
                      let floating = find(panel) else {
                    CraLog.note("space gradient \(label): no floating gradient")
                    return true
                }
                let expected = PagedGradientView.colors([main.focusedSpace.theme.palette], at: 0)
                let appearance = SystemAppearance.shared.isDark ? "dark" : "light"
                CraLog.note("space gradient \(label): appearance=\(appearance) matchesPalette=\(floating.debugColors == expected ? 1 : 0)")
                return true
            }
            if let progress = dict["floatingProgress"].flatMap(Double.init) {
                guard let gradient, let panel = main.floatingSidebar?.contentRoot,
                      let floating = find(panel) else {
                    CraLog.note("space gradient \(label): no floating gradient")
                    return true
                }
                panel.layoutSubtreeIfNeeded()
                let original = floating.debugColors
                let swipe = main.sidebarUI.spaceSwipe
                let wasTracking = main.sidebarUI.spaceSwipeTracking
                main.sidebarUI.spaceSwipeTracking = true
                main.sidebarUI.spaceSwipe = CGFloat(progress)
                let mixed = floating.debugColors != original
                let matched = floating.debugColors == gradient.debugColors
                main.sidebarUI.spaceSwipe = swipe
                let returnedDirectly = floating.debugColors == original && !floating.debugIsSettling
                main.sidebarUI.spaceSwipeTracking = wasTracking
                CraLog.note("space gradient \(label): mixed=\(mixed ? 1 : 0) matchesWindow=\(matched ? 1 : 0) directReturn=\(returnedDirectly ? 1 : 0)")
            } else {
                CraLog.note("space gradient \(label): " + (gradient?.debugReadout ?? "none"))
            }
            return true
        }
        // extensionList=<label>[&window=incognito]: the extensions the window's Extensions menu and
        // toolbar offer (in incognito, only those allowed there, #620), or the newest incognito window's.
        if let label = dict["extensionList"] {
            let target = dict["window"] == "incognito" ? mainWindows.last(where: \.isIncognito) : main
            guard let target else { CraLog.note("extension list \(label): no window"); return true }
            ExtensionStore.shared.reload()
            let names = target.extensionEntries.map(\.name).sorted().joined(separator: ", ")
            CraLog.note("extension list \(label): incognito=\(target.pageIsIncognito ? 1 : 0) [\(names)]")
            return true
        }
        // extensionProfiles=<label>: the line Settings ▸ Extensions shows under each extension, which profiles have it
        // (discussion #595).
        if let label = dict["extensionProfiles"] {
            ExtensionStore.shared.reload()
            let profiles = [("Default", store.profileName(nil))] + store.profiles.map { ($0.directoryName, $0.name) }
            for e in ExtensionStore.shared.entries {
                CraLog.note("extension profiles \(label): \(e.extensionID) \(ExtensionStore.shared.profilesLine(for: e, profiles: profiles))")
            }
            return true
        }
        // extensionLogos=<label>: the logo Settings ▸ Extensions draws before each extension's name, its size in
        // points and its files' pixel widths ("none": the puzzle piece).
        if let label = dict["extensionLogos"] {
            ExtensionStore.shared.reload()
            for e in ExtensionStore.shared.entries {
                let logo = e.logo.map { "\(Int($0.size.width))x\(Int($0.size.height)) \($0.representations.map { String($0.pixelsWide) }.joined(separator: ","))px" }
                CraLog.note("extension logo \(label): \(e.extensionID) \(logo ?? "none")")
            }
            return true
        }
        // shareExtension=<id>[&profile=<folder>&included=0|1], stopSharing=<id>, removeShared=<id>: what Settings ▸
        // Extensions does for a shared extension, past its confirmations (discussion #595).
        if let id = dict["shareExtension"] {
            ExtensionStore.shared.reload()
            guard let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) else {
                CraLog.note("shared extension \(id): not installed"); return true
            }
            if let profile = dict["profile"] {
                ExtensionStore.shared.setShared(e, profile: profile, included: dict["included"] != "0")
            } else if let home = dict["home"] {
                // &home=<folder>&with=<folder>,<folder>: Share across Profiles… (discussion #595's follow-up).
                let with = (dict["with"] ?? "").split(separator: ",").map(String.init)
                ExtensionStore.shared.share(e, from: home, with: with)
            } else {
                ExtensionStore.shared.share(e)
            }
            return true
        }
        // extensionOn=<id>&on=0|1: a shared extension's switch in Settings, for all its profiles.
        if let id = dict["extensionOn"], let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) {
            ExtensionStore.shared.setSharedOn(e, dict["on"] != "0")
            return true
        }
        // extensionSections=<label>: Settings ▸ Extensions' sections and rows (discussion #595's follow-up).
        if let label = dict["extensionSections"] {
            ExtensionStore.shared.reload()
            let profiles = [("Default", store.profileName(nil))] + store.profiles.map { ($0.directoryName, $0.name) }
            let sections = ExtensionsLayout.sections(
                items: ExtensionStore.shared.entries.map {
                    ExtensionsLayout.Item(id: $0.extensionID, name: $0.name, installedByChrome: $0.managedByChrome, profiles: $0.profiles)
                },
                shares: ExtensionStore.shared.shares, allProfiles: profiles.map(\.0),
                names: Dictionary(profiles, uniquingKeysWith: { a, _ in a }))
            let text = sections.map { section in
                section.title + " [" + section.rows.map { $0.id + ($0.profile.map { "@" + $0 } ?? "") }.joined(separator: ", ") + "]"
            }.joined(separator: "; ")
            CraLog.note("extension sections \(label): \(text)")
            for (id, home) in ExtensionStore.shared.shares.storageHomes(allProfiles: profiles.map(\.0)) {
                CraLog.note("extension sections \(label): \(id) home \(home.home) on=\(ExtensionStore.shared.shares.isOn(id) ? 1 : 0)")
            }
            return true
        }
        // extensionTitleGaps=<label>: how far each group's title after the first in Settings ▸ Extensions sits under
        // the card above it.
        if let label = dict["extensionTitleGaps"] { CraLog.note(ExtensionsPane.titleGapsReadout(label)); return true }
        if let id = dict["stopSharing"] ?? dict["removeShared"],
           let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) {
            if dict["stopSharing"] != nil { ExtensionStore.shared.stopSharing(e) } else { ExtensionStore.shared.removeShared(e) }
            return true
        }
        // removePage=<id>[&profile=<folder>]: Settings ▸ Extensions ▸ Remove… of a Web Store install, its
        // chrome://extensions page in a profile that has it, as Settings opens it (#842).
        if let id = dict["removePage"] {
            ExtensionStore.shared.reload()
            guard let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) else {
                CraLog.note("extension removal \(id): not installed"); return true
            }
            let folders = ExtensionRemoval.pageProfiles(installedIn: e.profiles, allProfiles: ExtensionStore.profileFolders)
            CraLog.note("extension removal \(id): pages in [\(folders.joined(separator: ", "))]")
            guard let folder = dict["profile"] ?? folders.first else { return true }
            let window = useNormalWindow()
            openExtensionPage("chrome://extensions/?id=\(id)", window: window.windowID, profile: folder, singleton: true)
            return true
        }
        if let id = dict["removeExtension"] {
            if let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) { ExtensionStore.shared.remove(e) }
            return true
        }
        // fullscreen=state&label=<l>: whether the window is in full screen and what windows.json
        // keeps for it (#426).
        if dict["fullscreen"] == "state", let w = main.window {
            let saved = store.window(main.windowID).fullScreen
            CraLog.note("fullscreen \(dict["label"] ?? "state"): window=\(w.styleMask.contains(.fullScreen) ? 1 : 0) saved=\(saved ? 1 : 0)")
            return true
        }
        if let v = dict["fullscreen"], let w = main.window, (v == "1") != w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil); return true }
        // fullScreenExitShowsLights=1 (#1177): leaving full screen shows the window's lights again before Cra
        // hears of it, as AppKit does on macOS 27.
        if let v = dict["fullScreenExitShowsLights"] { CraWindow.exitShowsLightsForTests = v == "1"; return true }
        // closeLeavesFullScreenFirst=1 (#1238): a window closed in full screen leaves it first and closes once out, as on
        // macOS 27, where closing it on its Space left the Space behind ("full screen close: …" lines).
        if let v = dict["closeLeavesFullScreenFirst"] { MainWindowController.closeLeavesFullScreenFirstForTests = v == "1"; return true }
        // customFullScreenEntry=1: ⌘N's window from one in full screen goes in as on macOS 27, with Cra's own transition.
        if let v = dict["customFullScreenEntry"] { MainWindowController.customEntryForTests = v == "1"; return true }
        // failFullScreenEntry=<n> (#1289): AppKit fails the next n of Cra's own full-screen entries, as macOS 27 failed
        // ⌘N's window from a window in full screen ("full screen: failed to enter, trying once more").
        if let v = dict["failFullScreenEntry"], let n = Int(v) { MainWindowController.failFullScreenEntryForTests = max(0, n); return true }
        // screenLocked=<0|1> (#2587): Cra hears that the screen was locked or unlocked.
        if let v = dict["screenLocked"] { MainWindowController.setScreenLockedForTests(v == "1"); return true }
        if let spec = dict["snapshot"], let out = dict["out"] { ViewSnapshot.write(spec, in: main.window, to: out); return true }
        // The visible Library empty message's presentation animation for the scenario.
        if let label = dict["libraryEmptyAppearance"] {
            let view = ViewSnapshot.find("LibraryEmptyView", in: main.window)
            let active = view?.layer?.animation(forKey: "libraryEmptyAppearance") != nil
            let look = view == nil ? "hidden" : active ? "animating" : "resting"
            CraLog.note("library empty appearance \(label): \(look)")
            return true
        }
        // mediaTileScale=<label>: the first Media tile's drawn scale (library-media-hover).
        if let label = dict["mediaTileScale"], let tile = ViewSnapshot.find("MediaTile", in: main.window), let layer = tile.layer {
            let scale = (layer.presentation() ?? layer).transform.m11
            CraLog.note(String(format: "media tile %@: scale=%.2f", label, scale))
            return true
        }
        // windowPicture=<png path>: the front window as the window server shows it, sidebar and page included, for
        // before and after pictures (snapshot= draws layers alone and leaves out text, icons and glass). A process may
        // read its own windows without Screen Recording access.
        // target=import: the import window instead (#1917); target=settings: the Settings window; target=find: the find
        // bar's own panel (#1812); target=sitecontrols: the Site Control Center (#1815); target=capture: Capture over the page (#2154);
        // target=dialog: the dialog sheet that is open; target=little: the newest Little Window; target=landing: the
        // Library button a download lands on over the page; target=preview: the Library's picture preview (#2320).
        if let out = dict["windowPicture"] {
            let w = switch dict["target"] {
            case "import": main.debugImportWindow
            case "settings": settingsWindow
            case "dialog": AppDialog.presented?.window
            case "find": main.debugFindPanel
            case "sitecontrols": main.debugSiteControlsWindow
            case "capture": main.captureOverlay?.sheetHost
            case "little": littleWindows.last?.window
            case "preview": MediaPreviewController.shared.window
            case "landing": main.downloadLanding?.panel
            default: main.window
            }
            CraLog.note("window picture: \(WindowPicture.write(w, to: out))")
            return true
        }
        // importList=<label> (#1917): the import window goes to its browser step and logs the cards in order, "*" after
        // the ones that can be imported.
        if let label = dict["importList"] { CraLog.note("import list \(label): \(main.debugImportList())"); return true }
        // importPreview=pick|show|folder|bottom|read: the import window's space step and its preview of the space, then
        // "import preview <action>: step=… favorites=… rows=… tall=… room=… at=…" (ImportWindowController.debugPreview).
        if let action = dict["importPreview"] { CraLog.note("import preview \(action): \(main.debugImportPreview(action))"); return true }
        // importPrivacy=<label>: the import window goes to its privacy step and logs the width each row wants on one
        // line, and the rows that take a second one.
        if let label = dict["importPrivacy"] { CraLog.note("import privacy \(label): \(main.debugImportPrivacy())"); return true }
        // importPrivacyTick=standard|strict|sharing|read (#2694): a click on that row of the privacy step, then
        // "import privacy tick <row>: ticked=… blocking=…", the second as Settings ▸ Privacy has it.
        if let row = dict["importPrivacyTick"] {
            let ticked = main.debugImportPrivacyTick(row)
            let level = store.settings.adBlockingChoice.map { "\($0)" } ?? "off"
            CraLog.note("import privacy tick \(row): \(ticked) blocking=\(level)")
            return true
        }
        // importDefaultBrowser=show|continue|read (#1962): the onboarding's default browser step, its Continue with
        // nothing ticked that asks macOS (the press that restarted the Dock before), then
        // "import default browser <action>: step=… applying=… error=…".
        if let action = dict["importDefaultBrowser"] {
            CraLog.note("import default browser \(action): \(main.debugImportDefaultBrowserStep(action))")
            return true
        }
        // newTabRow=<label> (#788): "new tab row <label>: fill=… ink=… lifted=… hovered=…", how the sidebar's New Tab
        // row draws now (NewTabRowView.debugLook).
        if let label = dict["newTabRow"] {
            let row = ViewSnapshot.find("NewTabRowView", in: main.window) as? NewTabRowView
            CraLog.note("new tab row \(label): \(row?.debugLook ?? "none")")
            return true
        }
        // hover=TabRowView,1: that sidebar row hovered as if the pointer were on it (snapshots of
        // hover-only controls, #243) until the pointer moves or the sidebar changes. The URL pill
        // and favorite tiles take it too (#293), and the space dock's cells (#252). hoverOff leaves the view.
        // within=<View[,n]> limits the search to that view's subtree. hoverFade=<label> reports the actual layer animations.
        // rest=1 on a sidebar row: the pointer rests there, so the row keeps the hover through the rebuilds of a drag of
        // the sidebar's edge, as a pointer held still over it does.
        if let spec = dict["hover"] {
            let view: NSView?
            if let parent = dict["within"] {
                view = ViewSnapshot.find(parent, in: main.window).flatMap { ViewSnapshot.find(spec, in: main.window, within: $0) }
            } else {
                view = ViewSnapshot.find(spec, in: main.window)
            }
            let on = dict["hoverOff"] != "1"
            switch view {
            case let row as SidebarRowView: row.list?.debugHover(row, restForCard: dict["rest"] == "1")
            case let pill as SidebarURLPill: pill.debugHover(on)
            case let tile as FavoriteTileView: tile.debugHover(on)
            case let cell as SpaceCellView: (cell.superview?.superview as? SpaceDockView)?.debugHover(on ? cell : nil)
            case let button as SidebarGlyphButton: button.pointerHoverChecked(on)
            case let library as LibraryButtonView: library.pointerHoverChecked(on)
            case let header as SpaceHeaderView: header.debugHover()
            default: CraLog.note("hover: no visible \(spec)")
            }
            if let label = dict["hoverFade"] {
                func fades(_ layer: CALayer) -> [String] {
                    let current: [String] = layer.animation(forKey: SidebarHoverFade.key).map { animation in
                        let property = animation is CAAnimationGroup ? "ink" : "fill"
                        return ["\(property)=\(Int((animation.duration * 1000).rounded()))"]
                    } ?? []
                    return current + (layer.sublayers ?? []).flatMap(fades)
                }
                let result = view?.layer.map(fades)?.sorted().joined(separator: " ") ?? ""
                CraLog.note("sidebar hover fade \(label): \(result.isEmpty ? "none" : result)")
            }
            return true
        }
        // pointerOn=<text>&label=<l>: the pointer brought to the middle of the first sidebar tab row (or,
        // with tile=1, favorite tile) whose title has that text, in any space, as AppKit brings it: entered
        // and moved for every sidebar tracking area whose rect holds it, wherever the row is. Logs whether
        // that spot is in the window, what the row's list (or the tile) hovered, and whether the tip
        // controller counts the pointer as on it (tip=1). A row or tile of a space beside the shown one
        // lies under the page; it took the hover and showed its tip there by the pointer (#527).
        if let title = dict["pointerOn"], let window = main.window {
            let label = dict["label"] ?? title
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let host = main.shell.sidebarHost
            // under=downloads (#770): the pointer on the open Library downloads' first row, and the tab row under it.
            let underDownloads = dict["under"] == "downloads" ? (main.sidebarUI.downloadsTray as? DownloadsTrayView)?.debugFirstRowInWindow : nil
            let found: (any ArcTooltipTarget & NSView)? = if let at = underDownloads {
                all(host).compactMap { $0 as? TabRowView }.first { $0.window != nil && $0.convert($0.bounds, to: nil).contains(at) && !$0.isHiddenOrHasHiddenAncestor }
            } else if dict["tile"] == "1" {
                all(host).compactMap { $0 as? FavoriteTileView }.first { $0.text.contains(title) }
            } else {
                // Library ▸ Spaces has its own copy of each space's rows.
                all(host).compactMap { $0 as? TabRowView }.first { row in
                    guard row.text.contains(title) else { return false }
                    guard let inSpaces = dict["inSpaces"] else { return true }
                    return (row.list?.showsNewTab == false) == (inSpaces == "1")
                }
            }
            guard let row = found else {
                CraLog.note("pointer on \(label): no \(dict["tile"] == "1" ? "tile" : "row") \(dict["under"].map { "under \($0)" } ?? title)")
                return true
            }
            let p = underDownloads ?? row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            let inWindow = window.contentView.map { $0.bounds.contains($0.convert(p, from: nil)) } ?? false
            let time = ProcessInfo.processInfo.systemUptime
            for view in all(host) {
                // A background test copy can lack tracking areas even after layout (#527). Only prepare them
                // when the scenario ignores the real pointer, so a real hover still needs AppKit to install them.
                if HitchMonitor.background, PointerHover.ignoresPointer, view is SpaceListDocument || view is FavoriteTileView,
                   !view.trackingAreas.contains(where: { $0.owner === view }) {
                    view.updateTrackingAreas()
                }
                for area in view.trackingAreas {
                    let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                    guard view.convert(rect, to: nil).contains(p), let owner = area.owner as? NSResponder else { continue }
                    if area.options.contains(.mouseEnteredAndExited),
                       let e = NSEvent.enterExitEvent(with: .mouseEntered, location: p, modifierFlags: [], timestamp: time,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                      trackingNumber: 0, userData: nil) {
                        owner.mouseEntered(with: e)
                    }
                    if area.options.contains(.mouseMoved),
                       let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: time,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                  clickCount: 0, pressure: 0) {
                        owner.mouseMoved(with: e)
                    }
                }
            }
            let hovered: String
            switch row {
            case let r as TabRowView: hovered = r.list?.debugHoveredTitle ?? "none"
            case let t as FavoriteTileView: hovered = t.debugHovering ? t.text : "none"
            default: hovered = "none"
            }
            let tip = ArcTooltipController.ownsTip(row, at: window.convertPoint(toScreen: p))
            CraLog.note("pointer on \(label): in window=\(inWindow ? 1 : 0) hovered=\(hovered) tip=\(tip ? 1 : 0)")
            return true
        }
        // musicNotes=<label>: report visible note overlays and their offsets from tile centers.
        if let label = dict["musicNotes"] {
            var tiles: [FavoriteTileView] = [], notes: [MusicNotesView] = []
            func collect(_ v: NSView) {
                if let t = v as? FavoriteTileView { tiles.append(t) }
                if let n = v as? MusicNotesView, !n.isHiddenOrHasHiddenAncestor { notes.append(n) }
                v.subviews.forEach(collect)
            }
            main.window?.contentView.map(collect)
            func middle(_ v: NSView) -> NSPoint { v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil) }
            let places = notes.map { n -> String in
                let at = middle(n)
                guard let tile = tiles.map(middle).min(by: { hypot($0.x - at.x, $0.y - at.y) < hypot($1.x - at.x, $1.y - at.y) }) else { return "no tile" }
                return String(format: "%.1f across, %.1f up", at.x - tile.x, at.y - tile.y)
            }
            NSLog("Cra music notes %@: %d%@", label, notes.count, places.isEmpty ? "" : " (" + places.joined(separator: "; ") + ")")
            return true
        }
        // favoriteRims=<label>: the open favorite tiles' rims (colours and opacity), in grid order (#1048).
        if let label = dict["favoriteRims"] {
            let tiles = visibleFavoriteTiles()
            let rims = tiles.enumerated().compactMap { i, t in t.rimReadout.map { "tile\(i + 1) \($0)" } }
            NSLog("Cra favorite rims %@: %@", label, rims.isEmpty ? "none" : rims.joined(separator: ", "))
            return true
        }
        // favoriteSlot=<n>|none: the focused space's tiles open drop slot n, as a tab dragged over them does, or close it.
        if let slot = dict["favoriteSlot"] {
            let space = store.focusedSpaceID(window: main.windowID)
            FavoritesGridView.debugOpenSlot(space: space, slot: Int(slot))
            NSLog("Cra favorite slot %@", slot)
            return true
        }
        // favoriteLayers=<label>: each favorite tile's size and any view or layer in it at another size, in grid order.
        if let label = dict["favoriteLayers"] {
            let tiles = visibleFavoriteTiles()
            NSLog("Cra favorite layers %@: %@", label, tiles.enumerated().map { "tile\($0 + 1) \($1.debugOddFrames)" }.joined(separator: ", "))
            return true
        }
        // favoriteClear=<label>: under Glass style ▸ Clear, each open favorite tile's ring and wash, "tile1 ring=<icon|soft|none>
        // wash=<alpha|none>", in grid order (ClearGlass, TileIcon).
        if let label = dict["favoriteClear"] {
            let tiles = visibleFavoriteTiles()
            let open = tiles.enumerated().compactMap { i, t in t.debugClearSelection.map { "tile\(i + 1) \($0)" } }
            NSLog("Cra favorite clear %@: %@", label, open.isEmpty ? "none" : open.joined(separator: ", "))
            return true
        }
        // favoriteFills=<label>: the open favorite tiles' fills (colour and opacity), in grid order (#1396).
        if let label = dict["favoriteFills"] {
            let tiles = visibleFavoriteTiles()
            let fills = tiles.enumerated().compactMap { i, t in t.fillReadout.map { "tile\(i + 1) \($0)" } }
            NSLog("Cra favorite fills %@: %@", label, fills.isEmpty ? "none" : fills.joined(separator: ", "))
            return true
        }
        // favoriteShadows=<label>: the shadow each favorite tile casts, in grid order (#1237).
        if let label = dict["favoriteShadows"] {
            let tiles = visibleFavoriteTiles()
            NSLog("Cra favorite shadows %@: %@", label, tiles.enumerated().map { "tile\($0 + 1) \($1.shadowReadout)" }.joined(separator: ", "))
            return true
        }
        return false
    }

    private func visibleFavoriteTiles() -> [FavoriteTileView] {
        var tiles: [FavoriteTileView] = []
        func collect(_ view: NSView) {
            if let tile = view as? FavoriteTileView, !tile.isHiddenOrHasHiddenAncestor { tiles.append(tile) }
            view.subviews.forEach(collect)
        }
        if let root = main.window?.contentView { collect(root) }
        tiles.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        return tiles
    }
}

/// cra://debug?windowPicture= (#1919): a window as the window server shows it, written as a PNG.
@MainActor
enum WindowPicture {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// The window as the window server shows it now, animations where they are.
    static func image(_ window: NSWindow?) -> CGImage? {
        // The Swift name is marked unavailable; the window server still serves a process its own windows.
        guard let window, let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let fn = dlsym(cg, "CGWindowListCreateImage") else { return nil }
        // Just this window (kCGWindowListOptionIncludingWindow), at its best resolution without its shadow.
        return unsafeBitCast(fn, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue()
    }

    /// "<width>x<height>" in pixels, or "failed".
    static func write(_ window: NSWindow?, to path: String) -> String {
        guard let image = image(window),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return "failed" }
        return "\(image.width)x\(image.height)"
    }

    /// How much text shows in each rect (window points from its top left) of `image`: the spread between the rect's
    /// ground (its median luminance) and its strongest ink (the 3rd or 97th percentile, whichever is further), 0 to 1.
    /// An empty rect, or ground alone, reads about 0 (#1818).
    static func ink(in rects: [CGRect], of image: CGImage, window: NSWindow) -> [Double] {
        let scale = CGFloat(image.width) / max(window.frame.width, 1)
        // The bytes as drawn, in a known layout (RGBA, 8 bits each): colorAt per pixel held the main thread for 70 ms.
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                .map { $0.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return true } ?? false
        }
        guard drawn else { return rects.map { _ in 0 } }
        return rects.map { r in
            let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale).integral
                .intersection(CGRect(x: 0, y: 0, width: w, height: h))
            guard !px.isNull, px.width >= 1, px.height >= 1 else { return 0 }
            var lum: [Double] = []
            lum.reserveCapacity(Int(px.width * px.height))
            // Rows from the top, as the rects are.
            for y in Int(px.minY)..<Int(px.maxY) {
                for x in Int(px.minX)..<Int(px.maxX) {
                    let i = (y * w + x) * 4
                    lum.append((0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])) / 255)
                }
            }
            guard !lum.isEmpty else { return 0 }
            lum.sort()
            let at = { (q: Double) in lum[min(lum.count - 1, Int(q * Double(lum.count)))] }
            let ground = at(0.5)
            return max(at(0.97) - ground, ground - at(0.03))
        }
    }
}
