import AppKit
import Observation

/// A keyboard shortcut: CraCore's KeyChord (the keybindings.json format), read from and
/// matched against AppKit key events here.
typealias Shortcut = KeyChord

extension Shortcut {
    init(_ key: String, _ mods: NSEvent.ModifierFlags) {
        self.init(key: key, modifiers: mods.intersection(.deviceIndependentFlagsMask).rawValue)
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// The key press an event is, for CraCore's matching (KeyChord.match). Nil for anything but a
    /// key-down: charactersIgnoringModifiers throws on flagsChanged events, which Chromium
    /// forwards as raw key-downs for modifier keys.
    static func press(_ event: NSEvent) -> KeyChord.Press? {
        guard event.type == .keyDown, let chars = event.charactersIgnoringModifiers, !chars.isEmpty else { return nil }
        return KeyChord.Press(characters: chars, keyCode: event.keyCode,
                              modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
    }

    @MainActor func matches(_ event: NSEvent) -> Bool {
        guard let press = Self.press(event) else { return false }
        return match(press, typable: KeyboardLayoutCharacters.types) != nil
    }

    /// Build a shortcut from a recorded key press (nil for bare letters without ⌘/⌃/⌥).
    static func from(event e: NSEvent) -> Shortcut? {
        guard let chars = press(e)?.recordedKey else { return nil }
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        guard isRecordable(key: chars, modifiers: flags.rawValue) else { return nil }
        return Shortcut(chars, flags)
    }
}

extension NSEvent {
    /// Whether this press is macOS's key for the next window (NextWindowKey), read live so a changed setting applies.
    var isNextWindowKey: Bool {
        guard type == .keyDown else { return false }
        let stored = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString)
        return NextWindowKey.matches(keyCode: keyCode, modifiers: modifierFlags.rawValue, stored: stored as? [String: Any])
    }
}

enum MenuSection: String, Codable {
    case app, file, edit, view, tabs, spaces, archive, window, help, none
}

/// An app command. Arc keeps the same shape: identifier + name + default
/// shortcut + the phrases type-travel matches ("typeTravelTriggers").
struct KeyAction: Identifiable, Hashable {
    let id: String
    let name: String
    let section: MenuSection
    var shortcuts: [Shortcut]
    var triggers: [String] = []
    var inCommandBar: Bool = true
    /// The command bar row's glyph, where Arc gives the command its own (else ⌘).
    var symbol: String? = nil

    var primary: Shortcut? { shortcuts.first }
}

/// The action table plus user overrides (keybindings.json).
@MainActor
@Observable
final class KeyBindingRegistry {
    private(set) var actions: [KeyAction]
    /// Only assigned tab keys take part in event matching. The command bar already lists the tabs.
    private(set) var tabActions: [KeyAction] = []
    @ObservationIgnored var canSwitchToTab: (UUID) -> Bool = { _ in true }
    @ObservationIgnored var textFieldHasKey: (NSEvent) -> Bool = { _ in false }
    @ObservationIgnored weak var recordingWindow: NSWindow?

    @ObservationIgnored private let overridesFile = JSONStore<KeyBindingOverrides>("keybindings.json")

    /// The user's shortcuts and who gets each one's keys (#374). Observed, so the Shortcuts pane's
    /// pop-up follows a pick.
    private var overrides: KeyBindingOverrides

    @ObservationIgnored private var pluginActions: [KeyAction] = []

    init() {
        actions = KeyBindingRegistry.defaults
        overrides = overridesFile.load(or: { KeyBindingOverrides() })
        apply()
    }

    /// Whether a command is offered now: the commands of Open folders on cards only while cards are on
    /// (TabGroupEdits.offers). AppDelegate asks the settings; until it does, every command is.
    @ObservationIgnored var offers: (String) -> Bool = { _ in true }

    /// The window context used to disambiguate commands sharing a shortcut (SharedShortcut, #2368).
    /// AppDelegate reads the event's window; until it does, none is assumed.
    @ObservationIgnored var shortcutContext: (NSEvent) -> SharedShortcut.Context = { _ in .init() }
}

extension KeyBindingRegistry {
    /// The app's one registry (AppDelegate.bindings), for the context menus' shortcut glyphs.
    static let shared = KeyBindingRegistry()

    private var defaultActions: [KeyAction] {
        var defaults = Self.defaults
        let index = defaults.firstIndex { $0.id == "newFolder" }.map { $0 + 1 } ?? defaults.endIndex
        defaults.insert(contentsOf: pluginActions, at: index)
        return defaults
    }

    func setPluginActions(_ values: [KeyAction]) {
        pluginActions = values
        actions = defaultActions
        apply()
        NotificationCenter.default.post(name: .craKeyBindingsChanged, object: nil)
    }

    private func apply() {
        for i in actions.indices {
            if let o = overrides.shortcuts[actions[i].id] { actions[i].shortcuts = o }
        }
        tabActions = overrides.shortcuts.keys.sorted().compactMap { id in
            guard PinnedTabShortcut.tabID(for: id) != nil,
                  let keys = overrides.shortcuts[id]?.filter(PinnedTabShortcut.accepts), !keys.isEmpty else { return nil }
            return KeyAction(id: id, name: L10n.key("Switch to Pinned Tab"), section: .none, shortcuts: keys, inCommandBar: false)
        }
    }

    func action(_ id: String) -> KeyAction? { actions.first { $0.id == id } ?? tabActions.first { $0.id == id } }

    /// A new tab shortcut must not shadow a command (even one temporarily off) or a different tab. Conversely,
    /// editing a command must not silently take an assigned tab's keys.
    func tabConflict(_ chord: Shortcut, for id: String) -> KeyAction? {
        if PinnedTabShortcut.tabID(for: id) != nil,
           let command = actions.first(where: { $0.shortcuts.contains(chord) }) { return command }
        return tabActions.first { $0.id != id && $0.shortcuts.contains(chord) }
    }

