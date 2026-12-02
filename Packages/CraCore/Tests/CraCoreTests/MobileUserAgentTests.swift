import CraCore
import Testing

/// What the iPhone app's pages see as the browser: Safari's user agent, not the bare one of an
/// app's in-app web view.
struct MobileUserAgentTests {
    /// #1071: WebKit's own user agent ends "Mobile/15E148" with no Safari in it, the mark of an
    /// app's in-app web view, and x.com sends such a view off to Safari (x-safari-https://
    /// redirect.x.com). Cra then asked "Open this page in another app?" and Open went to Safari.
    /// The app now ends its user agent as Safari does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1071"))
    func pagesSeeSafarisUserAgent() {
        #expect(MobileUserAgent.applicationName(systemVersion: "26.1") == "Version/26.1 Mobile/15E148 Safari/604.1")
        #expect(MobileUserAgent.applicationName(systemVersion: "18.6.2") == "Version/18.6 Mobile/15E148 Safari/604.1")
        #expect(MobileUserAgent.applicationName(systemVersion: "26") == "Version/26.0 Mobile/15E148 Safari/604.1")
        // Nothing usable: still Safari's ending, so no site takes the page for an in-app view.
        #expect(MobileUserAgent.applicationName(systemVersion: "") == "Version/26.0 Mobile/15E148 Safari/604.1")
    }

    /// The whole user agent WebKit builds from it reads as Safari's, which is how a site tells the
    /// browser from an app's web view.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1071"))
    func theUserAgentReadsAsSafari() {
        let webKitStart = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko)"
        let agent = webKitStart + " " + MobileUserAgent.applicationName(systemVersion: "26.1")
        #expect(MobileUserAgent.readsAsSafari(agent))
        #expect(!MobileUserAgent.readsAsSafari(webKitStart + " Mobile/15E148"))
    }
}
