import Foundation

/// What the link preview at the page's bottom left says about the link under the pointer, as in
/// Arc 1.17x (GitHub #689, the reporter's screenshots and recording of Arc): the address without
/// its scheme or a trailing slash ("adblock-tester.com/ad-blockers"), and while a key is held, what
/// a click will do: "Open <the whole address> in Peek" (⇧), "in Split View" (⌥), "in a new tab" (⌘),
/// "in a new tab and focus it" (⇧⌘, #1771) or "in a Little Window" (⌘⌥, Arc's "in Little Arc", #1771), the address
/// bright and the rest dim. What it names is what Cra does with that click where the link is (`Surface`, `click`).
public enum LinkPreview {
    public enum Click: Equatable, Sendable {
        case peek, splitView, newTab, littleWindow, newWindow
    }

    /// Where the link is: the same keys open a link elsewhere from a Peek or a Little Window than from a tab (#1771).
    public enum Surface: Equatable, Sendable {
        /// A tab of a browser window, each pane of a split too, a pinned tab and a favorite too: a ⇧⌘-click's tab in front
        /// is a tab there as well (PeekPage.clickAsksForTab), and a plain click's Peek the preview doesn't name.
        case tab
        /// A frame below the top one of a tab's page on Safari's engine: WebKitBrowser loads a click there that asks for no
        /// tab, split, Little Window or Peek in that frame. A ⇧-click asks for a Peek as in the top frame (#1771).
        case webKitFrame
        case peek
        case littleWindow
    }

    /// A tab's surface: `.webKitFrame` for a WebKit page's link in a frame below the top one (`inFrame`, FrameLinkHover).
    public static func surface(webKit: Bool, inFrame: Bool = false) -> Surface {
        webKit && inFrame ? .webKitFrame : .tab
    }

    /// The preview's text: `emphasis` shows bright between the dim `lead` and `trail`.
    public struct Text: Equatable, Sendable {
        public var lead: String
        public var emphasis: String
        public var trail: String

        public init(lead: String, emphasis: String, trail: String) {
            self.lead = lead
            self.emphasis = emphasis
            self.trail = trail
        }

        public var string: String { lead + emphasis + trail }
    }

    private static let relevant: KeyChord.Modifiers = [.shift, .control, .option, .command]

    /// `status`: what the page reports for the link (its address). `modifiers`: the keys held now
    /// (AppKit's flags). `peekOnShiftClick`: Settings ▸ Links' Shift-click Peek (incognito windows too, #907),
    /// which has no Peek. `optionShiftOpensTab`: Settings ▸ Links ▸ "⌥⇧-click opens tab in group" takes a ⌥⇧-click
    /// in this page (the switch is on and its tab is in a group, `GroupLinkClick`). `optionCommandOpensLittleWindow`: Settings ▸
    /// Links ▸ "⌥⌘-click opens a Little Window" takes a ⌘⌥-click in this page (LittleWindowTrigger; not incognito).
    /// `surface`: where the link is.
    public static func text(_ status: String, modifiers: UInt, surface: Surface = .tab, peekOnShiftClick: Bool,
                            optionShiftOpensTab: Bool = false, optionCommandOpensLittleWindow: Bool = false) -> Text {
        guard let click = click(status, modifiers: modifiers, surface: surface, peekOnShiftClick: peekOnShiftClick,
                                optionShiftOpensTab: optionShiftOpensTab,
                                optionCommandOpensLittleWindow: optionCommandOpensLittleWindow) else {
            return Text(lead: "", emphasis: "", trail: shortAddress(status))
        }
        // ⇧⌘-click opens the tab in front, and Arc says so (#1771); ⌘ alone and ⌥⇧'s group tab open it behind.
        let inFront = KeyChord.Modifiers(rawValue: modifiers).intersection(relevant).isSuperset(of: [.command, .shift])
        // One sentence each, the address in its slot, so a translation puts it where its grammar wants it (#2389).
        let link = L10nSlots.at(0)
        let sentence = switch click {
        case .peek: L10n.tr("Open \(link) in Peek")
        case .splitView: L10n.tr("Open \(link) in Split View")
        case .littleWindow: L10n.tr("Open \(link) in a Little Window")
        case .newWindow: L10n.tr("Open \(link) in a new window")
        case .newTab: inFront ? L10n.tr("Open \(link) in a new tab and focus it") : L10n.tr("Open \(link) in a new tab")
        }
        let (lead, trail) = L10nSlots.around(sentence)
        return Text(lead: lead, emphasis: fullAddress(status), trail: trail)
    }

