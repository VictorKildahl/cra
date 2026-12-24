import Foundation

/// Which language Cra's own text is in (Discussion #240): the Mac's, the first in System Settings ▸ General ▸
/// Language & Region, or the one chosen for Cra alone there; on the Mac, Settings ▸ General ▸ Language comes before both.
///
/// Only a shipped language counts: one listed in `resources/l10n/shipped.txt`, which a language joins once its
/// translators have covered 90 % of Cra's text (`scripts/l10n.py check` counts). A language that isn't shipped yet
/// can still be previewed by its translators (`CraPreviewLanguage`), and `CRA_PSEUDO_L10N=1` runs the pseudo-language.
public enum L10nLanguage {
    /// The share of Cra's text a language must translate before it ships.
    public static let shipThreshold = 0.9

    /// The language for a Mac whose languages are `preferred` (most wanted first, as `Locale.preferredLanguages`),
    /// given the `shipped` ones: the first language if Cra has it, else English. macOS would try the next language on
    /// the list, but then Cra changes language when a release brings one that stands further down (German, Turkish,
    /// English went from English to Turkish in 1.0.4, #2539; Victor, 23 Dec 2026: straight to English).
    public static func pick(preferred: [String], shipped: [String]) -> String {
        preferred.first.flatMap { candidates($0).first(where: shipped.contains) } ?? "en"
    }

    /// The language Cra starts in. `pseudo` (CRA_PSEUDO_L10N=1) wins, then a translator's `preview` (a language
    /// code; "en" to see English), then the one `chosen` in Settings while it ships, then the Mac's languages.
    public static func startup(preferred: [String], shipped: [String], preview: String?, pseudo: Bool, available: [String],
                               chosen: String? = nil) -> String {
        if pseudo { return L10nCatalog.pseudoLanguage }
        if let preview = preview?.trimmingCharacters(in: .whitespaces), !preview.isEmpty {
            if preview == L10nCatalog.pseudoLanguage { return preview }
            if let match = candidates(preview).first(where: { $0 == "en" || available.contains($0) }) { return match }
        }
        if let chosen, chosen == "en" || shipped.contains(chosen) { return chosen }
        return pick(preferred: preferred, shipped: shipped)
    }

    /// What Settings ▸ General ▸ Language offers under "Same as Mac": English, then the `shipped` languages by name.
    /// Each is named in itself ("Türkçe"), so someone facing a language they can't read finds their own.
    public static func choices(shipped: [String]) -> [(code: String, name: String)] {
        let others = shipped.filter { $0 != "en" }.map { code -> (code: String, name: String) in
            let locale = Locale(identifier: code)
            let name = locale.localizedString(forIdentifier: code) ?? code
            return (code, name.prefix(1).uppercased(with: locale) + name.dropFirst())
        }
        return [("en", "English")] + others.sorted { $0.name < $1.name }
    }

    /// The codes `language` (a BCP 47 tag, "zh-Hans-CN", "pt_BR") could be filed under, most exact first:
    /// "zh-Hans-CN", "zh-Hans", "zh". A Chinese tag without a script gets one from its region. A code without a script
    /// means the language's usual one ("sr" is Cyrillic), so a tag that names another ("sr-Latn-RS") isn't filed under it.
    public static func candidates(_ language: String) -> [String] {
        let parts = language.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let base = parts.first?.lowercased(), !base.isEmpty else { return [] }
        let script = parts.dropFirst().first { $0.count == 4 }.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
        let region = parts.dropFirst().first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }?.uppercased()
        var out: [String] = []
        func add(_ code: String) { if !out.contains(code) { out.append(code) } }
        var resolvedScript = script
        if base == "zh", resolvedScript == nil {
            resolvedScript = ["TW", "HK", "MO"].contains(region ?? "") ? "Hant" : "Hans"
        }
        if let s = resolvedScript, let r = region { add("\(base)-\(s)-\(r)") }
        if let s = resolvedScript { add("\(base)-\(s)") }
        for code in [region.map { "\(base)-\($0)" }, base].compactMap({ $0 }) where resolvedScript == nil || usualScript(code) == resolvedScript {
            add(code)
        }
        return out
    }

    /// The script a code without one is written in: "sr" is "Cyrl", "zh-TW" is "Hant".
    private static func usualScript(_ code: String) -> String? {
        Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier).script?.identifier
    }

    /// The languages a `shipped.txt` lists: one code a line, `#` starts a comment.
    /// A line may name one platform after the code ("ru mac", "ru ios"): the language ships there only, as it
    /// reached 90 % there only. `platform` is "mac" or "ios".
    public static func shipped(fromList text: String, platform: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let words = (line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                .split(whereSeparator: \.isWhitespace).map(String.init)
            guard let code = words.first else { return nil }
            return words.count == 1 || words.dropFirst().contains(platform) ? code : nil
        }
    }

    /// The names a search matches for one English name: the English, then its translation if it differs.
    public static func searchNames(english: String, translated: String) -> [String] {
        translated == english || translated.isEmpty ? [english] : [english, translated]
    }
}
