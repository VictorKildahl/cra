import CraCore
import Testing

/// GitHub #1519: Arc's sidebar is part of its window, so the dim macOS lays over a window under a sheet covers it, and
/// its rows take no clicks until the sheet is answered. Cra's floating sidebar is a panel of its own beside the window.
@Suite struct FloatingSidebarUnderSheetTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1519")) func aSheetCoversTheSidebarThatIsOut() {
        #expect(FloatingSidebarUnderSheet.covers(sheetOpen: true, sidebarDetached: true))
        #expect(!FloatingSidebarUnderSheet.covers(sheetOpen: false, sidebarDetached: true), "no sheet: it takes clicks")
        // The docked sidebar is in the window, under macOS's own dim already.
        #expect(!FloatingSidebarUnderSheet.covers(sheetOpen: true, sidebarDetached: false))
    }

    /// macOS 26's sheet underlay, measured over flat black and 50 % grey: Dark turns them to 0.065 and 0.324, Light to
    /// 0.476 and 0.668. The cover lays the same over the sidebar, so it matches the window round it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1519"), arguments: [(true, 0.0, 0.065), (true, 0.5, 0.324),
                                                                               (false, 0.0, 0.476), (false, 0.5, 0.668)])
    func theCoverDimsAsMacOSDoes(dark: Bool, under: Double, seen: Double) {
        let dim = FloatingSidebarUnderSheet.dim(dark: dark)
        let result = under * (1 - dim.alpha) + dim.white * dim.alpha
        #expect(abs(result - seen) < 0.01)
    }

    /// Arc (the reporter's capture on #1841): ⌘Q's sheet sends the floating sidebar away and the scrim covers the
    /// window; a question asked from the sidebar keeps it out under the dim, as #1519 locked.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1841")) func aSheetNotAskedFromTheSidebarSendsItAway() {
        #expect(FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: false))
        #expect(!FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: true), "Delete Live Folder from the sidebar (#1519)")
    }

    /// Arc's stays away at the edge while the sheet is up, and the pointer brings it out again once it is answered.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1841")) func theEdgeWaitsForTheSheet() {
        #expect(!FloatingSidebarGeometry.pointerMayReveal(capturing: false, sheetOpen: true))
        #expect(FloatingSidebarGeometry.pointerMayReveal(capturing: false, sheetOpen: false))
    }
}
