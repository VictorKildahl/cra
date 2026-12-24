import CoreGraphics
import CraCore
import Foundation
import Testing

/// The sidebar dock's space icons, as Arc 1.171 draws them (#252: dots for spaces with no icon).
struct SpaceDockTests {
    /// A 300 pt sidebar leaves 217 pt between the Library and + buttons.
    static let room: CGFloat = 217

    /// While a swipe is held, the departing Space's icon dims and only its neighbor lights up.
    @Test func draggedPageLightsOnlyItsNeighbor() throws {
        let forward = try #require(SpaceDock.swipeInk(from: 1, count: 4, offset: 0.25))
        #expect(forward.neighbor == 2)
        #expect(forward.progress == 0.25)
        let reverse = try #require(SpaceDock.swipeInk(from: 1, count: 4, offset: -0.5))
        #expect(reverse.neighbor == 0)
        #expect(reverse.progress == 0.5)
        #expect(SpaceDock.swipeInk(from: 1, count: 4, offset: 1.4)?.progress == 1)
        #expect(SpaceDock.swipeInk(from: 0, count: 4, offset: -0.2) == nil)
        #expect(SpaceDock.swipeInk(from: 3, count: 4, offset: 0.2) == nil)
        #expect(SpaceDock.swipeInk(from: 0, count: 1, offset: 0.2) == nil)
        #expect(SpaceDock.swipeInk(from: 0, count: 4, offset: 0) == nil)
    }

    /// Arc's widths with 4, 12, 16 and 22 spaces (31 Oct 2026): 34 pt each until the share drops
    /// under 22, then the open space keeps 22 and the rest split what is left in half points.
    @Test func cellWidthsMatchArc() {
        #expect(SpaceDock.widths(count: 4, open: 1, room: Self.room) == [34, 34, 34, 34])
        #expect(SpaceDock.widths(count: 12, open: 0, room: Self.room) == [22] + Array(repeating: 17.5, count: 11))
        #expect(Set(SpaceDock.widths(count: 16, open: 3, room: Self.room)) == [22, 13])
        #expect(Set(SpaceDock.widths(count: 22, open: 21, room: Self.room)) == [22, 9])
        #expect(SpaceDock.widths(count: 1, open: 0, room: 10) == [10], "one space is never squeezed")
        #expect(SpaceDock.widths(count: 0, open: nil, room: Self.room).isEmpty)
    }

    @Test func squeezedOnlyBelowTheOpenCellsWidth() {
        #expect(!SpaceDock.isSqueezed(count: 9, room: Self.room), "9 spaces get 24 pt each")
        #expect(SpaceDock.isSqueezed(count: 10, room: Self.room), "10 spaces would get 21.5 pt")
        #expect(!SpaceDock.isSqueezed(count: 1, room: 5))
    }

    /// A space with no icon is an 8 pt dot; emoji and symbols draw themselves (#252).
    @Test(.bug("https://github.com/crabrowser/cra/issues/252"))
    func aSpaceWithNoIconIsADot() {
        #expect(SpaceDock.mark(for: .none, isOpen: false, squeezed: false) == .dot(diameter: 8))
        #expect(SpaceDock.mark(for: .none, isOpen: true, squeezed: false) == .dot(diameter: 8))
        #expect(SpaceDock.mark(for: .emoji("🍕"), isOpen: false, squeezed: false) == .emoji("🍕"))
        #expect(SpaceDock.mark(for: .symbol("star.fill"), isOpen: false, squeezed: false) == .symbol("star.fill"))
    }

    /// In a squeezed dock every space but the open one is a 4 pt dot, whatever its icon; the open
    /// one shows its own icon, or the full-size dot (#252).
    @Test(.bug("https://github.com/crabrowser/cra/issues/252"))
    func aSqueezedDockIsDots() {
        for icon in [SpaceIcon.emoji("🧪"), .symbol("star.fill"), .none] {
            #expect(SpaceDock.mark(for: icon, isOpen: false, squeezed: true) == .dot(diameter: 4))
        }
        #expect(SpaceDock.mark(for: .emoji("🧪"), isOpen: true, squeezed: true) == .emoji("🧪"))
        #expect(SpaceDock.mark(for: .none, isOpen: true, squeezed: true) == .dot(diameter: 8))
    }

