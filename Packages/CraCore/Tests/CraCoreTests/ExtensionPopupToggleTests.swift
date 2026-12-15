import CraCore
import Testing

/// An extension's popup open, its action run again from its shortcut or ⌘T: the popup closes, as Chrome's button does,
/// whichever way it was opened (#1654, mareszhar).
struct ExtensionPopupToggleTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1654")) func runningTheOpenPopupsExtensionClosesIt() {
        #expect(ExtensionPopupToggle.closes(requested: "eimadpbc", shown: "eimadpbc"))
        #expect(!ExtensionPopupToggle.closes(requested: "eimadpbc", shown: nil), "nothing open: it opens")
        #expect(!ExtensionPopupToggle.closes(requested: "eimadpbc", shown: "aeblfdkh"), "another's popup: this one opens")
        #expect(!ExtensionPopupToggle.closes(requested: "", shown: ""))
    }

    /// An extension shared across profiles (#1430): its popup open over one space's page, its button pressed in a space
    /// on another profile. That press is for this profile's popup, which opens in its place: #1654's toggle closed the
    /// other profile's popup instead, and the button had to be pressed again. In the same profile it still closes.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1430")) func anotherProfilesPopupGivesWayToThisOne() {
        #expect(!ExtensionPopupToggle.closes(requested: "eimadpbc", shown: "eimadpbc",
                                             requestedProfile: "Default", shownProfile: "Profile 2"))
        #expect(ExtensionPopupToggle.closes(requested: "eimadpbc", shown: "eimadpbc",
                                            requestedProfile: "Profile 2", shownProfile: "Profile 2"))
        #expect(ExtensionPopupToggle.closes(requested: "eimadpbc", shown: "eimadpbc", requestedProfile: "Default", shownProfile: nil),
                "a popup opened by its shortcut or the extension itself, profile unknown: it closes, as #1654 has it")
        #expect(!ExtensionPopupToggle.closes(requested: "eimadpbc", shown: "aeblfdkh",
                                             requestedProfile: "Default", shownProfile: "Default"))
    }
}
