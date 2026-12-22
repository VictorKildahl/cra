import Foundation

/// A page's translation as Chromium keeps it, for Arc's translate UI (GitHub #310): the
/// button in the toolbar, the affordance under the sidebar's URL field, the popover they open
/// and the toasts. Chromium detects the language and translates; Cra draws the UI that Arc
/// draws instead of Chrome's bubble (engine/chromium/patches/translate-ui.patch).
///
/// The state arrives as JSON: pushed as "Cra.translate" whenever it changes (with `step` when
/// Chromium would have shown its bubble), and as the reply to every Cra.*Translate* method
/// (Cra.getTranslateState adds `languages`).
public struct PageTranslation: Equatable, Sendable {
    /// The step Chromium's bubble would have shown (translate::TranslateStep).
    public enum Step: String, Equatable, Sendable {
        /// Chromium offers to translate the page (it would have opened its bubble by itself).
        case offer
        case translating
        case translated
        case reverted
        case error
    }

    /// The page the state is for: a state for another address is stale.
    public var url = ""
    /// The page's language as Chromium detected it ("ru", "zh-CN"; "und" when it can't tell).
    public var source = ""
    /// The language the page shows now: the source, or the one it was translated to.
    public var current = ""
    /// The language Chromium would translate to (the first of the profile's languages it supports).
    public var target = ""
    /// Chromium could translate the page (its omnibox icon would show).
    public var available = false
    public var translated = false
    /// A translation is under way.
    public var pending = false
    /// The site is on the profile's never-translate list.
    public var neverSite = false
    public var step: Step?
    /// translate::TranslateErrors, 0 for none.
    public var error = 0
    /// The step comes from something the user did (Cra's popover, the page's context menu).
    public var userGesture = false
    /// The languages Chromium can translate to; only Cra.getTranslateState sends them.
    public var languages: [String] = []

    public init(url: String = "", source: String = "", current: String = "", target: String = "",
                available: Bool = false, translated: Bool = false, pending: Bool = false, neverSite: Bool = false,
                step: Step? = nil, error: Int = 0, userGesture: Bool = false, languages: [String] = []) {
        self.url = url
        self.source = source
        self.current = current
        self.target = target
        self.available = available
        self.translated = translated
        self.pending = pending
        self.neverSite = neverSite
        self.step = step
        self.error = error
        self.userGesture = userGesture
        self.languages = languages
    }

    /// Nil for anything that isn't a state object (an empty `{}` too: a page with no translate client).
    public init?(json: String) {
        guard let data = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["url"] != nil else { return nil }
        url = o["url"] as? String ?? ""
        source = o["source"] as? String ?? ""
        current = o["current"] as? String ?? ""
        target = o["target"] as? String ?? ""
        available = o["available"] as? Bool ?? false
        translated = o["translated"] as? Bool ?? false
        pending = o["pending"] as? Bool ?? false
        neverSite = o["neverSite"] as? Bool ?? false
        step = (o["step"] as? String).flatMap(Step.init(rawValue:))
        error = o["error"] as? Int ?? 0
        userGesture = o["userGesture"] as? Bool ?? false
        languages = (o["languages"] as? [String]) ?? []
    }

    /// Whether the page has the translate button (the toolbar's, or the sidebar's affordance):
    /// Chromium could translate it, or it is translated or being translated, so it can go back.
    /// Chromium sends its offer just before it marks the page translatable, so an offer counts.
    /// A site on the never-translate list has none, as in Arc (its `translateNeverHosts`).
    public var offersTranslation: Bool { (available || step == .offer) && !neverSite || translated || pending }

    /// The line under the address in the sidebar's URL field (the toolbar hidden), nil while the
    /// page offers nothing. Arc 1.17x, from #942's screenshots: "Translation Available" while the
    /// page can be translated, "Translated" once it is (Arc's narrow-sidebar title is "Translate").
    public func urlLine(narrow: Bool) -> String? {
        guard offersTranslation else { return nil }
        if translated { return L10n.tr("Translated") }
        return narrow ? L10n.tr("Translate") : L10n.tr("Translation Available")
    }

