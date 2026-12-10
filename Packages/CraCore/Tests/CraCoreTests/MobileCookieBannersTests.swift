import CraCore
import Foundation
import Testing

struct MobileCookieBannersTests {
    /// The Guardian's Sourcepoint banner locks scrolling while it shows. The iPhone hid the banner with a content rule
    /// and left the lock, so the page stayed on its first screen until Block Cookie Banners went off for the site. Its
    /// pages now also get the Mac's stylesheet, which gives scrolling back, while the site blocks cookie banners.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1466"))
    func pagesThatBlockCookieBannersGetTheStylesheetThatUnlocksScrolling() {
        #expect(MobileCookieBanners.addsStylesheet(MobileSiteOptions()))
        var off = MobileSiteOptions()
        off.blockCookieBanners = false
        #expect(!MobileCookieBanners.addsStylesheet(off))
        #expect(!MobileCookieBanners.addsStylesheet(nil), "shown without blockers: no stylesheet either")
        #expect(MobileCookieBanners.script.contains("html.sp-message-open"))
        #expect(MobileCookieBanners.script.contains("overflow: auto !important"))
        #expect(MobileCookieBanners.script.contains("#onetrust-banner-sdk"))
    }
}
