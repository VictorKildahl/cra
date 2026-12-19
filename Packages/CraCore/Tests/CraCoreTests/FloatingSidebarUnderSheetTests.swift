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

    /// #1841 (ikoshura): the outline is the panel's layer border, drawn over the cover, so it stayed bright under the dim.
    /// Its grey over the cover must look as the white outline would under the dim, over any colour the sidebar shows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1841"), arguments: [true, false])
    func theOutlineDimsWithTheSidebar(dark: Bool) {
        let dim = FloatingSidebarUnderSheet.dim(dark: dark)
        let grey = FloatingSidebarUnderSheet.dimmedEdgeWhite(dark: dark)
        #expect(grey < 0.9, "no longer the bright white outline")
        for edge in [0.12, 0.3, 0.5] {
            for under in [0.0, 0.35, 0.8] {
                let outlineThenDim = (edge + under * (1 - edge)) * (1 - dim.alpha) + dim.white * dim.alpha
                let dimThenOutline = grey * edge + (under * (1 - dim.alpha) + dim.white * dim.alpha) * (1 - edge)
                #expect(abs(outlineThenDim - dimThenOutline) < 0.0001)
            }
        }
    }

    /// Arc (the reporter's capture on #1841): ⌘Q's sheet sends the floating sidebar away and the scrim covers the
    /// window; a question asked from the sidebar keeps it out under the dim, as #1519 locked.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1841")) func aSheetNotAskedFromTheSidebarSendsItAway() {
        #expect(FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: false))
        #expect(!FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: true), "Delete Live Folder from the sidebar (#1519)")
    }

    /// Arc keeps the sidebar out over a blank window with no tab whatever the sheet; with a tab open it goes (#1977).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1977")) func aBlankWindowKeepsItUnderASheet() {
        #expect(!FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: false, heldOpen: true))
        #expect(!FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: true, heldOpen: true))
        #expect(FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: false, heldOpen: false))
    }

    /// Arc's stays away at the edge while the sheet is up, and the pointer brings it out again once it is answered.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1841")) func theEdgeWaitsForTheSheet() {
        #expect(!FloatingSidebarGeometry.pointerMayReveal(capturing: false, sheetOpen: true))
        #expect(FloatingSidebarGeometry.pointerMayReveal(capturing: false, sheetOpen: false))
    }

    @MainActor final class Sheet: SidebarAskedSheet {
        let askedFromSidebar: Bool
        init(_ asked: Bool) { askedFromSidebar = asked }
    }

    /// willBeginSheet comes before the window's attachedSheet is set: the dialog being hung answers then, so the
    /// sidebar goes as the sheet starts and not once it has slid in (#1841 follow-up, ikoshura).
    @MainActor
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1841")) func theSheetBeingHungAnswersBeforeItIsAttached() {
        let fromSidebar = Sheet(true), quit = Sheet(false)
        var during: [Bool?] = []
        SheetBeginning.hanging(fromSidebar) { during.append(SheetBeginning.askedFromSidebar) }
        SheetBeginning.hanging(quit) { during.append(SheetBeginning.askedFromSidebar) }
        #expect(during == [true, false])
        #expect(SheetBeginning.current == nil, "only while it is being hung")
        #expect(SheetBeginning.askedFromSidebar == nil, "a sheet hung some other way is answered later by attachedSheet")
    }
}
