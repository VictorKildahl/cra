import Foundation

/// Counted text ("%lld tabs") in a language's `Localizable.stringsdict` (Discussion #240). Foundation picks the form
/// for a count (one, few, many, other…) by the language's own rules; Cra only checks first that every form reads
/// the one number it is given and nothing else, so a broken entry falls back to English instead of crashing.
public enum L10nPlurals {
    static let integer = try! NSRegularExpression(pattern: "%(?:(\\d+)\\$)?(?:l{0,2})[di]")
    static let anySpec = try! NSRegularExpression(pattern: "%(?:%|#@[A-Za-z0-9_]+@|(?:\\d+\\$)?[-+ 0#]*\\d*(?:\\.\\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaAF])")

    /// Whether `format` reads at most one whole number, and no other value: `%lld`, `%d`, `%1$lld`, `%%`, or
    /// `%#@name@` for a `.stringsdict` variable.
    public static func readsOneNumber(_ format: String) -> Bool {
        let range = NSRange(format.startIndex..., in: format)
        let specs = anySpec.matches(in: format, range: range).compactMap { Range($0.range, in: format).map { String(format[$0]) } }
        var unnumbered = 0
        for spec in specs where spec != "%%" && !spec.hasPrefix("%#@") {
            let whole = NSRange(spec.startIndex..., in: spec)
            guard let m = integer.firstMatch(in: spec, range: whole), m.range == whole else { return false }
            if let r = Range(m.range(at: 1), in: spec) {
                guard spec[r] == "1" else { return false }
            } else {
                unnumbered += 1
            }
        }
        // A lone `%` that isn't a spec (`100 %`) would be read as one by Foundation.
        let stripped = anySpec.stringByReplacingMatches(in: format, range: range, withTemplate: "")
        return unnumbered <= 1 && !stripped.contains("%")
    }

    /// The keys of the `.stringsdict` in `bundle` whose every form reads at most one whole number.
    public static func safeKeys(in bundle: Bundle?) -> Set<String> {
        guard let url = bundle?.bundleURL.appendingPathComponent("Localizable.stringsdict"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        return Set(plist.compactMap { key, value in safe(value) ? key : nil })
    }

    /// Whether one `.stringsdict` entry is safe: its format names one variable it defines (Cra passes one count), a
    /// whole-number plural whose forms read at most that number.
    static func safe(_ entry: Any) -> Bool {
        guard let entry = entry as? [String: Any], let format = entry["NSStringLocalizedFormatKey"] as? String else { return false }
        let variables = try! NSRegularExpression(pattern: "%#@([A-Za-z0-9_]+)@")
        let names = variables.matches(in: format, range: NSRange(format.startIndex..., in: format))
            .compactMap { Range($0.range(at: 1), in: format).map { String(format[$0]) } }
        // The variable reads the count; anything else in the format would read a second value Cra doesn't pass.
        let rest = variables.stringByReplacingMatches(in: format, range: NSRange(format.startIndex..., in: format), withTemplate: "")
            .replacingOccurrences(of: "%%", with: "")
        guard names.count == 1, !rest.contains("%") else { return false }
        for name in names {
            guard let variable = entry[name] as? [String: Any],
                  variable["NSStringFormatSpecTypeKey"] as? String == "NSStringPluralRuleType",
                  let type = variable["NSStringFormatValueTypeKey"] as? String,
                  ["d", "i", "ld", "li", "lld", "lli"].contains(type),
                  variable["other"] is String
            else { return false }
            for form in ["zero", "one", "two", "few", "many", "other"] {
                if let value = variable[form] {
                    guard let text = value as? String, readsOneNumber(text), !text.contains("%#@") else { return false }
                }
            }
        }
        return true
    }
}
