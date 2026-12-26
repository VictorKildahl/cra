import Foundation

/// Internationalized domain names as people read them: `xn--90afbaegsvtbbvj3lm.xn--p1ai` reads
/// `мысдобройодежды.рф` in the address bar, the toolbar, the command bar and the Little Window, as in Chrome and
/// Arc (GitHub #1148). Chromium hands Cra the page's address with its host in Punycode (ASCII), and Cra showed it
/// that way, so a Cyrillic address couldn't be read or edited.
///
/// Only what is shown changes. Keys, history and what is copied keep the address Chromium gave, and a host typed
/// in Unicode goes back to Chromium, which encodes it itself.
///
/// A host is shown in Unicode only when every label passes checks modelled on Chrome's IDN spoof checker
/// (components/url_formatter/spoof_checks), so an address can't pass itself off as another one. Anything else
/// stays in Punycode, as before:
/// - each decoded label is letters of one script, with digits and hyphens. Latin (with the accented letters of
///   European languages and Vietnamese), Cyrillic, Greek, Hebrew, Arabic, Thai, Devanagari, Hangul, and the Han,
///   Hiragana and Katakana of Chinese and Japanese, which may mix with each other and with ASCII as in Chrome's
///   "highly restrictive" profile. `pаypal` with a Cyrillic а is two scripts and stays Punycode.
/// - a Cyrillic label made only of letters that look Latin (`аррӏе`) stays Punycode unless the domain ends in a
///   Cyrillic name or in one of the TLDs Chrome lets them in (bg, by, kz, pyc, ru, su, ua, uz). Greek the same,
///   outside gr and ελ.
/// - no punctuation, symbols, spaces, joiners or other invisible characters, and no letters known as lookalikes
///   (dotless ı, long ſ, kra ĸ).
/// - accented Latin that only copies a well-known name (`páypal`) stays Punycode, as Chrome's top-domain check keeps it.
/// - all labels or none: one label that fails keeps the whole host in Punycode.
public enum IDNDisplay {
    /// `host` (ASCII, as Chromium gives it) as Cra shows it.
    public static func host(_ host: String) -> String {
        guard mayContainPunycode(host) else { return host }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.contains(where: { $0.lowercased().hasPrefix("xn--") }) else { return host }
        var decoded: [String] = []
        for label in labels {
            if label.lowercased().hasPrefix("xn--") {
                guard let unicode = Punycode.decode(String(label.dropFirst(4))),
                      unicode.unicodeScalars.contains(where: { !$0.isASCII }) else { return host }
                decoded.append(unicode)
            } else {
                decoded.append(label.lowercased())
            }
        }
        let tld = decoded.last(where: { !$0.isEmpty }) ?? ""
        for label in decoded where !isSafe(label, tld: tld) { return host }
        return decoded.joined(separator: ".")
    }

    /// `url` with its host as Cra shows it; the rest as it is. Only addresses with a host (`scheme://host`).
    public static func url(_ url: String) -> String {
        guard mayContainPunycode(url) else { return url }
        guard let schemeEnd = url.range(of: "://") else { return url }
        let authorityStart = schemeEnd.upperBound
        let rest = url[authorityStart...]
        let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? url.endIndex
        let authority = url[authorityStart..<authorityEnd]
        // Past any user info, up to a port.
        let hostStart = authority.lastIndex(of: "@").map { authority.index(after: $0) } ?? authority.startIndex
        let afterUser = authority[hostStart...]
        guard !afterUser.hasPrefix("[") else { return url }  // an IPv6 address
        let hostEnd = afterUser.firstIndex(of: ":") ?? afterUser.endIndex
        let host = String(afterUser[..<hostEnd])
        let shown = self.host(host)
        guard shown != host else { return url }
        return String(url[..<hostStart]) + shown + url[hostEnd...]
    }

