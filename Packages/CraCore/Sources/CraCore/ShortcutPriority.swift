import Foundation

/// Who gets a shortcut's keys while a page has the keyboard and wants them too: Arc 1.172's choice
/// per shortcut in Settings ▸ Shortcuts (GitHub #374). The raw values are Arc's own
/// (`overrideWebView`, `promptAfterConsumedByWebView`, `low`), as keybindings.json stores them.
///
/// Cra hears a key twice around the page (engine/chromium/cra/bridge.mm, patches/cra-keys.patch): before the
/// page sees it (the delegate's handleKeyEvent), and again if the page left it alone (handleUnhandledKeyEvent).
/// Prefer Cra takes it at the first point; Prefer Websites only at the second; Use Both gives the page the first press
/// and takes the next one when the page kept the first (UseBothPresses).
public enum ShortcutPriority: String, CaseIterable, Codable, Hashable, Sendable {
    case preferCra = "overrideWebView"
    case useBoth = "promptAfterConsumedByWebView"
    case preferWebsites = "low"

    /// The pop-up's item: Arc's names, with Cra for Arc.
    public var title: String {
        switch self {
        case .preferCra: L10n.tr("Prefer Cra")
        case .useBoth: L10n.tr("Use Both")
        case .preferWebsites: L10n.tr("Prefer Websites")
        }
    }

    /// The line under the pop-up: Arc's wording, with Cra for Arc.
    public var subtitle: String {
        switch self {
        case .preferCra: L10n.tr("When shortcuts conflict, Cra wins.")
        case .useBoth: L10n.tr("Press this shortcut once to use the website’s shortcut. Press it twice to use Cra’s shortcut.")
        case .preferWebsites: L10n.tr("When shortcuts conflict, the website wins.")
        }
    }

    /// Does Cra take the press before the page sees it? `repeatOffered`: the press is the second
    /// one of a Use Both shortcut whose first press the page kept (UseBothPresses.beforePage).
    /// A press Cra doesn't take here goes to the page, and comes back to Cra if the page leaves it.
    public func takesBeforePage(repeatOffered: Bool = false) -> Bool {
        switch self {
        case .preferCra: true
        case .useBoth: repeatOffered
        case .preferWebsites: false
        }
    }

    /// Shortcuts that are also a text field's own keys: a page's field gets them first, whatever prefers Cra elsewhere.
    /// ⇧⌘↑ and ⇧⌘↓ select to a field's start and end; ⌥⌘V is Google Sheets' Paste format only (#1217, PasteAndGo).
    public static let pageFieldFirst: Set<String> = ["addRightSplit", "addBottomSplit", "pasteAndGo"]

    /// `takesBeforePage` for a press of `action`, `pageFieldHasKeys` saying whether a text field of the page has the keys.
    public func takesBeforePage(_ action: String, pageFieldHasKeys: Bool) -> Bool {
        takesBeforePage() && !(pageFieldHasKeys && Self.pageFieldFirst.contains(action))
    }

    /// Does Cra take a press of `action` typed in DevTools before they see it? Only the shortcut that closes them, also
    /// with Use Both: DevTools are no website whose shortcut comes first, and ⇧⌘D is their "Restore last dock
    /// position", so the first press moved them and only the second closed them (#2414). The rest of a Use Both
    /// shortcut's presses go to DevTools first, as to a page.
    public func takesBeforeDevTools(_ action: String) -> Bool {
        self != .preferWebsites && action == "devTools"
    }

    /// Each action's priority until the user picks one: Arc's for the actions Arc has (`arcDefaults`, #2135).
    /// Cra's own do what Cra did before the choice existed: the ones it took before the page (Chrome calls
    /// them reserved) prefer Cra, the rest prefer websites, as in Chrome.
    public static func defaultPriority(for action: String) -> ShortcutPriority {
        if PinnedTabShortcut.tabID(for: action) != nil { return .preferCra }
        return arcDefaults[action] ?? (preferCraByDefault.contains(action) ? .preferCra : .preferWebsites)
    }

