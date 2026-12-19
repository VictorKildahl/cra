import CoreGraphics
import CraCore
import Foundation
import Testing

/// GitHub #531: with the sidebar and the toolbar hidden, the floating sidebar keeps what it opened.
@Suite struct FloatingSidebarKeepOutTests {
    private let now = Date(timeIntervalSinceReferenceDate: 1000)
    /// A floating sidebar's panel: window at x 100, sidebar 264 pt wide plus its 5 pt margin.
    private let panel = CGRect(x: 100, y: 100, width: 269, height: 700)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/531")) func nothingOpenLetsThePointerDecide() {
        #expect(!FloatingSidebarKeepOut().staysOut(now: now))
        #expect(!FloatingSidebarKeepOut(panelFrame: panel).staysOut(now: now))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/531")) func folderPreviewAndSiteControlsKeepIt() {
        #expect(FloatingSidebarKeepOut(folderPreviewOpen: true).staysOut(now: now))
        // The menu lies past the sidebar's leave line: it used to slide away under it.
        #expect(FloatingSidebarKeepOut(siteControlsOpen: true).staysOut(now: now))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1487")) func aPopoverFromItKeepsIt() {
        // Change Space Icon…'s picker is 272 pt wide over a 264 pt sidebar: its right part lies past the leave line.
        #expect(FloatingSidebarKeepOut(panelFrame: panel, popoverOpen: true).staysOut(now: now))
        #expect(!FloatingSidebarKeepOut(panelFrame: panel, popoverOpen: false).staysOut(now: now), "closed, the pointer decides")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1519")) func aSheetOnItsWindowKeepsIt() {
        // Arc 1.176 (the reporter's capture on #1519): Delete Live Folder's confirmation is up, the pointer is over the
        // page, and the floating sidebar is still out under the dim.
        #expect(FloatingSidebarKeepOut(panelFrame: panel, sheetOpen: true).staysOut(now: now))
        #expect(!FloatingSidebarKeepOut(panelFrame: panel, sheetOpen: false).staysOut(now: now), "answered, the pointer decides")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/531")) func waitsForThePopupItAskedFor() {
        let awaited = FloatingSidebarKeepOut(panelFrame: panel, popupAwaitedUntil: now.addingTimeInterval(FloatingSidebarKeepOut.popupWait))
        #expect(awaited.staysOut(now: now))
        #expect(awaited.staysOut(now: now.addingTimeInterval(2.9)))
        // No popup came (an action without one, onClicked): the pointer decides again.
        #expect(!awaited.staysOut(now: now.addingTimeInterval(3)))
        #expect(!awaited.popupArrived)
        #expect(FloatingSidebarKeepOut.popupWait == 3)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/531")) func aPopupHangingFromItKeepsIt() {
        // Under the URL field, right edge on the sliders (x 100 + 264 − 10).
        let fromSidebar = FloatingSidebarKeepOut(popupAnchor: CGPoint(x: 354, y: 740), panelFrame: panel)
        #expect(fromSidebar.staysOut(now: now))
        #expect(fromSidebar.popupArrived)
        // Long after the wait: the popup itself keeps the sidebar, for as long as it is up.
        #expect(fromSidebar.staysOut(now: now.addingTimeInterval(600)))
        // On the panel's edge (1 pt of slack for rounding).
        #expect(FloatingSidebarKeepOut(popupAnchor: CGPoint(x: panel.maxX + 0.5, y: 740), panelFrame: panel).staysOut(now: now))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/531")) func aPopupElsewhereDoesNot() {
        // Under the toolbar at the page's right end (an extension's shortcut): the pointer decides.
        let elsewhere = FloatingSidebarKeepOut(popupAnchor: CGPoint(x: 1200, y: 740), panelFrame: panel)
        #expect(!elsewhere.staysOut(now: now))
        // Once it is up, where it hangs decides, even while the wait would still run.
        var arrived = elsewhere
        arrived.popupAwaitedUntil = now.addingTimeInterval(2)
        #expect(!arrived.staysOut(now: now))
        // No panel to hang from.
        #expect(!FloatingSidebarKeepOut(popupAnchor: CGPoint(x: 354, y: 740)).staysOut(now: now))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/531")) func popupFromTheSidebarHangsUnderItsURLField() {
        let sliders = CGRect(x: 326, y: 748, width: 28, height: 28)
        // Toolbar hidden: under the URL field, right edge on the sliders. It hung at the page's top right.
        #expect(SiteControlsPopupAnchor.fromSidebar(showToolbar: false, openedInPaneBar: false, slidersFrame: sliders,
                                                    urlFieldBottom: 742) == CGPoint(x: 354, y: 742))
        // The toolbar has the sliders: as before, under the toolbar.
        #expect(SiteControlsPopupAnchor.fromSidebar(showToolbar: true, openedInPaneBar: false, slidersFrame: sliders,
                                                    urlFieldBottom: 742) == nil)
        // A split pane's bar has its own sliders with the toolbar hidden: under that bar.
        #expect(SiteControlsPopupAnchor.fromSidebar(showToolbar: false, openedInPaneBar: true, slidersFrame: sliders,
                                                    urlFieldBottom: 742) == nil)
        // No URL field to hang from.
        #expect(SiteControlsPopupAnchor.fromSidebar(showToolbar: false, openedInPaneBar: false, slidersFrame: nil,
                                                    urlFieldBottom: 742) == nil)
        #expect(SiteControlsPopupAnchor.fromSidebar(showToolbar: false, openedInPaneBar: false, slidersFrame: sliders,
                                                    urlFieldBottom: nil) == nil)
    }

    /// Opened with no button under the pointer (VoiceOver's press, Nightly's scripted press with the pointer in a
    /// corner): it hung at the pointer's x, off the window, and macOS showed nothing.
    @Test func popupWithNoButtonUnderThePointerHangsFromTheSliders() {
        let sliders = CGRect(x: 300, y: 748, width: 32, height: 28)
        #expect(SiteControlsPopupAnchor.buttonMidX(given: nil, underPointer: nil, sliders: sliders, pointerX: 0) == 316)
        // A button that was pressed, or is under the pointer, wins.
        let pressed = CGRect(x: 900, y: 760, width: 32, height: 28)
        #expect(SiteControlsPopupAnchor.buttonMidX(given: pressed, underPointer: nil, sliders: sliders, pointerX: 0) == 916)
        #expect(SiteControlsPopupAnchor.buttonMidX(given: nil, underPointer: pressed, sliders: sliders, pointerX: 0) == 916)
        // Nothing to hang from: the pointer, as before.
        #expect(SiteControlsPopupAnchor.buttonMidX(given: nil, underPointer: nil, sliders: nil, pointerX: 40) == 40)
    }

    /// GitHub #691: Arc 1.174.1 keeps the floating sidebar out for as long as its address panel is
    /// open, the pointer far into the page included; the in-place field (#692, Cra's option) as well,
    /// so typing never goes into a sidebar that slid away.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/691")) func theAddressBeingEditedKeepsIt() {
        #expect(FloatingSidebarKeepOut(addressOpen: true, panelFrame: panel).staysOut(now: now))
        #expect(!FloatingSidebarKeepOut(addressOpen: false, panelFrame: panel).staysOut(now: now))
    }

    /// Arc 1.175 (measured 2 Dec 2026 with real keys, the pointer over the page): Reveal Current Tab (⌃Space)
    /// with the sidebar hidden slides the floating sidebar out over the page and holds it about 3 s with the
    /// pointer elsewhere (out at 2.48 s, gone at 3.29 s); with the pointer over it, the pointer decides (#1094).
    /// 0.1.62 held it until the pointer had been over it, from a measurement whose keys never reached Arc.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1094")) func revealCurrentTabHoldsItThreeSeconds() {
        #expect(FloatingSidebarKeepOut(revealedByKey: true).staysOut(now: Date()))
        #expect(!FloatingSidebarKeepOut(revealedByKey: false).staysOut(now: Date()))
        let panel = CGRect(x: 0, y: 0, width: 260, height: 800)
        let pressed = Date(timeIntervalSinceReferenceDate: 1_000)
        let away = CGPoint(x: 900, y: 400), over = CGPoint(x: 100, y: 400)
        #expect(FloatingSidebarKeepOut.revealHolds(since: pressed, now: pressed.addingTimeInterval(2.5), pointer: away, panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.revealHolds(since: pressed, now: pressed.addingTimeInterval(3.3), pointer: away, panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.revealHolds(since: pressed, now: pressed.addingTimeInterval(0.5), pointer: over, panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.revealHolds(since: nil, now: pressed, pointer: away, panelFrame: panel))
    }

    /// Arc 1.175: ⌃Space toggles the sidebar it slid out. A second press 0.7 s after the first had it gone
    /// 0.3 s later; a third brought it back, a fourth sent it away again (#1094). 0.1.62 left it out.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1094")) func aSecondRevealCurrentTabSlidesItBack() {
        #expect(FloatingSidebarKeepOut.revealPressSlidesBack(revealOut: true))
        #expect(!FloatingSidebarKeepOut.revealPressSlidesBack(revealOut: false))
    }

    /// Arc 1.175 (the reporter's recording on #1094): a sidebar ⌃Space slid out over the page also goes back on
    /// Esc, and on a click anywhere outside it; a click in it stays in it. One out at the window's edge keeps to
    /// the pointer: Esc and clicks in the page leave it alone.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1094")) func escOrAClickOutsideSlidesARevealBack() {
        let panel = CGRect(x: 0, y: 0, width: 260, height: 800)
        #expect(FloatingSidebarKeepOut.revealEnds(by: .escape, openedByKey: true, panelFrame: panel))
        #expect(FloatingSidebarKeepOut.revealEnds(by: .click(CGPoint(x: 700, y: 400)), openedByKey: true, panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.revealEnds(by: .click(CGPoint(x: 120, y: 400)), openedByKey: true, panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.revealEnds(by: .escape, openedByKey: false, panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.revealEnds(by: .click(CGPoint(x: 700, y: 400)), openedByKey: false, panelFrame: panel))
    }

    /// With the sidebar drawn in the browser window, Change Space Icon…'s picker hangs from the window, not the sidebar's
    /// own panel: one over the sidebar's frame keeps it out as the panel's did (#1487). A popover elsewhere in the window
    /// (the toolbar's) doesn't.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1487")) func aPopoverFromTheWindowOverTheSidebarKeepsItOut() {
        let panel = CGRect(x: 10, y: 10, width: 260, height: 800)
        let picker = CGRect(x: 200, y: 500, width: 320, height: 280)
        let toolbar = CGRect(x: 900, y: 700, width: 300, height: 200)
        #expect(FloatingSidebarKeepOut.popoverHangs(fromPanel: [], fromWindow: [picker], panelFrame: panel))
        #expect(!FloatingSidebarKeepOut.popoverHangs(fromPanel: [], fromWindow: [toolbar], panelFrame: panel))
        #expect(FloatingSidebarKeepOut.popoverHangs(fromPanel: [toolbar], fromWindow: [], panelFrame: panel), "the panel's own, wherever")
        #expect(!FloatingSidebarKeepOut.popoverHangs(fromPanel: [], fromWindow: [picker], panelFrame: nil))
        #expect(!FloatingSidebarKeepOut.popoverHangs(fromPanel: [], fromWindow: [], panelFrame: panel))
    }
}
