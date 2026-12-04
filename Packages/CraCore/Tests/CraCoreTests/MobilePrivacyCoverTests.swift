import CraCore
import Testing

/// The cover over Cra's window in the iOS app switcher while something private is on screen (#1190).
struct MobilePrivacyCoverTests {
    /// A private page, an incognito search or a tab row holding a private tab is covered as the app leaves the front;
    /// a normal page with nothing private on screen is not, so its card in the switcher still shows it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1190"))
    func anythingPrivateOnScreenIsCoveredInTheAppSwitcher() {
        #expect(MobilePrivacyCover.covers(pageIsIncognito: true, searchIsIncognito: false, rowShowsIncognito: false))
        #expect(MobilePrivacyCover.covers(pageIsIncognito: false, searchIsIncognito: true, rowShowsIncognito: false),
                "an incognito search over a normal page: what is typed is private")
        #expect(MobilePrivacyCover.covers(pageIsIncognito: false, searchIsIncognito: false, rowShowsIncognito: true),
                "the tab row with a private card: its title is on the card")
        #expect(MobilePrivacyCover.covers(pageIsIncognito: true, searchIsIncognito: false, rowShowsIncognito: true))
        #expect(!MobilePrivacyCover.covers(pageIsIncognito: false, searchIsIncognito: false, rowShowsIncognito: false),
                "a normal page keeps its picture in the switcher")
        #expect(MobilePrivacyCover.fill == MobileStatusBand.incognitoFill)
        #expect(MobileStatusBand.lightContent(fill: MobilePrivacyCover.fill), "the mask is drawn white on it")
    }
}
