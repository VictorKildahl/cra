import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

/// cra://debug, part 6 of 6 (AppDelegate.handleInternalURL runs them in order). One long case,
/// split so that an edit compiles one part, not all of AppDelegate (docs/development.md).
extension AppDelegate {
    /// True when one of its commands took the URL, false to go on to the next part.
    func debugURL6(_ u: URL, _ dict: [String: String]) -> Bool {
        // spaceLock=<label>[&window=<n>] (#929): "space lock <label>: Private locked in front, sidebar lock, page lock, pages 0,
        // agents 1, players 0, little 0 of 1, title Private": the space in front, what stands in the sidebar and on the page, how
        // many of the space's pages show, how many tabs agents reach, player cards, Little Windows on screen, window title.
        if let label = dict["spaceLock"] {
            CraLog.note("space lock \(label): \(debugSpaceLock(debugWindow(dict)))")
            return true
        }
        // spaceLockAnswer=yes|no|noPassword|failed: what the Touch ID prompt answers, in a copy started with CRA_DATA_DIR only.
        if let answer = dict["spaceLockAnswer"] {
            SpaceLockPrompt.testAnswer = SpaceLockPrompt.TestAnswer(rawValue: answer)
            return true
        }
        // spaceLockDo=lock|lockNow|remove|press|pagePress[&window=<n>]: Lock Space (its dialog), Lock Space Now and Remove Space Lock on the
        // space in front; the Unlock button in the sidebar or on the page pressed.
        if let what = dict["spaceLockDo"] {
            let w = debugWindow(dict), id = w.focusedSpaceID
            switch what {
            case "lock": if let s = store.space(id) { lockSpace(s, over: w.window) }
            case "lockNow": store.lock(space: id)
            case "remove": removeSpaceLock(id)
            case "press": w.debugLockViews.first { $0 !== w.lockedPage }?.debugPress()
            case "pagePress": w.lockedPage?.debugPress()
            default: return false
            }
            return true
        }
        // sidebarWidth=<points>[&window=<n>]: that window's sidebar as wide as a drag of its edge leaves it, inside Arc's
        // range (SidebarWidth): "sidebar width: 164 pt". The card for old tabs stacks its buttons on a narrow one (#2362).
        if let points = dict["sidebarWidth"].flatMap(Double.init) {
            let w = debugWindow(dict)
            let width = CGFloat(SidebarWidth.clamped(points))
            w.shell.sidebarWidth = width
            w.shell.layoutSubtreeIfNeeded()
            store.prefs.sidebarWidth = Double(width)
            CraLog.note("sidebar width: \(Int(width)) pt")
            return true
        }
        // oldTabsCard=<label>[&window=<n>]: the sidebar's card for old tabs in that window (OldTabsCard), and the settings
        // of its Space's profile: "old tabs card <label>: 12 tabs, dontAskAgain=no, icons=10+2, text=whole, buttons=side,
        // links=side in Home; ask onceAWeek, archive never", or "none in Home; …" (also while an update or sharing card
        // stands in its place).
        if let label = dict["oldTabsCard"] {
            let w = debugWindow(dict)
            let space = store.focusedSpace(window: w.windowID)
            let archive = switch store.settings.autoArchive(profileID: space.profileID) {
            case .never: "never"
            case .after(let t): t.rawValue
            }
            CraLog.note("old tabs card \(label): \((w.shell.sidebarHost as? SidebarView)?.debugOldTabsCard ?? "no sidebar") in \(space.title); "
                + "ask \(store.settings.askToCleanUpTabs(profileID: space.profileID).rawValue), archive \(archive)")
            return true
        }
        // oldTabsCardIcons=<label>[&window=<n>]: the icons that card shows, each held against what the tab's row draws now:
        // "old tabs card icons <label>: dark, 10 shown, 10 as their rows, 1 light" (one a glyph turned light), or "none".
        if let label = dict["oldTabsCardIcons"] {
            let sidebar = debugWindow(dict).shell.sidebarHost as? SidebarView
            CraLog.note("old tabs card icons \(label): \(sidebar?.debugOldTabsCardIcons ?? "no sidebar")")
            return true
        }
        // oldTabsCardPress=notNow|cleanUpOnce|cleanUpDaily|dontAskAgain|close[&window=<n>]: that button of the card for old
        // tabs, pressed as its click does ("close" is the ✕), which logs "old tabs card: <answer>, <n> tabs archived";
        // "old tabs card press <button>: no such button" when the card shows none.
        if let button = dict["oldTabsCardPress"] {
            if (debugWindow(dict).shell.sidebarHost as? SidebarView)?.debugPressOldTabsCard(button) != true {
                CraLog.note("old tabs card press \(button): no such button")
            }
            return true
        }
        // askToCleanUpTabs=onceADay|onceAWeek|never: the Default profile's Settings ▸ Profiles ▸ Ask to clean up tabs, as its
        // row sets it.
        if let v = dict["askToCleanUpTabs"], let ask = CleanUpTabsAsk(rawValue: v) {
            store.settings.setAskToCleanUpTabs(ask, profileID: nil)
            return true
        }
        // l10nMenus=<label>: the menu bar's titles, two levels down, that aren't in the pseudo-language
        // (CRA_PSEUDO_L10N=1, scenario l10n-pseudo, #240), and how many items do nothing (dead: an item made for an
        // action id Cra doesn't have). AppKit's own (Services, the window list) are left out.
        if let label = dict["l10nMenus"] {
            // AppKit's own rows, in the Mac's language whatever Cra's is, and the engine's name and number.
            let notOurs: Set<String> = ["Services", "Writing Tools", "AutoFill", "Start Dictation…", "Emoji & Symbols",
                                        EngineVersion.label(chromium: CraEngineRuntime.chromiumVersion())]
            var titles: [String] = [], dead: [String] = []
            func walk(_ menu: NSMenu, depth: Int) {
                guard menu !== NSApp.servicesMenu else { return }
                menu.delegate?.menuNeedsUpdate?(menu)
                for item in menu.items where !item.isSeparatorItem && !item.isHidden && !notOurs.contains(item.title) {
                    if menu === NSApp.windowsMenu, item.target is NSWindow { continue }
                    titles.append(item.title)
                    if item.action == nil, item.submenu == nil, item.title != L10n.tr("Websites will use:") { dead.append(item.title) }
                    if depth < 2, let sub = item.submenu { walk(sub, depth: depth + 1) }
                }
            }
            for (i, top) in (NSApp.mainMenu?.items ?? []).enumerated() {
                if i > 0 { titles.append(top.title) }
                if let sub = top.submenu { walk(sub, depth: 1) }
            }
            let left = L10nPseudo.untranslated(titles)
            CraLog.note("l10n menus \(label): language=\(L10n.language) titles=\(titles.count) dead=\(dead.count)\(dead.isEmpty ? "" : " " + dead.joined(separator: " | ")) untranslated=\(left.count)"
                        + (left.isEmpty ? "" : " " + left.prefix(60).joined(separator: " | ")))
            return true
        }
        // designGallery=<label>: whether cra://design's window is up and what it draws: "design gallery <label>: visible=1
        // sections=Corners,… radii=12 …" (docs/design-system.md).
        // designGalleryPNG=<path>: the whole gallery drawn at 2x into a PNG, a relative path inside the data folder:
        // "design gallery png: 1120x4200 filled=1 <path>" (filled=0: bare strips above and below it) or "design gallery png: failed".
        if let path = dict["designGalleryPNG"] {
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : AppPaths.supportDir.appendingPathComponent(path)
            DesignGalleryWindow.renderPNG(to: url) { size, filled in
                CraLog.note("design gallery png: " + (size.map { "\(Int($0.width))x\(Int($0.height)) filled=\(filled ? 1 : 0) \(path)" } ?? "failed"))
            }
            return true
        }
        if let label = dict["designGallery"] {
            CraLog.note("design gallery \(label): \(DesignGalleryWindow.shared.readout)")
            return true
        }
        // hiddenLibraryReveal=<0…1>: the Library held that far in from a hidden sidebar, and where
        // it, the page and the floating sidebar are; hiddenLibraryReveal=lift lets go.
        if let r = dict["hiddenLibraryReveal"] {
            main.debugHiddenLibraryReveal(CGFloat(Double(r) ?? 0), lift: r == "lift")
            return true
        }
        // globalHotkey=press: Cra's global shortcut (Open Little Window from any app) pressed, as AppKit hands the press on,
        // with Chrome's own global-shortcut handler there when an extension has a global command
        // (crash-global-hotkey-chrome-listener).
        // globalHotkey=key: the key New Little Window's shortcut registers on the layout in use (keyboardLayout=<id> sets a
        // scenario's), "global hotkey key: ⌥⌘N code=45", or code=none when it registers none (#2128).
        if dict["globalHotkey"] == "key" {
            let chord = GlobalShortcut.registrable(bindings.action("newLittleWindow")?.shortcuts ?? [], enabled: true)
            let code = chord.flatMap(GlobalHotkey.keyCode(for:))
            CraLog.note("global hotkey key: \(chord?.display ?? "none") code=\(code.map(String.init) ?? "none")")
            return true
        }
        if dict["globalHotkey"] == "press" {
            CraLog.note("global hotkey press: \(globalHotkey == nil ? "no handler" : "sent")")
            globalHotkey?.debugPress()
            return true
        }
        // axTabValue=1: an assistive app sets a text range as the value of the shown page's first role=tab element
        // (crash-accessibility-tab-set-selection): "page tab value: set on <title>|no tab".
        if dict["axTabValue"] == "1" {
            PageAccessibilityProbe.setRangeOnFirstTab { CraLog.note($0) }
            return true
        }
        // refreshSwap=<label>[&reset=1]: the last ↻ ⇄ ✕ swap's duration and timing curve, or "none" since a reset (#1733).
        if let label = dict["refreshSwap"] {
            if dict["reset"] == "1" { SymbolSwapLog.last = "none" }
            CraLog.note("refresh swap \(label): \(SymbolSwapLog.last)")
            return true
        }
        // refreshButton=<label>[&menuClick=<x>,<y>|none][&height=1]: the sidebar header's ↻ and the toolbar's, the turns the
        // double-headed ↻ has made so far, and where Developer Mode's ⌄ would open its menu for a press at that point of
        // it (its own coordinates, as AppKit gives them) or for one from Accessibility, and the header ↻'s height (#1733).
        if let label = dict["refreshButton"] {
            let sidebar = main.shell.sidebarHost as? SidebarView
            let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView
            let spins = sidebar?.debugRefreshSpins ?? []
            var menu = ""
            if let click = dict["menuClick"] {
                let xy = click.split(separator: ",").compactMap { Double($0) }
                let p = sidebar?.debugChevronMenuPoint(click: xy.count == 2 ? NSPoint(x: xy[0], y: xy[1]) : nil)
                menu = " menuAt=" + (p.map { "\(Int($0.x)),\(Int($0.y))" } ?? "no chevron")
            }
            CraLog.note("refresh button \(label): sidebar=\(sidebar?.debugReloadGlyph ?? "-") toolbar=\(bar?.debugReloadSymbol ?? "-") "
                + "spins=\(spins.isEmpty ? "none" : spins.joined(separator: ","))" + menu
                + (dict["height"] != nil ? " height=\(String(format: "%.1f", sidebar?.debugReloadHeight ?? 0))" : ""))
            return true
        }
        // topBarCost=<label>[&passes=<n>] (#2260): what n more passes over the sidebar's top bar (default 20) cost with nothing
        // changed: "pins=<extensions in its field> symbols=<symbol images built> fonts=<badge fonts built>".
        if let label = dict["topBarCost"] {
            let passes = Int(dict["passes"] ?? "") ?? 20
            CraLog.note("top bar cost \(label): \((main.shell.sidebarHost as? SidebarView)?.debugTopBarCost(passes: passes) ?? "no sidebar")")
            return true
        }
        if let id = dict["extensionToolbarClick"], let w = main.window,
           let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView,
           let frame = bar.extensionButtonFrameOnScreen(id) {
            TestGesture.click(at: w.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: w)
            return true
        }
        // The real buttons under the pointer, not a call to movePinned: all three pin surfaces route the same drag.
        if dict["dragPin"] != nil || dict["pinOrder"] != nil || dict["pinKey"] != nil || dict["pinAX"] != nil, let w = main.window, let root = w.contentView {
            root.layoutSubtreeIfNeeded()
            func pins(in view: NSView) -> [ToolbarGlyphButton] {
                guard !view.isHiddenOrHasHiddenAncestor, !view.shownRect.isEmpty else { return [] }
                if let b = view as? ToolbarGlyphButton, b.pinIdentity?() != nil { return [b] }
                return view.subviews.flatMap { pins(in: $0) }
            }
            let buttons = pins(in: root)
            func point(_ b: ToolbarGlyphButton) -> NSPoint {
                b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
            }
            if let pair = dict["dragPin"]?.split(separator: ",").map(String.init), pair.count == 2,
               let source = buttons.first(where: { $0.pinIdentity?()?.id == pair[0] }) {
                let from = point(source)
                let target = buttons.first { $0.superview === source.superview && $0.pinIdentity?()?.id == pair[1] }
                if pair[1] == "cancel" || target != nil {
                    let to = target.map(point) ?? NSPoint(x: root.bounds.midX, y: root.bounds.midY)
                    TestGesture.drag(from: from, by: NSPoint(x: to.x - from.x, y: to.y - from.y), steps: 12, in: w)
                } else { CraLog.note("pin drag: missing target") }
            } else if let pair = dict["pinKey"]?.split(separator: ",").map(String.init), pair.count == 2,
                      let source = buttons.first(where: { $0.pinIdentity?()?.id == pair[0] }),
                      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil,
                                                  characters: pair[1] == "left" ? "\u{F702}" : "\u{F703}",
                                                  charactersIgnoringModifiers: pair[1] == "left" ? "\u{F702}" : "\u{F703}",
                                                  isARepeat: false, keyCode: pair[1] == "left" ? 123 : 124) {
                source.keyDown(with: event)
            } else if let pair = dict["pinAX"]?.split(separator: ",").map(String.init), pair.count == 2,
                      let source = buttons.first(where: { $0.pinIdentity?()?.id == pair[0] }) {
                let name = L10n.tr(pair[1] == "left" ? "Move Left" : "Move Right")
                let action = source.accessibilityCustomActions()?.first { $0.name == name }
                let moved = action?.handler?() ?? false
                CraLog.note("pin AX \(pair[1]): \(moved ? "moved" : "unavailable") label=\(source.accessibilityLabel() ?? "")")
            } else if let label = dict["pinOrder"] {
                let shown = buttons.sorted {
                    let a = point($0), b = point($1)
                    return abs(a.y - b.y) < 1 ? a.x < b.x : a.y > b.y
                }.compactMap { $0.pinIdentity?()?.id }
                let saved = ExtensionStore.shared.pinnedIDs(inProfile: main.profileDirectoryName)
                CraLog.note("pin order \(label): shown=\(shown.joined(separator: ",")) saved=\(saved.joined(separator: ","))")
            } else { CraLog.note("pin drag: missing source") }
            return true
        }
        if let id = dict["extensionAction"] { main.runExtensionAction(id); return true }
        // extensionsMenuPick=<id>: the extension's row in the menu bar's Extensions menu, picked (#2434).
        if let id = dict["extensionsMenuPick"] {
            let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.delegate is ExtensionsMenu }
            menu.map { $0.delegate?.menuNeedsUpdate?($0) }
            let row = menu?.items.firstIndex { $0.representedObject as? String == id }
            if let row { menu?.performActionForItem(at: row) }
            CraLog.note("extensions menu pick \(id.prefix(8)): \(row == nil ? "no such row" : "picked")")
            return true
        }
        // pinnedButtons=<label>: the focused bar's pinned extensions, on or dimmed (a WebKit page dims those without a popup).
        if let label = dict["pinnedButtons"] {
            let bar = main.shell.focusedCard?.toolbarHost as? PaneToolbarView
            CraLog.note("pinned buttons \(label): \(bar.map { $0.debugPinnedExtensionStates.isEmpty ? "none" : $0.debugPinnedExtensionStates } ?? "no bar")")
            return true
        }
        // What the side panel's close button does (scripts/scenario.sh).
        if dict["sidePanel"] == "close" { main.sidePanel.hide(); return true }
        // A click in the side panel's page: it takes the focus (sidePanel=focus).
        if dict["sidePanel"] == "focus" { main.sidePanel.debugFocus(); return true }
        // sidePanelFocus=<label>: whether the side panel, the web page, or neither currently holds keyboard focus (#2350).
        if let label = dict["sidePanelFocus"] {
            CraLog.note("side panel focus \(label): \(main.debugSidePanelFocusHolder)")
            return true
        }
        // An expression's value in the side panel's page, to cra.log (a relaunched Cra's stdout isn't kept).
        if let js = dict["sidePanelJS"] { main.sidePanel.debugEvaluate(js); return true }
        // sidePanelHeaderAboveOn=1|0: Settings ▸ Extensions ▸ Side panels ▸ "Show the side panel's name above its page"
        // switched. sidePanelLook=<label>: "side panel look <label>: setting=<0|1> look=… panel=… header=… card=… page=…
        // round=… gap=…", the front window's panel as laid out (ShellView.sidePanelReadout).
        if let v = dict["sidePanelHeaderAboveOn"] { store.settings.sidePanelHeaderAbove = v == "1"; return true }
        // extensionPopupsAttachedOn=1|0: Settings ▸ Extensions ▸ Popups ▸ "Attach popups to their icon" switched (#1379).
        if let v = dict["extensionPopupsAttachedOn"] { store.settings.extensionPopupsAttachedToIcon = v == "1"; return true }
        // extensionPageWindow=<label>: "extension page window <label>: closed", or "popover tip over <id>" / "window".
        if let label = dict["extensionPageWindow"] { main.debugExtensionPageWindow(label); return true }
        if let label = dict["sidePanelLook"] {
            CraLog.note("side panel look \(label): setting=\(store.settings.sidePanelHeaderAbove ? 1 : 0) \(main.shell.sidePanelReadout)")
            return true
        }
        if let path = dict["exportDiagnostics"] {
            Diagnostics.export(windows: mainWindows, store: store, to: URL(fileURLWithPath: path))
            return true
        }
        if let step = dict["floatingSpaceMenu"] {
            main.testFloatingSpaceMenu(step: step)
            return true
        }
        // floatingSidebarPiP=<label> (#1844): for 3 s, every 50 ms, whether another app's window at the system Picture in
        // Picture window's level is over the floating sidebar's panel where they meet. "floating sidebar pip <label>:
        // samples=<n> seen=<with that window up> covered=<with it over the sidebar> level=<the panel's, highest>".
        if let label = dict["floatingSidebarPiP"] {
            let pid = Int(ProcessInfo.processInfo.processIdentifier)
            var samples = 0, seen = 0, covered = 0, level = Int.min
            func sample() {
                guard let panel = main.floatingSidebar?.panelWindow, panel.windowNumber > 0 else { return }
                samples += 1
                level = max(level, panel.level.rawValue)
                let n = CGWindowID(panel.windowNumber)
                func bounds(_ w: [String: Any]) -> CGRect? {
                    (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
                }
                func isSystemPiP(_ w: [String: Any]) -> Bool {
                    (w[kCGWindowLayer as String] as? Int) == PictureInPictureReturn.systemWindowLevel && (w[kCGWindowOwnerPID as String] as? Int) != pid
                }
                let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
                if all.contains(where: isSystemPiP) { seen += 1 }
                let own = (CGWindowListCopyWindowInfo(.optionIncludingWindow, n) as? [[String: Any]])?.first.flatMap(bounds) ?? .zero
                let above = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, n) as? [[String: Any]] ?? []
                if above.contains(where: { isSystemPiP($0) && (bounds($0)?.intersects(own) ?? false) }) { covered += 1 }
            }
            for i in 0..<60 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) { sample() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.05) {
                CraLog.note("floating sidebar pip \(label): samples=\(samples) seen=\(seen) covered=\(covered) level=\(level == Int.min ? 0 : level)")
            }
            return true
        }
        // floatingSidebar=1 out, =0 away, =hold out and kept there whatever the pointer does (#424).
        // =release lets the pointer decide again without sending it away; =state:<step> logs it (#531).
        if let f = dict["floatingSidebar"], f.hasPrefix("state") { main.debugFloatingSidebarState(String(f.dropFirst(6))); return true }
        // floatingSidebar=still<label> (#635): whether the edge strip waits for the pointer to move.
        // restPointer (#635): the pointer rests where it is now, whatever the Mac's mouse does from here on.
        if dict["floatingSidebar"] == "restPointer" {
            main.floatingSidebar?.debugRestingPointer = NSEvent.mouseLocation
            CraLog.note("floating sidebar rest pointer: \(main.floatingSidebar == nil ? "no controller" : "resting")")
            return true
        }
        // A background scenario rests its pointer on the floating sidebar, without moving the real mouse.
        if dict["floatingSidebar"] == "restPointerSidebar" {
            let host = main.shell.sidebarHost
            if let sidebar = main.floatingSidebar, let window = host.window {
                let center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
                sidebar.debugRestingPointer = window.convertPoint(toScreen: host.convert(center, to: nil))
                CraLog.note("floating sidebar rest pointer: over the sidebar")
            }
            return true
        }
        // restPointerPage (#1094): the pointer rests over the page's right side, far from the sidebar, whatever the
        // Mac's mouse does from here on.
        if dict["floatingSidebar"] == "restPointerPage", let w = main.window {
            main.floatingSidebar?.debugRestingPointer = CGPoint(x: w.frame.maxX - 60, y: w.frame.midY)
            CraLog.note("floating sidebar rest pointer: \(main.floatingSidebar == nil ? "no controller" : "over the page")")
            return true
        }
        // restPointerEdge (#1229): the pointer arrives in the edge strip and rests there, whatever the Mac's mouse does.
        if dict["floatingSidebar"] == "restPointerEdge" {
            let uncovered = main.floatingSidebar?.debugRestAtEdge()
            CraLog.note("floating sidebar rest pointer: \(uncovered.map { "at the edge (uncovered=\($0 ? 1 : 0))" } ?? "no controller")")
            return true
        }
        // edgePoint (#2594): where scenario.sh's `click sidebar-edge` takes the real pointer, in the strip a hidden sidebar
        // comes out at, halfway down the window: "sidebar edge point: <x> <y>", top-left screen points.
        if dict["floatingSidebar"] == "edgePoint" {
            guard let w = main.window, let top = NSScreen.screens.first?.frame.maxY else { CraLog.note("sidebar edge point: none"); return true }
            let x = main.shell.sidebarSide == .right ? w.frame.maxX - 2 : w.frame.minX + 1
            CraLog.note("sidebar edge point: \(Int(x)) \(Int(top - w.frame.midY))")
            return true
        }
        if dict["floatingSidebar"] == "stillreset" { main.floatingSidebar?.debugPointerMoved(); return true }
        if let f = dict["floatingSidebar"], f.hasPrefix("still") {
            CraLog.note("floating sidebar \(f): waits=\(main.floatingSidebar?.stillPointer == nil ? 0 : 1)")
            return true
        }
        // floatingSidebar=corners<label> (#1219): "floating sidebar corners<label>: panel=<pt> sidebar=<pt> edge=<w@alpha|none>",
        // the corner radius the panel's window is cut to, the sidebar's own and the outline the sidebar draws.
        if let f = dict["floatingSidebar"], f.hasPrefix("corners") {
            CraLog.note("floating sidebar \(f): \(main.floatingSidebar?.cornersReadout ?? "no controller")")
            return true
        }
        // floatingSidebar=retitle: AppKit lays the sidebar panel's title bar out again while it is out, as a screen
        // recording starting makes it (#1306).
        if dict["floatingSidebar"] == "retitle" { main.floatingSidebar?.debugRetitle(); return true }
        // floatingSidebar=pressZoom: its green button pressed, as a click does (#1175).
        if dict["floatingSidebar"] == "pressZoom" { main.floatingSidebar?.trafficLights?.debugPressZoom(); return true }
        // unusedKeys=<label>: how many key presses reached the end of a window's views with nothing taking them, where
        // macOS plays its alert sound, since the readout before (#2809). The first one starts the count. The sound
        // stays off from then on, for whoever is at the Mac.
        if let label = dict["unusedKeys"] { CraLog.note("unused keys \(label): \(UnusedKeyCount.take())") }
        // floatingSidebar=cancelOperation: Esc as AppKit gives it to the sidebar's panel when the panel has the keyboard
        // (after a click in it), cancelOperation: then keyDown:; a test copy behind other apps never has a key window (#1938).
        if dict["floatingSidebar"] == "cancelOperation", let panel = main.floatingSidebar?.panelWindow {
            panel.cancelOperation(nil)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                        isARepeat: false, keyCode: 53) {
                panel.keyDown(with: e)
            }
            return true
        }
        if dict["floatingSidebar"] == "release" { main.floatingSidebar?.heldOut = false; return true }
        // floatingSidebarSwipe=<label> (#2277): the start of a sideways two-finger swipe over the middle of the floating
        // sidebar, the events the space swipe's monitor lets by before it takes the gesture, handed to the browser window
        // as AppKit hands them: "floating sidebar swipe <label>: sent=<n> page=<events the page's view got>". The page's
        // history swipe starts on any of them.
        if let label = dict["floatingSidebarSwipe"] {
            guard let window = main.window, let root = main.floatingSidebar?.contentRoot, root.window === window else {
                CraLog.note("floating sidebar swipe \(label): no floating sidebar in the window")
                return true
            }
            let card = root.convert(root.bounds, to: nil)
            let (sent, page) = PageScrollCount.counting {
                SyntheticScroll.sideways(at: NSPoint(x: card.midX, y: card.midY), in: window)
            }
            CraLog.note("floating sidebar swipe \(label): sent=\(sent) page=\(page)")
            return true
        }
        // floatingPanels=<label>: the floating sidebar panels (sidebar and shadow) Cra still holds, in every window,
        // hidden or not: "floating panels <label>: live=<n> visible=<n>" (#1927: a closed window's stayed alive).
        if let label = dict["floatingPanels"] {
            let panels = NSApp.windows.filter { $0 is FloatingSidebarPanelBase }
            NSLog("Cra floating panels %@: live=%ld visible=%ld", label, panels.count, panels.filter(\.isVisible).count)
            return true
        }
        // floatingSidebar=pointerAway: the pointer left it, as the poll would find, so it goes unless something
        // keeps it out (FloatingSidebarKeepOut: its address being edited, #691).
        if dict["floatingSidebar"] == "pointerAway" { main.floatingSidebar?.requestAutomaticHide(); return true }
        // extensionPopup=<step>: whether an extension's popup is up and where it hangs (#531).
        if let step = dict["extensionPopup"] { main.debugExtensionPopup(step); return true }
        // windowActive=<label>: whether the front window draws active, "window active <label>: 1" or 0: inactive under its
        // extension's popup, as Arc's is (#2130).
        if let label = dict["windowActive"] {
            CraLog.note("window active \(label): \(main.shell.windowActive ? 1 : 0)")
            // Which window has the keys, and whether it is the popup's over this window.
            let popupKeys = main.window.map(ExtensionPopupWindow.holdsKeys(over:)) ?? false
            CraLog.note("window active \(label) keys: app=\(NSApp.isActive ? 1 : 0) popup=\(popupKeys ? 1 : 0) "
                        + "key=\(NSApp.keyWindow.map { NSStringFromClass(type(of: $0)) } ?? "none")")
            return true
        }
        if let f = dict["floatingSidebar"] {
            // window=<n>: that browser window (oldest first) instead of the one in use, as for one behind (#1081).
            let target: MainWindowController = dict["window"].flatMap(Int.init).flatMap { mainWindows.indices.contains($0) ? mainWindows[$0] : nil } ?? main
            CraLog.note("floating sidebar hook \(f): main\(mainWindows.firstIndex { $0 === target } ?? -1) sidebarShown=\(target.sidebarVisible ? 1 : 0) controller=\(target.floatingSidebar == nil ? 0 : 1)")
            target.floatingSidebar?.heldOut = f == "hold"
            if f == "1" || f == "hold" { target.floatingSidebar?.show(why: "a scenario") } else { target.floatingSidebar?.hide(animated: true) }
            return true
        }
        // Read the actual cover, with a unique label and the current gesture position for the scenario (#1404).
        if let label = dict["floatingSidebarOpacity"] {
            let swipe = String(format: "%.2f", main.sidebarUI.spaceSwipe)
            let cover = main.floatingSidebar?.backdropOpacityReadout ?? "no controller"
            CraLog.note("floating sidebar opacity \(label): swipe \(swipe), \(cover)")
            return true
        }
        // floatingSidebarColour=<label> (#1304): the floating sidebar's colour as composited, and the ground under it.
        if let label = dict["floatingSidebarColour"] {
            CraLog.note("floating sidebar colour \(label): \(main.floatingSidebar?.colourReadout ?? "no controller") active=\(main.shell.windowActive ? 1 : 0)")
            return true
        }
        // floatingSidebarCapture=<label> (#2276): "floating sidebar capture <label>: capture=<within|behind|none> drawn=<0|1>",
        // what the floating sidebar's calibrated ground blurs: the page under it in the browser window, or what is behind it.
        if let label = dict["floatingSidebarCapture"] {
            CraLog.note("floating sidebar capture \(label): \(main.floatingSidebar?.groundCaptureReadout ?? "no controller")")
            return true
        }
        // floatingSidebarBase=<label> (#1689): whether the opaque base is under the floating sidebar's capture.
        if let label = dict["floatingSidebarBase"] {
            CraLog.note("floating sidebar base \(label): \(main.floatingSidebar?.groundBaseReadout ?? "no controller")")
            return true
        }
        // webkitFullscreenBar=<label> (#1651): the WebKit page in front in its own full screen: whether WebKit has it in a
        // window of its own, whether that window is in full screen, and whether its bar has Cra's opaque backing behind
        // the lights (FullScreenTitleBarBacking.readout: opaque, clear or none; "-" without such a window).
        if let label = dict["webkitFullscreenBar"] {
            let w = (main.currentBrowser as? WebKitBrowser)?.ownFullscreenWindow
            let full = w?.styleMask.contains(.fullScreen) == true ? 1 : 0
            CraLog.note("webkit fullscreen bar \(label): own window=\(w == nil ? 0 : 1) fullscreen=\(full) backing=\(w.map { FullScreenTitleBarBacking.readout($0) } ?? "-")")
            return true
        }
        // floatingSidebarBaseTiming=<label> (#1689): how far into the last reveal the base was gone, its fade included.
        if let label = dict["floatingSidebarBaseTiming"] {
            CraLog.note("floating sidebar base timing \(label): \(main.floatingSidebar?.groundBaseTimingReadout ?? "no controller")")
            return true
        }
        if let label = dict["floatingSidebarGround"] {
            CraLog.note("floating sidebar ground \(label): \(main.floatingSidebar?.spaceGroundReadout ?? "none")")
            return true
        }
        if dict["floatingSidebarColourReference"] == "1" {
            main.floatingSidebar?.captureColourReference()
            return true
        }
        if let label = dict["floatingSidebarColourFrames"] {
            let time = min(4, max(0.25, dict["seconds"].flatMap(Double.init) ?? 2))
            let verify = dict["verifyTransition"] == "1"
            // onSwipe=1: the recording starts when the next Space swipe does, not now, so a swipe that a busy Mac
            // starts late is still recorded from its start to its settle (#1420: at a load of 240 the swipe began
            // 1.3 s into a 2.3 s recording, which then ended before the panel had settled).
            guard dict["onSwipe"] == "1", let controller = main else {
                main.floatingSidebar?.recordColour(label, seconds: time, verifyTransition: verify)
                return true
            }
            // Every 4 ms for up to 10 s.
            func poll(_ tries: Int) {
                guard tries > 0 else { CraLog.note("floating sidebar colour frames \(label): no swipe"); return }
                if controller.sidebarUI.spaceSwipeTracking {
                    controller.floatingSidebar?.recordColour(label, seconds: time, verifyTransition: verify)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.004) { poll(tries - 1) }
            }
            poll(2500)
            return true
        }
        if let label = dict["floatingSidebarTintCoverage"] {
            CraLog.note("floating sidebar tint coverage \(label): \(main.floatingSidebar?.tintCoverageReadout ?? "none")")
            return true
        }
        // frontWindow=<label> (#1081): which browser window (oldest first) is in front of the others.
        if let label = dict["frontWindow"] {
            let front = NSApp.orderedWindows.lazy.compactMap { w in self.mainWindows.firstIndex { $0.window === w } }.first
            CraLog.note("front window \(label): \(front.map { "main\($0)" } ?? "none") of \(mainWindows.count)")
            return true
        }
        // freeDescriptors=<n>: Cra can open n more files or pipes and no more, as after a long day of tabs and extensions
        // (crash-no-descriptors-left); freeDescriptors=all gives it its own limit back.
        if let free = dict["freeDescriptors"] {
            CraLog.note("free descriptors \(free): \(DescriptorRoom.leave(Int(free)))")
            return true
        }
        if let method = dict["bcdp"] {
            // To cra.log: a scenario reads it after a relaunch too, when stdout isn't kept (#299).
            CraEngineRuntime.sendBrowserDevToolsMethod(method, params: dict["params"] ?? "{}") { result, error in
                CraLog.note("bcdp \(method) → \(result ?? "error: \(error ?? "?")")")
            }
            return true
        }
        // nextPageMenuCommand=<IDC name>: the next page right-click runs that item of Chromium's menu
        // instead of showing it (#348: View Page Source); pair it with a right-click through cdp.
        if let name = dict["nextPageMenuCommand"] {
            NSLog("Cra next page menu command %@: %@", name, CraEngineRuntime.runNextPageMenuCommand(name) ? "set" : "unknown")
            return true
        }
        // menuShown=next: the next menu that opens logs its rows and closes. A page's right-click menu has to
        // open on screen, not only be built (#466: 0.1.44 built it and never showed it).
        if dict["menuShown"] == "next" {
            observeNextMenu()
            NSLog("Cra menu shown: waiting")
            return true
        }
        // pagePixel=<label>&x=<css px>&y=<css px>: the current page's colour there as drawn, a one-pixel
        // DevTools capture, logged as sRGB r/g/b (boost-tint, #602). full=1 takes it as Capture Full Page does
        // (captureBeyondViewport: WebKit's PDF of the page, #1857).
        if let label = dict["pagePixel"], let x = dict["x"].flatMap(Double.init), let y = dict["y"].flatMap(Double.init) {
            let beyond = dict["full"] == "1" ? "\"captureBeyondViewport\":true," : ""
            let params = "{\"format\":\"png\",\(beyond)\"clip\":{\"x\":\(x),\"y\":\(y),\"width\":1,\"height\":1,\"scale\":1}}"
            main.currentBrowser?.captureScreenshot(params: params) { result, error in
                guard let json = result?.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                      let base64 = object["data"] as? String, let png = Data(base64Encoded: base64),
                      let pixel = NSBitmapImageRep(data: png)?.converting(to: .sRGB, renderingIntent: .default)?.colorAt(x: 0, y: 0)
                else { CraLog.note("Cra page pixel \(label): none \(error ?? "")"); return }
                func byte(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
                CraLog.note("Cra page pixel \(label): \(byte(pixel.redComponent))/\(byte(pixel.greenComponent))/\(byte(pixel.blueComponent))")
            }
            return true
        }
        // pictureCopy=<label> (#2230): the toolbar colour of the current page from the engine's copy of its corner and from
        // a screenshot of the page, and the size of the thumbnail the engine copies. The two colours are the same.
        if let label = dict["pictureCopy"] {
            guard let browser = main.currentBrowser else { CraLog.note("Cra picture copy \(label): no page"); return true }
            let bar = ToolbarSampler.scrollbarWidth, canvas = ToolbarSampler.canvasHex, page = browser.copyablePictureSize
            let limit = CGSize(width: TabSwitcherMetrics.thumbnail.width * 2, height: TabSwitcherMetrics.thumbnail.height * 2)
            ToolbarSampler.copied(from: browser, scrollbarWidth: bar, canvas: canvas) { copied in
                ToolbarSampler.screenshot(of: browser, scrollbarWidth: bar, canvas: canvas) { shot in
                    func log(_ thumb: CGImage?) {
                        CraLog.note("Cra picture copy \(label): copied=\(copied?.hex ?? "none") screenshot=\(shot?.hex ?? "none") "
                            + "same=\(copied != nil && copied?.hex == shot?.hex ? 1 : 0) thumbnail=\(thumb.map { "\($0.width)x\($0.height)" } ?? "none")")
                    }
                    guard let copy = PagePicture.thumbnail(page: page, scale: 2, aspect: Double(limit.width / limit.height), limit: limit) else {
                        log(nil)
                        return
                    }
                    browser.copyPicture(copy) { log($0) }
                }
            }
            return true
        }
        // pageColours=<label>&seconds=<s>[&target=little|next]: the colours on screen at the centre of the current page,
        // of the next Little Window or Peek to open, or of the next page to be the one in front, every frame for that
        // long, as runs: a page opening on a
        // dark site shows Arc's canvas until it draws, never Chromium's white (X, 22 Nov). &at=<x>,<y>: that point,
        // in points from the page's top left, instead of its centre (#2332: the dark menu down a light page).
        // &until=<canvas>,<page>: it ends once the page has gone from the one colour and settled on the other, `seconds`
        // at the most: a fixed time ended before the page drew on a busy Mac.
        if let label = dict["pageColours"] {
            let seconds = dict["seconds"].flatMap(Double.init) ?? 3
            let at = dict["at"].map { $0.split(separator: ",").compactMap { Double($0) } }
                .flatMap { $0.count == 2 ? NSPoint(x: $0[0], y: $0[1]) : nil }
            let before = littleWindows.count
            let little = dict["target"] == "little"
            // Asked before the tab opens: asked after, a busy Mac heard it once the page had drawn (page-pre-frame-canvas).
            var other = dict["target"] == "next" ? main.currentBrowser?.containerView : nil
            WindowColourProbe.record(seconds: seconds, at: at, until: dict["until"], view: { [weak self] in
                guard let self else { return nil }
                if little { return self.littleWindows.count > before ? self.littleWindows.last?.browser?.containerView : nil }
                let shown = self.main.currentBrowser?.containerView
                guard shown != nil, shown !== other else { return nil }
                other = nil
                return shown
            }) { CraLog.note("Cra page colours \(label): \($0)") }
            return true
        }
        // pageSession=disconnect: the shown page's DevTools host loses the page, as Chrome does when it shows a
        // prerendered page in the tab (crash-page-enable-no-host).
        if dict["pageSession"] == "disconnect" {
            main.currentBrowser?.disconnectDevToolsHost { answer in
                CraLog.note("Cra page session disconnected: Page.enable on the old host → \(answer)")
            }
            return true
        }
        // dumpHungPage=1: what "Exit page" in Chrome's "Page Unresponsive" does before it ends the page: a crash report of
        // the page's process, written by Cra itself (crash-hung-page-dump-rosetta). `dumps`: the reports there are.
        if dict["dumpHungPage"] != nil {
            main.currentBrowser?.dumpHungPage { found in
                let files = FileManager.default.enumerator(at: AppPaths.supportDir, includingPropertiesForKeys: nil)
                let dumps = files?.compactMap { $0 as? URL }.filter { $0.pathExtension == "dmp" }.count ?? 0
                CraLog.note("Cra hung page dump: process=\(found ? "found" : "none") dumps=\(dumps)")
            }
            return true
        }
        // systemProfile=load: Chrome's System profile loads, as its profile picker loads it (crash-system-profile-downloads).
        if dict["systemProfile"] == "load" {
            CraEngineRuntime.loadSystemProfile { CraLog.note("Cra system profile loaded: \($0)") }
            return true
        }
        // linkHandlers=<label>: the sites each profile let open a kind of link, as Settings ▸ Links ▸ Websites… lists
        // them (#1103): "link handlers <label>: <profile> <host> <scheme> <detail> | …", or "none".
        // removeLinkHandler=<scheme>: Default's first site for that scheme removed, as that sheet's minus button.
        if let label = dict["linkHandlers"] {
            let rows = LinkHandlersView.groups(store: store).flatMap { g in g.sites.map { "\(g.name) \($0.host) \($0.scheme) \($0.detail)" } }
            CraLog.note("link handlers \(label): \(rows.isEmpty ? "none" : rows.joined(separator: " | "))")
            return true
        }
        // linkHandlersSheet=1: Settings ▸ Tabs & Links ▸ Behavior with its Websites… sheet up.
        if dict["linkHandlersSheet"] != nil {
            showSettingsWindow(on: SettingsPlace(.behavior))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NotificationCenter.default.post(name: LinkHandlersView.show, object: nil) }
            return true
        }
        if let scheme = dict["removeLinkHandler"] {
            if let site = LinkHandlersView.groups(store: store).first(where: { $0.profilePath == nil })?.sites.first(where: { $0.scheme == scheme }) {
                _ = LinkHandlersView.remove(site, profilePath: nil)
            } else {
                CraLog.note("link handlers: none for \(scheme):")
            }
            return true
        }
        // engineState=<label>: whether the engine works as it did before a quit was asked (#1090): "engine state
        // <label>: prefs=<1|0>" for a profile preference write (Default's profile.name, written back as it is), then
        // "engine state <label>: pipe=<ok|error|none>" once a browser-level DevTools call over the pipe answers.
        if let label = dict["engineState"] {
            let name = CraEngineRuntime.preference("profile.name", forProfile: nil)
            let prefs = name.map { CraEngineRuntime.setPreference("profile.name", json: $0, forProfile: nil) } ?? false
            CraLog.note("engine state \(label): prefs=\(prefs ? 1 : 0)")
            guard CraEngineRuntime.hasBrowserDevTools() else { CraLog.note("engine state \(label): pipe=none"); return true }
            CraEngineRuntime.sendBrowserDevToolsMethod("Browser.getVersion", params: "{}") { result, _ in
                CraLog.note("engine state \(label): pipe=\(result != nil ? "ok" : "error")")
            }
            return true
        }
        // browserCdp=<method>&params=<json>: a method on the browser's own DevTools target (PWA.*, Browser.*).
        // installApp=<name>: Install Page as App… on the page in front, past its sheet, under that name (#470);
        // the log says what the engine read ("install app: ...") and how it went.
        if let name = dict["installApp"] {
            guard let b = main.currentBrowser else { CraLog.note("install app: no page"); return true }
            b.prepareAppInstall { info in
                MainActor.assumeIsolated {
                    guard let info else { CraLog.note("install app: can't install"); return }
                    let suggested = WebAppName.suggested(title: info["name"] as? String ?? "", url: info["startURL"] as? String ?? "")
                    CraLog.note("install app: read name \"\(info["name"] as? String ?? "")\" suggested \"\(suggested)\" manifest=\(info["hasManifest"] as? Bool ?? false) icon=\((info["icon"] as? Data)?.count ?? 0) scope \(info["scope"] as? String ?? "?")")
                    b.finishAppInstall(named: name.isEmpty ? suggested : name) { id in
                        MainActor.assumeIsolated {
                            CraLog.note("install app: \(id.map { "installed \($0)" } ?? "failed")")
                            InstalledApps.shared.reload()
                        }
                    }
                }
            }
            return true
        }
        // clickInApp=<css selector>: a mouse click (with the user gesture a link needs) on that element of the open
        // app window's page, over the browser's DevTools pipe; "app click: ..." says where it went (#470).
        // With inFloating=1 (pip= is the picture in picture readout), in the floating window the app's page opened (#1914).
        if let selector = dict["clickInApp"] { Self.clickInApp(selector: selector, inPictureInPicture: dict["inFloating"] != nil); return true }
        // installedApps=1 logs the list; openApp=<name> opens one; removeApp=<name> removes it (#470).
        if dict["installedApps"] != nil { InstalledApps.shared.reload(); return true }
        if let name = dict["openApp"] {
            InstalledApps.shared.reload()
            if let app = InstalledApps.shared.apps.first(where: { $0.app.name == name }) { InstalledApps.shared.open(app) } else { CraLog.note("installed apps: no \(name)") }
            return true
        }
        if let name = dict["removeApp"] {
            InstalledApps.shared.reload()
            if let app = InstalledApps.shared.apps.first(where: { $0.app.name == name }) { InstalledApps.shared.remove(app) } else { CraLog.note("installed apps: no \(name)") }
            return true
        }
        if let method = dict["browserCdp"] {
            guard CraEngineRuntime.hasBrowserDevTools() else { CraLog.note("Cra browser cdp \(method) → no pipe"); return true }
            CraEngineRuntime.sendBrowserDevToolsMethod(method, params: dict["params"] ?? "{}") { result, error in
                CraLog.note("Cra browser cdp \(method) → \(result ?? "error: \(error ?? "?")")")
            }
            return true
        }
        if let method = dict["cdp"] {
            // target=little: the newest Little Window's (or Peek's) page; tab=<id>: that tab's page; window=<n>: that
            // browser window (oldest first) instead of the one in use, as for a page in a window behind. pane=<n>: the
            // selected split's pane n, from 0 at the left, as split= lists them, focused or not (#1771).
            let target: MainWindowController = dict["window"].flatMap(Int.init).flatMap { mainWindows.indices.contains($0) ? mainWindows[$0] : nil } ?? main
            let panes = target.selectedTab.map { store.paneTabIDs(for: $0.id) } ?? []
            let pane = dict["pane"].flatMap(Int.init).flatMap { panes.indices.contains($0) ? panes[$0] : nil }
            let tab = (dict["tab"].flatMap(UUID.init(uuidString:)) ?? pane).flatMap { target.browsers.runtime(for: $0)?.browser }
            let b = dict["target"] == "little" ? littleWindows.last?.browser : tab ?? target.currentBrowser
            b?.sendDevToolsMethod(method, params: dict["params"] ?? "{}") { result, error in
                CraLog.note("Cra cdp \(method) → \(result ?? "error: \(error ?? "?")")")
            }
            return true
        }
        // pluginFetch=<url>: the session fetch a live folder's plug-in makes; logs what the plug-in would see.
        // json=<body> posts that instead of a GET, as the Documents folder asks Notion (#1918).
        if let url = dict["pluginFetch"] {
            let kind = dict["json"] == nil ? "fetch" : "post"
            let seen: (Int, String, String, String) -> Void = { status, finalURL, _, body in
                CraLog.note("plugin \(kind) status=\(status) body=\(body.isEmpty ? "empty" : "\(body.count) chars") url=\(finalURL)")
            }
            if let json = dict["json"] {
                CraEngineRuntime.postPluginURL(url, json: json, headers: nil, profilePath: nil, completion: seen)
            } else {
                CraEngineRuntime.fetchPluginURL(url, headers: nil, profilePath: nil, completion: seen)
            }
            return true
        }
        // glyphs=<View[,n]>: the sidebar glyph buttons in that view (as `snapshot` finds it), each as
        // its symbol and tip: a live folder's key or warning (#521). symbolSize=<pt> also reports the weight
        // for regular, medium and semibold SF Symbols of that size. press=1 then clicks the first.
        // click=1 clicks the first at its middle through the event queue, as clickAt's click, so the
        // app's mouse-down monitors see it as well (a Spaces card's brush with its theme editor open).
        if let spec = dict["glyphs"] {
            var buttons: [SidebarGlyphButton] = []
            func walk(_ v: NSView) {
                if let b = v as? SidebarGlyphButton, !b.isHidden { buttons.append(b) }
                v.subviews.forEach(walk)
            }
            if let view = ViewSnapshot.find(spec, in: main.window) { walk(view) }
            CraLog.note("Cra glyphs \(spec): \(buttons.map(\.debugReadout).joined(separator: " | "))")
            if let pointSize = dict["symbolSize"].flatMap(Double.init), pointSize.isFinite, pointSize > 0 {
                let namedWeights: [(String, NSFont.Weight)] = [("regular", .regular), ("medium", .medium), ("semibold", .semibold)]
                let configurations = namedWeights.map { name, weight in
                    (name, NSImage.SymbolConfiguration(pointSize: CGFloat(pointSize), weight: weight))
                }
                let weights = buttons.map { button in
                    configurations.first { button.debugSymbolConfiguration == $0.1 }?.0 ?? "other"
                }
                CraLog.note("Cra glyph weights \(spec): \(weights.joined(separator: " | "))")
            }
            if dict["press"] == "1" { buttons.first?.action() }
            if dict["click"] == "1", let b = buttons.first, let w = b.window {
                let r = b.convert(b.bounds, to: nil)
                TestGesture.click(at: NSPoint(x: r.midX, y: r.midY), in: w)
            }
            if let label = dict["closeAlignment"] {
                let offsets = buttons.compactMap { $0.debugCloseAlignment() }
                CraLog.note("Cra close alignment \(label): " + offsets.joined(separator: " | "))
            }
            return true
        }
        // hoverPointer=<x>,<y> (#1546): hover checks see the pointer there, in the window's points from its top-left
        // corner, without the real one moving; every hover view in the window re-checks at once. hoverPointer=real
        // gives them the real pointer back.
        if let at = dict["hoverPointer"], let w = main.window {
            let xy = at.split(separator: ",").compactMap { Double($0) }
            if xy.count == 2 {
                let p = NSPoint(x: xy[0], y: (w.contentView?.bounds.height ?? 0) - xy[1])
                PointerHover.pointer = { win in win === w ? p : win.convertPoint(fromScreen: w.convertPoint(toScreen: p)) }
            } else {
                PointerHover.useRealPointer()
            }
            PointerHover.sweep(window: w)
            CraLog.note("hover pointer \(at)")
            return true
        }
        // hovered=<label> (#1546): the window's hover views that show their hover, "Class@x,y" (their middle, from the
        // window's top-left corner), and all=1 every hover view, hovered or not, with its size.
        if let label = dict["hovered"], let w = main.window, let root = w.contentView?.superview ?? w.contentView {
            let h = w.contentView?.bounds.height ?? 0
            var shown: [String] = []
            func walk(_ v: NSView) {
                if let hv = v as? PointerHovering, dict["all"] == "1" || hv.pointerHovered {
                    let f = v.convert(v.bounds, to: nil)
                    var size = dict["all"] == "1" ? " \(Int(f.width))x\(Int(f.height))\(hv.pointerHovered ? " on" : "")" : ""
                    if dict["why"] == "1", let vw = v.window {
                        let lp = v.convert(PointerHover.pointer(vw), from: nil), r = hv.pointerHoverRect
                        size += " p=\(Int(lp.x)),\(Int(lp.y)) r=\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width))x\(Int(r.height)) in=\(PointerHover.inside(hv))"
                    }
                    shown.append("\(type(of: v))@\(Int(f.midX)),\(Int(h - f.midY))\(size)")
                }
                v.subviews.forEach(walk)
            }
            walk(root)
            for child in w.childWindows ?? [] { if let r = child.contentView { walk(r) } }
            CraLog.note("hovered \(label): \(shown.isEmpty ? "none" : shown.joined(separator: " | "))")
            return true
        }
        // libraryScroll=<points> (#1546): the shown Library page's list scrolled down that far, as a trackpad scrolls it,
        // the pointer resting.
        if let by = dict["libraryScroll"].flatMap(Double.init), let root = main.window?.contentView {
            func list(_ v: NSView, inLibrary: Bool) -> NSScrollView? {
                let inside = inLibrary || v is LibraryView
                if inside, let s = v as? NSScrollView, s.documentView is NSTableView, !s.isHiddenOrHasHiddenAncestor { return s }
                for sub in v.subviews { if let s = list(sub, inLibrary: inside) { return s } }
                return nil
            }
            guard let scroll = list(root, inLibrary: false) else { CraLog.note("library scroll: no list"); return true }
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y + by))
            scroll.reflectScrolledClipView(clip)
            CraLog.note("library scroll: \(Int(clip.bounds.origin.y))")
            return true
        }
        // What the command bar would list for the text (rows, the Tab scope, the search), without opening it.
        if let text = dict["suggest"] {
            let engine = main.commandBar.engine
            engine.resetIndex()
            let r = engine.suggestions(for: text, mode: .newTab, currentTabID: store.selectedTabID)
            let rows = r.items.map { "\($0.kind) \($0.title) \($0.url ?? "")" }.joined(separator: " | ")
            // Into cra.log as well, so a scenario reads it after a relaunch too (#1057).
            CraLog.note("Cra suggest \(text) → scope=\(r.scope.map { "\($0.name) \($0)" } ?? "none") search=\(engine.searchURL(text)) rows=\(rows)")
            engine.resetIndex()
            return true
        }
        // folder=<id>,1 opens a folder, ,0 closes it (its glyph turns as a click's does).
        if let f = dict["folder"]?.split(separator: ","), f.count == 2, let id = UUID(uuidString: String(f[0])) {
            store.setExpanded(id, f[1] == "1")
            return true
        }
        // spacesStripSwipe=<label>: a sideways trackpad swipe over the first card's list on Library ▸ Spaces, with
        // the events a real one has that move more down than across, handed to the list as AppKit hands them
        // (#1022): "spaces strip swipe <label>: own=<events the list kept> up=<sent on to the row> moved=<pt>".
        if let label = dict["spacesStripSwipe"] {
            func find<T: NSView>(_ v: NSView, _ t: T.Type) -> T? { (v as? T) ?? v.subviews.lazy.compactMap { find($0, t) }.first }
            guard let root = main.window?.contentView, let strip = find(root, SpacesStripScrollView.self),
                  let list = strip.documentView.flatMap({ find($0, SidebarListScrollView.self) }) else {
                CraLog.note("spaces strip swipe \(label): no cards"); return true
            }
            let before = strip.contentView.bounds.origin.x
            SidebarListScrollView.debugRoutes = (0, 0)
            // CG's phases: began 1, changed 2, ended 4, may begin 128; momentum: begin 1, continue 2, end 3.
            let steps: [(dx: Int32, dy: Int32, phase: Int64, momentum: Int64)] = [
                (0, 0, 128, 0), (-6, 1, 1, 0), (-8, 0, 2, 0), (-1, 2, 2, 0), (-9, 1, 2, 0), (0, 1, 2, 0), (-7, 0, 2, 0),
                (0, 0, 4, 0), (-6, 0, 0, 1), (-3, 0, 0, 2), (-1, 2, 0, 2), (0, 0, 0, 3),
            ]
            for s in steps {
                guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: s.dy, wheel2: s.dx, wheel3: 0)
                else { continue }
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setIntegerValueField(CGEventField(rawValue: 99)!, value: s.phase)
                cg.setIntegerValueField(CGEventField(rawValue: 123)!, value: s.momentum)
                cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(s.dy))
                cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(s.dx))
                if let e = NSEvent(cgEvent: cg) { list.scrollWheel(with: e) }
            }
            let r = SidebarListScrollView.debugRoutes
            CraLog.note("spaces strip swipe \(label): own=\(r.own) up=\(r.up) moved=\(Int(strip.contentView.bounds.origin.x - before))")
            return true
        }
        // spaceNamePoint=1: "space name point: <x> <y>", the middle of the focused space's name on screen (top-left
        // screen points, as rowPoint), where a real drag lets a tab go (#1014).
        if dict["spaceNamePoint"] != nil {
            let sid = store.focusedSpaceID
            func headers(_ v: NSView) -> [SpaceHeaderView] { ((v as? SpaceHeaderView).map { [$0] } ?? []) + v.subviews.flatMap(headers) }
            guard let header = main.window?.contentView.map(headers)?.first(where: { $0.spaceID == sid && $0.window != nil && !$0.isHidden }),
                  let w = header.window, let screen = w.screen ?? NSScreen.screens.first else { CraLog.note("space name point: none"); return true }
            let r = w.convertToScreen(header.convert(header.bounds, to: nil))
            let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
            CraLog.note("space name point: \(Int(r.midX)) \(Int(top - r.midY))")
            return true
        }
        // spaceHeaderHover=<label> (#2116): "space header hover <label>: lit=0|1", whether the focused space's header draws as
        // under the pointer.
        if let label = dict["spaceHeaderHover"] {
            let sid = store.focusedSpaceID
            func headers(_ v: NSView) -> [SpaceHeaderView] { ((v as? SpaceHeaderView).map { [$0] } ?? []) + v.subviews.flatMap(headers) }
            let header = main.window?.contentView.map(headers)?.first { $0.spaceID == sid && $0.window != nil && !$0.isHidden }
            CraLog.note("space header hover \(label): " + (header.map { "lit=\($0.debugHovering ? 1 : 0)" } ?? "none"))
            return true
        }
        // dropOnSpaceName=1: the open tab let go on the focused space's name, as a drag there does (#1014): the
        // header's own decision and drop, without the drag session.
        if dict["dropOnSpaceName"] != nil {
            let sid = store.focusedSpaceID
            func headers(_ v: NSView) -> [SpaceHeaderView] { ((v as? SpaceHeaderView).map { [$0] } ?? []) + v.subviews.flatMap(headers) }
            let header = main.window?.contentView.map(headers)?.first { $0.spaceID == sid && $0.window != nil && !$0.isHidden }
            let open = store.selectedTabID(in: sid)
            let rows = open.flatMap { header?.dropRows(for: $0) }
            if let rows { header?.pinDropped(rows) } else { CraLog.note("space name drop: refused") }
            if let space = store.space(sid) {
                CraLog.note("space name drop: open pinned=\(open.map(store.isPinned) == true ? 1 : 0) listed=\(store.listedPinnedItems(in: space).count)")
            }
            return true
        }
        // collapsePinned=1 collapses the focused space's pinned tabs, 0 expands them (a header click).
        if let v = dict["collapsePinned"] {
            let sid = store.focusedSpaceID
            if store.isPinnedCollapsed(sid) != (v == "1") { store.togglePinnedCollapsed(sid) }
            return true
        }
        if let id = dict["pinBadge"] {
            FavoritesGridView.debugPinBadge(id, text: dict["text"] ?? "", ui: main.sidebarUI, space: store.focusedSpaceID)
            return true
        }
        if let id = dict["readPinBadge"] {
            FavoritesGridView.debugPinBadge(id, text: nil, ui: main.sidebarUI, space: store.focusedSpaceID)
            return true
        }
        // favoritesGrids=<label> (#1077): how many Favorites grids live and how often they have synced.
        if let label = dict["favoritesGrids"] { CraLog.note("favorites grids \(label): \(FavoritesGridView.debugCounts)"); return true }
        // littleWindows=<label>: the Little Windows and Peeks Cra lists, and closed ones still alive: "listed=<n> closed=<m>
        // closedOnScreen=<k>". A closed one kept the engine's page window as a child, and AppKit put it back on screen,
        // blank, for as long as Cra ran: one more for each closed that way (Discord, 18 Dec 2026: typing and clicking
        // laggier the longer Cra is open).
        if let label = dict["littleWindows"] {
            let closed = NSApp.windows.filter { w in w is LittleWindow && !littleWindows.contains { $0.window === w } }
            CraLog.note("little windows \(label): listed=\(littleWindows.count) closed=\(closed.count) closedOnScreen=\(closed.filter(\.isVisible).count)")
            return true
        }
        // boostEditorWindow=<label>: what the Boost editor sits beside, whose page its Zap and picker work on and, beside
        // a Peek, the gap to the card and the card's buttons.
        if let label = dict["boostEditorWindow"] {
            let editor = BoostEditorController.shared
            let peek = littleWindows.first { $0.window != nil && $0.window === editor.ownerWindow }
            let at = !editor.isOpen ? "none" : peek.map { $0.isPeek ? "peek" : "little" } ?? (editor.parentWindow === main.window ? "browser" : "other")
            let tools = editor.tools.map { t in t === main.boostTools ? "browser" : peek.map { $0.isPeek ? "peek" : "little" } ?? "other" } ?? "none"
            var line = "boost editor window \(label): \(at) tools=\(tools) open=\(editor.isOpen ? 1 : 0)"
            if let peek, let parent = peek.peekParent, let f = editor.panelFrame {
                line += " gap=\(Int((f.minX - parent.peekFrame().maxX).rounded()))"
                line += " buttons=\(peek.controls?.debugControls.map(\.rawValue).joined(separator: ",") ?? "-")"
            }
            CraLog.note(line)
            return true
        }
        // customSearchEngine=add&address=<address with %s>, =edit&keyword=<k>&name=<n>&newKeyword=<k2>, =remove&keyword=<k>:
        // Settings ▸ Profiles' engines, through the calls its rows make, on profile=<id>'s card, else Default's. SearchEngines
        // logs "search engines: added|changed|removed|not added|not changed …".
        if let step = dict["customSearchEngine"] {
            let profile = dict["profile"].flatMap(UUID.init(uuidString:))
            let engine = store.settings.customSearchEngines.first { $0.keyword == dict["keyword"] }
            switch step {
            case "add": _ = SearchEngines.shared.addCustom(dict["address"] ?? "", profileID: profile, store: store)
            case "edit":
                if let engine {
                    _ = SearchEngines.shared.editCustom(engine.id, name: dict["name"] ?? engine.name, keyword: dict["newKeyword"] ?? engine.keyword,
                                                        profileID: profile, store: store)
                }
            case "remove": if let engine { SearchEngines.shared.removeCustom(engine.id, store: store) }
            default: break
            }
            if engine == nil, step != "add" { CraLog.note("search engines: no engine \(dict["keyword"] ?? "")") }
            return true
        }
        // Settings ▸ Profiles' search engine picker, by keyword; profile=<id> is that profile's card, else Default's (#1057).
        if let keyword = dict["searchEngine"] {
            let profile = dict["profile"].flatMap(UUID.init(uuidString:))
            // Cra's own additions (Startpage) and Settings ▸ Profiles' engines are in the picker though Chromium's table lacks them.
            if let e = SearchEngines.shared.keywords(profilePath: nil, custom: store.settings.customSearchEngines).first(where: { $0.keyword == keyword })
                ?? SearchEngine.beyondChromium.map({ ChromiumSearchEngine($0) }).first(where: { $0.keyword == keyword }) {
                // As the picker does: an extension that sets the engine waits for its sheet, which turnOff=1 answers (#1987).
                let current = SearchEngines.shared.defaultEngine(profilePath: store.profilePath(profile: profile), legacy: store.settings.searchEngine)
                if let blocker = SearchEngines.shared.pick(e, current: current.keyword, profileID: profile, store: store),
                   dict["turnOff"] == "1" {
                    SearchEngines.shared.turnOff(blocker, andPick: e, profileID: profile, store: store)
                }
            }
            return true
        }
        // kagiToken=<link or token> sets Kagi's private session link on that profile's Kagi engine, as its key button
        // does; empty clears it (#1284). profile=<id> as above.
        if let pasted = dict["kagiToken"] {
            let profile = dict["profile"].flatMap(UUID.init(uuidString:))
            let token = pasted.isEmpty ? nil : KagiSessionLink.token(in: pasted)
            if !pasted.isEmpty, token == nil { CraLog.note("search engine: not a Kagi session link"); return true }
            if !SearchEngines.shared.setKagiToken(token, profileID: profile, store: store) {
                CraLog.note("search engine: the profile doesn't search Kagi")
            }
            return true
        }
        // kagiProvider=1: the Kagi Search extension's own provider (keyword @kagi, no token) takes Default's place as
        // the profile's engine, as installing or updating the extension does (#1297).
        if dict["kagiProvider"] != nil {
            var provider = ChromiumSearchEngine(.kagi)
            provider.keyword = "@kagi"
            CraLog.note("search engine: Kagi's extension provider \(SearchEngines.shared.setDefault(provider, profilePath: nil) ? "set" : "refused")")
            return true
        }
        // The focused space's own engine by keyword, as its Search Engine menu sets it (#306); empty is Default.
        if let keyword = dict["spaceSearchEngine"] {
            store.setSearchEngine(keyword, forSpace: store.focusedSpaceID)
            return true
        }
        // resetSpaceEngine=<space>: Reset on that space's line under Default's Search engine in Settings ▸ Profiles
        // (SpaceEngineRows, #2481), "space engine reset: <space>", or "no line for <space>" when it has none.
        if let title = dict["resetSpaceEngine"] {
            let row = SpaceEngineRows.rows(profileID: nil, store: store).first { $0.space == title }
            if let row { SpaceEngineRows.reset(row, store: store) }
            CraLog.note("space engine reset: \(row?.space ?? "no line for \(title)")")
            return true
        }
        if let spikeURL = dict["chromeSpike"] {
            CraEngineRuntime.spikeChromeWindow(withURL: spikeURL) { [weak self] w in
                guard let self, let host = self.main.window else { return }
                w.styleMask.insert(.fullSizeContentView)
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.isMovable = false
                w.hasShadow = false
                host.addChildWindow(w, ordered: .above)
                let rect = self.main.shell.webContainer.convert(self.main.shell.webContainer.bounds, to: nil)
                w.setFrame(host.convertToScreen(rect), display: true)
                w.orderFront(nil)
            }
            return true
        }
        // browserWindows=<label>: each browser window's kind, space, tabs (URLs), open tab and frame (#219, #220),
        // the Library page its sidebar shows (#590) and the profile its pages load in (#954).
        if let label = dict["browserWindows"] {
            CraLog.note("browser windows \(label): count=\(mainWindows.filter { $0.window?.isVisible == true }.count)")
            for m in mainWindows {
                let space = m.focusedSpace
                let tabs = (store.tabs(under: space.pinnedContainerID) + store.tabs(under: space.todayContainerID)).compactMap { $0.tab?.url }
                let open = store.selectedTabID(window: m.windowID).flatMap { store.item($0)?.tab?.url } ?? "-"
                let folders = (store.children(of: space.pinnedContainerID) + store.children(of: space.todayContainerID)).filter { $0.isFolder && !$0.isTabGroup }
                NSLog("Cra browser windows %@: kind=%@ space=%@ listed=%d tabs=[%@] open=%@ page=%d frame=%@ onTop=%d pinnedCollapsed=%d openFolders=%d/%d commandBar=%d pages=%d active=%d library=%@ profile=%@", label,
                      m.isBlank ? "blank" : m.isIncognito ? "incognito" : "normal", space.title,
                      store.orderedSpaces.contains { $0.id == space.id } ? 1 : 0, tabs.joined(separator: " "), open,
                      store.selectedTabID(window: m.windowID).flatMap { m.browsers.runtime(for: $0) } != nil ? 1 : 0,
                      m.window.map { NSStringFromRect($0.frame) } ?? "-", m.staysOnTop ? 1 : 0,
                      store.isPinnedCollapsed(space.id) ? 1 : 0, folders.filter { store.isExpanded($0.id, window: m.windowID) }.count, folders.count,
                      m.commandBar.isOpen ? 1 : 0, m.browsers.runtimes.count, store.activeWindowID == m.windowID ? 1 : 0,
                      m.sidebarUI.libraryPage?.rawValue ?? "-", store.profileDirectoryName(space: space.id))
                // cra.log (which a relaunch keeps) gets no addresses or names: kinds and counts.
                CraLog.note("browser windows \(label): kind=\(m.isBlank ? "blank" : m.isIncognito ? "incognito" : "normal") "
                    + "listed=\(store.orderedSpaces.contains { $0.id == space.id } ? 1 : 0) tabs=\(tabs.count) open=\(open == "-" ? 0 : 1) "
                    + "commandBar=\(m.commandBar.isOpen ? 1 : 0) pages=\(m.browsers.runtimes.count)")
            }
            return true
        }
        // blankMoveTo=<n>: a Blank Window's "Move to…" picking the nth space, as its menu does (#220).
        if let n = dict["blankMoveTo"].flatMap(Int.init) {
            guard main.isBlank, store.spaceOrder.indices.contains(n - 1) else { CraLog.note("blankMoveTo: no Blank Window or space \(n)"); return true }
            moveBlankWindow(main, toSpace: store.spaceOrder[n - 1])
            return true
        }
        // dialogLook=<label>: shows the Quit sheet over the front window, logs the colours it took and takes it down
        // again (hold=1 leaves it up). #990: Arc's light sheet in Light mode, its dark one in Dark.
        if let label = dict["dialogLook"] {
            guard let window = main.window else { CraLog.note("dialog look \(label): no window"); return true }
            let dialog = AppDialog(title: L10n.tr("Quit Cra?"), actions: [DialogAction(L10n.tr("Quit")), .cancel, DialogAction(L10n.tr("Quit, and don’t ask again"), role: .secondary)],
                                   icon: .application, buttonSpacing: 45.5)
            dialog.present(over: window) { _ in }
            CraLog.note("dialog look \(label): \(dialog.debugLook)")
            if dict["hold"] != "1" { dialog.close() }
            return true
        }
        // extensionInstallAsk=<name>[&lines=<line>|<line>][&type=<kind>][&extras=<a>,<b>][&icon=<png>]: a made-up extension
        // install prompt, as the engine's dictionary, offered over the front window as the engine's is (#998); logs the
        // sheet at once, or that Chromium keeps the prompt, and later its answer. extensionInstall=<label>: the sheet now.
        if let name = dict["extensionInstallAsk"] {
            // Spelled out: a local typealias here made every build type-check all of this function (scripts/lint.py
            // local-type-in-long-function).
            var bridge: [String: Any] = [ExtensionInstallAsk.Key.name: name,
                                         ExtensionInstallAsk.Key.type: dict["type"] ?? ExtensionInstallAsk.Kind.install.rawValue]
            if let lines = dict["lines"] {
                bridge[ExtensionInstallAsk.Key.permissions] = lines.split(separator: "|").map { [ExtensionInstallAsk.Key.line: String($0)] }
            }
            if let extras = dict["extras"] { bridge[ExtensionInstallAsk.Key.extras] = extras.split(separator: ",").map(String.init) }
            guard let window = main.window else {
                CraLog.note("extension install asked \(name): left to Chromium")
                return true
            }
            _ = askExtensionInstall(bridge, icon: dict["icon"].flatMap(NSImage.init(contentsOfFile:)), over: window,
                                    acceptDelay: ExtensionInstallDialogText.acceptDelay) { _ in }
            return true
        }
        // passwordSaveAsk=<host>[&username=<name>]: a made-up "Save password?", as the engine's dictionary, offered over
        // the front window as the engine's is (#1513); logs the sheet at once, or that Chromium keeps the prompt, and later
        // its answer. passwordSave=<label>: the sheet now.
        if let host = dict["passwordSaveAsk"] {
            guard let window = main.window else {
                CraLog.note("password save asked: left to Chromium")
                return true
            }
            _ = askPasswordSave([PasswordSavePrompt.Key.host: host, PasswordSavePrompt.Key.username: dict["username"] ?? ""],
                                over: window) { _ in }
            return true
        }
        if let label = dict["passwordSave"] {
            CraLog.note("password save \(label): \(passwordSavePrompts.readout())")
            return true
        }
        if let label = dict["extensionInstall"] {
            CraLog.note("extension install \(label): \(extensionInstallPrompts.readout())")
            return true
        }
        // windowClose=<label>: the browser window in use closes at once, by NSWindow.close() with no windowShouldClose:,
        // as a quit into the menu bar or a Blank Window's Move to… closes one; logs whether a sheet was up on it first.
        // A sheet goes with its window and answers as it goes (#998).
        if let label = dict["windowClose"], let w = main.window {
            CraLog.note("window close \(label): sheet=\(w.attachedSheet == nil ? 0 : 1)")
            w.close()
            return true
        }
        // dialogOverFloating=<label> (#1519): the floating sidebar's Delete Live Folder confirmation for the space's first Today
        // tab, asked from the sidebar's panel as its menu does, then which window the sheet hangs on and whether the
        // browser window kept its frame: "dialog over floating <label>: on=browser frame kept=1". Answer it with answerDialog.
        if let label = dict["dialogOverFloating"] {
            guard let panel = main.floatingSidebar?.panelWindow, let window = main.window,
                  let item = store.tabs(under: store.focusedSpace.todayContainerID).first else {
                CraLog.note("dialog over floating \(label): no floating sidebar"); return true
            }
            let before = window.frame
            SidebarMenus.confirmDeleteLiveFolder(item, store: store, in: panel)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let sheet = AppDialog.presented?.window?.sheetParent
                let on = sheet === window ? "browser" : sheet === panel ? "panel" : sheet == nil ? "none" : "other"
                CraLog.note("dialog over floating \(label): on=\(on) frame kept=\(window.frame == before ? 1 : 0)")
            }
            return true
        }
        // verificationSheet=<code>: the AutoFill Verification Code sheet's field holds <code> and its Fill is pressed, as
        // typing a code and Return does (a test copy's sheet never takes the keys). Logs "verification sheet: field=0|1".
        if let code = dict["verificationSheet"] {
            CraLog.note("verification sheet: field=\(debugFillVerificationSheet(code) ? 1 : 0)")
            return true
        }
        // answerDialog=<button>: presses that button of the open dialog sheet and logs its title and
        // what the button copied (#356: the share warning before a link is copied).
        if let button = dict["answerDialog"] {
            guard let dialog = AppDialog.presented, let index = dialog.actions.buttons.firstIndex(where: { $0.title == button }) else {
                CraLog.note("dialog answer \(button): no dialog"); return true
            }
            // tick=1: its checkbox ticked first ("Always allow", "Never show me this again", #785).
            if dict["tick"] == "1" { dialog.isSuppressed = true }
            // input=<text>: typed into its field first, in place of what it held (Rename Space…).
            if let text = dict["input"] { dialog.input = text }
            let copied = MainWindowController.probeClipboard { dialog.select(index) }
            // A button that ends in "Default" (#1749's "Move to a space on Default") is quoted: "Default:" would read as a
            // fault to every scenario's reject-log fault: (cra.log's "fault:" lines).
            let shown = button.lowercased().hasSuffix("fault") ? "“\(button)”" : button
            CraLog.note("dialog \(dialog.title) answered \(shown): \(copied)")
            return true
        }
        // permissionCard[=<button>]: the permission card up, where it sits on its page and
        // whether it took the window's key, then presses that button (#371), with click=1 by a click on it through the event
        // queue (a card, #2494). label=<label>: then how many cards are on screen.
        if let button = dict["permissionCard"] {
            CraLog.note(PermissionPopover.debug(press: button.isEmpty || button == "1" ? nil : button, click: dict["click"] == "1"))
            if let label = dict["label"] { CraLog.note("permission card panels \(label): \(PermissionPopover.panelsShown)") }
            return true
        }
        // pickedMenu=<n>[&label=][&run=<row>]: the menu on n picked tabs, see testPickedMenu (#356).
        if let n = dict["pickedMenu"].flatMap(Int.init) {
            main.testPickedMenu(count: n, label: dict["label"] ?? "\(n)", run: dict["run"])
            return true
        }
        // incognitoWindow=<url>: a page's Open Link in Incognito Window, a new incognito window
        // showing that page, without the command bar's keys (#412).
        if let url = dict["incognitoWindow"] {
            openLink(url, in: .incognito, space: nil, fromIncognito: false)
            return true
        }
        // profileMoveAsks=again: a move to another profile asks, whatever "Don’t ask again" an earlier run of the test copy
        // left in its preferences (#2320).
        if dict["profileMoveAsks"] == "again" { UserDefaults.standard.removeObject(forKey: ProfileMoveDialog.bypassKey); return true }
        // dialogField=<label>: the open dialog's title, its field's text and whether all of it is selected (Rename Space…).
        if let label = dict["dialogField"] {
            guard let dialog = AppDialog.presented, dialog.isShowing else { CraLog.note("dialog field \(label): no dialog"); return true }
            CraLog.note("dialog field \(label): \(dialog.debugField)")
            return true
        }
        // dialogMark=<text>: an input method's text not yet confirmed (marked, underlined) in the open dialog's field, as
        // Japanese typing sets it; dialogMark=commit&text=<text> confirms it as the input method does on Return.
        if let input = dict["dialogMark"] {
            guard let dialog = AppDialog.presented, let editor = dialog.window?.firstResponder as? NSTextView else {
                CraLog.note("dialog mark: no field"); return true
            }
            if input == "commit" {
                editor.insertText(dict["text"] ?? "", replacementRange: editor.markedRange())
            } else {
                let length = (input as NSString).length
                editor.setMarkedText(input, selectedRange: NSRange(location: length, length: 0),
                                     replacementRange: editor.hasMarkedText() ? editor.markedRange() : editor.selectedRange())
            }
            CraLog.note("dialog mark: \(dialog.debugField) field=\(editor.string.debugDescription) marked=\(editor.hasMarkedText() ? 1 : 0)")
            return true
        }
        // listMenu=<label>[&run=<row>]: the open space's menu from its list's empty part, see testListMenu.
        if let label = dict["listMenu"] {
            main.testListMenu(label: label, run: dict["run"])
            return true
        }
        // spaceMenu=<label>[&window=incognito]: the open space's header menu in the window in use,
        // or the newest incognito window (#413).
        if let label = dict["spaceMenu"] {
            let target = dict["window"] == "incognito" ? mainWindows.last(where: \.isIncognito) : main
            guard let target else { CraLog.note("space menu \(label): no window"); return true }
            target.testSpaceMenu(label: label)
            return true
        }
        // tabMenu=<n>[&label=][&run=<row>][&keep=1]: the n-th listed tab's menu, see testTabMenu (#600); keep=1 with the
        // picks kept (#1972).
        if let n = dict["tabMenu"].flatMap(Int.init) {
            main.testTabMenu(n, label: dict["label"] ?? "\(n)", run: dict["run"], icons: dict["icons"] == "1", show: dict["show"].flatMap(Double.init),
                             keepPicks: dict["keep"] == "1")
            return true
        }
        // splitMenu=<n>[&label=][&run=<row>]: the n-th split row's menu, from the top (#600).
        if let n = dict["splitMenu"].flatMap(Int.init) {
            main.testTabMenu(n, label: dict["label"] ?? "\(n)", run: dict["run"], split: true)
            return true
        }
        // folderMenu=<n>[&label=][&run=<row>][&keep=1]: the n-th visible folder's menu (#662); keep=1 with the picks kept (#1972).
        if let n = dict["folderMenu"].flatMap(Int.init) {
            main.testTabMenu(n, label: dict["label"] ?? "\(n)", run: dict["run"], folder: true, keepPicks: dict["keep"] == "1")
            return true
        }
        // groupMenu=<n>[&label=][&run=<row>]: the n-th visible Tidy Tabs header's menu.
        if let n = dict["groupMenu"].flatMap(Int.init) {
            main.testTabMenu(n, label: dict["label"] ?? "\(n)", run: dict["run"], group: true)
            return true
        }
        // favoritesDropTarget=<label>: what takes a tab dragged onto the focused space's empty "Add to Favorites" strip (#1095).
        if let label = dict["favoritesDropTarget"] {
            CraLog.note("favorites drop target \(label): \(FavoritesGridView.debugDropTarget(space: main.focusedSpaceID))")
            return true
        }
        // favoritesNameDrag=<label>&row=<id>|end: a row dragged over the focused space's name, or its drag ending, and
        // whether the closed "Drag to add Favorites" card shows for it (#1095).
        if let label = dict["favoritesNameDrag"] {
            CraLog.note("favorites name drag \(label): \(FavoritesGridView.debugNameDrag(space: main.focusedSpaceID, row: dict["row"] ?? ""))")
            return true
        }
        // favoritesCardDrag=<label>&step=<look|start|name|strip|card|list|drop|end|through|away>: the open tab dragged over the focused
        // space's empty Favorites, and the card's look and the drag's image after the step (#1095).
        if let label = dict["favoritesCardDrag"], let step = dict["step"] {
            let sid = main.focusedSpaceID
            CraLog.note("favorites card \(label): \(FavoritesGridView.debugCardDrag(space: sid, tab: store.selectedTabID(in: sid), step: step))")
            return true
        }
        // favoritesIn=<label>: "favorites in <label>: <url>|<url> …", every space's favorites in the store, whichever
        // window is in front (#1005: a favorite dragged out stays).
        if let label = dict["favoritesIn"] {
            let urls = store.orderedSpaces.flatMap { store.tabs(under: $0.favoritesContainerID) }.compactMap { $0.tab?.savedURL ?? $0.tab?.url }
            CraLog.note("favorites in \(label): \(urls.isEmpty ? "none" : urls.joined(separator: "|"))")
            return true
        }
        // favoriteMenu=<n>[&label=][&run=<row>]: the n-th favorite tile's menu, see testFavoriteMenu (#387); run=- reads the lists only.
        if let n = dict["favoriteMenu"].flatMap(Int.init) {
            main.testFavoriteMenu(tile: n, label: dict["label"] ?? "\(n)", run: dict["run"])
            return true
        }
        // favoriteName=<n>[&label=]: the n-th favorite of the front space, its own name ("-" for none) and the name it
        // shows, the one Rename Tab… opens on (#1372).
        if let n = dict["favoriteName"].flatMap(Int.init) {
            let label = dict["label"] ?? "\(n)"
            let favorites = store.children(of: store.focusedSpace(window: main.windowID).favoritesContainerID)
            guard favorites.indices.contains(n - 1) else { CraLog.note("favorite name \(label): no favorite \(n)"); return true }
            let item = favorites[n - 1]
            CraLog.note("favorite name \(label): own=\(item.title ?? "-") shown=\(item.displayTitle)")
            return true
        }
        // liveTabs=<label>: each live folder's tabs, the address each shows and its item's, so a scenario sees
        // which ones a refresh or the expiry pass left (#697).
        if let label = dict["liveTabs"] {
            let rows = store.liveFolders.map { folder in
                "\(folder.title ?? "folder") [" + store.tabs(under: folder.id).compactMap { c in
                    c.tab.map { "\($0.url)\($0.liveItemURL.map { " (item \($0))" } ?? "")" }
                }.joined(separator: ", ") + "]"
            }
            CraLog.note("live tabs \(label): \(rows.isEmpty ? "none" : rows.joined(separator: "; "))")
            return true
        }
        // tabMute=<label>: every loaded page's mute, as the tab saved it and as its engine has the
        // page, so a muted tab that comes back (relaunch, sleep, a popup) is seen to stay quiet (#387).
        if let label = dict["tabMute"] {
            let rows = mainWindows.flatMap { $0.browsers.runtimes.values }.compactMap { rt -> String? in
                guard let tab = store.item(rt.tabID)?.tab else { return nil }
                return "\(tab.url) saved=\(tab.muted ? "muted" : "unmuted") page=\(rt.browser.isAudioMuted() ? "muted" : "unmuted")"
            }.sorted()
            CraLog.note("tab mute \(label): \(rows.isEmpty ? "none" : rows.joined(separator: ", "))")
            return true
        }
        // pickedCopy=<c2,s3…>[&label=]: rows ⌘/⇧-clicked, then ⇧⌘C typed; see testPickedCopy (#322).
        if let clicks = dict["pickedCopy"] {
            main.testPickedCopy(clicks: clicks, label: dict["label"] ?? clicks)
            return true
        }
        // dragEnd=<text>&at=x,y: the window's tab whose URL holds the text dragged and let go there
        // (from the screen's top left) with nothing taking it, as a drag out of the sidebar ends
        // (#219). Without at: a point of the screen no Cra window covers, a corner if one is free,
        // else anywhere along the screen's edges (a 1000×700 window covers every corner of the
        // CI runners' 1024×768 screen).
        if let text = dict["dragEnd"], let screen = main.window?.screen ?? NSScreen.main {
            let space = main.focusedSpace
            let tab = (store.tabs(under: space.pinnedContainerID) + store.tabs(under: space.todayContainerID)
                       + store.tabs(under: space.favoritesContainerID))
                .first { $0.tab?.url.contains(text) == true }
            guard let tab else { CraLog.note("dragEnd: no tab with \(text)"); return true }
            var point: NSPoint?
            if let g = dict["at"]?.split(separator: ",").compactMap({ Double($0) }), g.count == 2 {
                point = NSPoint(x: screen.frame.minX + g[0], y: screen.frame.maxY - g[1])
            } else {
                let v = screen.visibleFrame.insetBy(dx: 40, dy: 40)
                let corners = [NSPoint(x: v.maxX, y: v.minY), NSPoint(x: v.minX, y: v.minY), NSPoint(x: v.maxX, y: v.maxY), NSPoint(x: v.minX, y: v.maxY)]
                let e = screen.visibleFrame.insetBy(dx: 4, dy: 4)
                let edges = stride(from: 0.0, through: 1.0, by: 0.02).flatMap { t -> [NSPoint] in
                    let x = e.minX + t * e.width, y = e.minY + t * e.height
                    return [NSPoint(x: x, y: e.minY), NSPoint(x: e.maxX, y: y), NSPoint(x: e.minX, y: y), NSPoint(x: x, y: e.maxY)]
                }
                point = (corners + edges).first { !SpaceListView.isOverAppWindow($0) }
            }
            guard let point else { CraLog.note("dragEnd: no point outside Cra's windows on screen \(NSStringFromRect(screen.visibleFrame))"); return true }
            CraLog.note("dragEnd: let go at \(NSStringFromPoint(point))")
            main.testDragEnded(tab.id, at: point)
            return true
        }
        // sidebarEdge=doubleClick: a double click on the sidebar's edge (#819).
        if dict["sidebarEdge"] == "doubleClick" { main.testSidebarEdgeDoubleClick(); return true }
        // sidebarEdge=drag&to=<pt>[&seconds=<s>]: the edge dragged until the sidebar is that wide; sidebarEdge=point: where
        // the edge is on the screen, for a real drag.
        if dict["sidebarEdge"] == "drag", let to = dict["to"].flatMap(Double.init) {
            main.testSidebarEdgeDrag(to: CGFloat(to), seconds: dict["seconds"].flatMap(Double.init) ?? 1)
            return true
        }
        if dict["sidebarEdge"] == "point" { main.testSidebarEdgePoint(); return true }
        // responsiveTitles=<label>: "responsive titles <label>: changes=<n> most=<n> releases=<n> duringResize=<n>
        // waiting=<n> resizing=0|1 shortest=<words>|-", what the rows' responsive titles did since responsiveTitles=mark,
        // which logs the same and starts the count again (ResponsiveTitles.debugReadout).
        if let label = dict["responsiveTitles"] {
            CraLog.note(ResponsiveTitles.shared.debugReadout(label))
            if label == "mark" { ResponsiveTitles.shared.debugMark() }
            return true
        }
        // responsiveTitleRow=<label>&row=<part of the tab's address>|hovered: "responsive title row <label>: hovered=0|1
        // controls=<n> width=<pt> shown='<what the row shows>'", one row's responsive title (TabRowView). A row under
        // the pointer takes its width from its own bounds, so a drag of the edge changes it too.
        if let label = dict["responsiveTitleRow"], let part = dict["row"] {
            CraLog.note(main.responsiveTitleRowReadout(label, row: part))
            return true
        }
        // edgeDrag=next|previous[&hold=<seconds>]: a row's drag held just past the sidebar's right or
        // left edge, which pages to the space on that side every SidebarEdgeDrag.delay (#499).
        if let edge = dict["edgeDrag"] {
            main.testEdgeDrag(edge == "previous" ? .previous : .next, hold: dict["hold"].flatMap(Double.init) ?? 0.8)
            return true
        }
        // dropLink=<url>[&name=<link text>][&before=<text>|&onto=<text>]: a link let go on the focused
        // space's list, below the last row, or on the top or the middle of the row whose tab's URL
        // holds the text (#419).
        if let url = dict["dropLink"] {
            main.testDropLink(url, name: dict["name"], row: dict["before"] ?? dict["onto"], onto: dict["onto"] != nil)
            return true
        }
        // dropText=<text>: that text let go on the tab list as a page's selection drags it, plain text only (#926).
        if let text = dict["dropText"] {
            main.testDropLink(text, name: nil, row: dict["before"], onto: false, asText: true)
            return true
        }
        // dropFile=<path>: that file let go in the middle of the shown page, as from the Finder (#593).
        // installCrx=<path>: what Settings ▸ Extensions ▸ Install from .crx File… does once a file is picked (#1065).
        if let path = dict["installCrx"] { installCrx(URL(fileURLWithPath: path)); return true }
        if let path = dict["dropFile"], let container = main.currentBrowser?.containerView {
            PageFileDrop.drop(path, on: container)
            return true
        }
        // dropSplit=<text>[&link=1][&name=<link text>]&x=<0…1>&y=<0…1>: the tab whose URL holds the
        // text (or a page's link to it) let go over the panes, at that fraction from their top left (#419). With
        // held=1 it's only held there and taken away again: how the room for it slides open and shut (#1828).
        if let text = dict["dropSplit"] {
            main.splitDrop.test(text, link: dict["link"] != nil, name: dict["name"],
                                x: Double(dict["x"] ?? "") ?? 0.5, y: Double(dict["y"] ?? "") ?? 0.5, hover: dict["held"] == "1")
            return true
        }
        // agentDownloadCancelEarly=<label>&url=<page>&file=<address>: an agent page (MCP's windowless tab) starts a
        // download as page_download does and cancels it at once, before the server has answered, as download_cancel
        // can; 6 s later whether the page can start another (canStartNext) and what the download reported (#985).
        if let label = dict["agentDownloadCancelEarly"], let url = dict["url"], let target = dict["file"] {
            var page: CraBrowser? = CraBrowser(agentURL: url, profilePath: nil)
            var states: [String] = []
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("cra-agent-download-\(UUID().uuidString)")
            func poll(_ tries: Int) {
                guard let p = page else { return }
                let loaded = p.isCreated && p.hasCommittedLoad && !p.isLoading
                guard loaded || tries >= 100 else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll(tries + 1) }
                    return
                }
                let started = p.startAgentDownload(target, path: file.path) { info in
                    states.append(info.state == .cancelled ? "cancelled" : info.state == .complete ? "complete" : info.state == .interrupted ? "interrupted" : "progress")
                }
                p.cancelAgentDownload()
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    let ready = page?.agentDownloadReady == true
                    NSLog("Cra agent download %@: started=%d canStartNext=%d reported=%@", label, started, ready, states.last ?? "-")
                    page?.close()
                    page = nil
                    try? FileManager.default.removeItem(at: file)
                }
            }
            poll(0)
            return true
        }
        // agentPageClose=<label>&url=<address>: a page nobody sees (MCP's windowless tab, an Easel's live page,
        // Instant Links' search) opened, loaded, then closed and let go at once, as their owners do; 6 s later
        // (past the engine's 5 s give-up on a page's unload) whether the engine counts it gone (#984).
        if let label = dict["agentPageClose"], let url = dict["url"] {
            var page: CraBrowser? = CraBrowser(agentURL: url, profilePath: nil)
            func poll(_ tries: Int) {
                guard let p = page else { return }
                let loaded = p.isCreated && p.hasCommittedLoad && !p.isLoading
                guard loaded || tries >= 100 else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll(tries + 1) }
                    return
                }
                let open = CraEngineRuntime.liveBrowserCount()
                p.close()
                page = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    let after = CraEngineRuntime.liveBrowserCount()
                    NSLog("Cra agent page %@: loaded=%d open=%ld after=%ld gone=%d", label, loaded, open, after, after == open - 1)
                }
            }
            poll(0)
            return true
        }
        // otpAutoFillAnchor=<label>: for the focused field of the front window's page, in screen points from the top
        // left (as Accessibility gives them): the field's frame, the caret's place as firstRectForCharacterRange gives it
        // (IME candidates and the emoji picker go there), where macOS's "Fill code … From Messages" bubble would be placed
        // for it (OneTimeCodeAutoFillAnchor), whether those two are in the field, and the page's left edge as its view
        // has it and Chromium's (window.screenX, its column's left: cra-page-window-bounds.patch) less that (#2219).
        if let label = dict["otpAutoFillAnchor"] {
            guard let browser = main.currentBrowser, let view = EmbeddedPages.renderView(in: browser.containerView), view.window != nil else {
                CraLog.note("otp autofill anchor \(label): no page")
                return true
            }
            let js = "(r => [r.left, r.top, r.width, r.height, screenX].join(','))(document.activeElement.getBoundingClientRect())"
            browser.evaluate(inIsolatedWorld: PageScript.world, params: BrowserManager.jsonObjectString(["expression": js, "returnByValue": true])) { result, _ in
                DispatchQueue.main.async {
                    let v = BrowserManager.stringResult(result)?.split(separator: ",").compactMap { Double($0) } ?? []
                    guard v.count == 5, let window = view.window, let top = NSScreen.screens.first?.frame.maxY,
                          let (caret, bubble) = OneTimeCodeAutoFillAnchor.debugCaretAndBubble(in: view) else {
                        CraLog.note("otp autofill anchor \(label): no field")
                        return
                    }
                    // From the screen's top left; the field from the page's.
                    func flip(_ r: NSRect) -> NSRect { NSRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
                    let page = flip(window.convertToScreen(view.convert(view.bounds, to: nil)))
                    let field = NSRect(x: page.minX + v[0], y: page.minY + v[1], width: v[2], height: v[3])
                    let c = flip(caret), b = flip(bubble)
                    func inField(_ r: NSRect) -> String {
                        r.minX >= field.minX - 1 && r.minX <= field.maxX && r.minY >= field.minY - 1 && r.minY <= field.maxY ? "yes" : "no"
                    }
                    func xy(_ r: NSRect) -> String { "\(Int(r.minX.rounded())),\(Int(r.minY.rounded()))" }
                    CraLog.note("otp autofill anchor \(label): field=\(xy(field)) \(Int(field.width))x\(Int(field.height)) caret=\(xy(c)) bubble=\(xy(b)) caret-in-field=\(inField(c)) bubble-in-field=\(inField(b)) page-x=\(Int(page.minX.rounded())) chromium-page-dx=\(Int(v[4]) - Int(page.minX.rounded()))")
                }
            }
            return true
        }
        // webAppLaunch=<label>: how many browser windows are on screen, and whether a web app's launch holds them
        // back (#2072).
        if let label = dict["webAppLaunch"] {
            // On screen as the window server has them: a hidden app's windows aren't, whatever AppKit's isVisible says.
            let onScreen = Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { $0[kCGWindowNumber as String] as? Int })
            let shown = mainWindows.filter { $0.window.map { onScreen.contains($0.windowNumber) } ?? false }.count
            CraLog.note("web app launch \(label): browser windows shown=\(shown) of \(mainWindows.count) heldBack=\(windowsHeldBack ? 1 : 0) hidden=\(NSApp.isHidden ? 1 : 0)")
            return true
        }
        // headlessLaunch=<label>: headless, --no-first-run and --user-data-dir wiring readout (#2658).
        if let label = dict["headlessLaunch"] {
            let onScreen = Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { $0[kCGWindowNumber as String] as? Int })
            let shown = mainWindows.filter { $0.window.map { onScreen.contains($0.windowNumber) } ?? false }.count
            let visible = NSApp.windows.filter(\.isVisible).count
            let policy: String = switch NSApp.activationPolicy() {
            case .regular: "regular"
            case .accessory: "accessory"
            case .prohibited: "prohibited"
            @unknown default: "unknown"
            }
            let fm = FileManager.default
            let root = AppPaths.chromiumCache
            let portAtRoot = fm.fileExists(atPath: root.appendingPathComponent("DevToolsActivePort").path) ? 1 : 0
            let defaultAtRoot = fm.fileExists(atPath: root.appendingPathComponent("Default").path) ? 1 : 0
            let nestedChromium = fm.fileExists(atPath: root.appendingPathComponent("Chromium").path) ? 1 : 0
            CraLog.note("headless launch \(label): headless=\(isHeadless ? 1 : 0) policy=\(policy) onboarding=\(needsOnboarding ? 1 : 0) isOnboarding=\(isOnboarding ? 1 : 0) windowsShown=\(shown) appKitVisible=\(visible) chromiumDir=\(root.lastPathComponent) devToolsPortAtRoot=\(portAtRoot) defaultAtRoot=\(defaultAtRoot) nestedChromium=\(nestedChromium)")
            return true
        }
        // webAppInFront=<app's name>: whether that app's window is in front of every browser window (#1914). Its windows
        // belong to its launcher's process; a floating window (picture in picture) has a layer of its own.
        if let name = dict["webAppInFront"] {
            let listed = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
            let browsers = Set(mainWindows.compactMap { $0.window?.windowNumber })
            let app = listed.firstIndex { ($0[kCGWindowOwnerName as String] as? String) == name }
            let browser = listed.firstIndex { ($0[kCGWindowNumber as String] as? Int).map(browsers.contains) ?? false }
            // over=<pid>: and in front of that other app's windows (#2334).
            let other = dict["over"].flatMap(Int.init).map { pid in listed.firstIndex { ($0[kCGWindowOwnerPID as String] as? Int) == pid } }
            let over = other.map { o in " over=\(app.map { a in o.map { a < $0 } ?? false } == true ? 1 : 0)\(o == nil ? " (no window of the other app)" : "")" } ?? ""
            CraLog.note("web app \(name): window=\(app == nil ? 0 : 1) inFront=\(app.map { a in browser.map { a < $0 } ?? true } == true ? 1 : 0)\(over)")
            return true
        }
        // clickNextDialog=<button>: the next modal question (a quit's, which holds the commands while it is up) gets a click
        // on that button, the way a person's click arrives; "next dialog <title>: <button> answered" once it closed (#2334).
        // &in=<title>: only the question with that title, when another one is still up as this is sent.
        if let button = dict["clickNextDialog"] { Self.clickNextDialog(button, in: dict["in"]); return true }
        // appsAloneCheck=1: what a launcher's start does after WebAppLaunch.waitForItsApp: Cra quits when no app opened (#2334).
        if dict["appsAloneCheck"] != nil { quitIfOnlyForApps("no app opened after its launcher started Cra"); return true }
        // appsAloneUnhide=1: Cra unhidden from outside, as Show All in another app's menu does (#2334); =regular: with macOS
        // calling Cra a regular app then, as it can while Cra launches.
        if let how = dict["appsAloneUnhide"] {
            if how == "regular" { NSApp.setActivationPolicy(.regular) }
            NSApp.unhide(nil)
            return true
        }
        // appsAlone=<label>: the installed sites' apps open (their launchers running), whether a quit left Cra running
        // for them, whether Cra is in the Dock, the browser windows on screen and the Little Windows (#2334).
        if let label = dict["appsAlone"] {
            let onScreen = Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { $0[kCGWindowNumber as String] as? Int })
            let shown = mainWindows.filter { $0.window.map { onScreen.contains($0.windowNumber) } ?? false }.count
            let dock = NSApp.activationPolicy() == .regular ? "regular" : NSApp.activationPolicy() == .accessory ? "accessory" : "prohibited"
            CraLog.note("apps alone \(label): launchers=\(InstalledAppLaunchers.shared.count) staying=\(stayingForApps ? 1 : 0) "
                + "away=\(inMenuBar ? 1 : 0) heldBack=\(windowsHeldBack ? 1 : 0) dock=\(dock) browser shown=\(shown) of \(mainWindows.count) little=\(littleWindows.count)")
            return true
        }
        if dict["windows"] != nil {
            for w in NSApp.windows {
                let line = "Cra windows: \(w.windowController.map { String(describing: type(of: $0)) } ?? "-") '\(w.title)' frame=\(NSStringFromRect(w.frame)) parent=\(w.parent.map { NSStringFromRect($0.frame) } ?? "-") visible=\(w.isVisible) key=\(w.isKeyWindow) mask=\(w.styleMask.rawValue) class=\(NSStringFromClass(type(of: w))) children=\(w.childWindows?.count ?? 0) contentView=\(w.contentView.map { NSStringFromClass(type(of: $0)) } ?? "-")"
                NSLog("%@", line)
            }
            NSLog("Cra windows: liveBrowsers=%ld", CraEngineRuntime.liveBrowserCount())
            let summary = "Cra windows: little=\(littleWindows.count) tabs=\(store.allTabs().count) runtimes=\(main.browsers.runtimes.count) hosts=\(main.browsers.runtimes.values.map { $0.browser.hostWindow.map { NSStringFromRect($0.frame) } ?? "nil" })"
            NSLog("%@", summary)
            return true
        }
        CraTuning.shared.apply(dict)
        main.refresh()
        main.shell.refreshLift()
        if let w = main.window {
            let v = main.shell.vibrancy
            NSLog("Cra debug: opaque=%d bg=%@ key=%d main=%d vibHidden=%d state=%ld material=%ld blend=%ld appearance=%@ shellLayerOpaque=%d contentViewIsShell=%d",
                  w.isOpaque ? 1 : 0, String(describing: w.backgroundColor), w.isKeyWindow ? 1 : 0, w.isMainWindow ? 1 : 0,
                  v.isHidden ? 1 : 0, v.state.rawValue, v.material.rawValue, v.blendingMode.rawValue, String(describing: v.effectiveAppearance.name.rawValue),
                  (main.shell.layer?.isOpaque ?? false) ? 1 : 0, (w.contentView === main.shell) ? 1 : 0)
        }
        return false
    }

    /// Waits up to 30 s for a dialog to show (the one titled `title`, when given), then clicks `button` in it. Timers in
    /// the common modes run inside a modal question's loop too. First "next dialog <title>: dock=<policy> front=<no other app's window over it> key=<0|1>".
    private static func clickNextDialog(_ button: String, in title: String?) {
        let started = Date()
        let poll = Timer(timeInterval: 0.25, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let dialog = AppDialog.presented, dialog.isShowing, let panel = dialog.window,
                      title == nil || dialog.title == title else {
                    if Date().timeIntervalSince(started) > 30 { timer.invalidate(); CraLog.note("next dialog: none to click \(button) in") }
                    return
                }
                timer.invalidate()
                // Laid out and in place before the click.
                later(0.5) {
                    CraLog.note("next dialog \(dialog.title): dock=\(NSApp.activationPolicy() == .regular ? "regular" : "accessory") "
                        + "front=\(isInFront(panel) ? 1 : 0) key=\(panel.isKeyWindow ? 1 : 0)")
                    click(button, in: dialog, panel, triesLeft: 5)
                }
            }
        }
        RunLoop.main.add(poll, forMode: .common)
    }

    /// A button takes a click only in the window with the keyboard. A scenario's copy starts behind the other apps, so it
    /// is clicked again while the scenario brings Cra forward (`app front`, a click on its Dock icon).
    private static func click(_ button: String, in dialog: AppDialog, _ panel: NSWindow, triesLeft: Int) {
        let clicked = DialogClick.post(button, in: panel)
        later(1.5) {
            if dialog.isShowing, clicked, triesLeft > 0 { return click(button, in: dialog, panel, triesLeft: triesLeft - 1) }
            let answered = !dialog.isShowing
            CraLog.note("next dialog \(dialog.title): \(button) \(answered ? "answered" : clicked ? "not answered" : "not found")")
            if !answered, let cancel = dialog.actions.cancelIndex { dialog.select(cancel) }
        }
    }

    private static func later(_ seconds: TimeInterval, _ run: @escaping @MainActor () -> Void) {
        RunLoop.main.add(Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { run() } }, forMode: .common)
    }

    /// No other app's ordinary window lies over `window`.
    private static func isInFront(_ window: NSWindow) -> Bool {
        let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], CGWindowID(window.windowNumber)) as? [[String: Any]] ?? []
        return window.isVisible && !above.contains {
            let bounds = ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            let mine = CGRect(x: window.frame.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - window.frame.maxY, width: window.frame.width, height: window.frame.height)
            return $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowOwnerPID as String] as? pid_t != getpid() && bounds.intersects(mine)
        }
    }
}

