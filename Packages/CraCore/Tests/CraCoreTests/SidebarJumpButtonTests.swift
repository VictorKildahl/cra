import CraCore
import Testing

struct SidebarJumpButtonTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func theJumpButtonIsArcsDisc() {
        #expect(SidebarJumpButton.diameter == 28)
        #expect(SidebarJumpButton.inset == 7)
        #expect(SidebarJumpButton.fill == 0xEDEDF0)
        #expect(SidebarJumpButton.arrow == 0x252528)
        // About 7 % larger under the pointer, 7 % smaller pressed; pressed wins.
        #expect(abs(SidebarJumpButton.scale(hovered: true, pressed: false) * 28 - 30.1) < 0.2)
        #expect(abs(SidebarJumpButton.scale(hovered: true, pressed: true) * 28 - 26.0) < 0.2)
        #expect(SidebarJumpButton.scale(hovered: false, pressed: false) == 1)
        // Arc's 0.2 s scroll, not Cra's 0.45 s.
        #expect(SidebarJumpButton.scrollDuration == 0.2)
        // The tip is the tab's title.
        #expect(SidebarJumpButton.tip(tabTitle: "VictorKildahl/cra: The open-source Arc") == "VictorKildahl/cra: The open-source Arc")
        #expect(SidebarJumpButton.tip(tabTitle: "  ") == nil)
        #expect(SidebarJumpButton.tip(tabTitle: nil) == nil)
        let c = SidebarJumpButton.components(0xEDEDF0)
        #expect(c.r == 237.0 / 255 && c.b == 240.0 / 255)
    }
}
