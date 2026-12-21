import CraCore
import Testing

/// How a window shows a page another window has (#2290): Arc's dimmed snapshot, not Cra's heavy blur.
struct PageElsewhereLookTests {
    /// What the window shows over its backdrop: the page's snapshot at the look's opacity, the backdrop through the rest.
    private func shown(page: Double, backdrop: Double, look: PageElsewhere.Look) -> Double {
        page * look.snapshotOpacity + backdrop * (1 - look.snapshotOpacity)
    }

    /// Arc 1.178, live 21 Dec 2026: one tab selected in two windows, both captured by window id. In the window without
    /// the page its white background read 231 229 212 and its black heading 76 73 60, over a sidebar of 204 185 146:
    /// the snapshot at 0.6 over the window's own backdrop, sharp. The reporter's dark space gives the same 0.6.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2290"))
    func arcDimsTheSnapshotOverTheBackdrop() {
        let look = PageElsewhere.look(videoAway: false)
        #expect(!look.blurs, "the snapshot stays sharp: Arc's text reads as crisp as the live page's")
        #expect(look.backdropShows, "the window's backdrop shows through, not the page's own fill")
        let sidebar = (204.0, 185.0, 146.0), white = (231.0, 229.0, 212.0), black = (76.0, 73.0, 60.0)
        for (page, measured, backdrop) in [(255.0, white.0, sidebar.0), (255, white.1, sidebar.1), (255, white.2, sidebar.2),
                                           (0, black.0, sidebar.0), (0, black.1, sidebar.1), (0, black.2, sidebar.2)] {
            #expect(abs(shown(page: page, backdrop: backdrop, look: look) - measured) <= 7,
                    "page \(page) over \(backdrop) reads \(measured) in Arc")
        }
    }

    /// The full-screen video stand-in (Cra's own, not Arc's) keeps its blurred snapshot under its card.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2290"))
    func aVideoAwayKeepsItsBlur() {
        let look = PageElsewhere.look(videoAway: true)
        #expect(look.blurs && look.snapshotOpacity == 1 && !look.backdropShows)
    }
}
