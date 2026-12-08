import Foundation

/// Kagi's private session link (kagi.com ▸ Settings ▸ Account), on the built-in Kagi engine: searches carry its token,
/// so a profile's incognito spaces and a profile never signed in to Kagi search signed in, as Orion's key button beside
/// the engine does and Kagi's Chromium guide spells out (`https://kagi.com/search?token=TOKEN&q=%s`). Not in Arc
/// (GitHub #1284). The token lives only in the profile's folder (the engine's address in Chromium's prefs, and a file of
/// its own, `fileName`), never in Cra's own settings, sync or reports. The file keeps it when another Kagi provider, as
/// the Kagi Search extension's own, takes the default's place without it (GitHub #1297).
public enum KagiSessionLink {
    static let searchBase = "https://kagi.com/search?"
    /// The token's file in the profile's folder, beside Chromium's Preferences.
    public static let fileName = "Cra Kagi Session Link"

    /// Whether `engine` is Kagi's, so its card offers a session link.
    public static func offers(_ engine: ChromiumSearchEngine) -> Bool {
        guard let host = URLComponents(string: engine.url)?.host?.lowercased() else { return false }
        return host == "kagi.com" || host == "www.kagi.com"
    }

    /// The token in what was pasted: the session link, or the token alone. Nil when it is neither.
    public static func token(in pasted: String) -> String? {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("/") || text.contains("?") {
            let address = text.lowercased().hasPrefix("http") ? text : "https://" + text
            guard let parts = URLComponents(string: address), let host = parts.host?.lowercased(),
                  host == "kagi.com" || host == "www.kagi.com",
                  let token = parts.queryItems?.first(where: { $0.name == "token" })?.value else { return nil }
            return valid(token) ? token : nil
        }
        return valid(text) ? text : nil
    }

    /// `engine` searching with `token`, or without one when it is nil. Its row, name and suggestions stay as they are.
    public static func engine(_ engine: ChromiumSearchEngine, token: String?) -> ChromiumSearchEngine {
        var e = engine
        e.url = searchBase + (token.map { "token=\($0)&" } ?? "") + "q={searchTerms}"
        return e
    }

    /// The token `engine` searches with, if any.
    public static func token(of engine: ChromiumSearchEngine) -> String? {
        guard offers(engine) else { return nil }
        return URLComponents(string: engine.url)?.queryItems?.first { $0.name == "token" }?.value.flatMap { valid($0) ? $0 : nil }
    }

    /// `engine` as the profile searches with it: a Kagi engine without a token of its own takes the saved one.
    public static func searching(_ engine: ChromiumSearchEngine, saved: String?) -> ChromiumSearchEngine {
        guard let saved, offers(engine), token(of: engine) == nil else { return engine }
        return self.engine(engine, token: saved)
    }

    /// The saved token in the file's contents, if they hold one.
    public static func saved(fromFile data: Data?) -> String? {
        guard let data, let text = String(data: data, encoding: .utf8) else { return nil }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return valid(token) ? token : nil
    }

    /// What the file holds for `token`.
    public static func fileContents(_ token: String) -> Data { Data(token.utf8) }

    /// A Kagi search address carrying `token` (the iPhone's Kagi engine, GitHub #1284): `https://kagi.com/search?q=…`
    /// becomes `https://kagi.com/search?token=…&q=…`. Anything else, or no valid token, stays as it is.
    public static func address(_ searchURL: String, token: String?) -> String {
        guard let token, valid(token), searchURL.hasPrefix(searchBase),
              !searchURL.dropFirst(searchBase.count).hasPrefix("token=") else { return searchURL }
        return searchBase + "token=\(token)&" + searchURL.dropFirst(searchBase.count)
    }

    /// What the card shows of a token: its last four characters.
    public static func masked(_ token: String) -> String { "••••" + token.suffix(4) }

    /// Kagi's tokens are letters, digits, dots, dashes and underscores; anything else can't go in the address as it is.
    static func valid(_ token: String) -> Bool {
        token.count >= 8 && token.count <= 512 && token.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0)
        }
    }
}
