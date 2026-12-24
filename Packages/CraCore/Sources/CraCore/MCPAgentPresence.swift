import Foundation
import CoreGraphics

/// What Cra shows while an MCP agent works in a tab ("the cursor is the face", 17 Nov 2026): a
/// little face marks the tab's sidebar row or its favorite's tile, Cra's toast leads with it and
/// says what the agent does, and, only while the user is on that tab, the face is the agent's
/// cursor and glides to what it clicks, so a page never changes without the user seeing what was
/// clicked. These are the decisions; the app draws them.
public enum MCPAgentPresence {
    /// How long the agent stays on screen after its last step: the pill, the cursor over a watched
    /// tab and the face on its tab's row (Settings ▸ AI ▸ Agents, discussion #862). Agents
    /// often think 5–15 s between steps, and a pill or cursor that went in each pause came back on
    /// the next step, over and over. The three go together, so the cursor never vanishes while
    /// the tab's face says the agent is still there (18 Nov 2026).
    public enum Linger: Int, CaseIterable, Sendable {
        case five = 5, ten = 10, thirty = 30, minute = 60

        public static let standard: Linger = .ten
        public var seconds: TimeInterval { TimeInterval(rawValue) }
        public var title: String { self == .minute ? L10n.tr("1 minute") : L10n.tr("\(rawValue) seconds") }
        /// A saved number of seconds, or the standard when it is missing or not one of the choices.
        public init(saved: Int?) { self = saved.flatMap(Linger.init(rawValue:)) ?? .standard }
    }

    /// A favorite's tile wears the face while an agent works in its tab, or in any pane of a split favorite: a
    /// favorite has a tile where a pinned or Today tab has a row.
    public static func tileShowsFace(panes: [UUID], working: Set<UUID>) -> Bool {
        panes.contains(where: working.contains)
    }

    /// The face on a tile is 11 pt, where a row's is 16: Arc's 47 pt tile has 15.5 pt beside its 16 pt icon, so
    /// the row's face would not fit between the icon and the tile's edge.
    public static let tileFaceSide: CGFloat = 11
    public static let tileFaceInset: CGFloat = 4

    /// The smallest the face gets on a split tile with no room for it beside its icons.
    public static let tileFaceMinimum: CGFloat = 8

    /// Where the face sits on a tile of `size` (y down, as the tile lays out), a point clear of the tile's `icons`
    /// (FavoriteTileCells.iconFrames: one, or one per pane of a split favorite):
    /// - 4 pt in from its bottom right corner, away from the marks at the top right (the unread dot, Live Calendar's
    ///   countdown, a Peek's badge). On every one-icon tile of Arc's grid it stays clear of the icon and inside the
    ///   open tile's rim. Arc's unread badge (FavoriteBadge) shares the corner and makes way while the face shows.
    /// - A split's right pane's icon can reach that corner on a tile shorter than 47 pt (a lower Tab height). Then
    ///   between two icons side by side, over the cut, nearest the corner first;
    /// - else smaller in the corner, down to `tileFaceMinimum`;
    /// - else in the corner as it is, over the icon's corner, as a Peek's badge sits on the small tiles of "Fit more
    ///   in a narrow sidebar" (32 pt), where the one-icon tile also has no room. Two panes side by side reach that only
    ///   on tiles under 56 pt wide (four to a row) at a lower Tab height.
    public static func tileFaceFrame(tile size: CGSize, icons: [CGRect] = []) -> CGRect {
        func corner(_ side: CGFloat) -> CGRect {
            CGRect(x: size.width - tileFaceInset - side, y: size.height - tileFaceInset - side, width: side, height: side)
        }
        func clear(_ face: CGRect) -> Bool { icons.allSatisfy { !face.intersects($0.insetBy(dx: -1, dy: -1)) } }
        let full = corner(tileFaceSide)
        if clear(full) { return full }
        let row = icons.sorted { $0.minX < $1.minX }
        for (a, b) in zip(row, row.dropFirst()).reversed() {
            let face = CGRect(x: ((a.maxX + b.minX - tileFaceSide) / 2).rounded(.down), y: full.minY,
                              width: tileFaceSide, height: tileFaceSide)
            if clear(face) { return face }
        }
        for side in stride(from: tileFaceSide - 1, through: tileFaceMinimum, by: -1) where clear(corner(side)) {
            return corner(side)
        }
        return full
    }

