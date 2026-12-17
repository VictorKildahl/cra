import Foundation

/// What the link preview at the page's bottom left says about the link under the pointer, as in
/// Arc 1.17x (GitHub #689, the reporter's screenshots and recording of Arc): the address without
/// its scheme or a trailing slash ("adblock-tester.com/ad-blockers"), and while a key is held, what
/// a click will do: "Open <the whole address> in Peek" (⇧), "in Split View" (⌥), "in a new tab" (⌘),
/// "in a new tab and focus it" (⇧⌘, #1771) or "in a Little Window" (⌘⌥, Arc's "in Little Arc", #1771), the address
/// bright and the rest dim. What it names is what Cra does with that click where the link is (`Surface`, `click`).
public enum LinkPreview {
    public enum Click: Equatable, Sendable {
        case peek, splitView, newTab, littleWindow
    }

    /// Where the link is: the same keys open a link elsewhere from a Peek or a Little Window than from a tab (#1771).
    public enum Surface: Equatable, Sendable {
        /// A tab of a browser window, each pane of a split too.
        case tab
        /// A tab whose links to other sites open in a Peek: a pinned tab or a favorite, or every tab with "Peek in every
        /// tab" (`surface(pinned:webKit:settings:)`).
        case peekingTab
        /// A frame below the top one of a tab's page on Safari's engine: WebKitBrowser loads a click there that asks for no
        /// tab, split or Little Window in that frame, a ⇧-click's too.
        case webKitFrame
        case peek
        case littleWindow
    }

    /// A tab's surface: `.peekingTab` where Settings ▸ Links peeks its links to other sites (a pinned tab or a favorite, or
    /// every tab with "Peek in every tab", PeekTrigger.opens) and Chromium makes its new tabs, so one asked for in front
    /// peeks too (PeekPage.engineMakes, PeekTrigger.popUpPeeks), a ⇧⌘-clicked link's included. A WebKit page opens that
    /// tab itself; `.webKitFrame` for its link in a frame below the top one (`inFrame`, FrameLinkHover).
    public static func surface(pinned: Bool, webKit: Bool, inFrame: Bool = false, settings: AppSettings) -> Surface {
        if webKit { return inFrame ? .webKitFrame : .tab }
        return settings.peekLinksToOtherSites && (settings.peekInEveryTab || pinned) ? .peekingTab : .tab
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
        let trail = switch click {
        case .peek: " in Peek"
        case .splitView: " in Split View"
        case .littleWindow: " in a Little Window"
        case .newTab: inFront ? " in a new tab and focus it" : " in a new tab"
        }
        return Text(lead: "Open ", emphasis: fullAddress(status), trail: trail)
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
        // A tab. A plain click loads in it; on a tab whose links peek a link to another site peeks (PeekTrigger.opens),
        // which the preview doesn't name: Arc's on a pinned tab isn't measured.
        case (.tab, .none), (.peekingTab, .none): return nil
        case (.tab, .shift), (.peekingTab, .shift): return shiftPeeks                       // PeekTrigger.opens
        case (.tab, .option), (.peekingTab, .option): return .splitView                     // LinkSplitClick, #298
        case (.tab, .command), (.peekingTab, .command): return .newTab                      // behind
        case (.tab, .shiftCommand): return .newTab                                          // in front
        case (.peekingTab, .shiftCommand): return .peek                                     // PeekTrigger.popUpPeeks
        case (.tab, .optionShiftCommand), (.peekingTab, .optionShiftCommand): return .splitView // LinkSplitClick, as ⌥
        case (.tab, .optionCommand), (.peekingTab, .optionCommand):                         // LittleWindowTrigger
            return optionCommandOpensLittleWindow ? .littleWindow : .splitView
        case (.tab, .optionShift), (.peekingTab, .optionShift):                             // GroupLinkClick, else ⇧
            return optionShiftOpensTab ? .newTab : shiftPeeks
        // A frame of a WebKit page, in WebKitBrowser's order: a Little Window, a split, a tab, else the frame loads it.
        case (.webKitFrame, .none), (.webKitFrame, .shift), (.webKitFrame, .optionShift): return nil // main-frame check
        case (.webKitFrame, .option): return .splitView                                     // opensSplit
        case (.webKitFrame, .optionCommand):                                                // opensLittleWindow, opensSplit
            return optionCommandOpensLittleWindow ? .littleWindow : .splitView
        case (.webKitFrame, .command): return .newTab                                       // behind, openLinkTab
        case (.webKitFrame, .shiftCommand): return .newTab                                  // in front, openLinkTab
        case (.webKitFrame, .optionShiftCommand): return .splitView                         // opensSplit, as ⌥
        // A Peek: ⇧ (Chromium's new window) loads in the Peek (LittleWindowController's opensPeekForURL).
        case (.peek, .none), (.peek, .shift), (.peek, .optionShift): return nil
        case (.peek, .option): return nil                                                  // Chromium's download: no split
        case (.peek, .optionCommand): return nil                                           // no hook of a Peek takes it
        case (.peek, .command): return .newTab                                             // behind, openTabFromPeek
        case (.peek, .shiftCommand), (.peek, .optionShiftCommand): return .newTab          // in front, PeekTrigger.leavesPeek
        // A Little Window: what asks for a new window or a tab in front loads in it (LittleWindowLinks.loadsInWindow).
        case (.littleWindow, .none), (.littleWindow, .shift), (.littleWindow, .optionShift),
             (.littleWindow, .shiftCommand), (.littleWindow, .optionShiftCommand): return nil
        case (.littleWindow, .option): return nil                                          // Chromium's download: no split
        case (.littleWindow, .optionCommand): return nil                                   // no hook of a Little Window takes it
        case (.littleWindow, .command): return .littleWindow                               // another one behind, popupHostForURL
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

    private static func isWebAddress(_ status: String) -> Bool {
        guard let url = URL(string: status), let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else { return false }
        return scheme == "http" || scheme == "https"
    }
}
