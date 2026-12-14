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
}