    /// Some macOS commands, including Quit and Copy, have a menu item but no KeyAction.
    func menuConflict(_ chord: Shortcut, in menu: NSMenu?) -> String? {
        for item in menu?.items ?? [] {
            if let submenu = item.submenu, let title = menuConflict(chord, in: submenu) { return title }
            if chord.matchesMenuEquivalent(item.keyEquivalent, modifiers: item.keyEquivalentModifierMask.rawValue) {
                return item.title
            }
        }
        return nil
    }

    func setShortcuts(_ shortcuts: [Shortcut], for id: String) {
        if shortcuts.isEmpty, PinnedTabShortcut.tabID(for: id) != nil {
            resetShortcuts(for: id)
            return
        }
        overrides.shortcuts[id] = shortcuts
        overridesFile.save(overrides)
        apply()
        NotificationCenter.default.post(name: .craKeyBindingsChanged, object: nil)
    }

    func isOverridden(_ id: String) -> Bool { overrides.shortcuts[id] != nil || overrides.priorities[id] != nil }

    /// Who gets the action's keys while a page wants them too (Settings ▸ Shortcuts, #374).
    func priority(of id: String) -> ShortcutPriority { overrides.priority(for: id) }

    func setPriority(_ priority: ShortcutPriority, for id: String) {
        let current = action(id)?.shortcuts ?? []
        let defaults = defaultActions.first { $0.id == id }?.shortcuts ?? []
        overrides.setPriority(priority, for: id, current: current, defaults: defaults)
        overridesFile.save(overrides)
    }

    /// Reset Shortcut to Default: the keys and who gets them.
    func resetShortcuts(for id: String) {
        overrides.shortcuts[id] = nil
        overrides.priorities[id] = nil
        overridesFile.save(overrides)
        tabActions.removeAll { $0.id == id }
        if let d = defaultActions.first(where: { $0.id == id }), let i = actions.firstIndex(where: { $0.id == id }) {
            actions[i].shortcuts = d.shortcuts
        }
        NotificationCenter.default.post(name: .craKeyBindingsChanged, object: nil)
    }

    /// keybindings.json was written by another Mac's bundle (SettingsSyncService): read it again.
    func reloadOverrides() {
        overrides = overridesFile.load(or: { KeyBindingOverrides() })
        // With the plugins' commands: the built-in list alone would drop New GitHub Live Folder and the rest.
        actions = defaultActions
        apply()
        NotificationCenter.default.post(name: .craKeyBindingsChanged, object: nil)
    }

    func resetOverrides() {
        overrides = KeyBindingOverrides()
        overridesFile.saveNow(overrides)
        actions = defaultActions
        tabActions = []
        NotificationCenter.default.post(name: .craKeyBindingsChanged, object: nil)
    }

    /// A shortcut match plus whether another offered command sits ahead of it in registry order
    /// (and in AppKit's menu bar, which must be skipped so the earlier item does not claim the key).
    struct ResolvedAction {
        var action: KeyAction
        var bypassesMenuBar: Bool
    }

    /// Resolves `event` to the command it runs, disambiguating shared shortcuts by `shortcutContext` (#2368).
    func resolvedAction(for event: NSEvent) -> ResolvedAction? {
        guard let press = Shortcut.press(event) else { return nil }
        // Exit's keys are read where it acts (a Peek, the window's full screen), never as a command's (#1512).
        let matching = KeyChord.matches(in: actions,
                                        chords: { self.offers($0.id) && ExitShortcut.isLookedUpByKey($0.id) ? $0.shortcuts : [] },
                                        press: press, typable: KeyboardLayoutCharacters.types)
        guard !matching.isEmpty else { return tabAction(for: event, press: press).map { ResolvedAction(action: $0, bypassesMenuBar: false) } }
        if matching.count == 1 { return ResolvedAction(action: matching[0], bypassesMenuBar: false) }
        let ids = matching.map(\.id)
        guard let chosenID = SharedShortcut.pick(from: ids, context: shortcutContext(event)),
              let chosen = matching.first(where: { $0.id == chosenID }) else { return nil }
        return ResolvedAction(action: chosen, bypassesMenuBar: SharedShortcut.bypassesMenuBar(chosen: chosenID, matching: ids))
    }

    /// The pinned tab or favorite a key press switches to, once no command has it.
    private func tabAction(for event: NSEvent, press: KeyChord.Press) -> KeyAction? {
        guard !tabActions.isEmpty, PinnedTabShortcut.hasModifier(press.modifiers),
              let action = KeyChord.first(in: tabActions, chords: { $0.shortcuts }, press: press, typable: KeyboardLayoutCharacters.types),
              !PinnedTabShortcut.leavesKeyToEditor(press.modifiers) || !textFieldHasKey(event),
              let tab = PinnedTabShortcut.tabID(for: action.id), canSwitchToTab(tab) else { return nil }
        return action
    }

    /// The action a key press runs: the first one offered whose shortcut it types, else the first one
    /// whose key sits where the press's does (KeyChord.matches), disambiguated by `shortcutContext`
    /// when commands share a shortcut (#2368). A command not offered leaves its keys to the page and
    /// to the other commands.
    func action(for event: NSEvent) -> KeyAction? {
        resolvedAction(for: event)?.action
    }

    /// Arc's Exit (#1512): whether `event` is its keys (⎋ unless the user gave it others; none, nothing exits by key).
    func isExit(_ event: NSEvent) -> Bool {
        guard let press = Shortcut.press(event) else { return false }
        return ExitShortcut.matches(press, chords: action(ExitShortcut.id)?.shortcuts ?? [], typable: KeyboardLayoutCharacters.types)
    }

    /// The keys the full-screen toasts show for Exit, nil when it has none.
    var exitKeys: String? { ExitShortcut.keys(action(ExitShortcut.id)?.shortcuts ?? []) }

    func actions(in section: MenuSection) -> [KeyAction] { actions.filter { $0.section == section } }

