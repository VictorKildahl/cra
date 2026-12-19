import CraCore
import Foundation
import Testing

struct MCPCommandLineCompactTests {
    @Test func compactFlagAndEnvParseAndRespectJSONPrecedence() throws {
        let plain = try MCPCommandLine.invocation(["tabs_list"], environment: [:]).get()
        #expect(!plain.compact && !plain.json)

        let flagged = try MCPCommandLine.invocation(["--compact", "tabs_list"], environment: [:]).get()
        #expect(flagged.compact && !flagged.json)

        let fromEnv = try MCPCommandLine.invocation(["tabs_list"], environment: ["CRA_COMPACT": "1"]).get()
        #expect(fromEnv.compact && !fromEnv.json)

        let fromEnvTrue = try MCPCommandLine.invocation(["tabs_list"], environment: ["CRA_COMPACT": "true"]).get()
        #expect(fromEnvTrue.compact)

        let fromEnvZero = try MCPCommandLine.invocation(["tabs_list"], environment: ["CRA_COMPACT": "0"]).get()
        #expect(!fromEnvZero.compact)

        // --json always disables compact formatting so machine-readable JSON stays intact.
        let both = try MCPCommandLine.invocation(["--compact", "--json", "tabs_list"], environment: ["CRA_COMPACT": "1"]).get()
        #expect(both.json && !both.compact)
    }

