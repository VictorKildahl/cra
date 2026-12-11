import CraCore
import Testing

struct DialogHostTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1519"))
    func theFloatingSidebarsPanelHandsItToItsWindow() {
        #expect(DialogHost.hangsOnParent(isPanel: true, hasParent: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1519"), arguments: [(false, false), (false, true), (true, false)])
    func aWindowOfItsOwnKeepsIt(isPanel: Bool, hasParent: Bool) {
        // A browser window, a Little Window, a window that is a child of another (none is a panel), a free panel.
        #expect(!DialogHost.hangsOnParent(isPanel: isPanel, hasParent: hasParent))
    }
}
