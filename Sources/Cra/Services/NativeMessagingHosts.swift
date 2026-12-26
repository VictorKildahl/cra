import Foundation
import os

/// Extensions that talk to a desktop app (1Password, Bitwarden, Claude, Notion…)
/// find it through a native messaging host manifest. Apps install those into the
/// browsers they know, never into Cra's profile, so Chromium logs "Can't find
/// manifest for native messaging host" and the extension stays disconnected.
/// Before Chromium starts, Cra links the manifests into its own NativeMessagingHosts
/// folder. Links, not copies: an app that rewrites its manifest on update is picked
/// up without Cra noticing.
///
/// The manifests come from the system-wide folders and from the browsers the person
/// imported from (imported-browsers.json), never from a browser's folder Cra wasn't
/// asked to read: macOS can keep Chrome's and Brave's folders from other apps, and
/// reading them at launch showed "Data Access Blocked" on Cra's first launch (#757).
/// For apps that install only into browsers they know (1Password, Bitwarden, AdGuard, Proton Pass, StopTheMadness Pro, Free Download Manager, Enpass, D.Launcher 2, Claude Code),
/// Cra writes the manifest itself when the app is installed and no browser's was linked (#847, #920,
/// #1009, #1285, #1328, #1382, #1473); Claude Code's only while Allow local agents to control Cra is on, and the one Claude Code
/// installed in a browser's folder links only then too. MCPServer links again when that changes;
/// turned off, the connection Claude Code already had ends too.
enum NativeMessagingHosts {
    /// Settings ▸ AI ▸ Agents ▸ Profiles agents can access, as MCPServer last set it on the main thread (Discussion #1183):
    /// read here on the link queue. Limited, Claude in Chrome is paused (MCPProfileAccess.allowsClaudeInChrome).
    private static let profileAccess = OSAllocatedUnfairLock(initialState: MCPProfileAccess())
    static func setProfileAccess(_ access: MCPProfileAccess) { profileAccess.withLock { $0 = access } }

    /// Whether Claude Code's host links: Allow local agents to control Cra on, and every profile open to agents. Read
    /// as each link or look runs, so a change in between counts.
    private static var localAgents: Bool {
        profileAccess.withLock { $0 }.allowsClaudeInChrome(localAgentsOn: UserDefaults.standard.bool(forKey: "mcpEnabled"))
    }

    static func link(into profileRoot: URL) {
        let fm = FileManager.default
        let dest = profileRoot.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let ownLinks = ((try? fm.contentsOfDirectory(atPath: dest.path)) ?? []).map { dest.appendingPathComponent($0) }
            .filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true }
        let imported = importedBrowsers(migratingFrom: ownLinks)

        // Rebuilt every launch, so hosts that were uninstalled go away. Plain
        // files are someone's own manifests and stay, Claude Code's too: the setting
        // below decides what Cra links, not what the person put there.
        for link in ownLinks { try? fm.removeItem(at: link) }

