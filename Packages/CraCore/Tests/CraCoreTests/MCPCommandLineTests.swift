import CraCore
import Foundation
import Testing

/// `Cra --cli`, the agent tools from a shell (asked on X: a company that allows CLIs but not MCP servers).
struct MCPCommandLineTests {
    private func call(_ words: [String]) throws -> [String: Any] {
        guard case .success(.call(_, let json)) = MCPCommandLine.parse(words) else { throw MCPCommandLine.Failure(message: "not a call") }
        return try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func failure(_ words: [String]) -> String? {
        guard case .failure(let failure) = MCPCommandLine.parse(words) else { return nil }
        return failure.message
    }

    @Test func wordsBecomeTypedArguments() throws {
        let open = try call(["tab_open", "url=https://example.com/?a=b=c", "select=true", "windowless=no"])
        #expect(open["url"] as? String == "https://example.com/?a=b=c")
        #expect(open["select"] as? Bool == true)
        #expect(open["windowless"] as? Bool == false)
        let read = try call(["page_read", "tabId=ABC", "offset=200"])
        #expect(read["offset"] as? Int == 200)
        let scopedRead = try call(["page_read", "tabId=ABC", "selector=article[data-id=\"1\"]", "offset=40"])
        #expect(scopedRead["selector"] as? String == "article[data-id=\"1\"]")
        #expect(scopedRead["offset"] as? Int == 40)
        let click = try call(["page_click", "tabId=ABC", "x=10.5", "y=20"])
        #expect(click["x"] as? Double == 10.5)
        let upload = try call(["page_upload", "tabId=ABC", "ref=r1", "paths=/tmp/a.png,/tmp/b.png"])
        #expect(upload["paths"] as? [String] == ["/tmp/a.png", "/tmp/b.png"])
        let uploadJSON = try call(["page_upload", "tabId=ABC", "ref=r1", "paths=[\"/tmp/a,b.png\"]"])
        #expect(uploadJSON["paths"] as? [String] == ["/tmp/a,b.png"])
        #expect(try call(["tabs_list"]).isEmpty)
    }

    @Test func oneJSONObjectIsTheArguments() throws {
        let search = try call(["tabs_search", #"{"query": "mail", "limit": 5}"#])
        #expect(search["query"] as? String == "mail")
        #expect(search["limit"] as? Int == 5)
        #expect(failure(["tabs_search", "{not json"]) == "The arguments aren't a JSON object.")

        // Leading/trailing ASCII JSON whitespace (space, tab, LF, CR, CRLF) parses cleanly.
        for padded in [
            "  {\"query\": \"mail\", \"limit\": 5}  ",
            "\t{\"query\": \"mail\", \"limit\": 5}\t",
            "\n\t{\n  \"query\": \"mail\",\n  \"limit\": 5\n}\n",
            "\r\n{\"query\": \"mail\", \"limit\": 5}\r\n",
            "\r{\"query\": \"mail\", \"limit\": 5}\r",
            "  {\"query\": \"a=b\", \"limit\": 5}  ",
        ] {
            let parsed = try call(["tabs_search", padded])
            #expect(parsed["limit"] as? Int == 5)
        }
        #expect(failure(["tabs_search", "  {not json"]) == "The arguments aren't a JSON object.")
        #expect(failure(["tabs_search", "\r\n\t{not json\r\n"]) == "The arguments aren't a JSON object.")

        // Whitespace-only, padded name=value, and non-JSON leading whitespace stay on the name=value branch.
        #expect(failure(["tabs_search", "   \t\r\n  "])?.hasPrefix("   \t\r\n  : arguments are name=value.") == true)
        #expect(failure(["tabs_search", "  query=mail"])?.hasPrefix("tabs_search has no argument   query.") == true)
        #expect(failure(["tabs_search", "\u{00A0}{\"query\": \"mail\"}"])?.hasPrefix("\u{00A0}{\"query\": \"mail\"}: arguments are name=value.") == true)
        #expect(failure(["tabs_search", "\u{3000}{\"query\": \"mail\"}"])?.hasPrefix("\u{3000}{\"query\": \"mail\"}: arguments are name=value.") == true)
        #expect(failure(["tabs_search", "\u{000B}{\"query\": \"mail\"}"])?.hasPrefix("\u{000B}{\"query\": \"mail\"}: arguments are name=value.") == true)
        #expect(failure(["tabs_search", "\u{000C}{\"query\": \"mail\"}"])?.hasPrefix("\u{000C}{\"query\": \"mail\"}: arguments are name=value.") == true)
    }

    @Test func mistakesAreCaughtBeforeConnecting() {
        #expect(failure(["tab_opne"]) == "Cra has no tool tab_opne. Did you mean tab_open? `cra tools` lists them.")
        #expect(failure(["frobnicate"]) == "Cra has no tool frobnicate. `cra tools` lists them.")
        #expect(failure(["page_read"])?.hasPrefix("page_read needs tabId.") == true)
        #expect(failure(["page_read", "tab=1"])?.hasPrefix("page_read has no argument tab. Did you mean tabId?") == true)
        #expect(failure(["page_read", "zzzzzz=1"])?.hasPrefix("page_read has no argument zzzzzz.\n") == true)
        #expect(failure(["page_read", "tabId=1", "offset=lots"]) == "offset must be a whole number: lots")
        #expect(failure(["tab_open", "url=https://a", "select=maybe"]) == "select must be true or false: maybe")
        #expect(failure(["page_read", "tabId"])?.hasPrefix("tabId: arguments are name=value.") == true)
    }

    @Test func helpAndTools() {
        #expect(MCPCommandLine.parse([]) == .success(.help))
        #expect(MCPCommandLine.parse(["--help"]) == .success(.help))
        #expect(MCPCommandLine.parse(["tools"]) == .success(.tools()))
        #expect(MCPCommandLine.parse(["tools", "--schema"]) == .success(.tools(schema: true)))
        #expect(MCPCommandLine.parse(["help", "page_read"]) == .success(.usage("page_read")))
        let usage = MCPCommandLine.usage("page_read")
        #expect(usage.hasPrefix("cra page_read\n"))
        // Required arguments first.
        #expect(usage.components(separatedBy: "\n").filter { $0.hasPrefix("  ") && $0.contains("=<") }.first == "  tabId=<string> (required)")
        #expect(usage.contains("  selector=<string>"))
        #expect(MCPCommandLine.usage("page_wait").contains("state=<string: visible|hidden|attached|detached|actionable>"))
        #expect(MCPCommandLine.requests(for: .help).isEmpty)
    }

    @Test func oneSessionPerCommand() throws {
        let lines = MCPCommandLine.requests(for: .call("page_read", arguments: #"{"tabId":"ABC"}"#))
        let messages = try lines.map { try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        #expect(messages.map { $0["method"] as? String } == ["initialize", "notifications/initialized", "tools/call"])
        let client = (messages[0]["params"] as? [String: Any])?["clientInfo"] as? [String: Any]
        #expect(client?["name"] as? String == "Cra CLI")
        #expect(messages[1]["id"] == nil)
        #expect(messages[2]["id"] as? Int == 2)
        let params = messages[2]["params"] as? [String: Any]
        #expect(params?["name"] as? String == "page_read")
        #expect((params?["arguments"] as? [String: Any])?["tabId"] as? String == "ABC")
        #expect(lines.allSatisfy { !$0.contains(10) })
        let list = try #require(JSONSerialization.jsonObject(with: MCPCommandLine.requests(for: .tools())[2]) as? [String: Any])
        #expect(list["method"] as? String == "tools/list")
    }

    @Test func theAnswerIsTheSecondRequestsOrAnyError() {
        #expect(!MCPCommandLine.isAnswer(Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8)))
        #expect(MCPCommandLine.isAnswer(Data(#"{"jsonrpc":"2.0","id":2,"result":{}}"#.utf8)))
        // Cra full: the initialize itself is refused.
        #expect(MCPCommandLine.isAnswer(Data(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32001,"message":"full"}}"#.utf8)))
        #expect(MCPCommandLine.isAnswer(Data(#"{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"x"}}"#.utf8)))
    }

    @Test func repliesPrintAsTextAndImages() {
        let ok = Data(#"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"{\"tabId\":\"T\"}"}],"isError":false}}"#.utf8)
        let printed = MCPCommandLine.output(for: ok, command: .call("tab_open", arguments: "{}"))
        #expect(printed.outputs == [.text(#"{"tabId":"T"}"#)])
        #expect(!printed.failed)

        // Waiting for the user's Allow is a failure the agent can read and retry.
        let asking = Data(#"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"Cra is asking the user to allow Cra CLI."}],"isError":true}}"#.utf8)
        #expect(MCPCommandLine.output(for: asking, command: .call("tabs_list", arguments: "{}")).failed)

        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let shot = Data(#"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"image","mimeType":"image/png","data":"\#(png.base64EncodedString())"},{"type":"text","text":"{\"width\":1}"}]}}"#.utf8)
        #expect(MCPCommandLine.output(for: shot, command: .call("page_screenshot", arguments: "{}")).outputs
                == [.image(png, fileExtension: "png"), .text(#"{"width":1}"#)])

        let refused = Data(#"{"jsonrpc":"2.0","id":2,"error":{"code":-32602,"message":"tabId must be a UUID."}}"#.utf8)
        let error = MCPCommandLine.output(for: refused, command: .call("page_read", arguments: "{}"))
        #expect(error.outputs == [.text("tabId must be a UUID.")] && error.failed)

        let tools = Data(#"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"tabs_list","description":"List tabs. More detail."}]}}"#.utf8)
        #expect(MCPCommandLine.output(for: tools, command: .tools()).outputs == [.text("tabs_list\n    List tabs.")])
    }

    @Test func approvalsSkipTheShellToTheAgent() {
        for shell in ["/bin/zsh", "/bin/bash", "/bin/sh", "/usr/bin/env", "/bin/dash", "/usr/bin/login"] {
            #expect(MCPCommandLine.isShell(shell))
        }
        for agent in ["/Users/me/.local/bin/claude", "/opt/homebrew/bin/node", "/Applications/Cursor.app/Contents/MacOS/Cursor",
                      "/Applications/Some.app/Contents/MacOS/zsh", "/Users/me/bin/zsh", "/tmp/x/bash",
                      // Homebrew's folders are the user's to write.
                      "/opt/homebrew/bin/fish", "/usr/local/bin/bash", "/usr/local/bin/login"] {
            #expect(!MCPCommandLine.isShell(agent))
        }
    }

    // MARK: What Ardia's `ardia` command does that `cra` lacked (6 Dec 2026)

    @Test func optionsBeforeTheTool() throws {
        let plain = try MCPCommandLine.invocation(["tabs_list"], environment: [:]).get()
        #expect(plain.command == .call("tabs_list", arguments: "{}") && !plain.json && plain.session == "")
        let both = try MCPCommandLine.invocation(["--json", "--session", "research", "page_read", "tabId=A"], environment: [:]).get()
        #expect(both.json && both.session == "research")
        #expect(both.command == .call("page_read", arguments: #"{"tabId":"A"}"#))
        #expect(try MCPCommandLine.invocation(["--session=two", "tools"], environment: [:]).get().session == "two")
        // CRA_SESSION names it for every command of a shell; the flag wins.
        #expect(try MCPCommandLine.invocation(["tools"], environment: ["CRA_SESSION": "env"]).get().session == "env")
        #expect(try MCPCommandLine.invocation(["--session", "flag", "tools"], environment: ["CRA_SESSION": "env"]).get().session == "flag")
        guard case .failure(let bad) = MCPCommandLine.invocation(["--session", "../x", "tools"], environment: [:]) else { Issue.record("accepted"); return }
        #expect(bad.message.hasPrefix("A session name is letters, digits"))
        guard case .failure(let missing) = MCPCommandLine.invocation(["--session"], environment: [:]) else { Issue.record("accepted"); return }
        #expect(missing.message.hasPrefix("--session needs a name"))
        // An option after the tool is the tool's argument, as before.
        guard case .failure(let late) = MCPCommandLine.invocation(["tabs_list", "--json"], environment: [:]) else { Issue.record("accepted"); return }
        #expect(late.message.hasPrefix("--json: arguments are name=value."))
        #expect(try MCPCommandLine.invocation(["skill"], environment: [:]).get().command == .skill)
        #expect(try MCPCommandLine.invocation(["install"], environment: [:]).get().command == .install)
    }

    @Test func everyCommandNamesItsSession() throws {
        let lines = MCPCommandLine.requests(for: .call("tabs_list", arguments: "{}"), session: "research")
        let initialize = try #require(JSONSerialization.jsonObject(with: lines[0]) as? [String: Any])
        let meta = (initialize["params"] as? [String: Any])?["_meta"] as? [String: Any]
        #expect(meta?["craSession"] as? String == "research")
        // The default session is the agent's own: an empty name, which the server keys on who runs the command.
        let plain = try #require(JSONSerialization.jsonObject(with: MCPCommandLine.requests(for: .tools())[0]) as? [String: Any])
        #expect(((plain["params"] as? [String: Any])?["_meta"] as? [String: Any])?["craSession"] as? String == "")
        #expect(MCPCommandLine.requests(for: .skill).isEmpty && MCPCommandLine.requests(for: .install).isEmpty)
    }

    @Test func exitStatusesTellCraOffFromAFailedTool() {
        #expect(MCPCommandLine.Exit.ok.rawValue == 0)
        #expect(MCPCommandLine.Exit.failed.rawValue == 1)
        #expect(MCPCommandLine.Exit.usage.rawValue == 2)
        #expect(MCPCommandLine.Exit.unreachable.rawValue == 3)
    }

    @Test func jsonOutput() throws {
        func object(_ text: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
        let ok = try object(MCPCommandLine.json(printed: [.text(#"{"tabId":"T"}"#)], exit: .ok))
        #expect(ok["ok"] as? Bool == true && (ok["result"] as? [String: Any])?["tabId"] as? String == "T" && ok["images"] == nil)
        let shot = try object(MCPCommandLine.json(printed: [.file("/tmp/cra-1.png"), .text(#"{"width":1}"#)], exit: .ok))
        #expect(shot["images"] as? [String] == ["/tmp/cra-1.png"] && (shot["result"] as? [String: Any])?["width"] as? Int == 1)
        let words = try object(MCPCommandLine.json(printed: [.text("plain words")], exit: .ok))
        #expect(words["result"] as? String == "plain words")
        let failed = try object(MCPCommandLine.json(printed: [.text("tabId must be a UUID.")], exit: .failed))
        #expect(failed["ok"] as? Bool == false && failed["code"] as? String == "failed" && failed["error"] as? String == "tabId must be a UUID.")
        let off = try object(MCPCommandLine.json(printed: [.text(MCPCommandLine.unreachable)], exit: .unreachable))
        #expect(off["code"] as? String == "unreachable")
        #expect(try object(MCPCommandLine.json(printed: [.text("x")], exit: .usage))["code"] as? String == "usage")
    }

    @Test func theSkillTeachesWhatTheCommandDoes() throws {
        let skill = MCPCommandLine.skill(command: "cra")
        #expect(skill.hasPrefix("---\nname: cra\n"))
        #expect(skill.contains(MCPCommandLineInstall.skillMarker))
        #expect(MCPCommandLine.skill(command: "cra-dev").hasPrefix("---\nname: cra-dev\n"))
        #expect(!MCPCommandLine.skill(command: "cra-dev").contains("\ncra "))
        // Compact single-page skill (~3.5-4.0 KB, abb69bc6): covers high-frequency gaps without topic splitting.
        #expect(skill.utf8.count <= 4096)
        #expect(skill.contains("blocker") && skill.contains("permission") && skill.contains("bubble") && skill.contains("external_app"))
        #expect(skill.contains("`cra doctor --mcp`"))
        #expect(skill.contains("`cra-dev doctor --mcp`") == false && MCPCommandLine.skill(command: "cra-dev").contains("`cra-dev doctor --mcp`"))
        #expect(skill.contains("`page_mock`") && skill.contains("Let agents run JavaScript in pages"))
        #expect(skill.contains("viewport=true") && skill.contains("compact=true") && skill.contains("maxElements") && skill.contains("rootRef"))
        #expect(skill.contains("`browser_repl`") && skill.contains("cra.page_screenshot") && !skill.contains("cra.display"))
        #expect(skill.contains("--compact") && skill.contains("CRA_COMPACT") && skill.contains("tabs_search"))
        #expect(skill.contains("`browser_headers`") && skill.contains("`tab_handoff`"))
        // Help stays in sync with supported argument types, -h/--help, compact tools, session notes and full setting names.
        #expect(MCPCommandLine.help.contains("comma-separated lists") && MCPCommandLine.help.contains("JSON objects"))
        #expect(MCPCommandLine.help.contains("-h, --help"))
        #expect(MCPCommandLine.help.contains("Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra"))
        #expect(MCPCommandLine.help.contains("--compact") && MCPCommandLine.help.contains("CRA_COMPACT") && MCPCommandLine.help.contains("tabs_search"))
        #expect(MCPCommandLine.help.contains("browser_headers") && MCPCommandLine.help.contains("tab_handoff"))
        // Every example in it runs: its tool exists and its arguments parse (Ardia tests its skill's examples the same way).
        let examples = MCPCommandLine.examples(in: skill, command: "cra")
        #expect(examples.count >= 8)
        for words in examples {
            let words = words.map { $0.replacingOccurrences(of: "<id>", with: "8D4C0A4E-2B1F-4E43-9E1E-0A9C1C3B2A11") }
            guard case .success = MCPCommandLine.invocation(words, environment: [:]) else {
                Issue.record("doesn't parse: cra \(words.joined(separator: " "))"); continue
            }
        }
    }

    @Test func installWritesACommandThatRunsThisCra() {
        let script = MCPCommandLineInstall.script(executable: "/Applications/Cra.app/Contents/MacOS/Cra")
        #expect(script.hasPrefix("#!/bin/sh\n"))
        #expect(script.contains("exec '/Applications/Cra.app/Contents/MacOS/Cra' --cli \"$@\"\n"))
        #expect(MCPCommandLineInstall.script(executable: "/Users/o'neil/Cra.app/Contents/MacOS/Cra").contains(#"exec '/Users/o'\''neil/Cra.app/Contents/MacOS/Cra'"#))
        let exe = "/Applications/Cra.app/Contents/MacOS/Cra"
        #expect(MCPCommandLineInstall.scriptState(nil, executable: exe) == .absent)
        #expect(MCPCommandLineInstall.scriptState(Data(script.utf8), executable: exe) == .current)
        #expect(MCPCommandLineInstall.scriptState(Data(MCPCommandLineInstall.script(executable: "/Volumes/Cra/Cra.app/Contents/MacOS/Cra").utf8), executable: exe) == .outdated)
        // Someone else's cra stays.
        #expect(MCPCommandLineInstall.scriptState(Data("#!/bin/sh\necho mine\n".utf8), executable: exe) == .unreadable)
        #expect(MCPCommandLineInstall.commandName(bundleIdentifier: "dk.kildahl.cra") == "cra")
        #expect(MCPCommandLineInstall.commandName(bundleIdentifier: "dk.kildahl.cra.dev") == "cra-dev")
    }

    @Test func theSkillGoesWhereEachAgentLooks() {
        let folders = MCPCommandLineInstall.skillFolders(command: "cra") { [".claude", ".cursor"].contains($0) }
        #expect(folders.map(\.path) == [".claude/skills/cra", ".cursor/skills/cra"])
        #expect(folders.map(\.agent) == ["Claude Code", "Cursor"])
        // Codex reads ~/.agents/skills, as other agents of the open skills format do.
        #expect(MCPCommandLineInstall.skillFolders(command: "cra") { [".codex", ".agents"].contains($0) }.map(\.path) == [".agents/skills/cra"])
        // No agent found: the shared folder.
        #expect(MCPCommandLineInstall.skillFolders(command: "cra-dev") { _ in false }.map(\.path) == [".agents/skills/cra-dev"])
        let skill = MCPCommandLine.skill(command: "cra")
        #expect(MCPCommandLineInstall.skillState(nil, skill: skill) == .absent)
        #expect(MCPCommandLineInstall.skillState(Data(skill.utf8), skill: skill) == .current)
        #expect(MCPCommandLineInstall.skillState(Data((skill + "older").utf8), skill: skill) == .outdated)
        #expect(MCPCommandLineInstall.skillState(Data("---\nname: cra\n---\nmine".utf8), skill: skill) == .unreadable)
    }

    @Test func thePillNamesTheAgentThatRunsTheCommand() {
        typealias P = MCPCommandLine.Process
        // Claude Code's binary is a version number; argv[0] says claude.
        #expect(MCPCommandLine.agentName([P(path: "/bin/zsh", arguments: ["/bin/zsh", "-c", "cra tabs_list"]),
                                          P(path: "/Users/me/.local/share/claude/versions/2.1.30", arguments: ["claude"])]) == "Claude Code")
        #expect(MCPCommandLine.agentName([P(path: "/opt/homebrew/bin/codex", arguments: ["codex"])]) == "Codex")
        // A script an interpreter runs: its file or its package.
        #expect(MCPCommandLine.agentName([P(path: "/opt/homebrew/Cellar/node/25.1.0/bin/node",
                                            arguments: ["node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js"])]) == "Gemini CLI")
        #expect(MCPCommandLine.agentName([P(path: "/usr/bin/python3", arguments: ["python3", "-m", "aider"])]) == "Aider")
        #expect(MCPCommandLine.agentName([P(path: "/Users/me/.local/bin/python3.12", arguments: ["python3.12", "/Users/me/.local/bin/aider"])]) == "Aider")
        #expect(MCPCommandLine.agentName([P(path: "/Users/me/.local/bin/cursor-agent", arguments: ["cursor-agent"])]) == "Cursor Agent")
        // The nearest agent wins; a terminal alone names none (the pill then says Cra CLI).
        #expect(MCPCommandLine.agentName([P(path: "/Users/me/bin/codex", arguments: ["codex"]),
                                          P(path: "/Users/me/.local/share/claude/versions/2.1.30", arguments: ["claude"])]) == "Codex")
        #expect(MCPCommandLine.agentName([P(path: "/usr/bin/login", arguments: ["login", "-pf", "me"]),
                                          P(path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", arguments: ["Terminal"])]) == nil)
        #expect(MCPCommandLine.pillName(agent: "Claude Code") == "Claude Code" && MCPCommandLine.pillName(agent: nil) == "Cra CLI")
    }

    // MARK: Holes found by probing a live Cra (6 Dec 2026, night)

    @Test func pageTextCantDriveTheTerminal() {
        // A page's alert("boom \x1b[2J") came back raw in an error message, and titles carried U+009B (CSI).
        #expect(MCPCommandLine.printable("A JavaScript alert is open (\"boom \u{1B}[2J\")") == #"A JavaScript alert is open ("boom \u001b[2J")"#)
        #expect(MCPCommandLine.printable("evil\u{9B}31m \u{7F}x\u{07}") == #"evil\u009b31m \u007fx\u0007"#)
        // Line breaks, tabs and any other text stay.
        #expect(MCPCommandLine.printable("a\nb\tc é 中 🙂 \u{202E}") == "a\nb\tc é 中 🙂 \u{202E}")
        // JSON output too: JSONSerialization leaves U+007F–U+009F raw.
        let json = MCPCommandLine.json(printed: [.text("{\"title\":\"x\u{9B}31m\u{7F}\"}")], exit: .ok)
        #expect(!json.unicodeScalars.contains { (0x7F...0x9F).contains($0.value) })
        #expect(json.contains(#"x\u009b31m\u007f"#))
        let decoded = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        #expect((decoded?["result"] as? [String: Any])?["title"] as? String == "x\u{9B}31m\u{7F}")
    }

    @Test func argumentsFromStdin() throws {
        let read = try MCPCommandLine.invocation(["page_fill", "-"], environment: [:], stdin: { #"{"tabId": "A", "text": "a long\nletter"}"# }).get()
        guard case .call("page_fill", let json) = read.command else { Issue.record("not a call"); return }
        #expect(json.contains(#""text":"a long\nletter""#))
        guard case .failure(let empty) = MCPCommandLine.invocation(["page_read", "-"], environment: [:], stdin: { "" }) else { Issue.record("accepted"); return }
        #expect(empty.message.hasPrefix("No arguments on stdin."))
        guard case .failure(let none) = MCPCommandLine.invocation(["page_read", "-"], environment: [:], stdin: { nil }) else { Issue.record("accepted"); return }
        #expect(none.message.hasPrefix("No arguments on stdin."))

        // Distinct StdinInput outcomes: empty, whitespace-only, invalid UTF-8, size overflow, and read error.
        #expect(MCPCommandLine.StdinInput.decode(Data(), limit: 4) == .empty)
        #expect(MCPCommandLine.StdinInput.decode(Data("1234".utf8), limit: 4) == .text("1234"))
        #expect(MCPCommandLine.StdinInput.decode(Data("12345".utf8), limit: 4) == .tooLarge)
        #expect(MCPCommandLine.StdinInput.decode(Data([0xFF, 0xFE]), limit: 4) == .invalidUTF8)
        // Size limit is checked before UTF-8 decoding.
        #expect(MCPCommandLine.StdinInput.decode(Data(repeating: 0xFF, count: 5), limit: 4) == .tooLarge)

        func inputFailure(_ words: [String], _ input: MCPCommandLine.StdinInput) -> MCPCommandLine.Failure? {
            guard case .failure(let failure) = MCPCommandLine.invocation(words, environment: [:], stdinInput: { input }) else { return nil }
            return failure
        }
        #expect(inputFailure(["page_read", "-"], .empty)?.message.hasPrefix("No arguments on stdin.") == true)
        #expect(inputFailure(["page_read", "-"], .text("  \t\r\n  "))?.message.hasPrefix("No arguments on stdin.") == true)
        #expect(inputFailure(["page_read", "-"], .tooLarge)?.message.hasPrefix("The arguments are over 1 MB") == true)
        #expect(inputFailure(["page_read", "-"], .invalidUTF8)?.message == "The arguments on stdin aren't valid UTF-8.")
        let readErr = inputFailure(["page_read", "-"], .readError(EBADF))
        #expect(readErr?.message.hasPrefix("Couldn't read arguments from stdin (") == true)
        let jsonTooLarge = inputFailure(["--json", "page_read", "-"], .tooLarge)
        #expect(jsonTooLarge?.json == true && jsonTooLarge?.message.hasPrefix("The arguments are over 1 MB") == true)
        let jsonBadUTF8 = inputFailure(["--json", "page_read", "-"], .invalidUTF8)
        #expect(jsonBadUTF8?.json == true && jsonBadUTF8?.message == "The arguments on stdin aren't valid UTF-8.")

        // Stdin closure is never invoked when `-` is absent.
        var stdinCalled = false
        let nonStdin = try MCPCommandLine.invocation(["tabs_list"], environment: [:], stdinInput: { stdinCalled = true; return .empty }).get()
        #expect(nonStdin.command == .call("tabs_list", arguments: "{}") && !stdinCalled)
    }

    @Test func argumentsOverOneMegabyteAreRefusedBeforeSending() {
        // Cra ends a connection at a line over MCPProtocol.messageLimit; the command says so before anything runs.
        let big = String(repeating: "a", count: MCPProtocol.messageLimit)
        #expect(failure(["page_fill", "tabId=A", "text=" + big])?.hasPrefix("The arguments are over 1 MB") == true)
        guard case .failure(let piped) = MCPCommandLine.invocation(["page_fill", "-"], environment: [:], stdin: { #"{"tabId": "A", "text": "\#(big)"}"# })
        else { Issue.record("accepted"); return }
        #expect(piped.message.hasPrefix("The arguments are over 1 MB"))
        #expect(failure(["page_fill", "tabId=A", "text=" + String(repeating: "a", count: 500_000)]) == nil)
    }

    @Test func anArgumentGivenTwiceIsAMistake() {
        #expect(failure(["page_read", "tabId=A", "tabId=B"]) == "tabId is given twice.")
    }

    @Test func versionTimeoutAndWaiting() throws {
        #expect(try MCPCommandLine.invocation(["--version"], environment: [:]).get().command == .version)
        let plain = try MCPCommandLine.invocation(["tabs_list"], environment: [:]).get()
        #expect(plain.timeout == MCPCommandLine.defaultTimeout && plain.waitsForApproval)
        let set = try MCPCommandLine.invocation(["--timeout", "5", "--no-wait", "tabs_list"], environment: [:]).get()
        #expect(set.timeout == 5 && !set.waitsForApproval)
        for bad in ["0", "-1", "lots", "3601"] {
            guard case .failure(let failure) = MCPCommandLine.invocation(["--timeout", bad, "tabs_list"], environment: [:]) else { Issue.record("accepted \(bad)"); continue }
            #expect(failure.message.hasPrefix("--timeout is seconds"))
        }
        // The default outlasts the longest call Cra itself allows (page_batch).
        #expect(MCPCommandLine.defaultTimeout > MCPProtocol.responseTimeout(Data(#"{"method":"tools/call","params":{"name":"page_batch"}}"#.utf8)))
    }

    @Test func waitingForTheUsersAllowIsTold() {
        let asking = MCPProtocol.askingMessage("Cra CLI")
        #expect(asking.hasPrefix("Cra is asking the user to allow Cra CLI."))
        // cra waits on the answer's mark, not its words: a page's error can say anything.
        func line(_ result: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 2, "result": result])) ?? Data()
        }
        #expect(MCPProtocol.isAsking(reply: line(MCPProtocol.asking("Cra CLI"))))
        #expect(!MCPProtocol.isAsking(reply: line(MCPProtocol.content(asking, failed: true))))
        #expect(!MCPProtocol.isAsking(reply: line(MCPProtocol.content("The user didn't allow Cra CLI to use Cra.", failed: true))))
    }

    @Test func toolsAsJSON() throws {
        let line = Data(#"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"tabs_list","description":"List tabs. More detail.","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true,"destructiveHint":false,"openWorldHint":false}}]}}"#.utf8)
        let printed = MCPCommandLine.output(for: line, command: .tools(), json: true).outputs
        guard case .text(let text) = printed.first else { Issue.record("no text"); return }
        let tools = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: String]])
        #expect(tools == [["name": "tabs_list", "description": "List tabs. More detail."]])
    }

    @Test func toolsWithSchemaPreservesFullLiveMetadata() throws {
        let inv = try MCPCommandLine.invocation(["tools", "--schema"], environment: [:]).get()
        #expect(inv.command == .tools(schema: true) && !inv.json)
        let jsonInv = try MCPCommandLine.invocation(["--json", "tools", "--schema"], environment: [:]).get()
        #expect(jsonInv.command == .tools(schema: true) && jsonInv.json)
        let compactInv = try MCPCommandLine.invocation(["tools", "--schema"], environment: ["CRA_COMPACT": "1"]).get()
        #expect(compactInv.command == .tools(schema: true) && compactInv.compact)
        for bad in [["tools", "extra"], ["tools", "--full"], ["tools", "--schema", "--schema"], ["--schema", "tools"]] {
            if case .success = MCPCommandLine.invocation(bad, environment: [:]) {
                Issue.record("expected usage failure for \(bad)")
            }
        }
        if case .failure(let failure) = MCPCommandLine.invocation(["--json", "tools", "--full"], environment: [:]) {
            #expect(failure.json && failure.message == "Usage: cra tools [--schema]")
        } else {
            Issue.record("expected --json failure for cra --json tools --full")
        }
        #expect(MCPCommandLine.usage("tools").contains("--schema"))
        #expect(MCPCommandLine.requests(for: .tools(schema: true)) == MCPCommandLine.requests(for: .tools()))

        let line = Data(#"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"tabs_list","description":"List tabs.\u001b[2J\u009b31m\u007f More.","inputSchema":{"type":"object","properties":{"limit":{"type":"integer","minimum":1}},"additionalProperties":false},"annotations":{"readOnlyHint":true,"destructiveHint":false,"openWorldHint":false},"outputSchema":{"type":"object"}},{"description":"missing name ignored"}]}}"#.utf8)

        let textOut = MCPCommandLine.output(for: line, command: .tools(schema: true), json: false, compact: true)
        #expect(!textOut.failed)
        guard case .text(let prettyText) = textOut.outputs.first else { Issue.record("no text"); return }
        #expect(prettyText.contains("\n"))
        let prettyTools = try #require(JSONSerialization.jsonObject(with: Data(prettyText.utf8)) as? [[String: Any]])
        #expect(prettyTools.count == 1)
        #expect(prettyTools[0]["name"] as? String == "tabs_list")
        #expect(((prettyTools[0]["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["limit"] != nil)
        #expect((prettyTools[0]["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true)
        #expect((prettyTools[0]["outputSchema"] as? [String: Any])?["type"] as? String == "object")
        let safePretty = MCPCommandLine.printable(prettyText)
        #expect(!safePretty.contains("\u{1B}") && !safePretty.unicodeScalars.contains { (0x7F...0x9F).contains($0.value) })
        #expect(safePretty.contains(#"\u009b"#) && safePretty.contains(#"\u007f"#))

        let jsonOut = MCPCommandLine.output(for: line, command: .tools(schema: true), json: true)
        #expect(!jsonOut.failed)
        guard case .text(let compactText) = jsonOut.outputs.first else { Issue.record("no text"); return }
        let envelope = MCPCommandLine.json(printed: [.text(compactText)], exit: .ok, command: .tools(schema: true))
        #expect(!envelope.unicodeScalars.contains { (0x7F...0x9F).contains($0.value) })
        #expect(envelope.contains(#"\u009b"#) && envelope.contains(#"\u007f"#))
        let parsedEnvelope = try #require(JSONSerialization.jsonObject(with: Data(envelope.utf8)) as? [String: Any])
        #expect(parsedEnvelope["ok"] as? Bool == true)
        let resultTools = try #require(parsedEnvelope["result"] as? [[String: Any]])
        #expect(resultTools.count == 1)
        #expect((resultTools[0]["annotations"] as? [String: Any])?["destructiveHint"] as? Bool == false)
        #expect(((resultTools[0]["inputSchema"] as? [String: Any])?["additionalProperties"] as? Bool) == false)

        let emptyLine = Data(#"{"jsonrpc":"2.0","id":2,"result":{"tools":[]}}"#.utf8)
        let emptyOut = MCPCommandLine.output(for: emptyLine, command: .tools(schema: true), json: true)
        guard case .text(let emptyText) = emptyOut.outputs.first else { Issue.record("no text"); return }
        let emptyEnvelope = MCPCommandLine.json(printed: [.text(emptyText)], exit: .ok, command: .tools(schema: true))
        #expect(emptyEnvelope == #"{"ok":true,"result":[]}"#)
    }

    @Test func launchRefreshesOnlyWhatIsSafe() {
        let here = "/Applications/Cra.app/Contents/MacOS/Cra"
        let gone = Data(MCPCommandLineInstall.script(executable: "/Volumes/Old/Cra.app/Contents/MacOS/Cra").utf8)
        #expect(MCPCommandLineInstall.target(of: gone) == "/Volumes/Old/Cra.app/Contents/MacOS/Cra")
        #expect(MCPCommandLineInstall.target(of: Data("#!/bin/sh\necho mine\n".utf8)) == nil)
        // The Cra the command ran is gone (moved, renamed): this one takes over.
        #expect(MCPCommandLineInstall.repoints(gone, executable: here) { _ in false })
        // Another Cra still there (the installed one, while a build from a worktree runs) keeps its command.
        #expect(!MCPCommandLineInstall.repoints(gone, executable: here) { _ in true })
        // Never someone else's file, nor a missing one, nor one already right.
        #expect(!MCPCommandLineInstall.repoints(Data("#!/bin/sh\necho mine\n".utf8), executable: here) { _ in false })
        #expect(!MCPCommandLineInstall.repoints(nil, executable: here) { _ in false })
        #expect(!MCPCommandLineInstall.repoints(Data(MCPCommandLineInstall.script(executable: here).utf8), executable: here) { _ in false })
        // A test copy (CRA_DATA_DIR, -mcpEnabled) refreshes nothing unless it has a home of its own.
        #expect(!MCPCommandLineInstall.refreshesAtLaunch(testCopy: true, ownHome: false))
        #expect(MCPCommandLineInstall.refreshesAtLaunch(testCopy: true, ownHome: true))
        #expect(MCPCommandLineInstall.refreshesAtLaunch(testCopy: false, ownHome: false))
    }

    @Test func dragTargetRefArguments() throws {
        let byRefs = try call(["page_drag", "tabId=ABC", "ref=e-1", "targetRef=e-2"])
        #expect(byRefs["tabId"] as? String == "ABC")
        #expect(byRefs["ref"] as? String == "e-1")
        #expect(byRefs["targetRef"] as? String == "e-2")
        let mixed = try call(["page_drag", "tabId=ABC", "selector=#card", "targetRef=e-2"])
        #expect(mixed["selector"] as? String == "#card")
        #expect(mixed["targetRef"] as? String == "e-2")
        let legacySelector = try call(["page_drag", "tabId=ABC", "ref=e-1", "targetSelector=#drop"])
        #expect(legacySelector["targetSelector"] as? String == "#drop")
        let jsonForm = try call(["page_drag", #"{"tabId":"ABC","ref":"e-1","targetRef":"e-2"}"#])
        #expect(jsonForm["targetRef"] as? String == "e-2")
        let usage = MCPCommandLine.usage("page_drag")
        #expect(usage.contains("targetRef=<string>") && usage.contains("targetSelector=<string>"))
        #expect(failure(["page_drag", "tabId=ABC", "ref=e-1", "targetref=e-2"])?.contains("Did you mean targetRef?") == true)
    }

    @Test func pageSnapshotViewportArguments() throws {
        let enabled = try call(["page_snapshot", "tabId=ABC", "viewport=true", "interactive=true", "offset=2"])
        #expect(enabled["tabId"] as? String == "ABC")
        #expect(enabled["viewport"] as? Bool == true)
        #expect(enabled["interactive"] as? Bool == true)
        #expect(enabled["offset"] as? Int == 2)
        let disabled = try call(["page_snapshot", "tabId=ABC", "viewport=false"])
        #expect(disabled["viewport"] as? Bool == false)
        let jsonForm = try call(["page_snapshot", #"{"tabId":"ABC","viewport":true}"#])
        #expect(jsonForm["viewport"] as? Bool == true)
        let usage = MCPCommandLine.usage("page_snapshot")
        #expect(usage.contains("viewport=<boolean>"))
        #expect(failure(["page_snapshot", "tabId=ABC", "viewport=maybe"]) != nil)
    }

    @Test func doctorParsingAndUsage() throws {
        let plain = try MCPCommandLine.invocation(["doctor", "--mcp"], environment: [:]).get()
        #expect(plain.command == .doctorMCP && !plain.json)
        let asJSON = try MCPCommandLine.invocation(["--json", "doctor", "--mcp"], environment: [:]).get()
        #expect(asJSON.command == .doctorMCP && asJSON.json)
        #expect(MCPCommandLine.requests(for: .doctorMCP).isEmpty)
        #expect(MCPCommandLine.help.contains("cra doctor --mcp"))
        #expect(failure(["doctro"])?.contains("Did you mean doctor?") == true)
        for bad in [["doctor"], ["doctor", "--bad"], ["doctor", "--mcp", "extra"], ["doctor", "--json", "--mcp"]] {
            guard case .failure(let err) = MCPCommandLine.invocation(bad, environment: [:]) else {
                Issue.record("accepted \(bad)"); continue
            }
            #expect(err.message == "Usage: cra [--json] doctor --mcp")
        }
        guard case .failure(let badFlag) = MCPCommandLine.invocation(["--nope", "doctor", "--mcp"], environment: [:]) else {
            Issue.record("accepted --nope"); return
        }
        #expect(badFlag.message.hasPrefix("cra has no option --nope."))
    }

    @Test func doctorDiagnosesPassivePreflightStates() throws {
        typealias D = MCPCommandLine.Doctor

        let passedApp = D.diagnose(probe: .socketPresent, agentsOn: true, copies: .thisFolder)
        #expect(passedApp.status == "preflight_passed" && passedApp.exit == .ok)
        #expect(!passedApp.text().lowercased().contains("reachable"))
        let okEnvelope = try #require(JSONSerialization.jsonObject(
            with: Data(MCPCommandLine.json(printed: [.text(passedApp.json())], exit: passedApp.exit).utf8)) as? [String: Any])
        #expect(okEnvelope["ok"] as? Bool == true)
        let okResult = try #require(okEnvelope["result"] as? [String: Any])
        #expect(okResult["status"] as? String == "preflight_passed")
        #expect(okResult["passiveOnly"] as? Bool == true)
        #expect(okResult["reachable"] == nil)
        let notChecked = try #require(okResult["notChecked"] as? [String])
        #expect(Set(notChecked) == ["live_connection", "peer_identity", "authorization", "available_tools", "live_client_count"])

        let passedStandalone = D.diagnose(probe: .socketPresent)
        #expect(passedStandalone.status == "preflight_passed" && passedStandalone.exit == .ok)

        let disabled = D.diagnose(probe: .missing, agentsOn: false, copies: MCPAgentLaunch.Copies.none)
        #expect(disabled.status == "disabled" && disabled.exit == .unreachable)
        let disabledEnvelope = try #require(JSONSerialization.jsonObject(
            with: Data(MCPCommandLine.json(printed: [.text(disabled.errorMessage())], exit: disabled.exit).utf8)) as? [String: Any])
        #expect(disabledEnvelope["ok"] as? Bool == false && disabledEnvelope["code"] as? String == "unreachable")
        #expect((disabledEnvelope["error"] as? String)?.hasPrefix("disabled: ") == true)

        let disabledRunning = D.diagnose(probe: .missing, agentsOn: false, copies: .thisFolder)
        #expect(disabledRunning.status == "disabled" && disabledRunning.exit == .unreachable)

        let disabledStale = D.diagnose(probe: .socketPresent, agentsOn: false, copies: MCPAgentLaunch.Copies.none)
        #expect(disabledStale.status == "disabled" && disabledStale.exit == .unreachable)

        let notRunning = D.diagnose(probe: .missing, agentsOn: true, copies: MCPAgentLaunch.Copies.none)
        #expect(notRunning.status == "not_running" && notRunning.exit == .unreachable)
        #expect(notRunning.next.contains("launch Cra hidden"))

        let notRunningOther = D.diagnose(probe: .missing, agentsOn: true, copies: .otherFoldersOnly, noOpen: true)
        #expect(notRunningOther.status == "not_running" && notRunningOther.summary.contains("different data folder"))
        #expect(notRunningOther.next.contains("CRA_MCP_NO_OPEN=1"))

        let notRunningStale = D.diagnose(probe: .socketPresent, agentsOn: true, copies: MCPAgentLaunch.Copies.none)
        #expect(notRunningStale.status == "not_running" && notRunningStale.exit == .unreachable)
        #expect(notRunningStale.summary.contains("did not connect"))

        let noSocketRunning = D.diagnose(probe: .missing, agentsOn: true, copies: .thisFolder)
        #expect(noSocketRunning.status == "no_socket" && noSocketRunning.exit == .unreachable)

        let noSocketStandalone = D.diagnose(probe: .missing)
        #expect(noSocketStandalone.status == "no_socket" && noSocketStandalone.exit == .unreachable)

        let tooLong = D.diagnose(probe: .pathTooLong(bytes: 118, maxBytes: 103), agentsOn: true, copies: MCPAgentLaunch.Copies.none)
        #expect(tooLong.status == "path_too_long" && tooLong.exit == .unreachable && tooLong.summary.contains("118") && tooLong.summary.contains("103"))

        let denied = D.diagnose(probe: .permissionDenied("Permission denied accessing the MCP socket path."))
        #expect(denied.status == "permission_denied" && denied.exit == .unreachable)

        let badEndpoint = D.diagnose(probe: .invalidEndpoint("regular file"))
        #expect(badEndpoint.status == "invalid_endpoint" && badEndpoint.exit == .unreachable && badEndpoint.summary.contains("regular file"))

        let badParent = D.diagnose(probe: .invalidPath(ENOTDIR))
        #expect(badParent.status == "invalid_path" && badParent.exit == .unreachable && badParent.summary.contains("not a directory"))

        let badLoop = D.diagnose(probe: .invalidPath(ELOOP))
        #expect(badLoop.status == "invalid_path" && badLoop.summary.contains("symbolic links"))
    }

    /// `cra schema <tool>` prints what `cra help` leaves out: each argument's description, choices and limits.
    @Test func schemaPrintsEachToolsFullSchema() throws {
        #expect(MCPCommandLine.parse(["schema", "page_click"]) == .success(.schema("page_click")))
        #expect(MCPCommandLine.parse(["schema"]) == .failure(.init(message: "Usage: cra [--json] schema <tool>")))
        #expect(MCPCommandLine.parse(["schema", "page_clik"]) == .failure(.init(message: "Cra has no tool page_clik. Did you mean page_click? `cra tools` lists them.")))
        #expect(MCPCommandLine.requests(for: .schema("page_click")).isEmpty)
        for tool in MCPProtocol.tools {
            let name = try #require(tool["name"] as? String)
            let printed = try #require(JSONSerialization.jsonObject(with: Data(MCPCommandLine.schemaText(for: name).utf8)) as? [String: Any])
            #expect(printed["name"] as? String == name)
            #expect(printed["inputSchema"] is [String: Any])
        }
        let upload = try #require(JSONSerialization.jsonObject(with: Data(MCPCommandLine.schemaText(for: "page_upload", pretty: true).utf8)) as? [String: Any])
        let paths = try #require(((upload["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["paths"] as? [String: Any])
        #expect(paths["maxItems"] as? Int == 8 && !MCPCommandLine.usage("page_upload").contains("maxItems"))
        #expect(MCPCommandLine.skill(command: "cra").contains("`cra schema <tool>`"))
    }

    @Test @MainActor func keepOptionAndEnvParseAndPropagateInInitialize() throws {
        let inv = try MCPCommandLine.invocation(["--keep", "600", "tabs_list"], environment: [:]).get()
        #expect(inv.keep == 600)
        let eqInv = try MCPCommandLine.invocation(["--keep=0", "tabs_list"], environment: [:]).get()
        #expect(eqInv.keep == 0)
        let envInv = try MCPCommandLine.invocation(["tabs_list"], environment: ["CRA_SESSION_KEEP": "900"]).get()
        #expect(envInv.keep == 900)
        let overrideInv = try MCPCommandLine.invocation(["--keep", "120", "tabs_list"], environment: ["CRA_SESSION_KEEP": "900"]).get()
        #expect(overrideInv.keep == 120)

        #expect((try? MCPCommandLine.invocation(["--keep", "-1", "tabs_list"], environment: [:]).get()) == nil)
        #expect((try? MCPCommandLine.invocation(["--keep", "nan", "tabs_list"], environment: [:]).get()) == nil)
        #expect((try? MCPCommandLine.invocation(["tabs_list"], environment: ["CRA_SESSION_KEEP": "-5"]).get()) == nil)

        let reqs = MCPCommandLine.requests(for: .tools(), session: "work", keep: 300)
        let initObj = try #require(JSONSerialization.jsonObject(with: reqs[0]) as? [String: Any])
        let meta = try #require((initObj["params"] as? [String: Any])?["_meta"] as? [String: Any])
        #expect(meta["craSession"] as? String == "work" && meta["craSessionKeep"] as? Double == 300)
        #expect(MCPCommandLine.skill(command: "cra").contains("--keep S"))
        #expect(MCPCommandLine.skill(command: "cra").contains("cra sessions"))
    }

    @Test @MainActor func sessionControlCommandsParseAndDispatchOverPrivateControl() throws {
        let s1 = try MCPCommandLine.invocation(["sessions"], environment: [:]).get()
        #expect(s1.command == .sessions)
        let s2 = try MCPCommandLine.invocation(["--json", "sessions"], environment: [:]).get()
        #expect(s2.command == .sessions && s2.json)
        let c1 = try MCPCommandLine.invocation(["close"], environment: [:]).get()
        #expect(c1.command == .close(session: nil))
        let c2 = try MCPCommandLine.invocation(["close", "research"], environment: [:]).get()
        #expect(c2.command == .close(session: "research"))
        let k1 = try MCPCommandLine.invocation(["keepalive", "120"], environment: [:]).get()
        #expect(k1.command == .keepalive(session: nil, seconds: 120))
        let k2 = try MCPCommandLine.invocation(["keepalive", "research", "300"], environment: [:]).get()
        #expect(k2.command == .keepalive(session: "research", seconds: 300))

        for bad in [["sessions", "extra"], ["close", "bad/name"], ["keepalive"], ["keepalive", "0"], ["keepalive", "research", "-5"], ["keepalive", "bad/name", "30"]] {
            if case .success = MCPCommandLine.invocation(bad, environment: [:]) {
                Issue.record("invalid session control command accepted: \(bad)")
            }
        }

        let reqs = MCPCommandLine.requests(for: .keepalive(session: "research", seconds: 300), session: "other")
        #expect(reqs.count == 3)
        let callObj = try #require(JSONSerialization.jsonObject(with: reqs[2]) as? [String: Any])
        #expect(callObj["method"] as? String == "_cra/keepalive")
        let callParams = callObj["params"] as? [String: Any]
        #expect(callParams?["session"] as? String == "research" && callParams?["seconds"] as? Double == 300)

        var handledMethod: String?
        var replies: [Data] = []
        let session = MCPSession()
        session.privateControl = { method, _, done in
            handledMethod = method
            done(["content": [["type": "text", "text": "ok"]]])
        }
        for line in reqs {
            session.receive(line, perform: { _, _, _ in }, completion: { if let d = $0 { replies.append(d) } })
        }
        #expect(handledMethod == "_cra/keepalive")
        #expect(replies.count == 2)
        #expect(!MCPProtocol.tools.contains { ($0["name"] as? String ?? "").hasPrefix("_cra/") })
    }

    @Test func structuredContentPreservedInJSONAndSurfacedOnPlainTextFailure() throws {
        func line(_ result: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 2, "result": result])
        }
        func decode(_ text: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        // Success with structuredContent: preserved in --json envelope; plain text stays clean.
        let okLine = try line([
            "content": [["type": "text", "text": #"{"clicked":true}"#]],
            "isError": false,
            "structuredContent": ["input": ["status": "dispatched", "dispatchAttempted": true]],
        ])
        let okJSON = MCPCommandLine.output(for: okLine, command: .call("page_click", arguments: "{}"), json: true)
        #expect(!okJSON.failed)
        #expect(okJSON.outputs == [.text(#"{"clicked":true}"#)])
        #expect(okJSON.structuredContent == #"{"input":{"dispatchAttempted":true,"status":"dispatched"}}"#)
        let okEnvelope = try decode(MCPCommandLine.json(printed: [.text(#"{"clicked":true}"#)], exit: .ok, structuredContent: okJSON.structuredContent))
        #expect(okEnvelope["ok"] as? Bool == true)
        let okSC = try #require(okEnvelope["structuredContent"] as? [String: Any])
        #expect((okSC["input"] as? [String: Any])?["status"] as? String == "dispatched")

        let okPlain = MCPCommandLine.output(for: okLine, command: .call("page_click", arguments: "{}"), json: false)
        #expect(!okPlain.failed && okPlain.outputs == [.text(#"{"clicked":true}"#)])
        #expect(okPlain.structuredContent == okJSON.structuredContent)

        // Empty or absent structuredContent returns nil and omits key from JSON envelope.
        let emptySCLine = try line(["content": [["type": "text", "text": "ok"]], "structuredContent": [:] as [String: Any]])
        let emptySC = MCPCommandLine.output(for: emptySCLine, command: .call("tabs_list", arguments: "{}"), json: true)
        #expect(emptySC.structuredContent == nil)
        let omittedEnvelope = try decode(MCPCommandLine.json(printed: [.text("ok")], exit: .ok, structuredContent: emptySC.structuredContent))
        #expect(omittedEnvelope["structuredContent"] == nil)

        // Failure with blocker, wait.unmet, input: preserved in --json without mutating error text,
        // and appended as deterministic diagnostics in plain text mode.
        let failLine = try line([
            "content": [["type": "text", "text": "Timed out waiting for selector."]],
            "isError": true,
            "structuredContent": [
                "blocker": ["kind": "login", "url": "https://example.com/login"],
                "wait": ["unmet": "selector"],
                "input": ["status": "not_dispatched", "dispatchAttempted": false],
            ],
        ])
        let failJSON = MCPCommandLine.output(for: failLine, command: .call("page_wait", arguments: "{}"), json: true)
        #expect(failJSON.failed)
        #expect(failJSON.outputs == [.text("Timed out waiting for selector.")])
        let failEnvelope = try decode(MCPCommandLine.json(printed: [.text("Timed out waiting for selector.")], exit: .failed, structuredContent: failJSON.structuredContent))
        #expect(failEnvelope["ok"] as? Bool == false && failEnvelope["code"] as? String == "failed")
        let failSC = try #require(failEnvelope["structuredContent"] as? [String: Any])
        #expect((failSC["wait"] as? [String: Any])?["unmet"] as? String == "selector")
        #expect((failSC["blocker"] as? [String: Any])?["kind"] as? String == "login")
        #expect((failSC["input"] as? [String: Any])?["dispatchAttempted"] as? Bool == false)

        let failPlain = MCPCommandLine.output(for: failLine, command: .call("page_wait", arguments: "{}"), json: false)
        #expect(failPlain.failed)
        #expect(failPlain.outputs == [
            .text("Timed out waiting for selector."),
            .text(#"blocker: {"kind":"login","url":"https://example.com/login"}"#),
            .text("wait.unmet: selector"),
        ])

        // Top-level input is omitted in plain text when content text already exists (MCPInputOutcome contract),
        // but surfaced as a fallback when content is empty (and always preserved in --json structuredContent).
        let inputOnlyWithText = try line([
            "content": [["type": "text", "text": "Element is covered."]],
            "isError": true,
            "structuredContent": ["input": ["status": "not_dispatched", "dispatchAttempted": false]],
        ])
        let inputWithTextPlain = MCPCommandLine.output(for: inputOnlyWithText, command: .call("page_click", arguments: "{}"), json: false)
        #expect(inputWithTextPlain.failed && inputWithTextPlain.outputs == [.text("Element is covered.")])
        #expect(inputWithTextPlain.structuredContent == #"{"input":{"dispatchAttempted":false,"status":"not_dispatched"}}"#)

        let inputOnlyEmptyContent = try line([
            "content": [] as [[String: Any]],
            "isError": true,
            "structuredContent": ["input": ["status": "not_dispatched", "dispatchAttempted": false]],
        ])
        let inputEmptyPlain = MCPCommandLine.output(for: inputOnlyEmptyContent, command: .call("page_click", arguments: "{}"), json: false)
        #expect(inputEmptyPlain.failed && inputEmptyPlain.outputs == [.text(#"input: {"dispatchAttempted":false,"status":"not_dispatched"}"#)])

        // Batch failure with nested step structuredContent (and empty content safety):
        // normal succeeded input/changes steps stay quiet; succeeded steps with a blocker and failed/unknown steps surface.
        let batchLine = try line([
            "content": [] as [[String: Any]],
            "isError": true,
            "structuredContent": [
                "steps": [
                    ["step": 1, "tool": "page_fill", "status": "succeeded",
                     "structuredContent": ["input": ["status": "completed", "dispatchAttempted": true], "changes": ["available": false]]],
                    ["step": 2, "tool": "page_click", "status": "succeeded", "structuredContent": ["blocker": ["kind": "consent"]]],
                    ["step": 3, "tool": "page_wait", "status": "failed", "structuredContent": ["wait": ["unmet": "url"]]],
                    ["step": 4, "tool": "page_type", "status": "unknown", "structuredContent": ["input": ["status": "unknown", "dispatchAttempted": true]]],
                    ["step": 5, "tool": "page_read", "status": "not_run"],
                ],
            ],
        ])
        let batchPlain = MCPCommandLine.output(for: batchLine, command: .call("page_batch", arguments: "{}"), json: false)
        #expect(batchPlain.failed)
        #expect(batchPlain.outputs == [
            .text(#"step 2 (page_click) succeeded: blocker: {"kind":"consent"}"#),
            .text("step 3 (page_wait) failed: wait.unmet: url"),
            .text(#"step 4 (page_type) unknown: input: {"dispatchAttempted":true,"status":"unknown"}"#),
        ])
        let batchJSON = MCPCommandLine.output(for: batchLine, command: .call("page_batch", arguments: "{}"), json: true)
        #expect(batchJSON.outputs.isEmpty && batchJSON.structuredContent != nil)
        let batchEnvelope = try decode(MCPCommandLine.json(printed: [], exit: .failed, structuredContent: batchJSON.structuredContent))
        let steps = try #require((batchEnvelope["structuredContent"] as? [String: Any])?["steps"] as? [[String: Any]])
        #expect(steps.count == 5)

        // Explicit JSON null values in structuredContent never print "<null>" diagnostics.
        let nullFieldsLine = try line([
            "content": [["type": "text", "text": "Failed."]],
            "isError": true,
            "structuredContent": ["blocker": NSNull(), "wait": ["unmet": NSNull()], "input": NSNull()],
        ])
        let nullFieldsPlain = MCPCommandLine.output(for: nullFieldsLine, command: .call("page_click", arguments: "{}"), json: false)
        #expect(nullFieldsPlain.failed && nullFieldsPlain.outputs == [.text("Failed.")])

        // Control characters inside structuredContent are escaped in --json output.
        let c1 = MCPCommandLine.json(printed: [.text("err")], exit: .failed, structuredContent: #"{"blocker":{"reason":"x\#("\u{9B}")31m\#("\u{7F}")"}}"#)
        #expect(!c1.unicodeScalars.contains { (0x7F...0x9F).contains($0.value) })
        #expect(c1.contains(#"\u009b"#) && c1.contains(#"\u007f"#))
    }

    @Test func builtInSubcommandsUsageAndHelp() {
        let extraArgCases: [([String], String)] = [
            (["tools", "extra"], "Usage: cra tools [--schema]"),
            (["tools", "--schema", "extra"], "Usage: cra tools [--schema]"),
            (["install", "extra"], "Usage: cra install"),
            (["skill", "extra"], "Usage: cra skill"),
            (["sessions", "extra"], "Usage: cra sessions"),
            (["close", "a", "b"], "Usage: cra close [session]"),
            (["keepalive"], "Usage: cra keepalive [session] <seconds>"),
            (["keepalive", "a", "10", "extra"], "Usage: cra keepalive [session] <seconds>"),
            (["schema", "page_read", "extra"], "Usage: cra [--json] schema <tool>"),
            (["doctor", "bad"], "Usage: cra [--json] doctor --mcp"),
            (["help", "page_read", "extra"], "Usage: cra help [tool]"),
            (["help", "tools", "extra"], "Usage: cra help [tool]"),
            (["-h", "page_read", "extra"], "Usage: cra help [tool]"),
            (["--help", "page_read", "extra"], "Usage: cra help [tool]"),
        ]
        for (words, expected) in extraArgCases {
            guard case .failure(let err) = MCPCommandLine.parse(words) else {
                Issue.record("accepted invalid subcommand args: \(words)"); continue
            }
            #expect(err.message == expected, "for \(words): got \(err.message)")
            #expect(!err.message.hasPrefix("Cra has no tool"))
        }

        let builtIns = ["help", "tools", "schema", "doctor", "sessions", "close", "keepalive", "skill", "install"]
        for name in builtIns {
            #expect(MCPCommandLine.parse(["help", name]) == .success(.usage(name)))
            let text = MCPCommandLine.usage(name)
            #expect(text.hasPrefix("Usage: cra "), "missing usage for \(name): \(text)")
            #expect(text.contains("\n  "))
        }
        #expect(MCPCommandLine.parse(["-h", "tools"]) == .success(.usage("tools")))
        #expect(MCPCommandLine.parse(["--help", "install"]) == .success(.usage("install")))
        #expect(MCPCommandLine.parse(["help", "--help"]) == .success(.usage("help")))
        #expect(MCPCommandLine.parse(["help", "-h"]) == .success(.usage("help")))
        #expect(failure(["help", "not_a_tool"])?.hasPrefix("Cra has no tool not_a_tool.") == true)

        // Every built-in subcommand supports exact `<subcommand> -h` / `<subcommand> --help` (including with `--json`).
        let allBuiltIns = builtIns + ["open"]
        for name in allBuiltIns {
            for flag in ["-h", "--help"] {
                #expect(MCPCommandLine.parse([name, flag]) == .success(.usage(name)), "parse failed for \(name) \(flag)")
                let plain = try? MCPCommandLine.invocation([name, flag], environment: [:]).get()
                #expect(plain?.command == .usage(name) && plain?.json == false, "invocation failed for \(name) \(flag)")
                let asJSON = try? MCPCommandLine.invocation(["--json", name, flag], environment: [:]).get()
                #expect(asJSON?.command == .usage(name) && asJSON?.json == true, "--json invocation failed for \(name) \(flag)")
            }
            #expect(MCPCommandLine.requests(for: .usage(name)).isEmpty)
        }

        // Trailing/extra arguments and `--` keep strict validation (matching `open`).
        let strictSubcommandHelpCases: [[String]] = [
            ["open", "--", "-h"],
            ["open", "-h", "https://example.com"],
            ["tools", "--schema", "-h"],
            ["tools", "-h", "extra"],
            ["schema", "page_read", "-h"],
            ["doctor", "--mcp", "-h"],
            ["sessions", "-h", "extra"],
            ["close", "research", "-h"],
            ["keepalive", "research", "-h"],
            ["skill", "-h", "extra"],
            ["install", "--help", "extra"],
        ]
        for words in strictSubcommandHelpCases {
            if case .success = MCPCommandLine.parse(words) {
                Issue.record("unexpectedly accepted \(words)")
            }
        }

        // Tool invocations stay strict and do not treat `-h` / `--help` as a help flag.
        for tool in ["tabs_list", "page_read"] {
            for flag in ["-h", "--help"] {
                #expect(failure([tool, flag])?.hasPrefix("\(flag): arguments are name=value.") == true)
            }
        }
    }

    @Test func versionTrailingArgsAndJSONFailurePropagation() throws {
        let plainVersion = try MCPCommandLine.invocation(["--version"], environment: [:]).get()
        #expect(plainVersion.command == .version && !plainVersion.json)
        let jsonBeforeVersion = try MCPCommandLine.invocation(["--json", "--version"], environment: [:]).get()
        #expect(jsonBeforeVersion.command == .version && jsonBeforeVersion.json)
        let jsonAfterVersion = try MCPCommandLine.invocation(["--version", "--json"], environment: [:]).get()
        #expect(jsonAfterVersion.command == .version && jsonAfterVersion.json)

        for bad in [["--version", "extra"], ["--version", "tabs_list"], ["--version", "--help"], ["--version", "--timeout", "5"]] {
            guard case .failure(let err) = MCPCommandLine.invocation(bad, environment: [:]) else {
                Issue.record("accepted \(bad)"); continue
            }
            #expect(err.message == "Usage: cra [--json] --version")
            #expect(!err.json)
        }
        guard case .failure(let badVersionFlag) = MCPCommandLine.invocation(["--version", "--unknown"], environment: [:]) else {
            Issue.record("accepted --version --unknown"); return
        }
        #expect(badVersionFlag.message.hasPrefix("cra has no option --unknown.") && !badVersionFlag.json)

        let jsonFailureCases: [([String], [String: String])] = [
            (["--json", "--version", "extra"], [:]),
            (["--json", "--version", "--unknown"], [:]),
            (["--version", "--unknown", "--json"], [:]),
            (["--json", "--bad"], [:]),
            (["--bad", "--json"], [:]),
            (["--json", "--timeout", "0", "tabs_list"], [:]),
            (["--json", "--session"], [:]),
            (["--json", "--keep", "-1", "tabs_list"], [:]),
            (["--json", "--session", "../bad", "tabs_list"], [:]),
            (["--json", "tabs_list"], ["CRA_SESSION_KEEP": "bad"]),
            (["--json", "tools", "extra"], [:]),
            (["--json", "help", "page_read", "extra"], [:]),
        ]
        for (words, env) in jsonFailureCases {
            guard case .failure(let err) = MCPCommandLine.invocation(words, environment: env) else {
                Issue.record("accepted \(words) with env \(env)"); continue
            }
            #expect(err.json, "expected Failure.json == true for \(words) with env \(env)")
        }
        guard case .failure(let lateJSON) = MCPCommandLine.invocation(["tabs_list", "--json"], environment: [:]) else {
            Issue.record("accepted tabs_list --json"); return
        }
        #expect(!lateJSON.json)
    }

    @Test func legacyScriptMarkerUpgradesCleanly() {
        let here = "/Applications/Cra.app/Contents/MacOS/Cra"
        let old = "/Volumes/Old/Cra.app/Contents/MacOS/Cra"
        #expect(MCPCommandLineInstall.scriptMarker == "# Written by Cra (Settings ▸ AI ▸ Agents ▸ Command line). Cra rewrites this file.")
        #expect(MCPCommandLineInstall.legacyScriptMarkers.contains("# Written by Cra (Settings ▸ Agents ▸ Command line). Cra rewrites this file."))

        let current = MCPCommandLineInstall.script(executable: here)
        #expect(current.contains(MCPCommandLineInstall.scriptMarker))
        #expect(MCPCommandLineInstall.scriptState(Data(current.utf8), executable: here) == .current)

        let legacyMarker = MCPCommandLineInstall.legacyScriptMarkers[0]
        let legacySame = Data("#!/bin/sh\n\(legacyMarker)\nexec '\(here)' --cli \"$@\"\n".utf8)
        #expect(MCPCommandLineInstall.scriptState(legacySame, executable: here) == .outdated)
        #expect(MCPCommandLineInstall.target(of: legacySame) == here)
        #expect(MCPCommandLineInstall.repoints(legacySame, executable: here) { _ in true })

        let legacyOld = Data("#!/bin/sh\n\(legacyMarker)\nexec '\(old)' --cli \"$@\"\n".utf8)
        #expect(MCPCommandLineInstall.scriptState(legacyOld, executable: here) == .outdated)
        #expect(MCPCommandLineInstall.target(of: legacyOld) == old)
        #expect(MCPCommandLineInstall.repoints(legacyOld, executable: here) { _ in false })
        #expect(!MCPCommandLineInstall.repoints(legacyOld, executable: here) { _ in true })

        let foreign = Data("#!/bin/sh\n# Someone else's wrapper\nexec '\(here)' --cli \"$@\"\n".utf8)
        #expect(MCPCommandLineInstall.scriptState(foreign, executable: here) == .unreadable)
        #expect(MCPCommandLineInstall.target(of: foreign) == nil)
        #expect(!MCPCommandLineInstall.repoints(foreign, executable: here) { _ in false })
    }

    @Test func nonFiniteNumbersStdinNonObjectFailedImagesAndKeepEnvPrecedence() throws {
        // Non-finite numbers are rejected before JSONSerialization (which would abort on NaN/Infinity).
        for bad in ["nan", "NaN", "inf", "-inf", "Infinity", "-Infinity"] {
            #expect(failure(["page_click", "tabId=A", "x=\(bad)", "y=1"]) == "x must be a number: \(bad)")
            #expect(failure(["tab_open", "url=https://example.com", "deviceScaleFactor=\(bad)"]) == "deviceScaleFactor must be a number: \(bad)")
        }

        // Failed --json responses preserve saved image file paths (e.g. page_batch screenshot before later failure).
        let failedShot = MCPCommandLine.json(
            printed: [.file("/tmp/cra-step1.png"), .text("2. page_wait failed: Timed out.")],
            exit: .failed,
            structuredContent: #"{"steps":[{"step":1,"status":"succeeded"},{"step":2,"status":"failed"}]}"#
        )
        let failedObj = try #require(JSONSerialization.jsonObject(with: Data(failedShot.utf8)) as? [String: Any])
        #expect(failedObj["ok"] as? Bool == false && failedObj["code"] as? String == "failed")
        #expect(failedObj["images"] as? [String] == ["/tmp/cra-step1.png"])
        #expect(failedObj["structuredContent"] != nil)

        // `-` stdin must be a JSON object; non-object inputs never fall through to name=value parsing.
        for badStdin in ["[]", "123", "url=https://example.com", "not-json"] {
            guard case .failure(let err) = MCPCommandLine.invocation(["tab_open", "-"], environment: [:], stdin: { badStdin }) else {
                Issue.record("accepted non-object stdin: \(badStdin)"); continue
            }
            #expect(err.message == "The arguments aren't a JSON object.")
        }

        // Bad CRA_SESSION_KEEP does not block --version or an explicit --keep flag.
        let versionWithBadKeep = try MCPCommandLine.invocation(["--version"], environment: ["CRA_SESSION_KEEP": "bad"]).get()
        #expect(versionWithBadKeep.command == .version && !versionWithBadKeep.json)
        let jsonVersionWithBadKeep = try MCPCommandLine.invocation(["--json", "--version"], environment: ["CRA_SESSION_KEEP": "bad"]).get()
        #expect(jsonVersionWithBadKeep.command == .version && jsonVersionWithBadKeep.json)
        let explicitKeepOverridesBadEnv = try MCPCommandLine.invocation(["--keep", "60", "tabs_list"], environment: ["CRA_SESSION_KEEP": "bad"]).get()
        #expect(explicitKeepOverridesBadEnv.keep == 60)

        // Doctor permissionDenied guidance mentions mcp.sock.lock as well.
        let denied = MCPCommandLine.Doctor.diagnose(probe: .permissionDenied("Lock file permissions too broad."))
        #expect(denied.next.contains("mcp.sock.lock"))
    }

    @Test func jsonObjectArgumentsValidateLocallyLikeNameValue() throws {
        // Valid JSON values across every schema type (omitting optional arguments included).
        let open = try call(["tab_open", #"{"url":"https://example.com","width":1280,"deviceScaleFactor":2,"select":true,"windowless":false}"#])
        #expect(open["url"] as? String == "https://example.com")
        #expect(open["width"] as? Int == 1280)
        #expect(open["deviceScaleFactor"] as? Int == 2)
        #expect(open["select"] as? Bool == true)
        #expect(open["windowless"] as? Bool == false)

        let click = try call(["page_click", #"{"tabId":"ABC","x":10.5,"y":20}"#])
        #expect(click["x"] as? Double == 10.5 && click["y"] as? Int == 20)

        let scroll = try call(["page_scroll", #"{"tabId":"ABC","dy":-200,"dx":0}"#])
        #expect(scroll["dy"] as? Int == -200 && scroll["dx"] as? Int == 0)

        let upload = try call(["page_upload", #"{"tabId":"ABC","paths":["/tmp/a.png","/tmp/b.png"]}"#])
        #expect(upload["paths"] as? [String] == ["/tmp/a.png", "/tmp/b.png"])

        let headers = try call(["browser_headers", #"{"action":"set","domains":["*.example.com"],"requestHeaders":{"X-Add":"1","X-Remove":null}}"#])
        #expect((headers["requestHeaders"] as? [String: Any])?["X-Add"] as? String == "1")
        #expect((headers["requestHeaders"] as? [String: Any])?["X-Remove"] is NSNull)

        #expect(try call(["tabs_list", "{}"]).isEmpty)

        // Unknown keys (with and without typo suggestion) and missing required arguments.
        #expect(failure(["page_read", #"{"tabId":"ABC","ofset":10}"#])?.hasPrefix("page_read has no argument ofset. Did you mean offset?") == true)
        #expect(failure(["page_read", #"{"tabId":"ABC","zzzzzz":10}"#])?.hasPrefix("page_read has no argument zzzzzz.\n") == true)
        #expect(failure(["tabs_list", #"{"extra":true}"#])?.hasPrefix("tabs_list has no argument extra.\n") == true)
        #expect(failure(["page_read", "{}"])?.hasPrefix("page_read needs tabId.") == true)
        #expect(failure(["page_read", #"{"offset":10}"#])?.hasPrefix("page_read needs tabId.") == true)

        // NSNumber Bool-vs-number separation and basic type checks (including null).
        #expect(failure(["tab_open", #"{"url":"https://a","select":1}"#]) == "select must be true or false.")
        #expect(failure(["tab_open", #"{"url":"https://a","select":0}"#]) == "select must be true or false.")
        #expect(failure(["tab_open", #"{"url":"https://a","select":"true"}"#]) == "select must be true or false.")
        #expect(failure(["tab_open", #"{"url":"https://a","select":null}"#]) == "select must be true or false.")

        #expect(failure(["page_read", #"{"tabId":"ABC","offset":true}"#]) == "offset must be a whole number.")
        #expect(failure(["page_read", #"{"tabId":"ABC","offset":false}"#]) == "offset must be a whole number.")
        #expect(failure(["page_read", #"{"tabId":"ABC","offset":1.5}"#]) == "offset must be a whole number.")
        #expect(failure(["page_read", #"{"tabId":"ABC","offset":1e100}"#]) == "offset must be a whole number.")
        #expect(failure(["page_read", #"{"tabId":"ABC","offset":"10"}"#]) == "offset must be a whole number.")
        #expect(failure(["page_read", #"{"tabId":"ABC","offset":null}"#]) == "offset must be a whole number.")

        #expect(failure(["page_click", #"{"tabId":"ABC","x":true,"y":10}"#]) == "x must be a number.")
        #expect(failure(["page_click", #"{"tabId":"ABC","x":false,"y":10}"#]) == "x must be a number.")
        #expect(failure(["page_click", #"{"tabId":"ABC","x":"10.5","y":10}"#]) == "x must be a number.")
        #expect(failure(["page_click", #"{"tabId":"ABC","x":null,"y":10}"#]) == "x must be a number.")

        #expect(failure(["page_read", #"{"tabId":123}"#]) == "tabId must be text.")
        #expect(failure(["page_read", #"{"tabId":true}"#]) == "tabId must be text.")
        #expect(failure(["page_read", #"{"tabId":null}"#]) == "tabId must be text.")
        #expect(failure(["page_read", #"{"tabId":["ABC"]}"#]) == "tabId must be text.")

        #expect(failure(["page_upload", #"{"tabId":"ABC","paths":"/tmp/a.png"}"#]) == "paths must be a JSON array.")
        #expect(failure(["page_upload", #"{"tabId":"ABC","paths":{}}"#]) == "paths must be a JSON array.")
        #expect(failure(["page_upload", #"{"tabId":"ABC","paths":null}"#]) == "paths must be a JSON array.")

        #expect(failure(["page_mock", #"{"tabId":"ABC","action":"set","headers":[]}"#]) == "headers must be a JSON object.")
        #expect(failure(["page_mock", #"{"tabId":"ABC","action":"set","headers":"{}"}"#]) == "headers must be a JSON object.")
        #expect(failure(["page_mock", #"{"tabId":"ABC","action":"set","headers":null}"#]) == "headers must be a JSON object.")
    }

    @Test func stdinJSONArgumentsValidateLocally() throws {
        func stdinFailure(_ words: [String], _ input: String) -> String? {
            guard case .failure(let failure) = MCPCommandLine.invocation(words, environment: [:], stdin: { input }) else { return nil }
            return failure.message
        }

        let valid = try MCPCommandLine.invocation(["page_snapshot", "-"], environment: [:], stdin: { #"{"tabId":"ABC","interactive":true,"offset":0}"# }).get()
        #expect(valid.command == .call("page_snapshot", arguments: #"{"interactive":true,"offset":0,"tabId":"ABC"}"#))

        #expect(stdinFailure(["page_read", "-"], "[1, 2]") == "The arguments aren't a JSON object.")
        #expect(stdinFailure(["page_read", "-"], "tabId=ABC") == "The arguments aren't a JSON object.")
        #expect(stdinFailure(["page_read", "-"], "{}")?.hasPrefix("page_read needs tabId.") == true)
        #expect(stdinFailure(["page_read", "-"], #"{"tabId":"ABC","unknownKey":1}"#)?.hasPrefix("page_read has no argument unknownKey.") == true)
        #expect(stdinFailure(["page_read", "-"], #"{"tabId":"ABC","offset":true}"#) == "offset must be a whole number.")
        #expect(stdinFailure(["page_read", "-"], #"{"tabId":"ABC","offset":1.5}"#) == "offset must be a whole number.")
        #expect(stdinFailure(["page_snapshot", "-"], #"{"tabId":"ABC","interactive":1}"#) == "interactive must be true or false.")
        #expect(stdinFailure(["page_read", "-"], #"{"tabId":null}"#) == "tabId must be text.")
    }

    @Test func bridgeLaunchArgumentsGuardMalformedMCPEntry() {
        #expect(MCPCommandLine.bridgeUsage == "Usage: Cra --mcp [--repl-only] <socket-path>")
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "/tmp/mcp.sock"]) == .connect(socketPath: "/tmp/mcp.sock", replOnly: false))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only", "/tmp/mcp.sock"]) == .connect(socketPath: "/tmp/mcp.sock", replOnly: true))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "/tmp/mcp.sock", "--repl-only"]) == .connect(socketPath: "/tmp/mcp.sock", replOnly: true))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", ""]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only", ""]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "", "--repl-only"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only", "--repl-only", "/tmp/mcp.sock"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only", "/tmp/mcp.sock", "--repl-only"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--unknown"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--unknown", "/tmp/mcp.sock"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "/tmp/mcp.sock", "-x"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only=true", "/tmp/mcp.sock"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--", "/tmp/mcp.sock"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "/tmp/a.sock", "/tmp/b.sock"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--mcp", "--repl-only", "/tmp/a.sock", "/tmp/b.sock"]) == .usage(MCPCommandLine.bridgeUsage))
        #expect(MCPCommandLine.bridgeLaunch(arguments: []) == .notBridge)
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra"]) == .notBridge)
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--cli", "tools"]) == .notBridge)
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--repl-only", "/tmp/mcp.sock"]) == .notBridge)
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "ext+container:name=Work&url=https://example.com"]) == .notBridge)
        #expect(MCPCommandLine.bridgeLaunch(arguments: ["Cra", "--other", "--mcp"]) == .notBridge)
    }

    @Test func attachingNoticePreservesJSONResultAndPlainTextNotices() throws {
        func replyLine(_ result: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 2, value: result))
        }
        func decode(_ text: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        let notice1 = "Session header rule 'canary' expired."
        let notice2 = "Session header rule 'beta' expired."

        // 1. Success JSON result with notice: --json parses `result` as JSON object and keeps `structuredContent.notices`,
        //    while plain text mode keeps the trailing notice text block.
        let okWithNotice = MCPProtocol.attachingNotice(notice1, to: MCPProtocol.content(#"{"tabId":"T1"}"#))
        let okLine = try replyLine(okWithNotice)

        let okJSON = MCPCommandLine.output(for: okLine, command: .call("tab_open", arguments: "{}"), json: true)
        #expect(!okJSON.failed && okJSON.outputs == [.text(#"{"tabId":"T1"}"#)])
        let okEnvelope = try decode(MCPCommandLine.json(printed: [.text(#"{"tabId":"T1"}"#)], exit: .ok, structuredContent: okJSON.structuredContent))
        #expect(okEnvelope["ok"] as? Bool == true)
        #expect((okEnvelope["result"] as? [String: Any])?["tabId"] as? String == "T1")
        #expect((okEnvelope["structuredContent"] as? [String: Any])?["notices"] as? [String] == [notice1])

        let okPlain = MCPCommandLine.output(for: okLine, command: .call("tab_open", arguments: "{}"), json: false)
        #expect(!okPlain.failed && okPlain.outputs == [.text(#"{"tabId":"T1"}"#), .text(notice1)])

        // 2. Screenshot (image + JSON text) + notice: --json preserves image, parsed result dict, and notices.
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let shotBase: [String: Any] = [
            "content": [
                ["type": "image", "mimeType": "image/png", "data": png.base64EncodedString()],
                ["type": "text", "text": #"{"width":800}"#],
            ],
            "isError": false,
        ]
        let shotLine = try replyLine(MCPProtocol.attachingNotice(notice1, to: shotBase))
        let shotJSON = MCPCommandLine.output(for: shotLine, command: .call("page_screenshot", arguments: "{}"), json: true)
        #expect(!shotJSON.failed && shotJSON.outputs == [.image(png, fileExtension: "png"), .text(#"{"width":800}"#)])
        let shotEnvelope = try decode(MCPCommandLine.json(
            printed: [.file("/tmp/cra-shot.png"), .text(#"{"width":800}"#)],
            exit: .ok,
            structuredContent: shotJSON.structuredContent
        ))
        #expect(shotEnvelope["images"] as? [String] == ["/tmp/cra-shot.png"])
        #expect((shotEnvelope["result"] as? [String: Any])?["width"] as? Int == 800)
        #expect((shotEnvelope["structuredContent"] as? [String: Any])?["notices"] as? [String] == [notice1])

        // 3. Failure result with existing structuredContent + multiple consecutive notices:
        //    preserves existing fields (`blocker`/`input`), strips both trailing notices in --json,
        //    and keeps notices without duplication in plain text mode.
        var failBase = MCPProtocol.content("Timed out waiting.", failed: true)
        failBase["structuredContent"] = [
            "blocker": ["kind": "login"],
            "input": ["status": "not_dispatched", "dispatchAttempted": false],
        ]
        let failMulti = MCPProtocol.attachingNotice(notice2, to: MCPProtocol.attachingNotice(notice1, to: failBase))
        let failLine = try replyLine(failMulti)

        let failJSON = MCPCommandLine.output(for: failLine, command: .call("page_click", arguments: "{}"), json: true)
        #expect(failJSON.failed && failJSON.outputs == [.text("Timed out waiting.")])
        let failEnvelope = try decode(MCPCommandLine.json(printed: [.text("Timed out waiting.")], exit: .failed, structuredContent: failJSON.structuredContent))
        #expect(failEnvelope["ok"] as? Bool == false && failEnvelope["error"] as? String == "Timed out waiting.")
        let failSC = try #require(failEnvelope["structuredContent"] as? [String: Any])
        #expect((failSC["blocker"] as? [String: Any])?["kind"] as? String == "login")
        #expect((failSC["input"] as? [String: Any])?["status"] as? String == "not_dispatched")
        #expect(failSC["notices"] as? [String] == [notice1, notice2])

        let failPlain = MCPCommandLine.output(for: failLine, command: .call("page_click", arguments: "{}"), json: false)
        #expect(failPlain.failed)
        #expect(failPlain.outputs == [
            .text("Timed out waiting."),
            .text(notice1),
            .text(notice2),
            .text(#"blocker: {"kind":"login"}"#),
        ])

        // 4. Non-matching trailing text is never stripped when structuredContent.notices doesn't match the tail.
        let mismatchLine = try replyLine([
            "content": [["type": "text", "text": #"{"tabId":"T1"}"#], ["type": "text", "text": "actual trailing payload"]],
            "isError": false,
            "structuredContent": ["notices": [notice1]],
        ])
        let mismatchJSON = MCPCommandLine.output(for: mismatchLine, command: .call("page_batch", arguments: "{}"), json: true)
        #expect(mismatchJSON.outputs == [.text(#"{"tabId":"T1"}"#), .text("actual trailing payload")])
    }

    @Test func doctorOutputPreservesStructuredFieldsOnJSONFailure() throws {
        typealias D = MCPCommandLine.Doctor
        func decode(_ text: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        // Plain text mode returns text() and nil structuredContent.
        let passed = D.diagnose(probe: .socketPresent, agentsOn: true, copies: .thisFolder)
        let plainPassed = MCPCommandLine.doctorOutput(for: passed, json: false)
        #expect(plainPassed.printed == [.text(passed.text())] && plainPassed.structuredContent == nil)

        // --json success puts report.json() in result and keeps structuredContent nil.
        let jsonPassed = MCPCommandLine.doctorOutput(for: passed, json: true)
        #expect(jsonPassed.printed == [.text(passed.json())] && jsonPassed.structuredContent == nil)
        let passedEnvelope = try decode(MCPCommandLine.json(printed: jsonPassed.printed, exit: passed.exit, structuredContent: jsonPassed.structuredContent))
        #expect(passedEnvelope["ok"] as? Bool == true && passedEnvelope["structuredContent"] == nil)
        #expect((passedEnvelope["result"] as? [String: Any])?["status"] as? String == "preflight_passed")

        // --json failure keeps ok: false, code: "unreachable", error: errorMessage(), AND attaches structuredContent.
        let failureReports: [(D.Report, String)] = [
            (D.diagnose(probe: .missing, agentsOn: false, copies: MCPAgentLaunch.Copies.none), "disabled"),
            (D.diagnose(probe: .missing, agentsOn: true, copies: MCPAgentLaunch.Copies.none), "not_running"),
            (D.diagnose(probe: .permissionDenied("MCP socket permissions are too broad.")), "permission_denied"),
            (D.diagnose(probe: .invalidEndpoint("regular file")), "invalid_endpoint"),
        ]
        for (report, expectedStatus) in failureReports {
            #expect(report.exit == .unreachable)
            let plain = MCPCommandLine.doctorOutput(for: report, json: false)
            #expect(plain.printed == [.text(report.text())] && plain.structuredContent == nil)

            let asJSON = MCPCommandLine.doctorOutput(for: report, json: true)
            #expect(asJSON.printed == [.text(report.errorMessage())])
            #expect(asJSON.structuredContent == report.json())

            let envelope = try decode(MCPCommandLine.json(printed: asJSON.printed, exit: report.exit, structuredContent: asJSON.structuredContent))
            #expect(envelope["ok"] as? Bool == false)
            #expect(envelope["code"] as? String == "unreachable")
            #expect(envelope["error"] as? String == report.errorMessage())
            let sc = try #require(envelope["structuredContent"] as? [String: Any])
            #expect(sc["status"] as? String == expectedStatus)
            #expect(sc["summary"] as? String == report.summary)
            #expect(sc["next"] as? String == report.next)
            #expect(sc["passiveOnly"] as? Bool == true)
            let notChecked = try #require(sc["notChecked"] as? [String])
            #expect(Set(notChecked) == ["live_connection", "peer_identity", "authorization", "available_tools", "live_client_count"])
        }
    }

    @Test func pageBatchJSONParsesStructuredSteps() throws {
        func decode(_ raw: String) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        }
        let batchOk = try decode(MCPCommandLine.json(
            printed: [
                .text(#"1. page_click: {"status":"completed","input":"chromium"}"#),
                .text(#"2. page_read: {"text":"hello"}"#),
            ],
            exit: .ok,
            command: .call("page_batch", arguments: "{}")
        ))
        #expect(batchOk["ok"] as? Bool == true)
        let parsedSteps = try #require(batchOk["result"] as? [[String: Any]])
        #expect(parsedSteps.count == 2)
        #expect(parsedSteps[0]["step"] as? Int == 1)
        #expect(parsedSteps[0]["tool"] as? String == "page_click")
        #expect(parsedSteps[0]["ok"] as? Bool == true)
        #expect((parsedSteps[0]["result"] as? [String: Any])?["status"] as? String == "completed")
        #expect(parsedSteps[1]["step"] as? Int == 2)
        #expect(parsedSteps[1]["tool"] as? String == "page_read")
        #expect((parsedSteps[1]["result"] as? [String: Any])?["text"] as? String == "hello")

        let batchCompact = try decode(MCPCommandLine.json(
            printed: [.text(#"3. page_snapshot: {"elements":[]}"#)],
            exit: .ok,
            command: .call("page_batch", arguments: "{}")
        ))
        let compactSteps = try #require(batchCompact["result"] as? [[String: Any]])
        #expect(compactSteps.count == 1 && compactSteps[0]["step"] as? Int == 3 && compactSteps[0]["tool"] as? String == "page_snapshot")
    }

    @Test func pageBatchJSONUsesStructuredStepsForCompactMultiBlockAndImages() throws {
        func decode(_ raw: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        }
        func canonical(_ object: [String: Any]) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        }

        // 1. compact=true with intermediate contentCount == 0 steps keeps every step in order.
        let compactSC = try canonical(["steps": [
            ["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": 0],
            ["step": 2, "tool": "page_fill", "status": "succeeded", "contentStart": 0, "contentCount": 0],
            ["step": 3, "tool": "page_snapshot", "status": "succeeded", "contentStart": 0, "contentCount": 1],
        ]])
        let compact = try decode(MCPCommandLine.json(
            printed: [.text(#"3. page_snapshot: {"elements":[]}"#)],
            exit: .ok,
            structuredContent: compactSC,
            command: .call("page_batch", arguments: "{}")
        ))
        let compactSteps = try #require(compact["result"] as? [[String: Any]])
        #expect(compactSteps.count == 3)
        #expect(compactSteps[0]["step"] as? Int == 1 && compactSteps[0]["tool"] as? String == "page_click" && compactSteps[0]["ok"] as? Bool == true && compactSteps[0]["result"] is NSNull)
        #expect(compactSteps[1]["step"] as? Int == 2 && compactSteps[1]["tool"] as? String == "page_fill" && compactSteps[1]["ok"] as? Bool == true && compactSteps[1]["result"] is NSNull)
        #expect(compactSteps[2]["step"] as? Int == 3 && (compactSteps[2]["result"] as? [String: Any])?["elements"] is [Any])

        // 2. Image + text step followed by multi-block text step, image-only step, plain text with ": ", and not_run step.
        let mixedSC = try canonical(["steps": [
            ["step": 1, "tool": "page_screenshot", "status": "succeeded", "contentStart": 0, "contentCount": 2],
            ["step": 2, "tool": "page_read", "status": "succeeded", "contentStart": 2, "contentCount": 2],
            ["step": 3, "tool": "page_screenshot", "status": "succeeded", "contentStart": 4, "contentCount": 1],
            ["step": 4, "tool": "page_note", "status": "succeeded", "contentStart": 5, "contentCount": 1],
            ["step": 5, "tool": "custom_step", "status": "succeeded", "contentStart": 6, "contentCount": 1],
            ["step": 6, "tool": "page_wait", "status": "not_run", "contentStart": 7, "contentCount": 1],
        ]])
        let mixed = try decode(MCPCommandLine.json(
            printed: [
                .file("/tmp/cra-shot-1.png"),
                .text(#"1. page_screenshot: {"width":800}"#),
                .text(#"2. page_read: {"part":1}"#),
                .text(#"2. page_read: {"part":2}"#),
                .file("/tmp/cra-shot-2.png"),
                .text("4. page_note: Note: keep: colons"),
                .text("Stopped before step 5. Inspect preceding outcomes."),
                .text("6. page_wait: not run"),
            ],
            exit: .ok,
            structuredContent: mixedSC,
            command: .call("page_batch", arguments: "{}")
        ))
        #expect(mixed["images"] as? [String] == ["/tmp/cra-shot-1.png", "/tmp/cra-shot-2.png"])
        let mixedSteps = try #require(mixed["result"] as? [[String: Any]])
        #expect(mixedSteps.count == 6)
        #expect(mixedSteps[0]["images"] as? [String] == ["/tmp/cra-shot-1.png"])
        #expect((mixedSteps[0]["result"] as? [String: Any])?["width"] as? Int == 800)
        let partResults = try #require(mixedSteps[1]["result"] as? [[String: Any]])
        #expect(partResults.count == 2 && partResults[0]["part"] as? Int == 1 && partResults[1]["part"] as? Int == 2)
        #expect(mixedSteps[2]["images"] as? [String] == ["/tmp/cra-shot-2.png"] && mixedSteps[2]["result"] is NSNull)
        #expect(mixedSteps[3]["result"] as? String == "Note: keep: colons")
        #expect(mixedSteps[4]["tool"] as? String == "custom_step" && mixedSteps[4]["result"] as? String == "Stopped before step 5. Inspect preceding outcomes.")
        #expect(mixedSteps[5]["ok"] as? Bool == false && mixedSteps[5]["result"] as? String == "not run")

        // 3. Trailing notices stripped by output(for:..., json: true) keep step slices aligned and notices preserved.
        let notice = "Session header rule changed."
        let batchResult: [String: Any] = [
            "content": [
                ["type": "text", "text": #"1. page_click: {"status":"completed"}"#],
                ["type": "text", "text": #"2. page_read: {"text":"ok"}"#],
            ],
            "isError": false,
            "structuredContent": ["steps": [
                ["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": 1],
                ["step": 2, "tool": "page_read", "status": "succeeded", "contentStart": 1, "contentCount": 1],
            ]],
        ]
        let noticedLine = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 2, "result": MCPProtocol.attachingNotice(notice, to: batchResult)])
        let out = MCPCommandLine.output(for: noticedLine, command: .call("page_batch", arguments: "{}"), json: true)
        let printedOut: [MCPCommandLine.Printed] = out.outputs.compactMap {
            if case .text(let t) = $0 { return .text(t) }
            return nil
        }
        let noticedEnvelope = try decode(MCPCommandLine.json(printed: printedOut, exit: .ok, structuredContent: out.structuredContent, command: .call("page_batch", arguments: "{}")))
        let noticedSteps = try #require(noticedEnvelope["result"] as? [[String: Any]])
        #expect(noticedSteps.count == 2)
        #expect((noticedSteps[1]["result"] as? [String: Any])?["text"] as? String == "ok")
        #expect((noticedEnvelope["structuredContent"] as? [String: Any])?["notices"] as? [String] == [notice])

        // 4. Unstripped trailing item past the last step's content range is ignored rather than merged or triggering fallback.
        let extraTrailing = try decode(MCPCommandLine.json(
            printed: [
                .text(#"1. page_click: {"status":"completed"}"#),
                .text(#"2. page_read: {"text":"ok"}"#),
                .text("unmatched trailing notice"),
            ],
            exit: .ok,
            structuredContent: try canonical(["steps": [
                ["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": 1],
                ["step": 2, "tool": "page_read", "status": "succeeded", "contentStart": 1, "contentCount": 1],
            ]]),
            command: .call("page_batch", arguments: "{}")
        ))
        let extraSteps = try #require(extraTrailing["result"] as? [[String: Any]])
        #expect(extraSteps.count == 2 && (extraSteps[1]["result"] as? [String: Any])?["text"] as? String == "ok")
    }

    @Test func pageBatchJSONFallsBackWhenStructuredStepsInvalidOrMisaligned() throws {
        func decode(_ raw: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        }
        func canonical(_ object: [String: Any]) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        }
        let validPrinted: [MCPCommandLine.Printed] = [
            .text(#"1. page_click: {"status":"completed"}"#),
            .text(#"2. page_read: {"text":"hello"}"#),
        ]
        let badStructured: [[String: Any]] = [
            [:],
            ["steps": [] as [[String: Any]]],
            ["steps": [["step": true, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": false, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": true]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0.5, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": "0", "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": -1, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": -1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": 3]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 2, "contentCount": Int.max]]],
            ["steps": [["step": 0, "tool": "page_click", "status": "succeeded", "contentStart": 0, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "", "status": "succeeded", "contentStart": 0, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "", "contentStart": 0, "contentCount": 1]]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": NSNull(), "contentCount": 1]]],
            ["steps": [
                ["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 1, "contentCount": 1],
                ["step": 2, "tool": "page_read", "status": "succeeded", "contentStart": 0, "contentCount": 1],
            ]],
            ["steps": [["step": 1, "tool": "page_click", "status": "succeeded", "contentStart": 1, "contentCount": 1]]],
        ]
        for bad in badStructured {
            let envelope = try decode(MCPCommandLine.json(
                printed: validPrinted,
                exit: .ok,
                structuredContent: try canonical(bad),
                command: .call("page_batch", arguments: "{}")
            ))
            let fallback = try #require(envelope["result"] as? [[String: Any]])
            #expect(fallback.count == 2 && fallback[0]["step"] as? Int == 1 && fallback[1]["step"] as? Int == 2)
        }

        // Dropped malformed image block inside output(for:) makes printed.count < expectedEnd -> falls back safely.
        let badImageLine = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 2,
            "result": [
                "content": [
                    ["type": "image", "mimeType": "image/png", "data": "!!!not-base64!!!"],
                    ["type": "text", "text": #"1. page_screenshot: {"width":800}"#],
                    ["type": "text", "text": #"2. page_read: {"text":"hello"}"#],
                ],
                "isError": false,
                "structuredContent": ["steps": [
                    ["step": 1, "tool": "page_screenshot", "status": "succeeded", "contentStart": 0, "contentCount": 2],
                    ["step": 2, "tool": "page_read", "status": "succeeded", "contentStart": 2, "contentCount": 1],
                ]],
            ],
        ])
        let badImgOut = MCPCommandLine.output(for: badImageLine, command: .call("page_batch", arguments: "{}"), json: true)
        let badImgPrinted: [MCPCommandLine.Printed] = badImgOut.outputs.compactMap {
            if case .text(let t) = $0 { return .text(t) }
            return nil
        }
        let badImgEnvelope = try decode(MCPCommandLine.json(
            printed: badImgPrinted,
            exit: .ok,
            structuredContent: badImgOut.structuredContent,
            command: .call("page_batch", arguments: "{}")
        ))
        let badImgSteps = try #require(badImgEnvelope["result"] as? [[String: Any]])
        #expect(badImgSteps.count == 2 && badImgSteps[0]["step"] as? Int == 1 && badImgSteps[1]["step"] as? Int == 2)

        // exit == .failed gate stays untouched even when structuredContent.steps is present.
        let failed = try decode(MCPCommandLine.json(
            printed: [.text("1. page_click failed: Timed out.")],
            exit: .failed,
            structuredContent: try canonical(["steps": [
                ["step": 1, "tool": "page_click", "status": "failed", "contentStart": 0, "contentCount": 1],
            ]]),
            command: .call("page_batch", arguments: "{}")
        ))
        #expect(failed["ok"] as? Bool == false && failed["code"] as? String == "failed" && failed["result"] == nil)
        #expect(failed["error"] as? String == "1. page_click failed: Timed out.")
    }


    @Test func opensLocalFilesAndURLsDirectly() throws {
        let existing: Set<String> = [
            "/tmp/userdir/report.html",
            "/tmp/userdir/my report #1.html",
            "/work/dashboard.html",
            "/work/docs/index.html",
            "/shared/out.pdf",
            "/tmp/userdir/Downloads/page.html",
            "/tmp/userdir",
            "/work/tools",
            "/work/-weird.html",
            "/work/notes:draft.html",
        ]
        func parse(_ words: [String]) -> Result<MCPCommandLine.Command, MCPCommandLine.Failure> {
            MCPCommandLine.parse(words, currentDirectory: "/work", homeDirectory: "/tmp/userdir",
                                 fileExists: { existing.contains($0) })
        }
        func opened(_ words: [String]) throws -> [String] {
            guard case .success(.open(let urls)) = parse(words) else {
                throw MCPCommandLine.Failure(message: "not .open: \(words)")
            }
            return urls.map(\.absoluteString)
        }
        func openFailure(_ words: [String]) -> String? {
            guard case .failure(let err) = parse(words) else { return nil }
            return err.message
        }

        // Direct absolute, relative, tilde, bare cwd file, spaces/# encoding, and multiple targets.
        #expect(try opened(["/tmp/userdir/report.html"]) == ["file:///tmp/userdir/report.html"])
        #expect(try opened(["/tmp/userdir/my report #1.html"]) == ["file:///tmp/userdir/my%20report%20%231.html"])
        #expect(try opened(["./dashboard.html"]) == ["file:///work/dashboard.html"])
        #expect(try opened(["dashboard.html"]) == ["file:///work/dashboard.html"])
        #expect(try opened(["docs/index.html"]) == ["file:///work/docs/index.html"])
        #expect(try opened(["../shared/out.pdf"]) == ["file:///shared/out.pdf"])
        #expect(try opened(["~/Downloads/page.html"]) == ["file:///tmp/userdir/Downloads/page.html"])
        #expect(try opened(["~"]) == ["file:///tmp/userdir"])
        #expect(try opened(["notes:draft.html"]) == ["file:///work/notes:draft.html"])

        // Direct URLs (http, https, file with fragment/localhost, cra, container, boost, easel).
        #expect(try opened(["https://example.com/a?b=1#top"]) == ["https://example.com/a?b=1#top"])
        #expect(try opened(["HTTP://localhost:3000"]) == ["HTTP://localhost:3000"])
        #expect(try opened(["file:///tmp/userdir/report.html#sec"]) == ["file:///tmp/userdir/report.html#sec"])
        #expect(try opened(["file://localhost/tmp/userdir/report.html"]) == ["file://localhost/tmp/userdir/report.html"])
        #expect(try opened(["cra://settings"]) == ["cra://settings"])
        #expect(try opened(["ext+container:name=Work&url=https%3A%2F%2Fexample.com"]) == ["ext+container:name=Work&url=https%3A%2F%2Fexample.com"])
        #expect(try opened(["cra-boost:eJwExample"]) == ["cra-boost:eJwExample"])
        #expect(try opened(["cra-boost://example"]) == ["cra-boost://example"])
        #expect(try opened(["cra-easel:eJwExample"]) == ["cra-easel:eJwExample"])
        #expect(try opened(["cra-easel://example"]) == ["cra-easel://example"])
        #expect(try opened(["/tmp/userdir/report.html", "https://example.com"]) == [
            "file:///tmp/userdir/report.html",
            "https://example.com",
        ])

        // Known subcommands and tools still take precedence even if a file of the same name exists in cwd.
        #expect(parse(["tools"]) == .success(.tools()))
        // Explicit `cra open` disambiguates colliding names and leading dashes via `--`.
        #expect(try opened(["open", "tools"]) == ["file:///work/tools"])
        #expect(try opened(["open", "--", "-weird.html"]) == ["file:///work/-weird.html"])
        #expect(parse(["open", "-h"]) == .success(.usage("open")))
        #expect(parse(["open", "--help"]) == .success(.usage("open")))
        #expect(parse(["help", "open"]) == .success(.usage("open")))
        #expect(MCPCommandLine.usage("open").hasPrefix("Usage: cra open <file-or-url> [...]"))
        #expect(openFailure(["open"]) == "Usage: cra open <file-or-url> [...]")
        #expect(openFailure(["open", "--"]) == "Usage: cra open <file-or-url> [...]")

        // Missing paths give a file error instead of "Cra has no tool ...".
        #expect(openFailure(["/tmp/userdir/missing.html"]) == "File not found: /tmp/userdir/missing.html")
        #expect(openFailure(["./missing.html"]) == "File not found: ./missing.html")
        #expect(openFailure(["open", "missing.html"]) == "File not found: missing.html")
        #expect(openFailure(["file:///tmp/userdir/missing.html"]) == "File not found: file:///tmp/userdir/missing.html")
        #expect(openFailure(["/tmp/userdir/report.html", "/tmp/userdir/missing.html"]) == "File not found: /tmp/userdir/missing.html")

        // Malformed or disallowed URL schemes are rejected cleanly.
        #expect(openFailure(["https://"]) == "Invalid URL: https://")
        #expect(openFailure(["http://"]) == "Invalid URL: http://")
        #expect(openFailure(["file://remotehost/tmp/userdir/report.html"]) == "Invalid URL: file://remotehost/tmp/userdir/report.html")
        #expect(openFailure(["cra://"]) == "Invalid URL: cra://")
        #expect(openFailure(["ext+container:"]) == "Invalid URL: ext+container:")
        #expect(openFailure(["cra-boost:"]) == "Invalid URL: cra-boost:")
        #expect(openFailure(["cra-boost://"]) == "Invalid URL: cra-boost://")
        #expect(openFailure(["cra-easel:"]) == "Invalid URL: cra-easel:")
        #expect(openFailure(["cra-easel://"]) == "Invalid URL: cra-easel://")
        #expect(openFailure(["javascript:alert(1)"]) == "Cra can't open URLs with the javascript: scheme.")
        #expect(openFailure(["data:text/html,hi"]) == "Cra can't open URLs with the data: scheme.")
        #expect(openFailure(["ftp://example.com"]) == "Cra can't open URLs with the ftp: scheme.")

        // Mistyped tool names still produce the usual tool suggestion.
        #expect(openFailure(["tab_opne"]) == "Cra has no tool tab_opne. Did you mean tab_open? `cra tools` lists them.")
        #expect(openFailure(["page.read"]) == "Cra has no tool page.read. Did you mean page_read? `cra tools` lists them.")
        #expect(openFailure(["frobnicate"]) == "Cra has no tool frobnicate. `cra tools` lists them.")

        // Opening targets never sends MCP JSON-RPC requests.
        let sampleURL = try #require(URL(string: "https://example.com"))
        #expect(MCPCommandLine.requests(for: .open([sampleURL])).isEmpty)
        #expect(MCPCommandLine.openResultJSON(for: [sampleURL]) == #"{"opened":["https://example.com"]}"#)
    }

    @Test func openInvocationOptionsAndAmbientEnv() throws {
        let existing: Set<String> = ["/work/report.html"]
        func invoke(_ words: [String], env: [String: String] = [:]) -> Result<MCPCommandLine.Invocation, MCPCommandLine.Failure> {
            MCPCommandLine.invocation(words, environment: env, currentDirectory: "/work",
                                      homeDirectory: "/tmp/userdir", fileExists: { existing.contains($0) })
        }

        // Ambient MCP env vars (even invalid ones) never block opening a file or URL directly.
        let ambient = try invoke(["./report.html"], env: [
            "CRA_SESSION": "bad name",
            "CRA_SESSION_KEEP": "not-a-number",
            "CRA_COMPACT": "1",
        ]).get()
        #expect(ambient.command == .open([URL(fileURLWithPath: "/work/report.html")]))
        #expect(!ambient.json)

        // --json works with direct and explicit open.
        let asJSON = try invoke(["--json", "https://example.com"]).get()
        #expect(asJSON.json)
        #expect(asJSON.command == .open([try #require(URL(string: "https://example.com"))]))
        let explicitJSON = try invoke(["--json", "open", "./report.html"]).get()
        #expect(explicitJSON.json)
        #expect(explicitJSON.command == .open([URL(fileURLWithPath: "/work/report.html")]))

        // Explicit MCP-only flags are rejected for direct and explicit open.
        for bad in [
            ["--session", "work", "./report.html"],
            ["--keep", "60", "./report.html"],
            ["--timeout", "10", "https://example.com"],
            ["--no-wait", "open", "./report.html"],
            ["--compact", "open", "https://example.com"],
        ] {
            guard case .failure(let err) = invoke(bad) else {
                Issue.record("Expected MCP flag rejection for \(bad)")
                continue
            }
            #expect(err.message.contains("apply to MCP commands, not opening files or URLs"))
        }
    }

    @Test func builtInSubcommandsAcceptTrailingJSONAndCompact() throws {
        let jsonCases: [([String], MCPCommandLine.Command)] = [
            (["help", "--json"], .help),
            (["help", "page_read", "--json"], .usage("page_read")),
            (["-h", "--json"], .help),
            (["--help", "--json"], .help),
            (["tools", "--json"], .tools(schema: false)),
            (["tools", "--schema", "--json"], .tools(schema: true)),
            (["tools", "-h", "--json"], .usage("tools")),
            (["tools", "--help", "--json"], .usage("tools")),
            (["open", "-h", "--json"], .usage("open")),
            (["open", "--help", "--json"], .usage("open")),
            (["schema", "page_read", "--json"], .schema("page_read")),
            (["doctor", "--mcp", "--json"], .doctorMCP),
            (["sessions", "--json"], .sessions),
            (["close", "--json"], .close(session: nil)),
            (["close", "research", "--json"], .close(session: "research")),
            (["keepalive", "60", "--json"], .keepalive(session: nil, seconds: 60)),
            (["keepalive", "research", "60", "--json"], .keepalive(session: "research", seconds: 60)),
            (["skill", "--json"], .skill),
            (["install", "--json"], .install),
            (["open", "https://example.com", "--json"], .open([try #require(URL(string: "https://example.com"))])),
        ]
        for (words, expected) in jsonCases {
            let inv = try MCPCommandLine.invocation(words, environment: [:],
                                                    currentDirectory: "/work", homeDirectory: "/tmp/userdir",
                                                    fileExists: { _ in false }).get()
            #expect(inv.command == expected && inv.json && !inv.compact, "failed for \(words)")
        }

        // Trailing --compact matches leading --compact (and overrides CRA_COMPACT=0).
        let compactCases: [([String], MCPCommandLine.Command)] = [
            (["tools", "--compact"], .tools(schema: false)),
            (["doctor", "--mcp", "--compact"], .doctorMCP),
            (["skill", "--compact"], .skill),
            (["sessions", "--compact"], .sessions),
            (["help", "--compact"], .help),
        ]
        for (words, expected) in compactCases {
            let inv = try MCPCommandLine.invocation(words, environment: ["CRA_COMPACT": "0"],
                                                    currentDirectory: "/work", homeDirectory: "/tmp/userdir",
                                                    fileExists: { _ in false }).get()
            #expect(inv.command == expected && !inv.json && inv.compact, "failed for \(words)")
        }

        // Precedence: --json always wins over --compact regardless of order.
        for words in [
            ["tools", "--compact", "--json"],
            ["tools", "--json", "--compact"],
            ["--json", "tools", "--compact"],
            ["--compact", "tools", "--json"],
        ] {
            let inv = try MCPCommandLine.invocation(words, environment: ["CRA_COMPACT": "1"]).get()
            #expect(inv.command == .tools(schema: false) && inv.json && !inv.compact, "failed for \(words)")
        }

        // Duplicate flags remain idempotent (matching the leading option loop).
        for words in [["tools", "--json", "--json"], ["--json", "tools", "--json"]] {
            let inv = try MCPCommandLine.invocation(words, environment: [:]).get()
            #expect(inv.command == .tools(schema: false) && inv.json && !inv.compact, "failed for \(words)")
        }
        for words in [["tools", "--compact", "--compact"], ["--compact", "tools", "--compact"]] {
            let inv = try MCPCommandLine.invocation(words, environment: [:]).get()
            #expect(inv.command == .tools(schema: false) && !inv.json && inv.compact, "failed for \(words)")
        }
    }

    @Test func trailingJSONFailurePropagationAndNonTrailingRejection() {
        let existing: Set<String> = ["/work/report.html", "/work/--json"]
        func invoke(_ words: [String], env: [String: String] = [:], files: Set<String> = ["/work/report.html"])
            -> Result<MCPCommandLine.Invocation, MCPCommandLine.Failure> {
            MCPCommandLine.invocation(words, environment: env, currentDirectory: "/work",
                                      homeDirectory: "/tmp/userdir", fileExists: { files.contains($0) })
        }

        // Built-in failures and leading-option failures with trailing --json propagate Failure.json == true.
        let jsonTrueFailures: [([String], [String: String])] = [
            (["doctor", "--bad", "--json"], [:]),
            (["tools", "--unknown", "--json"], [:]),
            (["close", "../bad", "--json"], [:]),
            (["schema", "--json"], [:]),
            (["doctor", "--json"], [:]),
            (["help", "--unknown", "--json"], [:]),
            (["doctor", "--mcp", "--json"], ["CRA_SESSION": "../bad"]),
            (["tools", "--json"], ["CRA_SESSION_KEEP": "bad"]),
            (["--bad", "tools", "--json"], [:]),
            (["--timeout", "0", "doctor", "--mcp", "--json"], [:]),
            (["--bad", "-h", "--json"], [:]),
            (["--bad", "--help", "--json"], [:]),
            (["--bad", "tools", "--json", "--compact"], [:]),
            (["--bad", "open", "https://example.com", "--json"], [:]),
        ]
        for (words, env) in jsonTrueFailures {
            guard case .failure(let err) = invoke(words, env: env) else {
                Issue.record("expected failure for \(words) with env \(env)")
                continue
            }
            #expect(err.json, "expected Failure.json == true for \(words) with env \(env)")
        }

        // Leading-option failures where trailing --json is NOT a subcommand option keep Failure.json == false.
        let jsonFalseLeadingFailures: [([String], Set<String>)] = [
            (["--bad", "tabs_list", "--json"], ["/work/report.html"]),
            (["--timeout", "0", "tabs_list", "--json"], ["/work/report.html"]),
            (["--bad", "open", "--", "--json"], existing),
            (["--bad", "open", "--json"], existing),
            (["--bad", "doctor", "--json", "--mcp"], ["/work/report.html"]),
            (["--bad", "./report.html", "--json"], ["/work/report.html"]),
        ]
        for (words, files) in jsonFalseLeadingFailures {
            guard case .failure(let err) = invoke(words, files: files) else {
                Issue.record("expected failure for \(words)")
                continue
            }
            #expect(!err.json, "expected Failure.json == false for \(words)")
        }

        // Non-trailing / extra-trailing subcommand flags remain rejected with Failure.json == false.
        for words in [
            ["doctor", "--json", "--mcp"],
            ["tools", "--json", "--schema"],
            ["doctor", "--mcp", "--json", "--bad"],
            ["schema", "--json", "page_read"],
            ["help", "--json", "page_read"],
        ] {
            guard case .failure(let err) = invoke(words) else {
                Issue.record("expected failure for \(words)")
                continue
            }
            #expect(!err.json, "expected Failure.json == false for \(words)")
            if words == ["doctor", "--json", "--mcp"] {
                #expect(err.message == "Usage: cra [--json] doctor --mcp")
            }
        }

        // Tool call argument parsing remains strictly unchanged.
        for (words, prefix) in [
            (["tabs_list", "--json"], "--json: arguments are name=value."),
            (["tabs_list", "--compact"], "--compact: arguments are name=value."),
        ] {
            guard case .failure(let err) = invoke(words) else {
                Issue.record("expected failure for \(words)")
                continue
            }
            #expect(!err.json && err.message.hasPrefix(prefix), "unexpected failure for \(words): \(err)")
        }

        // Direct open targets remain excluded from trailing flag peeling.
        for words in [["./report.html", "--json"], ["https://example.com", "--json"]] {
            guard case .failure(let err) = invoke(words) else {
                Issue.record("expected failure for \(words)")
                continue
            }
            #expect(!err.json && err.message == "File not found: --json", "unexpected failure for \(words): \(err)")
        }
    }

    @Test func openTrailingFlagsRespectDashDashAndLiteralFilenames() throws {
        let withLiteral: Set<String> = ["/work/report.html", "/work/--json", "/work/-h"]
        let withoutLiteral: Set<String> = ["/work/report.html"]
        func invoke(_ words: [String], env: [String: String] = [:], files: Set<String>)
            -> Result<MCPCommandLine.Invocation, MCPCommandLine.Failure> {
            MCPCommandLine.invocation(words, environment: env, currentDirectory: "/work",
                                      homeDirectory: "/tmp/userdir", fileExists: { files.contains($0) })
        }

        // After `--`, nothing is peeled even when it looks like `--json`.
        let dashDash = try invoke(["open", "--", "--json"], files: withLiteral).get()
        #expect(dashDash.command == .open([URL(fileURLWithPath: "/work/--json")]) && !dashDash.json)
        let dashDashTwo = try invoke(["open", "--", "-h", "--json"], files: withLiteral).get()
        #expect(dashDashTwo.command == .open([URL(fileURLWithPath: "/work/-h"), URL(fileURLWithPath: "/work/--json")]) && !dashDashTwo.json)

        // When a literal file named `--json` exists, `open` does not peel it.
        let literalOnly = try invoke(["open", "--json"], files: withLiteral).get()
        #expect(literalOnly.command == .open([URL(fileURLWithPath: "/work/--json")]) && !literalOnly.json)
        let literalSecond = try invoke(["open", "./report.html", "--json"], files: withLiteral).get()
        #expect(literalSecond.command == .open([URL(fileURLWithPath: "/work/report.html"), URL(fileURLWithPath: "/work/--json")]) && !literalSecond.json)

        // When `./--json` exists and `--compact` does not, peeling stops at `--json` and rejects `--compact` with json: false.
        guard case .failure(let literalThenCompact) = invoke(["open", "--json", "--compact"], files: withLiteral) else {
            Issue.record("expected rejection for open --json --compact")
            return
        }
        #expect(!literalThenCompact.json && literalThenCompact.message.contains("apply to MCP commands"))

        // When `./--json` does not exist, `open --json` peels `--json` and returns JSON usage error.
        guard case .failure(let openNoTarget) = invoke(["open", "--json"], files: withoutLiteral) else {
            Issue.record("expected usage failure for open --json")
            return
        }
        #expect(openNoTarget.json && openNoTarget.message == "Usage: cra open <file-or-url> [...]")

        // Trailing --json succeeds with bad ambient MCP env vars (matching leading --json).
        let ambient = try invoke(["open", "./report.html", "--json"], env: [
            "CRA_SESSION": "bad name",
            "CRA_SESSION_KEEP": "not-a-number",
            "CRA_COMPACT": "1",
        ], files: withoutLiteral).get()
        #expect(ambient.command == .open([URL(fileURLWithPath: "/work/report.html")]) && ambient.json)

        // Trailing --compact is rejected for open, with json: true when combined with trailing --json.
        for (words, expectJSON) in [
            (["open", "--compact"], false),
            (["open", "./report.html", "--compact"], false),
            (["open", "./report.html", "--compact", "--json"], true),
        ] {
            guard case .failure(let err) = invoke(words, files: withoutLiteral) else {
                Issue.record("expected rejection for \(words)")
                continue
            }
            #expect(err.json == expectJSON && err.message.contains("apply to MCP commands"), "failed for \(words): \(err)")
        }
    }

}
