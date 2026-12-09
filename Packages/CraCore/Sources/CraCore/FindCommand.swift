import Foundation

/// Edit ▸ Find's commands (⌘F, ⌘G, ⇧⌘G, ⌘E) and what each does to the find bar of the window in
/// front. A Little Window and a Peek have a bar of their own over their page, as a browser window
/// has over its tab: before #577 they dropped these commands, so ⌘F did nothing there.
public enum FindCommand: Equatable, Sendable {
    /// Find… (⌘F): the bar opens, or takes the keys again. Pressed on a page with text selected
    /// (a double-clicked word), the bar opens searching that text, as Chrome's does.
    case show
    /// Find Next (⌘G) and Find Previous (⇧⌘G).
    case step(forward: Bool)
    /// Use Selection for Find (⌘E): the page's selection becomes the search.
    case useSelection

    /// The command an action id (KeyBindings) names; nil for any other action.
    public init?(action: String) {
        switch action {
        case "find": self = .show
        case "findNext": self = .step(forward: true)
        case "findPrevious": self = .step(forward: false)
        case "useSelectionForFind": self = .useSelection
        default: return nil
        }
    }

    /// What the window does for it.
    public enum Effect: Equatable, Sendable {
        /// Show the bar (with the last search, all of it selected) and give it the keys.
        case showBar
        /// Search the bar's text again, to the next or previous match.
        case search(forward: Bool)
        /// Read the page's selection, then show the bar searching it.
        case searchSelection
    }

    /// Whether `showBar` first reads the page's selection, to open searching it
    /// (`query(fromSelection:)`); with none, or no answer within `selectionWait`, the bar opens with
    /// the last search. ⌘F does, unless the bar's field has the keys: then ⌘F selects what's typed
    /// there rather than replace it. ⌘G opening a closed bar keeps the last search, as Chrome's does.
    public func showsBarWithSelection(barHasKeys: Bool) -> Bool {
        self == .show && !barHasKeys
    }

    /// How long ⌘F waits for the page to say what is selected before the bar opens without it.
    /// A page answers in a few milliseconds; a busy one must not keep ⌘F from opening the bar.
    public static let selectionWait: TimeInterval = 0.25

    /// Longer selections don't go in the bar, as in Chrome: ⌘F after selecting a paragraph opens
    /// with the last search.
    public static let maximumSelectionLength = 250

    /// The search ⌘F opens with for the page's selected text: its first line, as the bar's field
    /// holds one, without the spaces around it. Nil when that leaves nothing or the selection is
    /// longer than `maximumSelectionLength`, so the bar opens with the last search instead.
    public static func query(fromSelection selection: String) -> String? {
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf16.count <= maximumSelectionLength else { return nil }
        let query = text.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? nil : query
    }

    /// What ⌘F runs on the page (Runtime.evaluate): its selected text. One it will search
    /// (`query(fromSelection:)`'s rule) is collapsed to its start as it is read, so the page's find
    /// starts at the selected word and makes it the active match, as Chrome's find bar does
    /// (scroll_to_match false); otherwise the first match was the next one, further down the page.
    public static let selectionScript = "(()=>{const s=getSelection();if(!s)return '';const t=s.toString(),q=t.trim();"
        + "if(q&&q.length<=\(maximumSelectionLength)&&s.rangeCount)s.collapseToStart();return t})()"

    /// Runtime.evaluate's params for `selectionScript`.
    public static var selectionParams: String {
        let params: [String: Any] = ["expression": selectionScript, "returnByValue": true]
        let data = (try? JSONSerialization.data(withJSONObject: params, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// `barShown`: the window's bar is up. ⌘G with no bar opens it, as Chrome's and Arc's do,
    /// rather than searching for text no one can see.
    public func effect(barShown: Bool) -> Effect {
        switch self {
        case .show: return .showBar
        case .step(let forward): return barShown ? .search(forward: forward) : .showBar
        case .useSelection: return .searchSelection
        }
    }
}
