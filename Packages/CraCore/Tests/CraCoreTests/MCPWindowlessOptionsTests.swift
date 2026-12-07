import CraCore
import Foundation
import Testing

/// Windowless pages at a chosen size (MCPViewport) and in an empty profile (MCPCleanProfile), so an agent can check a
/// layout at a phone's width and a site as a first-time visitor sees it.
struct MCPViewportTests {
    /// tab_open takes a size only for a windowless page: a sidebar tab is the size of its window, which the user sees.
    @Test func tabOpenTakesASizeOnlyWindowless() {
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 390, "height": 844, "deviceScaleFactor": 3, "mobile": true]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 280]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "width": 390])
            == "width, height, deviceScaleFactor and mobile need windowless=true: a sidebar tab is the size of its window.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": false, "mobile": true]) != nil)
        // Plain tab_open calls are as they were.
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b"]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true]))
    }

    /// The schema's ranges refuse what Chromium can't lay out or no device has.
    @Test func sizesStayInRange() {
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 99]) == "width must be at least 100.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "height": 4097]) == "height must be at most 4096.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "width": 390.5]) == "width must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "deviceScaleFactor": 0.5]) == "deviceScaleFactor must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "deviceScaleFactor": 5]) == "deviceScaleFactor must be at most 4.")
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "deviceScaleFactor": 2.625]))
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "mobile": "yes"]) == "mobile must be true or false.")
    }

    /// page_viewport changes a size or resets it, never both, and needs one of them.
    @Test func pageViewportNeedsASizeOrReset() {
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "width": 1366, "height": 768]))
        #expect(MCPProtocol.validate(name: "page_viewport", arguments: ["tabId": "id", "reset": true]))
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id"])
            == "page_viewport needs width, height, deviceScaleFactor or mobile, or reset=true.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "reset": false])
            == "page_viewport needs width, height, deviceScaleFactor or mobile, or reset=true.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["tabId": "id", "reset": true, "width": 390])
            == "reset=true goes back to 1280x800: give it alone, without width, height, deviceScaleFactor or mobile.")
        #expect(MCPProtocol.problem(name: "page_viewport", arguments: ["width": 390]) == "page_viewport needs tabId.")
        #expect(!MCPProtocol.readTools.contains("page_viewport"))
    }

    /// Arguments left out keep the page's current value, so mobile=true alone keeps the width; a new page starts from
    /// 1280x800.
    @Test func leftOutArgumentsKeepTheirValue() {
        #expect(MCPViewport.requested(["tabId": "id"], current: nil) == nil)
        #expect(MCPViewport.requested(["url": "https://a.b", "windowless": true], current: nil) == nil)
        #expect(MCPViewport.requested(["width": 390], current: nil) == MCPViewport(width: 390, height: 800))
        let phone = MCPViewport(width: 390, height: 844, deviceScaleFactor: 3)
        #expect(MCPViewport.requested(["mobile": true], current: phone) == MCPViewport(width: 390, height: 844, deviceScaleFactor: 3, mobile: true))
        #expect(MCPViewport.requested(["width": 280], current: phone) == MCPViewport(width: 280, height: 844, deviceScaleFactor: 3))
        #expect(MCPViewport.requested(["deviceScaleFactor": 2.625, "height": 915], current: nil)
            == MCPViewport(width: 1280, height: 915, deviceScaleFactor: 2.625))
        #expect(MCPViewport.standard == MCPViewport(width: 1280, height: 800, deviceScaleFactor: 1, mobile: false))
    }

    /// DevTools gets the size as the screen's too, so a page that reads screen.width sees the same device.
    @Test func deviceMetricsCoverTheScreen() throws {
        let metrics = MCPViewport(width: 390, height: 844, deviceScaleFactor: 3, mobile: true).deviceMetrics
        #expect(metrics["width"] as? Int == 390 && metrics["height"] as? Int == 844)
        #expect(metrics["screenWidth"] as? Int == 390 && metrics["screenHeight"] as? Int == 844)
        #expect(metrics["deviceScaleFactor"] as? Double == 3 && metrics["mobile"] as? Bool == true)
        // It goes to DevTools as JSON.
        let json = try JSONSerialization.data(withJSONObject: metrics)
        let back = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(back.count == 6)
        let summary = MCPViewport(width: 280, height: 653).summary
        #expect(summary["width"] as? Int == 280 && summary["height"] as? Int == 653 && summary["mobile"] as? Bool == false)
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

    /// Once the user does something in it (a click, a keypress, its Dock icon) it is theirs, and stays.
    @Test func theUserActingKeepsIt() {
        var quit = MCPAutoQuit(launchedByAgent: true)
        quit.connected()
        quit.userActed()
        #expect(quit.plan(clients: 0) == .stay)
        var early = MCPAutoQuit(launchedByAgent: true)
        early.userActed()
        #expect(early.plan(clients: 0) == .stay)
    }

    /// With no socket the bridge opens Cra only when agents are on and no Cra runs. With agents off it gives up at once
    /// and opens nothing; with a Cra already starting (another agent's bridge opened it) it waits for that one.
    @Test func bridgeWithoutASocketOpensWaitsOrGivesUp() {
        for code in [ENOENT, ECONNREFUSED] {
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, craRunning: false) == .openCra)
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: true, craRunning: true) == .waitForCra)
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: false, craRunning: false) == .agentsOff)
            #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: false, craRunning: true) == .agentsOff)
        }
        // An error opening Cra wouldn't fix fails as it is, whatever the setting.
        for code in [EACCES, ENAMETOOLONG] {
            for agentsOn in [true, false] {
                #expect(MCPAgentLaunch.afterConnectFailed(code: code, agentsOn: agentsOn, craRunning: false) == .fail)
            }
        }
        #expect(MCPAgentLaunch.agentsOffMessage.contains("Settings ▸ Agents"))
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
}
