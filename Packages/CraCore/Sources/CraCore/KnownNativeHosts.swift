import Foundation

/// Desktop apps whose browser extension reaches them through a native messaging host, and that install the host's
/// manifest only into the browsers they know, never into Cra's profile. Cra links other browsers' manifests only for
/// the browsers the person imported from (reading Chrome's folder unasked set off macOS's "Data Access Blocked",
/// #757), so someone who never imported had no 1Password connection: the extension found no host and fell back to
/// signing in on the web (#847). For these apps Cra writes the manifest itself when the app's helper is installed,
/// with what the app writes for Chrome; a manifest linked from a browser, or the person's own file, comes first.
public enum KnownNativeHosts {
    public struct Host: Equatable, Sendable {
        /// The host's name, which the extension passes to `connectNative`; the manifest is `<name>.json`.
        public let name: String
        public let description: String
        /// The helper, as the app installs it; the first one that exists goes in the manifest. A path that starts with
        /// `~/` is in the person's home folder, the `home` that `manifests` is given.
        public let paths: [String]
        public let allowedOrigins: [String]
        /// The app drives the browser through its extension, as an agent does through Cra's MCP: its manifest is written
        /// only while Settings ▸ Advanced ▸ Allow local agents to control Cra is on.
        public var needsLocalAgents = false

        public var fileName: String { name + ".json" }

        /// The manifest, as Chromium reads it (and as the app writes it for Chrome), for the helper at `path`.
        public func manifest(path: String) -> Data {
            let object: [String: Any] = [
                "name": name, "description": description, "path": path, "type": "stdio", "allowed_origins": allowedOrigins,
            ]
            return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        }
    }

    /// 1Password 8, from the manifest it installs for Chrome (26 Nov 2026): its extensions' ids, the Web Store's
    /// aeblfdkhhhdcdjpifhhbdiojplfjncoa among them, and its Browser Helper inside 1Password.app.
    public static let onePassword = Host(
        name: "com.1password.1password", description: "1Password BrowserSupport",
        paths: ["/Applications/1Password.app/Contents/Library/LoginItems/1Password Browser Helper.app/Contents/MacOS/1Password-BrowserSupport"],
        allowedOrigins: [
            "chrome-extension://hjlinigoblmkhjejkmbegnoaljkphmgo/", "chrome-extension://bkpbhnjcbehoklfkljkkbbmipaphipgl/",
            "chrome-extension://gejiddohjgogedgjnonbofjigllpkmbf/", "chrome-extension://khgocmkkpikpnmmkgmdnfckapcdkgfaf/",
            "chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/", "chrome-extension://dppgmdbiimibapkepcbdbmkaabgiofem/",
        ])

    /// Bitwarden's desktop app, from the manifest it writes for Chrome (native-messaging.main.ts, 28 Nov 2026): its
    /// `desktop_proxy` next to the app's executable, the same in the direct download and the Mac App Store copy, and
    /// the Chrome Web Store, Chrome beta, Edge and Opera extensions. Without it the extension can't reach the app, so
    /// "Unlock with biometrics" stays off (#918, #920).
    public static let bitwarden = Host(
        name: "com.8bit.bitwarden", description: "Bitwarden desktop <-> browser bridge",
        paths: ["/Applications/Bitwarden.app/Contents/MacOS/desktop_proxy"],
        allowedOrigins: [
            "chrome-extension://nngceckbapebfimnlniiiahkandclblb/", "chrome-extension://hccnnhgbibccigepcmlgppchkpfdophk/",
            "chrome-extension://jbkfoedolllekgbhcbcoahefnbanhhlh/", "chrome-extension://ccnckbpmaceehanjmeomladnmlffdjgn/",
        ])

    /// Claude Code, from the manifest it writes for Chrome, Brave, Arc, Edge, Chromium, Vivaldi and Opera (30 Nov
    /// 2026): its `chrome-native-host` script in `~/.claude/chrome`, and the Claude in Chrome extension. Without it the
    /// extension can't reach Claude Code (#920). Claude Code then works in the browser's pages, so only with local
    /// agents allowed.
    public static let claudeCode = Host(
        name: "com.anthropic.claude_code_browser_extension", description: "Claude Code Browser Extension Native Host",
        paths: ["~/.claude/chrome/chrome-native-host"],
        allowedOrigins: ["chrome-extension://fcoeoabgfenejglbffodgkkbkcdhcgfn/"], needsLocalAgents: true)

    public static let all: [Host] = [onePassword, bitwarden, claudeCode]

    /// The manifests Cra writes: each known host whose helper `exists`, unless `linked` (the file names already in
    /// Cra's NativeMessagingHosts folder: linked from a browser, or the person's own) has it, or it needs `localAgents`
    /// (Allow local agents to control Cra) and that is off. A `~/` path is looked for in `home`. File name → contents.
    public static func manifests(linked: Set<String>, exists: (String) -> Bool, localAgents: Bool = false,
                                 home: String = NSHomeDirectory(), hosts: [Host] = all) -> [(file: String, data: Data)] {
        hosts.compactMap { host in
            let paths = host.paths.map { $0.hasPrefix("~/") ? (home as NSString).appendingPathComponent(String($0.dropFirst(2))) : $0 }
            guard !linked.contains(host.fileName), localAgents || !host.needsLocalAgents,
                  let path = paths.first(where: exists) else { return nil }
            return (host.fileName, host.manifest(path: path))
        }
    }
}