    /// Arc 1.171 (10 Nov 2026, 12 spaces): hovering a squeezed dot gives that space the wide cell
    /// and its icon, an icon-less space its 8 pt dot, lit; the open space becomes a plain 4 pt dot
    /// until the pointer leaves (#252, erkage).
    @Test(.bug("https://github.com/crabrowser/cra/issues/252"))
    func aHoveredSqueezedDotTakesTheWideCell() {
        let open = 0, mail = 2, plain = 4
        #expect(SpaceDock.wide(open: open, hovered: nil) == open)
        #expect(SpaceDock.wide(open: open, hovered: mail) == mail)
        #expect(SpaceDock.widths(count: 12, open: SpaceDock.wide(open: open, hovered: mail), room: Self.room)
                == [17.5, 17.5, 22] + Array(repeating: 17.5, count: 9))
        let wide = SpaceDock.wide(open: open, hovered: mail)
        #expect(SpaceDock.mark(for: .emoji("📮"), isOpen: mail == wide, squeezed: true) == .emoji("📮"))
        #expect(SpaceDock.mark(for: .emoji("🧑‍💻"), isOpen: open == wide, squeezed: true) == .dot(diameter: 4))
        #expect(SpaceDock.mark(for: .none, isOpen: plain == SpaceDock.wide(open: open, hovered: plain), squeezed: true)
                == .dot(diameter: 8))
        #expect(SpaceDock.isLit(isOpen: false, hovered: true, pressed: false, isWide: true, squeezed: true))
        #expect(!SpaceDock.isLit(isOpen: true, hovered: false, pressed: false, isWide: false, squeezed: true),
                "the open space's dot takes the others' ink while another is hovered")
        #expect(SpaceDock.isLit(isOpen: true, hovered: false, pressed: false, isWide: true, squeezed: true))
        #expect(SpaceDock.isLit(isOpen: true, hovered: false, pressed: false, isWide: false, squeezed: false),
                "a dock with room keeps the open space lit")
    }

    /// Arc's dot ink over the sidebar: 50 % for the open space, 25 % (light) or 18 % (dark) for
    /// the others (#252).
    @Test(.bug("https://github.com/crabrowser/cra/issues/252"))
    func dotInk() {
        #expect(SpaceDock.dotAlpha(dark: false, lit: true) == 0.5 && SpaceDock.dotAlpha(dark: true, lit: true) == 0.5)
        #expect(SpaceDock.dotAlpha(dark: false, lit: false) == 0.25)
        #expect(SpaceDock.dotAlpha(dark: true, lit: false) == 0.18)
    }

    /// A picture icon is the cell's mark while it has room, and a dot like any other when squeezed.
    @Test
    func aPictureIsTheMarkUnlessSqueezed() {
        let png = Data([1])
        #expect(SpaceDock.mark(for: .image(png), isOpen: false, squeezed: false) == .image(png))
        #expect(SpaceDock.mark(for: .image(png), isOpen: true, squeezed: true) == .image(png))
        #expect(SpaceDock.mark(for: .image(png), isOpen: false, squeezed: true) == .dot(diameter: SpaceDock.squeezedDotDiameter))
    }

    /// Arc 1.178.2 with 50 and 80 spaces (22 Dec 2026): cells stop shrinking at 8 pt, the open one keeps its 22, and
    /// the row is wider than the room, so it is cut off there (#2429, 80 spaces from Dia ran over both buttons).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2429"))
    func aRowOfManySpacesStopsShrinkingAtEightPoints() {
        for count in [50, 80, 200] {
            let widths = SpaceDock.widths(count: count, open: 3, room: Self.room)
            #expect(widths[3] == 22 && Set(widths) == [22, 8])
            #expect(SpaceDock.overflows(widths, room: Self.room))
        }
        #expect(!SpaceDock.overflows(SpaceDock.widths(count: 25, open: 0, room: Self.room), room: Self.room), "8 pt each")
        #expect(SpaceDock.overflows(SpaceDock.widths(count: 26, open: 0, room: Self.room), room: Self.room))
        #expect(!SpaceDock.overflows([], room: 0))
        #expect(Set(SpaceDock.widthsWhileCreating(count: 80, room: 190)) == [8])
    }

    /// Opening a space scrolls a row that overflows to have it in the middle, never past either end; a row that fits
    /// isn't scrolled (#2429).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2429"))
    func anOverflowingRowHasTheOpenSpaceInTheMiddle() {
        func scroll(_ open: Int) -> CGFloat {
            SpaceDock.scroll(centring: open, SpaceDock.widths(count: 80, open: open, room: Self.room), room: Self.room)
        }
        let end = 79 * 8 + 22 - Self.room
        #expect(scroll(41) == 41 * 8 + 11 - Self.room / 2, "Arc 1.178.2, Next Space to the 42nd of 80")
        #expect(scroll(0) == 0, "the first spaces stay at the Library's end")
        #expect(scroll(12) == 0)
        #expect(scroll(13) == 13 * 8 + 11 - Self.room / 2)
        #expect(scroll(79) == end, "the last space ends at the + button")
        #expect(SpaceDock.scroll(centring: 1, [34, 34], room: Self.room) == 0, "a row that fits never scrolls")
        #expect(SpaceDock.scroll(centring: 80, Array(repeating: 8, count: 80), room: Self.room) == 0)
    }

    /// A dragged tab opens a space after Arc's short rest on its icon, not after Cra's half second (#2320, item 24).
    /// Arc 1.178, measured 20 Dec 2026 from 60 fps frames against the pointer samples: 0.17 to 0.27 s after the pointer
    /// reached the icon. Arc shut down on 22 Dec 2026, so nobody can measure it again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aDraggedTabOpensASpaceInArcsWait() {
        #expect(SpaceDock.dragSwitchDelay == 0.2)
        #expect((0.17...0.27).contains(SpaceDock.dragSwitchDelay), "Arc 1.178, 20 Dec 2026: 0.17 to 0.27 s")
        #expect(SpaceDock.dragSwitchDelay <= 0.205, "#2320: Arc switched within 205 ms")
    }

    /// A tab let go on the icon of the space it is in went to the top of Today. Only what comes from another space moves.
    @Test func aDropOnTheItemsOwnSpaceMovesNothing() {
        let here = ["pinned", "favorite", "folder"]
        #expect(SpaceDock.taken(here, isInSpace: here.contains) == [])
        #expect(SpaceDock.taken(["b", "folder", "a"], isInSpace: here.contains) == ["b", "a"], "the others go, in their order")
        #expect(SpaceDock.taken(["b", "a"], isInSpace: here.contains) == ["b", "a"])
    }

    @Test("A swipe scrolls an overflowing row between its ends", .bug("https://github.com/crabrowser/cra/issues/2429"))
    func aSwipeScrollsAnOverflowingRowBetweenItsEnds() {
        let row = SpaceDock.widths(count: 80, open: 41, room: Self.room), end = 79 * 8 + 22 - Self.room
        #expect(SpaceDock.scroll(to: 240, row, room: Self.room) == 240)
        #expect(SpaceDock.scroll(to: -40, row, room: Self.room) == 0)
        #expect(SpaceDock.scroll(to: 480, row, room: Self.room) == end, "Arc: 240 pt on from the 42nd stops at the last space")
        #expect(SpaceDock.scroll(to: 50, [34, 34], room: Self.room) == 0)
    }
}
