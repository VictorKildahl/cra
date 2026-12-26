import AppKit

/// The command list KeyBindingRegistry keeps: the built-in actions, the live folder plugins' commands
/// after New Folder, and the user's shortcuts on both, through every way the list is rebuilt.
@main
enum KeyBindingsTests {
    static var failures = 0
    static var checks = 0
    static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL: \(message)") }
    }

    @MainActor
    static func main() {
        recordedDeleteShortcuts()
        recordedShortcuts()
        let registry = KeyBindingRegistry.shared
        let builtIn = registry.actions.count
        let github = KeyAction(id: "newGitHubLiveFolder", name: "New GitHub Live Folder", section: .file, shortcuts: [], triggers: ["github"])
        let jira = KeyAction(id: "liveFolderPlugin:cra.jira", name: "New Jira Live Folder", section: .file, shortcuts: [], triggers: ["jira"])
        registry.setPluginActions([github, jira])
        let ids = registry.actions.map(\.id)
        expect(registry.actions.count == builtIn + 2, "the plugins' commands join the list")
        if let folder = ids.firstIndex(of: "newFolder") {
            expect(Array(ids[(folder + 1)...(folder + 2)]) == [github.id, jira.id], "right after New Folder, in the plugins' order")
        } else { expect(false, "New Folder is a built-in action") }

        let chord = Shortcut("j", [.command, .option])
        registry.setShortcuts([chord], for: jira.id)
        expect(registry.action(jira.id)?.shortcuts == [chord], "a plugin command takes a shortcut")

        // keybindings.json written by another Mac (settings sync): the plugins' commands stay, with
        // the shortcuts that file gives them.
        let synced = Shortcut("k", [.command, .option])
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!).appendingPathComponent("keybindings.json")
        try! JSONEncoder().encode([jira.id: [synced]]).write(to: file)
        registry.reloadOverrides()
        expect(registry.action(github.id) != nil && registry.action(jira.id) != nil, "a synced keybindings.json keeps the plugins' commands")
        expect(registry.action(jira.id)?.shortcuts == [synced], "and their shortcuts from the synced file")

        registry.resetShortcuts(for: jira.id)
        expect(registry.action(jira.id)?.shortcuts == [], "a reset command goes back to no shortcut")
        registry.resetOverrides()
        expect(registry.action(github.id) != nil, "Reset All keeps the plugins' commands")

        registry.setPluginActions([])
        expect(registry.actions.count == builtIn && registry.action(github.id) == nil, "a disabled plugin's command goes")

        priorities(registry, file: file)
        openPasswordsKey(registry)
        openPasswordsArcWords(registry)
        lockSpaceKey(registry)
        siteDataKey(registry)
        newGroupWithTabKey(registry)
        newTabInGroupKey(registry)
        closeGroupKey(registry)
        sharedNewGroupWithTabShortcut(registry)
        notifyMeCommand(registry)
        exitKeys(registry)
        pinnedTabKeys(registry, file: file)
        pinnedTabEditing(registry)
        pinnedTabConflicts(registry)
        recordedTabKeys()

        print("Key bindings: \(checks) checks, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor
    static func pinnedTabEditing(_ registry: KeyBindingRegistry) {
        let id = PinnedTabShortcut.actionID(for: UUID())
        let previous = registry.textFieldHasKey
        defer {
            registry.textFieldHasKey = previous
            registry.resetShortcuts(for: id)
        }
        for (flags, stays): (NSEvent.ModifierFlags, Bool) in [
            (.control, true), ([.control, .shift], true), ([.control, .option], false), ([.control, .command], false)
        ] {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: "w", charactersIgnoringModifiers: "w",
                                         isARepeat: false, keyCode: 13)!
            let chord = Shortcut("w", flags)
            registry.setShortcuts([chord], for: id)
            registry.textFieldHasKey = { _ in false }
            expect(registry.action(for: event)?.id == id, "\(chord.display) switches tabs outside a field")
            registry.textFieldHasKey = { _ in true }
            expect(registry.action(for: event)?.id == (stays ? nil : id), "\(chord.display) respects the focused editor")
        }
    }

    @MainActor
    static func pinnedTabConflicts(_ registry: KeyBindingRegistry) {
        let id = PinnedTabShortcut.actionID(for: UUID())
        let group = Shortcut("g", [.control, .command])
        let oldOffers = registry.offers
        defer {
            registry.offers = oldOffers
            registry.resetShortcuts(for: "newGroupWithTab")
        }
        registry.setShortcuts([group], for: "newGroupWithTab")
        registry.offers = { TabGroupEdits.offers(action: $0, cards: false) }
        expect(registry.tabConflict(group, for: id)?.id == "newGroupWithTab", "a command keeps its keys while cards are off")

        let menu = NSMenu(title: "View")
        menu.addItem(withTitle: "Bigger", action: nil, keyEquivalent: "+").keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(withTitle: "Left", action: nil, keyEquivalent: Shortcut.left).keyEquivalentModifierMask = [.control, .numericPad]
        menu.addItem(withTitle: "Sidebar", action: nil, keyEquivalent: "S").keyEquivalentModifierMask = .command
        expect(registry.menuConflict(Shortcut("=", [.shift, .command]), in: menu) == "Bigger", "recorded ⇧⌘= matches the menu's +")
        expect(registry.menuConflict(Shortcut(Shortcut.left, .control), in: menu) == "Left", "extra arrow key flags do not hide a conflict")
        expect(registry.menuConflict(Shortcut("s", [.shift, .command]), in: menu) == "Sidebar", "uppercase menu keys imply Shift")
        expect(registry.menuConflict(Shortcut("s", .command), in: menu) == nil, "plain and shifted letters stay distinct")
    }

    static func recordedTabKeys() {
        for (code, key, flags): (UInt16, String, NSEvent.ModifierFlags) in [
            (49, Shortcut.space, [.control, .command]), (123, Shortcut.left, [.control, .command, .numericPad]),
            (122, "\u{F704}", [.control, .option, .function])
        ] {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
                                         isARepeat: false, keyCode: code)
            let chord = event.flatMap(Shortcut.from(event:))
            expect(chord?.key == key && chord.map(PinnedTabShortcut.accepts) == true, "a modified special key records as one tab key: \(code)")
        }
    }

    @MainActor
    static func pinnedTabKeys(_ registry: KeyBindingRegistry, file: URL) {
        let target = UUID()
        let id = "pinnedTab:\(target.uuidString)"
        let chord = Shortcut("w", [.command, .option, .control])
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.flags, timestamp: 0,
                                     windowNumber: 0, context: nil, characters: "w", charactersIgnoringModifiers: "w",
                                     isARepeat: false, keyCode: 13)!
        expect(registry.action(for: event) == nil, "the test starts with an unassigned key")
        registry.setShortcuts([chord], for: id)
        expect(registry.action(for: event)?.id == id, "the recorded key switches to this tab")
        expect(registry.action(id)?.inCommandBar == false, "tab shortcuts don't duplicate switch-to-tab suggestions")
        expect(registry.priority(of: id) == .preferCra, "a website can't keep a tab shortcut by default")
        expect(registry.tabConflict(chord, for: id) == nil, "recording the same key again is fine")
        expect(registry.tabConflict(chord, for: PinnedTabShortcut.actionID(for: UUID()))?.id == id, "two tabs can't own the same key")
        expect(registry.tabConflict(chord, for: "newTab")?.id == id, "editing a command can't take a tab's keys")
        expect(registry.tabConflict(Shortcut("t", .command), for: id)?.id == "newTab", "New Tab keeps its shortcut")
        let main = NSMenu(title: "Main")
        let app = NSMenu(title: "App")
        main.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "Quit", action: nil, keyEquivalent: "q").keyEquivalentModifierMask = .command
        expect(registry.menuConflict(Shortcut("q", .command), in: main) == "Quit", "a native command keeps its key")
        expect(registry.menuConflict(chord, in: main) == nil, "a different key stays available")
        registry.canSwitchToTab = { _ in false }
        expect(registry.action(for: event) == nil, "an unpinned tab or a private window leaves the key alone")
        registry.canSwitchToTab = { $0 == target }
        registry.setPluginActions([])
        expect(registry.action(for: event)?.id == id, "reloading plugins keeps tab shortcuts")
        try! JSONEncoder().encode([id: [chord]]).write(to: file)
        registry.reloadOverrides()
        expect(registry.action(for: event)?.id == id, "the same tab after loading keybindings.json")
        registry.setPriority(.preferWebsites, for: id)
        expect(registry.priority(of: id) == .preferWebsites, "the user can give the page priority")
        registry.setShortcuts([], for: id)
        expect(!registry.isOverridden(id) && registry.action(for: event) == nil, "removing the shortcut frees its keys")
        registry.setShortcuts([chord], for: id)
        registry.resetShortcuts(for: id)
        expect(registry.action(for: event) == nil, "resetting the tab removes its shortcut")
        registry.setShortcuts([chord], for: id)
        registry.resetOverrides()
        expect(registry.action(for: event) == nil, "Reset All removes tab shortcuts too")
        registry.canSwitchToTab = { _ in true }
    }

    // promise: #1512
    /// Arc's Exit is ⎋ by default and is never found as a command by its keys (a Peek and full screen read it); given ⌃E,
    /// ⎋ is no longer Exit and the toasts show ⌃E; with no keys, nothing exits by key and the toasts say no keys.
    @MainActor
    static func exitKeys(_ registry: KeyBindingRegistry) {
        func press(_ key: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                             characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)
        }
        guard let esc = press(KeyChord.escape, 53, []), let controlE = press("e", 14, [.control]) else {
            return expect(false, "set up: key events")
        }
        expect(registry.action(ExitShortcut.id)?.name == "Exit", "Exit is a command in Settings ▸ Shortcuts")
        expect(registry.isExit(esc), "⎋ is Exit by default")
        expect(registry.exitKeys == "⎋", "the toasts show ⎋ (\(registry.exitKeys ?? "nil"))")
        expect(registry.action(for: esc)?.id != ExitShortcut.id, "⎋ never finds Exit as a command")
        registry.setShortcuts([Shortcut("e", [.control])], for: ExitShortcut.id)
        expect(registry.isExit(controlE) && !registry.isExit(esc), "given ⌃E, ⌃E is Exit and ⎋ is not")
        expect(registry.exitKeys == "⌃E", "the toasts show ⌃E (\(registry.exitKeys ?? "nil"))")
        registry.setShortcuts([], for: ExitShortcut.id)
        expect(!registry.isExit(esc) && registry.exitKeys == nil, "with no keys nothing exits by key")
        registry.resetShortcuts(for: ExitShortcut.id)
        expect(registry.isExit(esc), "reset, ⎋ is Exit again")
    }

    /// Notify Me's command has no menu item and no shortcut of its own and the words people reach for.
    /// Whether it shows is the app's (PageWatchCommand), not the registry's.
    @MainActor
    static func notifyMeCommand(_ registry: KeyBindingRegistry) {
        let action = registry.action("notifyMe")
        expect(action?.name == "Notify Me When This Page Changes…", "Notify Me has its command")
        expect(action?.section == MenuSection.none && action?.shortcuts.isEmpty == true, "without a menu item or a shortcut")
        expect(["notify", "watch", "monitor"].allSatisfy { action?.triggers.contains($0) == true }, "found by notify, watch and monitor")
        expect(action?.symbol == "bell.badge" && action?.inCommandBar == true, "with a bell in the command bar")
    }

    // promise: #905
    /// Open Passwords has ⌥⌘P of its own (#905), and no other built-in command takes that chord.
    @MainActor
    static func openPasswordsKey(_ registry: KeyBindingRegistry) {
        let chord = Shortcut("p", [.command, .option])
        expect(registry.action("openPasswords")?.shortcuts == [chord], "Open Passwords is ⌥⌘P")
        let others = registry.actions.filter { $0.id != "openPasswords" && $0.shortcuts.contains(chord) }.map(\.id)
        expect(others.isEmpty, "no other command is ⌥⌘P: \(others)")
    }

    // promise: #929
    /// Lock Space… has ⌃⌘L of its own (Discussion #929), and Remove Space Lock has no key until one is set.
    @MainActor
    static func lockSpaceKey(_ registry: KeyBindingRegistry) {
        let chord = Shortcut("l", [.command, .control])
        let holders = registry.actions.filter { $0.shortcuts.contains(chord) }.map(\.id)
        expect(holders == [SpaceLockCommand.toggle], "⌃⌘L is Lock Space's alone: \(holders)")
        expect(registry.action(SpaceLockCommand.remove)?.shortcuts == [], "Remove Space Lock has no default shortcut")
    }

    // promise: #1543
    /// Arc's command bar names its password manager "Manage Passwords" and finds it by "manage passwords" (Arc 1.177's
    /// binary): Open Passwords answers to those words too, so typing what Arc taught finds it (#1543).
    @MainActor
    static func openPasswordsArcWords(_ registry: KeyBindingRegistry) {
        let triggers = registry.action("openPasswords")?.triggers ?? []
        for typed in ["manage passwords", "manage pass", "manage"] {
            expect(triggers.contains { $0.hasPrefix(typed) }, "\"\(typed)\" finds Open Passwords: \(triggers)")
        }
    }

    /// Open folders on cards: New Group with Tab has no key of its own, as Dia's ⌃⌘N is Arc's Blank Window in Cra, and ⌃⌘N
    /// stays Blank Window's alone. A person gives New Group with Tab a key in Settings ▸ Shortcuts.
    @MainActor
    static func newGroupWithTabKey(_ registry: KeyBindingRegistry) {
        let blankWindow = Shortcut("n", [.command, .control])
        expect(registry.action("newGroupWithTab")?.shortcuts == [], "New Group with Tab is a command with no default shortcut")
        expect(registry.action("newBlankWindow")?.shortcuts == [blankWindow], "Blank Window is ⌃⌘N")
        let others = registry.actions.filter { $0.id != "newBlankWindow" && $0.shortcuts.contains(blankWindow) }.map(\.id)
        expect(others.isEmpty, "no other command is ⌃⌘N: \(others)")
        let chord = Shortcut("g", [.command, .control])
        registry.setShortcuts([chord], for: "newGroupWithTab")
        expect(registry.action("newGroupWithTab")?.shortcuts == [chord], "New Group with Tab takes a shortcut when one is set")
        registry.resetShortcuts(for: "newGroupWithTab")
        expect(registry.action("newGroupWithTab")?.shortcuts == [], "and goes back to none on reset")
    }

    /// Close Group has no key of its own, ⌘W stays Close Tab's alone, and a key set for it runs it only while cards are on.
    @MainActor
    static func closeGroupKey(_ registry: KeyBindingRegistry) {
        expect(registry.action("closeGroup")?.shortcuts == [], "Close Group is a command with no default shortcut")
        let commandW = registry.actions.filter { $0.shortcuts.contains(Shortcut("w", .command)) }.map(\.id)
        expect(commandW == ["closeTab"], "⌘W is Close Tab's alone: \(commandW)")
        guard let press = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .control], timestamp: 0,
                                           windowNumber: 0, context: nil, characters: "g", charactersIgnoringModifiers: "g",
                                           isARepeat: false, keyCode: 5) else { return expect(false, "set up: ⌃⌘G event") }
        registry.setShortcuts([Shortcut("g", [.command, .control])], for: "closeGroup")
        defer {
            registry.resetShortcuts(for: "closeGroup")
            registry.offers = { _ in true }
        }
        registry.offers = { TabGroupEdits.offers(action: $0, cards: true) }
        expect(registry.action(for: press)?.id == "closeGroup", "a key set for Close Group runs it on cards")
        registry.offers = { TabGroupEdits.offers(action: $0, cards: false) }
        expect(registry.action(for: press) == nil, "and with cards off it goes to the page")
    }

    /// New Tab in Group is Dia's ⌥⌘T, which no other built-in command has. The key runs it with cards on or off, so a new
    /// tab opens in the open tab's folder, a pinned one included (TabGroupEdits.offers). A key a person gave New Group with
    /// Tab runs it only while cards are on: with them off it goes to the page, as before.
    @MainActor
    static func newTabInGroupKey(_ registry: KeyBindingRegistry) {
        let chord = Shortcut("t", [.command, .option])
        expect(registry.action("newTabInGroup")?.shortcuts == [chord], "New Tab in Group is ⌥⌘T")
        let others = registry.actions.filter { $0.id != "newTabInGroup" && $0.shortcuts.contains(chord) }.map(\.id)
        expect(others.isEmpty, "no other command is ⌥⌘T: \(others)")
        func press(_ key: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                             characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)
        }
        guard let optionCommandT = press("t", 17, [.command, .option]), let controlCommandG = press("g", 5, [.command, .control]) else {
            return expect(false, "set up: key events")
        }
        let group = Shortcut("g", [.command, .control])
        registry.setShortcuts([group], for: "newGroupWithTab")
        defer {
            registry.resetShortcuts(for: "newGroupWithTab")
            registry.offers = { _ in true }
        }
        registry.offers = { TabGroupEdits.offers(action: $0, cards: true) }
        expect(registry.action(for: optionCommandT)?.id == "newTabInGroup", "on cards ⌥⌘T runs New Tab in Group")
        expect(registry.action(for: controlCommandG)?.id == "newGroupWithTab", "and a key given New Group with Tab runs it")
        registry.offers = { TabGroupEdits.offers(action: $0, cards: false) }
        expect(registry.action(for: optionCommandT)?.id == "newTabInGroup", "with cards off ⌥⌘T runs New Tab in Group too")
        expect(registry.action(for: controlCommandG) == nil, "nor does the key given New Group with Tab")
        expect(registry.action("newTabInGroup") != nil, "the command is still in the list, for Settings to hide")
    }

    // promise: #2368
    /// New Group with Tab given ⌘G (Find Next's default shortcut) runs New Group with Tab while
    /// sidebar rows are picked and Find is closed, bypassing the Edit ▸ Find Next menu item, and
    /// stays Find Next when nothing is picked, Find is open, a Little Window/Peek is in front, or
    /// Open folders on cards is off.
    @MainActor
    static func sharedNewGroupWithTabShortcut(_ registry: KeyBindingRegistry) {
        guard let cmdG = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                          windowNumber: 0, context: nil, characters: "g", charactersIgnoringModifiers: "g",
                                          isARepeat: false, keyCode: 5) else {
            return expect(false, "set up: ⌘G event")
        }
        registry.setShortcuts([Shortcut("g", .command)], for: "newGroupWithTab")
        defer {
            registry.resetShortcuts(for: "newGroupWithTab")
            registry.offers = { _ in true }
            registry.shortcutContext = { _ in .init() }
        }

        registry.offers = { TabGroupEdits.offers(action: $0, cards: true) }
        registry.shortcutContext = { _ in SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false) }
        let picked = registry.resolvedAction(for: cmdG)
        expect(picked?.action.id == "newGroupWithTab", "⌘G with picked rows and Find closed resolves to New Group with Tab")
        expect(picked?.bypassesMenuBar == true, "and skips the menu bar so Find Next does not claim it")

        registry.shortcutContext = { _ in SharedShortcut.Context(canGroupPickedRows: false, findOpen: false, littleWindowInFront: false) }
        let unpicked = registry.resolvedAction(for: cmdG)
        expect(unpicked?.action.id == "findNext" && unpicked?.bypassesMenuBar == false, "⌘G with nothing picked stays Find Next")

        registry.shortcutContext = { _ in SharedShortcut.Context(canGroupPickedRows: true, findOpen: true, littleWindowInFront: false) }
        let findOpen = registry.resolvedAction(for: cmdG)
        expect(findOpen?.action.id == "findNext" && findOpen?.bypassesMenuBar == false, "⌘G while Find is open stays Find Next")

        registry.shortcutContext = { _ in SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: true) }
        let little = registry.resolvedAction(for: cmdG)
        expect(little?.action.id == "findNext" && little?.bypassesMenuBar == false, "⌘G in a Little Window or Peek stays Find Next")

        registry.offers = { TabGroupEdits.offers(action: $0, cards: false) }
        registry.shortcutContext = { _ in SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false) }
        let cardsOff = registry.resolvedAction(for: cmdG)
        expect(cardsOff?.action.id == "findNext" && cardsOff?.bypassesMenuBar == false, "⌘G with cards off stays Find Next")
    }

    /// Clear Site Data and Refresh has no key of its own, so it can't clash with a hyper-key setup, and takes
    /// one from Settings ▸ Shortcuts like any other command (Discussion #518).
    @MainActor
    static func siteDataKey(_ registry: KeyBindingRegistry) {
        expect(registry.action("clearSiteData")?.shortcuts == [], "Clear Site Data and Refresh has no default shortcut")
        let chord = Shortcut("r", [.command, .option, .shift])
        registry.setShortcuts([chord], for: "clearSiteData")
        expect(registry.action("clearSiteData")?.shortcuts == [chord], "Clear Site Data and Refresh takes ⌥⇧⌘R when it's set")
        registry.resetShortcuts(for: "clearSiteData")
        expect(registry.action("clearSiteData")?.shortcuts == [], "and goes back to none on reset")
    }

    /// Who gets a shortcut's keys, Cra or the page (#374): today's split until the user picks, a pick
    /// saved on the action's chords in keybindings.json, kept through a synced reload, gone on Reset.
    @MainActor
    static func priorities(_ registry: KeyBindingRegistry, file: URL) {
        expect(registry.priority(of: "closeTab") == .preferCra && registry.priority(of: "find") == .preferWebsites,
               "reserved shortcuts prefer Cra, the rest websites")
        registry.setPriority(.preferWebsites, for: "closeTab")
        expect(registry.priority(of: "closeTab") == .preferWebsites, "a pick takes")
        expect(registry.isOverridden("closeTab"), "a picked priority can be reset")
        expect(registry.action("closeTab")?.shortcuts == [Shortcut("w", .command)], "picking keeps the keys")
        registry.resetOverrides()
        try! JSONEncoder().encode(KeyBindingOverrides(shortcuts: ["find": [Shortcut("f", .command)]], priorities: ["find": .useBoth]))
            .write(to: file)
        registry.reloadOverrides()
        expect(registry.priority(of: "find") == .useBoth, "a synced keybindings.json brings its priorities")
        registry.resetShortcuts(for: "find")
        expect(registry.priority(of: "find") == .preferWebsites && !registry.isOverridden("find"), "Reset Shortcut to Default resets the priority")
        registry.setPriority(.preferCra, for: "find")
        registry.setPriority(.preferWebsites, for: "find")
        expect(!registry.isOverridden("find"), "picking the default again leaves nothing to reset")
        registry.resetOverrides()
    }

    // promise: #1360
    @MainActor
    static func recordedDeleteShortcuts() {
        let shifted: NSEvent.ModifierFlags = [.command, .shift]
        let cases: [(UInt16, String, String, String)] = [
            (51, "\u{7F}", Shortcut.delete, "⇧⌘⌫"),
            (117, "\u{F728}", Shortcut.forwardDelete, "⇧⌘⌦"),
        ]
        for (code, chars, key, display) in cases {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shifted,
                                        timestamp: 0, windowNumber: 0, context: nil, characters: chars,
                                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
            expect(Shortcut.recordingStep(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue) == .record,
                   "\(display) records instead of clearing")
            let shortcut = Shortcut.from(event: event)
            expect(shortcut == KeyChord(key: key, modifiers: shifted.rawValue), "record \(display)")
            guard let shortcut else { continue }
            expect(shortcut.matches(event), "\(display) matches its original press")
            let saved = try! JSONEncoder().encode(shortcut)
            expect(try! JSONDecoder().decode(Shortcut.self, from: saved) == shortcut, "\(display) survives saving")
            expect(shortcut.display == display, "show \(display)")
        }
        let plain = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                    timestamp: 0, windowNumber: 0, context: nil, characters: "\u{7F}",
                                    charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)!
        expect(Shortcut.recordingStep(keyCode: plain.keyCode, modifiers: plain.modifierFlags.rawValue) == .clear,
               "plain ⌫ still clears")
    }

    @MainActor
    static func recordedShortcuts() {
        let shifted: NSEvent.ModifierFlags = [.command, .shift]
        let digits: [(UInt16, String, String)] = [
            (18, "!", "1"), (19, "@", "2"), (20, "#", "3"), (21, "$", "4"), (23, "%", "5"),
            (22, "^", "6"), (26, "&", "7"), (28, "*", "8"), (25, "(", "9"), (29, ")", "0"),
            (19, "\"", "2"), (21, "¤", "4"),
        ]
        let cases = digits.map { ($0.0, $0.1, shifted, Optional($0.2)) } + [
            (19, "2", .command, "2"), (0, "A", shifted, "a"),
            (33, "{", shifted, "["), (24, "+", shifted, "="),
            (48, "\u{19}", .shift, Shortcut.tab), (0, "a", [], nil),
            (19, "@", .shift, nil),
        ]
        for (code, chars, flags, key) in cases {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                        timestamp: 0, windowNumber: 0, context: nil, characters: chars,
                                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
            let shortcut = Shortcut.from(event: event)
            expect(shortcut?.key == key, "record \(chars) with \(flags.rawValue) as \(key ?? "none")")
            guard let shortcut else { continue }
            expect(shortcut.flags == flags, "recording keeps the modifiers")
            expect(shortcut.matches(event), "the recorded shortcut matches its original press")
            let saved = try! JSONEncoder().encode(shortcut)
            expect(try! JSONDecoder().decode(Shortcut.self, from: saved) == shortcut, "the recorded shortcut survives saving")
            if let digit = digits.first(where: { $0.0 == code })?.2, flags.contains(.shift) {
                expect(shortcut.display == "⇧⌘\(digit)", "show the digit alongside Shift and Command")
            }
        }
    }
}
