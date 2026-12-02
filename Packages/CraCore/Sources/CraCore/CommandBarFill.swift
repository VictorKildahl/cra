import Foundation

/// What the command bar's field shows for a highlighted page row (#1074). Arc's bar runs on Chromium's autocomplete,
/// whose fill drops the scheme only when the shorter text means the same address: `http://` goes (measured on Arc 1.175,
/// 2 Dec 2026: an open tab at http://127.0.0.1:18960/3.html filled "127.0.0.1:18960/3.html"), `https://` stays, so the
/// field holds a link that copies and opens as itself (the reporter's Arc: "https://github.com/VictorKildahl/cra"). Cra
/// dropped https:// too. A bare host loses its trailing slash either way, as Chromium's does.
public enum CommandBarFill {
    public static func address(_ url: String) -> String {
        var t = url
        if t.lowercased().hasPrefix("https://") {
            let host = t.dropFirst("https://".count)
            if host.hasSuffix("/"), !host.dropLast().contains("/") { t.removeLast() }
            return t
        }
        for p in ["http://www.", "http://"] where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)); break }
        if t.hasSuffix("/") { t.removeLast() }
        return t
    }
}
