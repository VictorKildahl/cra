import Foundation

/// One Extensions.sidePanelRequested event: an extension asked to show, hide or toggle its side
/// panel for a page (its toolbar action with `openPanelOnActionClick`, `chrome.sidePanel.open()`
/// or `close()`). Chromium sends it to Cra instead of opening Chrome's own side panel, which Cra
/// never shows (engine/chromium/patches/extension-side-panels.patch). MetaMask opens in its side panel by
/// default, so before this its toolbar button did nothing, in Cra as in Arc.
public struct ExtensionSidePanelRequest: Equatable, Sendable {
    public enum Kind: String, Sendable { case toggle, open, close }

    public let extensionID: String
    /// Chromium profile folder ("Default", "Profile 1").
    public let profile: String
    public let kind: Kind
    /// The panel's page for that tab; empty for `close`.
    public let url: String
    /// The page target of the tab the request is for.
    public let targetID: String

    public init(extensionID: String, profile: String, kind: Kind, url: String, targetID: String) {
        self.extensionID = extensionID
        self.profile = profile
        self.kind = kind
        self.url = url
        self.targetID = targetID
    }

    /// The event's params; nil when they are not one, or when a show/toggle names a page that is
    /// not one of the extension's own.
    public init?(params: Data) {
        guard let p = try? JSONSerialization.jsonObject(with: params) as? [String: Any],
              let id = p["id"] as? String, !id.isEmpty, let profile = p["profile"] as? String,
              let kind = (p["request"] as? String).flatMap(Kind.init(rawValue:)),
              let target = p["targetId"] as? String else { return nil }
        let url = p["url"] as? String ?? ""
        if kind != .close, !Self.isOwnPage(url, of: id) { return nil }
        self.init(extensionID: id, profile: profile, kind: kind, url: url, targetID: target)
    }

    /// `url` is a page of the extension `id` (chrome-extension://<id>/…).
    static func isOwnPage(_ url: String, of id: String) -> Bool {
        guard let u = URL(string: url), u.scheme == "chrome-extension", u.host == id else { return false }
        return true
    }

    /// What the window's panel does about this request, given what it shows. Chrome shows one
    /// panel per window: opening another extension's replaces it; toggling or closing only ever
    /// hides the asking extension's own.
    public func change(from current: ExtensionSidePanelState?) -> ExtensionSidePanelChange {
        let wanted = ExtensionSidePanelState(extensionID: extensionID, profile: profile, url: url)
        let showsThis = current.map { $0.extensionID == extensionID && $0.profile == profile } ?? false
        switch kind {
        case .toggle: return showsThis ? .hide : .show(wanted)
        case .open: return current == wanted ? .none : .show(wanted)
        case .close: return showsThis ? .hide : .none
        }
    }
}

/// What a window's extension side panel shows.
public struct ExtensionSidePanelState: Equatable, Sendable {
    public var extensionID: String
    public var profile: String
    public var url: String

    public init(extensionID: String, profile: String, url: String) {
        self.extensionID = extensionID
        self.profile = profile
        self.url = url
    }

    /// Whether this is its extension's panel for every tab, from the extension's options for no
    /// tab as the panel page answered them: enabled, with this page. Anything else is a page the
    /// extension set for the one tab it opened the panel in (setOptions with a tabId), as Claude in
    /// Chrome does with "sidepanel.html?tabId=<id>". A page whose question failed (nil: no
    /// chrome.sidePanel, an error) is the window's, as every panel was before tabs had their own.
    public func isWindowWide(_ options: ExtensionSidePanelOptions?) -> Bool {
        guard let options else { return true }
        guard options.enabled != false, let path = options.path, !path.isEmpty,
              let base = URL(string: "chrome-extension://\(extensionID)/"),
              let page = URL(string: path, relativeTo: base) else { return false }
        return page.absoluteString == url
    }
}

/// An extension's side panel options for no tab, as chrome.sidePanel.getOptions({}) answers them in
/// its panel page: what setOptions without a tabId set, else the manifest's side_panel.default_path.
/// Chromium's sidePanelRequested sends a panel for one tab and one for every tab as the same
/// request, so Cra asks the panel page.
public struct ExtensionSidePanelOptions: Equatable, Sendable {
    public var path: String?
    public var enabled: Bool?

    public init(path: String?, enabled: Bool?) {
        self.path = path
        self.enabled = enabled
    }

    /// The page's answer, the JSON string `{"path": …, "enabled": …}` its question returns; nil
    /// when there is none or it is not one.
    public init?(answer: String?) {
        guard let answer, let object = try? JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any] else {
            return nil
        }
        self.init(path: object["path"] as? String, enabled: object["enabled"] as? Bool)
    }
}

/// Which tabs a window's extension side panel is for: the one tab an extension set it up for, or
/// every tab of the window.
public enum ExtensionSidePanelSlot: Hashable, Sendable {
    case window
    case tab(UUID)
}

