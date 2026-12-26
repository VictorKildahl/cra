import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

/// cra://debug, part 1 of 6 (AppDelegate.handleInternalURL runs them in order). One long case,
/// split so that an edit compiles one part, not all of AppDelegate (docs/development.md).
extension AppDelegate {
    /// True when one of its commands took the URL, false to go on to the next part.
    func debugURL1(_ u: URL, _ dict: [String: String]) -> Bool {
        if dict["findQuery"] != nil || dict["findStep"] != nil {
            main.debugFind(query: dict["findQuery"], step: dict["findStep"], quote: dict["findPurpose"] == "quote")
            return true
        }
        if let js = dict["devtoolsjs"] { main.debugRunInDevTools(js) }
        if dict["embedDump"] != nil { NSLog("%@", main.embeddedPagesDump()); return true }
        if dict["pageInsets"] != nil { CraLog.note(main.pageInsetsReadout()); return true }
        // pageView=read: where the front tab's own page view sits in its container ("fills", or how it's off);
        // pageView=<x>,<y> moves it that far first (y up), as Chromium can leave it, for #1037's scenario.
        if let v = dict["pageView"] {
            guard let id = main.browsers.visibleTabID else { CraLog.note("page view: no page"); return true }
            let xy = v.split(separator: ",").compactMap { Double($0) }
            CraLog.note(main.browsers.debugPageView(id, offset: xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil))
            return true
        }
        // pageScale=<factor> pinch-zooms the front tab's page as a trackpad does; pageScale=read:<label> logs its
        // pinch scale and zoom level (GitHub #825: ⌘0 left a pinch in place).
        if let scale = dict["pageScale"] { main.debugPageScale(scale); return true }
        if dict["windowCoverage"] != nil {
            if let w = main.window {
                let snapshot = MainWindowController.coverageSnapshot(of: w, clear: main.clearWindowsOver)
                CraLog.note("window coverage: \(snapshot.reading.summary)")
                // And its detail: frame, what is left in sight, the frames over it (#1043).
                CraLog.note("window coverage detail: \(snapshot.detail())")
            } else {
                CraLog.note(main.windowCoverageReadout())
            }
            return true
        }
        if let mode = dict["coverWindow"] { main.debugCoverWindow(mode); return true }
        if let mode = dict["missionControl"] { main.debugMissionControl(mode); return true }
        // littleDownload=<label>[&hover=1|0][&cancel=1] (#1928): the newest Little Window's download card, after the pointer
        // goes over it or off it, or its ✕ is pressed.
        if let label = dict["littleDownload"] {
            guard let w = littleWindows.last else { CraLog.note("little download \(label): no Little Window"); return true }
            if let hover = dict["hover"] { w.downloadCard.debugHover(hover == "1") }
            let pressed = dict["cancel"] == "1" ? (w.downloadCard.debugPressCancel() ? " cancel pressed" : " no cancel") : ""
            CraLog.note("little download \(label):\(pressed) \(w.downloadCard.readout(page: w.debugPageOnScreen))")
            return true
        }
        // littleBreakNextShow=hide|size: the next Little Window to come up leaves its page hidden or laid out at its
        // grow-in's start, as #848's white Little Window; littlePage=<label>: what Cra sees of the newest Little
        // Window's page (LittlePageHealth's verdict and PageProbe's line).
        if let mode = dict["littleBreakNextShow"] { LittleWindowController.debugBreakNextShow = mode; return true }
        if let label = dict["littlePage"] {
            guard let w = littleWindows.last else { CraLog.note("little page \(label): no Little Window"); return true }
            w.lookAtPage { verdict, said in
                let v: String
                switch verdict {
                case .drawing: v = "drawing"
                case .notJudged: v = "not judged"
                case .stuck(let reasons): v = "stuck (" + reasons.joined(separator: ", ") + ")"
                }
                CraLog.note("little page \(label): \(v), \(said)")
            }
            return true
        }
        // pageDrawn=<label>: whether the front tab draws in its card (#469). With tab=<address
        // fragment>, inspect that tab without bringing it to the front.
        if let label = dict["pageDrawn"] {
            let id: UUID?
            if let address = dict["tab"] {
                guard let tab = store.allTabs().first(where: { $0.tab?.url.contains(address) == true }),
                      main.browsers.runtime(for: tab.id) != nil else {
                    CraLog.note("page drawn \(label): no live tab")
                    return true
                }
                id = tab.id
            } else {
                id = main.browsers.visibleTabID
            }
            CraLog.note("page drawn \(label): \(pageDrawingReadout(for: id))")
            return true
        }
        // pageClick=<label>&x=<pt>&y=<pt>: a mouse press and release at that point of the front tab's page (top left
        // origin), handed to the page's view as AppKit hands it a click it hit-tested there, not through Chromium's
        // input as page_click goes. With Cra in the background (scenarios) the window drops a click sent to it (#1431).
        if let label = dict["pageClick"] {
            guard let input = main.browsers.visibleRuntime?.pageViews.last,
                  let page = EmbeddedPages.renderView(in: input), let window = page.window else {
                CraLog.note("page click \(label): no page")
                return true
            }
            let x = Double(dict["x"] ?? "") ?? Double(page.bounds.midX)
            let y = Double(dict["y"] ?? "") ?? Double(page.bounds.midY)
            let flipped = page.isFlipped ? y : Double(page.bounds.height) - y
            let at = page.convert(NSPoint(x: x, y: flipped), to: nil)
            guard window.contentView?.hitTest(at) === page else {
                CraLog.note("page click \(label): missed the page")
                return true
            }
            let time = ProcessInfo.processInfo.systemUptime
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: time,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                              clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                    if type == .leftMouseDown { page.mouseDown(with: e) } else { page.mouseUp(with: e) }
                }
            }
            CraLog.note("page click \(label): sent at \(Int(x)),\(Int(y)) hit=\(type(of: page))")
            return true
        }
        // pageRightClick=<label>&x=<pt>&y=<pt>: a right press at that point of the front tab's page on Safari's engine (top
        // left origin), handed to its web view as AppKit hands it one: WebKit opens the page's menu (#2209). Chromium's
        // pages take theirs through cdp=Input.dispatchMouseEvent.
        if let label = dict["pageRightClick"] {
            guard let page = (main.currentBrowser as? WebKitBrowser)?.webView, let window = page.window else {
                CraLog.note("page right click \(label): no page on Safari's engine")
                return true
            }
            let x = Double(dict["x"] ?? "") ?? Double(page.bounds.midX)
            let y = Double(dict["y"] ?? "") ?? Double(page.bounds.midY)
            let at = page.convert(NSPoint(x: x, y: page.isFlipped ? y : Double(page.bounds.height) - y), to: nil)
            if let e = NSEvent.mouseEvent(with: .rightMouseDown, location: at, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                page.rightMouseDown(with: e)
            }
            CraLog.note("page right click \(label): sent at \(Int(x)),\(Int(y))")
            return true
        }
        // pagePointer=<label>&x=<pt>&y=<pt>: the pointer moved to that point of the front tab's page on Safari's engine (top
        // left origin), handed to its web view as AppKit hands it the mouse's moves, so the page's events are the pointer's
        // own (isTrusted), as no page script's are; Input.dispatchMouseEvent is Chromium's (#1771). WebKit takes a move only
        // in the key window: "key=0" says the scenario left Cra behind. AppKit hands a move to the owner of the web view's
        // tracking area (WKMouseTrackingObserver), not to the web view: WKWebView's mouseMoved(with:) is NSResponder's, which
        // passes the move up the responder chain, so the page never saw it. "to=" names who took it, "first=" whether the
        // web view had the keyboard.
        if let label = dict["pagePointer"] {
            guard let page = (main.currentBrowser as? WebKitBrowser)?.webView, let window = page.window else {
                CraLog.note("page pointer \(label): no page on Safari's engine")
                return true
            }
            let x = Double(dict["x"] ?? "") ?? Double(page.bounds.midX)
            let y = Double(dict["y"] ?? "") ?? Double(page.bounds.midY)
            let at = page.convert(NSPoint(x: x, y: page.isFlipped ? y : Double(page.bounds.height) - y), to: nil)
            let moved = #selector(NSResponder.mouseMoved(with:))
            let tracker = (page.trackingAreas.first { $0.options.contains(.mouseMoved) }?.owner as? NSObject).flatMap { $0.responds(to: moved) ? $0 : nil }
            if let tracker, let e = NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                _ = tracker.perform(moved, with: e)
            }
            CraLog.note("page pointer \(label): moved to \(Int(x)),\(Int(y)) key=\(window.isKeyWindow ? 1 : 0)"
                        + " first=\(window.firstResponder === page ? 1 : 0) to=\(tracker.map { NSStringFromClass(type(of: $0)) } ?? "none")")
            return true
        }
        // actionState=<extension id>: what the extension set on its toolbar action, as Cra's buttons show it
        // (chrome.action.setTitle, setBadgeText; GitHub #106).
        if let id = dict["actionState"] {
            let state = ExtensionStore.shared.actions.state(extensionID: id, profile: "Default", tab: nil)
            CraLog.note("action state \(id): title=\(state.title) badge=\(state.badgeText) icon=\(state.icon == nil ? "manifest" : "set")")
            return true
        }
        if let id = dict["actionUpdates"] {
            let count = ExtensionActions.shared.actionUpdateCounts[id, default: 0]
            let state = ExtensionStore.shared.actions.state(extensionID: id, profile: "Default", tab: nil)
            CraLog.note("action updates \(id): count=\(count) title=\(state.title) badge=\(state.badgeText) icon=\(state.icon == nil ? "manifest" : "set")")
            return true
        }
        // httpsOnly=1|0: Settings ▸ Privacy's HTTPS-only switch, flipped while pages are open: Chromium takes the
        // change at once (#36: it crashed doing so once onboarding ended).
        // chromePref=<name>: the Default profile's Chrome pref as Chromium holds it now, as JSON (#625).
        // renameProfile=<name>[&profile=<id>]: Settings ▸ Profiles' rename, of Default unless an id is given (#666).
        if let name = dict["renameProfile"] {
            let id = dict["profile"].flatMap(UUID.init(uuidString:))
            store.renameProfile(id, to: name)
            CraLog.note("profile renamed: \(store.profileName(id))")
            return true
        }
        // spellCheck=on|off: Settings ▸ Profiles' "Check spelling while typing" for the current space's profile (#715).
        if let v = dict["spellCheck"] {
            let path = store.profilePath(profile: store.focusedSpace(window: main.windowID).profileID)
            if v == "on" || v == "off" { SpellCheckSetting.set(v == "on", profilePath: path) }
            CraLog.note("spell check setting: \(SpellCheckSetting.isOn(profilePath: path) ? "on" : "off")")
            return true
        }
        // darkWebsites=on|off|state: Settings ▸ Pages ▸ Dark websites (Discussion #751), then whether every page is drawn
        // dark now: the engine's plan from engine -30 on (#1529, per page), Chromium's force-dark pref before it.
        if let v = dict["darkWebsites"] {
            if v == "on" || v == "off" { store.settings.darkenWebsites = v == "on" }
            DispatchQueue.main.async { [store] in
                DarkWebsitesSetting.apply(store: store)
                let everywhere = DarkWebsitesSetting.engineSupportsAdaptiveDark
                    ? String(DarkWebsitesSetting.plan(store.settings).dark && DarkWebsitesSetting.plan(store.settings).everywhere)
                    : CraEngineRuntime.preference(DarkWebsites.pref, forProfile: nil) ?? "none"
                CraLog.note("dark websites setting: \(store.settings.darkenWebsites ? "on" : "off") pref=\(everywhere)")
            }
            return true
        }
        // keptLight=state: Dark websites' sites kept light (#1452) and the open pages that have their stylesheet, by host.
        if dict["keptLight"] != nil {
            let sites = store.settings.lightWebsiteList.map(\.host).joined(separator: ",")
            // From engine -30 the engine keeps a site light by the plan (#1529); before it, a stylesheet does.
            let plan = DarkWebsitesSetting.plan(store.settings)
            let pages = (DarkWebsitesSetting.engineSupportsAdaptiveDark
                ? (plan.dark && plan.everywhere
                    ? mainWindows.flatMap(\.browsers.openPageURLs).filter { !plan.adapts(url: $0) }.compactMap { URL(string: $0)?.host }.sorted()
                    : [])
                : mainWindows.flatMap(\.browsers.keptLightHosts)).joined(separator: ",")
            CraLog.note("kept light: sites=\(sites.isEmpty ? "none" : sites) pages=\(pages.isEmpty ? "none" : pages)")
            return true
        }
        if let name = dict["chromePref"] {
            CraLog.note("chrome pref \(name): " + (CraEngineRuntime.preference(name, forProfile: nil) ?? "none"))
            return true
        }
        if let v = dict["httpsOnly"] {
            store.settings.httpsOnly = v == "1"
            CraLog.note("https only: \(store.settings.httpsOnly ? "on" : "off")")
            return true
        }
        // homePage=<label>: the front window's home page (CraCore HomePage): shown, on what, the bar on its box, the
        // tiles. homePageEscape=1: Escape in the open bar, as the field sends it. homePageType=<text>: <text> typed
        // on the page while it has the keys. homePageTile=<host>: that tile clicked.
        if let label = dict["homePage"] {
            CraLog.note("home page \(label): \(main.debugHomePage)")
            return true
        }
        // homeSiteHover=<label> (#2110): "home site hover <label>: host@x,y=0|1 …", which of the page's sites show hover.
        if let label = dict["homeSiteHover"] {
            CraLog.note("home site hover \(label): \(main.debugHomeSiteHover)")
            return true
        }
        // commandPanelShown=<label>: whether the bar's panel is on screen, whatever the bar thinks (home-page-switch-to-
        // command-bar: it stayed over the page after a pick).
        if let label = dict["commandPanelShown"] {
            let panel = main.commandPanel
            CraLog.note("command panel shown \(label): visible=\(panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0.01 ? 1 : 0) "
                        + "attached=\(panel?.parent != nil ? 1 : 0) open=\(main.commandBar.isOpen ? 1 : 0) pageSearch=\(main.homePage.searching ? 1 : 0)")
            return true
        }
        // newTabOpens=commandBar|homePage|webPage[&address=…]: Settings ▸ General ▸ New tab opens, as its tiles set it, and
        // Web Page's address field (#2008).
        if let raw = dict["newTabOpens"], let v = NewTabOpens(rawValue: raw) {
            store.settings.newTabOpens = v
            if let address = dict["address"] { store.settings.newTabPageAddress = address }
            CraLog.note("new tab opens: \(v.rawValue)")
            return true
        }
        // clearTodayIn=<space title>: that space's Clear on its Spaces card, as the card's button runs it (#1612).
        if let title = dict["clearTodayIn"] {
            guard let sid = store.spaceOrder.first(where: { store.spaces[$0]?.title == title }) else {
                CraLog.note("clear today in \(title): no such space"); return true
            }
            main.clearToday(sid, fromSidebar: true)
            CraLog.note("clear today in \(title): pressed")
            return true
        }
        // renameSelectedTab=<title>: the selected tab named, as Rename Tab's field leaves it.
        if let title = dict["renameSelectedTab"], let id = main.selectedTabID {
            store.rename(id, to: title)
            CraLog.note("renamed selected tab: \(store.item(id)?.displayTitle ?? "?")")
            return true
        }
        // homePageLightSlow=<factor>: the page's light plays that many times slower (1 for its own speed).
        if let v = dict["homePageLightSlow"].flatMap(Double.init), v > 0 { HomePowerUp.debugSlowdown = v; return true }
        // homePageCaret=<label>: the colour the page search's caret draws in ("system" for macOS's own).
        if let label = dict["homePageCaret"] { CraLog.note("home page caret \(label): \(main.debugHomeCaret)"); return true }
        // homePageGround=<label>: the home card's dark veil with New Tab ▸ Home Page, the page's light, the card's fill.
        if let label = dict["homePageGround"] { CraLog.note("home page ground \(label): \(main.debugHomeGround)"); return true }
        // homePageCards=<label>: the cards laid out, those that can't be seen, and the row's offset from the bar's middle.
        if let label = dict["homePageCards"] {
            CraLog.note("home page cards \(label): \(main.debugHomeCards)")
            return true
        }
        // homePageDefault=<label>: the Default Browser bar at the page's foot; homePageDefaultClose=1 presses its ×.
        if let label = dict["homePageDefault"] {
            CraLog.note("home page default \(label): \(main.debugHomeDefault)")
            return true
        }
        if dict["homePageDefaultClose"] != nil { main.homeExtra(.dismissDefault); return true }
        // homePagePreview=whatsNew,ask|trialEnded: those extras shown made up, to see their look; "" for none.
        if let list = dict["homePagePreview"] {
            main.homeExtrasState.preview = Set(list.split(separator: ",").map(String.init))
            main.homeExtrasState.previewed = main.homeExtrasState.preview
            if main.homeShown { main.homePage.extrasChanged() }
            CraLog.note("home page preview: \(main.homeExtrasState.preview.sorted().joined(separator: ","))")
            return true
        }
        // homePageAddSite=<typed>[&name=<name>]: Add Website… with those typed in its fields.
        if let typed = dict["homePageAddSite"] {
            main.homeExtra(.addWebsite(url: typed, name: dict["name"] ?? ""))
            CraLog.note("home page add site \(typed): pinned=\(main.homeRow.pinned.map(\.host).joined(separator: ","))")
            return true
        }
        // homePageSites=<label> (#1920): "home page sites <label>: tiles=<hosts> own=<0|1> shared=<hosts>", the row the
        // page shows, whether the focused space has a row of its own, and the shared row (settings.json).
        if let label = dict["homePageSites"] {
            let tiles = main.homePage.sites.map(\.host).joined(separator: ",")
            let shared = store.settings.homePage.pinnedSites.map(\.host).joined(separator: ",")
            CraLog.note("home page sites \(label): tiles=\(tiles) own=\(main.focusedSpace.homeSites == nil ? 0 : 1) shared=\(shared)")
            return true
        }
        // homePageEditSite=<host>&url=<typed>[&name=<name>]: that card's Edit… saved with those typed.
        if let host = dict["homePageEditSite"] {
            guard let site = main.homePage.sites.first(where: { $0.host == host }) else { CraLog.note("home page edit \(host): no card"); return true }
            main.homeExtra(.editSite(site, url: dict["url"] ?? "", name: dict["name"] ?? ""))
            CraLog.note("home page edit \(host): tiles=\(main.homePage.sites.map { "\($0.host)=\($0.title)" }.joined(separator: ","))")
            return true
        }
        // homePageSiteMenu=<host>/<item>: that card's right-click menu item (the one starting <item>) pressed.
        if let path = dict["homePageSiteMenu"], let slash = path.firstIndex(of: "/") {
            let result = main.homePage.debugPressSiteMenu(host: String(path[..<slash]), item: String(path[path.index(after: slash)...]))
            CraLog.note("home page site menu \(path): \(result)")
            return true
        }
        // homePageMenu=<item>[/<subitem>]: the page's right-click menu item with that title pressed. homePageLook=<label>: what the
        // page shows of its switches.
        if let path = dict["homePageMenu"] {
            CraLog.note("home page menu \(path): \(main.homeShown ? main.homePage.debugPressMenu(path.components(separatedBy: "/")) : "not shown")")
            return true
        }
        // homePageBackground=<label>: the space's home page background (#1684), saved and drawn. homePageBackgroundFile=<path>:
        // Background ▸ Choose a Picture… with that file picked (Background ▸ <name> through homePageMenu=Background/<name>).
        if let label = dict["homePageBackground"] { CraLog.note("home page background \(label): \(main.debugHomeBackground)"); return true }
        if let path = dict["homePageBackgroundFile"] {
            let ok = main.useHomeBackgroundPicture(URL(fileURLWithPath: path))
            CraLog.note("home page background file: \(ok ? "copied" : "not a picture")")
            return true
        }
        if let label = dict["homePageLook"] {
            let s = main.homePage.debugSummary
            let look = ["greeting", "tip", "whatsNew", "defaultBar", "markWidth", "extrasOn", "tipText"].map { "\($0)=\(s[$0] ?? "-")" }
            CraLog.note("home page look \(label): " + look.joined(separator: " "))
            return true
        }
        if dict["homePageEscape"] != nil { main.commandBar.escape(); return true }
        // homePageScope=<label>: the scope's pill, the offered hint and the (i) in the page's search, as the ⌘T bar's.
        // homePageScroll=<points>: its list scrolled as the trackpad does (negative: down the list).
        if let label = dict["homePageScope"] { CraLog.note("home page scope \(label): \(main.homePage.debugScope)"); return true }
        if let p = dict["homePageScroll"], let points = Int32(p) { CraLog.note("home page scroll \(p): \(main.homePage.debugScroll(points))"); return true }
        if let text = dict["homePageType"] { main.homePage.onType?(text); return true }
        // homePageRemove=<text>: a click on the ✕ of the page's row whose address holds <text>, through the app's event queue.
        // &blink=1: the ✕ goes and comes back while the button is down, which ends a system button's press (#2812). &off=1:
        // let go on the row beside the ✕. &row=1: a click on the row beside it. homePageLeft=<label>: how many visited pages
        // the list holds, and whether the page is still shown.
        if let label = dict["homePageLeft"] {
            let n = main.commandBar.result.items.filter { if case .history = $0.kind { true } else { false } }.count
            CraLog.note("home page left \(label): \(n) shown=\(main.homeShown ? 1 : 0)"); return true
        }
        if let text = dict["homePageRemove"] {
            guard let mark = main.homePage.debugRemove(text), let window = mark.window else {
                CraLog.note("home page remove \(text): no ✕"); return true
            }
            let center = mark.convert(NSPoint(x: mark.bounds.midX, y: mark.bounds.midY), to: nil)
            let beside = NSPoint(x: center.x - 200, y: center.y), point = dict["row"] == "1" ? beside : center
            CraLog.note("home page remove \(text): pressed")
            TestGesture.button(.leftMouseDown, at: point, in: window)
            if dict["blink"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { mark.isHidden = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { mark.isHidden = false }
            }
            let up = dict["off"] == "1" ? beside : point
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { TestGesture.button(.leftMouseUp, at: up, in: window) }
            return true
        }
        // newTabPaste=<text>: ⌘T, then <text> pasted where the keys are in the same turn, as a ⌘V pressed right after it is
        // handled when Cra is busy. Logs what had the keys and how long ⌘T took to come back.
        if let text = dict["newTabPaste"] {
            let began = CACurrentMediaTime()
            main.openCommandBar(.newTab)
            let ms = Int(((CACurrentMediaTime() - began) * 1000).rounded())
            let holder = main.openCommandPanel?.isVisible == true ? main.openCommandPanel : main.window
            let editor = holder?.firstResponder as? NSTextView
            editor?.insertText(text, replacementRange: editor?.selectedRange() ?? NSRange(location: 0, length: 0))
            CraLog.note("new tab paste \(text): keys=\(editor?.isFieldEditor == true ? "field" : "none") after \(ms) ms")
            return true
        }
        if let host = dict["homePageTile"] {
            guard let site = main.homePage.sites.first(where: { $0.host == host }) else { CraLog.note("home page tile \(host): none"); return true }
            main.openHomeSite(site, modifiers: dict["command"] == "1" ? .command : [])
            return true
        }
        // toolbar=out|in|sample|at:x,y|state: the floating toolbar (Settings ▸ Design ▸ Pages), and where it is.
        if let toggle = dict["toolbarSidebarToggle"] {
            if toggle == "settling" { main.debugSettleLibraryClosed() }
            let bar = main.shell.paneCards.first?.toolbarHost as? PaneToolbarView
            CraLog.note("toolbar sidebar toggle: \(bar?.debugPressSidebarToggle() == true ? "pressed" : "missing")")
            return true
        }
        if let command = dict["toolbar"] { CraLog.note(main.shell.debugToolbar(command)); return true }
        // windowCorners=<tl>,<tr>,<bl>,<br>|off (#2275): macOS 27's corners one by one for a window by a rounded screen
        // corner, stood in on any macOS; off gives the window its own back.
        if let v = dict["windowCorners"] {
            let n = v.split(separator: ",").compactMap { Double($0) }.map { min(max($0, 0), 100) }
            main.shell.debugWindowCorners = n.count == 4 ? WindowCorners(topLeft: n[0], topRight: n[1], bottomLeft: n[2], bottomRight: n[3]) : nil
            CraLog.note("window corners: \(n.count == 4 ? v : "own")")
            return true
        }
        // toolbarColor=<label>: the colour the first pane's bar is painted in (#629).
        if let label = dict["toolbarColor"] { CraLog.note(main.shell.toolbarColorReadout(label)); return true }
        if let label = dict["toolbarHover"] { CraLog.note(main.shell.toolbarHoverReadout(label)); return true }
        if let label = dict["toolbarItems"] { CraLog.note(main.shell.toolbarItemsReadout(label)); return true }
        if let label = dict["toolbarSiteControls"] { CraLog.note(main.shell.toolbarSiteControlsReadout(label)); return true }
        // findBar=<label>[&window=<n>]: that browser window's find bar (debugWindow), else the one in use's.
        if let label = dict["findBar"] { CraLog.note(debugWindow(dict).debugFindBar(label)); return true }
        // findBarPlace=<label>: the find bar over or under the Peek in front, whether its own window
        // shows, and who has the window's keyboard.
        if let label = dict["findBarPlace"] { CraLog.note(debugWindow(dict).debugFindBarPlace(label)); return true }
        // overlaysDrawn=<label> (#1927): "overlays drawn <label>: command=<…> find=<…> folder=<…> windows=<n>", where each
        // overlay of the window is (drawn: in the browser window, window: a window of its own on screen, hidden), and
        // how many overlay panels of Cra's are windows on screen.
        if let label = dict["overlaysDrawn"] {
            let main = debugWindow(dict)
            func state(_ p: InWindowPanel?) -> String {
                guard let p, p.isVisible else { return "hidden" }
                return p.hosted ? "drawn" : "window"
            }
            let folder = FolderPreviewController.shared.preview?.window.flatMap { _ in FolderPreviewController.shared.preview?.inWindowPanel
                ?? FolderPreviewController.shared.preview?.window as? InWindowPanel }
            let onScreen = Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { $0[kCGWindowNumber as String] as? Int })
            // The find bar is drawn by its own host (PeekInWindowHost, #2137), not as an InWindowPanel.
            let find = main.findPanel.map { p in !p.isVisible ? "hidden" : p.inWindowHost != nil ? "drawn" : "window" } ?? "hidden"
            let windows = NSApp.windows.filter { ($0 is InWindowPanel || $0 is FindBarPanel) && onScreen.contains($0.windowNumber) }.count
            CraLog.note("overlays drawn \(label): command=\(state(main.commandPanel)) find=\(find) "
                + "folder=\(state(folder)) windows=\(windows)")
            return true
        }
        // overlaysLeft=<label> (#2372): "overlays left <label>: shown=<n> orphaned=<n>", the overlays drawn in the browser
        // window now, and how many of them have no panel any more, which nothing can hide.
        if let label = dict["overlaysLeft"] {
            let shown = debugWindow(dict).window?.contentView?.subviews.compactMap { $0 as? InWindowPanelHost }.filter { !$0.isHidden } ?? []
            CraLog.note("overlays left \(label): shown=\(shown.count) orphaned=\(shown.filter { $0.panel == nil }.count)")
            return true
        }
        // overlayGround=<label> (#2286): "overlay ground <label>: command=<…> folder=<…>", what each open overlay's material
        // blurs: "within" the browser window (the page under it), "behind" its window, or "hidden" while it is closed.
        if let label = dict["overlayGround"] {
            let main = debugWindow(dict)
            let command = main.commandPanel.isVisible ? main.commandHost.debugGround : "hidden"
            let folder = FolderPreviewController.shared.preview.flatMap { $0.window == nil ? nil : $0.debugGround } ?? "hidden"
            CraLog.note("overlay ground \(label): command=\(command) folder=\(folder)")
            return true
        }
        // overlaysOverPeek=<label> (#1927, #2137): "overlays over peek <label>: peek=<drawn|window|none> command=<…> above=<0|1>
        // keys=<bar|card|other>": whether the Peek in front is drawn in the window, the ⌘T bar is drawn over its card there,
        // and which of them has the window's keyboard.
        if let label = dict["overlaysOverPeek"] {
            let main = debugWindow(dict)
            let front = main.peeks.first { !$0.isParked && $0.window?.isVisible == true }
            let card = (front?.window as? LittleWindow)?.host
            let peek = front == nil ? "none" : card != nil ? "drawn" : "window"
            let bar = main.commandPanel
            let command = bar.map { !$0.isVisible ? "hidden" : $0.hosted ? "drawn" : "window" } ?? "hidden"
            let above = command == "drawn" && bar?.host.flatMap { b in card.map { c in
                b.superview != nil && b.superview === c.superview && (b.layer?.zPosition ?? 0) > (c.layer?.zPosition ?? 0) } } == true
            let responder = main.window?.firstResponder as? NSView
            let keys = bar?.host.map { responder?.isDescendant(of: $0) == true } == true ? "bar"
                : card.map { responder?.isDescendant(of: $0) == true } == true ? "card" : "other"
            CraLog.note("overlays over peek \(label): peek=\(peek) command=\(command) above=\(above ? 1 : 0) keys=\(keys)")
            return true
        }
        // findBarHit=<label>&dx=<pt>&dy=<pt>[&press=1]: what a click that far from the ✕'s centre (y down) hits in the bar,
        // pressed if press=1. findBarHover=<previous|next|close|none>: that button as the pointer over it shows it.
        if let label = dict["findBarHit"] {
            let dx = CGFloat(Double(dict["dx"] ?? "") ?? 0), dy = CGFloat(Double(dict["dy"] ?? "") ?? 0)
            CraLog.note(debugWindow(dict).debugFindBarHit(label, dx: dx, dy: dy, press: dict["press"] == "1"))
            return true
        }
        if let name = dict["findBarHover"] { debugWindow(dict).debugFindBarHover(name); return true }
        // findBarParts=<label>: what the bar shows after its field (nothing, notFound, count=1/27), its arrows' centres,
        // the ✕'s, the empty field's text, border, shadow and the field's caret (location+length).
        if let label = dict["findBarParts"] { CraLog.note(debugWindow(dict).debugFindBarParts(label)); return true }
        // findBarLook=<label>: the bar's shadow (its panel's or its layer's), its window's pixel just inside the bottom
        // leading corner (AA 00: nothing drawn outside the card) and the ↑ arrow's box (#1812).
        if let label = dict["findBarLook"] { CraLog.note(debugWindow(dict).debugFindBarLook(label)); return true }
        // chromiumDialogs=1: the Chromium dialogs showing and where (#349); chromiumDialogs=<button>: that
        // read, then the button with that title pressed (#484).
        // chromiumDialogMove=x,y: the dialog showing moved there, as Chromium moved one off every screen on
        // Nightly's runner (its main display at the top left, Cra's window on the display below).
        if let p = dict["chromiumDialogMove"]?.split(separator: ",").compactMap({ Double($0) }), p.count == 2 {
            CraLog.note(ChromiumDialogs.move(to: NSPoint(x: p[0], y: p[1])))
            return true
        }
        // chromiumDialogBubble=1: one of Chromium's windows shown as a dialog, then as a toolbar bubble, then moved
        // (crash-chromium-dialog-bubble-ping-pong): "Chromium dialog bubble: depth=<n> framed=<0|1> bubble=<0|1>".
        if dict["chromiumDialogBubble"] == "1" {
            ChromiumDialogs.debugDialogTurnsBubble { CraLog.note($0) }
            return true
        }
        if let button = dict["chromiumDialogs"] {
            CraLog.note(ChromiumDialogs.readout())
            if button != "1" { CraLog.note(ChromiumDialogs.press(button)) }
            return true
        }
        // pageDialogs=<label>[&target=little][&fill=<a,b>][&press=<button>]: the windows Chromium shows for pages
        // (dialogs, bubbles, popups), where they sit against the page and what they say (PageDialogs).
        if let label = dict["pageDialogs"] {
            let little = dict["target"] == "little" ? littleWindows.last : nil
            let browser = little?.browser ?? main.currentBrowser
            CraLog.note(PageDialogs.readout(label, page: browser?.containerView, window: little?.window ?? main.window,
                                            press: dict["press"], fill: dict["fill"].map { $0.components(separatedBy: ",") }))
            return true
        }
        // tabSharing=<label>[&hover=<part of a tab's URL>[&press=1]]: what calls share and Arc's marks for it
        // (TabSharing). hover hovers that tab's row as the pointer would; press clicks the "Share this tab instead"
        // it shows.
        // recordingDot=<label>: each shown tab row's recording dot (RecordingDot), by the tab's URL.
        if let label = dict["recordingDot"] {
            CraLog.note("recording dot \(label): " + main.recordingDotReadout()); return true
        }
        // pageMarks=<label>: "page marks <label>: main0 capturing=<url>,… audible=<url>,… sound=<url>,… | main1 …", the
        // tabs each browser window's sidebar (oldest first) holds as using the camera or microphone (the recording
        // dot), audible (the speaker) and playing sound (a favorite's notes), by their page's address.
        if let label = dict["pageMarks"] {
            func urls(_ ids: Set<UUID>) -> String {
                ids.map { runtime(for: $0)?.browser.currentURL ?? $0.uuidString }.sorted().joined(separator: ",")
            }
            let windows = mainWindows.enumerated().map { i, w in
                "main\(i) capturing=\(urls(w.sidebarUI.capturingTabIDs)) audible=\(urls(w.sidebarUI.audibleTabIDs))"
                    + " sound=\(urls(w.sidebarUI.soundPlayingTabIDs))"
            }
            CraLog.note("page marks \(label): " + windows.joined(separator: " | "))
            return true
        }
        if let label = dict["rowTitle"], let part = dict["row"] { CraLog.note(main.rowTitleReadout(label, row: part)); return true }
        if let label = dict["fadedRows"] { CraLog.note(main.fadedRowsReadout(label)); return true }
        if let label = dict["fadedFavorites"] { CraLog.note(main.fadedFavoritesReadout(label)); return true }
        if let label = dict["fadedFolders"] { CraLog.note(main.fadedFoldersReadout(label)); return true }
        if let label = dict["fadedSplits"] { CraLog.note(main.fadedSplitsReadout(label)); return true }
        // rowCloses=<label>: "row closes <label>: <address> minus "Close and Keep Pinned" | …", the button under the pointer
        // at each shown tab row's end (SidebarClose: minus keeps a pinned tab, xmark archives).
        if let label = dict["rowCloses"] { CraLog.note(main.rowClosesReadout(label)); return true }
        // rowAgentMark=<label>&row=<text in its address>: the ring or tint on an agent tab's row (Mark in the sidebar).
        if let label = dict["rowAgentMark"], let part = dict["row"] { CraLog.note(main.rowAgentMarkReadout(label, row: part)); return true }
        // containers=<label>: the tab containers there are, whether the list is the person's own (saved in sidebar.json)
        // and how many have a Chromium folder Cra keeps settings in (#1535; on from the start, Victor 14 Dec 2026).
        if let label = dict["containers"] {
            let folders = store.chromiumFolders.filter { $0.hasPrefix("Container ") }.count
            // A profile's container shows as <name>@<profile> (#2012).
            let names = store.tabContainers.map { c in c.profileID == nil ? c.name : "\(c.name)@\(store.profileName(c.profileID))" }
            CraLog.note("containers \(label): \(names.joined(separator: ",")) saved=\(store.document.tabContainers == nil ? 0 : 1) folders=\(folders)")
            return true
        }
        // tabContainersEnabled=0|1: Settings ▸ Containers ▸ Use tab containers, off or on (#2047).
        if let v = dict["tabContainersEnabled"] { store.settings.tabContainersEnabled = v == "1"; return true }
        // containerSpaces=<label>: each space in order, its profile, whether it offers containers and how many of its tabs are
        // in one (Discussion #1749; each profile's own since #2012).
        if let label = dict["containerSpaces"] {
            let rows = store.orderedSpaces.map { s in
                "\(s.title) profile=\(store.profileName(s.profileID)) offers=\(store.offersContainers(space: s.id) ? 1 : 0) "
                    + "containerTabs=\(store.allContainerTabs(inSpace: s.id).count)"
            }
            CraLog.note("container spaces \(label): \(rows.joined(separator: " | "))")
            return true
        }
        // spaceProfile=<profile name, made when there is none, or Default>[&space=<title>]: the window's space (or that one)
        // moves to the profile, as its menu's profile picker does.
        if let name = dict["spaceProfile"] {
            let sid = dict["space"].flatMap { t in store.orderedSpaces.first { $0.title == t }?.id } ?? main.focusedSpaceID
            let profile = name == "Default" ? nil : (store.profiles.first { $0.name == name } ?? store.createProfile(name: name)).id
            store.setProfile(profile, forSpace: sid)
            CraLog.note("space profile \(store.space(sid)?.title ?? "?"): \(store.profileName(store.space(sid)?.profileID))")
            return true
        }
        // spaceContainer=<container name>|none|?[&space=<title>]: the window's space (or that one) gets that default container,
        // as its menu's Default Container ▸ does, then "space container <title>: <name>|none" (Discussion #1749).
        if let name = dict["spaceContainer"] {
            let sid = dict["space"].flatMap { t in store.orderedSpaces.first { $0.title == t }?.id } ?? main.focusedSpaceID
            if name != "?" { store.setDefaultContainer(store.tabContainers.first { $0.name == name }?.id, forSpace: sid) }
            let s = store.space(sid)
            let current = SpaceContainerRule.defaultContainer(s?.defaultContainerID, spaceProfile: s?.profileID,
                                                             incognito: store.isIncognito(space: sid), in: store.tabContainers,
                                                             enabled: store.settings.tabContainersEnabled)
            CraLog.note("space container \(s?.title ?? "?"): \(store.container(current)?.name ?? "none")")
            return true
        }
        // addContainer=<name>&profile=<profile name>|Default: Settings ▸ Containers ▸ Add Container under that profile (#2012).
        if let name = dict["addContainer"] {
            let profile = dict["profile"].flatMap { n in store.profiles.first { $0.name == n } }
            let c = store.addContainer(name: name, color: .purple, profileID: profile?.id)
            CraLog.note("add container: \(c.name) profile=\(store.profileName(c.profileID))")
            return true
        }
        // clearContainerData=<container name>: Settings ▸ Containers ▸ Clear Data… for it (#1535).
        if let name = dict["clearContainerData"] {
            guard let c = store.tabContainers.first(where: { $0.name == name }) else { CraLog.note("clear container data: no \(name)"); return true }
            openContainerClearData(c.id)
            CraLog.note("clear container data: \(name)")
            return true
        }
        // clearProfileData=<profile name>|Default: Settings ▸ Profiles ▸ Clear Browsing Data for it.
        if let name = dict["clearProfileData"] {
            let profile = store.profiles.first { $0.name == name }
            guard profile != nil || name == "Default" else { CraLog.note("clear profile data: no \(name)"); return true }
            openProfilePage(BrowsingDataClear.pageURL, profileID: profile?.id).showWindow(nil)
            CraLog.note("clear profile data: \(name)")
            return true
        }
        // rowContainer=<label>&row=<text in its address>[&move=<container name>|none]: its tab container (#1535).
        if let label = dict["rowContainer"], let part = dict["row"] {
            CraLog.note(main.rowContainerReadout(label, row: part, move: dict["move"]))
            return true
        }
        if let label = dict["rowControls"], let part = dict["row"] {
            main.rowControlsReadout(label, row: part, hover: dict["hover"] == "1") { CraLog.note($0) }
            return true
        }
        if let label = dict["tabSharing"] {
            main.tabSharingReadout(label, hover: dict["hover"], press: dict["press"] == "1") { CraLog.note($0) }
            return true
        }
        if let label = dict["switcherWindows"] {
            CraLog.note(SwitcherWindows.readout(label, main: main.window, little: littleWindows.compactMap(\.window))); return true
        }
        // windowsMenu=<label>: the Window menu's window rows, which the Dock icon's menu lists too.
        if let label = dict["windowsMenu"] {
            CraLog.note(WindowsMenuRows.readout(label, main: main.window, little: littleWindows.compactMap(\.window))); return true
        }
        if let label = dict["windowManagers"] {
            CraLog.note(WindowManagers.readout(label, main: main.window, little: littleWindows.compactMap(\.window))); return true
        }
        // pageHostEdges=<label> (#1711): where the engine's never-seen page windows ride on Cra's windows, and whether
        // they leave those windows' resize edges free (PageHostWindows.edgesReadout).
        if let label = dict["pageHostEdges"] { CraLog.note(PageHostWindows.edgesReadout(label)); return true }
        if let g = dict["screenshotPick"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2 {
            let little = dict["target"] == "little"
            let window = little ? littleWindows.last?.window : main.window
            CraLog.note(ScreenshotPick.readout(of: window, named: little ? "little window" : "main window", at: CGPoint(x: g[0], y: g[1]))); return true
        }
        // Tests that leave the pointer alone: scroll=dy,steps,x,y scrolls the scroll view at a
        // point of the main window (from its top left); swipe=dx,steps plays a space swipe.
        if let g = dict["scroll"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 4, let w = main.window {
            TestGesture.scroll(by: g[0], steps: Int(g[1]), at: NSPoint(x: g[2], y: w.frame.height - g[3]), in: w)
            return true
        }
        // menuAt=x,y (&button=right): the menu a click there opens, e.g. the ⌄ or a row's (#89);
        // target=little: in the newest Little Window (its profile chip, #172).
        if let g = dict["menuAt"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2,
           let w = dict["target"] == "little" ? littleWindows.last?.window : main.window {
            TestGesture.openMenu(at: NSPoint(x: g[0], y: w.frame.height - g[1]), in: w, right: dict["button"] == "right")
            return true
        }
        // contextMenu=<label>&at=x,y[&pick=<row>]: the rows of the menu a right-click there gets, without showing it
        // ("(off)": can't be picked), then that row picked as a click on it does (#2646).
        if let label = dict["contextMenu"], let g = dict["at"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2,
           let w = main.window {
            let menu = TestGesture.contextMenu(at: NSPoint(x: g[0], y: w.frame.height - g[1]), in: w)
            menu?.update()
            let rows = menu?.items.map { $0.isSeparatorItem ? "──" : $0.title + ($0.isEnabled ? "" : " (off)") }
            CraLog.note("context menu \(label): \(rows?.joined(separator: "|") ?? "none")")
            if let title = dict["pick"] {
                let i = menu?.items.firstIndex { $0.title == title && $0.isEnabled }
                CraLog.note("context menu pick \(label): \(i == nil ? "no such row" : title)")
                if let i { menu?.performActionForItem(at: i) }
            }
            return true
        }
        // hitAt=x,y: the view a press there lands on, as the window's hit test finds it, and its superviews
        // (the toolbar's ← over where the hidden traffic lights were, #449). move=1: each says whether
        // a press on it may move the window (mouseDownCanMoveWindow, "+" or "-", #547).
        if let g = dict["hitAt"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2, let w = main.window,
           let root = w.contentView?.superview {
            var chain: [String] = []
            var v = root.hitTest(root.superview?.convert(NSPoint(x: g[0], y: w.frame.height - g[1]), from: nil)
                ?? NSPoint(x: g[0], y: w.frame.height - g[1]))
            while let c = v, chain.count < 12 {
                chain.append(String(describing: type(of: c)) + (dict["move"] == "1" ? (c.mouseDownCanMoveWindow ? "+" : "-") : ""))
                v = c.superview
            }
            CraLog.note("hit at \(Int(g[0])),\(Int(g[1])): \(chain.isEmpty ? "nothing" : chain.joined(separator: " < "))")
            return true
        }
        // cursorAt=x,y: AppKit's cursor update for the pointer there, sent to the view the window's hit test finds, as its
        // tracking does. It goes up the responder chain; the line says it came back (crash-window-button-cursor-loop).
        if let g = dict["cursorAt"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2, let w = main.window {
            let p = NSPoint(x: g[0], y: w.frame.height - g[1])
            if let root = w.contentView?.superview, let hit = root.hitTest(root.superview?.convert(p, from: nil) ?? p),
               let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
                hit.cursorUpdate(with: event)
                CraLog.note("cursor at \(Int(g[0])),\(Int(g[1])): \(type(of: hit)) done")
            }
            return true
        }
        // clickToast=1: a click on the toast up now, through the event queue as the pointer's (#543).
        if dict["clickToast"] == "1" { main.clickToastForTest(); return true }
        // stickyToast=<text>&toastAction=<title>: a toast that stays until its ✕, with that button (default OK).
        if let text = dict["stickyToast"] { main.showStickyToastForTest(text, action: dict["toastAction"] ?? "OK"); return true }
        // toastButtons=<label>: the toast's buttons, "Edit the shortcut ↗" for the accessory under it (#1512), or "none".
        // toastPress=<title>: presses that button as a click would.
        if let label = dict["toastButtons"] {
            CraLog.note("toast buttons \(label): \(main.toast.isShown && !main.toast.debugButtons.isEmpty ? main.toast.debugButtons : "none")")
            return true
        }
        // toastSwipe=<way>&points=<n>: two fingers go that way (right, left, up, down) over the front window's toast, as a
        // trackpad's scroll events (#1966); toastShown says whether it went.
        if let way = dict["toastSwipe"] {
            main.toast.debugSwipe(way, points: dict["points"].flatMap { Double($0) }.map { CGFloat($0) } ?? 40)
            CraLog.note("toast swipe \(way): \(main.toast.isShown ? "up" : "gone")")
            return true
        }
        // onePasswordHint=<app> (#2817): 1Password's extension comes in, with its app on the Mac (1) or not (0), told=1 when
        // Cra has said it before: "1Password hint shown" or "1Password hint: not shown".
        if let app = dict["onePasswordHint"] { debugOnePasswordHint(app: app == "1", told: dict["told"] == "1"); return true }
        if let title = dict["toastPress"] { CraLog.note("toast press \(title): \(main.toast.debugPress(title) ? 1 : 0)"); return true }
        // toastShown=<label>: whether a toast is up in the front window (#543: a click leaves it up): "yes" or "no",
        // then, when up, a second line with its words ("yes '110%'", #856). Two lines, so both `yes$` and the words match.
        if let label = dict["toastShown"] {
            guard main.toastIsShown else { CraLog.note("toast shown \(label): no"); return true }
            CraLog.note("toast shown \(label): yes")
            CraLog.note("toast shown \(label): yes '\(main.toastText)'")
            return true
        }
        // toastFrame=<label>: whether the toast up in the front window lies inside the window's frame, both on the
        // screen ("inside" or "outside"), then the toast's frame from the window's bottom left and the window's size.
        // resizeFirst=<w>x<h>: the window takes that size first, and what follows a resize runs in the same turn, before
        // AppKit's next layout pass (MainWindowController.followResize), as it does when a page's work comes first.
        if let label = dict["toastFrame"] {
            if let size = dict["resizeFirst"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2, let w = main.window {
                w.setFrame(NSRect(x: w.frame.minX, y: w.frame.maxY - size[1], width: size[0], height: size[1]), display: false)
                main.followResize()
            }
            guard main.toastIsShown, let w = main.window?.frame else { CraLog.note("toast frame \(label): no toast"); return true }
            let inside = w.contains(main.toastFrame), t = main.toastFrame.offsetBy(dx: -w.minX, dy: -w.minY)
            CraLog.note("toast frame \(label): \(inside ? "inside" : "outside") the window, the toast at \(Int(t.minX)),\(Int(t.minY)) "
                        + "\(Int(t.width))x\(Int(t.height)) in \(Int(w.width))x\(Int(w.height))")
            return true
        }
        // dragAt=x,y&by=dx,dy: a press there moved by dx,dy (down is +) and released, through the event
        // queue as clickAt's click (#547); target=floating as for clickAt.
        if let g = dict["dragAt"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2,
           let d = dict["by"]?.split(separator: ",").compactMap({ Double($0) }), d.count == 2,
           let w = dict["target"] == "floating" ? main.floatingSidebar?.contentRoot?.window : main.window {
            TestGesture.drag(from: NSPoint(x: g[0], y: w.frame.height - g[1]), by: NSPoint(x: d[0], y: -d[1]), in: w)
            return true
        }
        // clickAt=x,y: a click there through the event queue, as the pointer's would go (#195);
        // target=little as for menuAt. button=back|forward: that mouse button released there,
        // handed to what the window's otherMouseUp monitor runs (#233); AppKit can't make a
        // window's event with button 3 or 4.
        // target=floating: the sidebar sliding out at the edge, in its own panel (#424).
        if let g = dict["clickAt"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2,
           let w = dict["target"] == "little" ? littleWindows.last?.window
                : dict["target"] == "floating" ? main.floatingSidebar?.contentRoot?.window
                : dict["target"] == "historyMenu" ? main.backForwardMenu.content?.window : main.window {
            // A Peek drawn in the browser window (PeekInWindow.swift) is clicked there, at the same point of its card.
            let inCard = NSPoint(x: g[0], y: w.frame.height - g[1]), card = w, w = w.drawnIn
            let point = w === card ? inCard : w.convertPoint(fromScreen: NSPoint(x: card.frame.minX + inCard.x, y: card.frame.minY + inCard.y))
            // sideButton=back|forward, swipe=1: that button, or the swipe Logi Options+ posts for it, through the event queue.
            if let b = dict["sideButton"] {
                TestGesture.sideButton(back: b == "back", swipe: dict["swipe"] == "1", at: point, in: w)
                CraLog.note("side button \(b) at \(Int(g[0])),\(Int(g[1])): sent as \(dict["swipe"] == "1" ? "a swipe" : "a button")")
                return true
            }
            if let b = dict["button"], let button = ["back": MouseButtonSpaceSwitch.back, "forward": MouseButtonSpaceSwitch.forward][b] {
                let taken = TestGesture.otherMouseUp(at: point, in: w).map { main.mouseButtonSwitchesSpace(button, $0) } ?? false
                CraLog.note("mouse \(b) at \(Int(g[0])),\(Int(g[1])): \(taken ? "switched space" : "passed on")")
                return true
            }
            // button=middle: a middle click through the event queue, which the window's monitors see as
            // they see the mouse's: on a page it closes nothing, on a sidebar row it closes the tab (#208).
            if dict["button"] == "middle" {
                let under = NSEvent.mouseEvent(with: .otherMouseUp, location: point, modifierFlags: [], timestamp: 0,
                                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
                    .flatMap(SpaceListView.tabID(under:)).flatMap { store.item($0)?.displayTitle }
                CraLog.note("middle click at \(Int(g[0])),\(Int(g[1])): \(under.map { "tab row \($0)" } ?? "no tab row")")
                // probe=1: only what is under the point, no click.
                if dict["probe"] != "1" { TestGesture.middleClick(at: point, in: w) }
                return true
            }
            // clicks=2: a double-click there (a favorite's Back to Pinned Page, #264); mods=<modifier
            // bits>: keys held through it (524288, Option: a link opens in Split View, #298);
            // button=right: a right-click (Back's history menu, #416). target=historyMenu: in that menu's window.
            TestGesture.click(at: point, in: w, clicks: dict["clicks"].flatMap(Int.init) ?? 1,
                              modifiers: NSEvent.ModifierFlags(rawValue: dict["mods"].flatMap(UInt.init) ?? 0),
                              right: dict["button"] == "right",
                              // gap=<ms>: that long between a double-click's presses (#1087).
                              gap: (dict["gap"].flatMap(Double.init) ?? 0) / 1000)
            return true
        }
        if let st = dict["status"] { main.browserManager(statusMessage: st, tabID: nil); return true }
        // statusSweep=<label>&links=<n>&step=<ms> (#1811): the pointer crossing n links one step apart, off each half a step
        // before the next, the last one left under it; 600 ms after, "Cra link preview sweep <label>: appeared=<n> hid=<n>
        // shown=yes|no", how often the preview came on screen and went during the sweep and whether it shows now.
        if let label = dict["statusSweep"] {
            let links = dict["links"].flatMap(Int.init) ?? 6, step = Double(dict["step"].flatMap(Int.init) ?? 40) / 1000
            let target = main!
            target.statusBubble?.resetCounts()
            for i in 0..<links {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * step) {
                    target.browserManager(statusMessage: "https://example.com/sweep/\(i + 1)", tabID: nil)
                }
                guard i < links - 1 else { continue }
                DispatchQueue.main.asyncAfter(deadline: .now() + (Double(i) + 0.5) * step) {
                    target.browserManager(statusMessage: "", tabID: nil)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(links) * step + 0.6) {
                CraLog.note(target.statusBubble?.sweepReadout(label) ?? "Cra link preview sweep \(label): none")
            }
            return true
        }
        // linkPreview=<label>: what the link preview over the page shows (#689). linkPreviewKeys=<modifier
        // bits>: keys pressed or let go, as a flagsChanged event through the app's event queue. With target=little, the
        // newest Little Window's or Peek's preview and window (#1771). linkPreviewPlace=<label>: which pane's page the
        // preview sits on (#1771); with target=little, whether it sits at that window's page's bottom left.
        let little = dict["target"] == "little"
        if let label = dict["linkPreview"] {
            let preview = little ? littleWindows.last?.linkPreview.view : main.statusBubble
            CraLog.note(preview?.readout(label) ?? "Cra link preview \(label): none")
            return true
        }
        // linkPreviewSize=<label>: whether the preview shows the whole address yet, whether it cuts the text short, and its
        // capsule's width (LinkPreviewExpansion); target=little as above.
        if let label = dict["linkPreviewSize"] {
            let preview = little ? littleWindows.last?.linkPreview.view : main.statusBubble
            CraLog.note(preview?.sizeReadout(label) ?? "Cra link preview size \(label): none")
            return true
        }
        if let label = dict["linkPreviewPlace"] {
            CraLog.note(little ? littleWindows.last?.linkPreview.placeReadout(label) ?? "Cra link preview place \(label): none"
                               : main.linkPreviewPlaceReadout(label))
            return true
        }
        if let bits = dict["linkPreviewKeys"].flatMap(UInt.init), let w = little ? littleWindows.last?.window : main.window {
            TestGesture.flags(NSEvent.ModifierFlags(rawValue: bits), in: w)
            return true
        }
        // key=<characters>,<key code>,<modifier bits>: a key press as a layout reports it
        // (Turkish Q's ⌘- is "-",24,1048576), through the app's event queue (#212); the
        // characters are percent-encoded. zoomLevel logs the page's zoom. page=1 (devtools=1: its DevTools'): straight to the
        // current page, as the keyboard reaches a page that has it (a background copy has no key window);
        // with target=little, the newest Little Window's or Peek's page (#402). pressedAgo=<seconds>: a page=1 press that
        // took that long to come (#2366).
        // appKey=<keyCode>: a key-down with no characters through the application's sendEvent:, the way a real key
        // comes in, to whatever has the keyboard (key=… goes to a window directly). #794: Eisu (102) and Kana (104).
        if let code = dict["appKey"].flatMap(UInt16.init), let w = NSApp.keyWindow {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                        isARepeat: false, keyCode: code) {
                CraLog.note("app key \(code) to \(String(describing: type(of: w.firstResponder ?? w)))")
                NSApp.sendEvent(e)
            }
            return true
        }
        // keyboardLayout=<input source id>: shortcuts match keys as on that layout (Hebrew types "א" on the T key, #2135);
        // empty: the Mac's own again.
        if let id = dict["keyboardLayout"] {
            KeyboardLayoutCharacters.testLayout = id.isEmpty ? nil : id
            CraLog.note("keyboard layout: \(id.isEmpty ? "the Mac's" : id), types t: \(KeyboardLayoutCharacters.types("t") ? 1 : 0)")
            return true
        }
        if let k = dict["key"]?.split(separator: ",", omittingEmptySubsequences: false), k.count == 3,
           let code = UInt16(k[1]), let mods = UInt(k[2]), let w = main.window {
            let flags = NSEvent.ModifierFlags(rawValue: mods)
            if dict["page"] == "1" {
                let little = dict["target"] == "little" ? littleWindows.last : nil
                guard let page = little != nil ? little?.browser : main.currentBrowser else { NSLog("Cra TestGesture: no page"); return true }
                // target=videoSpace: the page is full screen in its own Space (MainWindowController+VideoSpaces).
                let w = little?.window?.drawnIn ?? (dict["target"] == "videoSpace" ? main.videoSpaceWindows.values.first?.window : nil) ?? w
                // devtools=1: the page's DevTools frontend has the keyboard (docked in the card, or its window).
                // target=focused: send to whichever RenderWidgetHostViewCocoa already holds firstResponder (#2350).
                let devTools = page.devToolsWindow
                let roots: [NSView] = dict["target"] == "focused" ? []
                    : dict["devtools"] == "1"
                    ? [EmbeddedDevTools.holder(of: devTools).flatMap { $0.superview != nil ? $0 : nil } ?? devTools?.contentView].compactMap { $0 }
                    // A page in WebKit's own full-screen window left the tab's view for that one (#2809).
                    : [(page as? WebKitBrowser)?.ownFullscreenWindow?.contentView, page.hostWindow?.contentView, page.containerView]
                        .compactMap { $0 }
                TestGesture.pageKey(String(k[0]), keyCode: code, modifiers: flags, in: roots, window: w, fromKeyboard: dict["source"] == "keyboard",
                                    throughApp: dict["app"] == "1", throughQueue: dict["queue"] == "1", label: dict["heard"],
                                    pressedAgo: dict["pressedAgo"].flatMap(Double.init) ?? 0)
            } else {
                // The ⌘T bar, while it is open, has the keyboard; target=find sends it to the find bar's panel.
                // target=popup: an extension's popup has the keyboard, as after a click in it (#727).
                // target=sheet: the sheet over the window has it, as a sheet that is up does (Escape on the install sheet, #998).
                // target=iconPicker: the open icon picker's window, its search field having the keyboard.
                // target=folderPreview: the open folder preview, its search field having the keyboard (#1879).
                // target=settings: the Settings window has it, as when Settings is in front (#2021).
                let target = dict["target"] == "popup" ? ExtensionPopupWindow.keyboardWindow
                    : dict["target"] == "iconPicker" ? IconPickerEscapeView.shownWindow
                    : dict["target"] == "find" ? main.debugFindPanel
                    : dict["target"] == "sheet" ? w.attachedSheet
                    : dict["target"] == "floating" ? main.floatingSidebar?.contentRoot?.window
                    : dict["target"] == "key" ? NSApp.keyWindow
                    : dict["target"] == "settings" ? settingsWindow
                    : dict["target"] == "folderPreview" ? FolderPreviewController.shared.preview?.window
                    : dict["target"] == "littleFind" ? littleWindows.last?.finder.debugPanel : main.openCommandPanel
                // source=keyboard: typed on the keyboard (source process 0), not posted by an app as a mouse driver does (#714).
                TestGesture.key(String(k[0]), keyCode: code, modifiers: flags, in: target ?? w, fromKeyboard: dict["source"] == "keyboard")
            }
            return true
        }
        // flags=<modifier bits>: the modifier keys as they are now, as letting go of ⌘ after ⌘E posts it (#709).
        if let raw = dict["flags"].flatMap(UInt64.init) { TestGesture.flagsChanged(CGEventFlags(rawValue: raw)); return true }
        // activate=1: Cra to the front with its window key, for a screen scenario that types (#424);
        // window=<n>: that browser window (oldest first) instead, as a click on one behind brings it (#1068).
        if dict["activate"] == "1" {
            let target = debugWindow(dict)
            target.showWindow(nil); NSApp.activate(ignoringOtherApps: true); target.window?.makeKey(); return true
        }
        // deactivate=1: Cra goes behind as when the user picks another app (Finder), its windows still on
        // screen (#511). NSApp.deactivate() alone sometimes left Cra the active app with no key window.
        if dict["deactivate"] == "1" {
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
                NSApp.yieldActivation(to: finder)
                finder.activate(from: .current, options: [])
            } else {
                NSApp.deactivate()
            }
            return true
        }
        // yieldTo=<pid>: Cra hands the front to that app, as when the user picks it: a scenario's `cover`, which
        // then brings Cra forward as for a link clicked in it (#607). macOS lets only the app in front do either.
        // yieldTo=<pid>, or an app's bundle id (com.apple.finder: an app in ⌘⇥'s list, #1280).
        if let v = dict["yieldTo"], let other = Int32(v).flatMap(NSRunningApplication.init(processIdentifier:))
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: v).first {
            NSApp.yieldActivation(to: other)
            other.activate(from: .current, options: [])
            return true
        }
        // keyMismatch=1: Cra goes behind and forward again at once, which leaves AppKit's key window saying it isn't key;
        // keyMismatch=<label> logs both answers (KeyWindowMismatch, #2585).
        if let label = dict["keyMismatch"] {
            if label == "1" { NSApp.deactivate(); NSApp.activate(ignoringOtherApps: true); return true }
            CraLog.note("key window \(label): app says \(NSApp.keyWindow === main.window ? "main" : NSApp.keyWindow == nil ? "none" : "another"), window says \(main.window?.isKeyWindow == true ? "key" : "not key")")
            return true
        }
        // reopen=1: the reopen event a Dock click or a launcher (Raycast, `open -a`) sends Cra while it runs, once it has
        // brought Cra forward (a scenario's `cover link`). The window with the keyboard comes in front. &behind=1 first
        // sends that window behind the others, as a Raycast hotkey left it behind the other app's (#1789).
        if dict["reopen"] == "1" {
            if dict["behind"] == "1", let key = NSApp.keyWindow {
                key.orderBack(nil)
                CraLog.note("reopen: the window with the keyboard sent behind")
            }
            // &via=delegate: sent to NSApp's delegate, whoever it is, as AppKit sends a Dock click (#2069: once Chrome's
            // AppController took the delegate, a Dock click with no window open brought nothing back).
            if dict["via"] == "delegate" {
                CraLog.note("reopen: sent to \(ChromeAppController.delegateName)")
                _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: NSApp.windows.contains(where: \.isVisible))
                return true
            }
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)
            return true
        }
        // dockMenu=<label>: the Dock icon's menu as AppKit gets it, from NSApp's delegate whoever it is, with each item
        // enabled or not once validated (#2069: Chrome's AppController, holding the delegate, greyed New Window and New
        // Incognito Window).
        if let label = dict["dockMenu"] {
            let owner = ChromeAppController.delegateName
            guard let menu = NSApp.delegate?.applicationDockMenu?(NSApp) else {
                CraLog.note("dock menu \(label): none from \(owner)")
                return true
            }
            menu.update()
            let items = menu.items.filter { !$0.isSeparatorItem }.map { "\($0.title)=\($0.isEnabled ? "on" : "off")" }
            CraLog.note("dock menu \(label): \(items.joined(separator: ", ")) from \(owner)")
            return true
        }
        // launchShimmerEnabled=1|0: Settings ▸ System ▸ Environment ▸ "Show launch animation" switched (#2347).
        if let v = dict["launchShimmerEnabled"] { store.settings.showLaunchAnimation = v == "1"; return true }
        if let label = dict["launchShimmerState"] {
            CraLog.note("launch shimmer setting \(label): \(store.settings.showLaunchAnimation ? "on" : "off")")
            return true
        }
        // launchShimmer=replay: the shimmer a launch plays up each browser window (#2207), again over the first one, for a
        // recording of it on a window already on screen.
        if dict["launchShimmer"] == "replay" {
            if let window = mainWindows.first?.window { LaunchShimmerPanel.play(over: window, name: "main0 replay") }
            return true
        }
        // appDelegate=<label>: the class of NSApp's delegate, Cra.AppDelegate unless Chrome's AppController took it (#2069);
        // &ask=1 first asks for Chrome's controller as Chrome's code does when an installed site's window opens.
        if let label = dict["appDelegate"] {
            let asked = dict["ask"] == "1" ? ", after asking: \(ChromeAppController.askAsChromeDoes())" : ""
            CraLog.note("app delegate \(label): \(ChromeAppController.delegateName)\(asked)")
            return true
        }
        // pasteMatchStyle=<label> (#2333): who answers Edit ▸ Paste and Match Style for the browser window's focused view
        // and whether the row is on: Cra's AppDelegate while it is NSApp's delegate, nobody once Chrome's AppController took it.
        if let label = dict["pasteMatchStyle"] {
            CraLog.note("paste match style \(label): \(pasteMatchStyleAnswer(in: debugWindow(dict).window))")
            return true
        }
        // secureInput=<label>: whether macOS Secure Input is on (it is for one app at a time, and it stops
        // every other app's global shortcuts), whether Chromium holds it for a page's password field, and
        // whether Cra is the app in front (#511).
        if let label = dict["secureInput"] {
            let held = CraEngineRuntime.responds(to: NSSelectorFromString("holdsSecureInput"))
                ? (CraEngineRuntime.holdsSecureInput ? "1" : "0") : "?"
            CraLog.note("secure input \(label): system=\(IsSecureEventInputEnabled() ? 1 : 0) held=\(held) "
                + "active=\(NSApp.isActive ? 1 : 0)")
            return true
        }
        // pageInputContext=<label>: whether macOS's text input reaches the focused view, which a keyboard layout's dead keys
        // (' then Space) compose through, and whether the Mac types with a plain layout or an input method (#2310). Says
        // whether a composition is pending, never its text.
        if let label = dict["pageInputContext"] {
            let view = debugWindow(dict).window?.firstResponder as? NSView
            let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
            let type = TISGetInputSourceProperty(source, kTISPropertyInputSourceType)
                .map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
            let pending = (view as? NSTextInputClient)?.hasMarkedText() == true
            CraLog.note("page input context \(label): context=\(view?.inputContext == nil ? 0 : 1) "
                + "layout=\(type == kTISTypeKeyboardLayout as String ? 1 : 0) pending=\(pending ? 1 : 0) "
                + "secure=\(IsSecureEventInputEnabled() ? 1 : 0)")
            return true
        }
        // agentCleanProfiles=<label>: how many clean MCP sessions (tab_open clean=true) still hold a profile (#2273).
        if let label = dict["agentCleanProfiles"] {
            let known = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.agentCleanProfileCount))
            CraLog.note("agent clean profiles \(label): \(known ? CraEngineRuntime.agentCleanProfileCount() : -1)")
            return true
        }
        // keys=<label>: which window has the keyboard and what in it takes typed keys (#424).
        if let label = dict["keys"] {
            let key = NSApp.keyWindow
            // With the sidebar drawn in the window (CRA_FLAGS=sidebar=window) its fields are in the browser window: what
            // takes the keys there is the sidebar's when it is in the sidebar's host.
            let inSidebar = key === main.window && (key?.firstResponder as? NSView)?.floatingSidebarPanel != nil
            let kind = key == nil ? "none" : inSidebar || key === main.floatingSidebar?.panelWindow ? "floating sidebar"
                : key === main.window ? "window" : "other"
            let to = key?.firstResponder.map { NSStringFromClass(type(of: $0)) } ?? "nothing"
            CraLog.note("keys \(label): \(kind), to \(to)\(NSApp.isActive ? "" : " (Cra inactive)")")
            return true
        }
        // zoomBubble=<label>: whether Chrome's own zoom bubble is up over the focused page (#964).
        if let label = dict["zoomBubble"] {
            CraLog.note("zoom bubble \(label): chrome=\(main.currentBrowser?.chromeZoomBubbleShowing() == true ? 1 : 0)")
            return true
        }
        if dict["zoomLevel"] != nil {
            let keys = main.window?.firstResponder.map { NSStringFromClass(type(of: $0)) } ?? "nothing"
            CraLog.note("zoom level \(main.currentBrowser?.zoomLevel() ?? .nan), keys go to \(keys)")
            return true
        }
        // Ask on Page (#393): askOnPage=<label> logs the card's state; ask=<question> opens ⌘F's
        // card and asks; askQuery=<text> types it and presses Return; askFindQuote=<n> presses the
        // last answer's nth Find on Page.
        if let label = dict["askOnPage"] { CraLog.note(main.askOnPage.readout(label)); return true }
        // askOnPageOn=1|0: Settings ▸ Max ▸ Ask on Page switched.
        if let v = dict["askOnPageOn"] { store.settings.askOnPage = v == "1"; return true }
        // askTone=<label>: the card's appearance and the question's contrast on it (#408).
        if let label = dict["askTone"] { CraLog.note(main.askOnPage.toneReadout(label)); return true }
        if let q = dict["ask"] { main.showFindBar(); main.askOnPage.ask(q); return true }
        if let q = dict["askQuery"] {
            main.showFindBar()
            main.overlay.findQuery = q
            main.askOnPage.submit(shift: false)
            return true
        }
        // instantLinks=<label>: the Instant Links row and the last run, as one line (#407).
        if let v = dict["instantLinksSetting"] { store.settings.instantLinks = v == "on"; return true }
        // fadeUnloadedPinnedTabs=on|off: Settings ▸ General ▸ "Fade pinned tabs that aren’t loaded" switched.
        if let v = dict["fadeUnloadedPinnedTabs"] { store.settings.fadeUnloadedPinnedTabs = v == "on"; return true }
        // autoArchiveToast=on|off: Settings ▸ Tabs ▸ "Show a toast when tabs are archived" switched (#1422).
        if let v = dict["autoArchiveToast"] { store.settings.autoArchiveToast = v == "on"; return true }
        // favoritesInDraggedOutWindows=on|off: Settings ▸ Tabs & Links ▸ "Show Favorites in dragged-out windows" switched (#2589).
        if let v = dict["favoritesInDraggedOutWindows"] { store.settings.favoritesInDraggedOutWindows = v == "on"; return true }
        // revealToolbarAtOnce=on|off: Settings ▸ Design ▸ Pages ▸ "Show the toolbar without waiting" switched.
        if let v = dict["autoHideToolbar"] { store.settings.autoHideToolbar = v == "on"; return true }
        if let v = dict["revealToolbarAtOnce"] { store.settings.revealToolbarAtOnce = v == "on"; return true }
        // memberName=<name>: the name chosen for the member card, empty for macOS's (Discussion #1585).
        if let v = dict["memberName"] { store.settings.memberName = v.isEmpty ? nil : v; return true }
        // memberNameReadout=<label>: the name the card uses now, chosen or macOS's.
        if let label = dict["memberNameReadout"] { CraLog.note("member name \(label): \(store.settings.memberName ?? NSFullUserName())"); return true }
        // recentTabsInCurrentSpace=on|off: Settings ▸ Tabs & Links ▸ Behavior ▸ "⌃Tab stays in the current Space" switched (#1526).
        if let v = dict["recentTabsInCurrentSpace"] { store.settings.recentTabsInCurrentSpace = v == "on"; return true }
        // tabSwitcherRingsAcrossSpaces=on|off: Settings ▸ Tabs & Links ▸ Behavior ▸ "Ring tabs the tab switcher brings from another Space" switched (#1526).
        if let v = dict["tabSwitcherRingsAcrossSpaces"] { store.settings.tabSwitcherRingsAcrossSpaces = v == "on"; return true }
        // fadeUnloadedTodayTabs=on|off: Settings ▸ General ▸ "Fade Today tabs that aren’t loaded" switched.
        if let v = dict["fadeUnloadedTodayTabs"] { store.settings.fadeUnloadedTodayTabs = v == "on"; return true }
        // fadeUnloadedFavorites=on|off: Settings ▸ Tabs & Links ▸ "Fade tabs that aren’t loaded" ▸ Favorites ticked (#1715).
        if let v = dict["fadeUnloadedFavorites"] { store.settings.fadeUnloadedFavorites = v == "on"; return true }
        // loadPinnedTabsOnLaunch=on|off: Settings ▸ General ▸ "Load pinned tabs when Cra opens" switched (#1283).
        if let v = dict["loadPinnedTabsOnLaunch"] { store.settings.loadPinnedTabsOnLaunch = v == "on"; return true }
        // resetPinnedTabsOnLaunch=on|off: Settings ▸ General ▸ "Reset pinned tabs when Cra opens" switched.
        if let v = dict["resetPinnedTabsOnLaunch"] { store.settings.resetPinnedTabsOnLaunch = v == "on"; return true }
        // openPinnedTabsInToday=on|off: Settings ▸ Tabs & Links ▸ Behavior's saved-page click switched (#2420).
        if let v = dict["openPinnedTabsInToday"] { store.settings.openPinnedTabsInToday = v == "on"; return true }
        // suggestionsUnderToolbarAddress=on|off: Settings ▸ General ▸ "Show suggestions under the toolbar’s address" switched.
        if let v = dict["suggestionsUnderToolbarAddress"] { store.settings.suggestionsUnderToolbarAddress = v == "on"; return true }
        // showReaderButton=on|off: Settings ▸ General ▸ "Show the Reader button" switched (#1253).
        if let v = dict["showReaderButton"] { store.settings.showReaderButton = v == "on"; return true }
        // showLoadedTabsInClosedFolders=on|off: Settings ▸ General ▸ "Show loaded tabs in closed folders" switched (Discussion #1031).
        if let v = dict["showLoadedTabsInClosedFolders"] { store.settings.showLoadedTabsInClosedFolders = v == "on"; return true }
        // editAddressInPlace=on|off: Settings ▸ Tabs ▸ "Edit the address in place" switched (#344).
        if let v = dict["editAddressInPlace"] { store.settings.editAddressInPlace = v == "on"; return true }
        // pageMarginSetting=<points>: Settings ▸ Pages ▸ Margin moved to that value, as the slider does (Ideas #366).
        if let v = dict["pageMarginSetting"].flatMap(Double.init) { store.settings.pageMargin = v; return true }
        if let v = dict["liquidGlassSidebarControls"] { store.settings.liquidGlassSidebarControls = v == "on"; return true }
        // glassStyle=tinted|clear, selectedTabGlow=off|soft|full: Settings ▸ Design ▸ Sidebar's Glass style and Selected tab glow.
        if let v = dict["glassStyle"].flatMap(GlassStyle.init(rawValue:)) { store.settings.glassStyle = v; return true }
        if let v = dict["selectedTabGlow"].flatMap(SelectedTabGlow.init(rawValue:)) { store.settings.selectedTabGlow = v; return true }
        if let v = dict["sidebarGlassActiveOnly"] { store.settings.sidebarGlassActiveOnly = v == "on"; return true }
        if let value = dict["sidebarGlassOpacity"].flatMap(Double.init) {
            store.settings.sidebarGlassOpacity = AppSettings.clampedSidebarGlassOpacity(value)
            return true
        }
        if let label = dict["sidebarControlMaterials"] {
            main.readSidebarControlMaterials(label, row: dict["row"], countTiles: dict["tiles"] != nil, onscreen: dict["onscreen"] != nil)
            return true
        }
        // edgeToEdgeSetting=on|off: Settings ▸ General ▸ Pages ▸ Edge to edge (#1521's slimmest split gap).
        if let v = dict["edgeToEdgeSetting"] { store.settings.edgeToEdgeContent = v == "on"; return true }
        // edgeToEdgeRoundedCorners=on|off: Settings ▸ General ▸ Pages ▸ Rounded corners switched (#582).
        if let v = dict["edgeToEdgeRoundedCorners"] { store.settings.edgeToEdgeRoundedCorners = v == "on"; return true }
        // translucentSidebar=on|off: Settings ▸ Tabs ▸ "Translucent sidebar" switched (Ideas #366).
        if let v = dict["translucentSidebar"] { store.settings.translucentSidebar = v == "on"; return true }
        // sidebarFollowsPage=on|off: Settings ▸ Tabs ▸ "Sidebar follows the page" switched (PageTint).
        if let v = dict["sidebarFollowsPage"] { store.settings.sidebarFollowsPage = v == "on"; return true }
        // reduceTransparency=on|off|system: stands in for System Settings ▸ Accessibility ▸ Display ▸ Reduce transparency.
        if let v = dict["reduceTransparency"] { ReduceTransparency.shared.force(v == "system" ? nil : v == "on"); return true }
        // intro=skip: Escape pressed during the first launch intro (#1877).
        if let v = dict["intro"] {
            guard let intro = main.importIntro else { CraLog.note("first launch intro: none playing"); return true }
            if v == "skip" { intro.skip() }
            return true
        }
        // reduceMotion=on|off|system: stands in for System Settings ▸ Accessibility ▸ Display ▸ Reduce motion.
        if let v = dict["reduceMotion"] { ReduceMotion.force(v == "system" ? nil : v == "on"); return true }
        // nowPlayingTint=arc|theme: Settings ▸ Tabs ▸ "Player in the space's colour" switched (Ideas #366).
        if let v = dict["nowPlayingTint"].flatMap(NowPlayingTint.init(rawValue:)) { store.settings.nowPlayingTint = v; return true }
        // sidebarPlayer=on|off: Settings ▸ Tabs ▸ "Sidebar player" switched (#1317).
        if let v = dict["sidebarPlayer"] { store.settings.sidebarPlayer = v == "on"; return true }
        if let v = dict["nowPlayingArtworkGradient"] { store.settings.nowPlayingArtworkGradient = v == "on"; return true }
        // nowPlayingStyle=arc|island: Settings ▸ Tabs ▸ "Player with artwork" switched (Discussion #761).
        if let v = dict["nowPlayingStyle"].flatMap(NowPlayingStyle.init(rawValue:)) { store.settings.nowPlayingStyle = v; return true }
        // sidebarDensity=arc|compact: Cra 0.1.60's "Compact tabs" switch, now Tab height at 32 or Arc's 40 (Discussions #637).
        if let v = dict["sidebarDensity"].flatMap(SidebarDensity.init(rawValue:)) { store.settings.tabHeight = v.tabHeight; return true }
        // tabHeight=<points>, tabTextSize=<points>: Settings ▸ Tabs ▸ Tab height / Text size moved there, as the sliders do.
        if let v = dict["tabHeight"].flatMap(Double.init) { store.settings.tabHeight = v; return true }
        if let v = dict["tabTextSize"].flatMap(Double.init) { store.settings.tabTextSize = v; return true }
        // cornerRoundness=<percent>: Settings ▸ Design ▸ Sidebar ▸ Tab size ▸ Corners (CornerRoundness), as the slider sets it.
        if let v = dict["cornerRoundness"].flatMap(Double.init) { store.settings.cornerRoundness = CornerRoundness.clampedPercent(v); return true }
        // showSpaceHeader=on|off: Settings ▸ Tabs ▸ "Space header" switched. spaceHeader=<label>: "space header <label>:
        // header=shown|hidden icons=<n>", the shown list's header and the dock's space icons.
        if let v = dict["showSpaceHeader"] { store.settings.showSpaceHeader = v == "on"; return true }
        // renameSpaceFromDock=1: Rename Space… on the focused space icon's menu, as SpaceDockView's menu asks for it:
        // Arc's dialog, also with the header hidden (dialogField= reads it).
        if dict["renameSpaceFromDock"] != nil {
            main.sidebarActions.renameSpace(store.focusedSpace(window: main.sidebarUI.windowID))
            return true
        }
        if let label = dict["spaceHeader"] {
            let header = SpaceListView.debugHeader(ui: main.sidebarUI) ?? "header=none"
            CraLog.note("space header \(label): \(header) icons=\(SpaceDockView.debugIconCount(ui: main.sidebarUI) ?? -1)")
            return true
        }
        // spacesCard=<label>: "spaces card <label>: field=0|1 dash=0|1", Library ▸ Spaces' first card: its name field and
        // the dashed square of its icon box. click=name|icon: a click there through the event queue instead, as the
        // pointer's would go; hover=icon: the pointer on its icon box first.
        if let label = dict["spacesCard"] {
            guard let w = main.window, let card = SpacesManagerView.debugFirstCard(in: w) else {
                CraLog.note("spaces card \(label): no card")
                return true
            }
            if let part = dict["click"] {
                if let p = card.point(part) { TestGesture.click(at: p, in: w) }
                return true
            }
            if dict["hover"] == "icon" { card.hoverIcon() }
            CraLog.note("spaces card \(label): \(card.look())")
            return true
        }
        // spaceHeaderLook=<label>: "space header look <label>: name=<x> box= chevron= fill= more= field=", the shown
        // space's header as drawn (SpaceHeaderView.debugLook).
        // favoritesScale=<label> (#1919): "favorites scale <label>: tile=<height> icon=<side> name=<points>", the shown
        // space's first favorite tile, its icon and the space's name, which a Text size past Arc's grows.
        if let label = dict["favoritesScale"] {
            let tile = ViewSnapshot.find("FavoriteTileView", in: main.window) as? FavoriteTileView
            let header = ViewSnapshot.find("SpaceHeaderView", in: main.window) as? SpaceHeaderView
            CraLog.note(String(format: "favorites scale %@: tile=%g icon=%g name=%g", label, tile?.frame.height ?? 0,
                               tile?.debugIconSide ?? 0, header?.debugNameSize ?? 0))
            return true
        }
        if let label = dict["spaceHeaderLook"] {
            let look = (ViewSnapshot.find("SpaceHeaderView", in: main.window) as? SpaceHeaderView)?.debugLook ?? "none"
            CraLog.note("space header look \(label): \(look)")
            return true
        }
        // sidebarRowMetrics=<label>: "sidebar rows <label>: row=<h> pitch=<p> corner=<r> tile=<w>x<h> text=<title pt>",
        // the shown list's tab rows, favorite tiles and tab titles as drawn (Discussions #637).
        if let label = dict["sidebarRowMetrics"] {
            let rows = SpaceListView.debugRowMetrics(ui: main.sidebarUI) ?? "row=none"
            let tiles = FavoritesGridView.debugTileMetrics(ui: main.sidebarUI) ?? "tile=none"
            let text = SpaceListView.debugTitleSize(ui: main.sidebarUI) ?? "text=none"
            CraLog.note("sidebar rows \(label): \(rows) \(tiles) \(text)")
            return true
        }
        // corners=<label>: "corners <label>: row=<r> tile=<r> pill=<r> page=<r>", the corners Settings ▸ Design ▸ Sidebar ▸
        // Corners scales (Ideas #1755) as drawn: a tab row's, the first favorite tile's, the sidebar's address field's and
        // the page card's.
        if let label = dict["corners"] {
            let rows = SpaceListView.debugRowMetrics(ui: main.sidebarUI)
            let row = rows?.split(separator: " ").first { $0.hasPrefix("corner=") }.map { "row=" + $0.dropFirst("corner=".count) } ?? "row=none"
            let tile = FavoritesGridView.debugTileCorner(ui: main.sidebarUI) ?? "tile=none"
            let pill = (ViewSnapshot.find("SidebarURLPill", in: main.window)?.layer?.cornerRadius).map { String(format: "pill=%.0f", $0) } ?? "pill=none"
            CraLog.note("corners \(label): \(row) \(tile) \(pill) " + String(format: "page=%.0f", main.shell.paneCornerRadius))
            return true
        }
        // libraryClickBesideOn=1|0: Settings ▸ Tabs ▸ "Click beside the Library closes it" switched (LibraryClickBeside).
        // libraryClickBeside=<label>: "library click beside <label>: on|off library=<page>|closed keys=page|<class>",
        // the switch, the Library's page and where the window's keys go.
        if let v = dict["libraryClickBesideOn"] { store.settings.libraryClickBesideCloses = v == "1"; return true }
        if let label = dict["libraryClickBeside"] {
            CraLog.note("library click beside \(label): \(main.libraryClickBesideReadout())")
            return true
        }
        // keyRing=<label>: ⌃Space's ring with the address in the sidebar (#1387), "sidebar key ring <label>: ring=<ringed row>
        // drawn=<rows drawing it> field=<what the sidebar's field reads> keys=page|other".
        if let label = dict["keyRing"] {
            CraLog.note("sidebar key ring \(label): \(main.keyRingReadout)")
            return true
        }
        // switcherRing=<label>: the tab a switcher pick rang (Arc's keyboard ring, #12), by its page's query,
        // "switcher ring <label>: ?n=home-a" or "none" (#1526: ⌃⌥Tab into another space rings it, ⌃Tab never does).
        if let label = dict["switcherRing"] {
            let ringed = main.sidebarUI.keyboardFocusID.flatMap { store.item($0)?.tab }.map { URL(string: $0.url)?.query.map { "?" + $0 } ?? $0.url }
            CraLog.note("switcher ring \(label): \(ringed ?? "none")")
            return true
        }
        // developerRow=<label>: the shown list's first developer-mode tab, "row=<h> subtitle=shown|hidden inside=1|0
        // ring=1|0", whether its lines sit inside the row's fill at this Tab height and Text size (#1174).
        if let label = dict["developerRow"] {
            CraLog.note("developer row \(label): \(SpaceListView.debugDeveloperRow(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // narrowSidebarOn=1|0: Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" switched (Discussions #988).
        // spaceDock=<label>: "space dock <label>: <mark>@<width> … buttons=<library><plus>", the window's dock.
        if let v = dict["narrowSidebarOn"] { store.settings.narrowSidebar = v == "1"; return true }
        // favoritesPerRow=<n>: Settings ▸ Tabs ▸ Favorites per row moved there, as the slider does (Discord #help, Abid).
        if let v = dict["favoritesPerRow"].flatMap(Int.init) { store.settings.favoritesPerRow = FavoritesLayout.clampedPerRow(v); return true }
        // favoritesGrid=<label>: "favorites grid <label>: tiles=<n> perRow=<k> tile=<w>x<h>", the shown favorites.
        if let label = dict["favoritesGrid"] {
            CraLog.note("favorites grid \(label): \(FavoritesGridView.debugGrid(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // favoritesIcons=<label>: "favorites icons <label>: pixels=<on>/<n> off=<px>", whether the shown favorites' icons sit
        // on whole device pixels at their cells' middles (#1763).
        if let label = dict["favoritesIcons"] {
            CraLog.note("favorites icons \(label): \(FavoritesGridView.debugIcons(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // stretchLastFavoritesRowOn=1|0: Settings ▸ Tabs ▸ "Stretch the last row of favorites" switched (Discussions #1456).
        if let v = dict["stretchLastFavoritesRowOn"] { store.settings.stretchLastFavoritesRow = v == "1"; return true }
        // favoritesLastRow=<label>: "favorites last row <label>: tiles=<n> tile=<w>x<h>", the shown favorites' last row.
        if let label = dict["favoritesLastRow"] {
            CraLog.note("favorites last row \(label): \(FavoritesGridView.debugLastRow(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // spaceDockInk=<label>[&dockProgress=<pages>]: inspect the dock while a gesture is held.
        if let label = dict["spaceDockInk"] {
            if let progress = dict["dockProgress"].flatMap(Double.init), progress.isFinite {
                main.sidebarUI.spaceSwipeTracking = progress != 0
                main.sidebarUI.spaceSwipe = CGFloat(progress)
            }
            CraLog.note("space dock ink \(label): \(SpaceDockView.debugInk(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // spaceDockDrag=<cell>,<dx> | release: a held, dragged space in the dock, then layout passes (#1764).
        if let arg = dict["spaceDockDrag"] {
            CraLog.note("space dock drag: \(SpaceDockView.debugDrag(ui: main.sidebarUI, arg) ?? "none")")
            return true
        }
        // spaceDockFit=<label>: "space dock fit <label>: <n> spaces, library itself|a space, plus itself|a space, row between
        // them|over them, open <n> in view|cut off": what a press on the middle of each button lands on, and where the row of spaces ends (#2429).
        if let label = dict["spaceDockFit"] {
            CraLog.note("space dock fit \(label): \(SpaceDockView.debugFit(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // spaceDockWheel=<dx>: "space dock wheel <dx>: scrolls the row from <pt> to <pt>|switches space" (#2429).
        if let dx = dict["spaceDockWheel"].flatMap({ Int32($0) }) {
            CraLog.note("space dock wheel \(dx): \(SpaceDockView.debugWheel(ui: main.sidebarUI, dx: dx) ?? "none")")
            return true
        }
        if let label = dict["spaceDock"] {
            CraLog.note("space dock \(label): \(SpaceDockView.debugLine(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // folderCardsOn=1|0: Settings ▸ Tabs ▸ "Open folders on cards" switched (#971). folderCards=<label>: "folder
        // cards <label>: <folder> L<level> x,y wxh | … rows: <row>+<inset>, …", the cards as drawn in the shown list.
        if let v = dict["folderCardsOn"] { store.settings.folderCards = v == "1"; return true }
        // tabColorsOn=1|0: Settings ▸ Design ▸ Sidebar ▸ "Tab colors" switched (#2178).
        if let v = dict["tabColorsOn"] { store.settings.tabColors = v == "1"; return true }
        // optionShiftClickInGroupOn=1|0: Settings ▸ Links ▸ "⌥⇧-click opens tab in group" switched.
        if let v = dict["optionShiftClickInGroupOn"] { store.settings.optionShiftClickOpensTabInGroup = v == "1"; return true }
        // linksStayInPinnedFoldersOn=1|0: Settings ▸ Links ▸ "Keep links in pinned folders" switched.
        if let v = dict["linksStayInPinnedFoldersOn"] { store.settings.linksStayInPinnedFolders = v == "1"; return true }
        // groupCommandClickedLinksOn=1|0: Settings ▸ Links ▸ "Group links you ⌘-click" switched.
        if let v = dict["groupCommandClickedLinksOn"] { store.settings.groupCommandClickedLinks = v == "1"; return true }
        // newTabsAtTopOn=1|0: Settings ▸ Tabs ▸ "New tabs at the top" switched.
        if let v = dict["newTabsAtTopOn"] { store.settings.newTabsAtTop = v == "1"; return true }
        if let label = dict["folderCards"] {
            CraLog.note("folder cards \(label): \(SpaceListView.debugFolderCards(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // folderCardLag=<label>&close=<tab title> (#1477): closes that tab, then reads every frame for half a second how far
        // the folder cards drawn trail their folders' rows as the list shifts: "folder card lag <label>: max <pt> pt over <n>
        // frames", 0 while each card moves with its folder.
        if let label = dict["folderCardLag"] {
            if let title = dict["close"], let id = store.allTabs().first(where: { $0.tab?.savedTitle == title })?.id {
                store.archiveTab(id, reason: .manual)
            }
            let ui = main.sidebarUI
            var worst: CGFloat = 0, frames = 0
            let scheduler = LiveScheduler.shared
            let start = scheduler.now
            var sampling: ScheduledWork?
            sampling = scheduler.every(1.0 / 120) {
                if let lag = SpaceListView.debugFolderCardLag(ui: ui) { worst = max(worst, lag); frames += 1 }
                guard scheduler.now.timeIntervalSince(start) > 0.5 else { return }
                sampling?.cancel()
                sampling = nil
                CraLog.note("folder card lag \(label): max \(Int(worst.rounded())) pt over \(frames) frames")
            }
            return true
        }
        // groupRows=<label>: "group rows <label>: <row> d<depth>, …", the shown list's item rows and how deep each sits, a
        // Tidy Tabs header with " glyph=open|closed|none" (#1093).
        if let label = dict["groupRows"] {
            CraLog.note("group rows \(label): \(SpaceListView.debugGroupRows(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // closedFolderTabs=<label>: "closed folder tabs <label>: <folder>: <tab> shown|hidden[ loaded], … | …", every tab
        // inside each closed folder and group of the shown list, whether it has a row and whether its page is loaded (#1031).
        if let label = dict["closedFolderTabs"] {
            CraLog.note("closed folder tabs \(label): \(SpaceListView.debugClosedFolderTabs(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // todayClear=<label>: "today clear <label>: sidebar=shown|hidden|no line cards=<shown>/<lines>", whether the line
        // above Today shows ↓ Clear in the shown space and on the Library ▸ Spaces cards.
        if let label = dict["todayClear"] {
            CraLog.note("today clear \(label): " + SpaceListView.debugTodayClear(ui: main.sidebarUI))
            return true
        }
        // press=down holds the button, and press=cancel releases outside without archiving.
        if let label = dict["clickTodayClear"] {
            let clicked = SpaceListView.debugClickTodayClear(ui: main.sidebarUI, press: dict["press"])
            CraLog.note("today clear click \(label): \(clicked ? "posted" : "missing")")
            return true
        }
        // todayClearLook=<label>[&hover=1|0]: "today clear look <label>: arrow=0|1 ink=rest|primary|pressed tip=<text> keys=<keys>
        // arrowInk=rest|primary", the shown space's ↓ Clear as drawn, the pointer put on it or off it first.
        if let label = dict["todayClearLook"] {
            let look = SpaceListView.debugTodayClearLook(ui: main.sidebarUI, hover: dict["hover"].map { $0 == "1" })
            CraLog.note("today clear look \(label): " + look)
            return true
        }
        // groupHeaders=<label>: "group headers <label>: <header>[…] …", each folder and Tidy Tabs header as drawn:
        // "Project[dia icon=1 semibold 12 h32 chevron=open+4 count=0 hover=none]".
        if let label = dict["groupHeaders"] {
            CraLog.note("group headers \(label): \(SpaceListView.debugGroupHeaders(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // groupNamesAfterHover=<label>: "group names after hover <label>: Reading=kept Project=narrowed …", each folder and
        // Tidy Tabs header's name after the pointer came onto its row and left: as wide as before, or cut short (#1479).
        if let label = dict["groupNamesAfterHover"] {
            CraLog.note("group names after hover \(label): \(SpaceListView.debugGroupNamesAfterHover(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // pressGroupClose=<title>: "group close <title>: pressed|no close|no header|no list", the ✕ on that folder's or
        // group's header in the shown list pressed, the pointer put on the row first (Discussion #1104).
        if let title = dict["pressGroupClose"] {
            CraLog.note("group close \(title): \(SpaceListView.debugPressGroupClose(ui: main.sidebarUI, title: title))")
            return true
        }
        // groupColors=<label>: "group colors <label>: Project card=blue name=blue chevron=blue, … | tab Overview
        // name=own", each folder and Tidy Tabs header's color as its card, name and chevron are drawn, a closed one's
        // box under the pointer, and a grouped tab's title tone (Open folders on cards, GroupColor).
        if let label = dict["groupColors"] {
            CraLog.note("group colors \(label): \(SpaceListView.debugGroupColors(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // groupNameContrast=<label>: "group name contrast <label>: Key Project name=#CBC8FF ratio=3.00, …", each carded
        // folder and Tidy Tabs header's name as drawn and its least WCAG ratio on its card over the space (#1268).
        if let label = dict["groupNameContrast"] {
            CraLog.note("group name contrast \(label): \(SpaceListView.debugGroupNameContrast(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // groupIcons=<label>: "group icons <label>: Trip=tab:Alpha, Project=folder, Inbox=empty, Notes=picked:emoji, …",
        // each folder header with a view and the picture its row draws (Open folders on cards, GroupIcon,
        // GroupIconReadout). groupIcon=<title>&pick=picker|emoji:<e>|symbol:<name>|none|folder|logo: Change Icon… on that
        // group, see testGroupIcon.
        if let label = dict["groupIcons"] {
            CraLog.note("group icons \(label): \(SpaceListView.debugGroupIcons(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        if let title = dict["groupIcon"] { main.testGroupIcon(title, pick: dict["pick"] ?? "picker"); return true }
        // groupAutoColor=<label>: "group auto color <label>: Group 1 candidates=blue,red pick=model color=red, …", each
        // group Max ▸ Add color to new tab groups looked at in this run, oldest first: the colors its pages gave, how one
        // was picked (none, one, pending, model, fallback) and the color written; "none" before any (GroupAutoColor).
        if let label = dict["groupAutoColor"] {
            CraLog.note("group auto color \(label): \(GroupAutoColorService.shared.readout(store: store))")
            return true
        }
        // engineGroups=<label>: "engine groups <label>: handler=yes Research color=orange in=today[0] tabs=Fixture a,Fixture b
        // | …", whether the engine tells of its tab groups, then each group an extension made there that the sidebar shows,
        // or "none" (EngineTabGroups.readout).
        if let label = dict["engineGroups"] {
            CraLog.note("engine groups \(label): \(EngineTabGroups.shared.readout())")
            return true
        }
        // engineGroupEdits=<label>: "engine group edits <label>: 2 g1 title=Mine color=- in=0 out=0 tabs=2", how many changes
        // the person made in the sidebar reached the groups of engineGroup= with edits=1, and the last one; "0" before any.
        if let label = dict["engineGroupEdits"] {
            CraLog.note("engine group edits \(label): \(EngineTabGroups.shared.standIn.readout())")
            return true
        }
        // renameGroup=<name>&to=<name>: a group renamed as its name field does it.
        if let name = dict["renameGroup"], let to = dict["to"] {
            let group = store.items.values.first { $0.isFolder && $0.displayTitle == name }
            if let group { store.rename(group.id, to: to) }
            CraLog.note("rename group \(name): \(group.flatMap { store.item($0.id) }?.displayTitle ?? "no group")")
            return true
        }
        // engineGroup=<id>&title=<text>&color=<0-8>&tabs=<text in an address>,…[&edits=1]: the engine's group <id> as the
        // bridge's tab group handler sends it after a change, with the tab whose address holds each text, in that order; no
        // tabs, the group closed. A scenario reaches EngineTabGroups with it on an engine without the handler. edits=1: the
        // group takes the person's changes too, on an engine without them (EngineTabGroupStandIn).
        if let id = dict["engineGroup"] {
            let all = store.allTabs()
            let tabs = (dict["tabs"] ?? "").split(separator: ",").compactMap { part in all.first { $0.tab?.url.contains(part) == true }?.id }
            let event = EngineTabGroup.Event(title: dict["title"] ?? "", color: dict["color"].flatMap(Int.init) ?? 0, tabs: tabs)
            let groups = EngineTabGroups.shared
            if dict["edits"] == "1" || groups.standIn.holds(id) { groups.standIn.set(id, event) }
            groups.changed(id, event)
            CraLog.note("engine group \(id): \(tabs.count) tabs")
            return true
        }
        // groupColorPicker=<label>[&enter=<hex>][&type=<hex>][&recent=<n>][&back=1]: "group color picker <label>:
        // Project color=#12A5A8 recent=#12A5A8,#A0B020 ring=#12A5A8 x=#12A5A8 focus=none", the ring's picker open
        // beside a group, after a hex entered in it, one typed without Return, or the n-th color under Recent clicked;
        // back=1 presses Back and reads the menu it opens again and where, "back to <menu> at the right-click"; "none"
        // with no picker open (Open folders on cards, GroupColorPicker).
        if let label = dict["groupColorPicker"] {
            let picker = SpaceListView.debugGroupColorPicker(ui: main.sidebarUI, enter: dict["enter"], type: dict["type"],
                                                             recent: dict["recent"].flatMap(Int.init), back: dict["back"] == "1")
            CraLog.note("group color picker \(label): \(picker)")
            return true
        }
        // sidebarSide=left|right: Settings ▸ Sidebar on the right, as its switch sets it (#464).
        if let v = dict["sidebarSide"].flatMap(SidebarSide.init(rawValue:)) { store.settings.sidebarSide = v; return true }
        if let v = dict["instantLinksFail"] {
            InstantLinksService.failsOnPurpose = v == "plan"
            InstantLinksService.modelFailsOnPurpose = v == "model"
            return true
        }
        if dict["instantLinksDismiss"] != nil { InstantLinksService.shared.dismissFailed(); return true }
        if let label = dict["instantLinks"] {
            CraLog.note("Cra " + InstantLinksService.shared.readout(label, store: store, space: store.focusedSpaceID(window: main.windowID)))
            return true
        }
        if let n = dict["askFindQuote"].flatMap(Int.init) { main.askOnPage.debugFindQuote(n); return true }
        // tidy: the divider's Tidy on the window's space, without hovering it; undoTidy: ⌘Z's.
        if dict["tidy"] != nil { TidyTabsService.shared.tidy(store.focusedSpace(window: main.windowID).id, store: store); return true }
        if dict["undoTidy"] != nil { _ = store.undoTidy(); return true }
        // applescript=<source>: an AppleScript run inside Cra (raw «class …» codes address its own
        // dictionary), its result or error logged; no other app, so no Automation prompt.
        // Off the main thread, as a script from another app would be: commands that wait for a
        // page (execute javascript) answer on the main thread.
        if let source = dict["applescript"] {
            Thread.detachNewThread {
                var error: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                NSLog("Cra applescript → %@", result?.stringValue ?? result.map { "\($0)" } ?? "error \(error?[NSAppleScript.errorNumber] ?? "") \(error?[NSAppleScript.errorMessage] ?? "")")
            }
            return true
        }
        // gmailPreview=<unread>: the Gmail favorite's preview card for a sample inbox. With previewOn=sidebar it hangs from
        // the floating sidebar's panel, as a favorite's card does while the sidebar is out (#2157).
        if let n = dict["gmailPreview"].flatMap(Int.init), let w = main.window {
            let host = dict["previewOn"] == "sidebar" ? main.floatingSidebar?.contentRoot?.window ?? w : w
            FavoritePreviewCard.shared.demoGmail(unread: n, in: host); return true
        }
        // calendarPreview=1: the Calendar favorite's card for a sample day (a call in 90 s).
        if dict["calendarPreview"] != nil, let w = main.window { FavoritePreviewCard.shared.demoCalendar(in: w); return true }
        // outlookPreview=mail|calendar|signedOut&unread=<n>: an Outlook favorite's card; notionCalendarPreview=1: Notion Calendar's.
        if let which = dict["outlookPreview"], let w = main.window {
            FavoritePreviewCard.shared.demoOutlook(which, unread: dict["unread"].flatMap(Int.init) ?? 3, in: w); return true
        }
        if dict["notionCalendarPreview"] != nil, let w = main.window { FavoritePreviewCard.shared.demoNotionCalendar(in: w); return true }
        // hiddenPageSignIn=<url>: a hidden page as Outlook's reader makes one; an address with "sign-in" in it
        // answers from inside the page's address change, and the answer closes the page, as OutlookClient does.
        if let url = dict["hiddenPageSignIn"] {
            var page: HiddenPage?
            page = HiddenPage(url: url, profilePath: nil, watch: { _, _ in nil }, isSignIn: { $0.contains("sign-in") }) { answer in
                NSLog("Cra hidden page answered %@", answer ?? "nothing")
                page?.close()
                page = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSLog("Cra hidden page closed") }
            }
            return true
        }
        // pageState=<label>: "page state <label>: committed=… loading=…" for the window's shown page (#817: a frame
        // loading after the page doesn't make it uncommitted).
        if let label = dict["pageState"] {
            let b = main.currentBrowser
            CraLog.note("page state \(label): committed=\(b?.hasCommittedLoad == true ? 1 : 0) loading=\(b?.isLoading == true ? 1 : 0)")
            return true
        }
        // hiddenPageScript=<url>[&profile=<folder>]: a hidden page as Live Calendar's reader makes one (#817), in that profile: it runs a script once the
        // page has loaded and logs "hidden page script answered <host> after <s> s", or nothing after 25 s.
        if let url = dict["hiddenPageScript"] {
            var page: HiddenPage?
            let started = Date()
            let profilePath = dict["profile"].map { AppPaths.chromiumCache.appendingPathComponent($0, isDirectory: true).path }
            page = HiddenPage(url: url, profilePath: profilePath, script: "Promise.resolve(location.host || 'none')") { answer in
                CraLog.note("hidden page script answered \(answer ?? "nothing") after \(Int(Date().timeIntervalSince(started))) s")
                page?.close()
                page = nil
            }
            return true
        }
        // recentPages=<linear|notion|figma|confluence>&pages=<n>: that site's recent pages card (n = 0: Arc's empty line).
        if let site = dict["recentPages"].flatMap(RecentPagesPreview.Site.init(rawValue:)), let w = main.window {
            FavoritePreviewCard.shared.demoRecentPages(site, count: dict["pages"].flatMap(Int.init) ?? 6, in: w); return true
        }
        // PR scenario: persist the checkbox across relaunch, and read the real panel.
        if let value = dict["pullRequestPreviews"] { store.settings.pullRequestPreviews = value == "1"; return true }
        if let label = dict["previewShown"] {
            let on = FavoritePreviewCard.shared.hostWindow.map { $0 === main.floatingSidebar?.contentRoot?.window ? " on the floating sidebar" : " on the window" } ?? ""
            CraLog.note("preview card \(label): \(FavoritePreviewCard.shared.isShown ? "shown" : "none")\(on)"); return true
        }
        // previewFill=<label>[&out=<png>]: "preview card fill <label>: #RRGGBB", the shown card's background as drawn,
        // and the card saved there (#992).
        if let label = dict["previewFill"] {
            CraLog.note("preview card fill \(label): \(FavoritePreviewCard.shared.debugFill(out: dict["out"]))"); return true
        }
        // previewDismiss=1: the card goes, as when the pointer leaves it.
        if dict["previewDismiss"] != nil { FavoritePreviewCard.shared.dismiss(animated: false); return true }
        // tabHoverCardOn=1|0: Settings ▸ Tabs ▸ "Tab card on hover" switched. tabHoverCardRow=<url part>[&label=<l>]
        // [&window=<n>]: that tab row hovered as the pointer resting on it hovers it, in that browser window (debugWindow,
        // one behind the window in use: its rows still take the pointer), and with a label the card read at once, then
        // tip=1|0: whether the list asked Arc's tip controller for the row's name. tabHoverCard=<label>: "tab hover card <label>:
        // none", or "<w>x<h> dy=<the card's middle less the row's> site=<the line under the name|none>
        // buttons=<kind:enabled,…> help=<tip|…>".
        // tabHoverCardRowPress=<url part>&label=<l>: a left press on that row's middle, handed to the row as AppKit hands
        // it, with the card read between the press and the release.
        // tabHoverCardPress=pin|favorite|split|ask: that button on the shown card clicked; logs "tab hover card press <kind>: 1|0".
        if dict.keys.contains(where: { $0.hasPrefix("tabHoverCard") }) { SpaceListView.endCardRest() }
        if let v = dict["tabHoverCardOn"] { store.settings.tabHoverCard = v == "1"; return true }
        if let kind = dict["tabHoverCardPress"] {
            CraLog.note("tab hover card press \(kind): \(TabHoverCardController.shared.debugPress(kind) ? 1 : 0)"); return true
        }
        if let part = dict["tabHoverCardRow"] {
            guard let row = debugWindow(dict).debugTabRow(part) else { CraLog.note("tab hover card: no row at \(part)"); return true }
            row.list?.debugHover(row, restForCard: true)
            if let label = dict["label"] {
                let tip = row.list?.debugAsksTip(for: row) == true
                CraLog.note("tab hover card \(label): \(TabHoverCardController.shared.readout) tip=\(tip ? 1 : 0)")
            }
            return true
        }
        if let part = dict["tabHoverCardRowPress"] {
            guard let row = main.debugTabRow(part), let w = row.window else { CraLog.note("tab hover card: no row at \(part)"); return true }
            let at = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            func press(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                   pressure: type == .leftMouseDown ? 1 : 0)
            }
            if let down = press(.leftMouseDown) { row.mouseDown(with: down) }
            CraLog.note("tab hover card \(dict["label"] ?? part): \(TabHoverCardController.shared.readout)")
            if let up = press(.leftMouseUp) { row.mouseUp(with: up) }
            return true
        }
        // tabHoverCardRename=<url part>&label=<l>: Rename Tab, as from the keyboard, on the open tab, whose row at that url
        // part the pointer rests on. The list's sync that opens the field hands a background copy's hover back to the real
        // pointer, and a card up for the row would then go after the grace anyway, so the row takes the hover again right
        // after that sync, as a pointer that stays keeps it; then the card read, "tab hover card <l>: … editing=1|0".
        if let part = dict["tabHoverCardRename"] {
            guard let row = main.debugTabRow(part) else { CraLog.note("tab hover card: no row at \(part)"); return true }
            let label = dict["label"] ?? part
            perform("renameTab")
            readTabCard(row, label: label, field: "editing", when: \.editing)
            return true
        }
        // tabHoverCardSelect=<url part>&label=<l>: that row's tab opened in the front window, as ⌃Tab opens a tab, while
        // the pointer rests on the row. As for tabHoverCardRename, the row takes the hover again right after the sync
        // that shows it open; then the card read, "tab hover card <l>: … open=1|0".
        if let part = dict["tabHoverCardSelect"] {
            guard let row = main.debugTabRow(part), let id = row.model?.id else { CraLog.note("tab hover card: no row at \(part)"); return true }
            let label = dict["label"] ?? part
            store.selectTab(id, window: main.windowID)
            readTabCard(row, label: label, field: "open", when: \.selected)
            return true
        }
        if let label = dict["tabHoverCard"] { CraLog.note("tab hover card \(label): \(TabHoverCardController.shared.readout)"); return true }
        // boostZap=1|0: Boost editor's Zap on or off for the open page.
        if let z = dict["boostZap"] { main.debugZap(z == "1"); return true }
        // zapHover=<cell>|-1, zapUnzap=<cell>, zapPress=this|related|cancel: the Zap shelf and
        // its popover without the pointer; each logs "zap shelf: cells=… hint=…".
        if dict["zapHover"] != nil || dict["zapUnzap"] != nil || dict["zapPress"] != nil {
            // The editor's page: a tab's, or a Peek's (a Boost opened from Library ▸ Boosts).
            (BoostEditorController.shared.tools ?? main.boostTools).debugZapShelf(hover: dict["zapHover"].flatMap(Int.init), unzap: dict["zapUnzap"].flatMap(Int.init), press: dict["zapPress"])
            return true
        }
        return false
    }

    /// The row can take a list sync to reflect the command. Even on timeout, hover it again and report its actual state.
    private func readTabCard(_ row: TabRowView, label: String, field: String, when state: KeyPath<TabRowModel, Bool>) {
        Task { @MainActor in
            var waits = 0
            while row.model?[keyPath: state] != true, waits < 100 {
                waits += 1
                try? await Task.sleep(for: .milliseconds(5))
            }
            row.list?.debugHover(row)
            CraLog.note("tab hover card \(label): \(TabHoverCardController.shared.readout) \(field)=\(row.model?[keyPath: state] == true ? 1 : 0)")
        }
    }

    /// Chromium puts its frames under the page's view, which the engine puts in the card
    /// whole (its container view).
    private func pageDrawingReadout(for id: UUID?) -> String {
        guard let id, let runtime = main.browsers.runtime(for: id), let window = main.window,
              let pane = main.browsers.paneHost?(id), pane.window === window else { return "inCard=0 drawn=0" }
        let views = runtime.pageViews
        guard let compositor = views.first, let input = views.last,
              views.allSatisfy({ $0.superview === pane }) else { return "inCard=0 drawn=0" }
        guard !compositor.isHiddenOrHasHiddenAncestor, !compositor.visibleRect.isEmpty,
              let page = EmbeddedPages.renderView(in: input), !page.isHiddenOrHasHiddenAncestor,
              !page.visibleRect.isEmpty, let layer = page.layer else { return "inCard=1 drawn=0" }

        // A live remote frame can have zero-sized host bounds. Check the view's visible area above.
        func frameHost(in root: CALayer) -> CALayer? {
            guard !root.isHidden, root.opacity > 0 else { return nil }
            if String(describing: type(of: root)) == "CALayerHost" { return root }
            for child in root.sublayers ?? [] {
                if let host = frameHost(in: child) { return host }
            }
            return nil
        }

        // #1431: the frame can be shifted even when the page's view is in the right place.
        let embedded = compositor !== input
        let host = (embedded ? compositor.layer : layer).flatMap { frameHost(in: $0) }
        let inCard = page.convert(page.bounds, to: embedded ? pane : input)
        var line = "inCard=1 drawn=\(host == nil ? 0 : 1) view=\(Int(inCard.minX)),\(Int(inCard.minY)) \(Int(page.bounds.width))x\(Int(page.bounds.height))"
        if let host {
            let frame = host.convert(host.bounds, to: layer)
            let top = layer.isGeometryFlipped || page.isFlipped ? frame.minY : layer.bounds.height - frame.maxY
            line += " host=\(Int(frame.minX)),\(Int(top)) \(Int(frame.width))x\(Int(frame.height))"
        }
        return line
    }
}
