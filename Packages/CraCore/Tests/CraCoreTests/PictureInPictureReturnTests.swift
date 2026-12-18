import Testing
@testable import CraCore

struct PictureInPictureReturnTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1844"))
    func theSidebarGoesOverTheSystemWindowWhileTheVideoComesBack() {
        let level = PictureInPictureReturn.sidebarLevel(returning: true, sidebarOut: true, appActive: true, normal: 0)
        #expect(level > PictureInPictureReturn.systemWindowLevel)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1844"))
    func otherwiseItKeepsItsLevel() {
        #expect(PictureInPictureReturn.sidebarLevel(returning: false, sidebarOut: true, appActive: true, normal: 0) == 0)
        // Away, nothing comes over it: it stays where it was.
        #expect(PictureInPictureReturn.sidebarLevel(returning: true, sidebarOut: false, appActive: true, normal: 0) == 0)
        // Another app in front: the sidebar never shows over its windows.
        #expect(PictureInPictureReturn.sidebarLevel(returning: true, sidebarOut: true, appActive: false, normal: 0) == 0)
    }
}