    // Arc's defaults, read from Arc 1.168's menu bar on this Mac (see
    // docs/arc-reverse-engineering.md, "Key bindings"). Items Cra doesn't
    // have (Little Arc, Easels, Split View, Capture) are left out.
    static let defaults: [KeyAction] = {
        let cmd: NSEvent.ModifierFlags = .command
        let cmdShift: NSEvent.ModifierFlags = [.command, .shift]
        let cmdOpt: NSEvent.ModifierFlags = [.command, .option]
        let cmdOptShift: NSEvent.ModifierFlags = [.command, .option, .shift]
        var list: [KeyAction] = [
            // File
            KeyAction(id: "newTab", name: L10n.key("New Tab…"), section: .file, shortcuts: [Shortcut("t", cmd)], triggers: ["new tab"]),
            KeyAction(id: "newWindow", name: L10n.key("New Window"), section: .file, shortcuts: [Shortcut("n", cmd)], inCommandBar: false),
            // Arc: File ▸ Blank Window ⌃⌘N, a window with a sidebar of its own (#220).
            KeyAction(id: "newBlankWindow", name: L10n.key("Blank Window"), section: .file, shortcuts: [Shortcut("n", [.command, .control])],
                      triggers: ["blank window", "this window"]),
            KeyAction(id: "newIncognitoWindow", name: L10n.key("New Incognito Window"), section: .file, shortcuts: [Shortcut("n", cmdShift)],
                      triggers: ["incognito", "private"]),
            // Arc: File ▸ New Little Arc Window ⌥⌘N.
            KeyAction(id: "newLittleWindow", name: L10n.key("New Little Window"), section: .file, shortcuts: [Shortcut("n", cmdOpt)], triggers: ["little window", "little arc"]),
            KeyAction(id: "reopenClosedTab", name: L10n.key("Restore Last Closed Tab"), section: .file, shortcuts: [Shortcut("t", cmdShift)], triggers: ["reopen", "undo close", "restore"]),
            KeyAction(id: "editURL", name: L10n.key("Open Command Bar"), section: .file, shortcuts: [Shortcut("l", cmd)], triggers: ["url", "address", "command bar"]),
            KeyAction(id: "newFolder", name: L10n.key("New Folder"), section: .file, shortcuts: [], triggers: ["folder"]),
            KeyAction(id: "newSpace", name: L10n.key("New Space…"), section: .file, shortcuts: [], triggers: ["space"]),
            // Arc: File ▸ New Profile, the dialog Set Profile ▸ New Profile… opens (#279).
            KeyAction(id: "newProfile", name: L10n.key("New Profile"), section: .file, shortcuts: [], triggers: ["profile"]),
            // Arc's command bar: New Boost, the open site's boost.
            KeyAction(id: "newBoost", name: L10n.key("New Boost"), section: .none, shortcuts: [], triggers: ["boost", "restyle", "zap"],
                      symbol: "paintbrush.pointed"),
            // Arc: File ▸ New Easel ⌃⇧E.
            KeyAction(id: "newEasel", name: L10n.key("New Easel"), section: .file, shortcuts: [Shortcut("e", [.control, .shift])],
                      triggers: ["easel", "whiteboard", "canvas", "draw"]),
            KeyAction(id: "closeWindow", name: L10n.key("Close Window"), section: .file, shortcuts: [Shortcut("w", cmdShift)], inCommandBar: false),
            KeyAction(id: "closeTab", name: L10n.key("Close Tab"), section: .file, shortcuts: [Shortcut("w", cmd)], triggers: ["close", "archive tab"]),
            // Not in Arc or Dia: the open tab's whole group (Open folders on cards, TabGroupEdits.groupToClose), listed only
            // while cards are on. No key until one is set.
            KeyAction(id: "closeGroup", name: L10n.key("Close Group"), section: .file, shortcuts: [], triggers: ["close tab group"]),
            // Arc: File ▸ Share…, the system's share list for the page (#279).
            KeyAction(id: "share", name: L10n.key("Share…"), section: .file, shortcuts: [], triggers: ["share", "airdrop"]),
            KeyAction(id: "capturePage", name: L10n.key("Capture…"), section: .file, shortcuts: [Shortcut("2", cmdShift)], triggers: ["capture", "screenshot"]),
            // Arc's gptMessage (#828): no menu item, a shortcut and a command; Settings ▸ Max ▸ ChatGPT in the Command Bar.
            KeyAction(id: ChatGPTCommandBar.actionID, name: ChatGPTCommandBar.actionName, section: .none, shortcuts: [Shortcut("g", cmdOpt)],
                      triggers: ["chatgpt", "ask chatgpt", "gpt"]),
            // Arc: File ▸ Capture Full Page, Save Page As ⇧⌘S.
            KeyAction(id: "captureFullPage", name: L10n.key("Capture Full Page"), section: .file, shortcuts: [], triggers: ["full page", "screenshot"]),
            KeyAction(id: "capturePortrait", name: L10n.key("Capture in Portrait Mode"), section: .file, shortcuts: [], triggers: ["portrait", "mobile screenshot"]),
            KeyAction(id: "savePageAs", name: L10n.key("Save Page As"), section: .file, shortcuts: [Shortcut("s", cmdShift)], triggers: ["save page", "download page"]),
            // Discussion #470 (not in Arc): the page in front as an app of its own, with a window and a Dock icon.
            KeyAction(id: "installApp", name: L10n.key("Install Page as App…"), section: .file, shortcuts: [],
                      triggers: ["install app", "add to dock", "web app", "create shortcut"]),
            // Cra's own (Max ▸ Notify Me, after Safari's): Cra checks the page on a schedule and says when what you described
            // shows up. No menu item (Arc's File menu is pinned, #279): the command bar and a tab's menu offer it, only
            // while that setting is on and the page can be watched (PageWatchCommand).
            KeyAction(id: "notifyMe", name: L10n.key("Notify Me When This Page Changes…"), section: .none, shortcuts: [],
                      triggers: ["notify", "watch", "monitor", "alert", "track page"], symbol: "bell.badge"),
            KeyAction(id: "print", name: L10n.key("Print"), section: .file, shortcuts: [Shortcut("p", cmd)]),
            // Edit
            KeyAction(id: "copyURL", name: L10n.key("Copy URL"), section: .edit, shortcuts: [Shortcut("c", cmdShift)], triggers: ["copy link"]),
            KeyAction(id: "copyURLMarkdown", name: L10n.key("Copy URL as Markdown"), section: .edit, shortcuts: [Shortcut("c", cmdOptShift)], triggers: ["markdown"]),
            // Arc: Edit ▸ Copy URL as Quote ⌃⇧⌘C, the selection with a link to it.
            KeyAction(id: "copyURLQuote", name: L10n.key("Copy URL as Quote"), section: .edit, shortcuts: [Shortcut("c", [.command, .shift, .control])], triggers: ["quote", "highlight"]),
            // Arc 2023's "paste clipboard as new tab" ⌥⌘V, which Arc dropped in March 2024; kept here (#610).
            KeyAction(id: "pasteAndGo", name: L10n.key("Paste and Go"), section: .edit, shortcuts: [Shortcut("v", cmdOpt)],
                      triggers: ["paste and go", "paste clipboard", "open clipboard"]),
            KeyAction(id: "find", name: L10n.key("Find…"), section: .edit, shortcuts: [Shortcut("f", cmd)], triggers: ["find", "search page"]),
            KeyAction(id: "findNext", name: L10n.key("Find Next"), section: .edit, shortcuts: [Shortcut("g", cmd)], inCommandBar: false),
            KeyAction(id: "findPrevious", name: L10n.key("Find Previous"), section: .edit, shortcuts: [Shortcut("g", cmdShift)], inCommandBar: false),
            // Arc: Edit ▸ Find ▸ Use Selection to Find (no key: ⌘E opens extensions) and Jump to Selection ⌘J.
            KeyAction(id: "useSelectionForFind", name: L10n.key("Use Selection to Find"), section: .edit, shortcuts: [], inCommandBar: false),
            KeyAction(id: "jumpToSelection", name: L10n.key("Jump to Selection"), section: .edit, shortcuts: [Shortcut("j", cmd)], inCommandBar: false),
            // View
            KeyAction(id: "toggleSidebar", name: L10n.key("Hide Sidebar"), section: .view, shortcuts: [Shortcut("s", cmd)], triggers: ["sidebar", "hide sidebar", "show sidebar"]),
            KeyAction(id: "toggleToolbar", name: L10n.key("Hide Toolbar"), section: .view, shortcuts: [Shortcut("d", cmdShift)], triggers: ["toolbar"]),
            // Arc: View ▸ Appearance ("Websites, Easels, and Notes will use:"), which turns Arc itself too.
            // Names, aliases and symbols are Arc's command bar entries for those items (#362).
            KeyAction(id: "appearanceAutomatic", name: L10n.key("Switch to Automatic Appearance"), section: .none, shortcuts: [],
                      triggers: ["switch automatic mode", "automatic mode", "system appearance", "website appearance"], symbol: "sparkles"),
            KeyAction(id: "appearanceLight", name: L10n.key("Switch to Light Mode"), section: .none, shortcuts: [],
                      triggers: ["switch light mode", "light mode", "light websites"], symbol: "sun.max"),
            KeyAction(id: "appearanceDark", name: L10n.key("Switch to Dark Mode"), section: .none, shortcuts: [],
                      triggers: ["switch dark mode", "dark mode", "night mode", "dark websites"], symbol: "moon.stars.fill"),
            // Settings ▸ General ▸ Pages ▸ Dark websites and the Site Control Center's Dark Website row (#1529), by their names.
            KeyAction(id: "toggleDarkWebsites", name: L10n.key("Dark Websites"), section: .view, shortcuts: [],
                      triggers: ["dark websites", "adaptive dark mode", "darken websites", "force dark"], symbol: "moon.fill"),
            KeyAction(id: "toggleDarkWebsiteForSite", name: L10n.key("Dark Website for This Site"), section: .view, shortcuts: [],
                      triggers: ["dark website for this site", "adaptive dark mode for this site", "keep site light"], symbol: "moon.circle"),
            // Arc: View ▸ Collapse Pinned Tabs / Expand Pinned Tabs.
            KeyAction(id: "collapsePinned", name: L10n.key("Collapse Pinned Tabs"), section: .view, shortcuts: [], triggers: ["collapse pinned", "expand pinned"]),
            // Not in Arc (#1202, Victor's call; Arc Search's Reader on the iPhone): the page's article alone, over the page.
            // ⌥⌘R, R for Reader: free in Cra and in Arc; ⇧⌘R is Force Refresh, as in Arc.
            KeyAction(id: "readerMode", name: L10n.key("Show Reader"), section: .view, shortcuts: [Shortcut("r", cmdOpt)],
                      triggers: ["reader", "reader mode", "reading mode", "reader view", "article", "read"], symbol: "doc.plaintext"),
            KeyAction(id: "stop", name: L10n.key("Stop Loading"), section: .view, shortcuts: [Shortcut(".", cmd)], inCommandBar: false),
            // Arc's View ▸ Exit (#1512): no menu row here, whose ⎋ would come before the page's; a Peek and the window's
            // full screen read its keys (ExitShortcut).
            KeyAction(id: ExitShortcut.id, name: ExitShortcut.name, section: .none, shortcuts: [ExitShortcut.defaultChord],
                      triggers: ExitShortcut.triggers, inCommandBar: false),
            KeyAction(id: "reload", name: L10n.key("Refresh the Page"), section: .view, shortcuts: [Shortcut("r", cmd)], triggers: ["refresh", "reload"]),
            KeyAction(id: "hardReload", name: L10n.key("Force Refresh the Page"), section: .view, shortcuts: [Shortcut("r", cmdShift)]),
            // Arc's command bar (1.171): "clear" lists both, cache first, with a trash glyph.
            KeyAction(id: "clearCache", name: L10n.key("Clear Cache and Refresh"), section: .view, shortcuts: [], symbol: "trash"),
            KeyAction(id: "clearCookies", name: L10n.key("Clear Cookies and Refresh"), section: .view, shortcuts: [], symbol: "trash"),
            // Cra's (#853): everything this site keeps (storage, IndexedDB, service workers, cookies), then a reload
            // past the cache. After Arc's two, so "clear" still lists Clear Cache first.
            KeyAction(id: "clearSiteData", name: L10n.key("Clear Site Data and Refresh"), section: .view, shortcuts: [],
                      triggers: ["clear storage", "clear local storage", "reset site", "site data"], symbol: "trash"),
            // The profile's saved passwords, on the site the window shows (#905): ⌥⌘P, P for Passwords (free in Cra and
            // in Chrome; Victor chose a key of its own, 28 Nov).
            // Arc 1.177 calls it Manage Passwords and finds it by "manage passwords" (#1543).
            KeyAction(id: "openPasswords", name: L10n.key("Open Passwords"), section: .none, shortcuts: [Shortcut("p", cmdOpt)],
                      triggers: ["passwords", "manage passwords", "password manager", "saved passwords", "logins", "keychain"],
                      symbol: "key.fill"),
            // Arc: View ▸ Developer ▸ "Turn on/off Developer Mode for this site" (⌃D).
            KeyAction(id: "toggleDeveloperMode", name: L10n.key("Toggle Developer Mode for this Site"), section: .view, shortcuts: [Shortcut("d", .control)], triggers: ["developer mode", "dev mode"]),
            KeyAction(id: "resetZoom", name: L10n.key("Zoom to Actual Size"), section: .view, shortcuts: [Shortcut("0", cmd)], triggers: ["reset zoom"]),
            KeyAction(id: "zoomIn", name: L10n.key("Zoom In"), section: .view, shortcuts: [Shortcut("=", cmd), Shortcut("=", cmdShift)]),
            KeyAction(id: "zoomOut", name: L10n.key("Zoom Out"), section: .view, shortcuts: [Shortcut("-", cmd)]),
            // Arc: View ▸ Developer ▸ Allow JavaScript from Apple Events (AppleScript's `execute`).
            KeyAction(id: "allowAppleEventsJavaScript", name: L10n.key("Allow JavaScript from Apple Events"), section: .none, shortcuts: [],
                      triggers: ["applescript", "apple events"], inCommandBar: false),
            KeyAction(id: "viewSource", name: L10n.key("View Source"), section: .view, shortcuts: [Shortcut("u", cmdOpt)]),
            KeyAction(id: "devTools", name: L10n.key("Developer Tools"), section: .view, shortcuts: [Shortcut("i", cmdOpt), Shortcut(Shortcut.f12, [])], triggers: ["devtools", "inspect", "console"]),
            KeyAction(id: "inspectElement", name: L10n.key("Inspect Elements"), section: .view, shortcuts: [Shortcut("c", cmdOpt)], inCommandBar: false),
            KeyAction(id: "jsConsole", name: L10n.key("JavaScript Console"), section: .view, shortcuts: [Shortcut("j", cmdOpt)], inCommandBar: false),
            // Arc: Extensions ▸ Picture in Picture (no shortcut); "Open Picture in Picture" in the command bar.
            // Arc: View ▸ Cast; Help ▸ Troubleshooting ▸ Open Task Manager. Chrome's own.
            KeyAction(id: "cast", name: L10n.key("Cast…"), section: .view, shortcuts: [], triggers: ["cast", "chromecast", "airplay"]),
            KeyAction(id: "taskManager", name: L10n.key("Open Task Manager"), section: .help, shortcuts: [], triggers: ["task manager", "memory", "processes"]),
            KeyAction(id: "pictureInPicture", name: L10n.key("Picture in Picture"), section: .view, shortcuts: [], triggers: ["pip", "picture in picture", "pop out", "popout", "video"]),
            // Arc: View ▸ Add Split View ⌃⇧=, Close this Split Pane ⌃⇧-, Separate Page from Split View, Expand Current Split.
            KeyAction(id: "addSplitView", name: L10n.key("Add Split View"), section: .view, shortcuts: [Shortcut("=", [.control, .shift])], triggers: ["split", "split view", "add split"]),
            // Arc's command bar has both, with no keys; ⇧⌘↑ and ⇧⌘↓ are Cra's. A page's text field gets them first
            // (ShortcutPriority.pageFieldFirst), so it keeps them for selecting to its start and end.
            KeyAction(id: "addRightSplit", name: L10n.key("Add Right Split"), section: .view, shortcuts: [Shortcut(Shortcut.up, cmdShift)], triggers: ["right split", "split right", "split horizontally"]),
            KeyAction(id: "addBottomSplit", name: L10n.key("Add Bottom Split"), section: .view, shortcuts: [Shortcut(Shortcut.down, cmdShift)], triggers: ["bottom split", "split down", "split vertically"]),
            KeyAction(id: "closeSplitPane", name: L10n.key("Close this Split Pane"), section: .view, shortcuts: [Shortcut("-", [.control, .shift])], triggers: ["close split", "close pane"]),
            KeyAction(id: "separateFromSplit", name: L10n.key("Separate Page from Split View"), section: .view, shortcuts: [], triggers: ["separate", "unsplit"]),
            // Arc 1.172: View ▸ Expand Current Split (expandSplitViewPane), no shortcut; the command bar
            // finds it by "Expand; Expand Split View; Maximize" (MainMenu.nib).
            KeyAction(id: "expandSplitPane", name: L10n.key("Expand Current Split"), section: .view, shortcuts: [], triggers: ["expand", "expand split view", "maximize"]),
            KeyAction(id: "flipSplitOrientation", name: L10n.key("Flip Split View Orientation"), section: .view, shortcuts: [], triggers: ["vertical split", "horizontal split", "flip split"]),
            KeyAction(id: "nextSplitPane", name: L10n.key("Switch to Next Split View"), section: .view, shortcuts: [], inCommandBar: false),
            KeyAction(id: "previousSplitPane", name: L10n.key("Switch to Previous Split View"), section: .view, shortcuts: [], inCommandBar: false),
            // Not in Arc: the focus by direction (SplitPaneFocus).
            KeyAction(id: "focusPaneLeft", name: L10n.key("Focus Pane Left"), section: .view, shortcuts: [Shortcut(Shortcut.left, [.control, .command])], inCommandBar: false),
            KeyAction(id: "focusPaneRight", name: L10n.key("Focus Pane Right"), section: .view, shortcuts: [Shortcut(Shortcut.right, [.control, .command])], inCommandBar: false),
            KeyAction(id: "focusPaneUp", name: L10n.key("Focus Pane Up"), section: .view, shortcuts: [Shortcut(Shortcut.up, [.control, .command])], inCommandBar: false),
            KeyAction(id: "focusPaneDown", name: L10n.key("Focus Pane Down"), section: .view, shortcuts: [Shortcut(Shortcut.down, [.control, .command])], inCommandBar: false),
            // Spaces
            KeyAction(id: "nextSpace", name: L10n.key("Next Space"), section: .spaces, shortcuts: [Shortcut(Shortcut.right, cmdOpt)], inCommandBar: false),
            KeyAction(id: "previousSpace", name: L10n.key("Previous Space"), section: .spaces, shortcuts: [Shortcut(Shortcut.left, cmdOpt)], inCommandBar: false),
            // Arc's Spaces menu (Arc 1.171 over AX): Edit Theme… and Rename Space, where Cra had one Edit Space… sheet. Edit
            // Theme… keeps that sheet's words, so "emoji" and "edit space" still find the way in.
            KeyAction(id: "editTheme", name: L10n.key("Edit Theme…"), section: .spaces, shortcuts: [], triggers: ["theme", "color", "emoji", "edit space"]),
            KeyAction(id: "renameSpace", name: L10n.key("Rename Space"), section: .spaces, shortcuts: [], triggers: ["rename space", "space name", "edit space"]),
            KeyAction(id: "changeProfile", name: L10n.key("Change Profile"), section: .spaces, shortcuts: [], triggers: ["profile", "change profile", "set profile"]),
            KeyAction(id: "deleteSpace", name: L10n.key("Delete Space…"), section: .spaces, shortcuts: [], triggers: ["delete space", "remove space"]),
            // Not in Arc (Discussion #929). ⌃⌘L, L for Lock: free in Cra, and one key locks the space in front and opens it.
            KeyAction(id: SpaceLockCommand.toggle, name: L10n.key("Lock Space…"), section: .spaces, shortcuts: [Shortcut("l", [.control, .command])],
                      triggers: ["lock", "unlock", "hide space", "private space", "touch id"], symbol: "lock"),
            KeyAction(id: SpaceLockCommand.remove, name: L10n.key("Remove Space Lock"), section: .spaces, shortcuts: [],
                      triggers: ["remove lock", "lock", "unlock"], symbol: "lock.open"),
            KeyAction(id: "manageSpaces", name: L10n.key("Manage Spaces…"), section: .spaces, shortcuts: [], triggers: ["manage spaces", "reorder spaces"]),
            // Tabs
            KeyAction(id: "pinTab", name: L10n.key("Pin/Unpin Tab"), section: .tabs, shortcuts: [Shortcut("d", cmd)], triggers: ["pin", "unpin"]),
            // Arc: Next Tab ⌥⌘↓ and ⌘}, Previous Tab ⌥⌘↑ and ⌘{ (Settings ▸ Shortcuts).
            KeyAction(id: "nextTab", name: L10n.key("Next Tab"), section: .tabs, shortcuts: [Shortcut(Shortcut.down, cmdOpt), Shortcut("]", cmdShift)], inCommandBar: false),
            KeyAction(id: "previousTab", name: L10n.key("Previous Tab"), section: .tabs, shortcuts: [Shortcut(Shortcut.up, cmdOpt), Shortcut("[", cmdShift)], inCommandBar: false),
            // Arc: Tabs ▸ Reveal Tab in Sidebar; Reveal Current Tab ⌃Space.
            KeyAction(id: "revealTab", name: L10n.key("Reveal Tab in Sidebar"), section: .tabs, shortcuts: [Shortcut(Shortcut.space, .control)], triggers: ["reveal", "find tab"]),
            KeyAction(id: "recentTab", name: L10n.key("Next Recent Tab"), section: .tabs, shortcuts: [Shortcut(Shortcut.tab, .control)], inCommandBar: false),
            KeyAction(id: "recentTabBackward", name: L10n.key("Previous Recent Tab"), section: .tabs, shortcuts: [Shortcut(Shortcut.tab, [.control, .shift])], inCommandBar: false),
            // Not in Arc (#467): the same switcher over every space's tabs.
            KeyAction(id: "recentTabAllSpaces", name: L10n.key("Next Recent Tab in All Spaces"), section: .tabs,
                      shortcuts: [Shortcut(Shortcut.tab, [.control, .option])], inCommandBar: false),
            KeyAction(id: "recentTabAllSpacesBackward", name: L10n.key("Previous Recent Tab in All Spaces"), section: .tabs,
                      shortcuts: [Shortcut(Shortcut.tab, [.control, .option, .shift])], inCommandBar: false),
            KeyAction(id: "clearToday", name: L10n.key("Clear Today"), section: .tabs, shortcuts: [Shortcut("k", cmdShift)], triggers: ["clear", "tidy"]),
            KeyAction(id: "favoriteTab", name: L10n.key("Add to Favorites"), section: .tabs, shortcuts: [], triggers: ["favorite", "top app"]),
            // Arc's Join Meeting ⌃⌘J (Settings ▸ Shortcuts; the command bar's "Join next video conference"):
            // the call from a Calendar favorite's Live Calendar.
            KeyAction(id: "joinNextMeeting", name: L10n.key("Join Meeting"), section: .none, shortcuts: [Shortcut("j", [.control, .command])],
                      triggers: ["join", "meeting", "video call", "join next video conference"]),
            KeyAction(id: "renameTab", name: L10n.key("Rename Tab…"), section: .tabs, shortcuts: [], triggers: ["rename"]),
            KeyAction(id: "duplicateTab", name: L10n.key("Duplicate Tab"), section: .tabs, shortcuts: [], triggers: ["duplicate"]),
            // Arc's ⌥⌘-click on a sidebar tab, which Cra keeps for picking (#922): no key until one is set (#2161).
            KeyAction(id: OpenTabInLittleWindow.action, name: OpenTabInLittleWindow.name, section: .tabs, shortcuts: [],
                      triggers: ["open in little window", "little window tab"]),
            // Dia's New Group with Tab (Open folders on cards, TabGroupEdits), listed only while cards are on. No key: Dia's
            // ⌃⌘N is Arc's Blank Window here, so a person gives it one in Settings ▸ Shortcuts.
            KeyAction(id: "newGroupWithTab", name: L10n.key("New Group with Tab"), section: .none, shortcuts: [], triggers: ["new group", "group tab"]),
            // Dia's New Tab in Group ⌥⌘T: ⌘T's bar for the open tab's group, or with cards off its folder, a pinned one too.
            KeyAction(id: "newTabInGroup", name: L10n.key("New Tab in Group"), section: .none, shortcuts: [Shortcut("t", cmdOpt)],
                      triggers: ["tab in group", "tab in folder"]),
            KeyAction(id: "resetTab", name: L10n.key("Reset Pinned Tab"), section: .tabs, shortcuts: [], triggers: ["reset", "home"]),
            KeyAction(id: "muteTab", name: L10n.key("Mute / Unmute Tab"), section: .tabs, shortcuts: [], triggers: ["mute"]),
            // Not in Arc (Zen's Unload Tab; asked on X, Victor 5 Dec 2026): the open tab's page closes now (TabUnload).
            KeyAction(id: "unloadTab", name: L10n.key("Unload Tab"), section: .none, shortcuts: [],
                      triggers: ["unload", "sleep", "free memory", "discard"], symbol: "moon.zzz"),
            // Not in Arc (#438): pauses what plays in every loaded page; also AppleScript's `pause media`.
            KeyAction(id: "pauseAllMedia", name: L10n.key("Pause All Media"), section: .none, shortcuts: [],
                      triggers: ["pause", "pause all", "stop music", "stop video", "media", "silence"], symbol: "pause.fill"),
            KeyAction(id: "resetSpaceTabs", name: L10n.key("Reset all tabs in this Space"), section: .tabs, shortcuts: [], triggers: ["reset all", "reset pinned"]),
            // Arc lists these in Settings ▸ Shortcuts and the command bar only.
            KeyAction(id: "collapseAllFolders", name: L10n.key("Collapse All Folders"), section: .none, shortcuts: [], triggers: ["collapse folders", "close folders"]),
            KeyAction(id: "expandAllFolders", name: L10n.key("Expand All Folders"), section: .none, shortcuts: [], triggers: ["expand folders", "open folders"]),
            KeyAction(id: "manageExtensions", name: L10n.key("Manage Extensions…"), section: .none, shortcuts: [], triggers: ["manage extensions", "chrome extensions"], symbol: "puzzlepiece.extension"),
            KeyAction(id: "openExtensions", name: L10n.key("Open Extensions"), section: .none, shortcuts: [Shortcut("e", cmd)], triggers: ["extensions", "site controls"]),
            // Archive
            KeyAction(id: "goBack", name: L10n.key("Go Back"), section: .archive, shortcuts: [Shortcut("[", cmd), Shortcut(Shortcut.left, cmd)]),
            KeyAction(id: "goForward", name: L10n.key("Go Forward"), section: .archive, shortcuts: [Shortcut("]", cmd), Shortcut(Shortcut.right, cmd)]),
            // Arc: Archive ▸ View History ⌘Y, Chromium's History page for the space's profile (#590, HistoryPage).
            KeyAction(id: HistoryPage.action, name: L10n.key("View History"), section: .archive, shortcuts: [Shortcut("y", cmd)], triggers: HistoryPage.triggers),
            // Arc: Archive ▸ View Archive…, Clear Archive.
            KeyAction(id: "showArchive", name: L10n.key("View Archive…"), section: .archive, shortcuts: [], triggers: ["archive", "archived tabs", "closed tabs"]),
            KeyAction(id: "clearArchive", name: L10n.key("Clear Archive"), section: .archive, shortcuts: [], triggers: ["clear archive"], symbol: "trash"),
            // Window
            KeyAction(id: "openLibrary", name: L10n.key("Open Library…"), section: .window, shortcuts: [Shortcut("l", cmdShift)], triggers: ["library"]),
            KeyAction(id: "viewDownloads", name: L10n.key("View Downloads…"), section: .window, shortcuts: [Shortcut("j", cmdShift)], triggers: ["downloads"]),
            // Arc: Window ▸ View Boosts….
            KeyAction(id: "viewBoosts", name: L10n.key("View Boosts…"), section: .window, shortcuts: [], triggers: ["boosts"]),
            // Arc: Window ▸ View Easels….
            KeyAction(id: "viewEasels", name: L10n.key("View Easels…"), section: .window, shortcuts: [], triggers: ["easels"]),
            // Arc: Window ▸ View Media….
            KeyAction(id: "viewMedia", name: L10n.key("View Media…"), section: .window, shortcuts: [], triggers: ["media", "screenshots", "photos"]),
            // Arc: Window ▸ Stay On Top.
            KeyAction(id: "stayOnTop", name: L10n.key("Stay On Top"), section: .window, shortcuts: [], triggers: ["stay on top", "float", "always on top", "pin window"]),
            // Arc's Tabs ▸ "Open Little Arc or Peek in" (openTabIn), the Little Arc's "Open in <space>" button;
            // the menu row reads "Open in <space>" (TabsMenu).
            KeyAction(id: "promoteLittleWindow", name: TabsMenu.openInName, section: .tabs, shortcuts: [Shortcut("o", cmd)], inCommandBar: false),
            // Arc: Show Little Arc "Open In" Menu ⇧⌘O.
            KeyAction(id: "littleWindowOpenInMenu", name: L10n.key("Show Little Window “Open In” Menu"), section: .window,
                      shortcuts: [Shortcut("o", cmdShift)], inCommandBar: false),
            KeyAction(id: "closeLittleWindows", name: L10n.key("Close Little Windows"), section: .window, shortcuts: [], triggers: ["close little"]),
            // App
            KeyAction(id: "settings", name: L10n.key("Settings…"), section: .app, shortcuts: [Shortcut(",", cmd)], triggers: ["preferences", "settings"]),
            KeyAction(id: "quickActions", name: L10n.key("Quick Actions…"), section: .none, shortcuts: [],
                      triggers: ["manage quick actions", "aliases", "url aliases"], symbol: "bolt.fill"),
            // Not in Arc (Duro on Discord, 23 Dec 2026): one's own ad block filters, ready to type in (AdBlockFilters).
            KeyAction(id: "editAdBlockFilters", name: L10n.key("Edit Ad Block Filters…"), section: .none, shortcuts: [],
                      triggers: ["adblock", "ad block", "adblocker", "block ads", "block list", "blocklist", "filter list", "my filters",
                                 "custom filters"], symbol: "hand.raised"),
            // Arc's app menu: Share Arc, its "Share Arc with a friend" sheet (AppMenu, ShareCra).
            KeyAction(id: "shareCra", name: ShareCra.menuTitle, section: .app, shortcuts: [],
                      triggers: ["share cra", "invite", "invite a friend", "gift", "tell a friend", "refer a friend", "share with a friend"],
                      symbol: "gift"),
            // Arc's app menu shows ⌘♡ beside it, a glyph no key types (see buildMenus).
            KeyAction(id: "setDefaultBrowser", name: L10n.key("Set as Default Browser"), section: .app, shortcuts: [], triggers: ["default browser"]),
            KeyAction(id: "importData", name: L10n.key("Import from Arc or Dia…"), section: .app, shortcuts: [], triggers: ["import", "arc", "dia"]),
            // Not in Arc: Settings ▸ AI ▸ Agents, where Claude, Codex, Cursor and the others get Cra with one click (1 Dec 2026).
            KeyAction(id: "connectAgent", name: L10n.key("Connect an Agent…"), section: .app, shortcuts: [],
                      triggers: ["agent", "agents", "mcp", "claude", "claude code", "codex", "cursor", "ai agent"],
                      symbol: "cursorarrow.motionlines"),
            KeyAction(id: "rebuildArcProfiles", name: L10n.key("Rebuild Profiles from Arc…"), section: .app, shortcuts: [], triggers: ["profiles", "arc profiles"]),
            // Chrome's app menu item and key; Arc has neither, only Settings ▸ Profiles ▸ Clear Browsing Data.
            KeyAction(id: "clearBrowsingData", name: L10n.key("Clear Browsing Data…"), section: .app, shortcuts: [Shortcut(Shortcut.delete, cmdShift)],
                      triggers: ["clear history", "delete history", "clear browsing data", "delete browsing data"], symbol: "trash"),
            // Arc's Translate bubble item "Language Settings": Chromium's page, in the space's profile (#209).
            KeyAction(id: "languageSettings", name: L10n.key("Language Settings"), section: .app, shortcuts: [],
                      triggers: ["language", "languages", "preferred language", "accept language"], symbol: "globe"),
            KeyAction(id: "checkForUpdates", name: L10n.key("Check for Updates…"), section: .app, shortcuts: [],
                      triggers: ["update", "upgrade", "new version"], symbol: "arrow.down.circle"),
            // Arc: Help ▸ Essential Keyboard Shortcuts.
            KeyAction(id: "essentialShortcuts", name: L10n.key("Essential Keyboard Shortcuts"), section: .help, shortcuts: [],
                      triggers: ["shortcuts", "keyboard shortcuts", "hotkeys"], symbol: "keyboard"),
            // Arc's Release Notes row and its command-bar keywords (MainMenu.nib, resourcesReleaseNotes, #1025).
            KeyAction(id: "releaseNotes", name: L10n.key("Release Notes"), section: .help, shortcuts: [],
                      triggers: ["release notes", "changelog", "whats new", "what's new", "cra updates"], symbol: "clock"),
            // Arc: Help ▸ Troubleshooting ▸ Reveal Arc Data, Copy Arc Info.
            KeyAction(id: "revealData", name: L10n.key("Reveal Cra Data"), section: .help, shortcuts: [], triggers: ["data folder", "reveal data"]),
            KeyAction(id: "copyAppInfo", name: L10n.key("Copy Cra Info"), section: .help, shortcuts: [], triggers: ["version", "copy info"]),
        ]
        // Arc: Switch to Split View 1–4 (⌃⇧1…4), the panes of the open split.
        for n in 1...4 {
            list.append(KeyAction(id: "splitPane\(n)", name: L10n.key("Switch to Split View \(n)"), section: .none,
                                  shortcuts: [Shortcut("\(n)", [.control, .shift])], inCommandBar: false))
        }
        for n in 1...9 {
            // Arc: ⌘9 is "Go to last Sidebar Item", as in Chrome.
            list.append(KeyAction(id: "item\(n)", name: n == 9 ? L10n.key("Go to Last Tab") : L10n.key("Go to Tab \(n)"), section: .tabs,
                                  shortcuts: [Shortcut("\(n)", cmd)], triggers: ["\(n). tab", "\(n). item"], inCommandBar: false))
            list.append(KeyAction(id: "space\(n)", name: L10n.key("Go to Space \(n)"), section: .spaces,
                                  shortcuts: [Shortcut("\(n)", .control)], inCommandBar: false))
        }
        // Arc has no default for this (its command bar's "Move to Today in <space>" has no key);
        // ⌃⌘N adds ⌘ to Go to Space N (#86). Neither Arc nor macOS binds ⌃⌘1–9.
        for n in 1...9 {
            list.append(KeyAction(id: "moveTabToSpace\(n)", name: L10n.key("Move Tab to Space \(n)"), section: .spaces,
                                  shortcuts: [Shortcut("\(n)", [.command, .control])], inCommandBar: false))
        }
        return list
    }()
}

extension NSMenuItem {
    /// Shows a command's shortcut on the right of a context-menu row, as the menu bar does,
    /// following the user's overrides. Shortcut.key is already unshifted ("r" for ⇧⌘R), which
    /// is what keyEquivalent wants.
    @MainActor func showShortcut(of id: String) {
        guard let s = KeyBindingRegistry.shared.action(id)?.primary else { return }
        keyEquivalent = s.key
        keyEquivalentModifierMask = s.flags
    }
}

extension Notification.Name {
    /// Posted when the user edits shortcuts; the app rebuilds its menus.
    static let craKeyBindingsChanged = Notification.Name("craKeyBindingsChanged")
}
