import Foundation

/// Chromium's own pages under Cra's name, as Arc shows its `arc://` (giladgd, #944): `chrome://settings` reads
/// `cra://settings` wherever Cra writes an address, and `cra://settings` typed in the command bar opens it. Only
/// what is shown and what is typed change: the page is still Chromium's `chrome://` one, and a typed `cra://` never
/// reaches Cra's own command URLs (cra://open, cra://debug), which pages and typing can't use (2026-10-27).
public enum ChromePageAddress {
    public static let chromePrefix = "chrome://"
    public static let craPrefix = "cra://"

    /// `url` as Cra shows it: a Chromium page under `cra://`, a Punycode host in Unicode where that is safe
    /// (IDNDisplay, #1148), anything else as it is.
    public static func display(_ url: String) -> String {
        guard let rest = stripASCIIPrefix(url, prefix: chromePrefixBytes, fallbackPrefix: chromePrefix) else {
            return IDNDisplay.url(url)
        }
        return craPrefix + rest
    }

    public static let arcPrefix = "arc://"

    /// Typed `cra://<page>` is the Chromium page's address, and so is Arc's `arc://<page>` (#1768): an address from Arc's
    /// history or from habit opens the same page. Anything else is left to the rest of the typed-URL rules.
    public static func typed(_ text: String) -> String {
        if let rest = stripASCIIPrefix(text, prefix: craPrefixBytes, fallbackPrefix: craPrefix) {
            return chromePrefix + rest
        }
        if let rest = stripASCIIPrefix(text, prefix: arcPrefixBytes, fallbackPrefix: arcPrefix) {
            return chromePrefix + rest
        }
        return text
    }

    /// The command bar's query matched against shown addresses: a typed `chrome://` finds what shows as `cra://`.
    public static func query(_ q: String) -> String {
        guard let rest = stripASCIIPrefix(q, prefix: chromePrefixBytes, fallbackPrefix: chromePrefix) else {
            return q
        }
        return craPrefix + rest
    }

    private static let chromePrefixBytes: [UInt8] = Array("chrome://".utf8)
    private static let craPrefixBytes: [UInt8] = Array("cra://".utf8)
    private static let arcPrefixBytes: [UInt8] = Array("arc://".utf8)

    /// Zero-allocation case-insensitive ASCII prefix check returning the suffix slice on match.
    private static func stripASCIIPrefix(_ s: String, prefix: [UInt8], fallbackPrefix: String) -> Substring? {
        let n = prefix.count
        // 1 = match, 0 = no match, -1 = non-ASCII byte right after prefix or non-contiguous storage.
        let state = s.utf8.withContiguousStorageIfAvailable { buf -> Int in
            guard buf.count >= n else { return 0 }
            for i in 0..<n {
                let b = buf[i]
                let lower = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
                if lower != prefix[i] { return 0 }
            }
            // If the byte immediately after the prefix is non-ASCII, a combining mark could fuse with '/'.
            if buf.count > n && buf[n] >= 0x80 { return -1 }
            return 1
        } ?? -1
        if state == 0 { return nil }
        if state == 1 { return s[s.utf8.index(s.startIndex, offsetBy: n)...] }
        guard s.lowercased().hasPrefix(fallbackPrefix) else { return nil }
        return s.dropFirst(fallbackPrefix.count)
    }
}
