import CraCore
import Foundation
import Testing

/// Windowless pages at a chosen size and colour scheme (MCPViewport) and in an empty profile (MCPCleanProfile), so an
/// agent can check a layout at a phone's width or in light/dark mode and a site as a first-time visitor sees it.
struct MCPViewportTests {
    /// tab_open takes a size and colour scheme only for a windowless page: a sidebar tab follows its window and the browser's appearance.
    @Test func tabOpenTakesASizeAndColorSchemeOnlyWindowless() {
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 390, "height": 844, "deviceScaleFactor": 3, "mobile": true, "colorScheme": "dark"]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 280]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "colorScheme": "light"]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "colorScheme": "no-preference"]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "width": 390])
            == "width, height, deviceScaleFactor and mobile need windowless=true: a sidebar tab is the size of its window.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "colorScheme": "dark"])
            == "colorScheme needs windowless=true: a sidebar tab follows the browser's appearance.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "width": 390, "colorScheme": "dark"])
            == "width, height, deviceScaleFactor, mobile and colorScheme need windowless=true: a sidebar tab follows its window and the browser's appearance.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": false, "mobile": true]) != nil)
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": false, "colorScheme": "light"])
            == "colorScheme needs windowless=true: a sidebar tab follows the browser's appearance.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "colorScheme": "sepia"])
            == "colorScheme must be one of light, dark, no-preference.")
        // Plain tab_open calls are as they were.
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b"]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true]))
    }

    /// The schema's ranges and enums refuse what Chromium can't lay out or no device has.
    @Test func sizesAndSchemesStayInRange() throws {
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 99]) == "width must be at least 100.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "height": 4097]) == "height must be at most 4096.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 390.5]) == "width must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "deviceScaleFactor": 0.5]) == "deviceScaleFactor must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "deviceScaleFactor": 5]) == "deviceScaleFactor must be at most 4.")
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "deviceScaleFactor": 2.625]))
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "mobile": "yes"]) == "mobile must be true or false.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "colorScheme": "sepia"])
            == "colorScheme must be one of light, dark, no-preference.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "colorScheme": 1])
            == "colorScheme must be a string.")
        for name in ["tab_open", "page_viewport"] {
            let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == name })
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            let props = try #require(schema["properties"] as? [String: [String: Any]])
            #expect(props["colorScheme"]?["type"] as? String == "string")
            #expect(props["colorScheme"]?["enum"] as? [String] == ["light", "dark", "no-preference"])
            #expect((props["colorScheme"]?["description"] as? String)?.isEmpty == false)
        }
        #expect(MCPProtocol.tools.count == 42)
    }

    /// page_viewport changes a size or colour scheme or resets both, never both at once, and needs one of them.
    @Test func pageViewportNeedsASizeColorSchemeOrReset() {
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "width": 1366, "height": 768]))
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "colorScheme": "dark"]))
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "colorScheme": "no-preference"]))
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "width": 390, "colorScheme": "light"]))
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "reset": true]))
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id"])
            == "page_viewport needs width, height, deviceScaleFactor, mobile or colorScheme, or reset=true.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "reset": false])
            == "page_viewport needs width, height, deviceScaleFactor, mobile or colorScheme, or reset=true.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "reset": true, "width": 390])
            == "reset=true goes back to 1280x800 and the browser's color scheme: give it alone, without width, height, deviceScaleFactor, mobile or colorScheme.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "reset": true, "colorScheme": "dark"])
            == "reset=true goes back to 1280x800 and the browser's color scheme: give it alone, without width, height, deviceScaleFactor, mobile or colorScheme.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["width": 390]) == "page_viewport needs tabId.")
        #expect(!MCPProtocol.readTools.contains("page_viewport"))
    }

    /// Arguments left out keep the page's current value, so mobile=true or colorScheme alone keeps the rest; a new page
    /// starts from 1280x800 and colorScheme=nil keeps unsized pages without a device metrics override.
    @Test func leftOutArgumentsKeepTheirValue() {
        #expect(MCPViewport.requested(["tabId": "id"], current: nil) == nil)
        #expect(MCPViewport.requested(["url": "https://a.b", "windowless": true], current: nil) == nil)
        #expect(MCPViewport.requested(["tabId": "id", "colorScheme": "dark"], current: nil) == nil)
        #expect(MCPViewport.requested(["width": 390], current: nil) == MCPViewport(width: 390, height: 800))
        let phone = MCPViewport(width: 390, height: 844, deviceScaleFactor: 3)
        #expect(MCPViewport.requested(["colorScheme": "dark"], current: phone) == nil)
        #expect(MCPViewport.requested(["mobile": true], current: phone) == MCPViewport(width: 390, height: 844, deviceScaleFactor: 3, mobile: true))
        #expect(MCPViewport.requested(["width": 280], current: phone) == MCPViewport(width: 280, height: 844, deviceScaleFactor: 3))
        #expect(MCPViewport.requested(["deviceScaleFactor": 2.625, "height": 915], current: nil)
            == MCPViewport(width: 1280, height: 915, deviceScaleFactor: 2.625))
        #expect(MCPViewport.standard == MCPViewport(width: 1280, height: 800, deviceScaleFactor: 1, mobile: false))

        #expect(MCPViewport.ColorScheme.allCases.map(\.rawValue) == ["light", "dark"])
        #expect(MCPViewport.colorSchemes == ["light", "dark", "no-preference"])
        #expect(MCPViewport.colorScheme(["tabId": "id"], current: nil) == nil)
        #expect(MCPViewport.colorScheme(["tabId": "id", "width": 390], current: .dark) == .dark)
        #expect(MCPViewport.colorScheme(["colorScheme": "light"], current: nil) == .light)
        #expect(MCPViewport.colorScheme(["colorScheme": "dark"], current: .light) == .dark)
        #expect(MCPViewport.colorScheme(["colorScheme": "no-preference"], current: .dark) == nil)
        #expect(MCPViewport.colorScheme(["colorScheme": "no-preference"], current: nil) == nil)
        #expect(MCPViewport.colorScheme(["colorScheme": "invalid"], current: .light) == .light)
        #expect(MCPViewport.colorScheme(["colorScheme": 42], current: .dark) == .dark)
    }

    /// DevTools gets the size as the screen's too, and emulated media only touches prefers-color-scheme (or clears it).
    @Test func deviceMetricsEmulatedMediaAndResult() throws {
        let metrics = MCPViewport(width: 390, height: 844, deviceScaleFactor: 3, mobile: true).deviceMetrics
        #expect(metrics["width"] as? Int == 390 && metrics["height"] as? Int == 844)
        #expect(metrics["screenWidth"] as? Int == 390 && metrics["screenHeight"] as? Int == 844)
        #expect(metrics["deviceScaleFactor"] as? Double == 3 && metrics["mobile"] as? Bool == true)
        // It goes to DevTools as JSON.
        let json = try JSONSerialization.data(withJSONObject: metrics)
        let back = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(back.count == 6)
        let summary = MCPViewport(width: 280, height: 653).summary
        #expect(summary.count == 4)
        #expect(summary["width"] as? Int == 280 && summary["height"] as? Int == 653 && summary["mobile"] as? Bool == false)

        let darkMedia = MCPViewport.emulatedMedia(.dark)
        #expect(try String(decoding: JSONSerialization.data(withJSONObject: darkMedia, options: [.sortedKeys]), as: UTF8.self)
            == #"{"features":[{"name":"prefers-color-scheme","value":"dark"}]}"#)
        let lightMedia = MCPViewport.emulatedMedia(.light)
        #expect(try String(decoding: JSONSerialization.data(withJSONObject: lightMedia, options: [.sortedKeys]), as: UTF8.self)
            == #"{"features":[{"name":"prefers-color-scheme","value":"light"}]}"#)
        let clearedMedia = MCPViewport.emulatedMedia(nil)
        #expect(try String(decoding: JSONSerialization.data(withJSONObject: clearedMedia, options: [.sortedKeys]), as: UTF8.self)
            == #"{"features":[]}"#)

        let plainResult = MCPViewport.result(viewport: nil, colorScheme: nil, layout: ["clientWidth": 1280, "clientHeight": 800])
        #expect(plainResult["width"] as? Int == 1280 && plainResult["height"] as? Int == 800)
        #expect(plainResult["layoutWidth"] as? Int == 1280 && plainResult["layoutHeight"] as? Int == 800)
        #expect(plainResult["emulated"] as? Bool == false)
        #expect(plainResult["colorScheme"] == nil)

        let schemeOnly = MCPViewport.result(viewport: nil, colorScheme: .dark, layout: ["clientWidth": 1280, "clientHeight": 800])
        #expect(schemeOnly["width"] as? Int == 1280 && schemeOnly["deviceScaleFactor"] as? Double == 1)
        #expect(schemeOnly["emulated"] as? Bool == true)
        #expect(schemeOnly["colorScheme"] as? String == "dark")

        let phoneOnly = MCPViewport.result(viewport: MCPViewport(width: 390, height: 844, deviceScaleFactor: 3, mobile: true),
                                           colorScheme: nil, layout: ["clientWidth": 390, "clientHeight": 844])
        #expect(phoneOnly["emulated"] as? Bool == true && phoneOnly["colorScheme"] == nil)
        #expect(phoneOnly["layoutWidth"] as? Int == 390 && phoneOnly["layoutHeight"] as? Int == 844)

        let both = MCPViewport.result(viewport: MCPViewport(width: 390, height: 844, deviceScaleFactor: 3, mobile: true),
                                      colorScheme: .light, layout: [:])
        #expect(both["emulated"] as? Bool == true && both["colorScheme"] as? String == "light")
        #expect(both["layoutWidth"] == nil && both["layoutHeight"] == nil)
    }
}