/// For cra://debug?floatingSidebarSwipe (#2277): the scroll events Chromium's page views get while `body` runs. Their
/// scrollWheel: is wrapped once, on the first count, and counts only while one runs.
@MainActor
enum PageScrollCount {
    private typealias ScrollIMP = @convention(c) (AnyObject, Selector, NSEvent) -> Void
    private static var installed = false
    private static var counting = false
    private static var count = 0

    static func counting(_ body: () -> Int) -> (sent: Int, page: Int) {
        install()
        count = 0
        counting = true
        let sent = body()
        counting = false
        return (sent, count)
    }

    private static func install() {
        guard !installed, let cls = NSClassFromString("RenderWidgetHostViewCocoa") else { return }
        installed = true
        let sel = #selector(NSView.scrollWheel(with:))
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: ScrollIMP.self)
        let block: @convention(block) (AnyObject, NSEvent) -> Void = { view, event in
            MainActor.assumeIsolated { if counting { count += 1 } }
            original(view, sel, event)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

/// Counts the key presses no view of a window took, which AppKit answers with the alert sound (NSResponder.noResponder(for:)).
@MainActor
private enum UnusedKeyCount {
    private static var count = 0
    private static var installed = false

    static func take() -> Int {
        install()
        defer { count = 0 }
        return count
    }

    private static func install() {
        let sel = #selector(NSResponder.noResponder(for:))
        guard !installed, let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        installed = true
        let original = unsafeBitCast(method_getImplementation(method), to: (@convention(c) (AnyObject, Selector, Selector) -> Void).self)
        let block: @convention(block) (AnyObject, Selector) -> Void = { responder, event in
            guard event == #selector(NSResponder.keyDown(with:)) else { return original(responder, sel, event) }
            MainActor.assumeIsolated { count += 1 }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

/// Trackpad scroll events made for a readout, at a point of a window.
@MainActor
enum SyntheticScroll {
    /// A sideways two-finger swipe's first events at `point` (window coordinates), each handed to `window`: may begin,
    /// began and the changes under the 6 pt the space swipe's monitor waits for before it takes the gesture. The events
    /// have no window of their own, so their location in the window is the one given here. Returns how many were sent.
    static func sideways(at point: NSPoint, in window: NSWindow) -> Int {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        // CG's phases: may begin 128, began 1, changed 2.
        let steps: [(dx: Int32, phase: Int64)] = [(0, 128), (-1, 1), (-2, 2), (-2, 2)]
        var sent = 0
        for s in steps {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: s.dx, wheel3: 0)
            else { continue }
            cg.location = CGPoint(x: point.x, y: primaryTop - point.y)
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(CGEventField(rawValue: 99)!, value: s.phase)
            cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(s.dx))
            guard let event = NSEvent(cgEvent: cg) else { continue }
            window.sendEvent(event)
            sent += 1
        }
        return sent
    }
}
