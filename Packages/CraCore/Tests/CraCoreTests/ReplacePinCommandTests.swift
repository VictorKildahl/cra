import Testing
@testable import CraCore

@Suite struct ReplacePinCommandTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1537"))
    func offeredOnlyForAPinThatLeftItsPage() {
        let away = (url: "https://lexware.de/rechnungen", saved: "https://lexware.de")
        #expect(ReplacePinCommand.offered(pinned: true, liveItem: false, url: away.url, savedURL: away.saved))
        // On its pinned page there is nothing to replace.
        #expect(!ReplacePinCommand.offered(pinned: true, liveItem: false, url: away.saved, savedURL: away.saved))
        // A Today tab has no pin.
        #expect(!ReplacePinCommand.offered(pinned: false, liveItem: false, url: away.url, savedURL: away.saved))
        // A live folder's item follows its feed, as the context menu leaves it out.
        #expect(!ReplacePinCommand.offered(pinned: true, liveItem: true, url: away.url, savedURL: away.saved))
        #expect(!ReplacePinCommand.offered(pinned: true, liveItem: false, url: away.url, savedURL: ""))
        #expect(!ReplacePinCommand.offered(pinned: true, liveItem: false, url: "", savedURL: away.saved))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1537"))
    func arcsNameAndWords() {
        #expect(ReplacePinCommand.title == "Replace Pin with Current Page")
        #expect(ReplacePinCommand.triggers.contains("replace"))
        #expect(ReplacePinCommand.triggers.contains("pin"))
    }
}