struct MCPCleanProfileTests {
    /// clean=true is a windowless page's, and it has a profile of its own, so no space's profile can be named.
    @Test func cleanNeedsWindowlessAndNoSpace() {
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": true]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": true, "width": 390]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "clean": true]) == "clean=true needs windowless=true.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": true, "space": "Work"])
            == "clean=true opens in a fresh profile of its own, so space doesn't apply.")
        // clean=false is the ordinary page.
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": false, "space": "Work"]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "clean": false]))
    }

    /// Each connection's profile has a folder of its own, which no profile the user makes can be named.
    @Test func eachConnectionHasItsOwnFolder() throws {
        let first = try #require(UUID(uuidString: "6C1F5F59-2D08-4B3E-9C59-0E6E5B1A7C01"))
        let second = try #require(UUID(uuidString: "6C1F5F59-2D08-4B3E-9C59-0E6E5B1A7C02"))
        #expect(MCPCleanProfile.folderName(connection: first) == "Agent Clean 6C1F5F59-2D08-4B3E-9C59-0E6E5B1A7C01")
        #expect(MCPCleanProfile.folderName(connection: first) != MCPCleanProfile.folderName(connection: second))
        #expect(MCPCleanProfile.isFolder(MCPCleanProfile.folderName(connection: first)))
        for name in ["Default", "Profile 1", "Profile 12", "System Profile", "Agent Clean ", "Agent Clean x", "agent clean 6C1F5F59-2D08-4B3E-9C59-0E6E5B1A7C01"] {
            #expect(!MCPCleanProfile.isFolder(name), "\(name) is not an agent's")
        }
    }

    /// The empty profile under them counts as a clean one: agents may use it whichever profiles are open to them, it
    /// goes at the next launch, and no connection's own name is ever its.
    @Test func theEmptyProfileUnderThemIsACleanOne() {
        #expect(MCPCleanProfile.isFolder(MCPCleanProfile.baseFolder))
        #expect(MCPCleanProfile.leftovers(in: ["Default", MCPCleanProfile.baseFolder]) == [MCPCleanProfile.baseFolder])
        #expect(MCPCleanProfile.folderName(connection: UUID()) != MCPCleanProfile.baseFolder)
    }

    /// At launch every clean profile's folder goes, and nothing else in the Chromium folder.
    @Test func launchRemovesOnlyCleanProfiles() {
        let a = MCPCleanProfile.folderName(connection: UUID())
        let b = MCPCleanProfile.folderName(connection: UUID())
        let names = ["Default", "Profile 1", a, "Local State", b, "SingletonLock", "Agent Clean notes"]
        #expect(MCPCleanProfile.leftovers(in: names) == [a, b].sorted())
        #expect(MCPCleanProfile.leftovers(in: ["Default", "Profile 3"]).isEmpty)
    }
}