/// One window's extension side panels and the one on screen. Chrome keeps a panel an extension set
/// up for one tab to that tab: "When a user temporarily switches to a tab where the side panel is
/// not enabled, the side panel will be hidden", and it comes back with its tab. The window's panel
/// shows on every tab without one of its own.
public struct ExtensionSidePanels: Equatable, Sendable {
    public private(set) var panels: [ExtensionSidePanelSlot: ExtensionSidePanelState] = [:]
    /// The load each panel's page is on. Every `.show` that `apply` returns loads a page, a new
    /// panel or another page of the one in its slot, and takes the next number (`load(in:)`).
    /// A load in a tab's slot is asked about once (`ask`).
    private var loads: [ExtensionSidePanelSlot: Load] = [:]
    private var lastLoad = 0

    private struct Load: Equatable, Sendable {
        let number: Int
        var asked = false
    }

    public init() {}

    public subscript(slot: ExtensionSidePanelSlot) -> ExtensionSidePanelState? { panels[slot] }

    /// The load the page in `slot` is on, for the options question asked in it (`settle`); nil
    /// while the slot has no panel.
    public func load(in slot: ExtensionSidePanelSlot) -> Int? { loads[slot]?.number }

    /// The page in `slot` has loaded: the load to ask its chrome.sidePanel.getOptions({}) about
    /// (`settle`), once per load. A tab's slot is asked about every page it loads, the first and
    /// any other page of the panel there (setOptions with a new path, then open): the extension
    /// may have made that page its panel for every tab. Nil for the window's slot, whose panel
    /// stays where it is, for a slot with no panel, and for a load already asked about.
    public mutating func ask(_ slot: ExtensionSidePanelSlot) -> Int? {
        guard slot != .window, let load = loads[slot], !load.asked else { return nil }
        loads[slot]?.asked = true
        return load.number
    }

    /// The panel on screen while `tab` is in front, in a split with `panes` (its split's tabs): the
    /// tab's own, else another pane's, else the window's, else none. A pane's panel stays on screen
    /// while its split is in front, so a click from one pane to the other neither closes it nor
    /// opens it again (the panes gave it 360 pt and took them back each time).
    public func shownSlot(for tab: UUID?, split panes: [UUID] = []) -> ExtensionSidePanelSlot? {
        guard let tab else { return panels[.window] == nil ? nil : .window }
        for pane in [tab] + panes where panels[.tab(pane)] != nil { return .tab(pane) }
        return panels[.window] == nil ? nil : .window
    }

    /// Applies `request`, which is for `tab` (nil: no tab of the window, such as a Little Window's
    /// page) or came from the panel page in `page`. It acts on the panel that tab or page sees, as
    /// `change(from:)` decides. A new panel goes to its tab until the extension's options say it
    /// is the window's (`ask`, then `settle`), and so does another page of a tab's panel; one with
    /// no tab is the window's.
    /// So does another page of the window's panel asked for a tab: the extension may have set it
    /// for that tab alone. `panes` are the tab's split: its toolbar button toggles the panel on
    /// screen, which may be another pane's, while open and close with a tabId act on the tab's own
    /// panel, as Chrome's do.
    public mutating func apply(_ request: ExtensionSidePanelRequest, tab: UUID?, split panes: [UUID] = [],
                               from page: ExtensionSidePanelSlot? = nil) -> ExtensionSidePanelEdit {
        let seen = page ?? shownSlot(for: tab, split: request.kind == .toggle ? panes : [])
        let current = seen.flatMap { panels[$0] }
        switch request.change(from: current) {
        case .none:
            return .none
        case .hide:
            guard let seen else { return .none }
            panels[seen] = nil
            loads[seen] = nil
            return .hide(seen)
        case .show(let wanted):
            // Another page of the panel its extension has there stays in that slot, unless that is
            // the window's and the page is for a tab.
            let slot: ExtensionSidePanelSlot
            if let seen, let current, current.extensionID == wanted.extensionID, current.profile == wanted.profile,
               seen != .window || tab == nil {
                slot = seen
            } else {
                slot = tab.map(ExtensionSidePanelSlot.tab) ?? .window
            }
            panels[slot] = wanted
            lastLoad += 1
            loads[slot] = Load(number: lastLoad)
            return .show(slot, wanted)
        }
    }

    /// The page of the tab's panel in `slot` answered chrome.sidePanel.getOptions({}) (`options`,
    /// nil when the question failed), asked while it was on load `load`. A panel `isWindowWide`
    /// names moves to the window (`moveToWindow`). An answer from an earlier load changes nothing:
    /// the page has loaded another URL since, and a failed answer, as the old page going away
    /// under the question gives, would move the tab's panel to the window.
    public mutating func settle(_ slot: ExtensionSidePanelSlot, load: Int,
                                options: ExtensionSidePanelOptions?) -> ExtensionSidePanelSettling {
        guard slot != .window, let state = panels[slot], loads[slot]?.number == load else { return .stale }
        guard state.isWindowWide(options) else { return .tab }
        moveToWindow(from: slot)
        return .window
    }

