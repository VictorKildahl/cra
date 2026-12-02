import CraCore
import Foundation
import Testing

struct EaselMakeSpaceTests {
    private let above = Easel.Item(kind: .rectangle, frame: .init(x: 400, y: 100, width: 200, height: 200))
    private let crossed = Easel.Item(kind: .ellipse, frame: .init(x: 300, y: 350, width: 200, height: 200))
    private let below = Easel.Item(kind: .arrow(from: .init(100, 700), to: .init(300, 760)), frame: .init(x: 100, y: 700, width: 200, height: 60))

    /// Arc 1.175: dragging the handle across a shape moved it by the drag, and so did dragging a line above it; what is
    /// above the line stays (#1059).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1059"))
    func theLineMovesWhatItCrossesAndWhatIsBelow() {
        let easel = Easel(items: [above, crossed, below])
        #expect(easel.movedBySpace(at: 450) == [crossed.id, below.id])
        #expect(easel.movedBySpace(at: 320) == [crossed.id, below.id], "a line between them moves only what is below")
        #expect(easel.movedBySpace(at: 800).isEmpty)
        let made = easel.makingSpace(at: 450, by: 60)
        #expect(made.items[0].frame == above.frame)
        #expect(made.items[1].frame.y == 410)
        #expect(made.items[2].kind == .arrow(from: .init(100, 760), to: .init(300, 820)), "an arrow's ends move with it")
        #expect(easel.makingSpace(at: 450, by: -40).items[1].frame.y == 310, "dragged up, the room closes")
    }

    /// The handle shows with the pointer at the canvas's left edge (Arc: 8 pt in, not 100 pt in), and its size stays the
    /// same on screen at any zoom (#1059).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1059"))
    func theHandleShowsAtTheLeftEdgeAtAnyZoom() {
        #expect(Easel.SpaceHandle.reaches(x: 108, edge: 100))
        #expect(Easel.SpaceHandle.reaches(x: 120, edge: 100), "over the handle itself")
        #expect(!Easel.SpaceHandle.reaches(x: 200, edge: 100))
        #expect(!Easel.SpaceHandle.reaches(x: 90, edge: 100))
        #expect(!Easel.SpaceHandle.reaches(x: 120, edge: 100, scale: 2), "zoomed in, 20 canvas points are 40 on screen")
        #expect(Easel.SpaceHandle.frame(edge: 0, y: 300) == .init(x: 11.5, y: 293.5, width: 13, height: 13))
        #expect(Easel.SpaceHandle.frame(edge: 0, y: 300, scale: 0.5) == .init(x: 23, y: 287, width: 26, height: 26))
    }
}
