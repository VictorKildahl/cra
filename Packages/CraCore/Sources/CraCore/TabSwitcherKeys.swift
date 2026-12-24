import Foundation

/// What a key does while Arc's tab switcher (⌃Tab) is open: Tab / ⇧Tab and → / ← move (wrapping),
/// Return or Enter switches, Esc cancels. ` steps back, as in macOS's ⌘Tab switcher and in Arc
/// (GitHub #696), ⇧` forward; it is the key above Tab, a different key code on ISO keyboards.
public enum TabSwitcherKeys {
    public enum Action: Equatable, Sendable {
        case move(Int)
        case commit
        case cancel
    }

    /// `keyCode`: the key's virtual key code (NSEvent.keyCode).
    public static func action(keyCode: UInt16, shift: Bool) -> Action? {
        switch keyCode {
        case 48: .move(shift ? -1 : 1)        // Tab
        case 50, 10: .move(shift ? 1 : -1)    // `  (kVK_ANSI_Grave; kVK_ISO_Section, above Tab on ISO)
        case 124: .move(1)                    // →
        case 123: .move(-1)                   // ←
        case 53: .cancel                      // Esc
        case 36, 76: .commit                  // Return, Enter
        default: nil
        }
    }

    /// The switcher's own shortcuts and the way each moves it.
    static let shortcuts: [(action: String, delta: Int)] = [
        ("recentTab", 1), ("recentTabBackward", -1), ("recentTabAllSpaces", 1), ("recentTabAllSpacesBackward", -1),
    ]

    /// Which way a press of one of the switcher's own shortcuts moves it while it is open; nil for any other key.
    /// Only the switcher's shortcuts are looked at, so a key that another command also has (⇧⌘↑ given to Next Recent
    /// Tab, which Add Right Split has by default) still moves it. `shortcuts`: an action's current chords.
    public static func direction(of press: KeyChord.Press, shortcuts chords: (String) -> [KeyChord],
                                 typable: (String) -> Bool) -> Int? {
        KeyChord.first(in: shortcuts, chords: { chords($0.action) }, press: press, typable: typable)?.delta
    }

    /// Whether a press is Close Tab (`chords`, ⌘W unless changed) while the switcher is open: it closes the highlighted
    /// card's tab, as in Arc (#2473). `hold`: the modifiers that keep the switcher open. They are down whatever is
    /// pressed, so they count on neither side: ⌘W with ⌃ held comes as ⌃⌘W, and with ⌘ holding the switcher as ⌘W.
    /// Arc's own key is W with only what holds the switcher (⌃W from ⌃Tab), so ⌘ may be left out.
    public static func closes(_ press: KeyChord.Press, hold: UInt, chords: [KeyChord], typable: (String) -> Bool) -> Bool {
        var bare = press
        bare.modifiers &= ~hold
        return chords.contains { chord in
            [hold, hold | KeyChord.Modifiers.command.rawValue].contains {
                KeyChord(key: chord.key, modifiers: chord.modifiers & ~$0).match(bare, typable: typable) != nil
            }
        }
    }

    /// The card highlighted once card `index` has closed and `count` cards are left: the one that slides into its place,
    /// or the new last one when it was the last. Nil with none left: the switcher closes (#2473).
    public static func selection(afterClosing index: Int, count: Int) -> Int? {
        count > 0 ? min(max(index, 0), count - 1) : nil
    }
}

/// The switcher's highlighted card, moved by the keys and by the pointer. As in Arc (#2320), pointing at a card highlights
/// it without the keys losing their place: the next ⌃Tab goes on from the card the keys were on.
public struct SwitcherHighlight: Equatable, Sendable {
    /// The card highlighted now, which letting go of ⌃ opens.
    public private(set) var card: Int
    /// The card the keys last chose.
    private var keys: Int

    public init(_ card: Int = 0) {
        self.card = card
        keys = card
    }

    /// A key: `delta` cards on from the last one the keys chose, round the ends.
    public mutating func step(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        self = SwitcherHighlight(((keys + delta) % count + count) % count)
    }

    public mutating func point(at card: Int) { self.card = card }
}

/// The slide after a card closes in the switcher, as in Arc (#2473, measured from an Arc user's recording at 2x): the panel
/// has its new size and the closed card is gone at once, the highlight stays in its place, and what is on the cards after
/// it (thumbnail, icon, title) slides one place to the left into theirs, cut off at the panel's edge.
public enum SwitcherCloseSlide {
    /// The cards of the recording were 0.64, 0.24, 0.08, 0.01 and 0 of a place away after 25, 58, 100, 133 and 208 ms: this
    /// time and curve are within 0.012 of a place all the way.
    public static let duration: TimeInterval = 0.22
    /// The curve's two control points (CAMediaTimingFunction): fast at once, then slow to its end.
    public static let curve: (x1: Float, y1: Float, x2: Float, y2: Float) = (0.22, 1, 0.36, 1)

    /// How many places to the right of its own each card of `after` starts, given the cards `before` one closed. A tab that
    /// fills the row now comes from past the last card. None moves to the right.
    public static func places<ID: Hashable>(before: [ID], after: [ID]) -> [Int] {
        var next = before.count
        return after.enumerated().map { place, card in
            if let was = before.firstIndex(of: card) { return max(0, was - place) }
            defer { next += 1 }
            return next - place
        }
    }
}

