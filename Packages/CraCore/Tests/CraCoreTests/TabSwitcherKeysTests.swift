import CraCore
import Foundation
import Testing

/// What a key does while the tab switcher is open with ⌃ held (Arc's ModalItemSwitcher).
struct TabSwitcherKeysTests {
    /// ⌘W in the open switcher closes the highlighted card's tab, as in Arc. What holds the switcher open is down too,
    /// so ⌘W comes as ⌃⌘W from ⌃Tab, ⌃⌥⌘W from ⌃⌥Tab, and ⌘W when Next Recent Tab is on ⌘.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2473"))
    func closeTabClosesTheCardWhateverHoldsTheSwitcherOpen() {
        typealias M = KeyChord.Modifiers
        let commandW = [KeyChord(key: "w", modifiers: M.command.rawValue)]
        func closes(_ key: String, _ code: UInt16, _ held: M, hold: M, _ chords: [KeyChord]) -> Bool {
            TabSwitcherKeys.closes(KeyChord.Press(characters: key, keyCode: code, modifiers: held.rawValue), hold: hold.rawValue,
                                   chords: chords, typable: { _ in true })
        }
        #expect(closes("w", 13, [.control, .command], hold: .control, commandW))
        #expect(closes("w", 13, [.control, .option, .command], hold: [.control, .option], commandW))
        #expect(closes("w", 13, .command, hold: .command, commandW))
        // W with only what holds the switcher, which is Arc's own key for it.
        #expect(closes("w", 13, .control, hold: .control, commandW))
        #expect(closes("w", 13, [.control, .option], hold: [.control, .option], commandW))
        // Not ⇧⌘W (Close Window) or ⇧W, not another key.
        #expect(!closes("w", 13, [.control, .shift], hold: .control, commandW))
        #expect(!closes("w", 13, [.control, .command, .shift], hold: .control, commandW))
        #expect(!closes("q", 12, [.control, .command], hold: .control, commandW))
        // The user's own Close Tab key, not ⌘W, once it's changed; none without one.
        let own = [KeyChord(key: KeyChord.delete, modifiers: M([.command, .shift]).rawValue)]
        #expect(closes("\u{7F}", 51, [.control, .command, .shift], hold: .control, own))
        #expect(closes("\u{7F}", 51, [.control, .shift], hold: .control, own))
        #expect(!closes("\u{7F}", 51, .control, hold: .control, own))
        #expect(!closes("w", 13, .control, hold: .control, own))
        #expect(!closes("w", 13, [.control, .command], hold: .control, own))
        #expect(!closes("w", 13, [.control, .command], hold: .control, []))
        #expect(!closes("w", 13, .control, hold: .control, []))
    }

