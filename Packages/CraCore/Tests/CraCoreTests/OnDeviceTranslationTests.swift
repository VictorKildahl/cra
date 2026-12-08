import Foundation
import CraCore
import Testing

/// On-device translation on the Mac (GitHub #1201): Apple's Translation framework on macOS 15 and later,
/// Chromium (Google) on macOS 14 and for a pair Apple can't translate.
struct OnDeviceTranslationTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func translatesOnTheMacFromMacOS15() {
        #expect(OnDeviceTranslation.engine(macOS: 15, source: "ru", target: "en", availability: .installed) == .onDevice)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "fr", target: "en", availability: .installed) == .onDevice)
        // Not downloaded yet: the system asks to download the languages, the page stays on the Mac.
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ja", target: "en", availability: .supported) == .onDevice)
    }

    /// Victor's decision (4 Dec 2026): macOS 14 keeps today's translation.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func macOS14KeepsChromiumsTranslation() {
        #expect(OnDeviceTranslation.engine(macOS: 14, source: "ru", target: "en", availability: nil) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 14, source: "ru", target: "en", availability: .installed) == .chromium)
    }

    /// Victor's decision (4 Dec 2026): a pair Apple can't translate falls back to Google.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func aPairAppleCantTranslateFallsBackToChromium() {
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "cy", target: "en", availability: .unsupported) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "und", target: "en", availability: nil) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "en", target: "en", availability: .installed) == .chromium)
    }

    /// Settings ▸ Privacy ▸ "Translate with Google" (#1311): on, Google translates even what Apple has installed; off by
    /// default, so page text stays on the Mac.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1311"))
    func translateWithGoogleSendsEveryPageToChromium() throws {
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ru", target: "en", availability: .installed, google: true) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ru", target: "en", availability: .installed, google: false) == .onDevice)
        #expect(!AppSettings().translateWithGoogle)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.translateWithGoogle)
        var s = AppSettings()
        s.translateWithGoogle = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).translateWithGoogle)
    }

    /// A page Chromium translated goes on with Chromium (its Show Original, its next language).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func aPageChromiumTranslatedStaysWithChromium() {
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ru", target: "de", availability: .installed,
                                           chromiumTranslated: true) == .chromium)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func namesChromiumsLanguagesAsAppleDoes() {
        #expect(OnDeviceTranslation.appleLanguage("zh-CN") == "zh-Hans")
        #expect(OnDeviceTranslation.appleLanguage("zh-TW") == "zh-Hant")
        #expect(OnDeviceTranslation.appleLanguage("iw") == "he")
        #expect(OnDeviceTranslation.appleLanguage("tl") == "fil")
        #expect(OnDeviceTranslation.appleLanguage("pt-BR") == "pt-BR")
        #expect(OnDeviceTranslation.appleLanguage("und") == nil)
    }

    /// Arc's UI reads the page as translated while it shows Cra's translation, whatever Chromium pushes.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func arcsUIShowsATranslationMadeOnTheMac() {
        let chromium = PageTranslation(url: "https://example.ru/", source: "ru", current: "ru", target: "en", available: true, step: .offer)
        let pending = OnDeviceTranslation.state(chromium, page: .init(url: "https://example.ru/", target: "en", pending: true))
        #expect(pending.pending && !pending.translated && pending.offersTranslation)

        let page = OnDeviceTranslation.Page(url: "https://example.ru/", target: "en", pending: false)
        let done = OnDeviceTranslation.finished(chromium, page: page, succeeded: true)
        #expect(done.translated && done.current == "en" && done.step == .translated)
        #expect(done.toast == "Translated to English")
        #expect(done.primaryButton == "Use Original")
        #expect(done.prompt == "Translated from Russian.")

        // A later push from Chromium (it never saw the translation) doesn't undo it.
        var pushed = chromium
        pushed.step = nil
        #expect(OnDeviceTranslation.state(pushed, page: page).translated)
        // Another address is another page.
        pushed.url = "https://example.ru/next"
        #expect(!OnDeviceTranslation.state(pushed, page: page).translated)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1201"))
    func aFailedTranslationGetsArcsErrorToast() {
        let chromium = PageTranslation(url: "https://example.ru/", source: "ru", current: "ru", target: "en", available: true)
        let failed = OnDeviceTranslation.finished(chromium, page: .init(url: chromium.url, target: "en", pending: true), succeeded: false)
        #expect(!failed.translated && failed.toast == "Translation error (translation)")
    }
}