struct MCPAutoQuitTests {
    /// The bridge opens Cra only when nothing listens: no socket, or a socket nobody accepts on.
    @Test func bridgeOpensCraOnlyWhenNothingListens() {
        #expect(MCPAgentLaunch.opensCra(afterConnectError: ENOENT))
        #expect(MCPAgentLaunch.opensCra(afterConnectError: ECONNREFUSED))
        for code in [EACCES, ENAMETOOLONG, EPERM, ENFILE] {
            #expect(!MCPAgentLaunch.opensCra(afterConnectError: code))
        }
    }

    /// The Cra the bridge opens uses the data folder whose socket the agent was given: its default one, or a test
    /// copy's (the bridge's own CRA_DATA_DIR, else the socket's folder).
    @Test func openedCraUsesTheSocketsDataFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("cra-launch-\(UUID().uuidString)", isDirectory: true)
        let standard = home.appendingPathComponent("Cra", isDirectory: true)
        let copy = home.appendingPathComponent("copy", isDirectory: true)
        try FileManager.default.createDirectory(at: standard, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let link = home.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: standard)
        #expect(MCPAgentLaunch.dataFolder(socketPath: standard.appendingPathComponent("mcp.sock").path, defaultFolder: standard.path, environment: [:]) == nil)
        #expect(MCPAgentLaunch.dataFolder(socketPath: link.appendingPathComponent("mcp.sock").path, defaultFolder: standard.path, environment: [:]) == nil,
                "a link to the default folder is the default folder")
        #expect(MCPAgentLaunch.dataFolder(socketPath: copy.appendingPathComponent("mcp.sock").path, defaultFolder: standard.path, environment: [:]) == copy.path)
        #expect(MCPAgentLaunch.dataFolder(socketPath: standard.appendingPathComponent("mcp.sock").path, defaultFolder: standard.path,
                                          environment: ["CRA_DATA_DIR": copy.path]) == copy.path)
        #expect(MCPAgentLaunch.dataFolder(socketPath: copy.appendingPathComponent("mcp.sock").path, defaultFolder: standard.path,
                                          environment: ["CRA_DATA_DIR": ""]) == copy.path)
    }

    /// A Cra the user opened never quits by itself, agents or not.
    @Test func aCraTheUserOpenedStays() {
        var quit = MCPAutoQuit(launchedByAgent: false)
        #expect(quit.plan(clients: 0) == .stay)
        quit.connected()
        #expect(quit.plan(clients: 0) == .stay)
    }

    /// Opened by an agent: it waits longer for the first agent (the user may have to allow it), quits a short while
    /// after the last one leaves, and stays while one is connected.
    @Test func aCraAnAgentOpenedQuitsWhenAgentsAreDone() {
        var quit = MCPAutoQuit(launchedByAgent: true)
        #expect(quit.plan(clients: 0) == .quit(after: MCPAutoQuit.firstConnectionGrace))
        quit.connected()
        #expect(quit.plan(clients: 1) == .stay)
        #expect(quit.plan(clients: 2) == .stay)
        #expect(quit.plan(clients: 0) == .quit(after: MCPAutoQuit.idleGrace))
        #expect(MCPAutoQuit.idleGrace < MCPAutoQuit.firstConnectionGrace)
    }

    /// Once the user does something in it (a click, a keypress, Take Over) it is theirs, and stays.
    @Test func theUserActingKeepsIt() {
        var quit = MCPAutoQuit(launchedByAgent: true)
        quit.connected()
        quit.userActed()
        #expect(quit.plan(clients: 0) == .stay)
        var early = MCPAutoQuit(launchedByAgent: true)
        early.userActed()
        #expect(early.plan(clients: 0) == .stay)
    }

    /// `cra <file-or-url>` goes to the copy on this data folder. Beside copies on other folders only it starts one, or
    /// Launch Services would hand the page to one of those; the terminal's environment stays out of a copy it starts.
    @Test func openingAPageFromAShellReachesTheRightCopy() throws {
        let page = try #require(URL(string: "https://example.com/a?b=1"))
        let shared = try #require(URL(string: "cra-boost:eJx"))
        func arguments(_ folder: String?, _ copies: MCPAgentLaunch.Copies, others: Bool = false, urls: [URL]? = nil) -> [String] {
            MCPAgentLaunch.openArguments(bundle: "/Applications/Cra.app", dataFolder: folder, copies: copies, othersRun: others,
                                         urls: urls ?? [page, shared])
        }
        let target = ["-a", "/Applications/Cra.app", "https://example.com/a?b=1", "cra-boost:eJx"]
        #expect(arguments(nil, .thisFolder) == target)
        #expect(arguments(nil, .none) == target)
        #expect(arguments("/tmp/own", .thisFolder) == ["--env", "CRA_DATA_DIR=/tmp/own"] + target)
        #expect(arguments("/tmp/own", .otherFoldersOnly, others: true) == ["-n", "--env", "CRA_DATA_DIR=/tmp/own"] + target)
        // Beside another copy macOS picks one itself, so the folder's own Cra gets the page through its command line.
        let file = URL(fileURLWithPath: "/tmp/a b.html")
        let byCommandLine = ["-a", "/Applications/Cra.app", "--args", "https://example.com/a?b=1", "file:///tmp/a%20b.html"]
        #expect(arguments(nil, .thisFolder, others: true, urls: [page, file]) == ["-n"] + byCommandLine)
        #expect(arguments("/tmp/own", .thisFolder, others: true, urls: [page, file]) == ["-n", "--env", "CRA_DATA_DIR=/tmp/own"] + byCommandLine)
        // A shared boost isn't taken that way, and Cra asks before it adds one: it isn't lost.
        #expect(arguments(nil, .thisFolder, others: true) == target)

        func others(_ running: [String?], _ wanted: String?) -> Bool {
            MCPAgentLaunch.othersRun(running: running, wanted: wanted, defaultFolder: "/tmp/Cra")
        }
        #expect(!others([], nil))
        #expect(!others([nil], nil) && !others(["/tmp/Cra"], nil) && !others(["/tmp/own/"], "/tmp/own"))
        #expect(others([nil, "/tmp/own"], nil) && others([nil, "/tmp/own"], "/tmp/own") && others(["/tmp/own"], nil))
    }

    /// With no socket the bridge opens Cra only when agents are on and no copy runs on its data folder. With agents off it
    /// gives up at once and opens nothing; with a copy on its folder already starting (another agent's bridge opened it) it
    /// waits for that one; with copies only on other folders it opens a new copy beside them.
    @Test func bridgeWithoutASocketOpensWaitsOrGivesUp() {
        for code in [ENOENT, ECONNREFUSED] {
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, copies: .none) == .openCra(newCopy: false))
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, copies: .thisFolder) == .waitForCra)
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, copies: .otherFoldersOnly) == .openCra(newCopy: true))
            for copies in [MCPAgentLaunch.Copies.none, .thisFolder, .otherFoldersOnly] {
                #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: false, copies: copies) == .agentsOff)
            }
        }
        // An error opening Cra wouldn't fix fails as it is, whatever the setting.
        for code in [EACCES, ENAMETOOLONG] {
            for agentsOn in [true, false] {
                #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: agentsOn, copies: .none) == .fail)
            }
        }
        #expect(MCPAgentLaunch.agentsOffMessage.contains("Settings ▸ AI ▸ Agents"))
    }

    /// A Cra that closed just now may be restarting into an update: the bridge waits for it before it opens a second one on
    /// the same data folder, and no longer than returnWait. Agents turned off meanwhile is said at once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func aBridgeWaitsForTheCraThatJustClosed() {
        typealias Launch = MCPAgentLaunch
        for code in [ENOENT, ECONNREFUSED] {
            for copies in [Launch.Copies.none, .otherFoldersOnly] {
                #expect(Launch.afterConnectFailed(code: code, agentsOn: true, copies: copies, closedAgo: 5) == .waitForReturn(Launch.returnWait - 5))
                #expect(Launch.afterConnectFailed(code: code, agentsOn: true, copies: copies, closedAgo: Launch.returnWait)
                    == .openCra(newCopy: copies == .otherFoldersOnly))
                #expect(Launch.afterConnectFailed(code: code, agentsOn: false, copies: copies, closedAgo: 5) == .agentsOff)
            }
            #expect(Launch.afterConnectFailed(code: code, agentsOn: true, copies: .thisFolder, closedAgo: 5) == .waitForCra)
            #expect(Launch.afterConnectFailed(code: code, agentsOn: true, copies: .none, environment: [Launch.noOpenKey: "1"], closedAgo: 5) == .fail)
        }
        // A clock set back doesn't make the wait longer, and the whole wait still fits in connectWait.
        #expect(Launch.afterConnectFailed(code: ENOENT, agentsOn: true, copies: .none, closedAgo: -300) == .waitForReturn(Launch.returnWait))
        #expect(Launch.returnWait < Launch.connectWait)
    }

    /// Take Over must stop an agent for good: its bridge ends with a connection that a running Cra closed. A Cra that quit
    /// (its socket gone), crashed (its process gone) or was replaced by a new one (another socket) didn't stop anyone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func onlyACraThatGoesOnClosesOnPurpose() {
        #expect(MCPAgentLaunch.closedOnPurpose(sameSocket: true, running: true))
        #expect(!MCPAgentLaunch.closedOnPurpose(sameSocket: false, running: true))
        #expect(!MCPAgentLaunch.closedOnPurpose(sameSocket: true, running: false))
        #expect(!MCPAgentLaunch.closedOnPurpose(sameSocket: false, running: false))
    }

    /// A bridge told not to open Cra (MCPAgentLaunch.noOpenKey, as build.sh's sandbox check runs it) gives up with the
    /// connection's error. That check runs a fresh build's `Cra --mcp` on a socket nobody listens on, inside sandbox-exec,
    /// where `open --env` drops the environment: the Cra it opened came up on the user's own data folder, beside their
    /// Cra, and showed "Cra could not start Chromium" after every build (7 Dec 2026).
    @Test func aBridgeToldNotToOpenCraGivesUp() {
        let told = [MCPAgentLaunch.noOpenKey: "1"]
        for code in [ENOENT, ECONNREFUSED] {
            // With agents off too (CI's fresh Mac): the connection's error, not the agents-off answer the check refused.
            for copies in [MCPAgentLaunch.Copies.none, .thisFolder, .otherFoldersOnly] {
                for agentsOn in [true, false] {
                    #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: agentsOn, copies: copies, environment: told) == .fail)
                }
            }
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, copies: .none, environment: [:]) == .openCra(newCopy: false))
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, copies: .none,
                                                      environment: [MCPAgentLaunch.noOpenKey: ""]) == .openCra(newCopy: false))
        }
    }

    /// A copy on another data folder (CRA_DATA_DIR) never answers this folder's socket, so it doesn't count as the Cra
    /// that is starting (Greptile on #1299: a test copy running kept an agent waiting 45 s for the default folder's Cra).
    @Test func onlyACopyOnTheSameDataFolderCounts() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("cra-copies-\(UUID().uuidString)", isDirectory: true)
        let standard = home.appendingPathComponent("Cra", isDirectory: true)
        let copy = home.appendingPathComponent("copy", isDirectory: true)
        try FileManager.default.createDirectory(at: standard, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let link = home.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: copy)
        let d = standard.path
        #expect(MCPAgentLaunch.copies(running: [], wanted: nil, defaultFolder: d) == .none)
        // The default folder's Cra wanted, a test copy running: it's another copy, so the bridge opens its own.
        #expect(MCPAgentLaunch.copies(running: [copy.path], wanted: nil, defaultFolder: d) == .otherFoldersOnly)
        #expect(MCPAgentLaunch.copies(running: [nil], wanted: nil, defaultFolder: d) == .thisFolder)
        #expect(MCPAgentLaunch.copies(running: [d], wanted: nil, defaultFolder: d) == .thisFolder, "CRA_DATA_DIR naming the default folder")
        // A test copy's folder wanted.
        #expect(MCPAgentLaunch.copies(running: [nil], wanted: copy.path, defaultFolder: d) == .otherFoldersOnly)
        #expect(MCPAgentLaunch.copies(running: [nil, link.path], wanted: copy.path, defaultFolder: d) == .thisFolder, "through a link")
        #expect(MCPAgentLaunch.runningDataFolder(environment: ["CRA_DATA_DIR": copy.path]) == copy.path)
        #expect(MCPAgentLaunch.runningDataFolder(environment: ["CRA_DATA_DIR": ""]) == nil)
        #expect(MCPAgentLaunch.runningDataFolder(environment: [:]) == nil)
    }

    /// A running copy's environment, read from its KERN_PROCARGS2 buffer: past argc, the executable, its padding and
    /// the arguments (one of them empty), up to the empty entry that ends it.
    @Test func procargsGiveTheEnvironment() {
        var bytes: [UInt8] = [3, 0, 0, 0]
        bytes += Array("/Applications/Cra.app/Contents/MacOS/Cra".utf8) + [0, 0, 0, 0]
        for argument in ["/Applications/Cra.app/Contents/MacOS/Cra", "", "-NSDocumentRevisionsDebugMode"] { bytes += Array(argument.utf8) + [0] }
        for entry in ["HOME=/Users/me", "CRA_DATA_DIR=/tmp/a=b", "NOEQUALS"] { bytes += Array(entry.utf8) + [0] }
        bytes += [0] + Array("AFTER=ignored".utf8) + [0]
        let environment = MCPAgentLaunch.environment(procargs: bytes)
        #expect(environment == ["HOME": "/Users/me", "CRA_DATA_DIR": "/tmp/a=b"])
        #expect(MCPAgentLaunch.environment(procargs: []).isEmpty)
        #expect(MCPAgentLaunch.environment(procargs: [1, 0]).isEmpty)
    }

    /// A hidden Cra doesn't cancel a download or leave a dialog unanswered: the quit waits, and it never asks first.
    @Test func quitWaitsForDownloadsAndDialogsAndNeverAsks() {
        #expect(MCPAutoQuit.blocker(downloadsRunning: true, dialogOpen: false) == "a download is in progress")
        #expect(MCPAutoQuit.blocker(downloadsRunning: false, dialogOpen: true) == "a dialog is open")
        #expect(MCPAutoQuit.blocker(downloadsRunning: false, dialogOpen: false) == nil)
        #expect(QuitPrompt.on(source: .agentsDone, downloadsRunning: false, warnBeforeQuitting: true) == .none)
        #expect(QuitPrompt.on(source: .agentsDone, downloadsRunning: true, warnBeforeQuitting: true) == .none)
        #expect(MenuBarMode.outcome(enabled: true, source: .agentsDone) == .quit)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1559"))
    func theBridgeSendsPeopleToTheAgentsSwitchWhereItIs() {
        let message = MCPAgentLaunch.unavailableMessage("connection refused")
        #expect(message.contains("Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra"))
        #expect(!message.contains("Advanced"), "Settings has no Advanced pane since 0.1.71")
        #expect(message.hasSuffix("connection refused"))
    }
}
