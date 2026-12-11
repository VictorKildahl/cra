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
}
