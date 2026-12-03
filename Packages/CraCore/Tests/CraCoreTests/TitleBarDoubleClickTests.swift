import CraCore
import Testing

/// #685: a double click on the toolbar's empty part does what macOS does for a title bar, as the sidebar's top does.
struct TitleBarDoubleClickTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/685"))
    func followsTheSystemSetting() {
        #expect(TitleBarDoubleClick(setting: nil) == .zoom)
        #expect(TitleBarDoubleClick(setting: "Maximize") == .zoom)
        #expect(TitleBarDoubleClick(setting: "Fill") == .zoom)
        #expect(TitleBarDoubleClick(setting: "Minimize") == .minimize)
        #expect(TitleBarDoubleClick(setting: "None") == .nothing)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/685"))
    func onlyTheSecondClickOfADoubleClick() {
        #expect(TitleBarDoubleClick.runs(clickCount: 2, dragged: false))
        #expect(!TitleBarDoubleClick.runs(clickCount: 1, dragged: false), "a single click focuses the pane")
        #expect(!TitleBarDoubleClick.runs(clickCount: 2, dragged: true), "a drag moves the window")
        #expect(!TitleBarDoubleClick.runs(clickCount: 3, dragged: false))
    }
}

/// A double click on the strip above the card zoomed the window and straight back once a click on the window's top edge
/// had gone to AppKit: the strip took the presses, and the release went on to AppKit's title bar (3 Dec 2026).
struct TitleStripPressTests {
    /// What the window keeps of each event, in order.
    private func kept(_ events: [TitleStripPress.Event]) -> [Bool] {
        var press = TitleStripPress()
        return events.map { press.keeps($0) }
    }

    @Test func thePressTheStripTookKeepsItsDragsAndRelease() {
        #expect(kept([.press(takenByStrip: true), .drag, .release]) == [true, true, true],
                "the double click's release stays away from AppKit's title bar")
        #expect(kept([.press(takenByStrip: true), .release, .release]) == [true, true, false], "one release per press")
    }

    @Test func otherPressesGoOnAsBefore() {
        #expect(kept([.press(takenByStrip: false), .drag, .release]) == [false, false, false],
                "the top edge's press goes to AppKit, which resizes")
        #expect(kept([.release]) == [false])
    }

    @Test func aWindowDragThatSwallowedItsReleaseEndsAtTheNextPress() {
        // performDrag: the window server may keep the release, so the toolbar's own click after it gets its release.
        #expect(kept([.press(takenByStrip: true), .press(takenByStrip: false), .release]) == [true, false, false])
    }
}