    /// Where Arc 1.178's Settings ▸ Shortcuts has each shortcut that differs from Cra's rule above, read row
    /// by row in Arc on 19 Dec 2026 (GitHub #2135, giladgd). The rest of Arc's match the rule already.
    /// Go Back and Forward stay Prefer Websites: Cra gives an action one priority, and Arc's alternates
    /// (⌘← and ⌘→, which move the caret in a text field) prefer websites; ⌘[ and ⌘] prefer Arc there.
    public static let arcDefaults: [String: ShortcutPriority] = {
        var d: [String: ShortcutPriority] = [:]
        for a in ["toggleSidebar", "toggleToolbar", "addSplitView", "closeSplitPane", "devTools", "inspectElement",
                  "pinTab", "print", "viewSource", "joinNextMeeting", "toggleDeveloperMode", "revealTab"] { d[a] = .useBoth }
        d["copyURLQuote"] = .preferCra
        for a in ["nextSpace", "previousSpace", "settings", "newBlankWindow", "jsConsole", "openLibrary", "clearToday",
                  "viewArchive"] + (1...9).flatMap({ ["item\($0)", "space\($0)"] }) { d[a] = .preferWebsites }
        return d
    }()

    /// The shortcuts Cra took before the page saw them before #374 (AppDelegate.reservedActions).
    /// Copy URL is among them like Arc's: Google Docs takes ⇧⌘C for its word count (GitHub #194).
    public static let preferCraByDefault: Set<String> = Set([
        "newTab", "newWindow", "newBlankWindow", "newIncognitoWindow", "closeTab", "closeWindow", "reopenClosedTab", "editURL",
        "toggleSidebar", "toggleToolbar", "nextTab", "previousTab", "recentTab", "recentTabBackward", "nextSpace", "previousSpace",
        "devTools", "jsConsole", "inspectElement", "viewArchive", "openLibrary", "settings", "clearToday", "newLittleWindow",
        "promoteLittleWindow", "addSplitView", "closeSplitPane", "copyURL", "copyURLMarkdown",
        // ⌥⌘V: a page that has the keys never hands it back, so Cra takes it first (#610), except while
        // the page's own text field has them: the page gets it then (Sheets' Paste format only, #1217, PasteAndGo).
        "pasteAndGo",
        // ⇧⌘↑ and ⇧⌘↓: YouTube Shorts keeps every press of an arrow, whatever is held with it, and nothing opened
        // there (#2807). A page's own text field still gets them first (`pageFieldFirst`).
        "addRightSplit", "addBottomSplit",
        // The focus moves between a split's panes while a page's field has the keys too; outside a split the page gets them.
        "focusPaneLeft", "focusPaneRight", "focusPaneUp", "focusPaneDown",
    ] + (1...9).flatMap { ["item\($0)", "space\($0)", "moveTabToSpace\($0)"] })
}

/// Use Both's memory between key presses (Arc's `promptAfterConsumedByWebView`, #374). The first press
/// of a shortcut goes to the page. If the page leaves it, it comes back and Cra runs it as with Prefer
/// Websites. If the page keeps it (nothing came back `offerAfter` after the press), Cra says so with
/// a toast ("Press ⌘W again to Close Tab"), and the next press of that shortcut while the offer stands
/// is Cra's, taken before the page sees it.
///
/// Chromium has no signal for a key the page used; a key it didn't use comes back through the delegate's
/// handleUnhandledKeyEvent right after the renderer answers, so a press that hasn't come back by `offerAfter`
/// counts as kept. If a slow page's answer comes later after all, Cra still runs the shortcut then
/// and drops the offer (`pageLeft`).
public struct UseBothPresses: Equatable, Sendable {
    /// How long a page has to hand a press back before Cra counts it as the page's (the Peek's Esc waits as long, #520).
    public static let answerTime: TimeInterval = 0.5
    /// When the toast offers the shortcut: Arc's comes about at once, Cra's came only after `answerTime` (#2135).
    /// Chromium hands a key the page left alone back as soon as the renderer has run its handlers, well inside
    /// this; a slower page's answer still runs the shortcut and takes the toast away (`pageLeft`).
    public static let offerAfter: TimeInterval = 0.2

    struct Press: Equatable, Sendable {
        var action: String
        var time: TimeInterval
    }

    /// The press the page has and hasn't handed back yet.
    private(set) var waiting: Press?
    /// The shortcut the page kept, and until when its next press is Cra's.
    private(set) var offered: Press?

    public init() {}

    /// A press of a Use Both `action` before the page sees it, at `time` (the event's timestamp):
    /// true when Cra takes it, the next press of a shortcut the page kept while the offer stands.
    /// A key held down repeats: its repeats aren't presses of their own and go where the first went.
    public mutating func beforePage(_ action: String, at time: TimeInterval, isRepeat: Bool = false) -> Bool {
        if isRepeat { return false }
        if let o = offered, o.action == action, time <= o.time {
            offered = nil
            waiting = nil
            return ShortcutPriority.useBoth.takesBeforePage(repeatOffered: true)
        }
        waiting = Press(action: action, time: time)
        return ShortcutPriority.useBoth.takesBeforePage(repeatOffered: false)
    }

