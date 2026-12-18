import CraCore
import Foundation
import Testing

/// Cra and the Dock (#1962): Cra reads whether the Dock keeps it, and never rewrites the Dock's list or restarts it.
struct DockTilesTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The code lines (no `//` comments) of every source file under `folder` with one of `suffixes`.
    private static func codeFiles(_ folder: String, _ suffixes: [String]) -> [(path: String, lines: [String])] {
        let base = root.appendingPathComponent(folder)
        guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return [] }
        return walk.compactMap { $0 as? URL }.filter { url in suffixes.contains { url.lastPathComponent.hasSuffix($0) } }
            .compactMap { url in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let lines = text.components(separatedBy: "\n").map { $0.components(separatedBy: "//")[0] }
                return (String(url.path.dropFirst(root.path.count + 1)), lines)
            }
    }

    /// GitHub #1962: the first launch's "Add Cra to Dock" (ticked by default) wrote Cra into the Dock's preferences
    /// (com.apple.dock persistent-apps) and ran `/usr/bin/killall Dock` so the Dock would read them. On macOS 26 the
    /// Dock quits cleanly on that signal, and launchd starts it again only after an unclean exit (KeepAlive
    /// SuccessfulExit false): no Dock, wallpaper or ⌘Tab until `launchctl kickstart`. Arc never touches the Dock.
    /// Nothing Cra runs (the app, its helpers, the Dock tile plug-in, the engine's bridge) rewrites the Dock's
    /// preferences, signals or relaunches the Dock, or turns Chromium's own Dock pinning back on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1962"))
    func craNeverRewritesOrRestartsTheDock() throws {
        let files = Self.codeFiles("Sources", [".swift", ".m", ".mm", ".h"])
            + Self.codeFiles("engine/chromium/cra", [".mm", ".cc", ".h", ".m"])
            + Self.codeFiles("Packages/CraCore/Sources", [".swift"])
        #expect(files.count > 100, "the sources were found")
        var hits: [String] = []
        for (path, lines) in files {
            let text = lines.joined(separator: "\n")
            let namesTheDock = text.range(of: "com.apple.dock", options: .caseInsensitive) != nil
            for (i, line) in lines.enumerated() {
                let rules: [(String, Bool)] = [
                    ("killall", line.contains("killall")),
                    ("launchctl", line.contains("launchctl") || line.contains("kickstart")),
                    ("the Dock's launchd job", line.contains("Dock.agent")),
                    ("a write to the Dock's preferences", namesTheDock && ["CFPreferencesSetAppValue", "CFPreferencesSetValue",
                        "CFPreferencesSetMultiple", "setPersistentDomain", "CFPreferencesAppSynchronize"].contains { line.contains($0) }),
                    ("a signal to the Dock", namesTheDock && ["kill(", ".terminate()", ".forceTerminate()"].contains { line.contains($0) }),
                ]
                for (rule, hit) in rules where hit { hits.append("\(path):\(i + 1): \(rule)") }
            }
        }
        #expect(hits.isEmpty, "Cra restarts or rewrites the Dock: \(hits)")
        // Chromium's own Keep in Dock (dock::AddIcon, then kill(SIGTERM) on com.apple.Dock.agent) runs from its
        // install-from-disk-image offer and its Pin infobar, which these two switches turn off.
        let bridge = try String(contentsOf: Self.root.appendingPathComponent("engine/chromium/cra/bridge.mm"), encoding: .utf8)
        #expect(bridge.contains(#"args.push_back("--no-first-run");"#))
        #expect(bridge.contains(#"args.push_back("--no-default-browser-check");"#))
    }

    /// Settings' Dock row reads the Dock's list: a tile is Cra's by its bundle id, whatever its label or path.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1962"))
    func craIsInTheDockWhenATileHasItsBundleID() {
        func tile(_ id: String) -> [String: Any] {
            ["tile-type": "file-tile", "tile-data": ["bundle-identifier": id, "file-label": "Some App"] as [String: Any]]
        }
        let apps: [[String: Any]] = [tile("com.apple.finder"), ["tile-type": "spacer-tile", "tile-data": [String: Any]()], tile("dk.kildahl.cra")]
        #expect(DockTiles.contains(bundleID: "dk.kildahl.cra", in: apps))
        #expect(!DockTiles.contains(bundleID: "dk.kildahl.cra.beta", in: apps))
        #expect(!DockTiles.contains(bundleID: "", in: [["tile-data": [String: Any]()]]), "a tile without an id is nobody's")
        #expect(DockTiles.bundleID(of: ["tile-data": "not a dictionary"]) == nil)
        #expect(DockTiles.keepInDockHint.contains("Options ▸ Keep in Dock"), "the Dock's own way, not Cra's")
    }

    /// About's Dock row shows the hint under its name, one line in Settings (SettingsRowFit).
    @Test func keepInDockHintIsOneShortLine() {
        #expect(DockTiles.keepInDockHint.count <= 75, "\(DockTiles.keepInDockHint)")
    }
}
