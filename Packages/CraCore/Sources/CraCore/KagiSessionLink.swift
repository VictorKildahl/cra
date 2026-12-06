import Foundation

/// Kagi's private session link (kagi.com ▸ Settings ▸ Account), on the built-in Kagi engine: searches carry its token,
/// so a profile's incognito spaces and a profile never signed in to Kagi search signed in, as Orion's key button beside
/// the engine does and Kagi's Chromium guide spells out (`https://kagi.com/search?token=TOKEN&q=%s`). Not in Arc
/// (GitHub #1284). The token lives only in the engine's address in Chromium's profile, never in Cra's own settings.
public enum KagiSessionLink {
    static let searchBase = "https://kagi.com/search?"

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

    /// What the card shows of a token: its last four characters.
    public static func masked(_ token: String) -> String { "••••" + token.suffix(4) }

    /// Kagi's tokens are letters, digits, dots, dashes and underscores; anything else can't go in the address as it is.
    static func valid(_ token: String) -> Bool {
        token.count >= 8 && token.count <= 512 && token.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0)
        }
    }
}