    /// The page left the press of `action` alone (OnKeyEvent): Cra runs the shortcut, and there is
    /// nothing to offer.
    /// Returns true when an offer of it stood: the toast that made it goes too (#2135).
    @discardableResult
    public mutating func pageLeft(_ action: String) -> Bool {
        if waiting?.action == action { waiting = nil }
        guard offered?.action == action else { return false }
        offered = nil
        return true
    }

    /// The toast's words after the keys' cap, as Arc's "[⌘S] again to Hide Sidebar" (#2135): the action's
    /// name without a menu's "…".
    public static func againText(_ action: String) -> String {
        "again to " + action.trimmingCharacters(in: CharacterSet(charactersIn: "…"))
    }

    /// `offerAfter` after the press of `action` at `pressedAt`: true when the page kept it. Cra then
    /// offers the shortcut until `now + offerTime` (the toast's time on screen).
    public mutating func pageKept(_ action: String, pressedAt: TimeInterval, now: TimeInterval, offerTime: TimeInterval) -> Bool {
        guard let w = waiting, w == Press(action: action, time: pressedAt) else { return false }
        waiting = nil
        offered = Press(action: action, time: now + offerTime)
        return true
    }
}

/// keybindings.json: the shortcuts the user changed, by action id, and the priority they picked
/// (#374). The file is `{ "<action>": [ { "key", "modifiers", "priority"? }, … ] }`: the priority
/// rides on each of the action's chords, so Cra from before #374, which reads the file as
/// `[String: [KeyChord]]`, loads the same shortcuts and leaves the field alone. An action whose
/// priority the user changed keeps its shortcuts in the file even when they are the defaults.
public struct KeyBindingOverrides: Codable, Equatable, Sendable {
    public var shortcuts: [String: [KeyChord]]
    public var priorities: [String: ShortcutPriority]

    public init(shortcuts: [String: [KeyChord]] = [:], priorities: [String: ShortcutPriority] = [:]) {
        self.shortcuts = shortcuts
        self.priorities = priorities
    }

    /// The action's priority: the user's, else Cra's default for it.
    public func priority(for action: String) -> ShortcutPriority {
        priorities[action] ?? ShortcutPriority.defaultPriority(for: action)
    }

    /// Picks `priority` for an action whose shortcuts are now `current`, `defaults` being Cra's.
    /// Picking the default again over default shortcuts drops the action from the file, so
    /// "Reset Shortcut to Default" turns off again. An action without a shortcut has no keys to
    /// give anyone (Arc shows no pop-up for it), and the file has no chord to carry its priority.
    public mutating func setPriority(_ priority: ShortcutPriority, for action: String, current: [KeyChord], defaults: [KeyChord]) {
        if priority == ShortcutPriority.defaultPriority(for: action) || current.isEmpty {
            priorities[action] = nil
            if shortcuts[action] == defaults { shortcuts[action] = nil }
        } else {
            priorities[action] = priority
            shortcuts[action] = current
        }
    }

    /// One chord as the file holds it.
    struct StoredChord: Codable {
        var key: String
        var modifiers: UInt
        var priority: String?
    }

    public init(from decoder: Decoder) throws {
        let file = try [String: [StoredChord]](from: decoder)
        var shortcuts: [String: [KeyChord]] = [:]
        var priorities: [String: ShortcutPriority] = [:]
        for (action, chords) in file {
            shortcuts[action] = chords.map { KeyChord(key: $0.key, modifiers: $0.modifiers) }
            // A value a later Cra wrote that this one doesn't know: the default.
            if let p = chords.lazy.compactMap({ $0.priority.flatMap(ShortcutPriority.init(rawValue:)) }).first { priorities[action] = p }
        }
        self.init(shortcuts: shortcuts, priorities: priorities)
    }

    public func encode(to encoder: Encoder) throws {
        var file: [String: [StoredChord]] = [:]
        for (action, chords) in shortcuts {
            let p = priorities[action]?.rawValue
            file[action] = chords.map { StoredChord(key: $0.key, modifiers: $0.modifiers, priority: p) }
        }
        try file.encode(to: encoder)
    }
}