    /// How the pill looks while an agent acts, with Settings ▸ AI ▸ Agents ▸ "Show the pill only on pages the agent works in"
    /// off (discussion #579). In the tab the user is looking at, the whole pill: what the agent does, each step, and
    /// Take Over. In a tab out of sight, only the agent's face, still, where the pill would be: an agent that works in
    /// the background for minutes doesn't move words over the page the user reads. A click on the face opens the whole
    /// pill until it goes or the user goes to another tab; ⌘. takes over either way.
    public enum PillLook: Sendable, Equatable {
        case full, face
    }

    public static func pillLook(tabWatched: Bool, opened: Bool) -> PillLook {
        tabWatched || opened ? .full : .face
    }

    /// The pill's look when its window shows other tabs (`shown`) than at its last look (`before`),
    /// or nil when the same tabs are in front. It follows the user at once rather than at the
    /// agent's next step: the whole pill when the agent's tab comes to the front, the face when
    /// the user goes to another tab, so the agent's words about one site never sit over another.
    /// A pill opened from the face goes back to the face too: the click opened it over the page
    /// the user has left.
    public static func pillLook(shown: [UUID], before: [UUID], tabWatched: Bool) -> PillLook? {
        Set(shown) == Set(before) ? nil : pillLook(tabWatched: tabWatched, opened: false)
    }

    /// The agents' steps in one window's tabs, and the step its one pill shows: its agent, its
    /// words and its Take Over. The look follows the tabs in front, not the last step. While a tab
    /// an agent acts in is in front, the pill is whole with that tab's latest step, and a step in
    /// a tab out of sight, of the same agent or another, changes nothing over it. Chosen at each
    /// step alone, the pill of an agent that works in two tabs by turns, or of two agents in one
    /// window, grew and shrank at each turn, and changed its agent, over the page the user reads.
    /// The words stay those of the tab in front: they name what the agent clicks there, by the
    /// page's own words, and the cursor there moves with them. With no agent's tab in front, the
    /// pill is the face of the latest step, as before. A tab counts as an agent's while its latest
    /// step is within the linger, as its row's face does. `Words` is what the app shows for a step.
    public struct PillTabs<Words> {
        public struct Step {
            public let session: UUID
            /// nil for a step with no tab of the window, which is never in front.
            public let tab: UUID?
            public let at: Date
            public let words: Words

            public init(session: UUID, tab: UUID?, at: Date, words: Words) {
                self.session = session
                self.tab = tab
                self.at = at
                self.words = words
            }
        }

        /// The step the pill shows.
        public private(set) var shown: Step?
        /// Each tab's latest step within the linger.
        private var latest: [UUID: Step] = [:]

        public init() {}

        /// A step that shows the pill (a read never does), with `watched` the window's tabs the
        /// user sees: its look when the pill shows it, with its agent and words, or nil when the
        /// pill keeps the step it shows, whole over an agent's tab in front.
        public mutating func step(_ step: Step, watched: Set<UUID>, linger: TimeInterval) -> PillLook? {
            latest = latest.filter { step.at.timeIntervalSince($0.value.at) < linger }
            if let tab = step.tab { latest[tab] = step }
            let inFront = step.tab.map(watched.contains) == true
            if !inFront, let shown, Self.inFront(shown, watched: watched, at: step.at, linger: linger) { return nil }
            shown = step
            return inFront ? .full : .face
        }

        /// The window shows other tabs (`tabs`) than at the pill's last look (`before`), at `now`:
        /// the look, and the step the pill shows from now on when that is another one (the latest
        /// step in an agent's tab now in front, with its words and agent), or nil when the same
        /// tabs are in front. With no agent's tab in front, the face keeps the step it shows.
        public mutating func follow(shown tabs: [UUID], before: [UUID], watched: Set<UUID>, at now: Date,
                                    linger: TimeInterval) -> (look: PillLook, newStep: Step?)? {
            let kept = shown.map { Self.inFront($0, watched: watched, at: now, linger: linger) } == true
            let front = kept ? shown : latest.values.filter { Self.inFront($0, watched: watched, at: now, linger: linger) }
                .max { $0.at < $1.at }
            guard let look = MCPAgentPresence.pillLook(shown: tabs, before: before, tabWatched: front != nil) else { return nil }
            guard !kept, let front else { return (look, nil) }
            shown = front
            return (look, front)
        }

