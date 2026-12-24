import Foundation

/// Cra's own text in the Mac's (or iPhone's) language (Discussion #240).
///
/// Code keeps writing English; `L10n.tr("Close Tab")` returns it in the language the app runs in, or the English
/// itself where that language has no translation. The app installs the language's catalog once at launch
/// (`L10n.install`); until then, and in tests, everything is English.
///
/// `scripts/l10n.py` reads the keys off the source: the literal inside `L10n.tr(…)`, `L10n.key(…)` and
/// `L10n.plural(…)`, plus the names the app writes in tables (commands, Settings rows) and looks up with
/// `L10n.lookup`.
public enum L10n {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var catalog = L10nCatalog.english
    }
    private static let box = Box()

    /// The catalog `using` puts in place of the installed one.
    @TaskLocal private static var scoped: L10nCatalog?

    /// The catalog every lookup reads.
    public static var catalog: L10nCatalog {
        if let scoped { return scoped }
        box.lock.lock()
        defer { box.lock.unlock() }
        return box.catalog
    }

    /// The language Cra's text is in: "en", a language code, or `L10nCatalog.pseudoLanguage`.
    public static var language: String { catalog.language }

    /// Makes `catalog` the one every lookup reads (at launch, before any window).
    public static func install(_ catalog: L10nCatalog) {
        box.lock.lock()
        box.catalog = catalog
        box.lock.unlock()
    }

    /// Runs `body` with `catalog` in place of the installed one, for this task alone: a test can read real text in
    /// another language while the suites beside it read English.
    public static func using<T>(_ catalog: L10nCatalog, _ body: () throws -> T) rethrows -> T {
        try $scoped.withValue(catalog, operation: body)
    }

    /// `english` in Cra's language. Interpolated values (`"Switch to \(name)"`) go in where the translation has its
    /// `%@`; they aren't translated themselves.
    public static func tr(_ english: L10nString) -> String {
        catalog.text(english)
    }

    /// `english` in a language that translates it, else `otherwise`: a whole sentence that took over from one put
    /// together, `L10n.tr("Export “\(name)” into Folder", otherwise: L10n.tr("Export “\(name)” into \(folder)"))`.
    public static func tr(_ english: L10nString, otherwise: @autoclosure () -> String) -> String {
        catalog.translation(of: english) ?? otherwise()
    }

    /// English written somewhere else (a command's name, a Settings row's title, passed as a `String`) in Cra's
    /// language, or itself without a translation.
    public static func lookup(_ english: String) -> String {
        catalog.lookup(english)
    }

    /// Text whose English is one word with two meanings ("Open", a button and a state), under a key of its own:
    /// `L10n.lookup(L10n.key("Open state"), english: "Open")` shows `Open` until a language translates `Open state`.
    /// A key split off from a translated text gives that text as `english`, `L10n.tr("Open")`, so no language loses it.
    public static func lookup(_ key: String, english: String) -> String {
        catalog.lookup(key, english: english)
    }

    /// Marks `english` as text a table holds and the app shows through `lookup`: returns it unchanged, in English,
    /// and `scripts/l10n.py` collects it as a key.
    @inline(__always)
    public static func key(_ english: String) -> String { english }

    /// Counted text in Cra's language: `L10n.plural("%lld tabs", count)`. The English forms live in
    /// `resources/l10n/en.lproj/Localizable.stringsdict`.
    /// `one` is the English singular for code that runs without the app's tables (CraCore's tests, a harness).
    public static func plural(_ key: String, one: String? = nil, _ count: Int) -> String {
        catalog.plural(key, one: one, count)
    }

    /// `text` in lower case by the rules of Cra's language: Turkish's "İ" is "i" and its "I" is "ı" (#2389).
    public static func lowercased(_ text: String, language: String = L10n.language) -> String {
        text.lowercased(with: Locale(identifier: language))
    }

    /// `text` in capitals by the rules of Cra's language: Turkish's "i" is "İ" and its "ı" is "I".
    public static func uppercased(_ text: String, language: String = L10n.language) -> String {
        text.uppercased(with: Locale(identifier: language))
    }

    /// The locale for formatting dates, times and numbers in Cra's language (`en_US` in English or pseudo mode).
    public static var locale: Locale {
        let catalog = catalog
        return Locale(identifier: catalog.isPseudo || catalog.language == "en" ? "en_US" : catalog.language)
    }

    /// The locale for the Mac's own dates and times inside Cra's text: Cra's language with the Mac's region and its 12- or
    /// 24-hour clock, so a Japanese Mac's Cra in English doesn't mix the two (#240). `mac` is the Mac's own.
    public static func dateLocale(mac: Locale = .current) -> Locale {
        let language = catalog.isPseudo ? "en" : language
        // Its language and script, which "zh-CN" leaves out: Simplified and Traditional Chinese write dates differently.
        func written(_ l: Locale.Language) -> [String?] {
            let whole = Locale.Language(identifier: l.maximalIdentifier)
            return [whole.languageCode?.identifier, whole.script?.identifier]
        }
        if written(mac.language) == written(Locale.Language(identifier: language)) { return mac }
        var parts = Locale.Components(locale: mac)
        let region = parts.languageComponents.region
        parts.languageComponents = Locale.Language.Components(identifier: language)
        parts.languageComponents.region = region
        return Locale(components: parts)
    }

    /// Writes how long ago something was in Cra's language: "3 minutes ago", and "1 day ago" or, `named`, "yesterday".
    public static func ago(named: Bool = false) -> RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .full
        f.dateTimeStyle = named ? .named : .numeric
        return f
    }

    /// "3 minutes ago" in Cra's language.
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        ago().localizedString(for: date, relativeTo: now)
    }

    /// A language's name in Cra's language, as the system has it: "de" is "German", and "Almanca" in Turkish (#2469).
    /// Nil for a code the system doesn't know.
    public static func languageName(_ code: String) -> String? {
        let locale = locale
        return locale.localizedString(forIdentifier: code) ?? locale.localizedString(forLanguageCode: code)
    }

    /// The words Cra's translators gave command `id` for the command bar (`trigger.<id>` in their file).
    public static func searchWords(_ id: String) -> [String] {
        catalog.searchWords(id)
    }

    /// The names a search should match for `english` (a command, a Settings row): its English, and its translation
    /// when Cra runs in another language, so both the Mac's words and English ones (from habit, a tutorial, Arc)
    /// find it.
    public static func searchNames(_ english: String) -> [String] {
        L10nLanguage.searchNames(english: english, translated: lookup(english))
    }
}
