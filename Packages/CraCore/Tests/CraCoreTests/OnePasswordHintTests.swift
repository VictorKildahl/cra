@testable import CraCore
import Testing

/// #2817: 1Password's helper turned Cra down as an unknown browser, and nothing in Cra said that it has to be added in
/// 1Password first, so the extension looked broken.
struct OnePasswordHintTests {
    private let webStore = "aeblfdkhhhdcdjpifhhbdiojplfjncoa", other = "cjpalhdlnbpafiamejdnhcphjbkeiagm"

    @Test(.bug("https://github.com/crabrowser/cra/issues/2817"))
    func itIsSaidAsTheExtensionComesIn() {
        #expect(OnePasswordHint.isDue(before: [other], now: [other, webStore], appInstalled: true, told: false))
        #expect(OnePasswordHint.isDue(before: [], now: [webStore], appInstalled: true, told: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2817"))
    func itIsSaidOnce() {
        #expect(!OnePasswordHint.isDue(before: [], now: [webStore], appInstalled: true, told: true))
        // Installed in a second profile: the first already had it.
        #expect(!OnePasswordHint.isDue(before: [webStore], now: [webStore], appInstalled: true, told: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2817"))
    func nothingIsSaidWithoutTheAppOrForAnotherExtension() {
        #expect(!OnePasswordHint.isDue(before: [], now: [webStore], appInstalled: false, told: false))
        #expect(!OnePasswordHint.isDue(before: [], now: [other], appInstalled: true, told: false))
        #expect(!OnePasswordHint.isDue(before: [webStore], now: [], appInstalled: true, told: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2817"))
    func theButtonOpensTheStepsOnTheHelpSite() {
        #expect(OnePasswordHint.help == "https://crabrowser.app/help/1password?utm_source=cra-app&utm_campaign=1password-hint")
        #expect(OnePasswordHint.extensionIDs.count == KnownNativeHosts.onePassword.allowedOrigins.count)
        #expect(OnePasswordHint.extensionIDs.contains(webStore))
    }
}
