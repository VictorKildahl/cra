import CraCore
import Foundation
import Testing

struct MCPAgentsTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1361"))
    func aDamagedAgentKeepsTheOtherAnswers() {
        let json = #"{"allowsHistory":true,"agents":[{"id":"a|team:X","name":"A","via":"","allowed":true,"decided":"2026-11-21T14:56:36Z"},{"id":"b|team:Y","name":"B","via":"","allowed":false}]}"#
        let settings = MCPSettings.decode(Data(json.utf8))
        #expect(settings.agents.map(\.id) == ["a|team:X"])
        #expect(settings.allowsHistory)
        #expect(MCPAgents.decision(for: "a|team:X", in: settings.agents) == true)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1361"))
    func aDroppedRefusalIsAskedAgain() {
        let good = #"{"id":"a|team:X","name":"A","via":"","allowed":true,"decided":"2026-11-21T14:56:36Z"}"#
        let bad = #"{"id":"b|team:Y","name":"B","via":"","allowed":false}"#
        let settings = MCPSettings.decode(Data("{\"approvesAgents\":true,\"agents\":[\(good),\(bad)]}".utf8))
        #expect(settings.agents.map(\.id) == ["a|team:X"])
        #expect(!settings.approvesAgents)
        #expect(MCPAgents.access(for: "b|team:Y", in: settings.agents, approvesAgents: settings.approvesAgents) == .ask)
        let control = MCPSettings.decode(Data("{\"approvesAgents\":true,\"agents\":[\(good)]}".utf8))
        #expect(control.approvesAgents)
        for value in ["{}", "null", "1", #""wrong""#] {
            let damaged = MCPSettings.decode(Data("{\"approvesAgents\":true,\"agents\":\(value)}".utf8))
            #expect(!damaged.approvesAgents && damaged.agents.isEmpty)
        }
        let wrongType = MCPSettings.decode(Data("{\"approvesAgents\":true,\"agents\":[\(good),1,\(good)]}".utf8))
        #expect(wrongType.agents.map(\.id) == ["a|team:X", "a|team:X"])
        #expect(!wrongType.approvesAgents)
    }

    @Test func oneIdentityPerClientAndLauncher() {
        let team = MCPAgents.identity(clientName: "Claude-Code", signer: "team:Q6L2SF6YDW")
        #expect(team == MCPAgents.identity(clientName: "claude-code", signer: "team:Q6L2SF6YDW"))
        #expect(team != MCPAgents.identity(clientName: "claude-code", signer: "path:/opt/homebrew/bin/node"))
        #expect(team != MCPAgents.identity(clientName: "cursor", signer: "team:Q6L2SF6YDW"))
    }

    @Test func answersAreRememberedAndReplaced() {
        let id = MCPAgents.identity(clientName: "claude-code", signer: "team:T")
        var agents: [MCPAgent] = []
        #expect(MCPAgents.decision(for: id, in: agents) == nil)
        agents = MCPAgents.recording(MCPAgent(id: id, name: "Claude Code", via: "Terminal", allowed: true, decided: Date()), in: agents)
        #expect(MCPAgents.decision(for: id, in: agents) == true)
        agents = MCPAgents.recording(MCPAgent(id: id, name: "Claude Code", via: "Terminal", allowed: false, decided: Date()), in: agents)
        #expect(agents.count == 1 && MCPAgents.decision(for: id, in: agents) == false)
        #expect(MCPAgents.decision(for: "other|team:T", in: agents) == nil)
    }

    @Test func displayNames() {
        #expect(MCPAgents.displayName("claude-code") == "Claude Code")
        #expect(MCPAgents.displayName("Cursor") == "Cursor")
        #expect(MCPAgents.displayName("my-tool") == "my-tool")
        #expect(MCPAgents.displayName("  ") == "An agent")
        #expect(MCPAgents.displayName(String(repeating: "x", count: 200)).count == 60)
    }

    /// Settings ▸ AI ▸ Agents' status card showed "Claude Code" three times (one per launcher: Terminal, VS Code, node) and
    /// squeezed the pills until their names broke over two lines (Victor, 7 Dec).
    @Test func theStatusCardNamesEachAllowedAgentOnceNewestFirst() {
        func agent(_ id: String, _ name: String, _ minutes: Double, _ allowed: Bool = true) -> MCPAgent {
            MCPAgent(id: id, name: name, via: "", allowed: allowed, decided: Date(timeIntervalSince1970: minutes * 60))
        }
        let agents = [agent("claude-code|team:A", "Claude Code", 1), agent("claude-code|path:/node", "Claude Code", 5),
                      agent("cramcp|path:/x", "cramcp-script", 3), agent("claude-code|path:/bun", "claude code", 4),
                      agent("cursor|team:C", "Cursor", 9, false)]
        let card = MCPAgents.cardNames(agents)
        #expect(card.names == ["Claude Code", "cramcp-script"])
        #expect(card.more == 0)
        let many = (1...7).map { agent("a\($0)|path:/\($0)", "Agent \($0)", Double($0)) }
        let capped = MCPAgents.cardNames(many, limit: 4)
        #expect(capped.names == ["Agent 7", "Agent 6", "Agent 5", "Agent 4"])
        #expect(capped.more == 3)
        #expect(MCPAgents.cardNames([]).names.isEmpty)
    }

    @Test func settingsFileRoundTripsAndDefaultsToNothingAllowed() {
        #expect(MCPSettings.decode(nil) == MCPSettings())
        #expect(MCPSettings.decode(Data("not json".utf8)).agents.isEmpty)
        #expect(!MCPSettings.decode(Data("{}".utf8)).allowsScripts)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = MCPSettings(allowsScripts: true, agents: [MCPAgent(id: "a|team:T", name: "A", via: "", allowed: true, decided: date)])
        #expect(MCPSettings.decode(settings.encoded()) == settings)
    }

    /// One damaged value in mcp.json threw the whole file away, so limited profiles came back as All profiles, the
    /// switches went off and every remembered agent was forgotten. Each value now falls back alone (#1361).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1361"))
    func oneDamagedValueKeepsTheRestOfMCPJSON() {
        let damaged = [
            #"{"profiles":["default"],"allowsScripts":"yes"}"#,
            #"{"profiles":["default"],"approvesAgents":1}"#,
            #"{"profiles":["default"],"agents":{}}"#,
            #"{"profiles":["default"],"agents":[{"id":"a|team:X","name":"A","via":"","allowed":true}]}"#,
        ]
        for json in damaged {
            #expect(MCPSettings.decode(Data(json.utf8)).profileAccess.allowed == ["default"], "\(json)")
        }
        // A bad switch reads as off; the others keep their answers.
        let switches = MCPSettings.decode(Data(#"{"allowsScripts":"yes","allowsHistory":true,"approvesAgents":true}"#.utf8))
        #expect(!switches.allowsScripts && switches.allowsHistory && switches.approvesAgents)
    }

    /// A damaged agent entry is dropped, and the others kept. "Approve local agents without asking" then goes off: the
    /// dropped entry may have been a refusal, which approving unknown agents would quietly undo (#1361).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1361"))
    func aDamagedAgentIsAskedAgain() {
        let json = #"{"approvesAgents":true,"agents":[{"id":"a|team:A","name":"A","via":"","allowed":true,"decided":"2026-12-01T10:00:00Z"},"#
            + #"{"id":"b|team:B","name":"B","via":"","allowed":false}]}"#
        let loaded = MCPSettings.decode(Data(json.utf8))
        #expect(loaded.agents.map(\.id) == ["a|team:A"])
        #expect(!loaded.approvesAgents)
        #expect(MCPAgents.access(for: "b|team:B", in: loaded.agents, approvesAgents: loaded.approvesAgents) == .ask)
        // A list that isn't one, or null where Cra always writes a list, is damage too.
        #expect(!MCPSettings.decode(Data(#"{"approvesAgents":true,"agents":null}"#.utf8)).approvesAgents)
        #expect(!MCPSettings.decode(Data(#"{"approvesAgents":true,"agents":{}}"#.utf8)).approvesAgents)
        // Undamaged, the switch stays: with an empty list, or none (a file from before agents were listed).
        #expect(MCPSettings.decode(Data(#"{"approvesAgents":true,"agents":[]}"#.utf8)).approvesAgents)
        #expect(MCPSettings.decode(Data(#"{"approvesAgents":true}"#.utf8)).approvesAgents)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/862"))
    func howLongTheAgentStaysIsKeptInMCPJSON() throws {
        // mcp.json from before the setting keeps its answers and gets the standard.
        let older = Data(#"{"agents":[],"allowsHistory":true,"allowsScripts":false}"#.utf8)
        let loaded = MCPSettings.decode(older)
        #expect(loaded.allowsHistory && loaded.linger == .standard)
        // A choice round-trips as seconds; a number that isn't a choice doesn't lose the rest.
        let chosen = MCPSettings(allowsHistory: true, linger: .thirty)
        #expect(MCPSettings.decode(chosen.encoded()) == chosen)
        let object = try #require(try JSONSerialization.jsonObject(with: chosen.encoded()) as? [String: Any])
        #expect(object["lingerSeconds"] as? Int == 30)
        let odd = MCPSettings.decode(Data(#"{"allowsHistory":true,"lingerSeconds":"soon"}"#.utf8))
        #expect(odd.allowsHistory && odd.linger == .standard)
    }

    @Test func idleConnectionsStayOpenUnlessTheUserChoosesATimeout() throws {
        let start = Date(timeIntervalSince1970: 100)
        for value in ["null", "true", "-1", "3", #""15""#] {
            let settings = MCPSettings.decode(Data(#"{"allowsHistory":true,"idleConnectionMinutes":\#(value)}"#.utf8))
            #expect(settings.allowsHistory && settings.idleConnectionTimeout == .never)
        }
        var settings = MCPSettings.decode(Data("{}".utf8))
        #expect(settings.idleConnectionTimeout == .never)
        #expect(!settings.idleConnectionTimeout.isDue(since: start, now: .distantFuture))
        #expect(!String(decoding: settings.encoded(), as: UTF8.self).contains("idleConnectionMinutes"))
        for choice in MCPIdleTimeout.allCases {
            #expect(!choice.title.isEmpty)
            settings.idleConnectionTimeout = choice
            #expect(MCPSettings.decode(settings.encoded()) == settings)
        }
        let timeout = MCPSettings.decode(Data(#"{"idleConnectionMinutes":15}"#.utf8)).idleConnectionTimeout
        #expect(!timeout.isDue(since: start, now: start.addingTimeInterval(899)))
        #expect(timeout.isDue(since: start, now: start.addingTimeInterval(900)))
    }

    @Test func approvesAgentsRoundTripsAndDefaultsOffInOlderMCPJSON() throws {
        #expect(!MCPSettings().approvesAgents)
        let older = Data(#"{"agents":[],"allowsHistory":true,"allowsScripts":false}"#.utf8)
        let loaded = MCPSettings.decode(older)
        #expect(loaded.allowsHistory && !loaded.allowsScripts && !loaded.approvesAgents)
        let enabled = MCPSettings(allowsScripts: true, approvesAgents: true)
        #expect(MCPSettings.decode(enabled.encoded()) == enabled)
        let object = try #require(try JSONSerialization.jsonObject(with: enabled.encoded()) as? [String: Any])
        #expect(object["approvesAgents"] as? Bool == true)
    }

    @Test func autoApproveAllowsUnknownAgentsButRespectsExplicitRefusal() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let allowedID = MCPAgents.identity(clientName: "claude-code", signer: "team:TEAM1")
        let refusedID = MCPAgents.identity(clientName: "untrusted-cli", signer: "path:/usr/local/bin/untrusted")
        let unknownID = MCPAgents.identity(clientName: "python-cli", signer: "path:/opt/python/3.15/bin/python3")
        let agents = [
            MCPAgent(id: allowedID, name: "Claude Code", via: "", allowed: true, decided: now),
            MCPAgent(id: refusedID, name: "untrusted-cli", via: "", allowed: false, decided: now),
        ]
        #expect(MCPAgents.access(for: allowedID, in: agents, approvesAgents: false) == .allow)
        #expect(MCPAgents.access(for: refusedID, in: agents, approvesAgents: false) == .deny)
        #expect(MCPAgents.access(for: unknownID, in: agents, approvesAgents: false) == .ask)
        #expect(MCPAgents.access(for: allowedID, in: agents, approvesAgents: true) == .allow)
        #expect(MCPAgents.access(for: refusedID, in: agents, approvesAgents: true) == .deny)
        #expect(MCPAgents.access(for: unknownID, in: agents, approvesAgents: true) == .allow)
        let afterForget = agents.filter { $0.id != refusedID }
        #expect(MCPAgents.access(for: refusedID, in: afterForget, approvesAgents: true) == .allow)
    }

    @Test func unknownSignerIsAlwaysRefusedEvenWithAutoApproveOrSavedAllow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let unknownID = MCPAgents.identity(clientName: "mystery", signer: "unknown")
        let malformedID = "malformed-without-signer"
        let saved = [
            MCPAgent(id: unknownID, name: "mystery", via: "", allowed: true, decided: now),
            MCPAgent(id: malformedID, name: "malformed", via: "", allowed: true, decided: now),
        ]
        for id in [unknownID, malformedID] {
            #expect(MCPAgents.signer(for: id) == .unknown)
            #expect(MCPAgents.access(for: id, in: [], approvesAgents: false) == .deny)
            #expect(MCPAgents.access(for: id, in: [], approvesAgents: true) == .deny)
            #expect(MCPAgents.access(for: id, in: saved, approvesAgents: false) == .deny)
            #expect(MCPAgents.access(for: id, in: saved, approvesAgents: true) == .deny)
        }
        // Normal team: and path: agents keep exact existing behavior.
        let teamID = MCPAgents.identity(clientName: "claude-code", signer: "team:TEAM1")
        let pathID = MCPAgents.identity(clientName: "python-cli", signer: "path:/usr/local/bin/python3")
        #expect(MCPAgents.access(for: teamID, in: [], approvesAgents: false) == .ask)
        #expect(MCPAgents.access(for: teamID, in: [], approvesAgents: true) == .allow)
        #expect(MCPAgents.access(for: pathID, in: [], approvesAgents: false) == .ask)
        #expect(MCPAgents.access(for: pathID, in: [], approvesAgents: true) == .allow)
    }

    @Test func theGlowSwitchIsOffUntilTurnedOnAndKeptInMCPJSON() throws {
        // A new profile, and mcp.json from before the switch: off, so Cra is as it was.
        #expect(!MCPSettings().pageGlow)
        #expect(!MCPSettings.decode(nil).pageGlow)
        let older = MCPSettings.decode(Data(#"{"agents":[],"allowsHistory":true,"lingerSeconds":30}"#.utf8))
        #expect(!older.pageGlow && older.allowsHistory && older.linger == .thirty)
        // Turned on, it stays on; a value that isn't true or false is off and doesn't lose the rest.
        let on = MCPSettings(allowsHistory: true, linger: .minute, pageGlow: true)
        #expect(MCPSettings.decode(on.encoded()) == on)
        let object = try #require(try JSONSerialization.jsonObject(with: on.encoded()) as? [String: Any])
        #expect(object["pageGlow"] as? Bool == true)
        let odd = MCPSettings.decode(Data(#"{"allowsHistory":true,"pageGlow":"yes"}"#.utf8))
        #expect(!odd.pageGlow && odd.allowsHistory)
    }

    @Test func signerParsesPathTeamAndUnknownSafely() {
        #expect(MCPAgents.signer(for: "claude-code|team:Q6L2SF6YDW") == .team("Q6L2SF6YDW"))
        #expect(MCPAgents.signer(for: "tool|path:/opt/homebrew/bin/python3") == .path("/opt/homebrew/bin/python3"))
        #expect(MCPAgents.signer(for: "weird|name|path:/usr/local/bin/node") == .path("/usr/local/bin/node"))
        #expect(MCPAgents.signer(for: "weird|path:/a|team:TEAM1") == .team("TEAM1"))
        #expect(MCPAgents.signer(for: "weird|path:/a|unknown") == .unknown)
        #expect(MCPAgents.signer(for: "weird|path:/a|path:/real/bin") == .path("/real/bin"))
        #expect(MCPAgents.signer(for: "malformed") == .unknown)
    }

    @Test func launcherDetailTooltipAndPathAbbreviation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(MCPAgents.abbreviatePath("/Users/alex/bin/tool", homeDirectory: "/Users/alex") == "~/bin/tool")
        #expect(MCPAgents.abbreviatePath("/Users/alex", homeDirectory: "/Users/alex/") == "~")
        #expect(MCPAgents.abbreviatePath("/Users/alex2/bin/tool", homeDirectory: "/Users/alex") == "/Users/alex2/bin/tool")
        #expect(MCPAgents.abbreviatePath("/opt/homebrew/bin/node", homeDirectory: "/Users/alex") == "/opt/homebrew/bin/node")

        let unsigned = MCPAgent(id: "py|path:/Users/alex/.local/bin/python3", name: "py", via: "Terminal", allowed: true, decided: now)
        #expect(unsigned.launcherPath == "/Users/alex/.local/bin/python3")
        #expect(unsigned.teamID == nil)
        #expect(MCPAgents.launcherDetail(for: unsigned, homeDirectory: "/Users/alex") == "~/.local/bin/python3")
        #expect(MCPAgents.tooltip(for: unsigned) == "/Users/alex/.local/bin/python3")

        let signedWithPath = MCPAgent(id: "app|team:TEAM123", name: "App", via: "App", allowed: true, decided: now,
                                      path: "/Applications/Example.app/Contents/MacOS/Example", signingID: "com.example.app")
        #expect(signedWithPath.launcherPath == "/Applications/Example.app/Contents/MacOS/Example")
        #expect(signedWithPath.teamID == "TEAM123")
        #expect(MCPAgents.launcherDetail(for: signedWithPath, homeDirectory: "/Users/alex") == "/Applications/Example.app/Contents/MacOS/Example")
        #expect(MCPAgents.tooltip(for: signedWithPath) == "/Applications/Example.app/Contents/MacOS/Example · com.example.app · Team TEAM123")

        let adHocDash = MCPAgent(id: "py|path:/usr/local/bin/py", name: "py", via: "", allowed: true, decided: now, path: "/usr/local/bin/py", signingID: "-")
        #expect(MCPAgents.tooltip(for: adHocDash) == "/usr/local/bin/py")

        let legacyTeamOnly = MCPAgent(id: "app|team:TEAM123", name: "App", via: "App", allowed: true, decided: now)
        #expect(legacyTeamOnly.launcherPath == nil)
        #expect(MCPAgents.launcherDetail(for: legacyTeamOnly, homeDirectory: "/Users/alex") == "Team TEAM123")
        #expect(MCPAgents.tooltip(for: legacyTeamOnly) == "Team TEAM123")
    }

    @Test func olderAgentsDecodeWithoutMetadataAndUpdatingMetadataBackfillsOnlyOnChange() throws {
        let olderJSON = Data(#"{"agents":[{"id":"app|team:TEAM123","name":"App","via":"App","allowed":true,"decided":"2026-11-21T14:56:36Z"}],"allowsScripts":false}"#.utf8)
        let decoded = MCPSettings.decode(olderJSON)
        #expect(decoded.agents.count == 1)
        #expect(decoded.agents[0].path == nil && decoded.agents[0].signingID == nil)

        #expect(MCPAgents.updatingMetadata(for: "missing|team:X", path: "/a", signingID: "c", in: decoded.agents) == nil)
        #expect(MCPAgents.updatingMetadata(for: "app|team:TEAM123", path: nil, signingID: nil, in: decoded.agents) == nil)

        let backfilled = try #require(MCPAgents.updatingMetadata(
            for: "app|team:TEAM123",
            path: "/Applications/Example.app/Contents/MacOS/Example",
            signingID: "com.example.app",
            in: decoded.agents
        ))
        #expect(backfilled[0].path == "/Applications/Example.app/Contents/MacOS/Example")
        #expect(backfilled[0].signingID == "com.example.app")
        #expect(MCPAgents.updatingMetadata(
            for: "app|team:TEAM123",
            path: "/Applications/Example.app/Contents/MacOS/Example",
            signingID: "com.example.app",
            in: backfilled
        ) == nil)

        let moved = try #require(MCPAgents.updatingMetadata(
            for: "app|team:TEAM123",
            path: "/Users/alex/Applications/Example.app/Contents/MacOS/Example",
            signingID: nil,
            in: backfilled
        ))
        #expect(moved[0].path == "/Users/alex/Applications/Example.app/Contents/MacOS/Example")
        #expect(moved[0].signingID == "com.example.app")
    }

    @Test func approvalMessageIncludesLauncherPathOrSigningIDAndSkipsDash() {
        let withPath = MCPAgents.approvalMessage(
            via: "Terminal",
            path: "/Users/alex/.local/bin/python3",
            signingID: "com.example.ignored",
            homeDirectory: "/Users/alex"
        )
        #expect(withPath == "While it runs, it can open tabs, read your pages and act in them, signed in as you. It's asking from Terminal. Started by ~/.local/bin/python3. You can take this back in Settings ▸ AI ▸ Agents.")

        let withSigningID = MCPAgents.approvalMessage(
            via: "",
            path: nil,
            signingID: "com.example.tool",
            homeDirectory: "/Users/alex"
        )
        #expect(withSigningID == "While it runs, it can open tabs, read your pages and act in them, signed in as you. Signed as com.example.tool. You can take this back in Settings ▸ AI ▸ Agents.")

        let withDashOnly = MCPAgents.approvalMessage(
            via: "Cursor",
            path: nil,
            signingID: "-",
            homeDirectory: "/Users/alex"
        )
        #expect(withDashOnly == "While it runs, it can open tabs, read your pages and act in them, signed in as you. It's asking from Cursor. You can take this back in Settings ▸ AI ▸ Agents.")
    }

    @Test func settingsWriterFlushesPendingWriteBeforeReturning() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-mcp-writer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("mcp.json")

        let writeStarted = DispatchSemaphore(value: 0)
        let releaseWrite = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var blockedOnce = false
        let writer = MCPSettingsWriter(fileURL: file) {
            lock.lock()
            let shouldBlock = !blockedOnce
            blockedOnce = true
            lock.unlock()
            if shouldBlock {
                writeStarted.signal()
                releaseWrite.wait()
            }
        }

        let initial = MCPSettings(allowsScripts: false, approvesAgents: false)
        let latest = MCPSettings(allowsScripts: true, approvesAgents: true)
        writer.enqueue(initial)
        #expect(writeStarted.wait(timeout: .now() + 15) == .success)
        writer.enqueue(latest)

        let flushDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            writer.flush()
            flushDone.signal()
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        releaseWrite.signal()
        #expect(flushDone.wait(timeout: .now() + 15) == .success)

        let saved = MCPSettings.decode(try Data(contentsOf: file))
        #expect(saved == latest)
    }

    /// Discussion #1123's marks, each a setting in Settings ▸ AI ▸ Agents (Victor, 3 Dec 2026): off in a new profile and in an
    /// mcp.json from before them, so Cra is as it was; turned on, kept; a value that isn't one is off.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1123"))
    func theAgentMarksAreOffUntilTurnedOnAndKeptInMCPJSON() throws {
        for settings in [MCPSettings(), MCPSettings.decode(nil),
                         MCPSettings.decode(Data(#"{"agents":[],"allowsHistory":true,"pageGlow":true}"#.utf8))] {
            #expect(!settings.pillPerPage && !settings.agentCard && settings.sidebarMark == .none)
        }
        let on = MCPSettings(pageGlow: true, pillPerPage: true, agentCard: true, sidebarMark: .tint)
        #expect(MCPSettings.decode(on.encoded()) == on)
        let object = try #require(try JSONSerialization.jsonObject(with: on.encoded()) as? [String: Any])
        #expect(object["pillPerPage"] as? Bool == true && object["agentCard"] as? Bool == true && object["sidebarMark"] as? String == "tint")
        for mark in MCPAgentPresence.SidebarMark.allCases {
            #expect(MCPSettings.decode(MCPSettings(sidebarMark: mark).encoded()).sidebarMark == mark)
        }
        let odd = MCPSettings.decode(Data(#"{"allowsHistory":true,"pillPerPage":"yes","agentCard":1,"sidebarMark":"sparkles"}"#.utf8))
        #expect(odd.allowsHistory && !odd.pillPerPage && !odd.agentCard && odd.sidebarMark == .none)
    }

    @Test func pageMockFollowsAllowsScriptsInDisabledTools() {
        #expect(MCPSettings(allowsScripts: false, allowsHistory: false).disabledTools == ["page_evaluate", "page_mock", "browser_headers", "history_search", "browser_repl"])
        #expect(MCPSettings(allowsScripts: false, allowsHistory: true).disabledTools == ["page_evaluate", "page_mock", "browser_headers", "browser_repl"])
        #expect(MCPSettings(allowsScripts: true, allowsHistory: false).disabledTools == ["history_search", "browser_repl"])
        #expect(MCPSettings(allowsScripts: true, allowsHistory: true).disabledTools == ["browser_repl"])
        #expect(MCPSettings(allowsScripts: true, allowsHistory: true, allowsRepl: true).disabledTools.isEmpty)
    }

    @Test func allowsReplDefaultsOffRoundTripsAndMapsDisabledSetting() throws {
        // Default OFF for fresh, nil, legacy, and damaged mcp.json files.
        #expect(!MCPSettings().allowsRepl)
        #expect(!MCPSettings.decode(nil).allowsRepl)
        let legacy = MCPSettings.decode(Data(#"{"agents":[],"allowsScripts":true,"allowsHistory":true}"#.utf8))
        #expect(!legacy.allowsRepl && legacy.allowsScripts && legacy.allowsHistory)
        let damaged = MCPSettings.decode(Data(#"{"allowsRepl":"yes","allowsScripts":true,"allowsHistory":true}"#.utf8))
        #expect(!damaged.allowsRepl && damaged.allowsScripts && damaged.allowsHistory)

        // Round-trips when enabled and maps setting key for browser_repl.
        let enabled = MCPSettings(allowsScripts: false, allowsHistory: false, allowsRepl: true)
        #expect(MCPSettings.decode(enabled.encoded()) == enabled)
        let encodedObj = try #require(try JSONSerialization.jsonObject(with: enabled.encoded()) as? [String: Any])
        #expect(encodedObj["allowsRepl"] as? Bool == true)
        #expect(!enabled.disabledTools.contains("browser_repl"))
        #expect(MCPSettings().disabledTools.contains("browser_repl"))
        #expect(MCPSettings.setting(forDisabledTool: "browser_repl") == "allowsRepl")

        // Non-persisted runtime override pattern: effective flag can be enabled in memory while saved settings stay false.
        var persisted = MCPSettings(allowsScripts: false, allowsHistory: false, allowsRepl: false)
        let allowsReplForRun = true
        let effectiveAllowsRepl = persisted.allowsRepl || allowsReplForRun
        #expect(effectiveAllowsRepl)
        persisted.allowsScripts = true // unrelated setting save
        let reloaded = MCPSettings.decode(persisted.encoded())
        #expect(reloaded.allowsScripts && !reloaded.allowsRepl)
    }
}
