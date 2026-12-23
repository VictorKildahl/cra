import CraCore
import Testing

/// A swipe over the sidebar stays between the spaces while a tab is held in a drag.
struct SidebarSwipeEndsTests {
    @Test func withoutADragBothEndsAreOpen() {
        var ends = SidebarSwipeEnds()
        #expect(ends.library(dragging: false, reveal: nil, inLibrary: false) == .open)
        #expect(ends.library(dragging: false, reveal: 0.4, inLibrary: false) == .open)
        #expect(!ends.closed)
    }

    @Test func aDragClosesBothEnds() {
        var ends = SidebarSwipeEnds()
        #expect(ends.library(dragging: true, reveal: nil, inLibrary: false) == .closed)
        #expect(ends.closed)
    }

    /// The swipe began first: a Library part of the way in doesn't stay there, and doesn't open at the lift.
    @Test func aDragThatBeginsInTheSwipeSendsTheLibraryBack() {
        var ends = SidebarSwipeEnds()
        #expect(ends.library(dragging: false, reveal: 0.6, inLibrary: false) == .open)
        #expect(ends.library(dragging: true, reveal: 0.6, inLibrary: false) == .goesBack(from: 0.6))
    }

    /// Dropped with the fingers still past an end: neither page opens under them. The next swipe is free again.
    @Test func aDragThatEndsInTheSwipeKeepsTheEndsClosed() {
        var ends = SidebarSwipeEnds()
        _ = ends.library(dragging: true, reveal: nil, inLibrary: false)
        #expect(ends.library(dragging: false, reveal: nil, inLibrary: false) == .closed)
        #expect(ends.closed)
        ends = SidebarSwipeEnds()
        #expect(ends.library(dragging: false, reveal: nil, inLibrary: false) == .open)
    }

    /// The Library opened by its key under a drag: the swipe back out of it is not taken away.
    @Test func theSwipeOutOfTheLibraryStays() {
        var ends = SidebarSwipeEnds()
        #expect(ends.library(dragging: true, reveal: 1, inLibrary: true) == .open)
        #expect(ends.closed)
    }
}
