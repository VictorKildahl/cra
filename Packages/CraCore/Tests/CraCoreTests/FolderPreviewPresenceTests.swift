import CraCore
import Testing

/// A folder's preview hanging from a floating sidebar that went away (GitHub #1527).
struct FolderPreviewPresenceTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1527"))
    func aPreviewStillHangingFromAHiddenSidebarIsTakenAway() {
        #expect(FolderPreviewPresence.hasPanelToTakeAway(open: true, visible: true, attached: true), "an open preview")
        #expect(FolderPreviewPresence.hasPanelToTakeAway(open: false, visible: false, attached: true),
                "off screen with the floating sidebar, but still hanging from it: it would come back with the next reveal")
        #expect(FolderPreviewPresence.hasPanelToTakeAway(open: false, visible: true, attached: true),
                "back on screen with the sidebar, with no folder open any more")
        #expect(!FolderPreviewPresence.hasPanelToTakeAway(open: false, visible: false, attached: false), "already gone")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1527"))
    func offScreenItGoesWithoutAFade() {
        #expect(FolderPreviewPresence.goesAtOnce(visible: false))
        #expect(!FolderPreviewPresence.goesAtOnce(visible: true), "on screen it fades as Arc's does")
    }
}