    @Test func tabsListFormatsCompactlyGroupedBySpace() {
        let raw = #"""
        [
          {"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work","active":true},
          {"id":"T2","title":"Mail","url":"https://mail.example.com","space":"Work","selected":true,"blocker":{"kind":"permission"}},
          {"id":"T3","title":"Scratch","url":"https://example.com/tmp","windowless":true}
        ]
        """#
        let formatted = MCPCommandLineCompact.format(tool: "tabs_list", text: raw)
        #expect(formatted.contains("[Work]"))
        #expect(formatted.contains("T1 [active] Docs | https://example.com/docs"))
        #expect(formatted.contains("T2 [selected,blocker] Mail | https://mail.example.com"))
        #expect(formatted.contains("[Windowless]"))
        #expect(formatted.contains("T3 Scratch | https://example.com/tmp"))
        #expect(formatted.utf8.count < raw.utf8.count)
        #expect(MCPCommandLineCompact.format(tool: "tabs_list", text: "[]") == "No tabs.")
    }

    @Test func pageReadTruncatesByDefaultAndHonorsExplicitOverrides() {
        let longText = String(repeating: "a", count: MCPCommandLineCompact.defaultReadCharLimit + 500)
        let payload: [String: Any] = [
            "title": "Speed of light",
            "url": "https://en.wikipedia.org/wiki/Speed_of_light",
            "text": longText,
            "links": [["text": "Photon", "url": "https://en.wikipedia.org/wiki/Photon"]],
            "contentTrust": "untrusted",
        ]
        let raw = String(decoding: try! JSONSerialization.data(withJSONObject: payload), as: UTF8.self)

        // Default compact: truncates at defaultReadCharLimit and omits link dump.
        let compactDefault = MCPCommandLineCompact.format(tool: "page_read", text: raw, argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(compactDefault.hasPrefix("# Speed of light\nhttps://en.wikipedia.org/wiki/Speed_of_light\n\n"))
        #expect(compactDefault.contains("truncated at \(MCPCommandLineCompact.defaultReadCharLimit) chars"))
        #expect(compactDefault.contains("1 links omitted; pass links=true or --json"))

        // Explicit maxChars and links=true include full text and formatted links.
        let compactExplicit = MCPCommandLineCompact.format(tool: "page_read", text: raw, argumentsJSON: #"{"tabId":"T1","maxChars":20000,"links":true}"#)
        #expect(!compactExplicit.contains("truncated at"))
        #expect(compactExplicit.contains("Links:\n- Photon | https://en.wikipedia.org/wiki/Photon"))

        // Field readback (`added`) prints cleanly.
        let readback = MCPCommandLineCompact.format(tool: "page_read", text: #"{"added":"hello","contentTrust":"untrusted"}"#)
        #expect(readback == "hello")
    }

    @Test func pageSnapshotFormatsElementsAndEnforcesByteBudget() throws {
        var elements: [[String: Any]] = []
        for i in 1...400 {
            elements.append([
                "role": "link",
                "name": "Reference article number \(i) on physics",
                "ref": "e-\(i)",
                "focused": i == 1,
                "level": 2,
            ])
        }
        let payload: [String: Any] = [
            "title": "Physics",
            "url": "https://example.com/physics",
            "elements": elements,
        ]
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)

        let compact = MCPCommandLineCompact.format(tool: "page_snapshot", text: raw, argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(compact.hasPrefix("Physics (https://example.com/physics)\n"))
        #expect(compact.contains(#"- link "Reference article number 1 on physics" [e-1] focused l2"#))
        #expect(compact.contains("of 400 elements; narrow with interactive=true viewport=true"))
        #expect(compact.utf8.count <= MCPCommandLineCompact.defaultSnapshotByteLimit + 200)

        // Explicit maxElements disables the local byte ceiling.
        let explicit = MCPCommandLineCompact.format(tool: "page_snapshot", text: raw, argumentsJSON: #"{"tabId":"T1","maxElements":400}"#)
        #expect(explicit.contains("[e-400]"))
        #expect(!explicit.contains("of 400 elements"))
    }

    @Test func outputAppliesCompactOnlyWhenPlainAndSucceeded() throws {
        let reply: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 2,
            "result": [
                "content": [["type": "text", "text": #"[{"id":"T1","title":"Home","url":"https://example.com","space":"Main","active":true}]"#]],
                "isError": false,
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: reply)
        let compactPlain = MCPCommandLine.output(for: data, command: .call("tabs_list", arguments: "{}"), json: false, compact: true)
        #expect(compactPlain.outputs == [.text("[Main]\nT1 [active] Home | https://example.com")])

        let jsonMode = MCPCommandLine.output(for: data, command: .call("tabs_list", arguments: "{}"), json: true, compact: true)
        #expect(jsonMode.outputs == [.text(#"[{"id":"T1","title":"Home","url":"https://example.com","space":"Main","active":true}]"#)])
    }

    @Test func pageSnapshotFormatsSnapshotIdUnchangedDeltaAndFallback() throws {
        // Unchanged response
        let unchangedRaw = #"{"snapshotId":"s-a1b2c3d4-1","since":"s-a1b2c3d4-1","unchanged":true,"url":"https://example.com","frames":0,"contentTrust":"untrusted","document":"d1"}"#
        let unchangedFormatted = MCPCommandLineCompact.format(tool: "page_snapshot", text: unchangedRaw)
        #expect(unchangedFormatted == "https://example.com [s-a1b2c3d4-1]\n[unchanged]")

        // Delta response with added, changed (previous incl. NSNull and bool), removed, and reordered
        let delta: [String: Any] = [
            "snapshotId": "s-a1b2c3d4-2",
            "since": "s-a1b2c3d4-1",
            "url": "https://example.com",
            "frames": 0,
            "contentTrust": "untrusted",
            "document": "d1",
            "added": [["role": "button", "name": "New", "ref": "e-9"]],
            "changed": [["role": "button", "name": "Menu", "ref": "e-1", "expanded": true, "previous": ["expanded": false, "required": NSNull()]]],
            "removed": [["role": "link", "name": "Old", "ref": "e-2"]],
            "reordered": true,
        ]
        let deltaRaw = String(decoding: try JSONSerialization.data(withJSONObject: delta), as: UTF8.self)
        let deltaFormatted = MCPCommandLineCompact.format(tool: "page_snapshot", text: deltaRaw)
        #expect(deltaFormatted.contains("https://example.com [s-a1b2c3d4-2]"))
        #expect(deltaFormatted.contains(#"+ button "New" [e-9]"#))
        #expect(deltaFormatted.contains(#"~ button "Menu" [e-1] expanded (was expanded=false, required=null)"#))
        #expect(deltaFormatted.contains(#"- link "Old" [e-2]"#))
        #expect(deltaFormatted.contains("[reordered]"))

        // Full fallback response
        let fallback: [String: Any] = [
            "snapshotId": "s-a1b2c3d4-3",
            "since": "s-a1b2c3d4-1",
            "diffFallback": "navigated",
            "url": "https://example.com/next",
            "elements": [["role": "button", "name": "Go", "ref": "e-3"]],
        ]
        let fallbackRaw = String(decoding: try JSONSerialization.data(withJSONObject: fallback), as: UTF8.self)
        let fallbackFormatted = MCPCommandLineCompact.format(tool: "page_snapshot", text: fallbackRaw)
        #expect(fallbackFormatted.hasPrefix("https://example.com/next [s-a1b2c3d4-3]\n[diffFallback: navigated]\n"))
        #expect(fallbackFormatted.contains(#"- button "Go" [e-3]"#))

        // Delta byte budget truncation when maxElements is omitted
        let bigAdded: [[String: Any]] = (1...250).map { i in
            ["role": "link", "name": "Added workspace item number \(i) with descriptive title", "ref": "e-add-\(i)"]
        }
        let bigDelta: [String: Any] = [
            "snapshotId": "s-a1b2c3d4-4",
            "since": "s-a1b2c3d4-3",
            "url": "https://example.com/big",
            "added": bigAdded,
        ]
        let bigDeltaRaw = String(decoding: try JSONSerialization.data(withJSONObject: bigDelta), as: UTF8.self)
        let bigDeltaCompact = MCPCommandLineCompact.format(tool: "page_snapshot", text: bigDeltaRaw, argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(bigDeltaCompact.contains("of 250 changes; pass maxElements=... or --json"))
        #expect(bigDeltaCompact.utf8.count <= MCPCommandLineCompact.defaultSnapshotByteLimit + 200)

        let bigDeltaExplicit = MCPCommandLineCompact.format(tool: "page_snapshot", text: bigDeltaRaw, argumentsJSON: #"{"tabId":"T1","maxElements":250}"#)
        #expect(bigDeltaExplicit.contains("[e-add-250]"))
        #expect(!bigDeltaExplicit.contains("of 250 changes"))
    }
}
