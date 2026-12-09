import CoreGraphics
import CraCore
import Testing

/// Shift + wheel (or a sideways wheel) over the sidebar switches spaces like Arc 1.171 (issue #93).
struct WheelSpaceSwitchTests {
    /// Feeds `(dx, time)` events and returns the steps they make.
    private func steps(_ events: [(CGFloat, Double)], inverted: Bool = false) -> [Int] {
        var wheel = WheelSpaceSwitch()
        return events.map { wheel.step(dx: $0.0, inverted: inverted, at: $0.1) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func oneSlowNotchDoesNothing() {
        #expect(steps([(-1, 10)]) == [0])
        // Notches further apart than the pause never add up.
        #expect(steps([(-1, 10), (-1, 10.065), (-1, 10.13), (-1, 10.2)]) == [0, 0, 0, 0])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func aFlickSwitches() {
        #expect(steps([(-2, 10)]) == [1])
        #expect(steps([(-1, 10), (-1, 10.035)]) == [0, 1])
        #expect(steps([(-3, 10)]) == [1])
    }

    /// A positive delta (Shift + wheel one way, fingers right on a trackpad) goes back.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func directionFollowsTheSwipe() {
        #expect(steps([(2, 10)]) == [-1])
        #expect(steps([(1, 10), (1, 10.02)]) == [0, -1])
    }

    /// With natural scrolling (macOS's default) the deltas arrive flipped and the event says so;
    /// the same wheel turn still pages the same way (Arc 1.171 XORs the sign with
    /// isDirectionInvertedFromDevice; issue #93, reversed in Cra 0.1.27).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func naturalScrollingPagesTheSameWay() {
        #expect(steps([(2, 10)], inverted: true) == [1])
        #expect(steps([(-2, 10)], inverted: true) == [-1])
        #expect(steps([(1, 10), (1, 10.02)], inverted: true) == [0, 1])
    }