    /// The whole address a held key names: as the page gave it, but a site's root without the slash Chromium adds
    /// ("https://fast.com", as Arc writes it, #1771).
    public static func fullAddress(_ status: String) -> String {
        guard isWebAddress(status), status.hasSuffix("/"), let url = URL(string: status), url.path == "/",
              url.query == nil, url.fragment == nil else { return status }
        return String(status.dropLast())
    }

    /// What a click on a link to `status` with these keys does in Cra where the link is, when it is one the preview
    /// names; nil shows the address alone. One line per surface and keys, each saying which code decides that click on
    /// Chromium's engine, so that a change to a click, or a word measured in Arc, changes one line (#1771). ⌃ makes any
    /// click a right-click. Web addresses only: a mail or script link opens in none.
    public static func click(_ status: String, modifiers: UInt, surface: Surface = .tab, peekOnShiftClick: Bool,
                             optionShiftOpensTab: Bool = false, optionCommandOpensLittleWindow: Bool = false) -> Click? {
        guard isWebAddress(status) else { return nil }
        let held = KeyChord.Modifiers(rawValue: modifiers).intersection(relevant)
        if held.contains(.control) { return nil }
        let shiftPeeks: Click? = peekOnShiftClick ? .peek : nil
        switch (surface, Keys(held)) {
        // A tab. A plain click loads in it; on a pinned tab or a favorite a link to another site peeks (PeekTrigger.opens),
        // which the preview doesn't name, as Arc 1.178's doesn't.
        case (.tab, .none): return nil
        case (.tab, .shift): return shiftPeeks                                              // PeekTrigger.opens
        case (.tab, .option): return .splitView                                             // LinkSplitClick, #298
        case (.tab, .command): return .newTab                                               // behind
        case (.tab, .shiftCommand): return .newTab                                          // in front, PeekPage.clickAsksForTab
        case (.tab, .optionShiftCommand): return .splitView                                 // LinkSplitClick, as ⌥
        case (.tab, .optionCommand):                                                        // LittleWindowTrigger
            return optionCommandOpensLittleWindow ? .littleWindow : .splitView
        case (.tab, .optionShift):                                                          // GroupLinkClick, else ⇧
            return optionShiftOpensTab ? .newTab : shiftPeeks
        // A frame of a WebKit page, in WebKitBrowser's order: a Little Window, a split, a tab, a Peek or the group's tab as
        // from the top frame, else the frame loads it.
        case (.webKitFrame, .none): return nil                                              // PeekTrigger.webKitAsks
        case (.webKitFrame, .shift): return shiftPeeks                                      // PeekTrigger.webKitAsks, opens
        case (.webKitFrame, .optionShift):                                                  // GroupLinkClick, else ⇧
            return optionShiftOpensTab ? .newTab : shiftPeeks
        case (.webKitFrame, .option): return .splitView                                     // opensSplit
        case (.webKitFrame, .optionCommand):                                                // opensLittleWindow, opensSplit
            return optionCommandOpensLittleWindow ? .littleWindow : .splitView
        case (.webKitFrame, .command): return .newTab                                       // behind, openLinkTab
        case (.webKitFrame, .shiftCommand): return .newTab                                  // in front, openLinkTab
        case (.webKitFrame, .optionShiftCommand): return .splitView                         // opensSplit, as ⌥
        // A Peek. ⇧ and ⌥⇧ (Chromium's new window) open a new window, ⌥ and ⌥⇧⌘ Split View with the tab under the Peek,
        // ⌥⌘ a Little Window under its switch, as in Arc 1.178 (WindowLinkClick).
        case (.peek, .none): return nil
        case (.peek, .shift), (.peek, .optionShift): return .newWindow                     // WindowLinkClick
        case (.peek, .option), (.peek, .optionShiftCommand): return .splitView             // WindowLinkClick
        case (.peek, .optionCommand):                                                      // WindowLinkClick
            return optionCommandOpensLittleWindow ? .littleWindow : .splitView
        case (.peek, .command): return .newTab                                             // behind, openTabFromPeek
        case (.peek, .shiftCommand): return .newTab                                        // in front, PeekTrigger.leavesPeek
        // A Little Window, as in Arc 1.178 (WindowLinkClick): ⇧ and ⌥⇧ open a new window, ⌥⌘ a second Little Window
        // under its switch; the rest loads in it (a tab in front, LittleWindowLinks; a tab behind, WindowLinkClick.tabBehind).
        case (.littleWindow, .none), (.littleWindow, .shiftCommand), (.littleWindow, .optionShiftCommand): return nil
        case (.littleWindow, .shift), (.littleWindow, .optionShift): return .newWindow     // WindowLinkClick
        case (.littleWindow, .option), (.littleWindow, .command): return nil               // WindowLinkClick: loads in it
        case (.littleWindow, .optionCommand):                                               // WindowLinkClick
            return optionCommandOpensLittleWindow ? .littleWindow : nil
        }
    }

