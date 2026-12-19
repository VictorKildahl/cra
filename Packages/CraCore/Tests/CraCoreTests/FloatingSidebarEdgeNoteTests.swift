import Testing
@testable import CraCore

struct FloatingSidebarEdgeNoteTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2001"))
    func aCoveredEdgeIsSaidOnceAPush() {
        var note = FloatingSidebarEdgeNote()
        let cover = FloatingSidebarEdgeNote.Block.covered(by: "Some App (layer 3)")
        #expect(note.sample(inStrip: true, block: cover) == cover)
        #expect(note.sample(inStrip: true, block: cover) == nil)
        #expect(note.sample(inStrip: true, block: cover) == nil)
        // The pointer leaves the strip and comes back: a new push, said again.
        #expect(note.sample(inStrip: false, block: nil) == nil)
        #expect(note.sample(inStrip: true, block: cover) == cover)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2001"))
    func aNewReasonInTheSamePushIsSaidToo() {
        var note = FloatingSidebarEdgeNote()
        #expect(note.sample(inStrip: true, block: .waitsForMove) == .waitsForMove)
        #expect(note.sample(inStrip: true, block: .busy) == .busy)
        #expect(note.sample(inStrip: true, block: .busy) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2001"))
    func anEdgeThatWorksSaysNothing() {
        var note = FloatingSidebarEdgeNote()
        #expect(note.sample(inStrip: true, block: nil) == nil)
        #expect(note.sample(inStrip: false, block: .busy) == nil)
        // Once the sidebar came out, the next blocked push is said again.
        #expect(note.sample(inStrip: true, block: .busy) == .busy)
        #expect(note.sample(inStrip: true, block: nil) == nil)
        #expect(note.sample(inStrip: true, block: .busy) == .busy)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2001"))
    func theReasonsReadPlainly() {
        #expect(FloatingSidebarEdgeNote.Block.covered(by: "Dock (layer 20)").text == "covered by Dock (layer 20)")
        #expect(FloatingSidebarEdgeNote.Block.waitsForMove.text == "waits for the pointer to move")
    }
}
