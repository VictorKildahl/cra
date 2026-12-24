import Foundation

/// One language's translations of Cra's own text (Discussion #240), read from
/// `resources/l10n/<language>.lproj/Localizable.strings` (and `.stringsdict` for counts).
///
/// A translation is used only where it fits its key's placeholders (`L10nFormat.fits`); anything missing or broken
/// shows the English, string by string, so a new menu item or setting ships in English the same day and a
/// translation can never crash Cra.
public struct L10nCatalog: @unchecked Sendable {
    /// The language code ("ru", "zh-Hans"), "en" for English, or `L10nCatalog.pseudoLanguage`.
    public let language: String
    /// The translations that fit their keys, by key.
    public let strings: [String: String]
    /// Entries left out because their placeholders don't match the key's.
    public let rejected: [String]
    /// The folder holding this language's `.stringsdict`, for counted text ("%lld tabs"); nil without one.
    let pluralBundle: Bundle?
    /// English's own `.stringsdict`: the counted text where this language has none.
    let englishPluralBundle: Bundle?
    /// The counted texts each of those files has in a form that reads one whole number (`L10nPlurals.safeKeys`).
    let pluralKeys: Set<String>
    let englishPluralKeys: Set<String>

    /// The pseudo-language (`CRA_PSEUDO_L10N=1`): every looked-up text comes back accented, longer and in brackets,
    /// so text that skips the lookup, or gets cut off, stands out.
    public static let pseudoLanguage = "pseudo"

    /// Cra in English: every lookup returns its key's English.
    public static let english = L10nCatalog(language: "en", strings: [:])

    public init(language: String, strings: [String: String], pluralBundle: Bundle? = nil, englishPluralBundle: Bundle? = nil) {
        self.language = language
        var kept: [String: String] = [:]
        var rejected: [String] = []
        for (key, value) in strings {
            if L10nFormat.fits(value, key: key) { kept[key] = value } else { rejected.append(key) }
        }
        self.strings = kept
        self.rejected = rejected.sorted()
        self.pluralBundle = pluralBundle
        self.englishPluralBundle = englishPluralBundle
        pluralKeys = L10nPlurals.safeKeys(in: pluralBundle)
        englishPluralKeys = L10nPlurals.safeKeys(in: englishPluralBundle)
    }

    /// The language's file in `folder` (`<folder>/<language>.lproj/Localizable.strings`), English where it has
    /// none; `folder` also holds `en.lproj` for the English counted text.
    public static func load(language: String, from folder: URL) -> L10nCatalog {
        let english = folder.appendingPathComponent("en.lproj")
        let englishPlurals = Bundle(url: english)
        if language == pseudoLanguage { return L10nCatalog(language: language, strings: [:], englishPluralBundle: englishPlurals) }
        guard language != "en" else { return L10nCatalog(language: "en", strings: [:], englishPluralBundle: englishPlurals) }
        let lproj = folder.appendingPathComponent("\(language).lproj")
        let strings = (NSDictionary(contentsOf: lproj.appendingPathComponent("Localizable.strings")) as? [String: String]) ?? [:]
        return L10nCatalog(language: language, strings: strings, pluralBundle: Bundle(url: lproj), englishPluralBundle: englishPlurals)
    }

    public var isPseudo: Bool { language == Self.pseudoLanguage }

    /// The text for `english` in this language: its translation filled with its values, else the English.
    public func text(_ english: L10nString) -> String {
        if isPseudo { return L10nFormat.fill(L10nPseudo.transform(english.key), english.args) ?? english.english }
        return translation(of: english) ?? english.english
    }

    /// `english`'s own translation with its values, nil without one.
    func translation(of english: L10nString) -> String? {
        strings[english.key].flatMap { L10nFormat.fill($0, english.args) }
    }

    /// The text for English that was written somewhere else (a command's name, a settings row's title): its
    /// translation when it has one, else itself. Text already translated comes back as it is.
    public func lookup(_ english: String) -> String {
        // Text already in the pseudo-language (a row given L10n.tr's text, then looked up where it shows) stays once.
        if isPseudo, L10nPseudo.isPseudo(english) { return english }
        let literal = L10nString(stringLiteral: english)
        // A numbered name ("Go to Space 3", from `L10n.key("Go to Space \(n)")`) has the number where its key has
        // `%@` (#2389).
        // English has no translations, and Settings sorts its shortcuts by lookup: skip building the key there.
        if !isPseudo, !strings.isEmpty, strings[literal.key] == nil, let numbered = Self.numbered(english), strings[numbered.key] != nil {
            return text(numbered)
        }
        return text(literal)
    }

    /// `english` with each run of digits as a value: "Go to Space 3" is key "Go to Space %@" with "3".
    private static func numbered(_ english: String) -> L10nString? {
        var key = "", args: [String] = [], digits = ""
        for c in english {
            if c.isASCII, c.isNumber { digits.append(c); continue }
            if !digits.isEmpty { key += "%@"; args.append(digits); digits = "" }
            key += c == "%" ? "%%" : String(c)
        }
        if !digits.isEmpty { key += "%@"; args.append(digits) }
        return args.isEmpty ? nil : L10nString(key: key, args: args)
    }

    /// The translation of `key`, else `english`: for a word that needs a translation of its own (L10n.lookup).
    public func lookup(_ key: String, english: String) -> String {
        isPseudo ? lookup(english) : strings[key] ?? english
    }

    /// Counted text, as `%lld tabs` with `count`: the language's `.stringsdict` form for that count, else English's,
    /// else the key with the count in it.
    public func plural(_ key: String, one: String? = nil, _ count: Int) -> String {
        let format = pluralFormat(key, one: count == 1 ? one : nil)
        let text = String(format: format.text, locale: Locale(identifier: format.language), Int64(count))
        return isPseudo ? L10nPseudo.transform(text) : text
    }

    private func pluralFormat(_ key: String, one: String?) -> (text: String, language: String) {
        if !isPseudo, let bundle = pluralBundle, pluralKeys.contains(key) {
            return (bundle.localizedString(forKey: key, value: key, table: nil), language)
        }
        if let bundle = englishPluralBundle, englishPluralKeys.contains(key) {
            return (bundle.localizedString(forKey: key, value: key, table: nil), "en")
        }
        if let one, L10nPlurals.readsOneNumber(one) { return (one, "en") }
        return (L10nPlurals.readsOneNumber(key) ? key : "%lld", "en")
    }

    /// Words a translator gave a command for the command bar to find it by (`"trigger.newTab" = "вкладка новая";`), as
    /// Arc's English triggers ("little arc") do; none in English.
    public func searchWords(_ id: String) -> [String] {
        guard let words = strings["trigger.\(id)"] else { return [] }
        return words.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
    }

    /// How much of `keys` this language translates, 0…1.
    public func coverage(of keys: Set<String>) -> Double {
        guard !keys.isEmpty else { return 1 }
        return Double(keys.filter { strings[$0] != nil }.count) / Double(keys.count)
    }
}
