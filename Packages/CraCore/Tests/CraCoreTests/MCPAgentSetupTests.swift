import CraCore
import Foundation
import Testing

struct MCPAgentSetupTests {
    let cra = MCPServerEntry(name: "cra", command: "/Applications/Cra.app/Contents/MacOS/Cra",
                             args: ["--mcp", "/Users/me/Library/Application Support/Cra/mcp.sock"])
    let claude = MCPConfigFormat.json(key: "mcpServers", stdioType: true)
    let cursor = MCPConfigFormat.json(key: "mcpServers", stdioType: false)

    private func json(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: JSON agents

    @Test func addsToAMissingFileTheWayTheAgentsOwnCommandDoes() throws {
        #expect(MCPAgentSetup.state(of: cra, in: nil, format: claude) == .absent)
        let data = try MCPAgentSetup.adding(cra, to: nil, format: claude)
        let server = try #require((try json(data)["mcpServers"] as? [String: Any])?["cra"] as? [String: Any])
        #expect(server["type"] as? String == "stdio")
        #expect(server["command"] as? String == cra.command)
        #expect(server["args"] as? [String] == cra.args)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: claude) == .current)
        // Paths keep their slashes, so the file reads like one the agent wrote.
        #expect(String(decoding: data, as: UTF8.self).contains("/Applications/Cra.app"))
        let plain = try MCPAgentSetup.adding(cra, to: Data(), format: cursor)
        #expect(((try json(plain)["mcpServers"] as? [String: Any])?["cra"] as? [String: Any])?["type"] == nil)
    }

    @Test func keepsTheRestOfTheFileAndOtherServers() throws {
        let existing = Data("""
        {"numStartups": 12, "theme": "dark", "flag": true,
         "mcpServers": {"other": {"command": "npx", "args": ["-y", "x"], "env": {"K": "v"}}},
         "projects": {"/a": {"allowedTools": []}}}
        """.utf8)
        let data = try MCPAgentSetup.adding(cra, to: existing, format: claude)
        let root = try json(data)
        #expect(root["numStartups"] as? Int == 12)
        #expect(root["theme"] as? String == "dark")
        #expect(root["flag"] as? Bool == true)
        #expect(root["projects"] != nil)
        let servers = try #require(root["mcpServers"] as? [String: Any])
        #expect(((servers["other"] as? [String: Any])?["env"] as? [String: String]) == ["K": "v"])
        #expect(servers["cra"] != nil)
    }

    @Test func movedAppIsOutdatedAndAddingAgainKeepsTheEntrysOwnKeys() throws {
        let old = Data("""
        {"mcpServers": {"cra": {"command": "/Users/me/Downloads/Cra.app/Contents/MacOS/Cra",
          "args": ["--mcp", "/old.sock"], "env": {"A": "1"}}}}
        """.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: old, format: cursor) == .outdated)
        let data = try MCPAgentSetup.adding(cra, to: old, format: cursor)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: cursor) == .current)
        let server = try #require((try json(data)["mcpServers"] as? [String: Any])?["cra"] as? [String: Any])
        #expect(server["env"] as? [String: String] == ["A": "1"])
    }

    @Test func refusesFilesItCantEditSafely() {
        // VS Code's mcp.json may hold comments; a broken file is never overwritten.
        let comments = Data("{ // mine\n \"servers\": {} }".utf8)
        let vscode = MCPConfigFormat.json(key: "servers", stdioType: true)
        #expect(MCPAgentSetup.state(of: cra, in: comments, format: vscode) == .unreadable)
        #expect(throws: (any Error).self) { try MCPAgentSetup.adding(cra, to: comments, format: vscode) }
        #expect(throws: MCPAgentSetupError.notAnObject) { try MCPAgentSetup.adding(cra, to: Data("[1]".utf8), format: cursor) }
        let odd = Data(#"{"mcpServers": ["cra"]}"#.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: odd, format: cursor) == .unreadable)
        #expect(throws: MCPAgentSetupError.serversNotAnObject) { try MCPAgentSetup.adding(cra, to: odd, format: cursor) }
    }

    @Test func removesOnlyCra() throws {
        let both = try MCPAgentSetup.adding(cra, to: Data(#"{"mcpServers": {"other": {"command": "x"}}}"#.utf8), format: cursor)
        let data = try MCPAgentSetup.removing("cra", from: both, format: cursor)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: cursor) == .absent)
        #expect((try json(data)["mcpServers"] as? [String: Any])?["other"] != nil)
        #expect(try json(MCPAgentSetup.removing("cra", from: nil, format: cursor)).isEmpty)
    }

    // MARK: Codex config.toml

    @Test func codexGetsItsOwnTableAppended() throws {
        let existing = Data("""
        model = "gpt-5-codex"

        [mcp_servers.other]
        command = "npx"

        """.utf8)
        let data = try MCPAgentSetup.adding(cra, to: existing, format: .codexTOML)
        #expect(String(decoding: data, as: UTF8.self) == """
        model = "gpt-5-codex"

        [mcp_servers.other]
        command = "npx"

        [mcp_servers.cra]
        command = "/Applications/Cra.app/Contents/MacOS/Cra"
        args = ["--mcp", "/Users/me/Library/Application Support/Cra/mcp.sock"]

        """)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: .codexTOML) == .current)
        #expect(String(decoding: try MCPAgentSetup.adding(cra, to: nil, format: .codexTOML), as: UTF8.self).hasPrefix("[mcp_servers.cra]\n"))
    }

    @Test func codexUpdateRewritesCommandAndArgsOnly() throws {
        let old = Data("""
        [mcp_servers."cra"]
        command = '/Old/Cra.app/Contents/MacOS/Cra'
        args = [
          "--mcp",
          "/old.sock",
        ]
        startup_timeout_sec = 20

        [mcp_servers.cra.env]
        A = "1"

        [profiles.fast]
        model = "x"
        """.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: old, format: .codexTOML) == .outdated)
        let data = try MCPAgentSetup.adding(cra, to: old, format: .codexTOML)
        #expect(String(decoding: data, as: UTF8.self) == """
        [mcp_servers."cra"]
        command = "/Applications/Cra.app/Contents/MacOS/Cra"
        args = ["--mcp", "/Users/me/Library/Application Support/Cra/mcp.sock"]
        startup_timeout_sec = 20

        [mcp_servers.cra.env]
        A = "1"

        [profiles.fast]
        model = "x"

        """)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: .codexTOML) == .current)
    }

    @Test func codexFindsAQuotedHeaderWithACommentAfterIt() throws {
        let old = Data("""
        [mcp_servers."cra"] # Cra's browser
        command = "/Old/Cra.app/Contents/MacOS/Cra"
        args = ["--mcp", "/old.sock"]

        [mcp_servers."cra".env] # set by hand
        A = "1"

        [mcp_servers."c#ra"]
        command = "o"
        """.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: old, format: .codexTOML) == .outdated)
        let data = try MCPAgentSetup.adding(cra, to: old, format: .codexTOML)
        #expect(String(decoding: data, as: UTF8.self) == """
        [mcp_servers."cra"] # Cra's browser
        command = "/Applications/Cra.app/Contents/MacOS/Cra"
        args = ["--mcp", "/Users/me/Library/Application Support/Cra/mcp.sock"]

        [mcp_servers."cra".env] # set by hand
        A = "1"

        [mcp_servers."c#ra"]
        command = "o"

        """)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: .codexTOML) == .current)
        #expect(String(decoding: try MCPAgentSetup.removing("cra", from: data, format: .codexTOML), as: UTF8.self) == """
        [mcp_servers."c#ra"]
        command = "o"

        """)
    }

    @Test func codexReadsMultiLineArgsAndEscapes() {
        let entry = MCPServerEntry(name: "cra", command: #"/A "quoted"\Cra"#, args: ["--mcp", "/s.sock"])
        let file = Data(#"""
        [mcp_servers.cra]
        command = "/A \"quoted\"\\Cra"
        args = [
          "--mcp", # the socket follows
          '/s.sock',
        ]
        """#.utf8)
        #expect(MCPAgentSetup.state(of: entry, in: file, format: .codexTOML) == .current)
    }

    @Test func codexUpdateSkipsClosingBracketsInsideStringLiteralsAndComments() throws {
        let old = Data(#"""
        [mcp_servers.cra]
        command = "/tmp/cra/[wip/Cra"
        args = [
          "--mcp", # ignore ] in comment
          '/tmp/cra/[literal]/mcp.sock',
          "/tmp/cra/\"[escaped]\"\\]/mcp.sock",
        ]
        startup_timeout_sec = 20

        [profiles.fast]
        model = "x"
        """#.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: old, format: .codexTOML) == .outdated)
        let data = try MCPAgentSetup.adding(cra, to: old, format: .codexTOML)
        #expect(String(decoding: data, as: UTF8.self) == """
        [mcp_servers.cra]
        command = "/Applications/Cra.app/Contents/MacOS/Cra"
        args = ["--mcp", "\(cra.args[1])"]
        startup_timeout_sec = 20

        [profiles.fast]
        model = "x"

        """)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: .codexTOML) == .current)

        // First line of a multi-line array containing `]` inside a string literal (and nested brackets) still skips to its real `]`.
        let inlineStart = Data(#"""
        [mcp_servers.cra]
        command = "/Old/Cra"
        args = ["/tmp/cra/[first]/mcp.sock",
          ["nested"],
          '--second',
        ]
        enabled = true

        [mcp_servers.other]
        command = "npx"
        """#.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: inlineStart, format: .codexTOML) == .outdated)
        let updated = try MCPAgentSetup.adding(cra, to: inlineStart, format: .codexTOML)
        #expect(String(decoding: updated, as: UTF8.self) == """
        [mcp_servers.cra]
        command = "/Applications/Cra.app/Contents/MacOS/Cra"
        args = ["--mcp", "\(cra.args[1])"]
        enabled = true

        [mcp_servers.other]
        command = "npx"

        """)
        #expect(MCPAgentSetup.state(of: cra, in: updated, format: .codexTOML) == .current)
    }

    @Test func codexRemovesTheTableAndItsSubtables() throws {
        let file = Data("""
        model = "x"

        [mcp_servers.cra]
        command = "c"

        [mcp_servers.cra.env]
        A = "1"

        [mcp_servers.other]
        command = "o"
        """.utf8)
        let data = try MCPAgentSetup.removing("cra", from: file, format: .codexTOML)
        #expect(String(decoding: data, as: UTF8.self) == """
        model = "x"

        [mcp_servers.other]
        command = "o"

        """)
        #expect(MCPAgentSetup.state(of: cra, in: data, format: .codexTOML) == .absent)
    }

    @Test func codexInlineDefinitionsAreLeftAlone() {
        let inline = Data("""
        [mcp_servers]
        cra = { command = "c", args = [] }
        """.utf8)
        let dotted = Data(#"mcp_servers.cra.command = "c""#.utf8)
        for file in [inline, dotted] {
            #expect(MCPAgentSetup.state(of: cra, in: file, format: .codexTOML) == .unreadable)
            #expect(throws: MCPAgentSetupError.definedInline) { try MCPAgentSetup.adding(cra, to: file, format: .codexTOML) }
        }
        // Another server's table under the same parent is fine.
        let other = Data("[mcp_servers]\ncrab = { command = \"c\" }\n".utf8)
        #expect(MCPAgentSetup.state(of: cra, in: other, format: .codexTOML) == .absent)
    }

    @Test func codexReadsUpdatesAndRemovesCRLFConfigKeepingCRLF() throws {
        let crlf = { (text: String) in Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8) }
        let old = crlf("""
        [mcp_servers."cra"] # Cra's browser
        command = "/Old/Cra.app/Contents/MacOS/Cra"
        args = [
          "--mcp", # ignore ] in comment
          "/tmp/[old]/mcp.sock",
        ]
        startup_timeout_sec = 20

        [mcp_servers."cra".env] # set by hand
        A = "1"

        [profiles.fast]
        model = "x"
        """)
        #expect(MCPAgentSetup.state(of: cra, in: old, format: .codexTOML) == .outdated)

        let updated = try MCPAgentSetup.adding(cra, to: old, format: .codexTOML)
        let expected = crlf("""
        [mcp_servers."cra"] # Cra's browser
        command = "\(cra.command)"
        args = ["--mcp", "\(cra.args[1])"]
        startup_timeout_sec = 20

        [mcp_servers."cra".env] # set by hand
        A = "1"

        [profiles.fast]
        model = "x"

        """)
        #expect(updated == expected)
        #expect(MCPAgentSetup.state(of: cra, in: updated, format: .codexTOML) == .current)
        #expect(try MCPAgentSetup.adding(cra, to: updated, format: .codexTOML) == updated)

        let removed = try MCPAgentSetup.removing("cra", from: updated, format: .codexTOML)
        #expect(removed == crlf("""
        [profiles.fast]
        model = "x"

        """))
        #expect(MCPAgentSetup.state(of: cra, in: removed, format: .codexTOML) == .absent)
        #expect(try MCPAgentSetup.removing("cra", from: removed, format: .codexTOML) == removed)
    }

    @Test func codexHandlesCRLFEdgeCases() throws {
        let crlf = { (text: String) in Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8) }

        // Blank CRLF file has no stray "\r" line after adding or removing.
        let blankCRLF = Data("\r\n".utf8)
        #expect(MCPAgentSetup.state(of: cra, in: blankCRLF, format: .codexTOML) == .absent)
        let addedToBlank = try MCPAgentSetup.adding(cra, to: blankCRLF, format: .codexTOML)
        #expect(addedToBlank == crlf("""
        [mcp_servers.cra]
        command = "\(cra.command)"
        args = ["--mcp", "\(cra.args[1])"]

        """))
        #expect(MCPAgentSetup.state(of: cra, in: addedToBlank, format: .codexTOML) == .current)
        let plainOutdatedCRLF = crlf("""
        [mcp_servers.cra]
        command = "/Old/Cra"
        args = ["--mcp", "/old.sock"]
        """)
        #expect(MCPAgentSetup.state(of: cra, in: plainOutdatedCRLF, format: .codexTOML) == .outdated)
        #expect(try MCPAgentSetup.adding(cra, to: plainOutdatedCRLF, format: .codexTOML) == addedToBlank)
        #expect(try MCPAgentSetup.removing("cra", from: blankCRLF, format: .codexTOML).isEmpty)

        // CRLF file without trailing newline preserves CRLF when appending Cra.
        let noTrailingNewline = Data("[mcp_servers.other]\r\ncommand = \"npx\"".utf8)
        #expect(try MCPAgentSetup.adding(cra, to: noTrailingNewline, format: .codexTOML) == crlf("""
        [mcp_servers.other]
        command = "npx"

        [mcp_servers.cra]
        command = "\(cra.command)"
        args = ["--mcp", "\(cra.args[1])"]

        """))

        // CRLF inline definition under [mcp_servers] is unreadable and throws on add and remove.
        let inlineCRLF = crlf("""
        [mcp_servers]
        cra = { command = "c", args = [] }
        """)
        #expect(MCPAgentSetup.state(of: cra, in: inlineCRLF, format: .codexTOML) == .unreadable)
        #expect(throws: MCPAgentSetupError.definedInline) { try MCPAgentSetup.adding(cra, to: inlineCRLF, format: .codexTOML) }
        #expect(throws: MCPAgentSetupError.definedInline) { try MCPAgentSetup.removing("cra", from: inlineCRLF, format: .codexTOML) }
        let siblingCRLF = crlf("""
        [mcp_servers]
        crab = { command = "c" }
        """)
        #expect(MCPAgentSetup.state(of: cra, in: siblingCRLF, format: .codexTOML) == .absent)

        // Leading LF keeps LF output (does not treat missing byte before LF as CRLF).
        let leadingLF = Data("\n[mcp_servers.cra]\ncommand = \"/Old/Cra\"\n".utf8)
        let updatedLF = try MCPAgentSetup.adding(cra, to: leadingLF, format: .codexTOML)
        #expect(!String(decoding: updatedLF, as: UTF8.self).contains("\r\n"))
        #expect(String(decoding: updatedLF, as: UTF8.self) == """

        [mcp_servers.cra]
        command = "\(cra.command)"
        args = ["--mcp", "\(cra.args[1])"]

        """)

        // Bare CR is not a valid TOML newline and is not split as one.
        let bareCR = Data("[mcp_servers.cra]\rcommand = \"\(cra.command)\"\rargs = [\"--mcp\", \"\(cra.args[1])\"]\r".utf8)
        #expect(MCPAgentSetup.state(of: cra, in: bareCR, format: .codexTOML) == .absent)
    }

    // MARK: Agents

    @Test func tilesAreTheSixMostUsedAgents() {
        #expect(MCPAgentSetup.agents.filter(\.popular).map(\.name) == ["Claude Code", "Claude Cowork", "Codex", "Cursor", "T3 Code", "Conductor"])
        #expect(Set(MCPAgentSetup.agents.map(\.id)).count == MCPAgentSetup.agents.count)
    }

    @Test func agentsThatRunOthersWriteOnlyTheFilesInUse() throws {
        let t3 = try #require(MCPAgentSetup.agents.first { $0.id == "t3-code" })
        // Codex has never run here: only Claude Code's file (in the home folder) is written.
        #expect(MCPAgentSetup.targets(for: t3, folderExists: { $0.isEmpty }).map(\.path) == [".claude.json"])
        #expect(MCPAgentSetup.targets(for: t3, folderExists: { _ in true }).count == 2)
        #expect(t3.apps.contains("T3 Code (Beta)"))
        #expect(t3.apps.contains("T3 Code (Nightly)"))
        // A single-file agent is written even before its folder exists.
        let cursor = try #require(MCPAgentSetup.agents.first { $0.id == "cursor" })
        #expect(MCPAgentSetup.targets(for: cursor, folderExists: { _ in false }).map(\.path) == [".cursor/mcp.json"])
    }

    @Test func anAgentIsAddedWhenEveryFileIs() {
        #expect(MCPAgentSetup.combined([.current, .current]) == .current)
        #expect(MCPAgentSetup.combined([.current, .absent]) == .outdated)
        #expect(MCPAgentSetup.combined([.absent, .absent]) == .absent)
        #expect(MCPAgentSetup.combined([.current, .unreadable]) == .unreadable)
        #expect(MCPAgentSetup.combined([]) == .absent)
    }

    @Test func copiedConfigurationUsesEntryNameAndUnescapedSlashes() throws {
        let releaseText = MCPAgentSetup.configurationJSON(for: cra)
        #expect(!releaseText.contains("\\/"))
        #expect(releaseText.contains("/Applications/Cra.app/Contents/MacOS/Cra"))
        #expect(releaseText.contains(cra.args[1]))
        let releaseServers = try #require(try json(Data(releaseText.utf8))["mcpServers"] as? [String: Any])
        let releaseEntry = try #require(releaseServers["cra"] as? [String: Any])
        #expect(releaseEntry["command"] as? String == cra.command)
        #expect(releaseEntry["args"] as? [String] == cra.args)

        let dev = MCPServerEntry(name: "cra-dev",
                                 command: "/Applications/Cra Dev.app/Contents/MacOS/Cra",
                                 args: ["--mcp", "/tmp/cra-dev/mcp.sock"])
        let devText = MCPAgentSetup.configurationJSON(for: dev)
        #expect(!devText.contains("\\/"))
        #expect(devText.contains("/Applications/Cra Dev.app/Contents/MacOS/Cra"))
        let devServers = try #require(try json(Data(devText.utf8))["mcpServers"] as? [String: Any])
        #expect(devServers["cra"] == nil)
        let devEntry = try #require(devServers["cra-dev"] as? [String: Any])
        #expect(devEntry["command"] as? String == dev.command)
        #expect(devEntry["args"] as? [String] == dev.args)
    }

    @Test func replOnlyFlagIsRecognizedAsCurrentAndPreservedOnUpdateInJSONAndTOML() throws {
        let socket = cra.args[1]
        for flagArgs in [["--mcp", "--repl-only", socket], ["--mcp", socket, "--repl-only"]] {
            let jsonFile = try JSONSerialization.data(withJSONObject: [
                "mcpServers": ["cra": ["type": "stdio", "command": cra.command, "args": flagArgs]]
            ])
            #expect(MCPAgentSetup.state(of: cra, in: jsonFile, format: claude) == .current)

            let tomlFile = Data("""
            [mcp_servers.cra]
            command = "\(cra.command)"
            args = [
              "\(flagArgs[0])",
              "\(flagArgs[1])",
              "\(flagArgs[2])",
            ]
            """.utf8)
            #expect(MCPAgentSetup.state(of: cra, in: tomlFile, format: .codexTOML) == .current)
        }

        let outdatedJSONBefore = Data("""
        {"mcpServers": {"cra": {"command": "/Old/Cra.app/Contents/MacOS/Cra",
          "args": ["--mcp", "--repl-only", "/old.sock"], "env": {"A": "1"}}}}
        """.utf8)
        let outdatedJSONAfter = Data("""
        {"mcpServers": {"cra": {"command": "\(cra.command)",
          "args": ["--mcp", "/old.sock", "--repl-only"]}}}
        """.utf8)
        for outdated in [outdatedJSONBefore, outdatedJSONAfter] {
            #expect(MCPAgentSetup.state(of: cra, in: outdated, format: cursor) == .outdated)
            let updated = try MCPAgentSetup.adding(cra, to: outdated, format: cursor)
            #expect(MCPAgentSetup.state(of: cra, in: updated, format: cursor) == .current)
            let server = try #require((try json(updated)["mcpServers"] as? [String: Any])?["cra"] as? [String: Any])
            #expect(server["args"] as? [String] == ["--mcp", "--repl-only", socket])
        }

        let outdatedTOML = Data("""
        [mcp_servers.cra]
        command = '/Old/Cra.app/Contents/MacOS/Cra'
        args = [
          "--mcp",
          '/old.sock',
          "--repl-only",
        ]
        startup_timeout_sec = 20
        """.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: outdatedTOML, format: .codexTOML) == .outdated)
        let updatedTOML = try MCPAgentSetup.adding(cra, to: outdatedTOML, format: .codexTOML)
        #expect(MCPAgentSetup.state(of: cra, in: updatedTOML, format: .codexTOML) == .current)
        #expect(String(decoding: updatedTOML, as: UTF8.self) == """
        [mcp_servers.cra]
        command = "\(cra.command)"
        args = ["--mcp", "--repl-only", "\(socket)"]
        startup_timeout_sec = 20

        """)

        let malformedJSON = Data("""
        {"mcpServers": {"cra": {"command": "\(cra.command)", "args": ["--mcp", "--repl-only", "--unknown", "\(socket)"]}}}
        """.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: malformedJSON, format: cursor) == .outdated)
        let repairedJSON = try MCPAgentSetup.adding(cra, to: malformedJSON, format: cursor)
        let repairedServer = try #require((try json(repairedJSON)["mcpServers"] as? [String: Any])?["cra"] as? [String: Any])
        #expect(repairedServer["args"] as? [String] == cra.args)

        let duplicateFlagTOML = Data("""
        [mcp_servers.cra]
        command = "\(cra.command)"
        args = ["--mcp", "--repl-only", "--repl-only", "\(socket)"]
        """.utf8)
        #expect(MCPAgentSetup.state(of: cra, in: duplicateFlagTOML, format: .codexTOML) == .outdated)

        let replEntry = MCPServerEntry(name: "cra", command: cra.command, args: ["--mcp", "--repl-only", socket])
        let plainFile = try MCPAgentSetup.adding(cra, to: nil, format: cursor)
        #expect(MCPAgentSetup.state(of: replEntry, in: plainFile, format: cursor) == .outdated)
        let upgraded = try MCPAgentSetup.adding(replEntry, to: plainFile, format: cursor)
        let upgradedServer = try #require((try json(upgraded)["mcpServers"] as? [String: Any])?["cra"] as? [String: Any])
        #expect(upgradedServer["args"] as? [String] == ["--mcp", "--repl-only", socket])
    }
}
