import Foundation
import Testing
@testable import CraCore

/// The pointer over an Easel's items, as Arc 1.178.2 shows it (#2247): a hand over anything a press would move,
/// and a text box that isn't picked outlined tightly round its text.
@Suite struct EaselHoverTests {
    let note = Easel.Item(kind: .text("text", size: 18), frame: .init(x: 100, y: 100, width: 240, height: 27))
    let shape = Easel.Item(kind: .rectangle, frame: .init(x: 400, y: 100, width: 120, height: 200))

    @Test(.bug("https://github.com/crabrowser/cra/issues/2247"))
    func everyItemShowsTheHandWithThePointerTool() {
        let easel = Easel(items: [note, shape])
        #expect(easel.handAreas(tool: .pointer) == [note.frame, shape.frame])
        for tool in Easel.Tool.allCases where tool != .pointer {
            #expect(easel.handAreas(tool: tool).isEmpty, "\(tool) draws instead of moving")
        }
        #expect(Easel().handAreas(tool: .pointer).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2247"))
    func aTextBoxIsOutlinedRoundItsTextNotItsBox() {
        let tight = Easel.hoverOutline(of: note, longestLine: 30, visibleHeight: 27, picked: [], editing: nil, tool: .pointer)
        #expect(tight == .init(x: 100, y: 100, width: 30 + Easel.textPadding, height: 27), "as wide as the text and its padding")
        // Text that fills or wraps in its box: the box.
        #expect(Easel.hoverOutline(of: note, longestLine: 400, visibleHeight: 27, picked: [], editing: nil, tool: .pointer) == note.frame)
        // Nothing measured (an empty box): the box, never a sliver.
        #expect(Easel.hoverOutline(of: note, longestLine: 0, visibleHeight: 0, picked: [], editing: nil, tool: .pointer) == note.frame)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2247"))
    func onlyAnUnpickedTextBoxUnderThePointerToolIsOutlined() {
        #expect(Easel.hoverOutline(of: note, longestLine: 30, visibleHeight: 27, picked: [note.id], editing: nil, tool: .pointer) == nil,
                "picked, it has its own outline round the whole box")
        #expect(Easel.hoverOutline(of: note, longestLine: 30, visibleHeight: 27, picked: [shape.id], editing: nil, tool: .pointer) != nil,
                "another item picked doesn't matter")
        #expect(Easel.hoverOutline(of: note, longestLine: 30, visibleHeight: 27, picked: [], editing: note.id, tool: .pointer) == nil, "being typed in")
        #expect(Easel.hoverOutline(of: note, longestLine: 30, visibleHeight: 27, picked: [], editing: nil, tool: .text) == nil, "another tool")
        #expect(Easel.hoverOutline(of: shape, longestLine: 30, visibleHeight: 27, picked: [], editing: nil, tool: .pointer) == nil,
                "shapes and pictures get the hand alone")
        #expect(Easel.hoverOutline(of: nil, longestLine: 30, visibleHeight: 27, picked: [], editing: nil, tool: .pointer) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2247"))
    func emptyLinesBelowTheTextAreLeftOut() {
        // Arc 1.178.2: a text box with three empty lines under its last word is outlined down to that word only.
        #expect(Easel.visibleText("text box\ntext box\n\n\n") == "text box\ntext box")
        #expect(Easel.visibleText("one\n  \n\t\n") == "one", "lines of spaces are empty too")
        #expect(Easel.visibleText("one\n\ntwo") == "one\n\ntwo", "an empty line between two kept")
        #expect(Easel.visibleText("  indented") == "  indented")
        let tall = Easel.Item(kind: .text("text\n\n\n", size: 18), frame: .init(x: 100, y: 100, width: 240, height: 104))
        let outline = Easel.hoverOutline(of: tall, longestLine: 30, visibleHeight: 27, picked: [], editing: nil, tool: .pointer)
        #expect(outline == .init(x: 100, y: 100, width: 30 + Easel.textPadding, height: 27), "down to the last word")
        // Never taller than the box, never shorter than a line.
        #expect(Easel.hoverOutline(of: tall, longestLine: 30, visibleHeight: 500, picked: [], editing: nil, tool: .pointer)?.height == 104)
        #expect(Easel.hoverOutline(of: tall, longestLine: 30, visibleHeight: 3, picked: [], editing: nil, tool: .pointer)?.height
                == Easel.textLineHeight(size: 18))
    }

    /// The image editor (#2154): the shape a click would pick, in front of what is under it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func onACaptureTheShapeAClickWouldPickIsOutlined() {
        let ring = Easel.Item(kind: .ellipse, frame: .init(x: 420, y: 120, width: 40, height: 40))
        let arrow = Easel.Item(kind: .arrow(from: .init(0, 0), to: .init(50, 50)), frame: .init(x: 0, y: 0, width: 50, height: 50))
        let line = Easel.Item(kind: .freehand([.init(0, 300), .init(50, 350)]), frame: .init(x: 0, y: 300, width: 50, height: 50))
        let easel = Easel(items: [note, shape, ring, arrow, line])
        func hovered(_ x: Double, _ y: Double, picked: [UUID] = [], tool: Easel.Tool = .pointer) -> UUID? {
            easel.hoveredShape(at: .init(x, y), picked: picked, tool: tool)
        }
        #expect(hovered(410, 250) == shape.id && hovered(20, 20) == arrow.id && hovered(20, 320) == line.id)
        #expect(hovered(440, 140) == ring.id, "the one in front")
        #expect(hovered(440, 140, picked: [ring.id]) == nil, "picked, it has its own outline")
        #expect(hovered(440, 140, picked: [shape.id]) == ring.id, "another one picked doesn't matter")
        #expect(hovered(110, 110) == nil, "a text has its band's outline")
        #expect(hovered(900, 900) == nil && easel.hoveredShape(at: nil, picked: [], tool: .pointer) == nil)
        #expect(hovered(440, 140, tool: .ellipse) == nil, "a tool that draws")
    }
}