        /// The step's tab is in front, and the step is within the linger.
        static func inFront(_ step: Step, watched: Set<UUID>, at now: Date, linger: TimeInterval) -> Bool {
            step.tab.map(watched.contains) == true && now.timeIntervalSince(step.at) < linger
        }

        /// Drops all recorded steps for `session` when that session is explicitly stopped.
        public mutating func clear(session: UUID) {
            latest = latest.filter { $0.value.session != session }
            if shown?.session == session { shown = nil }
        }

        /// Drops recorded steps for closed or profile-revoked `removedTabs`.
        public mutating func removeTabs(_ removedTabs: Set<UUID>) {
            latest = latest.filter { !removedTabs.contains($0.key) }
            if let tab = shown?.tab, removedTabs.contains(tab) { shown = nil }
        }
    }
    /// With the setting on (Discussion #1123, in place of #579's face over every other tab): each tab an agent
    /// works in has a pill of its own, with that tab's last step and Take Over, as wide as its words; it is drawn over
    /// that tab's page (its pane in a split) only while the tab is on screen, and lingers out of sight with its words
    /// until its time is up. A page the agent doesn't work in shows nothing: no pill, no face, no Take Over, so nothing
    /// over a page the user reads (their bank, say) suggests an agent is in it. The tab's sidebar row, or favorite
    /// tile, keeps the agent's face meanwhile. A step that names no tab has no page, so it shows no pill.
    ///
    /// The agent tabs whose pill is drawn, in `pills`' order: those on screen (`watched`), and no other.
    public static func drawnPills(_ pills: [UUID], watched: (UUID) -> Bool) -> [UUID] {
        pills.filter(watched)
    }

    /// The agent tab ⌘. (Stop Loading) takes over: the tab with the keys (`focused`), when its pill is drawn. Anywhere
    /// else, nil: ⌘. stops that page loading, as it does with no agent, on a page the agent doesn't work in too.
    public static func takeOverTab(focused: UUID?, drawn: [UUID]) -> UUID? {
        focused.flatMap { drawn.contains($0) ? $0 : nil }
    }

    /// The longest a watched page takes to scroll smoothly to an agent's target before it jumps
    /// the rest of the way, so a page that never settles can't hold the agent up.
    public static let revealLimit: TimeInterval = 1.2
    /// A watched pointer rests on its target this long before it presses, so the user sees what
    /// is about to be clicked.
    public static let dwell: TimeInterval = 0.15
    /// A step's words stay in the pill at least this long. An agent can take several steps within
    /// a few milliseconds (a script, then a click): words that come sooner wait, only the latest
    /// waiting ones show, and the pill never starts a new slide before the last has landed.
    public static let pillHold: TimeInterval = 0.7

    /// How long new words wait when the pill's words have shown for `shownFor` seconds.
    public static func pillWait(shownFor: TimeInterval) -> TimeInterval { max(0, pillHold - max(0, shownFor)) }

    /// The pill's words and the hold between them (`pillHold`): what the pill says, and the latest
    /// newer words, waiting for those to have shown long enough. `now` is the app's media clock;
    /// the app's timer shows what `due` returns.
    public struct PillWords: Sendable, Equatable {
        /// The words on the pill, empty while it isn't up.
        public private(set) var text = ""
        /// Words that show when the hold is over.
        public private(set) var waiting: String?
        private var shownAt: TimeInterval = 0

        public init() {}

        /// The pill comes up with `words`.
        public init(_ words: String, at now: TimeInterval) {
            text = words
            shownAt = now
        }

        /// A step the pill shows says `words`: nil when the pill says them already, else the
        /// seconds until they show, 0 when they are `text` from now on. Words that waited before
        /// never show.
        public mutating func step(_ words: String, at now: TimeInterval) -> TimeInterval? {
            waiting = nil
            guard words != text else { return nil }
            let wait = MCPAgentPresence.pillWait(shownFor: now - shownAt)
            if wait == 0 { show(words, at: now) } else { waiting = words }
            return wait
        }

        /// The hold is over: the waiting words, `text` from now on, or nil when none wait.
        public mutating func due(at now: TimeInterval) -> String? {
            guard let words = waiting else { return nil }
            waiting = nil
            show(words, at: now)
            return words
        }

