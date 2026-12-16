import CraCore
import Testing

/// GitHub #1503: Arc's toast after ⌘D.
struct PinTabToastTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1503"))
    func saysWhereTheTabWent() {
        #expect(PinTabToast.text(pinned: true, spaceTitle: "Work") == "Pinned Tab to Work")
        #expect(PinTabToast.text(pinned: false, spaceTitle: "Work") == "Un-Pinned Tab from Work")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1503"))
    func aSpaceWithNoNameIsSpace() {
        #expect(PinTabToast.text(pinned: true, spaceTitle: "") == "Pinned Tab to Space")
    }

    /// The command bar's "Pin to <space> / <folder>" says so too, with Arc's "Pinned to " ("…the current tab has been
    /// added to a list", a list being Arc's folder) and the folder's own name (#1503 follow-up, 16 Dec).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1503"))
    func aTabPutInAFolderSaysWhichFolder() {
        #expect(PinTabToast.text(folderTitle: "Release") == "Pinned to Release")
        #expect(PinTabToast.text(folderTitle: "") == "Pinned to Folder")
    }
}
