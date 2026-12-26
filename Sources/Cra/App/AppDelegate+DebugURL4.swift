import AppKit
import Carbon.HIToolbox
import CraEngine
import SwiftUI

/// cra://debug, part 4 of 6 (AppDelegate.handleInternalURL runs them in order). One long case,
/// split so that an edit compiles one part, not all of AppDelegate (docs/development.md).
extension AppDelegate {
    /// True when one of its commands took the URL, false to go on to the next part.
    func debugURL4(_ u: URL, _ dict: [String: String]) -> Bool {
        // commandBarRow=<text>: where the open bar lists the first row whose address or title holds <text>,
        // "command bar row <text>: <n> of <rows>" (0 is the top; the bar shows five before a scroll), or "none" (#1580).
        if let text = dict["commandBarRow"] {
            let items = main.commandBar.result.items
            let at = items.firstIndex { ($0.url ?? $0.title).contains(text) }
            CraLog.note("command bar row \(text): \(at.map { "\($0) of \(items.count)" } ?? "none of \(items.count)")")
            return true
        }
        if let text = dict["commandBarPick"] {
            guard let row = main.commandBar.result.items.first(where: { ($0.url ?? $0.title).contains(text) }) else {
                CraLog.note("command bar pick \(text): none in \(main.commandBar.result.items.count) rows"); return true
            }
            if case .switchToTab = row.kind { CraLog.note("command bar pick \(text): tab") } else { CraLog.note("command bar pick \(text): other") }
            main.commandBar.commit(row)
            return true
        }
        // commandBarIcon=<text> (#755): the open bar's row whose address holds <text> selected, then its favicon as
        // drawn: on the white tile, and in the row's colour when it is a light mark.
        if let text = dict["commandBarIcon"] {
            let bar = main.commandBar
            guard let i = bar.result.items.firstIndex(where: { $0.url?.contains(text) == true }) else {
                CraLog.note("command bar icon \(text): none in \(bar.result.items.count) rows"); return true
            }
            bar.moveSelection(by: i - bar.selectedIndex)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                CraLog.note("command bar icon \(text): row=\(i) selected=\(self.main.commandBar.selectedIndex) \(self.main.debugCommandBarIcon(i))")
            }
            return true
        }
        // commandBarType=<n>: "command bar type <n>: field=18 medium selection=row title=13 medium trailing=13 medium
        // arrow=arc 12.1x12.4", the open bar's field and n-th row as drawn (CommandBarType, #1759).
        if let n = dict["commandBarType"].flatMap(Int.init) {
            CraLog.note("command bar type \(n): \(main.debugCommandBarType(n))")
            return true
        }
        // commandBarPill=<n>: "command bar pill <n>: lead=… tile=… pill=<emoji> <name> gap=… height=…", the open bar's
        // n-th row as drawn: a space's row is Arc's "Focus on" with the space in a pill (CommandBarSpaceRow).
        if let n = dict["commandBarPill"].flatMap(Int.init) {
            CraLog.note("command bar pill \(n): \(main.debugCommandBarPill(n))")
            return true
        }
        // commandBarMove=<n> (#805): the open bar's selection moved n rows, as n presses of ↓ (↑ for a negative n) do.
        // commandBarShown=<label>: "command bar shown <label>: listed=… first=… inView=… selected=… height=… sliding=…",
        // the rows in view. Given with commandBarMove (#1236), it reads them on the step's own turn, laid out right then.
        if let n = dict["commandBarMove"].flatMap(Int.init) {
            let bar = main.commandBar
            for _ in 0..<abs(n) { bar.moveSelection(by: n < 0 ? -1 : 1) }
            if let label = dict["commandBarShown"] { CraLog.note("command bar shown \(label): \(main.debugCommandBarShownNow)") }
            return true
        }
        // commandBarScroll=<dy>[&precise=1] (#1333): a scroll event over the open bar's list, in lines
        // as a wheel's notch or with precise in points as a trackpad's (dy < 0 scrolls down); then
        // "command bar scrolled: listed=… first=… inView=… selected=… offset=…".
        if let dy = dict["commandBarScroll"].flatMap(Int32.init) {
            let shown = main.debugCommandBarScroll(dy, precise: dict["precise"] == "1")
            CraLog.note("command bar scrolled: \(shown)")
            return true
        }
        // commandBarHold=1: the command bar's requests for search suggestions wait for commandBarAnswer; nothing goes
        // to the search engine.
        if dict["commandBarHold"] != nil { SearchSuggestions.debugHeld = true; return true }
        // commandBarAnswer=<a>,<b>,…[&for=<text>]: the held request for what is typed (or for <text>) gets that
        // answer now, as a late one from the network.
        if let answer = dict["commandBarAnswer"] {
            let delivered = main.commandBar.debugSearchAnswer(answer.split(separator: ",").map(String.init), for: dict["for"])
            CraLog.note("command bar answer for \(dict["for"] ?? main.commandBar.query): \(delivered ? "in" : "none waiting")")
            return true
        }
        // commandBarPlace=<label> (#2006): "command bar place <label>: top <d> below the window's top, <d> above its middle,
        // height <h>; …", the open bar's panel in its window and on the focused pane; "closed" while it isn't open.
        if let label = dict["commandBarPlace"] {
            CraLog.note("command bar place \(label): \(main.debugCommandBarPlace)")
            return true
        }
        if let label = dict["commandBarShown"] {
            CraLog.note("command bar shown \(label): \(main.debugCommandBarShown)")
            return true
        }
        // commandBarOpen=sidebar|centred (#1442): "command bar open <how>: drawn=… opened=… moving=<n> fits=…", the bar
        // opened from the sidebar's address or as ⌘L opens it, and its outline as the first frame draws it.
        if let how = dict["commandBarOpen"] {
            CraLog.note("command bar open \(how): \(main.debugCommandBarOpen(fromSidebarAddress: how == "sidebar"))")
            return true
        }
        // commandBarShadow=<label> (#1049): the open bar's shadow panel (room round the bar, opacity, blur, drop).
        // &resizeFirst=<w>x<h> (#2747): the window at that size first, the shadow read in the same turn, as each step of a
        // drag of the window's edge draws it.
        if let label = dict["commandBarShadow"] {
            if let size = dict["resizeFirst"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2, let w = main.window {
                w.setFrame(NSRect(x: w.frame.minX, y: w.frame.maxY - size[1], width: size[0], height: size[1]), display: false)
            }
            NSLog("Cra command bar shadow %@: %@", label, main.debugCommandBarShadow ?? "none")
            return true
        }
        // commandBarBounce=<label> (#1302): what the open bar's last Tab into a scope dipped with the bar: the bar, the
        // shadow panel's shadow and cut-out, the window's own shadow.
        if let label = dict["commandBarBounce"] {
            NSLog("Cra command bar bounce %@: %@", label, main.debugCommandBarBounce)
            return true
        }
        // commandBarDeleteKey=1 (#779): ⌥⌘⌫ pressed in the open bar, through the app as a key press goes (the menus'
        // key equivalents first). A debug readout, so the browser window isn't raised over the bar first.
        if dict["commandBarDeleteKey"] != nil {
            main.debugCommandBarKey(characters: "\u{7f}", keyCode: 51, modifiers: [.command, .option])
            return true
        }
        // commandBarDeleteRow=<text>: the ✕ on the open bar's row whose address holds <text>, as its click calls it
        // (no window server); "command bar deleted <text>: yes|no".
        if let text = dict["commandBarDeleteRow"] {
            let bar = main.commandBar
            let i = bar.result.items.firstIndex { $0.url?.contains(text) == true }
            CraLog.note("command bar deleted \(text): \(i.map { bar.delete(row: $0) } == true ? "yes" : "no")")
            return true
        }
        // commandBarTarget=<label>: what Return in the open bar would run, without running it ("command bar target
        // <label>: <row id> <text> preview=<field text for an arrowed-to row, or ->").
        if let label = dict["commandBarTarget"] {
            CraLog.note("command bar target \(label): \(main.commandBar.debugTarget)")
            return true
        }
        // commandBarDeleteLook=<label>[&pointer=1] (#2048): the selected row's ✕ as drawn, "command bar delete look <label>:
        // fill=<white alpha> mark=<white alpha>", with the pointer put on it for pointer=1, or "none".
        if let label = dict["commandBarDeleteLook"] {
            let look = main.debugCommandBarDeleteLook(main.commandBar.selectedIndex, hover: dict["pointer"] == "1")
            CraLog.note("command bar delete look \(label): \(look ?? "none")")
            return true
        }
        // commandBarDelete=<text> (#779): the open bar's row whose address holds <text> selected, then "command bar
        // delete point: <x> <y>", its ✕ in top-left screen points for scenario.sh's `click bar-delete <text>`, or "none".
        if let text = dict["commandBarDelete"] {
            let bar = main.commandBar
            guard let i = bar.result.items.firstIndex(where: { $0.url?.contains(text) == true }) else {
                CraLog.note("command bar delete point: none"); return true
            }
            bar.moveSelection(by: i - bar.selectedIndex)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, let p = self.main.debugCommandBarDeletePoint(i), let top = NSScreen.screens.first?.frame.maxY else {
                    CraLog.note("command bar delete point: none"); return
                }
                CraLog.note("command bar delete point: \(Int(p.x)) \(Int(top - p.y))")
            }
            return true
        }
        // commandBarKey=<letter>[&ctrl=1]: that key pressed in the open command bar, through the app's event queue
        // (the field editor's key bindings, then the bar's doCommandBy), with the characters a real press carries (#1102).
        if let letter = dict["commandBarKey"], let panel = main.openCommandPanel {
            let codes: [String: UInt16] = ["j": 38, "k": 40, "n": 45, "p": 35, "a": 0, "e": 14]
            let ctrl = dict["ctrl"] == "1"
            // A real ⌃letter carries the control character (⌃J is a line feed) and the letter without modifiers.
            let chars = ctrl ? String(UnicodeScalar((letter.unicodeScalars.first?.value ?? 0x60) - 0x60) ?? "?") : letter
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let ev = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: ctrl ? .control : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: letter,
                                             isARepeat: false, keyCode: codes[letter] ?? 0) {
                    // Through the app's event queue, as a real press arrives, so the bar sees it as the current
                    // event; the bar's window has to be the key one (a scenario brings Cra forward first).
                    NSApp.postEvent(ev, atStart: false)
                }
            }
            CraLog.note("command bar key \(ctrl ? "ctrl-" : "")\(letter): responder=\(panel.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
            return true
        }
        // crashedPage=<label> (#2360): what the shown tab's crashed card says and where it is, "none" without one.
        // &reload=1 presses its link. &ended=killed&code=15 first shows the card as the engine's callback does.
        if let label = dict["crashedPage"] {
            guard let browser = main.currentBrowser else { CraLog.note("crashed page \(label): no page"); return true }
            if let ended = dict["ended"] { CrashedPageView.update(browser, ended: ended, code: Int(dict["code"] ?? "") ?? 0) }
            CraLog.note("crashed page \(label): \(CrashedPageView.shown(on: browser)?.debugReadout(pressReload: dict["reload"] == "1") ?? "none")")
            return true
        }
        // commandBarReturn=<label>: Return in the browser window's open bar, on the selected row (#667).
        if let label = dict["commandBarReturn"] {
            CraLog.note("command bar return \(label): \(main.commandBar.isOpen ? "pressed" : "no bar")")
            main.commandBar.commit()
            return true
        }
        // libraryMore=<label> (#649): the Library's first download row hovered, its ••• and menu.
        if let label = dict["libraryMore"] {
            CraLog.note("library more \(label): " + ((main.shell.sidebarHost as? SidebarView)?.debugLibraryDownloadMore ?? "no sidebar"))
            return true
        }
        // libraryTipStays=<label> (#1172): over 2.5 s of a running download on Library ▸ Downloads, how many row tips
        // left the window (each restarts the hovered row's wait) and how many progress reports kept the rows in place.
        if let label = dict["libraryTipStays"] {
            guard let sidebar = main.shell.sidebarHost as? SidebarView else { CraLog.note("library tip stays \(label): no sidebar"); return true }
            sidebar.debugLibraryTipStays { CraLog.note("library tip stays \(label): \($0)") }
            return true
        }
        // iconPicker=<label>: whether an icon picker is on screen (a space's, a split's, a tab's or a folder's) and
        // what its search field shows, or "closed" (Esc closes it, IconPickerEscape).
        // iconPickerSize=<label>: its popover's and its own size, and where its tabs are.
        if let label = dict["iconPickerSize"] { CraLog.note("icon picker size \(label): \(IconPickerEscapeView.sizeReadout)"); return true }
        if let label = dict["iconPicker"] { CraLog.note("icon picker \(label): \(IconPickerEscapeView.readout)"); return true }
        // emojiPicker=<label>: what the Emoji tab's search found (its text, how many, the first), or "closed".
        if let label = dict["emojiPicker"] { CraLog.note("emoji picker \(label): \(SpaceIconPicker.emojiReadout ?? "closed")"); return true }
        // emojiTones=<label>[&click=<emoji>]: a click on an emoji of the picker's grid or its open skin tones, then the
        // tones open (or "none", or "closed" with no picker) and the open space's emoji.
        if let label = dict["emojiTones"] {
            if let emoji = dict["click"] { SpaceIconPicker.debugClick?(emoji) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                CraLog.note("emoji tones \(label): \(SpaceIconPicker.tonesReadout) space=\(main.focusedSpace.emoji)")
            }
            return true
        }
        // spaceIconPick=<label>[&click=<emoji or symbol>]: a click on that icon in the open tab of Change Space Icon…, then
        // the icon highlighted there (or "closed") and the open space's (#2320).
        if let label = dict["spaceIconPick"] {
            if let name = dict["click"] { SpaceIconPicker.debugPick(name) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in
                let space = main.focusedSpace
                CraLog.note("space icon pick \(label): \(SpaceIconPicker.chosenReadout) space=\(space.symbol ?? (space.emoji.isEmpty ? "none" : space.emoji))")
            }
            return true
        }
        // symbolPicker=<label>: the Icon tab's grid while it is on screen (scope, search text, how many symbols,
        // the first one), or "closed", then the open space's symbol.
        if let label = dict["symbolPicker"] {
            CraLog.note("symbol picker \(label): \(SpaceSymbolGrid.readout ?? "closed") space=\(main.focusedSpace.symbol ?? "none")")
            return true
        }
        // moreFolderIconsOn=1|0: Settings ▸ Tabs ▸ "More folder icons" switched (FolderIconLook).
        if let v = dict["moreFolderIconsOn"] { store.settings.moreFolderIcons = v == "1"; return true }
        // siteIconsOnFoldersOn=1|0: Settings ▸ Tabs ▸ "Site icons on folders" switched (GroupIcon).
        if let v = dict["siteIconsOnFoldersOn"] { store.settings.siteIconsOnFolders = v == "1"; return true }
        // folderIconSet=<pick>&id=<uuid>[&replaces=1|0]: a pick in a folder's picker under More folder icons, as the
        // picker makes it: "folder:<name>", an SF Symbol's name, "emoji:<e>" or "none"; replaces= its Inside Folder |
        // Replace Folder. Logs "folder icon set <pick>: <saved pick|none> replaces=0|1".
        if let pick = dict["folderIconSet"], let id = dict["id"].flatMap(UUID.init(uuidString:)) {
            store.setFolderIconPick(pick == "none" ? nil : FolderIconPick(pickerID: pick), for: id)
            if let r = dict["replaces"] { store.setFolderIconReplaces(r == "1", for: id) }
            let item = store.item(id)
            CraLog.note("folder icon set \(pick): \(item?.folderIconPick?.pickerID ?? "none") replaces=\(item?.folderIconReplaces == true ? 1 : 0)")
            return true
        }
        // selectionGlide=<label>: "selection glide <label>: glide <ms>/<curve> dy=<n>" or "jump", what the shown list drew
        // at the last change of the open tab's row (Selected tab glow, CraCore SelectionGlide).
        if let label = dict["selectionGlide"] {
            CraLog.note("selection glide \(label): \(SpaceListView.debugSelectionGlide(ui: main.sidebarUI) ?? "none")")
            return true
        }
        // folderMotion=<folder UUID>&row=<row UUID> toggles the folder and reads the two animations just queued.
        if let folder = dict["folderMotion"].flatMap(UUID.init(uuidString:)),
           let row = dict["row"].flatMap(UUID.init(uuidString:)) {
            let motion = SpaceListView.debugFolderMotion(folder, rowID: row, ui: main.sidebarUI)
            CraLog.note("folder motion \(dict["label"] ?? folder.uuidString): \(motion ?? "none")")
            return true
        }
        // folderGlyphs=<label>: "folder glyphs <label>: Food=replaced:emoji:🍕, Code=inside:folder:code, Notes=folder, …",
        // each folder header with a view in the shown list and its glyph as drawn (FolderRowView.debugGlyph).
        if let label = dict["folderGlyphs"] {
            CraLog.note("folder glyphs \(label): \(SpaceListView.debugFolderGlyphs(ui: main.sidebarUI) ?? "no list")")
            return true
        }
        // folderIconSuggestions=<label>: "folder icon suggestions <label>: Music keywords=music candidates=4
        // symbols=music.note,…", each folder whose picker asked for More folder icons' Apple Intelligence row in
        // this run, oldest first: the model's keywords, how many candidates the search gave, and the row ("asking",
        // "none").
        if let label = dict["folderIconSuggestions"] {
            CraLog.note("folder icon suggestions \(label): \(FolderIconSuggestionService.shared.readout(store: store))")
            return true
        }
        // folderIcon=<label>&id=<uuid>: a folder's Change Icon… pick, Arc's glyph as "folder:<name>", an SF Symbol by
        // its name, or "none", and whether the folder's front draws it ("drawn" or "not drawn").
        if let label = dict["folderIcon"], let id = dict["id"].flatMap(UUID.init(uuidString:)) {
            let pick = store.item(id)?.folderIconPick
            CraLog.note("folder icon \(label): \(pick?.pickerID ?? "none") \(pick?.image == nil ? "not drawn" : "drawn")")
            return true
        }
        // libraryShown=<label> (#649): the Library's page on screen, or "closed".
        // tabIcon=picker|emoji:<e>|symbol:<name>|none[&tab=<tab id, or text in its address>] (#640): Change Icon…
        // on the selected tab, or on that tab without selecting it, see testTabIcon.
        if let step = dict["tabIcon"] { main.testTabIcon(step, tab: dict["tab"]); return true }
        if let label = dict["libraryShown"] {
            CraLog.note("library shown \(label): \(main.sidebarUI.libraryPage?.rawValue ?? "closed")")
            return true
        }
        // libraryBoostSwitch=<label> (#1952): how many times a Boost row's switch has slid to its new state since launch.
        // A switch that jumps (Reduce Motion, a row that was rebuilt) doesn't count.
        if let label = dict["libraryBoostSwitch"] {
            CraLog.note("library boost switch \(label): slides=\(BoostRowCell.debugSwitchSlides)")
            return true
        }
        // themeEditorShown=<label>: whether the theme editor (Edit Theme Color…) is open on the front window, and
        // for which space: "yes <title>" or "no".
        if let label = dict["themeEditorShown"] {
            let panel = main.window?.childWindows?.lazy.compactMap { $0 as? StyleEditorPanel }.first(where: { !$0.isClosing })
            CraLog.note("theme editor shown \(label): \(panel.map { "yes \(store.space($0.spaceID ?? UUID())?.title ?? "?")" } ?? "no")")
            return true
        }
        // windowUndo=<label>: what the front window's undo manager holds, as ⌘Z there would find it: the home page's or
        // the bar's typing steps left behind once its search closed called into freed memory
        // (crash-command-bar-undo-after-close).
        if let label = dict["windowUndo"] {
            let undo = main.window?.undoManager
            CraLog.note("window undo \(label): canUndo=\(undo?.canUndo == true ? 1 : 0) action=\(undo?.undoActionName ?? "-")")
            return true
        }
        // commandBarRows=<label>: the open command bar's rows, top to bottom, each as kind:address
        // (the title when it has none), so a scenario reads which tabs ⌘T found (#307), with its
        // mode and the selected row (#379, #382). An open Little Window's or Peek's bar gets a line
        // of its own ("<label> peek:"). icons=1: each row with the icon it draws after it, "{picture}" for its
        // favicon on hand, else "{<symbol>}", as CommandBarView draws a row (a group's icon, GroupIcon).
        // commandBarField=<label> (#1074): what the open bar's field shows, the highlighted row's fill or what was typed.
        // commandBarLeavesCra=<label>: ⌘T, then at once Cra stops being the active app, as ⌘Tab to another app right
        // after ⌘T does (#1427). commandBarKeys=<label>: whether the bar is open, its panel holds the keys, and Cra is
        // the active app. While another app is in front the panel must not hold them: what's typed there went into it.
        if let label = dict["commandBarLeavesCra"] {
            main.openCommandBar(.newTab)
            // Finder comes to the front, as ⌘Tab brings an app: Cra hands it the activation (macOS 14's cooperative
            // activation), and it takes it.
            let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
            if let finder {
                NSApp.yieldActivation(to: finder)
                finder.activate()
            }
            CraLog.note("command bar leaves cra \(label): opened, \(finder == nil ? "no Finder" : "Finder activated")")
            return true
        }
        if let label = dict["commandBarKeys"] {
            // level=<n>: the panel's window level, floating (3) while Cra is in front, normal (0) while it waits for Cra.
            CraLog.note("command bar keys \(label): open=\(main.commandBar.isOpen ? 1 : 0) panelKey=\(main.commandPanel.isKeyWindow ? 1 : 0) craActive=\(NSApp.isActive ? 1 : 0) level=\(main.commandPanel.level.rawValue)")
            return true
        }
        // commandBarLook=<label>: whether the front window's bar is open and draws dark, and its tint over the material
        // ("#RRGGBB at <alpha>"): an Incognito window's bar is dark whatever View ▸ Appearance says (#1702).
        // commandBarGlass=<label>[&set=0|1]: whether the bar wears Liquid Glass (Discussion #2011), and its tint over it;
        // set= turns Settings' switch off or on first.
        if let label = dict["commandBarGlass"] {
            if let set = dict["set"] { store.settings.liquidGlassCommandBar = set == "1" }
            CraLog.note("command bar glass \(label): open=\(main.commandBar.isOpen ? 1 : 0) \(main.commandHost.debugGlass) panel=\(main.commandHost.debugPanel)")
            return true
        }
        // commandBarRowFill=<label>: "command bar row <label>: selected=#RRGGBB at 0.86", the selected row's fill (#2433).
        if let label = dict["commandBarRowFill"] {
            CraLog.note("command bar row \(label): selected=\(main.commandHost.debugRowFill)")
            return true
        }
        if let label = dict["commandBarLook"] {
            let dark = main.commandPanel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // pixel=: the middle of the bar's own window as the window server has it ("RRGGBBAA"), what a person sees; drawn
            // in the browser window (#1927), the middle of the bar there as the screen shows it ("RRGGBB").
            let panel: CommandBarPanel = main.commandPanel
            let pixel = (panel.hosted ? panel.content.flatMap(WindowColourProbe.colour(at:)) : WindowColourProbe.ownPixel(panel)) ?? "-"
            CraLog.note("command bar look \(label): open=\(main.commandBar.isOpen ? 1 : 0) dark=\(dark ? 1 : 0) panel=\(main.commandHost.debugPanel) pixel=\(pixel)")
            return true
        }
        // Insert through the live AppKit editor and read it before a queued view update can hide a gap.
        if let input = dict["commandBarEdit"], let editor = main.commandPanel.firstResponder as? NSTextView {
            editor.insertText(input, replacementRange: editor.selectedRange())
            CraLog.note("command bar edit: query=\(main.commandBar.query.debugDescription) field=\(editor.string.debugDescription) suffix=\(editor.selectedRange().length)")
            return true
        }
        // commandBarCommands=<commands>: editing commands through the live field editor, as the keys send them, comma
        // separated: selectAll (⌘A, Edit ▸ Select All) or a key binding's selector without its colon
        // (moveToBeginningOfLineAndModifySelection for ⇧⌘←, deleteBackward for Delete), which goes past the bar's own
        // handling first, as a key's does. &label=<label>. Logs "command bar commands <label>: query=… field=… selected=<start>+<length>" (#1846).
        if let list = dict["commandBarCommands"], let editor = main.commandPanel.firstResponder as? NSTextView {
            for command in list.split(separator: ",") {
                if command == "selectAll" { editor.selectAll(nil) } else { editor.doCommand(by: NSSelectorFromString(command + ":")) }
            }
            let r = editor.selectedRange()
            CraLog.note("command bar commands \(dict["label"] ?? "-"): query=\(main.commandBar.query.debugDescription) field=\(editor.string.debugDescription) selected=\(r.location)+\(r.length)")
            return true
        }
        // commandBarMark=<text>: an input method's text not yet confirmed (marked, underlined), as Japanese typing sets it,
        // at the caret; commandBarMark=commit&text=<text> confirms it as the input method does on Return (#1803).
        if let input = dict["commandBarMark"], let editor = main.commandPanel.firstResponder as? NSTextView {
            if input == "commit" {
                editor.insertText(dict["text"] ?? "", replacementRange: editor.markedRange())
            } else {
                let length = (input as NSString).length
                editor.setMarkedText(input, selectedRange: NSRange(location: length, length: 0),
                                     replacementRange: editor.hasMarkedText() ? editor.markedRange() : NSRange(location: NSNotFound, length: 0))
            }
            CraLog.note("command bar mark: query=\(main.commandBar.query.debugDescription) field=\(editor.string.debugDescription) marked=\(editor.hasMarkedText() ? 1 : 0)")
            return true
        }
        if let label = dict["commandBarField"] {
            CraLog.note("command bar field \(label): \(main.commandBar.previewText ?? main.commandBar.query)")
            return true
        }
        // commandBarClose=<label>[&press=1]: whether each command bar's field row ends in the ✕ tile, the browser window's
        // and each Little Window's ("main", "little", "peek"); press=1 presses the Little Windows' tiles, then "open=0|1".
        if let label = dict["commandBarClose"] {
            CraLog.note("command bar close \(label) main: shown=\(main.commandHost?.debugCloseShown == true ? 1 : 0)")
            for w in littleWindows {
                let pressed = dict["press"] == "1" && w.commandHost.debugPressClose()
                CraLog.note("command bar close \(label) \(w.isPeek ? "peek" : "little"): shown=\(w.commandHost.debugCloseShown ? 1 : 0)"
                            + (dict["press"] == "1" ? " pressed=\(pressed ? 1 : 0) open=\(w.commandBar.isOpen ? 1 : 0)" : ""))
            }
            return true
        }
        if let label = dict["commandBarRows"] {
            let icons = dict["icons"] == "1"
            func line(_ name: String, _ bar: CommandBarController) {
                let rows = bar.result.items.map { row -> String in
                    let kind: String
                    switch row.kind {
                    case .switchToTab: kind = "tab"
                    case .archived: kind = "archived"
                    case .history: kind = "history"
                    default: kind = "other"
                    }
                    let picture = row.faviconKey.flatMap { favicons.image(forKey: $0) } != nil
                    let icon = !icons ? "" : picture ? "{picture}" : "{\(row.symbol ?? "globe")}"
                    return "\(kind):\(row.url ?? row.title)\(icon)"
                }
                // completion=: the grey text the bar completes to, "-" for none (#667).
                NSLog("Cra command bar rows %@: open=%d mode=%@ selected=%d %@ completion=%@", name, bar.isOpen ? 1 : 0,
                      bar.mode == .newTab ? "newTab" : "editURL", bar.selectedIndex, rows.joined(separator: " | "),
                      bar.result.inlineCompletion ?? "-")
            }
            line(label, main.commandBar)
            for l in littleWindows where l.commandBar.isOpen { line("\(label) \(l.isPeek ? "peek" : "little")", l.commandBar) }
            return true
        }
        // commandBarTime=<query>: how long ⌘T's engine takes for each prefix of <query>, as typing it does,
        // the index built fresh first (#617): the per-keystroke cost at scale, in cra.log.
        if let typed = dict["commandBarTime"] {
            let engine = main.commandBar.engine
            engine.resetIndex()
            // prepared=1: the index built as the bar's opening builds it (off the main thread), a second before typing.
            let prepared = dict["prepared"] == "1"
            if prepared { engine.prepareIndex() }
            let run = { [weak self] in
                guard let self else { return }
                var lines: [String] = []
                for end in 1...max(1, typed.count) {
                    let q = String(typed.prefix(end))
                    let start = DispatchTime.now().uptimeNanoseconds
                    let r = engine.suggestions(for: q, mode: .newTab, currentTabID: nil)
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                    lines.append("\(q)=\(String(format: "%.1f", ms))ms(\(r.items.count))")
                }
                CraLog.note("command bar time\(prepared ? " prepared" : ""): tabs=\(self.store.allTabs().count) history=\(self.store.history.count) archive=\(self.store.archive.count) " + lines.joined(separator: " "))
            }
            if prepared { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { run() } } } else { run() }
            return true
        }
        // sidebarBuild=<label>: the sidebar lists' rebuilds since the last readout, then reset (#618).
        if let label = dict["sidebarBuild"] {
            CraLog.note("sidebar build \(label): \(SpaceListView.stats.line)")
            SpaceListView.stats = .init()
            return true
        }
        // commandBarDetail=<label>: the main window's bar rows as kind:subtitle, which only the rows shown
        // get (#617).
        if let label = dict["commandBarDetail"] {
            let rows = main.commandBar.result.items.map { row -> String in
                switch row.kind {
                case .switchToTab: return "tab:\(row.subtitle)"
                case .archived: return "archived:\(row.subtitle)"
                case .history: return "history:\(row.subtitle)"
                default: return "other:\(row.subtitle)"
                }
            }
            CraLog.note("command bar detail \(label): \(rows.joined(separator: " | "))")
            return true
        }
        // sidebarShown=<label>: whether the main window shows its sidebar, and the View menu's
        // Hide/Show Sidebar row as the menu bar has it: title and the key it answers to, which
        // is the user's own when System Settings ▸ Keyboard ▸ App Shortcuts names the row (#253).
        if let label = dict["sidebarShown"] {
            func row(in menu: NSMenu) -> NSMenuItem? {
                for i in menu.items {
                    if i.representedObject as? String == "toggleSidebar" { return i }
                    if let sub = i.submenu, let found = row(in: sub) { return found }
                }
                return nil
            }
            let item = NSApp.mainMenu.flatMap(row(in:))
            let mods = item.map { m in
                [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                    .filter { m.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
            } ?? ""
            // presentation: docked, hidden or heldOpen (SidebarPresentation, #483).
            CraLog.note("sidebar shown \(label): visible=\(main.sidebarVisible ? 1 : 0) menu=\(item?.title ?? "-") key=\(mods)\(item?.keyEquivalent ?? "-") presentation=\(main.sidebarPresentation.mode)")
            return true
        }
        // menuRows=<menu>[&label=<label>]: a menu bar menu's rows as it draws them once validated
        // (hidden rows left out), "|" between rows and "──" for a separator: Arc's File menu (#279).
        // marks=1 also puts ✓ before a checked row and " (off)" after a dimmed one (#333);
        // icons=1 puts [icon] before a row with an image; tips=1 puts [tip] before one whose
        // full title is available as a tooltip (#471). hidden=1 lists the hidden rows too, with
        // " (hidden)" after each, or " (hidden, keys)" when it still takes its shortcut (#622).
        // spacesMenuChange=add|moveLastFirst|renameFirst|deleteFirst mutates the temporary scenario
        // store, so reopening this lazy menu proves it follows live Space changes (#471).
        if let change = dict["spacesMenuChange"] {
            switch change {
            case "add":
                store.createSpace(title: dict["title"] ?? "Added", emoji: dict["emoji"] ?? "", symbol: dict["symbol"], focus: false)
            case "moveLastFirst":
                if let id = store.spaceOrder.last { store.moveSpace(id, to: 0) }
            case "renameFirst":
                if let id = store.spaceOrder.first, var space = store.space(id), let title = dict["title"] {
                    space.rename(to: title)
                    store.updateSpace(space)
                }
            case "removeFirstIcon":
                if let id = store.spaceOrder.first, var space = store.space(id) {
                    space.icon = .none
                    store.updateSpace(space)
                }
            case "deleteFirst":
                if let id = store.spaceOrder.first { store.deleteSpace(id) }
            default:
                CraLog.note("spaces menu change: unknown \(change)")
            }
            return true
        }
        // menuPress=<menu>/<row>: the row chosen from the menu bar as a click chooses it, once AppKit has validated it
        // (#680: Edit ▸ Redo on an easel; a posted ⇧⌘Z doesn't match the menu as a typed one does).
        if let path = dict["menuPress"]?.split(separator: "/").map(String.init), path.count == 2 {
            let menu = NSApp.mainMenu?.items.first { $0.title == path[0] }?.submenu
            menu?.update()
            if let menu, let i = menu.items.firstIndex(where: { $0.title == path[1] }), menu.items[i].isEnabled {
                menu.performActionForItem(at: i)
            } else {
                CraLog.note("menu press \(path.joined(separator: "/")): no enabled row")
            }
            return true
        }
        // systemLooks=<label> (#1584): how often the default browser, the Dock and the login item were looked up.
        if let label = dict["systemLooks"] {
            let looks = SystemIntegration.shared.looks
            CraLog.note("system looks \(label): browser=\(looks.browser) dock=\(looks.dock) loginItem=\(looks.loginItem)")
            return true
        }
        // systemLooksOnMain=<label>: how many of the Dock's and the login item's looks ran on the main thread; Cra coming
        // forward makes them off it (Discord, nyx: ⌘Tab back to Cra took about a second).
        if let label = dict["systemLooksOnMain"] {
            let looks = SystemIntegration.shared.looksOnMain
            CraLog.note("system looks on main \(label): dock=\(looks.dock) loginItem=\(looks.loginItem)")
            return true
        }
        if let title = dict["menuRows"] {
            let menu = NSApp.mainMenu?.items.first { $0.title == title }?.submenu
            if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
            menu?.update()
            // A delegate may have inserted new rows after AppKit's validation pass. Validate
            // their explicit targets too, as opening the menu normally does.
            for item in menu?.items ?? [] {
                if let validator = item.target as? NSMenuItemValidation {
                    item.isEnabled = validator.validateMenuItem(item)
                }
            }
            let marks = dict["marks"] == "1"
            let icons = dict["icons"] == "1"
            let visibleIcons = dict["icons"] == "visible"
            let tips = dict["tips"] == "1"
            let withHidden = dict["hidden"] == "1"
            let rows: [String] = menu?.items.filter { withHidden || !$0.isHidden }.map { item -> String in
                if item.isSeparatorItem { return "──" }
                let mark = marks && item.state == .on ? "✓" : ""
                let hasIcon = (icons && item.image != nil) || (visibleIcons && item.requestsVisibleImage)
                let icon = hasIcon ? "[icon]" : ""
                let tip = tips && item.toolTip != nil ? "[tip]" : ""
                let disabled = marks && !item.isEnabled ? " (off)" : ""
                let hidden = item.isHidden ? (item.allowsKeyEquivalentWhenHidden ? " (hidden, keys)" : " (hidden)") : ""
                return mark + icon + tip + item.title + disabled + hidden
            } ?? []
            CraLog.note("menu rows \(dict["label"] ?? title): \(rows.joined(separator: "|"))")
            return true
        }
        // servicesMenu=<label> (#2205): whether AppKit has Cra's Services menu (NSApp.servicesMenu), the menu macOS
        // routes Services and Shortcuts-app keyboard shortcuts through, and whether it is the Cra menu's Services row.
        if let label = dict["servicesMenu"] {
            let services = NSApp.servicesMenu
            let craMenu = NSApp.mainMenu?.items.first { $0.title == "Cra" }?.submenu
            let row = craMenu?.items.first { $0.title == AppMenu.servicesTitle }
            let same = row?.submenu != nil && row?.submenu === services
            CraLog.note("services menu \(label): registered=\(services == nil ? 0 : 1) row=\(row == nil ? "none" : same ? "Services" : "other")")
            return true
        }
        // rowLook=<label> (#2206): "row look <label>: <title>{icon=<square|globe|favicon> gap=<pt>}|… newTab gap=<pt>
        // toggle x=<pt> drop=<pt>", what each tab row in the window's sidebar draws for its icon and where its name starts
        // after it, top to bottom, the New Tab row's, and the sidebar toggle's box and glyph drop. Only without `label=`:
        // `rowLook=<id>&label=<label>` is one row's fill and lift (#831, AppDelegate+DebugURL5), which this ran before.
        if let label = dict["rowLook"], dict["label"] == nil {
            func views<T: NSView>(_ type: T.Type, in v: NSView?) -> [T] {
                guard let v, !v.isHidden else { return [] }
                return (v as? T).map { [$0] } ?? v.subviews.flatMap { views(type, in: $0) }
            }
            let root = main.window?.contentView
            let rows = views(TabRowView.self, in: root).filter { $0.window != nil }
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
            let tabs = rows.map { "\($0.text){\($0.debugIconLook)}" }.joined(separator: "|")
            let newTab = views(NewTabRowView.self, in: root).first.map { String(format: "%g", $0.debugTitleGap) } ?? "none"
            let toggle = views(SidebarTopBarView.self, in: root).first?.sidebarToggleButton
            let t = toggle.map { "x=\(String(format: "%g", $0.frame.minX)) drop=\(String(format: "%g", $0.glyphDrop))" } ?? "none"
            CraLog.note("row look \(label): \(tabs) newTab gap=\(newTab) toggle \(t)")
            return true
        }
        // labelPixels=<label>[&scale=<n>] (#2374): "label pixels <label>: <off>/<all>[ <first off>]", the names showing in the
        // main window and how many sit between a 1x screen's pixels. scale has them settle as macOS 15 needs it there (off: as
        // this Mac draws them) and stays until the next.
        if let label = dict["labelPixels"] {
            SidebarLabel.debugScale = dict["scale"].flatMap(Double.init).map { CGFloat($0) }
            func labels(in v: NSView?) -> [SidebarLabel] {
                guard let v, !v.isHidden else { return [] }
                return ((v as? SidebarLabel).map { [$0] } ?? []) + v.subviews.flatMap { labels(in: $0) }
            }
            let all = labels(in: main.window?.contentView).filter { !$0.stringValue.isEmpty && $0.frame.height > 0 }
            all.forEach { $0.viewDidChangeBackingProperties() }
            let off = all.filter { let y = $0.convert($0.bounds, to: nil).minY; return abs(y - y.rounded()) > 0.01 }
            CraLog.note("label pixels \(label): \(off.count)/\(all.count)" + (off.first.map { " \($0.stringValue)" } ?? ""))
        }
        // rowTops=<label>[&scale=<n>] (#2206): "row tops <label>: <title>=<pt>|… newTab=<pt>", how far down its row each
        // tab row's name starts in the window's sidebar, top to bottom, and "New Tab"'s. scale lays the rows out for a
        // screen of that scale first (1: a 1x screen's, on this one) and stays until the next.
        if let label = dict["rowTops"] {
            if let scale = dict["scale"].flatMap(Double.init) {
                SidebarRowView.debugScale = CGFloat(scale)
                func relayout(_ v: NSView) { if v is SidebarRowView { v.needsLayout = true }; v.subviews.forEach(relayout) }
                main.window?.contentView.map(relayout)
                main.window?.contentView?.layoutSubtreeIfNeeded()
            }
            func views<T: NSView>(_ type: T.Type, in v: NSView?) -> [T] {
                guard let v, !v.isHidden else { return [] }
                return (v as? T).map { [$0] } ?? v.subviews.flatMap { views(type, in: $0) }
            }
            let root = main.window?.contentView
            let tabs = views(TabRowView.self, in: root).filter { $0.window != nil }
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
                .map { "\($0.text)=\($0.debugTitleTop)" }.joined(separator: "|")
            let newTab = views(NewTabRowView.self, in: root).first?.debugTitleTop ?? "none"
            CraLog.note("row tops \(label): \(tabs) newTab=\(newTab)")
            return true
        }
        // exportData=1: Settings ▸ Advanced ▸ Export Data's click (#1200). With CRA_TEST_EXPORT_DATA the file goes to
        // the data folder instead of the save panel.
        if dict["exportData"] != nil { SidebarExport.runDataExport(store, in: nil); return true }
        // endSheets=1: every open sheet (a save panel, a dialog) cancelled, as Escape would.
        if dict["endSheets"] != nil {
            for w in NSApp.windows { if let sheet = w.attachedSheet { w.endSheet(sheet, returnCode: .cancel) } }
            return true
        }
        // activations=<label>: whether Cra is the active app, and how many requests to bring it to
        // the front went through while it was in the background (#274).
        if let label = dict["activations"] {
            CraLog.note("activations \(label): active=\(NSApp.isActive ? 1 : 0) background=\(CraApplication.backgroundActivations)")
            return true
        }
        // calendarMeeting=now (#758): the Calendar favorite reads a call that started a minute ago and has a Join
        // link; calendarTick=1 is what the 30 s timer does (the countdown and the Join card move on); meetingCard=
        // <label> says whether the Join card is up and how many other apps' windows are over the browser window, then
        // where the card is beside its tile (#1983).
        if dict["calendarMeeting"] == "now" {
            let now = Date()
            LiveCalendarClient.shared.setDemo([CalendarPreview.Event(title: "Weekly sync", start: now.addingTimeInterval(-60),
                                                                     end: now.addingTimeInterval(3600), meetingURL: "https://zoom.us/j/758")],
                                              favorite: "https://calendar.google.com/calendar/u/0/r", profilePath: nil)
            return true
        }
        if dict["calendarTick"] != nil { NotificationCenter.default.post(name: LiveCalendarClient.changed, object: nil); return true }
        if let label = dict["meetingCard"] {
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let mainOver = main.window.map { String(LittleWindowRaise.othersOver($0.windowNumber, in: info)) } ?? "-"
            CraLog.note("meeting card \(label): \(MeetingReminder.shared.debugState) active=\(NSApp.isActive ? 1 : 0) mainOver=\(mainOver)\(MeetingReminder.shared.debugPlace)")
            return true
        }
        // pageWindows=<label>: the page windows Chromium has shown, how many it showed away from every
        // Cra window on screen, and how many macOS animates in and out (#354).
        if let label = dict["pageWindows"] { CraLog.note("page windows \(label): \(CraEngineRuntime.pageWindowsReadout)"); return true }
        // hostBrowserView=<label>: whether Chrome finds the browser element of each profile's hidden Browser, which
        // its Settings looked for; hostBrowserViewHidden=1|0 takes it away (and back), as on the Mac where Clear
        // browsing data's Cancel crashed Cra 0.1.50 (crash-clear-browsing-data-cancel).
        if let label = dict["hostBrowserView"] { CraLog.note("host browser view \(label): \(CraEngineRuntime.pageHostBrowserViewReadout)"); return true }
        // hostPaintsActive=<label>: whether each hidden Browser paints as active, so Chrome's bubbles on it (Google's
        // "Continue as") draw their buttons enabled while Cra's window is key (#1595).
        if let label = dict["hostPaintsActive"] { CraLog.note("host paints active \(label): \(CraEngineRuntime.pageHostPaintsActiveReadout)"); return true }
        if let hidden = dict["hostBrowserViewHidden"] { CraEngineRuntime.setPageHostBrowserViewsHidden(hidden == "1"); return true }
        // rendererReuse=1: a renderer process started inside the notice that the one before it ended
        // (crash-extensions-renderer-reused-on-exit); its steps go to Chrome's log.
        if dict["rendererReuse"] == "1" { CraEngineRuntime.reuseRendererInsideExitNotice(); return true }
        // appWindows=<label>: every window of Cra's on screen (on any macOS Space), front to back, by class, size and parent: what
        // a page's feature put up when no other readout knows its window (the share picker, web features).
        if let label = dict["appWindows"] {
            for w in (NSWindow.windowNumbers(options: .allSpaces) ?? []).compactMap({ NSApp.window(withWindowNumber: $0.intValue) })
            where w.isVisible && w.alphaValue > 0 {
                CraLog.note("app window \(label): \(NSStringFromClass(type(of: w))) \(Int(w.frame.width))x\(Int(w.frame.height)) at \(Int(w.frame.minX)),\(Int(w.frame.minY)) level=\(w.level.rawValue) parent=\(w.parent.map { NSStringFromClass(type(of: $0)) } ?? "-")")
            }
            CraLog.note("app windows \(label): done")
            return true
        }
        // taskManagerEnd=<page title>: in Chrome's Task Manager, the page's row picked and "End task" pressed,
        // through the window's accessibility elements as VoiceOver would (#855).
        if let title = dict["taskManagerEnd"] { CraLog.note("task manager end \(title): \(TaskManagerAccess.endTask(title: title))"); return true }
        // chromeWindows=<label>: Chromium's own windows (its tab strip and toolbar) a user could see,
        // on screen and not see-through, each named (#472).
        if let label = dict["chromeWindows"] {
            let chrome: AnyClass? = NSClassFromString("NativeWidgetMacNSWindow")
            let all = NSApp.windows.filter { w in chrome.map { w.isKind(of: $0) } == true }
            let seen = all.filter { $0.isVisible && $0.alphaValue > 0 }
            for w in seen {
                CraLog.note("chrome window \(label): \(NSStringFromClass(type(of: w))) '\(w.title)' alpha=\(w.alphaValue) frame=\(NSStringFromRect(w.frame)) child=\(w.parent != nil ? 1 : 0)")
            }
            CraLog.note("chrome windows \(label): seen=\(seen.count) of \(all.count) (\(all.map { "\(NSStringFromClass(type(of: $0))) \($0.isVisible ? "on" : "off") a\($0.alphaValue) \(Int($0.frame.width))x\(Int($0.frame.height)) parent=\($0.parent.map { NSStringFromClass(type(of: $0)) } ?? "-")" }.joined(separator: ", ")))")
            return true
        }
        // pip=<label>: Chromium's Picture in Picture window as Cra keeps it; pipKey=space|force asks
        // it to become key the ways Chromium can leave it open to that (#262); pipDrop=left|right|top|bottom
        // lets it go half past that edge of the screen, as a mouse drag does (#332; with the setting on, left and right
        // tuck it away, and tucked= says where, #2680); pipClick=<n> clicks
        // the video, as the last of n quick clicks (2: a double click, back to the tab); pipSeek=<0…1>
        // presses the scrubber that far along; pipSize=<0…1> resizes it to that share of its
        // display's width; pipButton=back|minimize|close clicks that hover button (#434); pipShow=1
        // shows the hover controls and keeps them up until the pointer comes and goes (#463);
        // pipPointer=readd|enter|move puts Chromium's tracking area back or sends its window the pointer (#535);
        // pipPinch=<m>,<m>… pinches it, one trackpad magnification per value (#534).
        if let label = dict["pip"] { NSLog("Cra pip %@: %@", label, PictureInPictureChrome.shared.readout()); return true }
        // animations=<label>: every layer in Cra's windows with an animation attached (#1068).
        // windowShadow=<label>: "window shadow <label>: shadow=… opaque=…" for the front window (#1068). shadow= is whether
        // the window casts one, the system's or the drawn one; drawnShadow=<label> tells them apart.
        // gpuMemory=<label>: "gpu memory <label>: <MB> MB", the GPU process's footprint, where a hidden tab's kept
        // compositor held a window of buffers for good (cra-page-compositor.patch, #1068).
        if let label = dict["gpuMemory"] {
            var sampler = PerfProcessSampler()
            let gpu = sampler.read().filter { $0.kind == .gpu }.compactMap(\.footprintBytes).reduce(0, +)
            CraLog.note("gpu memory \(label): \(gpu / 1_048_576) MB")
            return true
        }
        if let label = dict["windowShadow"], let w = main.window {
            let casts = w.hasShadow || main.drawnShadow?.isShown == true
            CraLog.note("window shadow \(label): shadow=\(casts) opaque=\(w.isOpaque)")
            return true
        }
        // drawnShadow=<label>: "drawn shadow <label>: system=… drawn=active|inactive|none visible=… below=… frame=… window=…
        // shadowWindow=… look=dark|light", the front window's shadow drawn once under it (DrawnWindowShadow, #1068).
        if let label = dict["drawnShadow"], let w = main.window {
            CraLog.note("drawn shadow \(label): system=\(w.hasShadow) " + (main.drawnShadow?.readout ?? "drawn=none")
                        + " window=\(w.windowNumber) shadowWindow=\(main.drawnShadow?.windowNumber ?? 0)"
                        + (main.drawnShadow?.isShown == true ? " look=\(main.drawnShadow?.shownAppearance ?? "none")" : ""))
            return true
        }
        // windowRim=<label>: "window rim <label>: drawn=true white=… width=… radius=… fills=… top=…" or "drawn=false", the
        // light line inside the front window's edge that it draws while the system's shadow is off (WindowRim, #1881).
        if let label = dict["windowRim"], main.window != nil {
            CraLog.note("window rim \(label): " + (main.windowRim?.readout ?? "drawn=false"))
            return true
        }
        // shadowMacOS=<n> or <n>.<m>: the window's shadow as Cra picks it on that macOS (WindowShadow.drawsShadow, #1672,
        // #2266; 27 is 27.0); 0 goes back to the macOS it runs on.
        if let raw = dict["shadowMacOS"] {
            let parts = raw.split(separator: ".").map { Int($0) }
            if let major = parts.first ?? nil, parts.count <= 2, !parts.contains(nil) {
                DrawnWindowShadow.macOSOverride = major > 0 ? (major, parts.count == 2 ? parts[1]! : 0) : nil
                main.refreshShadow()
            }
            return true
        }
        // windowOutline=<label>: "window outline <label>: hugs=true|false left=… right=… top=… bottom=…", how far Mission
        // Control's outline reaches past the front window for the windows attached to it (WindowOutline, #1693).
        if let label = dict["windowOutline"], let w = main.window {
            func attached(to w: NSWindow) -> [NSWindow] {
                (w.childWindows ?? []).filter(\.isVisible).flatMap { [$0] + attached(to: $0) }
            }
            let o = WindowOutline(window: w.frame, attached: attached(to: w).map(\.frame))
            CraLog.note("window outline \(label): hugs=\(o.hugs)"
                        + String(format: " left=%.0f right=%.0f top=%.0f bottom=%.0f", o.left, o.right, o.top, o.bottom))
            return true
        }
        // drawnShadowFits=<label>: "drawn shadow fits <label>: true|false shadow=… window=…", whether the drawn shadow's
        // window sits round the window as its look says, not pushed down under the menu bar.
        if let label = dict["drawnShadowFits"], let w = main.window {
            let f = w.frame
            CraLog.note("drawn shadow fits \(label): \(main.drawnShadow?.fits == true) " + (main.drawnShadow?.readout ?? "drawn=none")
                        + String(format: " window=%.0f,%.0f,%.0fx%.0f", f.minX, f.minY, f.width, f.height))
            return true
        }
        // drawnShadowMenuBar=<label>: "drawn shadow menu bar <label>: clear=true|false top=… menuBar=…", whether the drawn
        // shadow's window stays out of the menu bar, which turns solid when any window reaches into it.
        if let label = dict["drawnShadowMenuBar"] {
            CraLog.note("drawn shadow menu bar \(label): " + (main.drawnShadow?.menuBarReadout ?? "clear=false drawn=none"))
            return true
        }
        // backdropCutout=<label>: "backdrop cutout <label>: …" with the holes left out of the window's blur under the page
        // cards and the capture layers' frames (#1402); backdropCutoutMode=off|mask|strips picks how, to compare the cost.
        if let mode = dict["backdropCutoutMode"].flatMap(ShellView.CutoutMode.init(rawValue:)) {
            main.shell.cutoutMode = mode
            return true
        }
        if let label = dict["backdropCutout"] {
            CraLog.note("backdrop cutout \(label): " + main.shell.backdropCutoutReadout)
            return true
        }
        // powerSaving=0|1: Settings ▸ Advanced ▸ Power saving mode, as its switch sets it (#1068).
        if let v = dict["powerSaving"] { store.settings.powerSavingMode = v == "1"; return true }
        // powerSavingChoice=off|lowBattery|onBattery|always: the picker's choice; onBattery=0|1|mac stands in for the
        // plug, batteryLevel=<percent>|mac for the charge (#1483).
        if let v = dict["powerSavingChoice"], let choice = PowerSaving(rawValue: v) { store.settings.powerSaving = choice; return true }
        if let v = dict["onBattery"] { PowerSource.shared.force(v == "mac" ? nil : v == "1"); return true }
        if let v = dict["batteryLevel"] { PowerSource.shared.force(level: Int(v)); return true }
        if let label = dict["animations"] { CraLog.note("animations \(label): \(RunningAnimations.readout())"); return true }
        // docPip=<label>: the Document Picture in Picture windows (Meet's) and whether each is on screen;
        // docPipDrop=left|right|bottom lets the first go half past that edge, as a drag of its top bar does (#702).
        if let label = dict["docPip"] { NSLog("Cra docPip %@: %@", label, DocumentPictureInPictureSpring.shared.readout()); return true }
        // pipAx=<label>: what accessibility answers for the Picture in Picture windows and the main window.
        if let label = dict["pipAx"] { CraLog.note(PictureInPictureAccessibility.readout(label, main: main.window)); return true }
        if let edge = dict["docPipDrop"] { DocumentPictureInPictureSpring.shared.debugDrop(edge); return true }
        if let count = dict["pipClick"].flatMap(Int.init) { PictureInPictureChrome.shared.debugClick(count, behind: dict["behind"] == "1"); return true }
        // pipOrderWatch=<label>: the browser window's place against the other app's window in front of it, for 5 s (#1882).
        if let label = dict["pipOrderWatch"] { PictureInPictureOrderWatch.start(label); return true }
        if dict["pipCaptions"] != nil { CraLog.note("pip captions: \(PictureInPictureChrome.shared.captionsReadout())"); return true }
        if dict["pipPoint"] != nil { CraLog.note("pip point: \(PictureInPictureChrome.shared.debugPoint())"); return true }
        // pipEdgePoint=inside|outside: the PiP window's bottom edge zone or Cra's window's middle (#1883); cursorRead=1: the cursor shown.
        if let w = dict["pipEdgePoint"] { CraLog.note("pip edge point: \(PictureInPictureCursorReadouts.edgePoint(w))"); return true }
        if dict["cursorRead"] != nil { CraLog.note("cursor now: \(PictureInPictureCursorReadouts.cursorRead())"); return true }
        if let at = dict["pipSeek"].flatMap(Double.init) { PictureInPictureChrome.shared.debugSeek(at); return true }
        if let name = dict["pipButton"] { PictureInPictureChrome.shared.debugPress(name); return true }
        // pipForget=1: Cra forgets the open Picture in Picture videos as if it never heard them open (#1061).
        if dict["pipForget"] != nil { for w in mainWindows { w.browsers.debugForgetPictureInPicture() }; return true }
        // pipLoseWindow=1: the open Picture in Picture windows close without Cra hearing it (#2210).
        if dict["pipLoseWindow"] != nil { for w in mainWindows { w.browsers.debugLosePictureInPictureWindow() }; return true }
        if dict["pipShow"] != nil { PictureInPictureChrome.shared.debugShow(); return true }
        if let what = dict["pipPointer"] { PictureInPictureChrome.shared.debugPointer(what); return true }
        if let fingers = dict["pipTouch"].flatMap(Int.init) { PictureInPictureChrome.shared.debugTouch(fingers); return true }
        if let label = dict["pipKeys"] { CraLog.note("pip keys \(label): \(PictureInPictureChrome.shared.keysReadout())"); return true }
        if let how = dict["pipKey"] { PictureInPictureChrome.shared.debugTakeKey(how); return true }
        // pipAttachThrows=<n>: the next n PiP overlays throw while AppKit orders them in (crash-pip-attach-exception).
        if let count = dict["pipAttachThrows"].flatMap(Int.init) { PictureInPictureChrome.shared.debugAttachThrows(count); return true }
        if let what = dict["pipPoke"] { PictureInPictureChrome.shared.debugPoke(what); return true }
        if let edge = dict["pipDrop"] { PictureInPictureChrome.shared.debugDrop(edge); return true }
        if let share = dict["pipSize"].flatMap(Double.init) { PictureInPictureChrome.shared.debugSize(CGFloat(share)); return true }
        if let corner = dict["pipPinchCorner"].flatMap(PictureInPictureThrow.Corner.init(rawValue:)) {
            PictureInPictureChrome.shared.debugPinchCorner(corner); return true
        }
        if let steps = dict["pipPinch"] { PictureInPictureChrome.shared.debugPinch(steps.split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) }); return true }
        // peekBounce=<label>: the next Peek logs how far past its place its card goes as it opens, and where it rests (#2363).
        if let label = dict["peekBounce"] { PeekTransition.bounceLabel = label }
        // peekMotion=<label>|off: each Peek logs how it opens and closes (PeekTransition.motionLabel).
        if let label = dict["peekMotion"] { PeekTransition.motionLabel = label == "off" ? nil : label; return true }
        // peekHover=<label>[&hold=1]: the fills under the pointer on the newest Peek's own bar (PeekBarView.debugHover).
        if let label = dict["peekHover"] {
            CraLog.note("peek hover \(label): " + (littleWindows.last?.shell.debugPeekBar?.debugHover(hold: dict["hold"] == "1") ?? "no bar"))
            return true
        }
        // peekShown=<label>: the page behind a Peek in each window, faded and drawn back or whole (PR #221).
        if let label = dict["peekShown"] {
            for m in mainWindows { NSLog("Cra peek shown %@: %@", label, m.peekBackdropShown()) }
            return true
        }
        // peekExpand=plain|command: the front window's Peek's Expand button, clicked with or without ⌘
        // held, then the selected tab's page, its pinned address and the Today tab count (#380).
        if let how = dict["peekExpand"] {
            guard let peek = littleWindows.first(where: { $0.isPeek && !$0.isParked && $0.peekParent === main }) else {
                CraLog.note("peek expand \(how): no Peek"); return true
            }
            peek.expandPeek(commandClick: how == "command")
            let today = store.tabs(under: store.focusedSpace(window: main.windowID).todayContainerID).count
            let tab = main.selectedTab?.tab
            CraLog.note("peek expand \(how): selected=\(tab?.url ?? "-") home=\(tab?.savedURL ?? "-") today=\(today)")
            return true
        }
        // peekAddToSplit=<label> (#2004): the front window's Peek's Add To Split button, then the window's selected tab and
        // its split's pages (the `split=` readout's), and whether the tab is pinned.
        if let label = dict["peekAddToSplit"] {
            guard let peek = littleWindows.first(where: { $0.isPeek && !$0.isParked && $0.peekParent === main }) else {
                CraLog.note("peek add to split \(label): no Peek"); return true
            }
            peek.promoteToSplit()
            DispatchQueue.main.async { [self] in
                let selected = main.selectedTab
                let panes = selected.map { store.paneTabIDs(for: $0.id) } ?? []
                let urls = panes.compactMap { store.item($0)?.tab?.url }.joined(separator: " | ")
                CraLog.note("peek add to split \(label): panes=\(urls) pinned=\(selected.map { store.isPinned($0.id) } ?? false)")
            }
            return true
        }
        // peekClose=<label>[&attempt=closeButton|closeShortcut|escape|background]: the front window's
        // Peek after that close attempt: whether it is still open, whether its page uses the camera or
        // microphone, and its Close button, round or Arc's red Confirm pill (#425).
        if let v = dict["peekWait"] { PeekSource.forcedWait = v == "off" ? nil : Double(v); return true }
        if let v = dict["peekOpening"] { PeekSource.forcedOpening = v == "off" ? nil : Double(v); return true }
        // peekShadow=<label> (#2005): "peek shadow <label>: system=0|1 drawn=<w>x<h> off the card by …|none", whether the
        // window server shadows the front window's Peek card, and the shadow its dim panel casts for it.
        if let label = dict["peekShadow"] {
            let peek = littleWindows.first { $0.isPeek && !$0.isParked && $0.peekParent === main }
            let text = peek.map { p in "system=\(p.window?.hasShadow == true ? 1 : 0) drawn=\(p.dim?.shadowReadout ?? "none")" } ?? "no Peek"
            CraLog.note("peek shadow \(label): \(text)")
            return true
        }
        // peekControls=<label>: "peek controls <label>: fill=… ink=…, …", the round buttons beside the Peek, top first (#1869).
        if let label = dict["peekControls"] {
            let peek = littleWindows.first { $0.isPeek && !$0.isParked && $0.peekParent === main }
            CraLog.note("peek controls \(label): " + (peek?.controls?.tonesReadout() ?? "no Peek"))
            return true
        }
        // peekButtons=<label>: "peek buttons <label>: close,expand", the buttons beside the front window's Peek, top first.
        if let label = dict["peekButtons"] {
            let peek = littleWindows.first { $0.isPeek && !$0.isParked && $0.peekParent === main }
            CraLog.note("peek buttons \(label): " + (peek?.controls?.debugControls.map(\.rawValue).joined(separator: ",") ?? "no Peek"))
            return true
        }
        // peekClick=<label>&button=left|right (#2320): a click on the page behind the front window's Peek, then its readout.
        if let label = dict["peekClick"] {
            let peek = littleWindows.first { $0.isPeek && !$0.isParked && $0.peekParent === main }
            let type: NSEvent.EventType = dict["button"] == "right" ? .rightMouseDown : .leftMouseDown
            if let dim = peek?.dim, let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                   windowNumber: dim.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                dim.click(event)
            }
            CraLog.note("peek click \(label): \(peek?.peekCloseReadout() ?? "no Peek")")
            return true
        }
        if let label = dict["peekClose"] {
            guard let peek = littleWindows.first(where: { $0.isPeek && !$0.isParked && $0.peekParent === main }) else {
                CraLog.note("peek close \(label): no Peek"); return true
            }
            let attempt: PeekCloseAttempt? = switch dict["attempt"] {
            case "closeButton": .closeButton
            case "closeShortcut": .closeShortcut
            case "escape": .escape(prefersConfirmation: false)
            case "background": .background
            default: nil
            }
            if let attempt { peek.attemptPeekClose(attempt) }
            CraLog.note("peek close \(label): \(peek.peekCloseReadout())")
            return true
        }
        // peekSwipe=<label>&fingers=right|left[&points=n][&begin=0][&lift=0][&speed=pt/s][&rest=s]: two fingers across
        // the page around the front window's Peek, `n` points (default 100) in 10 pt steps at `speed` (default 600 pt/s),
        // touching down first and letting go `rest` seconds after the last step (default 0) unless told not to; then the
        // swipe's readout (#944, #1826). peekSwipeLook=<label>: the readout alone.
        if let label = dict["peekSwipe"] ?? dict["peekSwipeLook"] {
            guard let peek = littleWindows.first(where: { $0.isPeek && !$0.isParked && $0.peekParent === main }) else {
                CraLog.note("peek swipe \(label): no Peek"); return true
            }
            if dict["peekSwipe"] != nil {
                peek.debugSwipe(label, fingersRight: dict["fingers"] != "left", points: dict["points"].flatMap(Double.init).map { CGFloat($0) } ?? 100,
                                begin: dict["begin"] != "0", lift: dict["lift"] != "0",
                                speed: dict["speed"].flatMap(Double.init).map { CGFloat($0) } ?? 600,
                                rest: dict["rest"].flatMap(Double.init) ?? 0)
            } else {
                CraLog.note("peek swipe \(label): \(peek.swipeReadout())")
            }
            return true
        }
        // peekHistory=<label>: "peek history <label>: back=0|1 forward=0|1 url=<url>", the front window's Peek (#2320).
        if let label = dict["peekHistory"] {
            let page = littleWindows.first { $0.isPeek && !$0.isParked && $0.peekParent === main }?.browser
            CraLog.note("peek history \(label): "
                + (page.map { "back=\($0.canGoBack ? 1 : 0) forward=\($0.canGoForward ? 1 : 0) url=\($0.currentURL)" } ?? "none"))
            return true
        }
        // peekReopen=<label>&x=&y=: ⇧⌘T in the front window with the pointer at x, y (fractions of the window, y
        // down), as the key does with the mouse's own (#944).
        if dict["peekReopen"] != nil, let w = main.window {
            let x = dict["x"].flatMap(Double.init) ?? 0.5, y = dict["y"].flatMap(Double.init) ?? 0.5
            reopenClosedTab(pointer: NSPoint(x: w.frame.minX + x * w.frame.width, y: w.frame.maxY - y * w.frame.height))
            return true
        }
        // peeks=<label>: each window's Peeks, on screen or waiting on their tab, and their pages (#242).
        if let label = dict["peeks"] {
            for m in mainWindows { NSLog("Cra peeks %@: %@", label, m.peeksShown()) }
            return true
        }
        // back=<label>: the front tab's page, whether Back is on for it, and the space's Today tab
        // count; a link's tab closes to the tab it came from on Back (#273).
        // split=<label>[&window=<n>]: the selected tab's split, its panes' pages in order, and how many
        // downloads there are (an Option-clicked link opens a pane, not a download, #298); with a window,
        // that browser window's (debugWindow) instead of the one in use's.
        if let label = dict["split"] {
            let selected = debugWindow(dict).selectedTab
            let panes = selected.map { store.paneTabIDs(for: $0.id) } ?? []
            let urls = panes.count > 1 ? panes.compactMap { store.item($0)?.tab?.url }.joined(separator: " | ") : "none"
            CraLog.note("split \(label): panes=\(urls) selected=\(selected?.tab?.url ?? "-") downloads=\(DownloadHistory.shared.live.count + DownloadHistory.shared.entries.count)")
            return true
        }
        // splitPanes=<label>&eval=<js>: the expression in each pane of the selected split, left to right:
        // "split pane <label> <n>: <url> → <result>", or "no page" for a pane without one (#1113).
        if let label = dict["splitPanes"], let js = dict["eval"] {
            let panes = main.selectedTab.map { store.paneTabIDs(for: $0.id) } ?? []
            let params = (try? JSONSerialization.data(withJSONObject: ["expression": js, "returnByValue": true]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            for (n, id) in panes.enumerated() {
                let url = store.item(id)?.tab?.url ?? "-"
                guard let browser = main.browsers.runtime(for: id)?.browser else {
                    CraLog.note("split pane \(label) \(n): \(url) → no page"); continue
                }
                browser.sendDevToolsMethod("Runtime.evaluate", params: params) { result, error in
                    CraLog.note("split pane \(label) \(n): \(url) → \(result ?? "error: \(error ?? "?")")")
                }
            }
            return true
        }
        // paneReloadMenu=<label>&pane=<n>: a right-click on pane n's ↻ (pointer over its bar). Logs the
        // menu's rows, then, once the window has caught up, the focused pane and the pane whose page the
        // menu's commands reach (BrowserManager.visibleRuntime).
        if let label = dict["paneReloadMenu"], let n = dict["pane"].flatMap({ Int($0) }) {
            let cards = main.shell.paneCards
            guard cards.indices.contains(n), let bar = cards[n].toolbarHost as? PaneToolbarView else {
                CraLog.note("pane reload menu \(label): no pane \(n)"); return true
            }
            let rows = bar.debugRightClickReload()?.items.map { $0.isSeparatorItem ? "-" : $0.title }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak main] in
                guard let main else { return }
                let cards = main.shell.paneCards
                let focused = cards.firstIndex { $0.tabID == main.selectedTab?.id }.map(String.init) ?? "-"
                let page = cards.firstIndex { $0.tabID == main.browsers.visibleTabID }.map(String.init) ?? "-"
                CraLog.note("pane reload menu \(label): menu=\(rows?.joined(separator: " | ") ?? "none") focused=\(focused) page=\(page)")
            }
            return true
        }
        // paneLengths=<label>: each pane card's length along the split's axis in pane order, the
        // split's stored width factors and which pane is focused (View ▸ Expand Current Split).
        if let label = dict["paneLengths"] {
            let shell = main.shell!
            let horizontal = shell.splitOrientation == .horizontal
            let lengths = shell.paneCards.map { String(format: "%.1f", horizontal ? $0.frame.width : $0.frame.height) }
            let split = main.selectedTab.flatMap { store.splitContaining($0.id) }
            let stored: [UUID: Double] = split?.split?.widthFactors ?? [:]
            let factors: [String] = (split?.children ?? []).map { String(format: "%.2f", stored[$0] ?? -1) }
            let focused = shell.paneCards.firstIndex { $0.tabID == main.selectedTab?.id }.map(String.init) ?? "-"
            CraLog.note("pane lengths \(label): \(lengths.joined(separator: " | ")) factors=\(factors.joined(separator: ",")) focused=\(focused) \(horizontal ? "horizontal" : "vertical")")
            return true
        }
        // splitGrid=on|off: Links ▸ "Show four panes as a grid" switched (Discussion #1050).
        if let v = dict["splitGrid"] { store.settings.splitGrid = v == "on"; return true }
        // splitStacks=on|off: Links ▸ "Stack panes in a split" switched.
        if let v = dict["splitStacks"] { store.settings.splitStacks = v == "on"; return true }
        // splitLayout=<preset>&pane=<text>: the split menu of the pane whose address holds `text` (the selected one without
        // it), its layout pictures and the one marked, then a click on <preset>'s: "split menu: columns mainLeft … current=columns".
        if let name = dict["splitLayout"] {
            let panes = main.selectedTab.flatMap { store.splitContaining($0.id) }?.children ?? []
            let pane = dict["pane"].flatMap { t in panes.first { store.item($0)?.tab?.url.contains(t) == true } } ?? main.selectedTab?.id
            guard let pane, let section = SplitLayoutMenu.section(store: store, pane: pane, choose: { [weak main] in main?.applySplitLayout($0, main: pane) })
            else { CraLog.note("split menu: no layouts"); return true }
            CraLog.note("split menu: \(section.presets.map(\.rawValue).joined(separator: " ")) current=\(section.current?.rawValue ?? "-")")
            let rows = section.items.map { ($0.isSectionHeader ? "[\($0.title)]" : $0.title) + ($0.state == .on ? " ✓" : "") }
            CraLog.note("split menu rows: \(rows.joined(separator: " | "))")
            let layoutRows = section.items.filter { !$0.isSectionHeader }
            CraLog.note("split menu pictures: \(layoutRows.filter(\.requestsVisibleImage).count) of \(layoutRows.count) rows")
            // A click on the row: its own action, as the menu sends it.
            if let preset = SplitLayoutPreset(rawValue: name), let i = section.presets.firstIndex(of: preset) {
                let item = section.items[i + 1]
                if let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
            }
            return true
        }
        // paneSplitMenu=<label>&pane=<text>[&run=<title>[&sub=<title>]]: the Split View Options menu of the pane whose address
        // holds `text` (the selected one without it): "pane split menu <label>: <rows> | Swap With ▸ (<rows>)", then the row
        // `run` chosen (in its submenu `sub`), and "pane order <label>: <query>,<query> focused=<query>" (#1417).
        if let label = dict["paneSplitMenu"], let shell = main.shell {
            let panes = main.selectedTab.flatMap { store.splitContaining($0.id) }?.children ?? []
            let pane = dict["pane"].flatMap { t in panes.first { store.item($0)?.tab?.url.contains(t) == true } } ?? main.selectedTab?.id
            guard let pane, let bar = shell.paneCards.first(where: { $0.tabID == pane })?.toolbarHost as? PaneToolbarView
            else { CraLog.note("pane split menu \(label): no pane"); return true }
            let menu = bar.splitMenu(for: pane)
            func rows(_ m: NSMenu) -> String {
                m.items.map { i in i.isSeparatorItem ? "──" : i.isSectionHeader ? "[\(i.title)]" : i.submenu.map { "\(i.title) ▸ (\(rows($0)))" } ?? i.title }
                    .joined(separator: " | ")
            }
            CraLog.note("pane split menu \(label): \(rows(menu))")
            if let run = dict["run"], var item = menu.items.first(where: { $0.title == run }) {
                if let sub = dict["sub"], let inner = item.submenu?.items.first(where: { $0.title == sub }) { item = inner }
                if let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak main] in
                guard let main else { return }
                let order = (main.selectedTab.flatMap { self.store.splitContaining($0.id) }?.children ?? []).map { self.store.item($0).flatMap { URL(string: $0.tab?.url ?? "")?.query } ?? "-" }
                let focused = main.selectedTab.flatMap { URL(string: $0.tab?.url ?? "")?.query } ?? "-"
                CraLog.note("pane order \(label): \(order.joined(separator: ",")) focused=\(focused)")
            }
            return true
        }
        // paneDrag=<label>&pane=<text>&to=<text>: a press on the bar of the pane whose address holds `pane`, dragged in steps
        // to the middle of the pane whose address holds `to` and let go there, as mouse events sent to the bar (no pointer):
        // "pane drag <label>: <query>,<query> focused=<query> widths=<a>|<b>" after, the panes in order (#1417).
        // A second line says how they got there: "pane slide <label>: slides=<n> cut=<n> steps=<n> settled=<1|0>", the slides the
        // drag began, how many of them started while another still ran, the most frames one drew with the panes between places, and whether they are in their places now.
        // `back=1` goes over the other pane in one step and back 0.1 s later, so the second slide cuts the first short.
        // `at=<x>,<y>` lets go at that share of the split's width and height from its top left instead of in the middle of `to`.
        // Just before that, "pane held <label>: <query>,<query> stored=<query>,<query> lifted=<1|0>": the panes in the order
        // shown, the order still stored, and whether the pane is out, then "pane held label <label>: Add Bottom Split whole
        // in <w>x<h>", what its empty place says ("none" with nothing to say). `esc=1` presses Escape there first.
        if let label = dict["paneDrag"], let shell = main.shell, let window = main.window {
            let slidesBefore = shell.paneSlideReadout, turnsBack = dict["back"] == "1"
            func pane(_ key: String) -> PaneCardView? { dict[key].flatMap { t in shell.paneCards.first { store.item($0.tabID)?.tab?.url.contains(t) == true } } }
            let at = (dict["at"] ?? "").split(separator: ",").compactMap { Double($0) }
            guard let from = pane("pane"), let to = pane("to") ?? (at.count == 2 ? from : nil), let bar = from.toolbarHost as? PaneToolbarView, let barWindow = bar.window
            else { CraLog.note("pane drag \(label): no panes"); return true }
            // The bar's empty middle-left, and the target pane's middle, in the bar's window.
            let startScreen = barWindow.convertPoint(toScreen: bar.convert(NSPoint(x: 24, y: bar.bounds.midY), to: nil))
            let area = shell.paneMoveArea
            let endScreen = window.convertPoint(toScreen: at.count == 2
                ? shell.contentContainer.convert(NSPoint(x: area.minX + area.width * at[0], y: area.maxY - area.height * at[1]), to: nil)
                : to.convert(NSPoint(x: to.bounds.midX, y: to.bounds.midY), to: nil))
            func query(_ id: UUID) -> String { self.store.item(id).flatMap { URL(string: $0.tab?.url ?? "")?.query } ?? "-" }
            func event(_ type: NSEvent.EventType, _ screen: NSPoint) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: barWindow.convertPoint(fromScreen: screen), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: barWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            }
            main.paneMoveDrag.debugNamesPanes = true
            if let e = event(.leftMouseDown, startScreen) { bar.mouseDown(with: e) }
            for i in 1...10 {
                let f = turnsBack ? (i < 4 ? 1 : 0) : CGFloat(i) / 10
                let p = NSPoint(x: startScreen.x + (endScreen.x - startScreen.x) * f, y: startScreen.y + (endScreen.y - startScreen.y) * f)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(i)) { if let e = event(.leftMouseDragged, p) { bar.mouseDragged(with: e) } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.33) {
                let stored = self.store.splitContaining(from.tabID)?.children ?? []
                CraLog.note("pane held \(label): \(shell.paneCards.map { query($0.tabID) }.joined(separator: ",")) stored=\(stored.map(query).joined(separator: ",")) lifted=\(shell.liftedPaneID == nil ? 0 : 1)")
                CraLog.note("pane held label \(label): \(shell.dropRegion.labelReadout)")
                if dict["esc"] == "1", let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                    NSApp.postEvent(key, atStart: false)
                }
            }
            let up = turnsBack ? startScreen : endScreen
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if let e = event(.leftMouseUp, up) { bar.mouseUp(with: e) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak main] in
                guard let main else { return }
                let order = (main.selectedTab.flatMap { self.store.splitContaining($0.id) }?.children ?? []).map { self.store.item($0).flatMap { URL(string: $0.tab?.url ?? "")?.query } ?? "-" }
                let focused = main.selectedTab.flatMap { URL(string: $0.tab?.url ?? "")?.query } ?? "-"
                let widths = shell.paneCards.map { String(format: "%.0f", $0.frame.width) }.joined(separator: "|")
                CraLog.note("pane drag \(label): \(order.joined(separator: ",")) focused=\(focused) widths=\(widths)")
                let places = shell.dropBaseFrames
                let settled = !shell.panesSliding && shell.liftedPaneID == nil && shell.paneCards.allSatisfy { $0.frame == places[$0.tabID] && $0.alphaValue == 1 && $0.frozenWebBounds == nil }
                let slide = shell.paneSlideReadout
                main.paneMoveDrag.debugNamesPanes = false
                CraLog.note("pane slide \(label): slides=\(slide.slides - slidesBefore.slides) cut=\(slide.cut - slidesBefore.cut) steps=\(slide.steps) settled=\(settled ? 1 : 0)")
            }
            return true
        }
        // paneFrames=<label>: each pane card in pane order as x,y,wxh from the panes' top left, whether
        // they show as a grid, and the split's stored grid sizes: "pane frames <label>: grid 0,0,595x369 |
        // 605,0,595x369 | … columns=0.50,0.50 rows=-" (Discussion #1050).
        if let label = dict["paneFrames"] {
            let shell = main.shell!
            let top = shell.paneCards.map(\.frame.maxY).max() ?? 0
            let frames = shell.paneCards.map { f in
                String(format: "%.0f,%.0f,%.0fx%.0f", f.frame.minX, top - f.frame.maxY, f.frame.width, f.frame.height)
            }
            let grid = main.selectedTab.flatMap { store.splitContaining($0.id) }?.split?.grid
            func list(_ v: [Double]?) -> String { v.map { $0.isEmpty ? "-" : $0.map { String(format: "%.2f", $0) }.joined(separator: ",") } ?? "-" }
            CraLog.note("pane frames \(label): \(shell.showsGrid ? "grid" : shell.showsStacks ? "stacks" : shell.splitOrientation.rawValue) \(frames.joined(separator: " | ")) columns=\(list(grid?.columns)) rows=\(list(grid?.rows))")
            return true
        }
        // splitDivider=<index>[&by=<pt>]: a double-click on that divider of the split, or with `by` a drag of it that many
        // points right or down, as AppKit sends them to the divider, no pointer (#2320).
        if let index = dict["splitDivider"].flatMap(Int.init), main.shell.dividerHandles.indices.contains(index) {
            let handle = main.shell.dividerHandles[index], by = dict["by"].flatMap(Double.init)
            func send(_ type: NSEvent.EventType, clicks: Int, moved: Double, to action: (NSEvent) -> Void) {
                let at = handle.orientation == .horizontal ? NSPoint(x: 100 + moved, y: 100) : NSPoint(x: 100, y: 100 - moved)
                NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   eventNumber: 0, clickCount: clicks, pressure: 1).map(action)
            }
            for clicks in 1...(by == nil ? 2 : 1) {
                send(.leftMouseDown, clicks: clicks, moved: 0, to: handle.mouseDown)
                if let by { send(.leftMouseDragged, clicks: clicks, moved: by, to: handle.mouseDragged) }
                send(.leftMouseUp, clicks: clicks, moved: by ?? 0, to: handle.mouseUp)
            }
            return true
        }
        // splitLook=<label>[&pillHover=1]: the gap between the first two panes, each divider's pill (its size and white,
        // as hovered with pillHover=1) and which cards glow, in pane order: "split look <label>: gap=10 pill=2x24 white=0.18
        // glow=0,1" (#1521, #1522).
        if let label = dict["splitLook"] {
            let shell = main.shell!
            let cards = shell.paneCards
            let gap = cards.count > 1 ? (shell.splitOrientation == .horizontal ? cards[1].frame.minX - cards[0].frame.maxX
                                                                                : cards[0].frame.minY - cards[1].frame.maxY) : 0
            for h in shell.dividerHandles { h.showHover(dict["pillHover"] == "1") }
            let pills = shell.dividerHandles.map(\.pillReadout).joined(separator: " | ")
            CraLog.note(String(format: "split look \(label): gap=%.0f ", gap) + "\(pills.isEmpty ? "pill=none" : pills) glow=\(cards.map { $0.glows ? "1" : "0" }.joined(separator: ","))")
            return true
        }
        // paneBars=<label>: each pane card's bar and where its page starts below the card's top edge, in pane order:
        // "pane bars <label>: bar=32 page=32 | bar=32 page=32" (Arc 1.177's split, #1829).
        if let label = dict["paneBars"] {
            CraLog.note("pane bars \(label): \(main.shell.paneCards.map(\.debugBarReadout).joined(separator: " | "))")
            return true
        }
        // paneCards=<label>: each pane card in pane order, its size and whether it shows: "pane cards <label>:
        // 1200x748 shown | 595x748 hidden" (a page in full screen hides the other panes, #1111).
        if let label = dict["paneCards"] {
            let cards = main.shell.paneCards.map { "\(Int($0.frame.width))x\(Int($0.frame.height)) \($0.isHidden ? "hidden" : "shown")" }
            CraLog.note("pane cards \(label): \(cards.joined(separator: " | "))")
            return true
        }
        // popups=<label>[&run=open|openAll|allow|block]: the front tab's blocked pop-ups, its
        // toolbar button and URL-field line, the menu's rows, Chrome's site setting and the
        // Today tab count; run= picks a menu row first (#357).
        if let label = dict["popups"], let id = main.selectedTab?.id {
            switch dict["run"] {
            case "open": main.browsers.openBlockedPopups(id, popup: main.browsers.blockedPopups(id).first?.id)
            case "openAll": main.browsers.openBlockedPopups(id)
            case "allow": main.browsers.setPopupsAllowed(id, true)
            case "block": main.browsers.setPopupsAllowed(id, false)
            default: break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak main] in
                guard let main else { return }
                let waiting = main.browsers.blockedPopups(id)
                let rows = main.blockedPopupsMenu(id).items.map { $0.isSeparatorItem ? "-" : $0.title + ($0.state == .on ? "✓" : "") }
                let today = self.store.tabs(under: self.store.focusedSpace(window: main.windowID).todayContainerID).count
                CraLog.note("popups \(label): waiting=\(waiting.count) urls=\(waiting.map(\.url).joined(separator: " ")) "
                            + "button=\(main.sidebarUI.navState(for: id).blockedPopups) line=\((main.shell.sidebarHost as? SidebarView)?.debugTranslateLine ?? "-") "
                            + "allowed=\(main.browsers.popupsAllowed(id) ? 1 : 0) today=\(today) menu=\(rows.joined(separator: " | "))")
            }
            return true
        }
        if let label = dict["historyMenu"] { CraLog.note(main.backForwardMenuReadout(label)); return true }
        if let label = dict["back"] {
            let today = store.tabs(under: store.focusedSpace(window: main.windowID).todayContainerID).count
            CraLog.note("back \(label): selected=\(main.selectedTab?.tab?.url ?? "-") back=\(main.sidebarUI.canGoBack ? 1 : 0) today=\(today)")
            return true
        }
        // tabTitle=<label>: the front tab's title as its sidebar row shows it.
        if let label = dict["tabTitle"] {
            CraLog.note("tab title \(label): \(main.selectedTab?.displayTitle ?? "-")")
            return true
        }
        // savedTitle=<label>: the front tab's title as sidebar.json saves it, "" for none (the row shows the host).
        if let label = dict["savedTitle"] {
            CraLog.note("saved title \(label): \(main.selectedTab?.tab.map { "\"\($0.savedTitle)\"" } ?? "-")")
            return true
        }
        // todayOrder=<label>[&section=pinned]: the front space's Today (or Pinned) top to bottom, each tab by
        // address, a split's panes in brackets (where a link's tab lands, #532).
        if let label = dict["todayOrder"] {
            func row(_ id: UUID) -> String {
                guard let it = store.item(id) else { return "?" }
                if it.isSplit { return "[" + it.children.map(row).joined(separator: " + ") + "]" }
                if it.isFolder { return it.displayTitle + "{" + it.children.map(row).joined(separator: " , ") + "}" }
                return it.tab?.url ?? "?"
            }
            let space = store.focusedSpace(window: main.windowID)
            let today = store.item(dict["section"] == "pinned" ? space.pinnedContainerID : space.todayContainerID)?.children ?? []
            CraLog.note("today order \(label): \(today.map(row).joined(separator: " | "))")
            return true
        }
        // swipeBack=<label>[&go=1]: what Chromium's two-finger swipe asks the front page's view
        // before a swipe back starts, and with go=1 what it does at the end (#370).
        if let label = dict["swipeBack"] {
            let rt = main.browsers.visibleRuntime
            let root = rt?.hostWindow.flatMap { EmbeddedPages.pageViews(of: $0)?.last ?? $0.contentView } ?? rt?.browser.containerView
            CraLog.note("swipe back \(label): \(root.map { ChromiumHistorySwipe.debugSwipeBack(in: $0, perform: dict["go"] == "1") } ?? "no tab")")
            return true
        }
        // scroll=<label>: how far the front page is scrolled, in cra.log, which a relaunched Cra
        // still writes (its stdout isn't the scenario's): a restored history keeps it (#273).
        if let label = dict["scroll"] {
            main.currentBrowser?.sendDevToolsMethod("Runtime.evaluate", params: #"{"expression":"Math.round(scrollY)","returnByValue":true}"#) { result, error in
                let value = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    .flatMap { ($0["result"] as? [String: Any])?["value"] }
                CraLog.note("scroll \(label): \(value.map { "\($0)" } ?? error ?? "-")")
            }
            return true
        }
        // peekFrom=<label>&x=&y=[&clicked=1][&place=1]: where a Peek from the selected tab would grow from with
        // the pointer at x, y (fractions of the page, y down), just clicked or resting: "link W×H",
        // "click W×H" or "area" (#359); with place=1, "link W×H at X,Y", its top left in points from the page's
        // top left (#1771).
        if let label = dict["peekFrom"] {
            let x = dict["x"].flatMap(Double.init) ?? 0.5, y = dict["y"].flatMap(Double.init) ?? 0.5
            main.peekSourceReadout(x: x, y: y, clicked: dict["clicked"] == "1", place: dict["place"] == "1") { CraLog.note("peek from \(label): \($0)") }
            return true
        }
        // peekCatcher=<label>: whether the shown Peek's click catcher leaves the sidebar alone (#242).
        if let label = dict["peekCatcher"] {
            for m in mainWindows { NSLog("Cra peek catcher %@: %@", label, m.peekCatcherReadout()) }
            return true
        }
        // relaunch=webApp: started again as a web app's launcher starts Cra while it is quit (Chrome's app shim:
        // --user-data-dir, --no-startup-window), #2072.
        if dict["relaunch"] == "webApp" {
            relaunch(arguments: ["--user-data-dir=" + AppPaths.chromiumCache.path, WebAppLaunch.noStartupWindow])
            return true
        }
        if dict["relaunch"] != nil { relaunch(); return true }
        // quit=1 quits for real, as the menu bar item's Quit; quit=menu is ⌘Q (#231).
        // quit=menuClick is ⌘Q from the run loop, as a click on the menu comes, with nothing held while it asks.
        if dict["quit"] == "menuClick" {
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            return true
        }
        if let q = dict["quit"] { q == "menu" ? NSApp.terminate(nil) : quitFromMenuBar(); return true }
        // emptyCard=<label>: the front window's card while no tab is selected, its veil and shadow (#483).
        if let label = dict["emptyCard"] {
            CraLog.note("empty card \(label): \(main.shell.emptyCardReadout)")
            return true
        }
        // itemParent=<text in a tab's address>: "item parent <text>: <space> / <folder path>", where that tab is (#1040).
        if let text = dict["itemParent"] {
            guard let id = store.allTabs().first(where: { $0.tab?.url.contains(text) == true })?.id else {
                CraLog.note("item parent \(text): none"); return true
            }
            var path: [String] = []
            var at = store.item(id)?.parentID
            while let p = at, let item = store.item(p), item.isFolder { path.insert(item.displayTitle, at: 0); at = item.parentID }
            let space = store.spaceID(ofItem: id).flatMap { store.space($0)?.title } ?? "?"
            CraLog.note("item parent \(text): " + ([space] + path).joined(separator: " / "))
            return true
        }
        // selectedTab=<label>: the front window's open tab, by address (⌘1…⌘9 scenarios).
        if let label = dict["selectedTab"] {
            // "in an incognito window" when the front window is one (#907).
            let url = store.selectedTabID(window: main.windowID).flatMap { store.item($0)?.tab?.url } ?? "none"
            CraLog.note("selected tab \(label): \(url)\(main.isIncognito ? " in an incognito window" : "")")
            return true
        }
        return false
    }
}