        // First source wins: Chrome is where every app installs, the rest fill gaps. Claude Code installs its manifest
        // into Chrome's, Arc's and other browsers' folders, so it is left out here too while Allow local agents to
        // control Cra is off, or only some profiles are open to agents (KnownNativeHosts.leftOut).
        let localAgents = Self.localAgents
        let skipped = excluded.union(KnownNativeHosts.leftOut(localAgents: localAgents))
        let folders = OtherBrowserData.nativeMessagingFolders(browsers, imported: imported, system: systemFolders)
        for dir in folders.map({ URL(fileURLWithPath: $0, isDirectory: true) }) {
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".json") && !skipped.contains(name) {
                let source = dir.appendingPathComponent(name)
                guard isRegularFile(at: source) else { continue }
                let link = dest.appendingPathComponent(name)
                if (try? link.checkResourceIsReachable()) == true { continue }
                try? fm.createSymbolicLink(at: link, withDestinationURL: source)
            }
        }

        // Apps that install their manifest only into browsers they know (1Password, Bitwarden, AdGuard, Proton Pass, StopTheMadness Pro, Free Download Manager, Enpass, D.Launcher 2, Claude Code):
        // with the app installed and no browser's manifest linked above, Cra writes it into its own folder and links
        // that (KnownNativeHosts, #847). Claude Code's helper is looked for in this user's home folder, and only while
        // Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra is on (MCPServer saves it on only while its listener
        // runs, LocalAgentsSwitch); off, Cra's own copy goes (its link went with the others above).
        let linked = Set((try? fm.contentsOfDirectory(atPath: dest.path)) ?? [])
        let known = AppPaths.file("KnownNativeHosts")
        for host in KnownNativeHosts.all where host.needsLocalAgents && !localAgents {
            try? fm.removeItem(at: known.appendingPathComponent(host.fileName))
        }
        for manifest in KnownNativeHosts.manifests(linked: linked, exists: { fm.isExecutableFile(atPath: $0) }, localAgents: localAgents) {
            try? fm.createDirectory(at: known, withIntermediateDirectories: true)
            let file = known.appendingPathComponent(manifest.file)
            if (try? Data(contentsOf: file)) != manifest.data { try? manifest.data.write(to: file, options: .atomic) }
            try? fm.createSymbolicLink(at: dest.appendingPathComponent(manifest.file), withDestinationURL: file)
        }
    }

    /// Whether `host`'s app is on this Mac: its helper is there to run.
    static func helperInstalled(_ host: KnownNativeHosts.Host) -> Bool {
        host.paths.contains { FileManager.default.isExecutableFile(atPath: ($0 as NSString).expandingTildeInPath) }
    }

    /// Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra changed (MCPServer): links again off the main thread, which
    /// never waits on disk (docs/reviewing.md), one change after another, so what the last change left is what stays
    /// linked. Then the helpers of a host whose manifest went end. Turned off, the second look 2 s later waits on `clock`
    /// (the app's), set here as the switch changes, and runs on the queue after the first.
    @MainActor
    static func relink(into profileRoot: URL, clock: Scheduler) {
        relinkQueue.async {
            link(into: profileRoot)
            endHelpersOfUnlinkedHosts(in: profileRoot, signal: SIGTERM)
        }
        guard !localAgents else { return }
        clock.after(2) { relinkQueue.async { endHelpersOfUnlinkedHosts(in: profileRoot, signal: SIGKILL) } }
    }

    private static let relinkQueue = DispatchQueue(label: "dk.kildahl.cra.native-messaging-hosts", qos: .utility)

    /// Taking Claude Code's manifest away stops only new connections: the helper Chromium had started for the Claude in
    /// Chrome extension kept its connection, so the extension and Claude Code kept working in Cra's pages with the
    /// setting off. Chromium starts each helper as a child of this process, so Cra ends such a host's helpers
    /// (KnownNativeHosts.helpersToEnd) as Chromium ends one itself: SIGTERM, and SIGKILL 2 s later if it is still there
    /// (`relink` times the second look). Chromium sees the helper exit and disconnects the extension's port, and its next
    /// connectNative finds no host. Each look reads the setting as it runs, so one turned on again in between ends nothing.
    private static func endHelpersOfUnlinkedHosts(in profileRoot: URL, signal: Int32) {
        let dest = profileRoot.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
        let linked = Set((try? FileManager.default.contentsOfDirectory(atPath: dest.path)) ?? [])
        let children = childProcesses().compactMap { pid in workingFolder(of: pid).map { (pid: pid, folder: $0) } }
        let helpers = KnownNativeHosts.helpersToEnd(children: children, linked: linked,
                                                    localAgents: localAgents, realPath: realPath)
        guard !helpers.isEmpty else { return }
        for pid in helpers { kill(pid, signal) }
        CraLog.note("native messaging: \(signal == SIGTERM ? "ended" : "killed") \(helpers.count) helper(s) of a host that needs Allow local agents to control Cra")
    }

    /// This process's children: Chromium's helpers and the native messaging helpers it started (as PerfSamplers lists them).
    private static func childProcesses() -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 1024)
        let size = Int32(buffer.count * MemoryLayout<pid_t>.size)
        let n = proc_listchildpids(getpid(), &buffer, size)
        if n > 0 { return Array(buffer.prefix(Int(min(n, Int32(buffer.count))))).filter { $0 > 0 } }
        let bytes = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(getpid()), &buffer, size)
        guard bytes > 0 else { return [] }
        return Array(buffer.prefix(Int(bytes) / MemoryLayout<pid_t>.size)).filter { $0 > 0 }
    }

    /// The folder a process works in, with its links resolved; nil once it has exited.
    private static func workingFolder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Follows symlinks so dangling links, cycles and directories named `*.json` don't shadow a later source or KnownNativeHosts.
    private static func isRegularFile(at url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// The person started an import from `source`: Cra may read its folder from now on, so its
    /// manifests link at once (Chromium reads them each time an extension connects) and at
    /// every launch after. Both the imported-browsers.json update and link run on the queue
    /// `relink` uses, so concurrent calls and relinks never interleave or drop an entry.
    static func recordImport(from source: ImportSource, into profileRoot: URL) {
        relinkQueue.async {
            let before = importedBrowsers()
            let after = before.adding(source.id)
            guard after != before else { return }
            save(after)
            link(into: profileRoot)
        }
    }

    /// The browsers imported from. Cra from before #757 had no such file and linked every
    /// browser's manifests: the browsers its links still point into count as imported from.
    /// The launch-time link passes Cra's own links (`migratingFrom`) and writes the result, so the
    /// file exists from the first launch on.
    static func importedBrowsers(migratingFrom links: [URL]? = nil) -> ImportedBrowsers {
        if let data = try? Data(contentsOf: importedFile),
           let list = try? JSONDecoder().decode(ImportedBrowsers.self, from: data) { return list }
        guard let links else { return ImportedBrowsers() }
        let targets = links.compactMap { try? FileManager.default.destinationOfSymbolicLink(atPath: $0.path) }
        let migrated = ImportedBrowsers.migrated(linkTargets: targets, browsers: browsers)
        save(migrated)
        return migrated
    }

    private static var importedFile: URL { AppPaths.file("imported-browsers.json") }

    private static func save(_ list: ImportedBrowsers) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(list) else { return }
        try? data.write(to: importedFile, options: .atomic)
    }

    /// Hosts that let a desktop app drive "Chrome" through its extension. The app
    /// cannot tell Cra from Chrome, so ChatGPT's computer use switched to Cra (and
    /// its agent tabs took over Cra's window) instead of using the user's Chrome.
    private static let excluded: Set<String> = [
        "com.openai.codexextension.json",   // ChatGPT desktop app → ChatGPT extension
    ]

    private static var browsers: [OtherBrowserData.Browser] {
        ImportSource.allCases.filter { [.chromium, .arc, .dia].contains($0.kind) }.map(\.otherBrowser)
    }

    /// System-wide installs (all users), per browser; macOS doesn't keep these from other apps.
    private static let systemFolders = [
        "/Library/Google/Chrome/NativeMessagingHosts",
        "/Library/Application Support/Chromium/NativeMessagingHosts",
        "/Library/Microsoft/Edge/NativeMessagingHosts",
        "/Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts",
    ]
}