    /// A turn subtracts from what had added up rather than starting afresh (Arc keeps one sum).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func aTurnCancelsOut() {
        #expect(steps([(-1, 10), (1, 10.02), (-1, 10.04)]) == [0, 0, 0])
        #expect(steps([(-0.8, 10), (0.5, 10.02), (-0.8, 10.04)]) == [0, 0, 1])
    }

    /// Arc forgets the sum after 0.05 s without a wheel event.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func aPauseForgets() {
        #expect(steps([(-1, 10), (-1, 10.045)]) == [0, 1])
        #expect(steps([(-1, 10), (-1, 10.055)]) == [0, 0])
    }

    /// One switch per quarter second, however fast the wheel spins (Arc: a 0.245 s burst of
    /// 3-line events switched once, a 0.254 s burst twice).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func coolsDownAfterASwitch() {
        let burst = (0..<11).map { (CGFloat(-3), 10 + Double($0) * 0.0245) }
        #expect(steps(burst).filter { $0 != 0 } == [1])
        let longer = (0..<12).map { (CGFloat(-3), 10 + Double($0) * 0.023) }
        #expect(steps(longer).filter { $0 != 0 } == [1, 1])
    }

    /// What adds up during the cooldown is dropped, so the next switch needs a flick of its own.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func theCooldownDropsWhatItSees() {
        #expect(steps([(-2, 10), (-1, 10.03), (-1, 10.06), (-1, 10.26)]) == [1, 0, 0, 0])
        #expect(steps([(-2, 10), (-1, 10.26), (-1, 10.28)]) == [1, 0, 1])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"))
    func sidewaysDeltaOfZeroIsIgnored() {
        #expect(steps([(-1, 10), (0, 10.02), (-1, 10.04)]) == [0, 0, 1])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/93"), arguments: [
        // (step, index, count, inLibrary, libraryAllowed, target)
        (1, 0, 3, false, true, WheelSpaceSwitch.Target.space(1)),
        (-1, 2, 3, false, true, .space(1)),
        (1, 2, 3, false, true, nil),
        (-1, 0, 3, false, true, .openLibrary),
        (-1, 0, 3, false, false, nil),
        (-1, 0, 1, false, true, .openLibrary),
        (1, 0, 1, false, true, nil),
        (1, 0, 3, true, true, .closeLibrary),
        (-1, 0, 3, true, true, nil),
        (0, 1, 3, false, true, nil),
    ] as [(Int, Int, Int, Bool, Bool, WheelSpaceSwitch.Target?)])
    func pagesLikeASwipeWithoutWrapping(step: Int, index: Int, count: Int, inLibrary: Bool, libraryAllowed: Bool, target: WheelSpaceSwitch.Target?) {
        #expect(WheelSpaceSwitch.target(step: step, index: index, count: count, inLibrary: inLibrary, libraryAllowed: libraryAllowed) == target)
    }

    /// Spaces ▸ Previous/Next Space (⌥⌘←/→) in the Library: Next Space takes it back out to the first space, and
    /// nothing comes before it (#707). The keys no longer bring the Library in (#1408): a swipe, the wheel and a
    /// mouse's back button do.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/707"))
    func theMenuKeysReachTheLibraryLikeASwipe() {
        typealias W = WheelSpaceSwitch
        #expect(W.menuTarget(step: 1, index: 0, count: 3, inLibrary: true, libraryAllowed: true) == .closeLibrary)
        #expect(W.menuTarget(step: -1, index: 0, count: 3, inLibrary: true, libraryAllowed: true) == nil, "nothing before the Library")
        #expect(W.menuTarget(step: -1, index: 2, count: 3, inLibrary: false, libraryAllowed: true) == .space(1))
        #expect(W.menuTarget(step: 1, index: 1, count: 3, inLibrary: false, libraryAllowed: true) == .space(2))
        #expect(W.menuTarget(step: 1, index: 2, count: 3, inLibrary: false, libraryAllowed: true) == .space(0), "the last space wraps to the first")
        #expect(W.menuTarget(step: 1, index: 0, count: 1, inLibrary: false, libraryAllowed: true) == nil, "nowhere to go")
    }

    /// Previous Space (⌥⌘←) on the first space goes to the last space, as Next Space on the last goes to the first:
    /// Arc 1.176.1 (docked sidebar, two spaces, Spaces ▸ Previous Space pressed over AX, 8 Dec 2026) wraps both ways
    /// and never brings the Library in from the keys. Cra opened the Library there, with Downloads (#1408). One
    /// space has nowhere to go. The wheel's page still has the Library before the first space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1408"))
    func previousSpaceOnTheFirstSpaceWrapsToTheLastLikeArc() {
        typealias W = WheelSpaceSwitch
        for count in 2...5 {
            for libraryAllowed in [true, false] {
                #expect(W.menuTarget(step: -1, index: 0, count: count, inLibrary: false, libraryAllowed: libraryAllowed) == .space(count - 1))
                #expect(W.target(step: -1, index: 0, count: count, inLibrary: false, libraryAllowed: libraryAllowed) == (libraryAllowed ? .openLibrary : nil),
                        "the wheel's page before the first space is still the Library")
            }
        }
        #expect(W.menuTarget(step: -1, index: 0, count: 1, inLibrary: false, libraryAllowed: true) == nil, "one space: nowhere to go")
        #expect(W.menuTarget(step: -1, index: 0, count: 1, inLibrary: false, libraryAllowed: false) == nil)
    }

    /// Next Space (⌥⌘→, Spaces ▸ Next Space, the command bar) on the last space wraps to the first, with the sidebar
    /// docked, floating or hidden; the wheel's page (Shift + wheel, a mouse's forward button) stops there as Arc's
    /// does (#1082 asked for the wrap Zen has; the keys have wrapped since 0.1.55).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1082"))
    func nextSpaceOnTheLastSpaceWrapsToTheFirst() {
        typealias W = WheelSpaceSwitch
        for count in 2...5 {
            for libraryAllowed in [true, false] {
                #expect(W.menuTarget(step: 1, index: count - 1, count: count, inLibrary: false, libraryAllowed: libraryAllowed) == .space(0))
                #expect(W.target(step: 1, index: count - 1, count: count, inLibrary: false, libraryAllowed: libraryAllowed) == nil,
                        "the wheel stops at the last space")
            }
        }
    }

    /// Shift + wheel pages whether macOS hands it over turned sideways (macOS 26) or with its vertical lines and
    /// Shift held (macOS 15, #925); without Shift a vertical wheel only scrolls the list.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/925"))
    func shiftWheelPagesWhetherOrNotMacOSTurnedItSideways() {
        // A sideways wheel, or Shift + wheel macOS already turned sideways.
        #expect(WheelSpaceSwitch.pagingDelta(dx: -3, dy: 0, shift: false) == -3)
        #expect(WheelSpaceSwitch.pagingDelta(dx: -3, dy: 0, shift: true) == -3)
        // Shift + wheel left vertical: its lines page, as the turned-sideways event would.
        #expect(WheelSpaceSwitch.pagingDelta(dx: 0, dy: -10, shift: true) == -10)
        // Turned sideways with the vertical delta kept as well: the sideways one.
        #expect(WheelSpaceSwitch.pagingDelta(dx: -3, dy: -3, shift: true) == -3)
        // A plain vertical wheel scrolls the list; so does nothing at all.
        #expect(WheelSpaceSwitch.pagingDelta(dx: 0, dy: -10, shift: false) == nil)
        #expect(WheelSpaceSwitch.pagingDelta(dx: 0, dy: 0, shift: true) == nil)
        // A 10-line flick of it switches, as a sideways one does.
        var wheel = WheelSpaceSwitch()
        #expect(wheel.step(dx: WheelSpaceSwitch.pagingDelta(dx: 0, dy: -10, shift: true)!, inverted: false, at: 1) == 1)
    }

    /// Smoothing tools (Vorssaint, Mos) send a side wheel's notch as small precise events with no gesture phase
    /// (#746). Those page by AppKit's line equivalent (`deltaX`); a trackpad's or Magic Mouse's phased events stay
    /// the swipe's, and a smoothed vertical wheel scrolls the list.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/746"))
    func aSmoothedSideWheelPagesInLines() {
        func lines(precise: Bool = true, phased: Bool = false, dx: CGFloat, dy: CGFloat = 0, lineDX: CGFloat = 0,
                   shift: Bool = false) -> CGFloat? {
            WheelSpaceSwitch.sidebarLines(precise: precise, phased: phased, scrollingDX: dx, scrollingDY: dy,
                                          lineDX: lineDX, shift: shift)
        }
        // A smoothed sideways notch: its line equivalent, in its direction.
        #expect(lines(dx: -5, lineDX: -0.5) == -0.5)
        #expect(lines(dx: 5, lineDX: 0.5) == 0.5)
        // Three such frames add up to a switch, as a flick of a plain wheel does.
        var wheel = WheelSpaceSwitch()
        let steps = (0..<3).map { wheel.step(dx: lines(dx: -5, lineDX: -0.5) ?? 0, inverted: false, at: 1 + Double($0) * 0.01) }
        #expect(steps == [0, 0, 1])
        // A trackpad or Magic Mouse swipe (phased, or its momentum) stays the swipe's.
        #expect(lines(phased: true, dx: -5, lineDX: -0.5) == nil)
        // A smoothed vertical wheel scrolls the list.
        #expect(lines(dx: 0, dy: 5, lineDX: 0) == nil)
        // A plain wheel keeps its rule (#93, #925).
        #expect(lines(precise: false, dx: 2) == 2)
        #expect(lines(precise: false, dx: 0, dy: -2) == nil)
        #expect(lines(precise: false, dx: 0, dy: -2, shift: true) == -2)
    }

    /// A Wacom pen's Pan/Scroll button dragged sideways over the sidebar sends line-unit wheel events that carry a
    /// gesture phase. Up to 0.1.59 they paged spaces like any sideways wheel (Arc switches on them too); 0.1.60 handed
    /// every phased event to the trackpad's swipe (#746), which only follows pixel deltas, so the pen did nothing (#1083).
    /// Only a precise phased event is the swipe's; a phased line event pages like a wheel again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1083"))
    func aPhasedLineWheelPagesLikeAWheel() {
        func lines(precise: Bool, phased: Bool, dx: CGFloat, dy: CGFloat = 0, lineDX: CGFloat = 0) -> CGFloat? {
            WheelSpaceSwitch.sidebarLines(precise: precise, phased: phased, scrollingDX: dx, scrollingDY: dy,
                                          lineDX: lineDX, shift: false)
        }
        #expect(lines(precise: false, phased: true, dx: -3) == -3, "the pen's sideways drag pages")
        #expect(lines(precise: false, phased: true, dx: 2) == 2)
        #expect(lines(precise: false, phased: true, dx: 0, dy: -3) == nil, "the pen's vertical drag scrolls the list")
        #expect(lines(precise: true, phased: true, dx: -5, lineDX: -0.5) == nil, "a trackpad swipe stays the swipe's")
        var wheel = WheelSpaceSwitch()
        #expect(wheel.step(dx: lines(precise: false, phased: true, dx: -3) ?? 0, inverted: false, at: 1) == 1,
                "one pen drag of three lines switches a space")
    }

    /// Settings ▸ Advanced ▸ "Swipe between spaces in the sidebar" off stopped a trackpad's or Magic Mouse's swipe
    /// (0.1.61), but a mouse's sideways wheel, Shift + wheel and a smoothing tool's sideways events still paged
    /// spaces: the wheel path never read the switch (#1003, reported again on 0.1.62). Off, no wheel pages; every
    /// one of them is left to the list, as over a sidebar with one space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1003"))
    func swipeBetweenSpacesOffStopsTheWheel() {
        func lines(precise: Bool = false, phased: Bool = false, dx: CGFloat, dy: CGFloat = 0, lineDX: CGFloat = 0,
                   shift: Bool = false, swipeOff: Bool) -> CGFloat? {
            WheelSpaceSwitch.sidebarLines(precise: precise, phased: phased, scrollingDX: dx, scrollingDY: dy,
                                          lineDX: lineDX, shift: shift, swipeOff: swipeOff)
        }
        // On: as before.
        #expect(lines(dx: -3, swipeOff: false) == -3, "a sideways wheel pages")
        #expect(lines(dx: 0, dy: -2, shift: true, swipeOff: false) == -2, "Shift + wheel pages")
        #expect(lines(precise: true, dx: -4, lineDX: -0.4, swipeOff: false) == -0.4, "a smoothed sideways wheel pages")
        #expect(lines(phased: true, dx: -3, swipeOff: false) == -3, "a pen's sideways drag pages")
        // Off: none of them.
        #expect(lines(dx: -3, swipeOff: true) == nil, "a sideways wheel scrolls the list")
        #expect(lines(dx: 0, dy: -2, shift: true, swipeOff: true) == nil, "Shift + wheel scrolls the list")
        #expect(lines(precise: true, dx: -4, lineDX: -0.4, swipeOff: true) == nil, "a smoothed sideways wheel")
        #expect(lines(phased: true, dx: -3, swipeOff: true) == nil, "a pen's sideways drag")
    }
}
