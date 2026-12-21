import Foundation

/// Which language Cra's own text is in (Discussion #240): the Mac's, as System Settings ▸ General ▸ Language & Region
/// orders them, the way every Mac app follows it. Cra has no language setting of its own.
///
/// Only a shipped language counts: one listed in `resources/l10n/shipped.txt`, which a language joins once its
/// translators have covered 90 % of Cra's text (`scripts/l10n.py check` counts). A language that isn't shipped yet
/// can still be previewed by its translators (`CraPreviewLanguage`), and `CRA_PSEUDO_L10N=1` runs the pseudo-language.
public enum L10nLanguage {
    /// The share of Cra's text a language must translate before it ships.
    public static let shipThreshold = 0.9

    /// The language for a Mac whose languages are `preferred` (most wanted first, as `Locale.preferredLanguages`),
    /// given the `shipped` ones. Walks the Mac's list: English, or the first shipped language met, wins; a language
    /// Cra doesn't have is passed over for the next, as macOS does for any app.
    public static func pick(preferred: [String], shipped: [String]) -> String {
        let shipped = Set(shipped)
        for wanted in preferred {
            for candidate in candidates(wanted) {
                if candidate == "en" { return "en" }
                if shipped.contains(candidate) { return candidate }
            }
        }
        return "en"
    }

    /// The language Cra starts in. `pseudo` (CRA_PSEUDO_L10N=1) wins, then a translator's `preview` (a language
    /// code; "en" to see English), then the Mac's languages.
    public static func startup(preferred: [String], shipped: [String], preview: String?, pseudo: Bool, available: [String]) -> String {
        if pseudo { return L10nCatalog.pseudoLanguage }
        if let preview = preview?.trimmingCharacters(in: .whitespaces), !preview.isEmpty {
            if preview == L10nCatalog.pseudoLanguage { return preview }
            if let match = candidates(preview).first(where: { $0 == "en" || available.contains($0) }) { return match }
        }
        return pick(preferred: preferred, shipped: shipped)
    }

    /// The codes `language` (a BCP 47 tag, "zh-Hans-CN", "pt_BR") could be filed under, most exact first:
    /// "zh-Hans-CN", "zh-Hans", "zh". A Chinese tag without a script gets one from its region.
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
        if let r = region { add("\(base)-\(r)") }
        add(base)
        return out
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