    /// The panel in `slot` turned out to be its extension's panel for every tab: it moves to the
    /// window, in place of the window's panel, which is returned.
    @discardableResult
    public mutating func moveToWindow(from slot: ExtensionSidePanelSlot) -> ExtensionSidePanelState? {
        guard slot != .window, let moved = panels.removeValue(forKey: slot) else { return nil }
        let replaced = panels[.window]
        panels[.window] = moved
        loads[.window] = loads.removeValue(forKey: slot)
        return replaced
    }

    /// Takes the panel out of `slot` (its tab closed, or the window let go of its pages).
    @discardableResult
    public mutating func remove(_ slot: ExtensionSidePanelSlot) -> ExtensionSidePanelState? {
        loads[slot] = nil
        return panels.removeValue(forKey: slot)
    }

    /// The tabs with a panel of their own.
    public var tabs: [UUID] {
        panels.keys.compactMap { slot in
            guard case .tab(let id) = slot else { return nil }
            return id
        }
    }
}

/// What a request did to a window's panels.
public enum ExtensionSidePanelEdit: Equatable, Sendable {
    case none
    /// `slot` shows this: a new panel, or another page of the panel its extension has there.
    case show(ExtensionSidePanelSlot, ExtensionSidePanelState)
    case hide(ExtensionSidePanelSlot)
}

/// What a panel page's answer to its options question did (`ExtensionSidePanels.settle`).
public enum ExtensionSidePanelSettling: Equatable, Sendable {
    /// Nothing: the answer is from an earlier load of the page, or no tab's panel is in its slot.
    case stale
    /// The panel stays with its tab.
    case tab
    /// The panel moved to the window.
    case window
}

public enum ExtensionSidePanelChange: Equatable, Sendable {
    case none
    case show(ExtensionSidePanelState)
    case hide
}

/// The panel's width: Chrome's side panel starts at 320 pt and drags wider; Cra starts a little
/// wider (MetaMask's panel layout wants ~360) and always leaves the pages room.
public enum ExtensionSidePanelWidth {
    public static let initial: Double = 360
    public static let minimum: Double = 320
    public static let maximum: Double = 640
    /// A single page keeps at least this much beside the panel; a window narrower than panel +
    /// page does not show the panel (it comes back when the window is wide enough).
    public static let minimumPageWidth: Double = 400

    /// What the pages need beside the panel: one page its minimum, a split every pane its own
    /// minimum and the gaps between them (side by side), so the panel never squeezes a pane.
    public static func pageMinimum(panes: Int, paneMinimum: Double, gap: Double, sideBySide: Bool = true) -> Double {
        guard sideBySide, panes > 1 else { return minimumPageWidth }
        return max(minimumPageWidth, Double(panes) * paneMinimum + Double(panes - 1) * gap)
    }

    /// `width` within the limits, and narrow enough that `container` (the content area, gap
    /// included) keeps `pages` for the pages.
    public static func clamp(_ width: Double, container: Double, gap: Double, pages: Double = minimumPageWidth) -> Double {
        let room = container - gap - pages
        return max(minimum, min(width, maximum, room))
    }

    /// Whether the panel fits beside the pages at all.
    public static func fits(container: Double, gap: Double, pages: Double = minimumPageWidth) -> Bool {
        container - gap - pages >= minimum
    }
}

/// When an extension's side panel takes keyboard focus and when closing it gives focus back (#2350).
/// Chrome focuses the panel's contents when opened (crrev.com/c/7640468), and returns focus to the
/// page when a focused panel closes; switching tabs, re-navigating an already-open panel, or settling
/// a tab's panel to the window does not steal focus.
public enum ExtensionSidePanelFocus {
    /// Surfaces in or beside the window that already own keyboard focus.
    public struct Context: Equatable, Sendable {
        /// Another non-host window of Cra's (Settings, Little Window, command bar, find bar, another browser) is key.
        public var otherWindowIsKey: Bool
        /// One of Cra's own text fields in this window (sidebar rename, address bar) is first responder.
        public var ownFieldHasKeys: Bool
        /// The find bar drawn in this window holds first responder.
        public var findBarHasKeys: Bool
        /// A Peek drawn in this window currently holds focus.
        public var peekHasKeys: Bool

        public init(otherWindowIsKey: Bool = false, ownFieldHasKeys: Bool = false,
                    findBarHasKeys: Bool = false, peekHasKeys: Bool = false) {
            self.otherWindowIsKey = otherWindowIsKey
            self.ownFieldHasKeys = ownFieldHasKeys
            self.findBarHasKeys = findBarHasKeys
            self.peekHasKeys = peekHasKeys
        }

        public var isBlocked: Bool {
            otherWindowIsKey || ownFieldHasKeys || findBarHasKeys || peekHasKeys
        }
    }

    /// Whether opening a panel in `slot` moves keyboard focus to the side panel.
    public static func focusesOnShow(slot: ExtensionSidePanelSlot, shownSlot: ExtensionSidePanelSlot?,
                                     newPage: Bool, context: Context) -> Bool {
        newPage && slot == shownSlot && !context.isBlocked
    }

    /// Whether closing or hiding a side panel returns keyboard focus to the visible page.
    public static func returnsToPage(hadFocus: Bool, peekOpen: Bool, context: Context) -> Bool {
        hadFocus && !peekOpen && !context.isBlocked
    }
}