    /// The keys of a click, ⌃ aside.
    private enum Keys {
        case none, shift, option, command, optionShift, shiftCommand, optionCommand, optionShiftCommand

        init(_ held: KeyChord.Modifiers) {
            switch (held.contains(.option), held.contains(.shift), held.contains(.command)) {
            case (false, false, false): self = .none
            case (false, true, false): self = .shift
            case (true, false, false): self = .option
            case (false, false, true): self = .command
            case (true, true, false): self = .optionShift
            case (false, true, true): self = .shiftCommand
            case (true, false, true): self = .optionCommand
            case (true, true, true): self = .optionShiftCommand
            }
        }
    }

    /// A web address without "https://" or "http://" and without the slash ending its path; anything
    /// else as it is.
    public static func shortAddress(_ status: String) -> String {
        guard isWebAddress(status), let colon = status.range(of: "://") else { return status }
        var rest = String(status[colon.upperBound...])
        if rest.hasSuffix("/"), !rest.contains("?"), !rest.contains("#") { rest.removeLast() }
        return rest
    }

    /// The capsule's fill, as Arc 1.177 draws it (measured live 16 Dec 2026, #1771): opaque, the space
    /// colour's hue and saturation at HSL lightness 0.065, the same over a white and a dark page and in
    /// either appearance. A yellow space (#F7D459) came out (33, 26, 0); a colourless space #121212, as
    /// on the reporter's capture. Before #1771 Cra drew it black. The rim stays white at 20 % over it.
    public static func fill(themeColor hex: String?) -> RGB {
        let neutral = RGB(18.0 / 255, 18.0 / 255, 18.0 / 255)
        guard let c = HexColor.components(hex ?? "") else { return neutral }
        let (h, s, _) = SpaceTheme.hsl(RGB(c.r, c.g, c.b))
        guard s > 0.02 else { return neutral }
        let l = 0.065, chroma = (1 - abs(2 * l - 1)) * s, m = l - chroma / 2
        let o = SpaceTheme.rgb(h: h, s: 1, v: 1)
        return RGB(m + o.0 * chroma, m + o.1 * chroma, m + o.2 * chroma)
    }

    /// How long the pointer stays on one link before the preview grows to show the whole address, which it cuts in the
    /// middle until then (`StatusBubbleStrip.maxWidth`). Arc 1.177 (17 Dec 2026, a 120 fps recording): a capsule ~400 pt
    /// wide with a long download link's address cut in the middle turned ~597 pt wide with the whole address 0.94 s
    /// after it showed, at once, with no animation. One sample, rounded to a second.
    public static let expandDelay: TimeInterval = 1.0

    /// A site's address, http or https with a host: what the preview names, and the only link a frame's ⇧-click on Safari's
    /// engine asks a Peek for (PeekTrigger.webKitAsks).
    static func isWebAddress(_ status: String) -> Bool {
        guard let url = URL(string: status), let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else { return false }
        return scheme == "http" || scheme == "https"
    }
}

/// Whether the link preview shows the whole address (`LinkPreview.expandDelay`): once the pointer has stayed on one link
/// that long, and only an address the preview cuts short; one that fits stays as it is, its strip as narrow. Another
/// link cuts the address short again and starts the wait over; the same link reported again changes nothing. Off the
/// links the wait ends, but the preview stays as it is while it waits to go and fades out (LinkPreviewFade, #1811), so a
/// whole address doesn't shrink as it fades; back on that link in time, it is still whole. Once gone, it starts over.
public struct LinkPreviewExpansion: Equatable, Sendable {
    public private(set) var link = ""
    public private(set) var expanded = false
    /// A wait for `link` is running: the pointer has been on it since, the address cut short.
    public private(set) var waiting = false

    public init() {}

    /// The page reported the link under the pointer, "" for none. Returns whether a wait for expanding starts.
    public mutating func linkChanged(to new: String) -> Bool {
        guard !new.isEmpty else {
            waiting = false
            return false
        }
        if new != link {
            link = new
            expanded = false
        }
        waiting = !expanded
        return waiting
    }

    /// The preview has gone off screen: the next link shows cut short first, the same one too.
    public mutating func gone() {
        link = ""
        expanded = false
        waiting = false
    }

    /// The wait that started for `waited` ended: whether the preview grows now, which it does only while the pointer is
    /// still on that link and the preview `cut` its text short.
    public mutating func waitEnded(for waited: String, cut: Bool) -> Bool {
        guard waiting, waited == link else { return false }
        waiting = false
        guard cut else { return false }
        expanded = true
        return true
    }
}