    private static func mayContainPunycode(_ s: String) -> Bool {
        if let found = s.utf8.withContiguousStorageIfAvailable({ buf -> Bool in
            let count = buf.count
            guard count >= 4 else { return false }
            let limit = count - 3
            var i = 0
            while i < limit {
                if (buf[i] | 0x20) == 0x78 && (buf[i + 1] | 0x20) == 0x6E && buf[i + 2] == 0x2D && buf[i + 3] == 0x2D {
                    return true
                }
                i += 1
            }
            return false
        }) {
            return found
        }
        return s.range(of: "xn--", options: .caseInsensitive) != nil
    }

    // MARK: Checks

    enum Script: Hashable { case latin, cyrillic, greek, hebrew, arabic, thai, devanagari, hangul, han, kana }

    /// Chrome's mixes (ICU's highly restrictive profile): Latin with Han and Kana (Japanese), with Han
    /// (Chinese), with Han and Hangul (Korean). Everything else is one script.
    private static let allowedMixes: [Set<Script>] = [[.latin, .han, .kana], [.latin, .han, .hangul]]

    static func isSafe(_ label: String, tld: String) -> Bool {
        var scripts = Set<Script>()
        for s in label.unicodeScalars {
            let v = s.value
            if (0x30...0x39).contains(v) || v == 0x2D { continue }  // digits and hyphen
            guard let script = script(of: v) else { return false }
            scripts.insert(script)
        }
        if scripts.count > 1, !allowedMixes.contains(where: { scripts.isSubset(of: $0) }) { return false }
        if scripts == [.cyrillic], isLatinAlike(label, letters: cyrillicLatinAlike), !cyrillicLookalikesAllowed(tld: tld) { return false }
        if scripts == [.greek], isLatinAlike(label, letters: greekLatinAlike), !["gr", "ελ"].contains(tld) { return false }
        // páypal: accents on a name people know, which Chrome catches against its list of top domains.
        if scripts == [.latin], wellKnownNames.contains(label.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)) {
            return false
        }
        return true
    }

    /// Names an accented copy of which would pass for the site (a short stand-in for Chrome's top domains list).
    static let wellKnownNames: Set<String> = [
        "google", "gmail", "youtube", "facebook", "instagram", "whatsapp", "messenger", "apple", "icloud", "microsoft",
        "outlook", "office", "live", "hotmail", "amazon", "paypal", "netflix", "spotify", "twitter", "linkedin", "github",
        "gitlab", "dropbox", "yahoo", "bing", "reddit", "wikipedia", "ebay", "adobe", "binance", "coinbase", "kraken",
        "stripe", "shopify", "discord", "telegram", "signal", "tiktok", "snapchat", "pinterest", "twitch", "zoom",
        "slack", "notion", "openai", "chatgpt", "claude", "anthropic", "steam", "steampowered", "epicgames", "roblox",
        "booking", "airbnb", "uber", "visa", "mastercard", "americanexpress", "chase", "wellsfargo", "bankofamerica",
        "citibank", "hsbc", "barclays", "santander", "revolut", "wise", "blockchain", "metamask", "ledger", "proton",
        "protonmail", "yandex", "mail", "vk", "ok", "sberbank", "tinkoff", "gosuslugi", "ozon", "wildberries", "avito",
    ]

    private static func script(of v: UInt32) -> Script? {
        switch v {
        case 0x61...0x7A: return .latin
        // Latin-1 and Extended-A letters, without × ÷ and the lookalikes ı (dotless i), ĸ (kra), ŀ, ŉ, ſ (long s).
        case 0xF7, 0xD7, 0x131, 0x138, 0x140, 0x149, 0x17F: return nil
        case 0xC0...0x17F: return .latin
        case 0x1EA0...0x1EF9: return .latin  // Vietnamese
        case 0x430...0x45F, 0x460...0x481, 0x48A...0x52F: return .cyrillic
        case 0x386, 0x388...0x38A, 0x38C, 0x38E...0x3A1, 0x3A3...0x3CE: return .greek
        case 0x5D0...0x5EA, 0x5F0...0x5F2: return .hebrew
        case 0x621...0x63A, 0x641...0x652, 0x660...0x669, 0x670...0x6D3, 0x6F0...0x6F9: return .arabic
        case 0xE01...0xE3A, 0xE40...0xE4E, 0xE50...0xE59: return .thai
        case 0x901...0x963, 0x966...0x96F: return .devanagari
        case 0xAC00...0xD7A3: return .hangul
        case 0x3400...0x4DBF, 0x4E00...0x9FFF: return .han
        case 0x3041...0x3096, 0x30A1...0x30FA, 0x30FC: return .kana
        default: return nil
        }
    }

    /// Cyrillic letters that read as Latin ones, after Chrome's `cyrillic_letters_latin_alike_`.
    static let cyrillicLatinAlike: Set<Character> = Set("асԁеһіјӏорԗԛѕԝхуъьҽпгѵѡ")
    /// Greek letters that read as Latin ones.
    static let greekLatinAlike: Set<Character> = Set("αικνορτυχ")

    private static func isLatinAlike(_ label: String, letters: Set<Character>) -> Bool {
        label.allSatisfy { $0.isNumber || $0 == "-" || letters.contains($0) }
    }

    /// Chrome lets whole-Cyrillic lookalike names into Cyrillic TLDs and these country ones.
    private static func cyrillicLookalikesAllowed(tld: String) -> Bool {
        ["bg", "by", "kz", "pyc", "ru", "su", "ua", "uz"].contains(tld)
            || tld.unicodeScalars.contains { script(of: $0.value) == .cyrillic }
    }
}