        /// Another tab came to the front with its own step (PillTabs.follow): its words show at
        /// once, true when they change the pill. Words that waited for the hold never show, also
        /// when the new step says what the pill says: they were a step in the tab the user left,
        /// and an agent that clicks on one site in two tabs says the same in both.
        public mutating func follow(_ words: String, at now: TimeInterval) -> Bool {
            waiting = nil
            guard words != text else { return false }
            show(words, at: now)
            return true
        }

        /// The same, as `step` answers: nil when the pill says the words already, else the seconds until they show.
        /// When the agent's own step brought the tab to the front (`byAgent`: it closed the tab in front, or showed
        /// or opened another), its words wait for the hold as a step's do. The user went nowhere, and at once they
        /// came a few milliseconds after the words of that step: two slides within the hold (Tests/mcp_agent.py).
        public mutating func follow(_ words: String, at now: TimeInterval, byAgent: Bool) -> TimeInterval? {
            byAgent ? step(words, at: now) : (follow(words, at: now) ? 0 : nil)
        }

        private mutating func show(_ words: String, at now: TimeInterval) {
            text = words
            shownAt = now
        }
    }

    /// The longest quoted page text in the toast (a ref's accessible name is the page's own words).
    public static let targetLimit = 32

    /// The toast's text for a call. `target` is the accessible name of the element it acts on,
    /// when the agent named one by ref; `site` is the tab's host.
    public static func activity(agent: String, tool: String, arguments: [String: Any], target: String?, site: String?) -> String {
        let quoted = target.flatMap(quote)
        let on = site.map { " on \($0)" } ?? ""
        let what: String
        switch tool {
        case "page_click":
            what = quoted.map { "is clicking \($0)" } ?? "is clicking\(on)"
        case "page_hover":
            what = quoted.map { "is pointing at \($0)" } ?? "is moving the pointer\(on)"
        case "page_type", "page_fill":
            what = quoted.map { "is typing in \($0)" } ?? "is typing\(on)"
        case "page_press":
            what = (arguments["key"] as? String).flatMap { keys($0, modifiers: arguments["modifiers"] as? String) }.map { "is pressing \($0)" }
                ?? "is pressing a key"
        case "page_select":
            what = quoted.map { "is choosing in \($0)" } ?? "is choosing an option\(on)"
        case "page_scroll":
            what = site.map { "is scrolling \($0)" } ?? "is scrolling"
        case "page_drag":
            what = quoted.map { "is dragging \($0)" } ?? "is dragging\(on)"
        case "page_upload":
            what = site.map { "is uploading a file to \($0)" } ?? "is uploading a file"
        case "page_navigate", "tab_open":
            let host = (arguments["url"] as? String).flatMap(Self.site)
            what = host.map { "is opening \($0)" } ?? "is opening a page"
        case "page_history":
            switch arguments["action"] as? String {
            case "back": what = "is going back"
            case "forward": what = "is going forward"
            default: what = site.map { "is reloading \($0)" } ?? "is reloading the page"
            }
        case "tab_close": what = "is closing a tab"
        case "page_viewport":
            what = (arguments["reset"] as? Bool == true ? "is resetting the viewport" : "is adjusting the viewport") + on
        case "page_evaluate": what = site.map { "is running a script on \($0)" } ?? "is running a script"
        case "page_mock":
            switch arguments["action"] as? String {
            case "list": what = "is checking mocks\(on)"
            case "clear": what = "is clearing mocks\(on)"
            default: what = "is mocking requests\(on)"
            }
        case "browser_headers":
            switch arguments["action"] as? String {
            case "list": what = "is checking browser header rules"
            case "clear": what = "is clearing browser header rules"
            default: what = "is modifying browser HTTP headers"
            }
        case "page_download": what = site.map { "is downloading from \($0)" } ?? "is downloading a file"
        case "site_notes":
            let forHost = site.map { " for \($0)" } ?? ""
            what = arguments["action"] as? String == "delete" ? "is clearing notes\(forHost)" : "is saving notes\(forHost)"
        case "download_cancel": what = "is cancelling a download"
        case "page_pdf": what = site.map { "is saving \($0) as a PDF" } ?? "is saving a PDF"
        default: what = "is using Cra"
        }
        return "\(agent) \(what)"
    }

