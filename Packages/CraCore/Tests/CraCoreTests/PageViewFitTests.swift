import CoreGraphics
import CraCore
import Testing

/// A page's view fills the container Cra sizes to its card's page area; one left off by Chromium is named so Cra can
/// put it back and say so in cra.log (GitHub #1037: the toolbar covered the top of YouTube until Cra quit).
struct PageViewFitTests {
    let area = CGRect(x: 0, y: 0, width: 2560, height: 1048)

    /// Filling the container, or within half a point of it, is no misfit.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1037"))
    func aFillingViewIsNoMisfit() {
        #expect(PageViewFit.misfit(frame: area, container: area) == nil)
        #expect(PageViewFit.misfit(frame: CGRect(x: 0, y: 0.25, width: 2560, height: 1047.9), container: area) == nil)
    }

    /// The same size 12 pt up: its top 12 pt under the toolbar, the reporter's YouTube. Autoresizing alone keeps
    /// that offset at every window size, so it has to be named and put back.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1037"))
    func aViewAboveItsContainerIsAMisfit() {
        let up = CGRect(x: 0, y: 12, width: 2560, height: 1048)
        #expect(PageViewFit.misfit(frame: up, container: area) == "at 0,12 2560x1048 in 2560x1048")
    }

    /// Chromium's WebContentsViewMac::Resize keeps the view's top edge and changes its size: taller than the page
    /// area, its bottom hangs below the card.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1037"))
    func aResizedViewIsAMisfit() {
        let resized = CGRect(x: 0, y: -12, width: 2560, height: 1060)
        #expect(PageViewFit.misfit(frame: resized, container: area) == "at 0,-12 2560x1060 in 2560x1048")
        #expect(PageViewFit.misfit(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), container: area) == "at 0,0 1280x800 in 2560x1048")
    }

    /// A container away from the origin (any superview) compares the view against it, not against zero.
    @Test func comparesAgainstTheContainersOwnBounds() {
        let container = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(PageViewFit.misfit(frame: CGRect(x: 0, y: 0, width: 800, height: 600), container: container) == nil)
        #expect(PageViewFit.misfit(frame: CGRect(x: 0, y: 0.5, width: 800, height: 600), container: container) == "at 0,0.5 800x600 in 800x600")
    }
}