/// When the switcher's panel shows after ⌃Tab.
public enum TabSwitcherReveal {
    /// From the key to the panel being asked for. The first frame reaches the screen a moment later, as Arc 1.178.2's does.
    public static let delay: TimeInterval = 0.13

    /// How long is left to wait at `now`, for a key pressed at `pressedAt` (both NSEvent's clock, seconds since start-up):
    /// what went on since the press, preparing the cards, counts. No press to count from waits the whole delay.
    public static func wait(pressedAt: TimeInterval?, now: TimeInterval) -> TimeInterval {
        guard let pressedAt else { return delay }
        return min(delay, max(0, delay - (now - pressedAt)))
    }
}

/// Esc while ⌘ holds the tab switcher open (Next Recent Tab set to ⌘D, #2366), read from the keyboard's state. Another
/// program, or macOS itself (⌘Esc is its Game Overlay shortcut since macOS 26), can keep that press as a global
/// shortcut: Cra then gets no key press at all and the switcher stayed. The key's state still says it is down
/// (measured 22 Dec 2026 on macOS 26.7 with another program holding ⌘Esc).
public struct SwitcherEscapeWatch: Equatable, Sendable {
    /// Only ⌘ needs it: Esc with ⌃ or ⌥ comes to Cra as a key (TabSwitcherKeys).
    public static func needed(hold: UInt) -> Bool { hold & KeyChord.Modifiers.command.rawValue != 0 }

    /// How often the key is read while the switcher is open.
    public static let interval = 0.015

    /// Readings in a row with Esc down; nil while an Esc from before the switcher opened is still held.
    private var down: Int?

    public init(escDown: Bool) { down = escDown ? nil : 0 }

    /// Whether this reading cancels: the second in a row with Esc down. A press that comes as a key has mostly been
    /// taken by then; one that hasn't is a late press (`isLatePress`).
    public mutating func cancels(escDown: Bool) -> Bool {
        guard escDown else { down = 0; return false }
        guard let before = down else { return false }
        down = before + 1
        return before == 1
    }

    /// Whether a key press that comes after a reading closed the switcher is the Esc it read, which the page must not
    /// get: pressed before the switcher closed, or that press repeating. A real ⌘Esc came over 78 ms after it was
    /// pressed (22 Dec 2026, macOS 26.7), so the readings can be first. Times are seconds since the Mac started.
    public static func isLatePress(keyCode: UInt16, pressedAt: Double, isRepeat: Bool, closedAt: Double) -> Bool {
        keyCode == 53 && (isRepeat || pressedAt <= closedAt)
    }
}

/// Which tabs the tab switcher lists. Arc's ⌃Tab (measured on 1.177, 12 Dec 2026, #1526) lists recent tabs from every
/// space and goes to the one picked, changing space when it has to. Tabs & Links ▸ Behavior ▸ "⌃Tab stays in the
/// current Space" (`AppSettings.recentTabsInCurrentSpace`) keeps it to the space on screen, as Cra's ⌃Tab did before.
/// ⌃⌥Tab (#467, not in Arc) always lists every space's, each card naming its space.
public enum TabSwitcherScope {
    /// Whether the switcher for `action` lists every space's recent tabs.
    public static func allSpaces(action: String, inCurrentSpace: Bool) -> Bool {
        switch action {
        case "recentTabAllSpaces", "recentTabAllSpacesBackward": return true
        default: return !inCurrentSpace
        }
    }
    /// Whether its cards name their space: only ⌃⌥Tab's do. Arc's ⌃Tab cards show the page alone.
    public static func labelsSpaces(action: String) -> Bool {
        action == "recentTabAllSpaces" || action == "recentTabAllSpacesBackward"
    }
}

/// Arc's keyboard ring (systemYellow under black dashes) marks a tab the keyboard picked when showing it took a change
/// of space (GitHub #12), but not one the tab switcher picked: Arc 1.177's ⌃Tab goes to a tab in another space and
/// shows it only as selected (#1526, measured 12 Dec 2026). Tabs & Links ▸ Behavior ▸ "Ring tabs the tab switcher
/// brings from another Space" (`AppSettings.tabSwitcherRingsAcrossSpaces`) brings the ring back for those picks, as
/// Cra drew it before. A click in the sidebar takes the ring away.
public enum TabSwitcherRing {
    /// A switcher pick is ringed only when it changed space and the setting asks for it.
    public static func rings(changedSpace: Bool, ringsAcrossSpaces: Bool) -> Bool { ringsAcrossSpaces && changedSpace }
    /// The ring stays on a tab only while that tab is the selected one: ⌃Tab, ⌘1 or anything else that selects
    /// another tab takes it away, so none is left behind on the tab the keys came from (#1526). A folder the command
    /// bar revealed is never selected, so its ring stays until a click.
    public static func stays(on ringed: UUID, isTab: Bool, selected: UUID?) -> Bool { !isTab || ringed == selected }
}
