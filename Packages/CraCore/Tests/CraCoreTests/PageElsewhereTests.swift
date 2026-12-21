import Foundation
import Testing
@testable import CraCore

@Suite struct PageElsewhereTests {
    let one = UUID(), two = UUID()

    /// Steps from #1499: tab A open in both windows, the second window selects it (the first blurs), then switches to
    /// tab B. The second window still holds A's page in the background; the first must show it again, as Arc does.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1499"))
    func theBlurGoesOnceTheOtherWindowSwitchesAway() {
        let shownThere = [PageElsewhere.Window(id: one, shows: true, holdsPage: false),
                          PageElsewhere.Window(id: two, shows: true, holdsPage: true)]
        #expect(PageElsewhere.blurs(in: one, windows: shownThere, activeWindow: two))
        let switchedAway = [PageElsewhere.Window(id: one, shows: true, holdsPage: false),
                            PageElsewhere.Window(id: two, shows: false, holdsPage: true)]
        #expect(!PageElsewhere.blurs(in: one, windows: switchedAway, activeWindow: two))
    }

    /// The window in use, or the one holding the page, never blurs; with nobody holding it, the window in use gets
    /// it, else the first window showing it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1499"))
    func whoKeepsThePage() {
        let both = [PageElsewhere.Window(id: one, shows: true, holdsPage: false),
                    PageElsewhere.Window(id: two, shows: true, holdsPage: false)]
        #expect(!PageElsewhere.blurs(in: two, windows: both, activeWindow: two))
        #expect(PageElsewhere.blurs(in: one, windows: both, activeWindow: two))
        #expect(!PageElsewhere.blurs(in: one, windows: both, activeWindow: nil))
        #expect(PageElsewhere.blurs(in: two, windows: both, activeWindow: nil))
        // Holding it in the background while another window in use shows it: that one takes it.
        let held = [PageElsewhere.Window(id: one, shows: true, holdsPage: true),
                    PageElsewhere.Window(id: two, shows: true, holdsPage: false)]
        #expect(!PageElsewhere.blurs(in: one, windows: held, activeWindow: two))
        #expect(!PageElsewhere.blurs(in: two, windows: held, activeWindow: two))
    }

    /// The window in use switches away from a tab another window has open: that window gets the page back, and with it
    /// it took the keys, became the window in use, and ⌘T opened there (#1499, mareszhar). Only the window in use focuses.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1499")) func aWindowGettingItsPageBackLeavesTheKeys() {
        #expect(!PageElsewhere.focusesPage(requested: true, windowInUse: false))
        #expect(PageElsewhere.focusesPage(requested: true, windowInUse: true))
        #expect(!PageElsewhere.focusesPage(requested: false, windowInUse: true), "the command bar open, a rename: no focus as before")
    }

    /// Arc's window without the page shows its snapshot sharp under a 40% dark tint, with no card over it (#2290, Arc
    /// screenshot: a white page reads 160,157,164). Cra blurred it hard and put an "Open in another window" card over
    /// it. A full-screen video in its own Space keeps Cra's blur and card (not in Arc).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2290")) func aPageInAnotherWindowShowsSharpAndDimmedWithNoCard() {
        let elsewhere = PageElsewhere.standIn(videoInItsOwnSpace: false, fullSize: true)
        #expect(elsewhere.blur == 0, "Arc's snapshot isn't blurred")
        #expect(elsewhere.dim == 0.4)
        #expect(!elsewhere.card, "Arc puts no card over it")
        let thumbnail = PageElsewhere.standIn(videoInItsOwnSpace: false, fullSize: false)
        #expect(thumbnail.blur > 0 && !thumbnail.card, "the switcher's thumbnail, until the full capture comes, stays blurred")
        let video = PageElsewhere.standIn(videoInItsOwnSpace: true, fullSize: true)
        #expect(video.blur > 0 && video.card, "the video's stand-in says where the video is and how to get out")
    }
}
