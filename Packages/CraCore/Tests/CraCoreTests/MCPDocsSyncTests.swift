import CraCore
import Foundation
import Testing

/// Drift guards that cross-check `docs/mcp.md`, `MCPCommandLine.skill`, `MCPCommandLine.help` and
/// agent Settings UI sources against live `MCPProtocol`, `MCPCommandLine` and `MCPSettings` code.
struct MCPDocsSyncTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private static let sampleUUID = "8D4C0A4E-2B1F-4E43-9E1E-0A9C1C3B2A11"

    // MARK: 1. Docs & skill `cra ...` examples parse and pass protocol validation

    @Test func docsAndSkillCommandExamplesParseAndValidateAgainstProtocol() throws {
        let docs = try Self.readRepoFile("docs/mcp.md")
        let docsExamples = Self.extractShellExamples(from: docs, command: "cra")
        #expect(docsExamples.count >= 10, "expected >= 10 `cra ...` examples in docs/mcp.md, found \(docsExamples.count)")
        #expect(docsExamples.contains { $0.stdin != nil }, "expected at least one stdin (`-`) example in docs/mcp.md")

        for example in docsExamples {
            try Self.validate(example: example, source: "docs/mcp.md")
        }

        let skill = MCPCommandLine.skill(command: "cra")
        let skillExamples = Self.extractShellExamples(from: skill, command: "cra")
        let builtInExamples = MCPCommandLine.examples(in: skill, command: "cra")
        #expect(skillExamples.count >= builtInExamples.count && skillExamples.count >= 8,
                "expected >= 8 `cra ...` examples in MCPCommandLine.skill, found \(skillExamples.count)")

        for example in skillExamples {
            try Self.validate(example: example, source: "MCPCommandLine.skill")
        }
    }

    @Test func exampleExtractorHandlesContinuationsHeredocsAndPipes() throws {
        let sample = """
        ```sh
        cra page_click \\
          tabId=<id> \\
          ref=e12 # inline comment
        printf '%s' '{"tabId": "<tabId>", "ref": "e7", "text": "hello"}' | cra page_fill -
        cra page_fill - <<'EOF'
        {"tabId": "<id>", "ref": "e8", "text": "multi\\nline"}
        EOF
        ```
        """
        let examples = Self.extractShellExamples(from: sample, command: "cra")
        #expect(examples.count == 3, "extracted \(examples.count) examples: \(examples.map(\.raw))")
        for example in examples {
            try Self.validate(example: example, source: "extractor-self-test")
        }
    }

    // MARK: 2. Timeouts stay aligned with MCPProtocol.responseTimeout

    @Test func responseTimeoutsMatchDocumentation() throws {
        let batchTimeout = Self.responseTimeout(tool: "page_batch")
        #expect(batchTimeout == 600)

        let extendedTimeout = Self.responseTimeout(tool: "page_pdf")
        #expect(extendedTimeout == 120)
        for tool in MCPProtocol.inputTools.sorted() {
            #expect(Self.responseTimeout(tool: tool) == extendedTimeout, "\(tool) should use the extended timeout")
        }
        let extendedScreenshots: [[String: Any]] = [
            ["fullPage": true],
            ["ref": "e1"],
            ["selector": "#main"],
            ["format": "png"],
            ["nativeResolution": true],
        ]
        for args in extendedScreenshots {
            #expect(Self.responseTimeout(tool: "page_screenshot", arguments: args) == extendedTimeout,
                    "extended page_screenshot \(args) should use \(Int(extendedTimeout)) s")
        }

        let waitTimeout = Self.responseTimeout(tool: "page_wait")
        #expect(waitTimeout == MCPProtocol.waitResponseTimeout)
        #expect(waitTimeout == 45)

        let defaultTimeout = Self.responseTimeout(tool: "tabs_list")
        #expect(defaultTimeout == 20)
        #expect(Self.responseTimeout(tool: "page_screenshot") == defaultTimeout)
        #expect(Self.responseTimeout(tool: "page_screenshot", arguments: ["format": "jpeg"]) == defaultTimeout)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "start"]) == defaultTimeout)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "status"]) == defaultTimeout)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "resume"]) == defaultTimeout)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "cancel"]) == defaultTimeout)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "wait"]) == 35)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "wait", "timeoutMs": 1_000]) == 6)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "wait", "timeoutMs": 120_000]) == 125)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "wait", "timeoutMs": 1e30]) == 125)
        #expect(Self.responseTimeout(tool: "tab_handoff", arguments: ["action": "wait", "timeoutMs": -1e30]) == 6)
        #expect(Self.responseTimeout(tool: "browser_repl") == 40)
        #expect(Self.responseTimeout(tool: "browser_repl", arguments: ["timeoutMs": 1_000]) == 11)
        #expect(Self.responseTimeout(tool: "browser_repl", arguments: ["timeoutMs": 120_000]) == 130)
        #expect(Self.responseTimeout(tool: "browser_repl", arguments: ["timeoutMs": 1e30]) == 130)
        #expect(Self.responseTimeout(tool: "browser_repl", arguments: ["timeoutMs": -1e30]) == 11)
        #expect(Self.responseTimeout(method: "tools/list") == defaultTimeout)
        #expect(Self.responseTimeout(method: "ping") == defaultTimeout)

        let docs = try Self.readRepoFile("docs/mcp.md")
        let accessSection = try #require(Self.markdownSection(named: "Access and limits", in: docs),
                                         "docs/mcp.md is missing '## Access and limits'")
        let timeoutParagraph = try #require(
            accessSection.components(separatedBy: "\n\n").first { $0.contains("`page_batch`") && $0.contains("everything else") },
            "docs/mcp.md is missing the response timeout paragraph under Access and limits")
        let collapsed = Self.collapseWhitespace(timeoutParagraph)

        #expect(collapsed.contains("`page_batch` calls may run up to \(Int(batchTimeout)) seconds"),
                "page_batch timeout mismatch in docs/mcp.md: \(collapsed)")
        #expect(collapsed.contains("input calls, PDFs (`page_pdf`) and non-default screenshots (full-page, element, PNG or `nativeResolution=true`) up to \(Int(extendedTimeout)) seconds"),
                "extended timeout mismatch in docs/mcp.md: \(collapsed)")
        #expect(collapsed.contains("`page_wait` up to \(Int(waitTimeout)) seconds"),
                "page_wait timeout mismatch in docs/mcp.md: \(collapsed)")
        #expect(collapsed.contains("`browser_repl` up to `timeoutMs` + 10 s (11–130 s, default 40 s for a 30,000 ms script)"),
                "browser_repl timeout mismatch in docs/mcp.md: \(collapsed)")
        #expect(collapsed.contains("everything else \(Int(defaultTimeout))"),
                "default timeout mismatch in docs/mcp.md: \(collapsed)")

        // Guard against stale timeout figures returning in the timeout summary.
        #expect(!collapsed.contains("100 seconds"), "stale 100 s timeout found: \(collapsed)")
        #expect(!collapsed.contains("30 seconds"), "stale 30 s timeout found: \(collapsed)")

        // CLI default timeout outlasts page_batch and docs report both accurately.
        #expect(MCPCommandLine.defaultTimeout > batchTimeout)
        let collapsedDocs = Self.collapseWhitespace(docs)
        #expect(collapsedDocs.contains("default \(Int(MCPCommandLine.defaultTimeout)) s, more than page_batch's \(Int(batchTimeout))"))
    }

    // MARK: 3. Full tool catalog and gated switches stay synced with docs/mcp.md

    @Test func toolsAndGatedSwitchesMatchDocumentation() throws {
        let docs = try Self.readRepoFile("docs/mcp.md")
        let protocolTools = Set(MCPProtocol.tools.compactMap { $0["name"] as? String })
        #expect(!protocolTools.isEmpty)

        // Every tool in MCPProtocol.tools appears in docs/mcp.md and in the ## Tools table (and vice versa).
        for tool in protocolTools.sorted() {
            #expect(docs.contains("`\(tool)`"), "docs/mcp.md does not mention tool `\(tool)`")
        }

        let toolsSection = try #require(Self.markdownSection(named: "Tools", in: docs),
                                        "docs/mcp.md is missing '## Tools'")
        let tableText = toolsSection.components(separatedBy: "\n### ").first ?? toolsSection
        var tableTools: Set<String> = []
        for line in tableText.components(separatedBy: "\n") {
            guard line.hasPrefix("|"), !line.hasPrefix("| ---"), !line.hasPrefix("| Tool") else { continue }
            let columns = line.split(separator: "|", omittingEmptySubsequences: false)
            guard columns.count >= 2 else { continue }
            for match in Self.regexMatches(pattern: "`([a-z][a-z0-9_]+)`", in: String(columns[1])) {
                if match.count > 1 { tableTools.insert(match[1]) }
            }
        }
        let missingFromTable = protocolTools.subtracting(tableTools).sorted()
        let extraInTable = tableTools.subtracting(protocolTools).sorted()
        #expect(missingFromTable.isEmpty, "tools missing from docs/mcp.md ## Tools table: \(missingFromTable)")
        #expect(extraInTable.isEmpty, "unknown tools listed in docs/mcp.md ## Tools table: \(extraInTable)")

        // Every tool disabled when scripts/history/repl are off, plus page_network body=true, is documented under its gate.
        let allDisabled = MCPSettings(allowsScripts: false, allowsHistory: false, allowsRepl: false).disabledTools
        let scriptDisabled = MCPSettings(allowsScripts: false, allowsHistory: true, allowsRepl: true).disabledTools
        let historyDisabled = MCPSettings(allowsScripts: true, allowsHistory: false, allowsRepl: true).disabledTools
        let replDisabled = MCPSettings(allowsScripts: true, allowsHistory: true, allowsRepl: false).disabledTools
        #expect(!allDisabled.isEmpty)
        #expect(replDisabled == ["browser_repl"])
        #expect(allDisabled == scriptDisabled.union(historyDisabled).union(replDisabled))

        let accessSection = try #require(Self.markdownSection(named: "Access and limits", in: docs))
        let jsGateParagraph = try #require(
            accessSection.components(separatedBy: "\n\n").first {
                Self.collapseWhitespace($0).contains("Let agents run JavaScript in pages")
            },
            "docs/mcp.md Access and limits is missing the JavaScript gate explanation")
        for tool in scriptDisabled.sorted() {
            #expect(jsGateParagraph.contains("`\(tool)`"),
                    "docs/mcp.md JavaScript gate explanation does not mention `\(tool)`")
        }
        #expect(jsGateParagraph.contains("`page_network`") && jsGateParagraph.contains("`body=true`"),
                "docs/mcp.md JavaScript gate explanation does not mention `page_network` with `body=true`")
        let collapsedJSGate = Self.collapseWhitespace(jsGateParagraph)
        #expect(collapsedJSGate.contains("Let agents automate multiple browser actions") && collapsedJSGate.contains("`browser_repl`"),
                "docs/mcp.md Access and limits is missing the browser_repl gate explanation")

        let collapsedDocs = Self.collapseWhitespace(docs)
        for tool in historyDisabled.sorted() {
            let historyMention = docs.components(separatedBy: "\n\n").first {
                let text = Self.collapseWhitespace($0)
                return text.contains("`\(tool)`") && text.contains("Let agents read your history")
            }
            #expect(historyMention != nil, "docs/mcp.md does not document `\(tool)` under Let agents read your history")
            #expect(collapsedDocs.contains("`\(tool)`"))
        }
    }

    // MARK: 4. Zero-residue blacklist for legacy settings paths, stale UI labels & skill/help drift

    @Test func noLegacySettingsPathsOrStaleUILabelsRemain() throws {
        let blacklist: [(label: String, pattern: String)] = [
            ("Settings ▸ Agents (missing AI ▸)", #"Settings\s*▸\s*Agents\b"#),
            ("Add Cra to an agent", #"Add\s+Cra\s+to\s+an\s+agent"#),
            ("Other: (stale tile title)", #"(?:^|[\s|*(>`"'])Other:"#),
            ("pill's Stop", #"pill['’]s\s+Stop"#),
            ("Stop button on the pill", #"Stop\s+button\s+on\s+the\s+pill"#),
        ]

        let docs = try Self.readRepoFile("docs/mcp.md")
        let skill = MCPCommandLine.skill(command: "cra")
        let skillDev = MCPCommandLine.skill(command: "cra-dev")
        let help = MCPCommandLine.help

        var targets: [(name: String, content: String)] = [
            ("docs/mcp.md", docs),
            ("MCPCommandLine.skill(command: \"cra\")", skill),
            ("MCPCommandLine.help", help),
        ]
        for path in [
            "Sources/Cra/UI/Settings/AgentsPane.swift",
            "Sources/Cra/Services/MCPAgentInstaller.swift",
            "Sources/Cra/Services/MCPCommandLineSetup.swift",
            "Sources/Cra/Services/MCPConnection.swift",
        ] {
            let source = try Self.readRepoFile(path)
            targets.append((path + " (non-comment)", Self.stripSwiftComments(source)))
        }

        for target in targets {
            for rule in blacklist {
                let hits = Self.regexMatches(pattern: rule.pattern, in: target.content, caseInsensitive: true)
                #expect(hits.isEmpty, "stale phrase '\(rule.label)' found in \(target.name): \(hits.map { $0[0] })")
            }
        }

        // Single-page skill size cap and command-name substitution integrity.
        #expect(skill.utf8.count <= 4096, "MCPCommandLine.skill exceeds 4096 bytes (\(skill.utf8.count))")
        #expect(!skillDev.contains("\ncra "), "cra-dev skill leaks bare `\\ncra `")
        #expect(!skillDev.contains("`cra "), "cra-dev skill leaks bare `` `cra ``")
    }

    @Test func helpCoversSupportedOptionsAndSubcommands() throws {
        let help = MCPCommandLine.help

        // Cross-check every key subcommand and option accepted by `MCPCommandLine.invocation` against `help`.
        let probes: [(token: String, words: [String])] = [
            ("cra help <tool>", ["help", "page_read"]),
            ("-h", ["-h"]),
            ("--help", ["--help"]),
            ("cra tools", ["tools"]),
            ("--schema", ["tools", "--schema"]),
            ("cra schema <tool>", ["schema", "page_read"]),
            ("cra skill", ["skill"]),
            ("cra doctor --mcp", ["doctor", "--mcp"]),
            ("cra open", ["open", "https://example.com"]),
            ("cra install", ["install"]),
            ("cra sessions", ["sessions"]),
            ("cra keepalive", ["keepalive", "60"]),
            ("cra close", ["close"]),
            ("--json", ["--json", "tools"]),
            ("--compact", ["--compact", "tabs_list"]),
            ("--session", ["--session", "work", "tools"]),
            ("--keep", ["--keep", "60", "tools"]),
            ("--timeout", ["--timeout", "30", "tools"]),
            ("--no-wait", ["--no-wait", "tools"]),
            ("--version", ["--version"]),
        ]

        for probe in probes {
            let result = MCPCommandLine.invocation(probe.words, environment: [:])
            guard case .success = result else {
                Issue.record("MCPCommandLine.invocation unexpectedly rejected probe \(probe.words): \(result)")
                continue
            }
            #expect(help.contains(probe.token), "MCPCommandLine.help does not mention supported option/subcommand '\(probe.token)'")
        }
    }

    @Test func compactFormattingAndSessionNotesStaySynced() throws {
        let compactSamples: [(tool: String, raw: String)] = [
            ("tabs_list", #"[{"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work","active":true}]"#),
            ("tabs_search", #"{"tabs":[{"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work"}],"count":2,"returned":1,"truncated":true}"#),
            ("page_read", #"{"title":"Page","url":"https://example.com","text":"Hello world"}"#),
            ("page_snapshot", #"{"title":"Page","url":"https://example.com","elements":[{"role":"button","name":"Go","ref":"e1"}]}"#),
        ]
        for sample in compactSamples {
            let formatted = MCPCommandLineCompact.format(tool: sample.tool, text: sample.raw)
            #expect(formatted != sample.raw, "expected MCPCommandLineCompact to format '\(sample.tool)'")
        }
        let passthrough = #"{"tabId":"T1"}"#
        #expect(MCPCommandLineCompact.format(tool: "tab_open", text: passthrough) == passthrough)

        let docs = try Self.readRepoFile("docs/mcp.md")
        let shellSection = try #require(Self.markdownSection(named: "From a shell (`cra`)", in: docs),
                                        "docs/mcp.md is missing '## From a shell (`cra`)'")
        let surfaces: [(name: String, text: String)] = [
            ("MCPCommandLine.help", MCPCommandLine.help),
            ("MCPCommandLine.skill", MCPCommandLine.skill(command: "cra")),
            ("docs/mcp.md From a shell (`cra`)", shellSection),
        ]
        for surface in surfaces {
            #expect(surface.text.contains("--compact"), "\(surface.name) does not mention '--compact'")
            #expect(surface.text.contains("CRA_COMPACT"), "\(surface.name) does not mention 'CRA_COMPACT'")
            for sample in compactSamples {
                #expect(surface.text.contains(sample.tool), "\(surface.name) does not mention compact tool '\(sample.tool)'")
            }
            #expect(surface.text.contains("browser_headers"), "\(surface.name) does not mention 'browser_headers'")
            #expect(surface.text.contains("tab_handoff"), "\(surface.name) does not mention 'tab_handoff'")
            let collapsed = Self.collapseWhitespace(surface.text).lowercased()
            #expect(collapsed.contains("persistent mcp"),
                    "\(surface.name) does not note that tab_handoff requires a persistent MCP connection")
        }

        // Verify the --compact line/bullet itself lists every compacted tool (not just another section).
        let helpCompactLine = try #require(
            MCPCommandLine.help.components(separatedBy: "\n").first { $0.contains("--compact") },
            "MCPCommandLine.help is missing a --compact option line")
        let skillCompactLine = try #require(
            MCPCommandLine.skill(command: "cra").components(separatedBy: "\n").first { $0.contains("--compact") },
            "MCPCommandLine.skill is missing a --compact bullet")
        for sample in compactSamples {
            #expect(helpCompactLine.contains(sample.tool), "MCPCommandLine.help --compact line omits '\(sample.tool)'")
            #expect(skillCompactLine.contains(sample.tool), "MCPCommandLine.skill --compact bullet omits '\(sample.tool)'")
        }

        let collapsedShell = Self.collapseWhitespace(shellSection)
        #expect(collapsedShell.contains("8,000") && collapsedShell.contains("maxChars") && collapsedShell.contains("links=true"))
        #expect(collapsedShell.contains("9,000") && collapsedShell.contains("maxElements"))
        #expect(collapsedShell.contains("`--json`") && collapsedShell.contains("`true`") && collapsedShell.contains("`yes`"))
        #expect(collapsedShell.contains("cra --compact"))
    }

    // MARK: Helpers

    private struct ShellExample {
        let raw: String
        let words: [String]
        let stdin: String?
    }

    private static func validate(example: ShellExample, source: String) throws {
        let substitutedWords = example.words.map(Self.substitutePlaceholders)
        let substitutedStdin = example.stdin.map(Self.substitutePlaceholders)
        let parsed = MCPCommandLine.invocation(substitutedWords, environment: [:], stdin: { substitutedStdin },
                                               fileExists: { $0.hasSuffix("/report.html") })
        guard case .success(let invocation) = parsed else {
            Issue.record("\(source): failed to parse `\(example.raw)`: \(parsed)")
            return
        }
        if case .call(let toolName, let argumentsJSON) = invocation.command {
            let arguments = try #require(
                JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8)) as? [String: Any],
                "\(source): non-object JSON for `\(example.raw)`")
            let problem = MCPProtocol.problem(name: toolName, arguments: arguments)
            #expect(problem == nil, "\(source): MCPProtocol.problem rejected `\(example.raw)`: \(problem ?? "")")
        }
    }

    private static func substitutePlaceholders(_ text: String) -> String {
        text
            .replacingOccurrences(of: "<id from tab_open>", with: sampleUUID)
            .replacingOccurrences(of: "<tabId>", with: sampleUUID)
            .replacingOccurrences(of: "<id>", with: sampleUUID)
    }

    private static func responseTimeout(method: String = "tools/call", tool: String? = nil,
                                        arguments: [String: Any] = [:]) -> Double {
        var request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method]
        if let tool {
            request["params"] = ["name": tool, "arguments": arguments]
        }
        let data = (try? JSONSerialization.data(withJSONObject: request)) ?? Data()
        return MCPProtocol.responseTimeout(data)
    }

    private static func readRepoFile(_ relativePath: String) throws -> String {
        let url = root.appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func markdownSection(named heading: String, in markdown: String) -> String? {
        let marker = "## \(heading)"
        guard let start = markdown.range(of: marker) else { return nil }
        let after = markdown[start.upperBound...]
        if let next = after.range(of: "\n## ") {
            return String(after[..<next.lowerBound])
        }
        return String(after)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func regexMatches(pattern: String, in text: String, caseInsensitive: Bool = false) -> [[String]] {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { idx in
                let r = match.range(at: idx)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    /// Extracts `command ...` shell examples from fenced code blocks and 4-space indented Markdown code blocks,
    /// handling backslash continuations, heredocs (`<<EOF` / `<<'EOF'`), and `echo`/`printf ... | command ... -`.
    private static func extractShellExamples(from markdown: String, command: String) -> [ShellExample] {
        let blocks = codeBlocks(in: markdown)
        var examples: [ShellExample] = []

        for block in blocks {
            var idx = 0
            while idx < block.count {
                var line = block[idx].trimmingCharacters(in: .whitespaces)
                idx += 1
                if line.isEmpty || line.hasPrefix("#") { continue }

                // Join trailing backslash continuations.
                while line.hasSuffix("\\"), !line.hasSuffix("\\\\"), idx < block.count {
                    line = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
                    let next = block[idx].trimmingCharacters(in: .whitespaces)
                    idx += 1
                    line += " " + next
                }

                // Collect heredoc body if present (`<<EOF`, `<<'EOF'`, `<<"EOF"`, `<<-EOF`).
                var heredocBody: String?
                if let heredoc = extractHeredocSpec(from: line) {
                    line = heredoc.before
                    var bodyLines: [String] = []
                    while idx < block.count {
                        let candidate = block[idx]
                        idx += 1
                        let trimmed = heredoc.stripTabs
                            ? String(candidate.drop(while: { $0 == "\t" }))
                            : candidate
                        if trimmed.trimmingCharacters(in: .whitespaces) == heredoc.delimiter { break }
                        bodyLines.append(trimmed)
                    }
                    heredocBody = bodyLines.joined(separator: "\n")
                }

                let cleaned = stripInlineShellComment(line).trimmingCharacters(in: .whitespaces)
                guard !cleaned.isEmpty else { continue }

                if let piped = parsePipedCommand(cleaned, command: command) {
                    examples.append(ShellExample(raw: cleaned, words: piped.words, stdin: heredocBody ?? piped.stdin))
                } else if cleaned.hasPrefix(command + " ") {
                    let words = Array(shellWords(cleaned).dropFirst())
                    examples.append(ShellExample(raw: cleaned, words: words, stdin: heredocBody))
                }
            }
        }
        return examples
    }

    private static func codeBlocks(in markdown: String) -> [[String]] {
        let lines = markdown.components(separatedBy: "\n")
        var blocks: [[String]] = []
        var fenceChar: Character?
        var fenceLength = 0
        var currentBlock: [String] = []
        var inIndented = false
        var previousBlank = true

        func flush() {
            if !currentBlock.isEmpty {
                blocks.append(currentBlock)
                currentBlock = []
            }
        }

        for line in lines {
            if let openFence = fenceChar {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.allSatisfy({ $0 == openFence }) && trimmed.count >= fenceLength {
                    flush()
                    fenceChar = nil
                    fenceLength = 0
                    previousBlank = false
                } else {
                    currentBlock.append(line)
                }
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if inIndented { flush(); inIndented = false }
                let ch = trimmed.first!
                fenceChar = ch
                fenceLength = trimmed.prefix(while: { $0 == ch }).count
                previousBlank = false
                continue
            }

            let isIndented = line.hasPrefix("    ") || line.hasPrefix("\t")
            let isBlank = trimmed.isEmpty

            if inIndented {
                if isIndented {
                    currentBlock.append(stripOneIndent(line))
                } else if isBlank {
                    currentBlock.append("")
                } else {
                    flush()
                    inIndented = false
                }
            } else if previousBlank && isIndented {
                inIndented = true
                currentBlock.append(stripOneIndent(line))
            }

            previousBlank = isBlank
        }
        flush()
        return blocks
    }

    private static func stripOneIndent(_ line: String) -> String {
        if line.hasPrefix("    ") { return String(line.dropFirst(4)) }
        if line.hasPrefix("\t") { return String(line.dropFirst(1)) }
        return line
    }

    private static func extractHeredocSpec(from line: String) -> (before: String, delimiter: String, stripTabs: Bool)? {
        // Look for `<<` outside quotes.
        var quote: Character?
        var escaped = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if escaped { escaped = false; i += 1; continue }
            if quote == nil && ch == "\\" { escaped = true; i += 1; continue }
            if let open = quote {
                if ch == open { quote = nil }
                i += 1; continue
            }
            if ch == "'" || ch == "\"" { quote = ch; i += 1; continue }
            if ch == "<", i + 1 < chars.count, chars[i + 1] == "<" {
                let before = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                var j = i + 2
                var stripTabs = false
                if j < chars.count, chars[j] == "-" { stripTabs = true; j += 1 }
                while j < chars.count, chars[j] == " " || chars[j] == "\t" { j += 1 }
                var delim = ""
                if j < chars.count, chars[j] == "'" || chars[j] == "\"" {
                    let q = chars[j]; j += 1
                    while j < chars.count, chars[j] != q { delim.append(chars[j]); j += 1 }
                } else {
                    while j < chars.count, !chars[j].isWhitespace { delim.append(chars[j]); j += 1 }
                }
                guard !delim.isEmpty else { return nil }
                return (before, delim, stripTabs)
            }
            i += 1
        }
        return nil
    }

    /// Removes `# ...` trailing shell comments outside single/double quotes (preserving `#` inside words like `selector=#id`).
    private static func stripInlineShellComment(_ line: String) -> String {
        var quote: Character?
        var escaped = false
        var out = ""
        var prevIsSpace = true
        for ch in line {
            if escaped { out.append(ch); escaped = false; prevIsSpace = false; continue }
            if quote == nil && ch == "\\" { out.append(ch); escaped = true; prevIsSpace = false; continue }
            if let open = quote {
                out.append(ch)
                if ch == open { quote = nil }
                prevIsSpace = false
                continue
            }
            if ch == "'" || ch == "\"" {
                quote = ch; out.append(ch); prevIsSpace = false; continue
            }
            if ch == "#" && prevIsSpace { break }
            out.append(ch)
            prevIsSpace = ch.isWhitespace
        }
        return out
    }

    private static func parsePipedCommand(_ line: String, command: String) -> (words: [String], stdin: String)? {
        guard let pipeIdx = indexOfUnquotedPipe(in: line) else { return nil }
        let lhs = String(line[..<pipeIdx]).trimmingCharacters(in: .whitespaces)
        let rhs = String(line[line.index(after: pipeIdx)...]).trimmingCharacters(in: .whitespaces)
        guard rhs.hasPrefix(command + " ") else { return nil }

        let lhsWords = shellWords(lhs)
        guard let producer = lhsWords.first else { return nil }
        let stdin: String
        if producer == "echo" {
            let args = lhsWords.dropFirst().drop(while: { $0 == "-n" || $0 == "-e" || $0 == "-E" })
            stdin = args.joined(separator: " ")
        } else if producer == "printf" {
            let args = Array(lhsWords.dropFirst())
            if args.count >= 2 && (args[0] == "%s" || args[0] == "%s\\n") {
                stdin = args[1]
            } else if let first = args.first {
                stdin = first.replacingOccurrences(of: "\\n", with: "\n")
            } else {
                return nil
            }
        } else {
            return nil
        }

        let rhsWords = Array(shellWords(rhs).dropFirst())
        return (rhsWords, stdin)
    }

    private static func indexOfUnquotedPipe(in line: String) -> String.Index? {
        var quote: Character?
        var escaped = false
        var i = line.startIndex
        while i < line.endIndex {
            let ch = line[i]
            if escaped { escaped = false; i = line.index(after: i); continue }
            if quote == nil && ch == "\\" { escaped = true; i = line.index(after: i); continue }
            if let open = quote {
                if ch == open { quote = nil }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            } else if ch == "|" {
                return i
            }
            i = line.index(after: i)
        }
        return nil
    }

    private static func shellWords(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var started = false
        var escaped = false
        for ch in line {
            if escaped {
                current.append(ch); started = true; escaped = false; continue
            }
            if let open = quote {
                if open == "\"" && ch == "\\" { escaped = true; continue }
                if ch == open { quote = nil } else { current.append(ch) }
            } else if ch == "\\" {
                escaped = true; started = true
            } else if ch == "'" || ch == "\"" {
                quote = ch; started = true
            } else if ch.isWhitespace {
                if started || !current.isEmpty { words.append(current) }
                current = ""; started = false
            } else {
                current.append(ch)
            }
        }
        if started || !current.isEmpty { words.append(current) }
        return words
    }

    /// Strips Swift `//` line comments and nested `/* ... */` block comments while preserving string literals
    /// (so URLs like `"https://..."` remain intact).
    private static func stripSwiftComments(_ source: String) -> String {
        let chars = Array(source)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0
        var blockDepth = 0

        while i < n {
            if blockDepth > 0 {
                if chars[i] == "/" && i + 1 < n && chars[i + 1] == "*" {
                    blockDepth += 1; i += 2
                } else if chars[i] == "*" && i + 1 < n && chars[i + 1] == "/" {
                    blockDepth -= 1; i += 2
                } else {
                    if chars[i] == "\n" { out.append("\n") }
                    i += 1
                }
                continue
            }

            // Line comment
            if chars[i] == "/" && i + 1 < n && chars[i + 1] == "/" {
                i += 2
                while i < n && chars[i] != "\n" { i += 1 }
                continue
            }

            // Block comment start
            if chars[i] == "/" && i + 1 < n && chars[i + 1] == "*" {
                blockDepth = 1; i += 2; continue
            }

            // Raw or regular string literal (`#"..."#`, `"""..."""`, `"..."`)
            var hashes = 0
            while i + hashes < n && chars[i + hashes] == "#" { hashes += 1 }
            if i + hashes < n && chars[i + hashes] == "\"" {
                let isTriple = i + hashes + 2 < n && chars[i + hashes + 1] == "\"" && chars[i + hashes + 2] == "\""
                let openLen = hashes + (isTriple ? 3 : 1)
                for k in 0..<openLen { out.append(chars[i + k]) }
                i += openLen

                while i < n {
                    if chars[i] == "\\" && hashes == 0 && i + 1 < n {
                        out.append(chars[i]); out.append(chars[i + 1]); i += 2; continue
                    }
                    if chars[i] == "\"" {
                        let quoteLen = isTriple ? 3 : 1
                        let hasQuotes = !isTriple || (i + 2 < n && chars[i + 1] == "\"" && chars[i + 2] == "\"")
                        var hasHashes = true
                        if hasQuotes && hashes > 0 {
                            for h in 0..<hashes {
                                if i + quoteLen + h >= n || chars[i + quoteLen + h] != "#" {
                                    hasHashes = false; break
                                }
                            }
                        }
                        if hasQuotes && hasHashes {
                            for k in 0..<(quoteLen + hashes) { out.append(chars[i + k]) }
                            i += quoteLen + hashes
                            break
                        }
                    }
                    out.append(chars[i])
                    i += 1
                }
                continue
            }

            out.append(chars[i])
            i += 1
        }
        return out
    }
}
