import CraCore
import Testing

/// The Site Control Center's way to Chromium's settings for the site (#1815).
struct SiteSettingsPageTests {
    /// Arc opens them in a Peek, for the page's origin; a page without a host has none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1815"))
    func theSitesSettingsOpenInAPeekForItsOrigin() {
        #expect(SiteSettingsPage.opensInPeek)
        #expect(SiteSettingsPage.url(for: "https://github.com/VictorKildahl/cra/issues?q=1")
                == "chrome://settings/content/siteDetails?site=https%3A%2F%2Fgithub%2Ecom")
        #expect(SiteSettingsPage.url(for: "http://127.0.0.1:8080/page.html")
                == "chrome://settings/content/siteDetails?site=http%3A%2F%2F127%2E0%2E0%2E1")
        #expect(SiteSettingsPage.url(for: "about:blank") == nil)
    }
}