    /// The popover's raised button: Translate, or Arc's "Use Original" on a translated page (#942's
    /// screenshot of Arc's popover; Cra said "Show Original").
    public var primaryButton: String { translated ? L10n.tr("Use Original") : L10n.tr("Translate") }

    /// The language the popover's Translate button translates to.
    public var translateTarget: String { target.isEmpty ? "en" : target }

    /// The popover's line (Arc: "Prompt string for a translate offer" / "…for a translated page").
    public var prompt: String {
        translated
            ? L10n.tr("Translated from \(Self.name(of: source)).")
            : L10n.tr("Translate this page to \(Self.name(of: translateTarget))?")
    }

    /// Arc's toast for a step Chromium reached, if it gets one: done or failed.
    public var toast: String? {
        switch step {
        case .translated: return translated ? L10n.tr("Translated to \(Self.name(of: current))") : nil
        case .error: return L10n.tr("Translation error (\(Self.errorName(error)))")
        default: return nil
        }
    }

    /// Arc's toast after Show Original.
    public var revertedToast: String { L10n.tr("Translated back to \(Self.name(of: source))") }

    /// "Choose Another Language": every language Chromium translates to but the one shown now,
    /// by name.
    public var otherLanguages: [String] {
        languages.filter { $0 != current && $0 != "und" }
            .sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
    }

    /// A language's name in Cra's English UI, as Chrome's translate bubble names it.
    public static func name(of code: String) -> String {
        switch code {
        case "", "und": return L10n.tr("Unknown")
        case "zh-CN": return L10n.tr("Chinese (Simplified)")
        case "zh-TW": return L10n.tr("Chinese (Traditional)")
        // Chromium's codes for languages ICU knows by newer ones.
        case "iw": return name(of: "he")
        case "jw": return name(of: "jv")
        case "tl": return name(of: "fil")
        default: break
        }
        let english = Locale(identifier: "en_US")
        return english.localizedString(forIdentifier: code)
            ?? english.localizedString(forLanguageCode: code)
            ?? code
    }

    /// translate::TranslateErrors in words.
    public static func errorName(_ code: Int) -> String {
        switch code {
        case 1: return "network"
        case 2: return "initialization"
        case 3: return "unknown language"
        case 4: return "unsupported language"
        case 5: return "identical languages"
        case 6: return "translation"
        case 7: return "timeout"
        case 8: return "script"
        case 9: return "bad origin"
        case 10: return "script load"
        default: return "unknown"
        }
    }
}

/// How the sidebar's URL field shows the translate line (Arc 1.17x, #942: the reporter's 1x
/// screenshots of lemonde.fr, dark mode, measured by pixel). The field keeps its 36 pt: the address
/// moves up to a baseline 14 pt from the field's top, in the field's secondary ink (173 on 51, 60 %
/// white), and the line's baseline sits at 30 pt, in 80 % ink (214 on 51), underlined (1 pt under the
/// baseline) while the pointer is on it. Cra drew the field 42 pt tall with the address in the
/// primary ink and the line in the secondary.
public enum TranslateURLLine {
    public static let fieldHeight: Double = 36
    public static let addressBaseline: Double = 14
    public static let lineBaseline: Double = 30
    /// The address's ink while the line shows: the field's secondary ink.
    public static let addressIsSecondary = true
    /// The line's ink, as a share of full ink (white in dark mode).
    public static let lineInk: Double = 0.8
    /// The line is underlined only on hover; its colour stays.
    public static func underlined(hovering: Bool) -> Bool { hovering }
    /// The line's popover hangs from the whole field, its body as wide as the field (236 pt from 1 pt
    /// in, in #942's screenshot), not from the line.
    public static let popoverHangsFromField = true
}