    /// A key as the Mac writes it: ⌃⌥⇧⌘ before the key, a letter in capitals (⌘K, ⇧Tab, Enter).
    static func keys(_ key: String, modifiers: String?) -> String? {
        guard !key.isEmpty, key.count <= 12, !key.contains(where: { $0.isNewline }) else { return nil }
        let names = Set((modifiers ?? "").split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let glyphs = [("control", "⌃"), ("alt", "⌥"), ("shift", "⇧"), ("meta", "⌘")].filter { names.contains($0.0) }.map(\.1).joined()
        return glyphs + (key.count == 1 ? key.uppercased() : key)
    }

    /// ⌘. takes over from an agent while its pill is up: the period key (ANSI key code 47, which
    /// types "." on Danish and US layouts alike) or whichever key types "." with ⌘ alone. ⇧⌘. and
    /// the rest are left to their own shortcuts.
    public static func isTakeOverKey(keyCode: UInt16, characters: String?, command: Bool, shift: Bool, option: Bool, control: Bool) -> Bool {
        command && !shift && !option && !control && (keyCode == 47 || characters == ".")
    }

    /// A host without its `www.`, for the toast (nil for anything that isn't a web address).
    public static func site(_ url: String) -> String? {
        guard let components = URLComponents(string: url), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https", var host = components.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// Page text in Cra's toast: one line, in quotes, cut at `targetLimit`; nil when nothing is left.
    static func quote(_ text: String) -> String? {
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value) }
        let words = String(String.UnicodeScalarView(line)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let cut = words.count > targetLimit ? String(words.prefix(targetLimit - 1)).trimmingCharacters(in: .whitespaces) + "…" : words
        return "“\(cut)”"
    }

    /// The pointer's way to a target while the user watches the tab: long enough to follow with the
    /// eye (0.3 s across a button, 0.6 s across the page), against the 0.06–0.24 s an unwatched
    /// pointer takes. A target where the pointer already is needs no glide.
    public static func watchedGlide(from start: CGPoint, to end: CGPoint, variation: Double) -> [MCPInputPlan.Move] {
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard distance >= 2 else { return [MCPInputPlan.Move(point: end, delay: 0)] }
        return MCPInputPlan.movement(from: start, to: end, variation: variation, duration: glideDuration(distance: distance))
    }

    public static func glideDuration(distance: Double) -> Double { min(0.6, max(0.3, 0.22 + distance / 2200)) }

    /// Which way the page has to scroll to bring an element into view (x right, y down, pointing
    /// at the element), or nil when it is already all in view and the page stays still. While the
    /// user watches, that scroll is a smooth one they can follow, the cursor looking along it,
    /// instead of a jump that leaves them on a different part of the page (18 Nov 2026).
    public static func revealDirection(element: CGRect, viewport: CGSize) -> CGVector? {
        guard viewport.width > 0, viewport.height > 0, element.width > 0 || element.height > 0 else { return nil }
        let view = CGRect(origin: .zero, size: viewport)
        // A box larger than the view counts as in view when it fills it along that axis.
        let inX = element.minX >= view.minX - 0.5 && element.maxX <= view.maxX + 0.5 || element.width > view.width && element.minX <= 0 && element.maxX >= view.maxX
        let inY = element.minY >= view.minY - 0.5 && element.maxY <= view.maxY + 0.5 || element.height > view.height && element.minY <= 0 && element.maxY >= view.maxY
        if inX && inY { return nil }
        return CGVector(dx: inX ? 0 : element.midX - view.midX, dy: inY ? 0 : element.midY - view.midY)
    }

    /// A page_scroll's wheel notches of about 40 px. Unwatched: at most 8, sent at once (a few-pixel
    /// scroll is one whole notch, not fractions Chromium drops). Watched: up to 16, spread over
    /// 0.25–0.6 s, so the page moves under the cursor at a pace the eye can follow.
    public static func wheel(dx: Int, dy: Int, watched: Bool) -> (steps: Int, gap: TimeInterval) {
        let distance = max(abs(dx), abs(dy))
        guard watched else { return (max(1, min(8, distance / 40)), 0) }
        let steps = max(1, min(16, distance / 40))
        return (steps, min(0.6, max(0.25, 0.2 + Double(distance) / 4000)) / Double(steps))
    }

    /// Where the face's eyes look, as an offset of at most `reach` from their rest: along the way
    /// the face travels (y down, as on the page), straight ahead when it stands still.
    public static func gaze(dx: Double, dy: Double, reach: Double) -> CGVector {
        let length = hypot(dx, dy)
        guard length >= 0.5, reach > 0 else { return CGVector(dx: 0, dy: 0) }
        return CGVector(dx: dx / length * reach, dy: dy / length * reach)
    }

    /// A soft glow from the four edges of the page an agent controls, in Dia's gradient (Settings ▸ AI ▸ Agents ▸
    /// Glow on the page an agent controls, off by default), as Comet, Claude in Chrome and Chrome mark the page
    /// their agent drives. It comes and goes with the pill, brightens a little at each step and stays still
    /// between steps, so it adds no motion while the agent thinks (the complaint of discussion #579).
    public enum PageGlow {
        /// How far in from each edge it reaches: a thin edge (Victor picked "subtle", 3 Dec 2026, from captures of
        /// four depths in the running app).
        public static let depth: CGFloat = 16
        /// Its strength across that depth: (points in from the edge, alpha). A soft fall: bright at the edge, a
        /// long faint tail, so the edge reads without a line.
        public static let falloff: [(inset: CGFloat, alpha: Double)] = [(0, 0.8), (4, 0.5), (9.6, 0.18), (16, 0)]
        /// Dia's own default theme gradient (Dia 1.59.0's asset catalog, Themes/Default/Background/Gradient
        /// Stop1–6), clockwise round the page from `startAngle`: white, cream, peach, mauve, violet, blue (sRGB).
        public static let colours: [(red: Double, green: Double, blue: Double)] = [
            (1, 1, 1), (1, 0xFA / 255.0, 0xDE / 255.0), (0xF0 / 255.0, 0xA7 / 255.0, 0x75 / 255.0),
            (0xA8 / 255.0, 0x69 / 255.0, 0xA3 / 255.0), (0x86 / 255.0, 0x5F / 255.0, 0xEF / 255.0),
            (0x41 / 255.0, 0x60 / 255.0, 1),
        ]
        /// Where the gradient starts, in degrees clockwise from the top: below the page's middle, a little left.
        public static let startAngle: Double = 200

        /// Only with its switch on, only while the agent's pill is up, and only while the agent's tab is in
        /// front, which is the rule the whole pill follows: on any other tab the pill's face says where the
        /// agent is, and a glow there would mark a page the agent doesn't touch. Take Over and the pill's ×
        /// take the pill away, and the glow with it.
        public static func shows(enabled: Bool, pillUp: Bool, tabWatched: Bool) -> Bool {
            enabled && pillUp && tabWatched
        }

        /// How often the glow looks at its page again (it follows the sidebar and the split, and waits for a page not on
        /// screen yet), nil for not at all: only while it could be seen. Whatever changes one of these has it look at once.
        public static func lookInterval(enabled: Bool, pillUp: Bool, tabInFront: Bool, windowSeen: Bool) -> TimeInterval? {
            enabled && pillUp && tabInFront && windowSeen ? 0.2 : nil
        }

        /// The page it marks among the tabs in front (`shown`, a split's panes in order): the tab the latest step
        /// named, when it is in front; else the first tab in front that an agent works in (`working`, the rows
        /// that wear the face). Several agents share a window, and a step in a tab out of sight, or one that names
        /// no tab (tab_open), doesn't take the glow off a page an agent works in before the user's eyes. Nil when
        /// no agent works in a page in front: no glow.
        public static func tab(stepped: UUID?, shown: [UUID], working: Set<UUID>) -> UUID? {
            if let stepped, shown.contains(stepped) { return stepped }
            return shown.first(where: working.contains)
        }

        /// Its opacity between steps (`rest`) and at the top of a step's brightening (`step`). With Reduce
        /// Motion on it doesn't brighten: one strength throughout, as the pill's words stop sliding then.
        public struct Strength: Equatable, Sendable {
            public let rest: Double
            public let step: Double
        }

        public static func strength(reduceMotion: Bool) -> Strength {
            reduceMotion ? Strength(rest: 0.52, step: 0.52) : Strength(rest: 0.45, step: 0.67)
        }

        /// In with the pill, a step's quick rise and slower settle, and out with the pill.
        public static let fadeIn: TimeInterval = 0.48
        public static let rise: TimeInterval = 0.2
        public static let settle: TimeInterval = 0.68
        public static let fadeOut: TimeInterval = 0.64

        /// How long it takes to go: at once on Take Over, which hands the page back to the user; with the
        /// pill's own pace when the pill goes after the agent's last step, or with its ×.
        public static func fadeOut(tookOver: Bool) -> TimeInterval { tookOver ? 0 : fadeOut }
    }
}
