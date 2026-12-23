import CraCore
import Foundation
import Testing

/// Desktop apps' native messaging manifests Cra writes itself, for someone who never imported from a browser (#847).
struct KnownNativeHostsTests {
    static let helper = KnownNativeHosts.onePassword.paths[0]

    /// With nothing imported, Cra's folder had no 1Password manifest, so the extension's `connectNative` found no host
    /// and 1Password fell back to signing in on the web. With 1Password installed Cra writes the manifest 1Password
    /// writes for Chrome.
    @Test(.bug("https://github.com/crabrowser/cra/issues/847"))
    func onePasswordInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.helper })
        #expect(written.map(\.file) == ["com.1password.1password.json"])
        let manifest = try #require(try JSONSerialization.jsonObject(with: written[0].data) as? [String: Any])
        #expect(manifest["name"] as? String == "com.1password.1password")
        #expect(manifest["path"] as? String == Self.helper)
        #expect(manifest["type"] as? String == "stdio")
        let origins = try #require(manifest["allowed_origins"] as? [String])
        #expect(origins.contains("chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/"), "the Web Store's 1Password")
        #expect(origins.count == 6)
    }

    /// Not installed: nothing written. Already linked from an imported browser, or the person's own file: that one
    /// stays, nothing written over it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/847"))
    func onlyWhenInstalledAndNotAlreadyThere() {
        #expect(KnownNativeHosts.manifests(linked: [], exists: { _ in false }).isEmpty)
        #expect(KnownNativeHosts.manifests(linked: ["com.1password.1password.json"], exists: { $0 == Self.helper }).isEmpty)
        #expect(KnownNativeHosts.manifests(linked: ["com.other.json"], exists: { $0 == Self.helper }).count == 1)
    }

    static let bitwardenProxy = "/Applications/Bitwarden.app/Contents/MacOS/desktop_proxy"

    /// Bitwarden also writes its manifest only into the browsers it knows, so with nothing imported from Chrome (or
    /// an import from Zen or Firefox) the extension found no desktop app and "Unlock with biometrics" stayed off.
    /// With Bitwarden installed Cra writes the manifest Bitwarden writes for Chrome: its `desktop_proxy` and the
    /// Chrome Web Store, Chrome beta, Edge and Opera extensions (Bitwarden's native-messaging.main.ts, 28 Nov 2026).
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"), .bug("https://github.com/crabrowser/cra/issues/918"))
    func bitwardenInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.bitwardenProxy })
        #expect(written.map(\.file) == ["com.8bit.bitwarden.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "com.8bit.bitwarden")
        #expect(manifest["description"] as? String == "Bitwarden desktop <-> browser bridge")
        #expect(manifest["path"] as? String == Self.bitwardenProxy)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == [
            "chrome-extension://nngceckbapebfimnlniiiahkandclblb/", "chrome-extension://hccnnhgbibccigepcmlgppchkpfdophk/",
            "chrome-extension://jbkfoedolllekgbhcbcoahefnbanhhlh/", "chrome-extension://ccnckbpmaceehanjmeomladnmlffdjgn/",
        ])
    }

    /// A Bitwarden manifest already linked (from an imported Chrome, or the person's own copy) stays; with both apps
    /// installed and neither linked, both are written.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func bitwardenLinkedStaysAndBothAppsGetTheirs() {
        let both: (String) -> Bool = { $0 == Self.helper || $0 == Self.bitwardenProxy }
        #expect(KnownNativeHosts.manifests(linked: ["com.8bit.bitwarden.json"], exists: both).map(\.file) == ["com.1password.1password.json"])
        #expect(Set(KnownNativeHosts.manifests(linked: [], exists: both).map(\.file)) == ["com.1password.1password.json", "com.8bit.bitwarden.json"])
    }

    static let adGuardHelper = "/Applications/Adguard.app/Contents/MacOS/adguard-nm"

    /// AdGuard for Mac writes its manifest only into the folders of the browsers in its own list, and files Arc under
    /// Chrome's folder, so an import from Arc (or no import) left Cra without it: the Browser Assistant's
    /// `connectNative` found no host and the popup said "AdGuard is not installed or configured incorrectly". With
    /// AdGuard installed Cra writes the manifest AdGuard 2.20.3 writes for Chrome: its `adguard-nm` and the Browser
    /// Assistant's three Chrome extension ids, the Web Store's fbohpolgemkbfphodcfgnpjcmedcjhpn among them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1009"))
    func adGuardInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.adGuardHelper })
        #expect(written.map(\.file) == ["com.adguard.browser_extension_host.nm.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "com.adguard.browser_extension_host.nm")
        #expect(manifest["description"] as? String == "AdGuard Native message connector")
        #expect(manifest["path"] as? String == Self.adGuardHelper)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == [
            "chrome-extension://calilkfbhgibagenlbchfbiafnacldki/", "chrome-extension://hhaeiccdiaojoofohjiennalnphobkaf/",
            "chrome-extension://fbohpolgemkbfphodcfgnpjcmedcjhpn/",
        ])
        // Linked from a browser that has it (an import from Chrome), or the person's own copy: that one stays.
        #expect(KnownNativeHosts.manifests(linked: ["com.adguard.browser_extension_host.nm.json"], exists: { $0 == Self.adGuardHelper }).isEmpty)
    }

    static let protonPassHelper = "/Applications/Proton Pass.app/Contents/Helpers/proton_pass_nm_host.app/Contents/MacOS/proton_pass_nm_host"

    /// Proton Pass for Mac writes its host's manifest only into the browsers on its own list, so with nothing imported
    /// the extension's connectNative failed, it said the desktop app wasn't installed, and "Unlock with biometrics" never
    /// appeared. Cra writes the manifest Proton Pass writes for Chrome (nm_install.rs, 6 Dec 2026).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1285"))
    func protonPassInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.protonPassHelper })
        #expect(written.map(\.file) == ["me.proton.pass.nm.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "me.proton.pass.nm")
        #expect(manifest["description"] as? String == "Proton Pass host for native messaging with the desktop app")
        #expect(manifest["path"] as? String == Self.protonPassHelper)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == [
            "chrome-extension://ghmbeldphafepmbegfdlkpapadhbakde/", "chrome-extension://hlaiofkbmjenhgeinjlmkafaipackfjh/",
            "chrome-extension://gcllgfdnfnllodcaambdaknbipemelie/",
        ])
        #expect(KnownNativeHosts.manifests(linked: ["me.proton.pass.nm.json"], exists: { $0 == Self.protonPassHelper }).isEmpty,
                "one linked from Chrome, or the person's own, stays")
    }

    static let stopTheMadnessHelper = "/Applications/StopTheMadness Pro.app/Contents/MacOS/StopTheMadness Chrome.app/Contents/MacOS/StopTheMadness Chrome"

    /// StopTheMadness Pro saves its host's manifest where its save dialog opens, Chrome's folder, so after an import from
    /// Arc or Dia, or none, its extension logged "Specified native messaging host not found" and fell back to blocking
    /// the scripts that open new tabs (links in ChatGPT's answers did nothing). Cra writes the manifest the app saves for
    /// Chrome: its helper and the ID Chromium gives the extension folder in the app (UnpackedCopies.linksInPlace).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1328"))
    func stopTheMadnessProInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.stopTheMadnessHelper })
        #expect(written.map(\.file) == ["com.underpassapp.stopthemadnesspro.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "com.underpassapp.stopthemadnesspro")
        #expect(manifest["description"] as? String == "StopTheMadness Pro")
        #expect(manifest["path"] as? String == Self.stopTheMadnessHelper)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == ["chrome-extension://paflpghjhdjaeapkeiophohkhagfcjih/"])
        #expect(KnownNativeHosts.manifests(linked: ["com.underpassapp.stopthemadnesspro.json"],
                                           exists: { $0 == Self.stopTheMadnessHelper }).isEmpty,
                "one linked from Chrome, or the one the person saved into Cra's folder, stays")
    }

    static let freeDownloadManagerHelper = "/Applications/Free Download Manager.app/Contents/MacOS/wenativehost"

    /// Free Download Manager installs its host's manifest only into Chrome's folder, so after an import from Arc, or none,
    /// its extension couldn't reach the app and never took a download over; people copied the file into Cra's folder
    /// by hand. Cra writes the manifest FDM writes for Chrome: its `wenativehost` and the Chrome and Edge extensions.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1382"))
    func freeDownloadManagerInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.freeDownloadManagerHelper })
        #expect(written.map(\.file) == ["org.freedownloadmanager.fdm5.cnh.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "org.freedownloadmanager.fdm5.cnh")
        #expect(manifest["description"] as? String == "Free Download Manager")
        #expect(manifest["path"] as? String == Self.freeDownloadManagerHelper)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == [
            "chrome-extension://ahmpjcflkgiildlgicmcieglgoilbfdp/", "chrome-extension://mdfcjfioplkdchnhcpcobaheocanedjg/",
        ])
        #expect(KnownNativeHosts.manifests(linked: ["org.freedownloadmanager.fdm5.cnh.json"],
                                           exists: { $0 == Self.freeDownloadManagerHelper }).isEmpty,
                "one linked from Chrome, or the one the person copied into Cra's folder, stays")
    }

    static let enpassHelper = "/Applications/Enpass.app/Contents/Helpers/EnpassNMHost.app/Contents/MacOS/EnpassNMHost"

    /// Enpass installs its host's manifest only into the browsers it knows, so in Cra, with nothing imported from one of
    /// them, the extension found no `io.enpass.enpassnmhost` and showed "Error 403: the Enpass app denied access to the
    /// data". Cra writes the manifest Enpass writes for Chrome: its EnpassNMHost inside Enpass.app and the Web Store
    /// extension.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1473"))
    func enpassInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.enpassHelper })
        #expect(written.map(\.file) == ["io.enpass.enpassnmhost.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "io.enpass.enpassnmhost")
        #expect(manifest["path"] as? String == Self.enpassHelper)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == ["chrome-extension://kmcfomidfpdkfieipokbalgegidffkal/"])
        #expect(KnownNativeHosts.manifests(linked: ["io.enpass.enpassnmhost.json"], exists: { $0 == Self.enpassHelper }).isEmpty,
                "one linked from Chrome, or the one the person copied into Cra's folder, stays")
    }

    static let dLauncherBridge = "Applications/D.Launcher 2.app/Contents/Applications/dBridge2Nm.app/Contents/MacOS/dBridge2Nm"

    /// D.Launcher 2 installs its host's manifest only for Chrome, Chromium and Firefox, so after an import from Arc, or
    /// none, the D.Bridge 2 extension found no host and slovensko.sk never got past "starting the signing application".
    /// Its installer puts the app in the person's own Applications folder; a copy in /Applications counts too.
    @Test(arguments: ["\(home)/\(dLauncherBridge)", "/\(dLauncherBridge)"])
    func dLauncherInstalledGetsItsManifestWithoutAnImport(helper: String) throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == helper }, home: Self.home)
        #expect(written.map(\.file) == ["sk.ditec.dbridge2.nm.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "sk.ditec.dbridge2.nm")
        #expect(manifest["description"] as? String == "D.Bridge 2 native messaging host")
        #expect(manifest["path"] as? String == helper)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == [
            "chrome-extension://fngbdhimbgbonhlibfmiemipheabfdmj/", "chrome-extension://japafgjbmccagfkbllkgmnafbcoofccp/",
        ])
        #expect(KnownNativeHosts.manifests(linked: ["sk.ditec.dbridge2.nm.json"], exists: { $0 == helper }, home: Self.home).isEmpty,
                "one linked from Chrome, or the one the person copied into Cra's folder, stays")
    }

    static let home = "/Users/someone"
    static let claudeHost = "/Users/someone/.claude/chrome/chrome-native-host"

    /// Claude Code installs the host of the Claude in Chrome extension only into the browsers it knows (Chrome, Brave,
    /// Arc, Edge, Chromium, Vivaldi, Opera), so with nothing imported the extension found no Claude Code. Its helper
    /// is a script in the person's home folder, so Cra looks for it in the home folder it is given and writes the
    /// manifest Claude Code writes for Chrome.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func claudeCodeInstalledGetsItsManifestWithoutAnImport() throws {
        let written = KnownNativeHosts.manifests(linked: [], exists: { $0 == Self.claudeHost }, localAgents: true, home: Self.home)
        #expect(written.map(\.file) == ["com.anthropic.claude_code_browser_extension.json"])
        let data = try #require(written.first?.data)
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["name"] as? String == "com.anthropic.claude_code_browser_extension")
        #expect(manifest["description"] as? String == "Claude Code Browser Extension Native Host")
        #expect(manifest["path"] as? String == Self.claudeHost)
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["allowed_origins"] as? [String] == ["chrome-extension://fcoeoabgfenejglbffodgkkbkcdhcgfn/"])
    }

    /// The helper is looked for in the home folder given and no other; a Claude manifest already linked (from an
    /// imported Chrome, or the person's own copy) stays.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func claudeCodesHelperIsLookedForInThatHomeAndALinkedOneStays() {
        let exists: (String) -> Bool = { $0 == Self.claudeHost }
        #expect(KnownNativeHosts.manifests(linked: [], exists: exists, localAgents: true, home: "/Users/other").isEmpty)
        #expect(KnownNativeHosts.manifests(linked: ["com.anthropic.claude_code_browser_extension.json"], exists: exists, localAgents: true, home: Self.home).isEmpty)
    }

    static let allThree: (String) -> Bool = { [helper, bitwardenProxy, claudeHost].contains($0) }

    /// Claude Code drives the browser through the Claude in Chrome extension, so Cra writes its manifest only while
    /// Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra is on, the switch that keeps Cra's own agent access off
    /// (docs/mcp.md). Off, which is the default, there is no Claude manifest; 1Password and Bitwarden need no setting.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func claudeCodeOnlyWhileLocalAgentsAreAllowedPasswordManagersEitherWay() {
        let passwordManagers: Set = ["com.1password.1password.json", "com.8bit.bitwarden.json"]
        let off = KnownNativeHosts.manifests(linked: [], exists: Self.allThree, localAgents: false, home: Self.home)
        #expect(Set(off.map(\.file)) == passwordManagers)
        let byDefault = KnownNativeHosts.manifests(linked: [], exists: Self.allThree, home: Self.home)
        #expect(Set(byDefault.map(\.file)) == passwordManagers)
        let on = KnownNativeHosts.manifests(linked: [], exists: Self.allThree, localAgents: true, home: Self.home)
        #expect(Set(on.map(\.file)) == passwordManagers.union(["com.anthropic.claude_code_browser_extension.json"]))
        #expect(KnownNativeHosts.claudeCode.needsLocalAgents)
        #expect(!KnownNativeHosts.onePassword.needsLocalAgents && !KnownNativeHosts.bitwarden.needsLocalAgents)
    }

    /// A manifest already in Cra's folder, linked from an imported browser (Claude Code's only while the setting is on,
    /// `leftOut`) or the person's own file, is never written over, with the setting on or off: Claude Code's,
    /// 1Password's and Bitwarden's alike.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func aLinkedManifestStaysWithLocalAgentsOnOrOff() {
        let linked: Set = ["com.anthropic.claude_code_browser_extension.json", "com.1password.1password.json", "com.8bit.bitwarden.json"]
        for localAgents in [false, true] {
            #expect(KnownNativeHosts.manifests(linked: linked, exists: Self.allThree, localAgents: localAgents, home: Self.home).isEmpty)
        }
    }

    /// Cra's own children as Chromium starts them, each in its working folder: a renderer and the GPU helper in /, the
    /// 1Password and Bitwarden helpers in their apps' folders, and Claude Code's helper in the folder of its script, which
    /// it keeps after the script's `exec` (`claude --chrome-native-host`, measured 30 Nov 2026).
    static let children: [(pid: Int32, folder: String)] = [
        (101, "/"), (102, "/"),
        (103, "/Applications/1Password.app/Contents/Library/LoginItems/1Password Browser Helper.app/Contents/MacOS"),
        (104, "/Applications/Bitwarden.app/Contents/MacOS"),
        (105, "/Users/someone/.claude/chrome"),
    ]

    /// Turning Allow local agents to control Cra off took Claude Code's manifest away, but the helper Chromium had
    /// already started for the Claude in Chrome extension kept its connection, so the extension and Claude Code kept
    /// working in Cra's pages. Once the manifest is gone, that helper ends, and only that one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func turningLocalAgentsOffEndsClaudeCodesRunningHelper() {
        let passwordManagers: Set = ["com.1password.1password.json", "com.8bit.bitwarden.json"]
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: passwordManagers, localAgents: false, home: Self.home) == [105])
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: [], localAgents: false, home: Self.home) == [105])
        // The system reports a working folder with its links resolved: a ~/.claude that links elsewhere is matched there.
        let dotfiles: [(pid: Int32, folder: String)] = [(106, "/Users/someone/dotfiles/claude/chrome")]
        let resolve: (String) -> String = { $0.replacingOccurrences(of: "/Users/someone/.claude", with: "/Users/someone/dotfiles/claude") }
        #expect(KnownNativeHosts.helpersToEnd(children: dotfiles, linked: [], localAgents: false, home: Self.home, realPath: resolve) == [106])
    }

    /// With the setting on, or with a Claude manifest still in Cra's folder (with the setting off, only the person's own
    /// file: an imported browser's is left out, `leftOut`), Claude Code's helper keeps its connection, as its manifest
    /// stays; a helper in another home's folder is no helper of this one's, and 1Password's and Bitwarden's never end.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func claudeCodesHelperKeepsItsConnectionWhileItsManifestStays() {
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: [], localAgents: true, home: Self.home).isEmpty)
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: ["com.anthropic.claude_code_browser_extension.json"],
                                              localAgents: false, home: Self.home).isEmpty)
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: [], localAgents: false, home: "/Users/other").isEmpty)
    }

    /// Claude Code writes its manifest into the folders of the browsers it knows, so after an import from Arc Cra linked
    /// Arc's copy whatever Allow local agents to control Cra said: with the setting off it wrote no copy of its own, as one
    /// was already linked, and the helper Chromium started through Arc's kept its connection, so Claude Code reached Cra's
    /// pages. Off, Cra leaves Claude Code's manifest out of what it links from a browser's or a system folder, so its
    /// helper ends; 1Password's, Bitwarden's and AdGuard's still link. On, Arc's copy links and Cra writes none.
    @Test(.bug("https://github.com/crabrowser/cra/issues/920"))
    func claudeCodesManifestFromAnImportedBrowserLinksOnlyWhileLocalAgentsAreAllowed() {
        let claude = "com.anthropic.claude_code_browser_extension.json"
        let arcFolder: Set = [claude, "com.1password.1password.json", "com.8bit.bitwarden.json", "com.adguard.browser_extension_host.nm.json"]
        let off = arcFolder.subtracting(KnownNativeHosts.leftOut(localAgents: false))
        #expect(off == arcFolder.subtracting([claude]))
        #expect(KnownNativeHosts.manifests(linked: off, exists: Self.allThree, localAgents: false, home: Self.home).isEmpty)
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: off, localAgents: false, home: Self.home) == [105])
        let on = arcFolder.subtracting(KnownNativeHosts.leftOut(localAgents: true))
        #expect(on == arcFolder)
        #expect(KnownNativeHosts.manifests(linked: on, exists: Self.allThree, localAgents: true, home: Self.home).isEmpty)
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: on, localAgents: true, home: Self.home).isEmpty)
        #expect(KnownNativeHosts.leftOut(localAgents: false, hosts: [KnownNativeHosts.onePassword, KnownNativeHosts.bitwarden,
                                                                     KnownNativeHosts.adGuard]).isEmpty)
    }
}
