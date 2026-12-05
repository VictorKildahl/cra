import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Click beside the Library closes it" (not in Arc, off by default): a left click on the page beside
/// the open Library leaves it, as its back arrow does, and goes no further.
struct LibraryClickBesideTests {
    /// One press, with every condition for leaving met unless the test says otherwise.
    private func leaves(setting: Bool = true, libraryOpen: Bool = true, button: LibraryClickBeside.Button = .left,
                        control: Bool = false, place: LibraryClickBeside.Place = .page, sheetOrMenuOpen: Bool = false,
                        commandBarOpen: Bool = false, broughtCraForward: Bool = false) -> Bool {
        LibraryClickBeside.leaves(setting: setting, libraryOpen: libraryOpen, button: button, control: control, place: place,
                                  sheetOrMenuOpen: sheetOrMenuOpen, commandBarOpen: commandBarOpen,
                                  broughtCraForward: broughtCraForward)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func aLeftClickOnThePageBesideTheLibraryLeavesIt() {
        #expect(leaves())
    }

    /// Off, Cra is Arc 1.176.0: the click does nothing to the Library.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func offTheClickLeavesTheLibraryOpenAsInArc() {
        #expect(!leaves(setting: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func withTheLibraryClosedAClickIsThePagesAlone() {
        #expect(!leaves(libraryOpen: false))
        #expect(!leaves(setting: false, libraryOpen: false))
    }

    /// A right click, a ⌃-click (the Mac's right click) and a middle click still open the page's menu or act on it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136"), arguments: [(LibraryClickBeside.Button.right, false), (.other, false), (.left, true)])
    func onlyAPlainLeftClickLeaves(button: LibraryClickBeside.Button, control: Bool) {
        #expect(!leaves(button: button, control: control))
    }

    /// The Library's own rows, rail and search take their clicks; the toolbar and the window's margin keep theirs.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136"), arguments: [LibraryClickBeside.Place.library, .elsewhere])
    func aClickInTheLibraryOrBesideThePageLeavesItOpen(place: LibraryClickBeside.Place) {
        #expect(!leaves(place: place))
    }

    /// A sheet, a dialog or a popover over the window takes the click to close itself.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func aClickThatClosesASheetOrAMenuLeavesTheLibraryOpen() {
        #expect(!leaves(sheetOrMenuOpen: true))
    }

    /// A click on the page with the command bar open closes the bar and only the bar, as in Arc. The bar is still open
    /// when the window asks: it closes as the window takes the keys from it, after the press reached the window.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func aClickThatClosesTheCommandBarLeavesTheLibraryOpen() {
        #expect(!leaves(commandBarOpen: true))
    }

    /// The click that brings Cra forward from behind another app only does that, as on a page or a sidebar row (#947).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func theClickThatBringsCraForwardOnlyDoesThat() {
        #expect(!leaves(broughtCraForward: true))
    }

    /// The press that left the Library keeps its drags and release from the page, and so does the second press of a
    /// double-click on it: the page would take a release with no press, or a link's click.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func theRestOfALeavingClickGoesNoFurther() {
        var kept = LibraryClickBeside.Kept()
        let leaving = [kept.keepsPress(leaves: true, repeatsClick: false), kept.keepsFollowUp(release: false),
                       kept.keepsFollowUp(release: true)]
        let secondPress = [kept.keepsPress(leaves: false, repeatsClick: true), kept.keepsFollowUp(release: true)]
        // A new click, the Library gone: the page's again, press, drag and release.
        let nextClick = [kept.keepsPress(leaves: false, repeatsClick: false), kept.keepsFollowUp(release: false),
                         kept.keepsFollowUp(release: true)]
        #expect(leaving == [true, true, true], "press, drag, release")
        #expect(secondPress == [true, true], "a double-click's second press and its release")
        #expect(nextClick == [false, false, false])
    }

    /// A double-click on the page with the Library closed is the page's, both presses.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func aDoubleClickThatLeftNothingIsThePages() {
        var kept = LibraryClickBeside.Kept()
        let answers = [kept.keepsPress(leaves: false, repeatsClick: false), kept.keepsFollowUp(release: true),
                       kept.keepsPress(leaves: false, repeatsClick: true), kept.keepsFollowUp(release: true)]
        #expect(answers == [false, false, false, false])
    }

    /// Off by default; on, it is saved, read back and named in a usage report, as every switch of a feature Arc
    /// never had is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1136")) func theSettingIsOffByDefaultAndReported() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!fresh.libraryClickBesideCloses)
        #expect(!AppSettings().libraryClickBesideCloses)
        var s = AppSettings()
        s.libraryClickBesideCloses = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.libraryClickBesideCloses)
        #expect(UsageStats.reportedSettings.contains("libraryClickBesideCloses"))
        #expect(UsageStats.changedSettings(s)["libraryClickBesideCloses"] == "true")
    }
}
