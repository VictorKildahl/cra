import Foundation

/// Desktop apps (1Password, Bitwarden, AdGuard, Proton Pass, StopTheMadness Pro, Free Download Manager, Enpass, D.Launcher 2) whose browser extension reaches them through a native messaging host,
/// and that install the host's manifest only into the browsers they know, never into Cra's profile. Cra links other browsers' manifests only for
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
        /// only while Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra is on.
        public var needsLocalAgents = false

        public var fileName: String { name + ".json" }

        /// `paths`, a `~/` one in `home`.
        func helperPaths(home: String) -> [String] {
            paths.map { $0.hasPrefix("~/") ? (home as NSString).appendingPathComponent(String($0.dropFirst(2))) : $0 }
        }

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

    /// AdGuard for Mac, from the manifest AdGuard 2.20.3 writes for Chrome: its `adguard-nm` inside Adguard.app (the
    /// installer always puts it in /Applications) and the Browser Assistant's three Chrome extensions. AdGuard writes it
    /// only into the browsers on its own list, and Arc's into Chrome's folder, so after an import from Arc or with none
    /// the Browser Assistant said "AdGuard is not installed or configured incorrectly" (#1009).
    public static let adGuard = Host(
        name: "com.adguard.browser_extension_host.nm", description: "AdGuard Native message connector",
        paths: ["/Applications/Adguard.app/Contents/MacOS/adguard-nm"],
        allowedOrigins: [
            "chrome-extension://calilkfbhgibagenlbchfbiafnacldki/", "chrome-extension://hhaeiccdiaojoofohjiennalnphobkaf/",
            "chrome-extension://fbohpolgemkbfphodcfgnpjcmedcjhpn/",
        ])

    /// Proton Pass for Mac, from the manifest it writes for Chrome (ProtonMail/WebClients nm_install.rs and
    /// native-messaging/config.ts, 6 Dec 2026): its `proton_pass_nm_host` in a bundle of its own under the app's Helpers,
    /// and the Chrome Web Store, Web Store beta and Edge extensions. Proton Pass writes it only into the browsers on its
    /// own list, so the extension said the desktop app wasn't installed and "Unlock with biometrics" never appeared (#1285).
    public static let protonPass = Host(
        name: "me.proton.pass.nm", description: "Proton Pass host for native messaging with the desktop app",
        paths: ["/Applications/Proton Pass.app/Contents/Helpers/proton_pass_nm_host.app/Contents/MacOS/proton_pass_nm_host"],
        allowedOrigins: [
            "chrome-extension://ghmbeldphafepmbegfdlkpapadhbakde/", "chrome-extension://hlaiofkbmjenhgeinjlmkafaipackfjh/",
            "chrome-extension://gcllgfdnfnllodcaambdaknbipemelie/",
        ])

    /// StopTheMadness Pro (Mac App Store), from the manifest it saves for Chrome (28.2, 7 Dec 2026): its Chrome helper in a
    /// bundle of its own inside the app, and the extension the app ships in that bundle's Resources/chromium, loaded
    /// unpacked with no manifest key, so its ID is that folder's path (UnpackedCopies.linksInPlace keeps it). The app
    /// saves the manifest where its save dialog opens, Chrome's folder, so after an import from Arc or Dia, or none, the
    /// extension logged "Specified native messaging host not found" and fell back to blocking scripts that open tabs (#1328).
    public static let stopTheMadnessPro = Host(
        name: "com.underpassapp.stopthemadnesspro", description: "StopTheMadness Pro",
        paths: ["/Applications/StopTheMadness Pro.app/Contents/MacOS/StopTheMadness Chrome.app/Contents/MacOS/StopTheMadness Chrome"],
        allowedOrigins: ["chrome-extension://paflpghjhdjaeapkeiophohkhagfcjih/"])

    /// Free Download Manager, from the manifest it writes for Chrome (8 Dec 2026): its `wenativehost` inside the app, and
    /// the Chrome Web Store and Edge extensions. FDM writes it only into Chrome's folder, so after an import from Arc, or
    /// none, its extension couldn't reach the app and never took a download over (#1382).
    public static let freeDownloadManager = Host(
        name: "org.freedownloadmanager.fdm5.cnh", description: "Free Download Manager",
        paths: ["/Applications/Free Download Manager.app/Contents/MacOS/wenativehost"],
        allowedOrigins: ["chrome-extension://ahmpjcflkgiildlgicmcieglgoilbfdp/", "chrome-extension://mdfcjfioplkdchnhcpcobaheocanedjg/"])

    /// Enpass, from the manifest it writes for Chrome (10 Dec 2026): its EnpassNMHost in a bundle of its own under the app's
    /// Helpers, and the Chrome Web Store extension. Enpass writes it only into the browsers on its own list, so with
    /// nothing imported from one of them the extension found no host and showed "Error 403: the Enpass app denied
    /// access to the data" (#1473).
    public static let enpass = Host(
        name: "io.enpass.enpassnmhost", description: "Enpass Native Messaging Host",
        paths: ["/Applications/Enpass.app/Contents/Helpers/EnpassNMHost.app/Contents/MacOS/EnpassNMHost"],
        allowedOrigins: ["chrome-extension://kmcfomidfpdkfieipokbalgegidffkal/"])

    /// D.Launcher 2 (DITEC), which starts the D.Signer apps that sign documents on slovensko.sk, from the manifest 2.0.7.0
    /// writes for Chrome (23 Dec 2026): its `dBridge2Nm` in a bundle of its own inside the app, and the D.Bridge 2
    /// extensions. Its installer puts the app in `~/Applications`, and writes the manifest only for Chrome, Chromium and
    /// Firefox.
    public static let dLauncher = Host(
        name: "sk.ditec.dbridge2.nm", description: "D.Bridge 2 native messaging host",
        paths: ["~/Applications/D.Launcher 2.app/Contents/Applications/dBridge2Nm.app/Contents/MacOS/dBridge2Nm",
                "/Applications/D.Launcher 2.app/Contents/Applications/dBridge2Nm.app/Contents/MacOS/dBridge2Nm"],
        allowedOrigins: ["chrome-extension://fngbdhimbgbonhlibfmiemipheabfdmj/", "chrome-extension://japafgjbmccagfkbllkgmnafbcoofccp/"])

    /// Claude Code, from the manifest it writes for Chrome, Brave, Arc, Edge, Chromium, Vivaldi and Opera (30 Nov
    /// 2026): its `chrome-native-host` script in `~/.claude/chrome`, and the Claude in Chrome extension. Without it the
    /// extension can't reach Claude Code (#920). Claude Code then works in the browser's pages, so only with local
    /// agents allowed.
    public static let claudeCode = Host(
        name: "com.anthropic.claude_code_browser_extension", description: "Claude Code Browser Extension Native Host",
        paths: ["~/.claude/chrome/chrome-native-host"],
        allowedOrigins: ["chrome-extension://fcoeoabgfenejglbffodgkkbkcdhcgfn/"], needsLocalAgents: true)

    public static let all: [Host] = [onePassword, bitwarden, adGuard, protonPass, stopTheMadnessPro, freeDownloadManager, enpass,
                                     dLauncher, claudeCode]

    /// The manifests Cra writes: each known host whose helper `exists`, unless `linked` (the file names already in
    /// Cra's NativeMessagingHosts folder: linked from a browser, or the person's own) has it, or it needs `localAgents`
    /// (Allow local agents to control Cra) and that is off. A `~/` path is looked for in `home`. File name → contents.
    public static func manifests(linked: Set<String>, exists: (String) -> Bool, localAgents: Bool = false,
                                 home: String = NSHomeDirectory(), hosts: [Host] = all) -> [(file: String, data: Data)] {
        hosts.compactMap { host in
            guard !linked.contains(host.fileName), localAgents || !host.needsLocalAgents,
                  let path = host.helperPaths(home: home).first(where: exists) else { return nil }
            return (host.fileName, host.manifest(path: path))
        }
    }

    /// The manifests Cra doesn't link from a browser's folder or a system folder while `localAgents` (Allow local agents
    /// to control Cra) is off: those of a host that needs it. Claude Code writes its manifest into Chrome's, Arc's and
    /// the other browsers' folders, so after an import from one of them Cra linked it with the setting off, `manifests`
    /// took it for already linked, and `helpersToEnd` ended nothing while it stayed. A file the person put in Cra's own
    /// folder is no link and stays.
    public static func leftOut(localAgents: Bool, hosts: [Host] = all) -> Set<String> {
        localAgents ? [] : Set(hosts.filter(\.needsLocalAgents).map(\.fileName))
    }

    /// The helpers to end once Cra has linked again: those of a host that needs `localAgents` while it is off, and whose
    /// manifest is no longer in Cra's folder (`linked`, as `manifests` takes it). Taking the manifest away only keeps the
    /// extension from connecting again; the helper Chromium already started keeps its connection, and through it Claude
    /// Code kept working in Cra's pages. Chromium starts a helper as Cra's child, in the folder of the manifest's `path`
    /// (NativeProcessLauncher), and it stays there when that path is a script that `exec`s the app, as Claude Code's
    /// does: `children` are Cra's children with their working folders, and those in such a folder (`realPath` of it,
    /// as the system reports a working folder) are the helpers. A `~/` path is in `home`.
    public static func helpersToEnd(children: [(pid: Int32, folder: String)], linked: Set<String>, localAgents: Bool,
                                    home: String = NSHomeDirectory(), realPath: (String) -> String = { $0 },
                                    hosts: [Host] = all) -> [Int32] {
        guard !localAgents else { return [] }
        let folders = Set(hosts.filter { $0.needsLocalAgents && !linked.contains($0.fileName) }
            .flatMap { $0.helperPaths(home: home) }.map { realPath(($0 as NSString).deletingLastPathComponent) })
        return children.filter { folders.contains($0.folder) }.map(\.pid)
    }
}