    /// The cards after the closed one move up into its place; the last one's place goes to the one before it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2473"))
    func theNextCardTakesTheClosedOnesPlace() {
        #expect(TabSwitcherKeys.selection(afterClosing: 1, count: 5) == 1)
        #expect(TabSwitcherKeys.selection(afterClosing: 0, count: 2) == 0)
        #expect(TabSwitcherKeys.selection(afterClosing: 2, count: 2) == 1)
        #expect(TabSwitcherKeys.selection(afterClosing: 0, count: 0) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/696"))
    func graveGoesBackLikeTheAppSwitcher() {
        // ⌃` steps back, as ` does in macOS's ⌘Tab switcher and in Arc; ⌃⇧` forward again.
        // The key above Tab: kVK_ANSI_Grave (50), and 10 on an ISO keyboard (§, a Danish Mac's ½).
        #expect(TabSwitcherKeys.action(keyCode: 50, shift: false) == .move(-1))
        #expect(TabSwitcherKeys.action(keyCode: 10, shift: false) == .move(-1))
        #expect(TabSwitcherKeys.action(keyCode: 50, shift: true) == .move(1))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/696"))
    func theOtherKeysStayAsTheyWere() {
        #expect(TabSwitcherKeys.action(keyCode: 48, shift: false) == .move(1))   // Tab
        #expect(TabSwitcherKeys.action(keyCode: 48, shift: true) == .move(-1))   // ⇧Tab
        #expect(TabSwitcherKeys.action(keyCode: 124, shift: false) == .move(1))  // →
        #expect(TabSwitcherKeys.action(keyCode: 123, shift: false) == .move(-1)) // ←
        #expect(TabSwitcherKeys.action(keyCode: 53, shift: false) == .cancel)    // Esc
        #expect(TabSwitcherKeys.action(keyCode: 36, shift: false) == .commit)    // Return
        #expect(TabSwitcherKeys.action(keyCode: 76, shift: false) == .commit)    // Enter
        #expect(TabSwitcherKeys.action(keyCode: 0, shift: false) == nil)         // A
    }

    /// ⌃→ the next card, ⌃← the one before, as in Arc, whichever way the switcher went so far; ⇧ held too
    /// doesn't turn them round (⇧ turns Tab and ` round). Letting go of ⌃ switches (tab-switcher-arrows.scenario).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1611"))
    func theArrowsMoveEitherWayAsInArc() {
        for shift in [false, true] {
            #expect(TabSwitcherKeys.action(keyCode: 124, shift: shift) == .move(1))
            #expect(TabSwitcherKeys.action(keyCode: 123, shift: shift) == .move(-1))
        }
    }

    private static let cmdShift = KeyChord.Modifiers([.command, .shift]).rawValue
    private static let fnKeypad: UInt = (1 << 23) | (1 << 21)

    /// Next Recent Tab set to ⇧⌘↑, which Add Right Split also has by default: pressing it again while the
    /// switcher is open moves to the next card. The switcher's own keys are looked up as its own, so a command
    /// earlier in the list with the same keys doesn't stop them.
    @Test func itsOwnShortcutMovesOnWhenAnotherCommandSharesIt() {
        let shortcuts: [String: [KeyChord]] = [
            "addRightSplit": [KeyChord(key: KeyChord.up, modifiers: Self.cmdShift)],
            "recentTab": [KeyChord(key: KeyChord.up, modifiers: Self.cmdShift)],
            "recentTabBackward": [KeyChord(key: KeyChord.down, modifiers: Self.cmdShift)],
        ]
        let up = KeyChord.Press(characters: KeyChord.up, keyCode: 126, modifiers: Self.cmdShift | Self.fnKeypad)
        let down = KeyChord.Press(characters: KeyChord.down, keyCode: 125, modifiers: Self.cmdShift | Self.fnKeypad)
        #expect(TabSwitcherKeys.direction(of: up, shortcuts: { shortcuts[$0] ?? [] }, typable: { _ in true }) == 1)
        #expect(TabSwitcherKeys.direction(of: down, shortcuts: { shortcuts[$0] ?? [] }, typable: { _ in true }) == -1)
    }

    @Test func theDefaultsAndOtherKeys() {
        let ctrl = KeyChord.Modifiers.control.rawValue
        let ctrlShift = KeyChord.Modifiers([.control, .shift]).rawValue
        let ctrlOpt = KeyChord.Modifiers([.control, .option]).rawValue
        let shortcuts: [String: [KeyChord]] = [
            "recentTab": [KeyChord(key: KeyChord.tab, modifiers: ctrl)],
            "recentTabBackward": [KeyChord(key: KeyChord.tab, modifiers: ctrlShift)],
            "recentTabAllSpaces": [KeyChord(key: KeyChord.tab, modifiers: ctrlOpt)],
            "recentTabAllSpacesBackward": [KeyChord(key: KeyChord.tab, modifiers: ctrlOpt | KeyChord.Modifiers.shift.rawValue)],
        ]
        func direction(_ chars: String, _ mods: UInt) -> Int? {
            TabSwitcherKeys.direction(of: KeyChord.Press(characters: chars, keyCode: 48, modifiers: mods),
                                      shortcuts: { shortcuts[$0] ?? [] }, typable: { _ in true })
        }
        #expect(direction("\t", ctrl) == 1)
        #expect(direction("\u{19}", ctrlShift) == -1)
        #expect(direction("\t", ctrlOpt) == 1)
        #expect(direction("\u{19}", ctrlOpt | KeyChord.Modifiers.shift.rawValue) == -1)
        #expect(direction("\t", KeyChord.Modifiers.command.rawValue) == nil)
    }
}

/// Esc with ⌘ held, which macOS or another program can keep for itself (#2366).
struct SwitcherEscapeWatchTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2366"))
    func onlyASwitcherHeldWithCommandReadsTheKeyboard() {
        #expect(SwitcherEscapeWatch.needed(hold: KeyChord.Modifiers.command.rawValue))
        #expect(SwitcherEscapeWatch.needed(hold: KeyChord.Modifiers([.command, .option]).rawValue))
        #expect(!SwitcherEscapeWatch.needed(hold: KeyChord.Modifiers.control.rawValue))
        #expect(!SwitcherEscapeWatch.needed(hold: KeyChord.Modifiers([.control, .option]).rawValue))
    }

    /// What each reading of the key says to do, in order.
    private func cancels(startingDown: Bool = false, _ readings: [Bool]) -> [Bool] {
        var watch = SwitcherEscapeWatch(escDown: startingDown)
        return readings.map { watch.cancels(escDown: $0) }
    }

    /// Not at the first reading: a press that comes as a key has mostly been taken by the second. Once per press.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2366"))
    func aPressCancelsAtItsSecondReading() {
        #expect(cancels([false, true, true, true, false, true, true]) == [false, false, true, false, false, false, true])
        #expect(cancels([true, false, true, false]) == [false, false, false, false])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2366"))
    func anEscHeldSinceBeforeItOpenedDoesNotCancel() {
        #expect(cancels(startingDown: true, [true, true, true, false, true, true]) == [false, false, false, false, false, true])
    }

    /// The Esc whose reading closed the switcher can still come as a key press afterwards: it isn't the page's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2366"))
    func onlyTheEscThatClosedItIsKeptFromThePage() {
        func late(_ pressedAt: Double, key: UInt16 = 53, isRepeat: Bool = false) -> Bool {
            SwitcherEscapeWatch.isLatePress(keyCode: key, pressedAt: pressedAt, isRepeat: isRepeat, closedAt: 100)
        }
        #expect(late(99.97), "pressed before the switcher closed, delivered after")
        #expect(late(100.4, isRepeat: true), "the same press, still held")
        #expect(!late(100.4), "a new Esc is the page's")
        #expect(!late(99.97, key: 2), "D")
    }
}

struct TabSwitcherRingTests {
    /// Arc 1.177 (measured 12 Dec 2026): ⌃Tab to a tab in another space shows it only as selected.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1526"))
    func aSwitcherPickIsNotRingedAsInArc() {
        #expect(!TabSwitcherRing.rings(changedSpace: true, ringsAcrossSpaces: false), "into another space: no ring, as in Arc")
        #expect(!TabSwitcherRing.rings(changedSpace: false, ringsAcrossSpaces: false), "within the space: the selection marks it")
    }

    /// "Ring tabs the tab switcher brings from another Space": the ring Cra drew before, on a pick that changed space only.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1526"))
    func theSettingRingsOnlyAPickFromAnotherSpace() {
        #expect(TabSwitcherRing.rings(changedSpace: true, ringsAcrossSpaces: true))
        #expect(!TabSwitcherRing.rings(changedSpace: false, ringsAcrossSpaces: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1526"))
    func theTwoSwitchesAreOffByDefaultAndRemembered() throws {
        #expect(!AppSettings().recentTabsInCurrentSpace)
        #expect(!AppSettings().tabSwitcherRingsAcrossSpaces)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.recentTabsInCurrentSpace && !older.tabSwitcherRingsAcrossSpaces)
        var settings = AppSettings()
        settings.recentTabsInCurrentSpace = true
        settings.tabSwitcherRingsAcrossSpaces = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.recentTabsInCurrentSpace && saved.tabSwitcherRingsAcrossSpaces)
        #expect(UsageStats.reportedSettings.isSuperset(of: ["recentTabsInCurrentSpace", "tabSwitcherRingsAcrossSpaces"]))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1526"))
    func theRingGoesWhenTheSelectionLeavesItsTab() {
        let ringed = UUID(), other = UUID()
        #expect(TabSwitcherRing.stays(on: ringed, isTab: true, selected: ringed), "still on the tab it landed on")
        #expect(!TabSwitcherRing.stays(on: ringed, isTab: true, selected: other), "⌃Tab or ⌘1 on: no ring left behind on the old tab")
        #expect(!TabSwitcherRing.stays(on: ringed, isTab: true, selected: nil), "no tab selected: nothing to ring")
        #expect(TabSwitcherRing.stays(on: ringed, isTab: false, selected: other), "a folder the command bar revealed keeps its ring")
    }
}

/// What the tab switcher lists (#1526): Arc 1.177's ⌃Tab lists every space's recent tabs.
struct TabSwitcherScopeTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1526"))
    func controlTabListsEverySpaceAsInArc() {
        #expect(TabSwitcherScope.allSpaces(action: "recentTab", inCurrentSpace: false))
        #expect(TabSwitcherScope.allSpaces(action: "recentTabBackward", inCurrentSpace: false))
        #expect(!TabSwitcherScope.labelsSpaces(action: "recentTab"), "Arc's cards show the page alone")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1526"))
    func theSettingKeepsControlTabInItsSpace() {
        #expect(!TabSwitcherScope.allSpaces(action: "recentTab", inCurrentSpace: true))
        #expect(!TabSwitcherScope.allSpaces(action: "recentTabBackward", inCurrentSpace: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/467"))
    func controlOptionTabAlwaysListsEverySpaceAndNamesThem() {
        for inSpace in [false, true] {
            #expect(TabSwitcherScope.allSpaces(action: "recentTabAllSpaces", inCurrentSpace: inSpace))
            #expect(TabSwitcherScope.allSpaces(action: "recentTabAllSpacesBackward", inCurrentSpace: inSpace))
        }
        #expect(TabSwitcherScope.labelsSpaces(action: "recentTabAllSpaces"))
    }
}

/// How long ⌃Tab waits before its panel shows (#2371): from the key, not from when the cards were ready.
struct TabSwitcherRevealTests {
    private func near(_ a: TimeInterval, _ b: TimeInterval) -> Bool { abs(a - b) < 0.0001 }

    @Test func preparingTheCardsCountsTowardsTheWait() {
        #expect(near(TabSwitcherReveal.wait(pressedAt: 100, now: 100), TabSwitcherReveal.delay))
        #expect(near(TabSwitcherReveal.wait(pressedAt: 100, now: 100.05), TabSwitcherReveal.delay - 0.05))
    }

    @Test func aSlowStartShowsAtOnce() {
        #expect(TabSwitcherReveal.wait(pressedAt: 100, now: 100.2) == 0)
        #expect(TabSwitcherReveal.wait(pressedAt: 100, now: 104) == 0)
    }

    @Test func aKeyWithNoTimeOrAheadOfTheClockWaitsTheWholeDelay() {
        #expect(TabSwitcherReveal.wait(pressedAt: nil, now: 100) == TabSwitcherReveal.delay)
        #expect(TabSwitcherReveal.wait(pressedAt: 101, now: 100) == TabSwitcherReveal.delay)
    }
}

/// The slide after a card closes in the switcher, as in Arc.
struct SwitcherCloseSlideTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2473"))
    func theCardsAfterTheClosedOneSlideOnePlace() {
        // Arc's recording: pie, moon, sun, panda, anteater; moon closes, and no other tab is left to fill the row.
        #expect(SwitcherCloseSlide.places(before: ["pie", "moon", "sun", "panda", "anteater"], after: ["pie", "sun", "panda", "anteater"])
            == [0, 1, 1, 1])
        // A sixth tab fills the row: it comes in from past the last card with the others.
        #expect(SwitcherCloseSlide.places(before: [1, 2, 3, 4, 5], after: [1, 3, 4, 5, 6]) == [0, 1, 1, 1, 1])
        #expect(SwitcherCloseSlide.places(before: [1, 2, 3, 4, 5], after: [2, 3, 4, 5, 6]) == [1, 1, 1, 1, 1])
        #expect(SwitcherCloseSlide.places(before: [1, 2, 3, 4, 5], after: [1, 2, 3, 4, 6]) == [0, 0, 0, 0, 1])
        #expect(SwitcherCloseSlide.places(before: [1, 2, 3], after: [1, 2]) == [0, 0], "the last one: nothing is after it")
        #expect(SwitcherCloseSlide.places(before: [1, 2, 3], after: [2, 1]) == [1, 0], "never to the right")
    }

    /// The curve against the recording's cards, as shares of a place still to go; the key came 6 ms after its first frame.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2473"))
    func theSlideMovesAsArcsDoes() {
        func left(_ ms: Double) -> Double {
            let share = min(1, max(0, (ms - 6) / 1000 / SwitcherCloseSlide.duration))
            let c = SwitcherCloseSlide.curve
            func bezier(_ t: Double, _ a: Float, _ b: Float) -> Double {
                3 * (1 - t) * (1 - t) * t * Double(a) + 3 * (1 - t) * t * t * Double(b) + t * t * t
            }
            var (low, high) = (0.0, 1.0)
            for _ in 0..<40 {
                let mid = (low + high) / 2
                if bezier(mid, c.x1, c.x2) < share { low = mid } else { high = mid }
            }
            return 1 - bezier(low, c.y1, c.y2)
        }
        for (ms, measured) in [(0, 1), (25, 0.640), (58.3, 0.245), (100, 0.080), (133.3, 0.008), (166.7, 0.003), (208.3, 0)] {
            #expect(abs(left(ms) - measured) < 0.02, "\(ms) ms: \(left(ms)), Arc \(measured)")
        }
    }
}

/// Pointing at a card in the switcher and the keys' own place in it, as in Arc (#2320).
struct SwitcherHighlightTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theKeysGoOnFromTheirOwnCardAfterThePointer() {
        var highlight = SwitcherHighlight(1)
        highlight.point(at: 0)
        #expect(highlight.card == 0, "letting go now opens the card pointed at")
        highlight.step(1, count: 5)
        #expect(highlight.card == 2, "the next Tab goes on from card two, not from the one pointed at")
        highlight.point(at: 4)
        highlight.step(-1, count: 5)
        #expect(highlight.card == 1)
    }

    @Test func theKeysGoRoundTheEnds() {
        var highlight = SwitcherHighlight(4)
        highlight.step(1, count: 5)
        #expect(highlight.card == 0)
        highlight.step(-1, count: 5)
        #expect(highlight.card == 4)
        highlight.step(1, count: 0)
        #expect(highlight.card == 4, "no cards, no move")
    }
}
