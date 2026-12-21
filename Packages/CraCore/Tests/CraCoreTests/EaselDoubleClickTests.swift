import CraCore
import Testing

/// Arc 1.178.2 (#2244, checked live 21 Dec 2026): a double-click on an empty spot of an easel starts a text box there,
/// picked and ready to type ("Start typing to enter text"), with the Pointer tool still on. Cra did nothing.
struct EaselDoubleClickTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2244"))
    func aDoubleClickOnEmptyCanvasStartsText() {
        #expect(Easel.startsText(clickCount: 2, tool: .pointer, onItem: false, extending: false))
        #expect(!Easel.startsText(clickCount: 1, tool: .pointer, onItem: false, extending: false), "one click starts a selection box")
        #expect(!Easel.startsText(clickCount: 2, tool: .pointer, onItem: true, extending: false), "on an item it edits or opens the item")
        #expect(!Easel.startsText(clickCount: 2, tool: .pointer, onItem: false, extending: true), "⌘ or ⇧ held, it picks")
        for tool in Easel.Tool.allCases where tool != .pointer {
            #expect(!Easel.startsText(clickCount: 2, tool: tool, onItem: false, extending: false), "\(tool) draws instead")
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2244"))
    func theBoxStartsWhereTheTextToolPutsOne() {
        // Arc: the box's left edge at the point, the box centred on it from top to bottom; the Text tool's click too.
        let box = Easel.newText(at: .init(300, 400))
        #expect(box.kind == .text("", size: 18))
        #expect(box.frame == .init(x: 300, y: 388, width: Easel.textMinWidth, height: 26))
        #expect(Easel.newText(at: .init(300, 400)).id != box.id, "a new item each time")
        #expect(Easel.textPlaceholder == "Start typing to enter text", "Arc 1.178.2's words in an empty box")
    }
}