/// RFC 3492 Punycode, decoding only: what follows `xn--` in a label.
enum Punycode {
    private static let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700, initialBias = 72, initialN = 0x80

    static func decode(_ input: String) -> String? {
        let scalars = Array(input.lowercased().unicodeScalars)
        guard !scalars.isEmpty, scalars.allSatisfy(\.isASCII) else { return nil }
        var output: [UnicodeScalar] = []
        var basicEnd = 0
        if let delimiter = scalars.lastIndex(of: "-") {
            output = Array(scalars[..<delimiter])
            basicEnd = delimiter + 1
        }
        var n = initialN, i = 0, bias = initialBias
        var pos = basicEnd
        while pos < scalars.count {
            let oldI = i
            var w = 1
            var k = base
            while true {
                guard pos < scalars.count, let digit = digitValue(scalars[pos]) else { return nil }
                pos += 1
                let (product, o1) = digit.multipliedReportingOverflow(by: w)
                let (sum, o2) = i.addingReportingOverflow(product)
                guard !o1, !o2 else { return nil }
                i = sum
                let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                if digit < t { break }
                let (nextW, o3) = w.multipliedReportingOverflow(by: base - t)
                guard !o3 else { return nil }
                w = nextW
                k += base
            }
            bias = adapt(delta: i - oldI, count: output.count + 1, first: oldI == 0)
            let (nextN, o4) = n.addingReportingOverflow(i / (output.count + 1))
            guard !o4, nextN <= 0x10FFFF, let scalar = UnicodeScalar(nextN) else { return nil }
            n = nextN
            i %= output.count + 1
            output.insert(scalar, at: i)
            i += 1
        }
        var result = String.UnicodeScalarView()
        result.append(contentsOf: output)
        return String(result)
    }

    private static func digitValue(_ s: UnicodeScalar) -> Int? {
        switch s.value {
        case 0x61...0x7A: return Int(s.value - 0x61)
        case 0x30...0x39: return Int(s.value - 0x30) + 26
        default: return nil
        }
    }

    private static func adapt(delta: Int, count: Int, first: Bool) -> Int {
        var delta = first ? delta / damp : delta / 2
        delta += delta / count
        var k = 0
        while delta > ((base - tMin) * tMax) / 2 {
            delta /= base - tMin
            k += base
        }
        return k + (base - tMin + 1) * delta / (delta + skew)
    }
}
