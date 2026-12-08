import Foundation

/// On-device translation on the Mac (GitHub #1201). Arc's translate UI stays (#310), and so does Chromium's
/// language detection, but on macOS 15 and later the page's words are translated on the Mac by Apple's
/// Translation framework instead of being sent to Google, as the iPhone app does (`MobileTranslate` has the
/// scripts both use). Chromium (Google) still translates on macOS 14, and for a pair of languages Apple
/// can't translate (Victor's call, 4 Dec 2026).
public enum OnDeviceTranslation {
    public enum Engine: Equatable, Sendable {
        /// Apple's Translation framework, on the Mac.
        case onDevice
        /// Chromium's translate, which sends the page's text to Google.
        case chromium
    }

    /// What Apple's `LanguageAvailability` says about a pair of languages.
    public enum Availability: Equatable, Sendable {
        /// Ready to translate.
        case installed
        /// Apple translates it once the languages are downloaded (the system asks first).
        case supported
        case unsupported
    }

    /// The first macOS whose Translation framework hands out sessions to an app (SwiftUI's `.translationTask`).
    public static let firstMacOS = 15

    /// Who translates the page. `availability` is nil when Apple wasn't asked (macOS 14, or a language
    /// Apple has no name for). A page Chromium already translated goes on with Chromium, so its
    /// Show Original and its next language stay Chromium's.
    /// `google`: Settings ▸ Privacy ▸ "Translate with Google" (#1311, Victor's yes, 7 Dec 2026). Off by default; on,
    /// every page goes to Chromium's Google Translate, which is faster on a long page but sends its text to Google.
    public static func engine(macOS: Int, source: String, target: String, availability: Availability?,
                              chromiumTranslated: Bool = false, google: Bool = false) -> Engine {
        guard !google, macOS >= firstMacOS, !chromiumTranslated,
              let from = appleLanguage(source), let to = appleLanguage(target), from != to else { return .chromium }
        switch availability {
        case .installed?, .supported?: return .onDevice
        case .unsupported?, nil: return .chromium
        }
    }

    /// Apple's name (a BCP 47 identifier for `Locale.Language`) for a language as Chromium names it,
    /// nil for one Chromium couldn't tell ("und").
    public static func appleLanguage(_ chromium: String) -> String? {
        switch chromium {
        case "", "und": return nil
        case "zh-CN", "zh": return "zh-Hans"
        case "zh-TW", "zh-HK": return "zh-Hant"
        // Chromium's codes for languages that have newer ones.
        case "iw": return "he"
        case "jw": return "jv"
        case "tl": return "fil"
        case "no": return "nb"
        default: return chromium
        }
    }

    /// A page Cra translated on the Mac: the address it was translated at and the language it shows now.
    public struct Page: Equatable, Sendable {
        public var url: String
        public var target: String
        /// The words are still being translated (or the languages downloaded).
        public var pending: Bool

        public init(url: String, target: String, pending: Bool) {
            self.url = url
            self.target = target
            self.pending = pending
        }
    }

    /// The state Arc's translate UI draws: Chromium's, with a translation Cra made on the Mac on top while
    /// the page still shows it (Chromium knows nothing of it, so the states it pushes say "not translated").
    /// A page that went to another address shows Chromium's own state again.
    public static func state(_ chromium: PageTranslation, page: Page?) -> PageTranslation {
        guard let page, page.url == chromium.url else { return chromium }
        var state = chromium
        state.pending = page.pending
        state.translated = !page.pending
        state.current = page.pending ? chromium.source : page.target
        state.target = page.target
        if state.step == .reverted || state.step == .offer { state.step = nil }
        return state
    }

    /// The step a translation on the Mac reached, as Chromium's would report it, for Arc's toasts:
    /// translated, or Arc's error toast with Chromium's "translation" error.
    public static func finished(_ chromium: PageTranslation, page: Page, succeeded: Bool) -> PageTranslation {
        if succeeded {
            var state = Self.state(chromium, page: Page(url: page.url, target: page.target, pending: false))
            state.step = .translated
            return state
        }
        var state = chromium
        state.step = .error
        state.error = 6
        return state
    }
}
