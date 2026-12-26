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
          {"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work","active":true,"owned":false},
          {"id":"T2","title":"Mail","url":"https://mail.example.com","space":"Work","selected":true,"owned":true,"blocker":{"kind":"permission"}},
          {"id":"T3","title":"Scratch","url":"https://example.com/tmp","windowless":true,"owned":true}
        ]
        """#
        let formatted = MCPCommandLineCompact.format(tool: "tabs_list", text: raw)
        #expect(formatted.contains("[Work]"))
        #expect(formatted.contains("T1 [active] Docs | https://example.com/docs"))
        #expect(formatted.contains("T2 [selected,owned,blocker] Mail | https://mail.example.com"))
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
        #expect(bigDeltaCompact.contains("of 250 changes; pass --json"))
        #expect(!bigDeltaCompact.contains("maxElements"))
        #expect(bigDeltaCompact.utf8.count <= MCPCommandLineCompact.defaultSnapshotByteLimit + 200)

        let bigDeltaExplicit = MCPCommandLineCompact.format(tool: "page_snapshot", text: bigDeltaRaw, argumentsJSON: #"{"tabId":"T1","maxElements":250}"#)
        #expect(bigDeltaExplicit.contains("[e-add-250]"))
        #expect(!bigDeltaExplicit.contains("of 250 changes"))
    }

    @Test func changingMaxElementsTriggersScopeMismatch() throws {
        var history = MCPSnapshotHistory(prefix: "test")
        let snap: [String: Any] = [
            "url": "https://example.com",
            "document": "d1",
            "frames": 0,
            "contentTrust": "untrusted",
            "truncated": false,
            "elements": [["role": "button", "name": "Save", "ref": "e-1"]],
        ]
        let first = history.apply(snapshot: snap, scope: MCPSnapshotDiff.Scope(maxElements: 600), since: nil, compact: false)
        let cursor = try #require(first["snapshotId"] as? String)
        let second = history.apply(snapshot: snap, scope: MCPSnapshotDiff.Scope(maxElements: 100), since: cursor, compact: false)
        #expect(second["diffFallback"] as? String == "scope_mismatch")
    }

    @Test func pageSnapshotDecodesCompactRowArraysAndEmptyElements() throws {
        let payload: [String: Any] = [
            "title": "Compact Page",
            "url": "https://example.com/compact",
            "snapshotId": "s-abc-1",
            "columns": ["role", "name", "ref", "attrs"],
            "elements": [
                ["button", "Submit", "e1"],
                ["StaticText", "Plain label", NSNull()],
                ["checkbox", "Opt in", "e2", ["checked": false, "disabled": true, "level": 2]],
                ["Iframe", "Widget", NSNull(), ["frame": 1, "crossSite": "Content of another site: use page_screenshot and x/y."]],
            ],
            "truncated": false,
        ]
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        let formatted = MCPCommandLineCompact.format(tool: "page_snapshot", text: raw)
        #expect(formatted.contains("Compact Page (https://example.com/compact) [s-abc-1]"))
        #expect(formatted.contains(#"- button "Submit" [e1]"#))
        #expect(formatted.contains(#"- StaticText "Plain label""#))
        #expect(!formatted.contains("<null>"))
        #expect(formatted.contains(#"- checkbox "Opt in" [e2] checked=false disabled l2"#))
        #expect(formatted.contains(#"- Iframe "Widget" f1 crossSite"#))

        // Custom column order
        let customCols: [String: Any] = [
            "url": "https://example.com/custom",
            "columns": ["name", "role", "attrs", "ref"],
            "elements": [
                ["Go", "link", ["expanded": false, "required": true], "e9"],
            ],
        ]
        let customRaw = String(decoding: try JSONSerialization.data(withJSONObject: customCols), as: UTF8.self)
        let customFormatted = MCPCommandLineCompact.format(tool: "page_snapshot", text: customRaw)
        #expect(customFormatted.contains(#"- link "Go" [e9] expanded=false required"#))

        // Empty elements array formats cleanly (does not return raw JSON)
        let empty: [String: Any] = [
            "url": "https://example.com/empty",
            "columns": ["role", "name", "ref", "attrs"],
            "elements": [] as [[Any]],
        ]
        let emptyRaw = String(decoding: try JSONSerialization.data(withJSONObject: empty), as: UTF8.self)
        #expect(MCPCommandLineCompact.format(tool: "page_snapshot", text: emptyRaw) == "https://example.com/empty")
    }

    @Test func pageSnapshotPreservesNotesFalseBooleansAndCrossSiteInFullAndDelta() throws {
        let full: [String: Any] = [
            "title": "Workspace",
            "url": "https://example.com/ws",
            "notes": ["site": "example.com", "text": "Line 1\nLine 2", "more": "site_notes get for all of it"],
            "elements": [
                ["role": "button", "name": "Menu", "ref": "e1", "expanded": false],
                ["role": "Iframe", "name": "Embed", "crossSite": "Content of another site: use page_screenshot and x/y."],
            ],
        ]
        let fullRaw = String(decoding: try JSONSerialization.data(withJSONObject: full), as: UTF8.self)
        let fullOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: fullRaw)
        #expect(fullOut.hasPrefix("Workspace (https://example.com/ws)\n[notes (example.com): Line 1 Line 2 (site_notes get for all of it)]\n"))
        #expect(fullOut.contains(#"- button "Menu" [e1] expanded=false"#))
        #expect(fullOut.contains(#"- Iframe "Embed" crossSite"#))

        // Delta changed from expanded: true -> false must emit expanded=false.
        let delta: [String: Any] = [
            "snapshotId": "s-abc-2",
            "url": "https://example.com/ws",
            "changed": [
                ["role": "button", "name": "Menu", "ref": "e1", "expanded": false, "previous": ["expanded": true]],
            ],
        ]
        let deltaRaw = String(decoding: try JSONSerialization.data(withJSONObject: delta), as: UTF8.self)
        let deltaOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: deltaRaw)
        #expect(deltaOut.contains(#"~ button "Menu" [e1] expanded=false (was expanded=true)"#))
    }

    @Test func pageSnapshotPreservesServerTruncationSummaryAcrossLocalAndFullOutput() throws {
        let many: [[String: Any]] = (1...300).map { i in
            ["role": "link", "name": "Very descriptive catalog entry item number \(i) on page", "ref": "e-\(i)"]
        }
        // Locally truncated AND server truncated with hint + totalMatched + omittedRoles.
        let payload: [String: Any] = [
            "url": "https://example.com/big",
            "elements": many,
            "truncated": true,
            "truncatedBy": "elements",
            "nextOffset": 300,
            "hint": "Cut off at 300 elements. Pass offset=300 to continue.",
            "totalMatched": 1200,
            "omittedRoles": ["link": 190, "StaticText": 410, "button": 190],
        ]
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        let localCut = MCPCommandLineCompact.format(tool: "page_snapshot", text: raw, argumentsJSON: #"{"tabId":"T1"}"#)
        let localShown = localCut.split(separator: "\n").filter { $0.hasPrefix("- link ") }.count
        #expect(localShown > 0 && localShown < 300)
        #expect(localCut.contains("[showing \(localShown) of 300 elements; narrow with interactive=true viewport=true query=... or pass offset=\(localShown), maxElements=... / --json]"))
        #expect(localCut.contains("[server truncated]"))
        #expect(!localCut.contains("offset=300"))
        #expect(!localCut.contains("nextOffset=300"))
        #expect(localCut.contains("[totalMatched=1200; omitted: StaticText 410, button 190, link 190]"))

        // Locally truncated with server truncated=true and nextOffset but NO hint.
        var noHint = payload
        noHint.removeValue(forKey: "hint")
        let noHintRaw = String(decoding: try JSONSerialization.data(withJSONObject: noHint), as: UTF8.self)
        let noHintOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: noHintRaw, argumentsJSON: #"{"tabId":"T1"}"#)
        let noHintShown = noHintOut.split(separator: "\n").filter { $0.hasPrefix("- link ") }.count
        #expect(noHintShown == localShown)
        #expect(noHintOut.contains("pass offset=\(noHintShown), maxElements=... / --json"))
        #expect(noHintOut.contains("[server truncated]"))
        #expect(!noHintOut.contains("offset=300"))
        #expect(!noHintOut.contains("nextOffset=300"))
        #expect(noHintOut.contains("[totalMatched=1200; omitted: StaticText 410, button 190, link 190]"))

        // Not locally truncated: still emits hint + summary (and handles totalMatched-only & omittedRoles-only).
        let notLocal = MCPCommandLineCompact.format(tool: "page_snapshot", text: raw, argumentsJSON: #"{"tabId":"T1","maxElements":600}"#)
        #expect(!notLocal.contains("showing "))
        #expect(notLocal.contains("[Cut off at 300 elements. Pass offset=300 to continue.]"))
        #expect(notLocal.contains("[totalMatched=1200; omitted: StaticText 410, button 190, link 190]"))

        let onlyTotal: [String: Any] = [
            "url": "https://example.com/t",
            "elements": [["role": "button", "name": "Ok", "ref": "e1"]],
            "totalMatched": 42,
        ]
        let onlyTotalRaw = String(decoding: try JSONSerialization.data(withJSONObject: onlyTotal), as: UTF8.self)
        #expect(MCPCommandLineCompact.format(tool: "page_snapshot", text: onlyTotalRaw).contains("[totalMatched=42]"))

        let onlyRoles: [String: Any] = [
            "url": "https://example.com/r",
            "elements": [["role": "button", "name": "Ok", "ref": "e1"]],
            "omittedRoles": ["button": 5],
        ]
        let onlyRolesRaw = String(decoding: try JSONSerialization.data(withJSONObject: onlyRoles), as: UTF8.self)
        #expect(MCPCommandLineCompact.format(tool: "page_snapshot", text: onlyRolesRaw).contains("[omitted: button 5]"))
    }

    @Test func tabsSearchAppendsTruncationFooterWhenTruncated() {
        let truncated = #"""
        {"tabs":[{"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work"}],"count":12,"returned":1,"truncated":true}
        """#
        let out = MCPCommandLineCompact.format(tool: "tabs_search", text: truncated)
        #expect(out.contains("T1 Docs | https://example.com/docs"))
        #expect(out.hasSuffix("\n[showing 1 of 12 tabs; pass limit=... or --json]"))

        // Falls back to tabs.count when returned is omitted.
        let noReturned = #"""
        {"tabs":[{"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work"}],"count":5,"truncated":true}
        """#
        #expect(MCPCommandLineCompact.format(tool: "tabs_search", text: noReturned).hasSuffix("\n[showing 1 of 5 tabs; pass limit=... or --json]"))

        // Non-truncated search omits footer.
        let complete = #"""
        {"tabs":[{"id":"T1","title":"Docs","url":"https://example.com/docs","space":"Work"}],"count":1,"returned":1,"truncated":false}
        """#
        #expect(!MCPCommandLineCompact.format(tool: "tabs_search", text: complete).contains("showing "))

        // Empty tabs with truncated=true keeps the truncation footer.
        let emptyTruncated = #"{"tabs":[],"count":5,"returned":0,"truncated":true}"#
        #expect(MCPCommandLineCompact.format(tool: "tabs_search", text: emptyTruncated) == "No tabs.\n[showing 0 of 5 tabs; pass limit=... or --json]")

        // Non-empty tabs without valid IDs (order.isEmpty) with truncated=true also keeps footer.
        let noIDsTruncated = #"{"tabs":[{"title":"Broken"}],"count":5,"returned":0,"truncated":true}"#
        #expect(MCPCommandLineCompact.format(tool: "tabs_search", text: noIDsTruncated) == "No tabs.\n[showing 0 of 5 tabs; pass limit=... or --json]")

        // Boolean returned/count are ignored rather than bridged as 1.
        let boolFields = #"{"tabs":[{"id":"T1","title":"Docs"}],"count":true,"returned":true,"truncated":true}"#
        #expect(MCPCommandLineCompact.format(tool: "tabs_search", text: boolFields).hasSuffix("\n[showing 1 of 1 tabs; pass limit=... or --json]"))
    }

    @Test func pageSnapshotEdgeCasesRejectNullAndBoolNumbersAndMalformedRows() throws {
        // Locally truncated with truncated=false and nextOffset=null must NOT emit [server truncated].
        let many: [[String: Any]] = (1...300).map { i in
            ["role": "link", "name": "Very descriptive catalog entry item number \(i) on page", "ref": "e-\(i)"]
        }
        let nullNext: [String: Any] = [
            "url": "https://example.com/null-next",
            "elements": many,
            "truncated": false,
            "nextOffset": NSNull(),
        ]
        let nullNextRaw = String(decoding: try JSONSerialization.data(withJSONObject: nullNext), as: UTF8.self)
        let nullNextOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: nullNextRaw)
        #expect(nullNextOut.contains("of 300 elements"))
        #expect(!nullNextOut.contains("[server truncated]"))

        // Boolean nextOffset/totalMatched/omittedRoles must not be coerced to 1.
        let boolMeta: [String: Any] = [
            "url": "https://example.com/bool-meta",
            "elements": many,
            "truncated": false,
            "nextOffset": true,
            "totalMatched": true,
            "omittedRoles": ["button": true],
        ]
        let boolMetaRaw = String(decoding: try JSONSerialization.data(withJSONObject: boolMeta), as: UTF8.self)
        let boolMetaOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: boolMetaRaw)
        #expect(!boolMetaOut.contains("[server truncated"))
        #expect(!boolMetaOut.contains("totalMatched="))
        #expect(!boolMetaOut.contains("omitted:"))

        // Non-dict attrs, shorter/longer columns, and NSNumber(0) vs Bool(false) distinction.
        let trickyRows: [String: Any] = [
            "url": "https://example.com/tricky",
            "columns": ["role", "name", "ref", "attrs"],
            "elements": [
                ["button", "NonDictAttrs", "e1", "oops"],
                ["link", "ShortRow"],
                ["checkbox", "BoolVsZero", "e2", ["checked": false, "disabled": NSNumber(value: 0), "level": false, "frame": true]],
            ],
        ]
        let trickyRaw = String(decoding: try JSONSerialization.data(withJSONObject: trickyRows), as: UTF8.self)
        let trickyOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: trickyRaw)
        #expect(trickyOut == """
        https://example.com/tricky
        - button "NonDictAttrs" [e1]
        - link "ShortRow"
        - checkbox "BoolVsZero" [e2] checked=false disabled=0
        """)

        // Fewer columns than row elements safely ignores trailing extras.
        let shortCols: [String: Any] = [
            "url": "https://example.com/short-cols",
            "columns": ["role", "name"],
            "elements": [["button", "Extra", "ignored-ref", ["disabled": true]]],
        ]
        let shortColsRaw = String(decoding: try JSONSerialization.data(withJSONObject: shortCols), as: UTF8.self)
        #expect(MCPCommandLineCompact.format(tool: "page_snapshot", text: shortColsRaw) == "https://example.com/short-cols\n- button \"Extra\"")

        // Mixed/malformed elements fall back safely to raw JSON.
        let mixedRaw = #"{"url":"https://example.com/bad","elements":[{"role":"button","name":"Ok"},["button","Array"]]}"#
        #expect(MCPCommandLineCompact.format(tool: "page_snapshot", text: mixedRaw) == mixedRaw)
    }

    @Test func pageSnapshotLocalCutoffUsesCallerOffsetAndClampsInvalidOffsets() throws {
        let many: [[String: Any]] = (1...300).map { i in
            ["role": "link", "name": "Very descriptive catalog entry item number \(i) on page", "ref": "e-\(i)"]
        }
        let serverTruncatedPayload: [String: Any] = [
            "url": "https://example.com/paged",
            "elements": many,
            "truncated": true,
            "truncatedBy": "elements",
            "nextOffset": 350,
            "hint": "Cut off at 300 elements. Pass offset=350 to continue.",
            "totalMatched": 900,
        ]
        let serverTruncatedRaw = String(decoding: try JSONSerialization.data(withJSONObject: serverTruncatedPayload), as: UTF8.self)
        let paged = MCPCommandLineCompact.format(tool: "page_snapshot", text: serverTruncatedRaw, argumentsJSON: #"{"tabId":"T1","offset":50}"#)
        let shown = paged.split(separator: "\n").filter { $0.hasPrefix("- link ") }.count
        #expect(shown > 0 && shown < 300)
        #expect(paged.contains("pass offset=\(50 + shown), maxElements=... / --json"))
        #expect(paged.contains("[server truncated]"))
        #expect(!paged.contains("offset=350"))
        #expect(!paged.contains("nextOffset=350"))
        #expect(paged.contains("[totalMatched=900]"))

        // Non-server-truncated local cutoff also surfaces callerOffset + shown without [server truncated].
        let completePayload: [String: Any] = [
            "url": "https://example.com/complete",
            "elements": many,
            "truncated": false,
        ]
        let completeRaw = String(decoding: try JSONSerialization.data(withJSONObject: completePayload), as: UTF8.self)
        let completePaged = MCPCommandLineCompact.format(tool: "page_snapshot", text: completeRaw, argumentsJSON: #"{"tabId":"T1","offset":50}"#)
        let completeShown = completePaged.split(separator: "\n").filter { $0.hasPrefix("- link ") }.count
        #expect(completePaged.contains("pass offset=\(50 + completeShown), maxElements=... / --json"))
        #expect(!completePaged.contains("[server truncated]"))

        // Negative and boolean offsets clamp to 0.
        let negOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: completeRaw, argumentsJSON: #"{"tabId":"T1","offset":-10}"#)
        #expect(negOut.contains("pass offset=\(completeShown), maxElements=... / --json"))
        let boolOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: completeRaw, argumentsJSON: #"{"tabId":"T1","offset":true}"#)
        #expect(boolOut.contains("pass offset=\(completeShown), maxElements=... / --json"))
    }

    @Test func pageReadTruncatesByUTF16OnCharacterBoundaries() throws {
        let limit = MCPCommandLineCompact.defaultReadCharLimit
        func encode(_ text: String, nextOffset: Int? = nil) throws -> String {
            var payload: [String: Any] = ["text": text, "contentTrust": "untrusted"]
            if let nextOffset { payload["nextOffset"] = nextOffset }
            return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        }

        // Exact UTF-16 limit (4000 emoji = 8000 UTF-16 units) is not truncated.
        let exact = String(repeating: "🦊", count: limit / 2)
        let exactOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(exact), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(exactOut == exact)

        // 5000 emoji (5000 Characters, 10000 UTF-16 units) must truncate at 4000 emoji (8000 UTF-16 units).
        let manyEmoji = String(repeating: "🦊", count: (limit / 2) + 1000)
        let emojiOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(manyEmoji), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(emojiOut.hasPrefix(String(repeating: "🦊", count: limit / 2) + "\n"))
        #expect(!emojiOut.hasPrefix(String(repeating: "🦊", count: (limit / 2) + 1)))
        #expect(emojiOut.contains("truncated at \(limit) chars; pass offset=\(limit), maxChars=20000, or --json for more"))

        // Explicit maxChars bypasses local UTF-16 limit.
        let explicitEmoji = MCPCommandLineCompact.format(tool: "page_read", text: try encode(manyEmoji), argumentsJSON: #"{"tabId":"T1","maxChars":20000}"#)
        #expect(explicitEmoji == manyEmoji)

        // Surrogate pair crossing the limit backs off to a Character boundary.
        let prefix7999 = String(repeating: "a", count: limit - 1)
        let emojiCross = prefix7999 + "🦊b"
        let emojiCrossOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(emojiCross), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(emojiCrossOut.hasPrefix(prefix7999 + "\n"))
        #expect(!emojiCrossOut.contains("🦊"))
        #expect(emojiCrossOut.contains("pass offset=\(limit - 1), maxChars=20000"))

        // Non-zero callerOffset adds to the UTF-16 count; negative/bool offsets clamp to 0.
        let offsetOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(emojiCross), argumentsJSON: #"{"tabId":"T1","offset":120}"#)
        #expect(offsetOut.contains("pass offset=\(120 + limit - 1), maxChars=20000"))
        let negOffsetOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(emojiCross), argumentsJSON: #"{"tabId":"T1","offset":-5}"#)
        #expect(negOffsetOut.contains("pass offset=\(limit - 1), maxChars=20000"))
        let boolOffsetOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(emojiCross), argumentsJSON: #"{"tabId":"T1","offset":true}"#)
        #expect(boolOffsetOut.contains("pass offset=\(limit - 1), maxChars=20000"))

        // Combining mark sequence crossing the limit stays intact.
        let combiningCross = prefix7999 + "e\u{0301}z"
        let combiningOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(combiningCross), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(combiningOut.hasPrefix(prefix7999 + "\n"))
        #expect(!combiningOut.contains("e\u{0301}"))
        #expect(!combiningOut.contains("\u{0301}"))
        #expect(combiningOut.contains("pass offset=\(limit - 1), maxChars=20000"))

        // ZWJ family sequence (11 UTF-16 units) crossing the limit stays intact.
        let family = "👨‍👩‍👧‍👦"
        let prefix7995 = String(repeating: "a", count: limit - 5)
        let zwjCross = prefix7995 + family + "!"
        let zwjOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(zwjCross), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(zwjOut.hasPrefix(prefix7995 + "\n"))
        #expect(!zwjOut.contains("👨"))
        #expect(!zwjOut.contains("👩"))
        #expect(zwjOut.contains("pass offset=\(limit - 5), maxChars=20000"))

        // Single giant grapheme cluster alone is NOT locally truncated and falls through to serverNext.
        let giantCluster = "a" + String(repeating: "\u{0301}", count: limit + 5)
        let giantAloneOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(giantCluster, nextOffset: 9000), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(giantAloneOut.hasPrefix(giantCluster + "\n"))
        #expect(!giantAloneOut.contains("truncated at"))
        #expect(giantAloneOut.contains("[more available; pass offset=9000]"))

        // Single giant grapheme cluster followed by more text makes forward progress past the cluster.
        let giantThenTail = giantCluster + "TAIL_MARKER"
        let giantTailOut = MCPCommandLineCompact.format(tool: "page_read", text: try encode(giantThenTail), argumentsJSON: #"{"tabId":"T1"}"#)
        #expect(giantTailOut.hasPrefix(giantCluster + "\n"))
        #expect(!giantTailOut.contains("TAIL_MARKER"))
        #expect(giantTailOut.contains("pass offset=\(giantCluster.utf16.count), maxChars=20000"))
    }

    @Test func pageSnapshotFormatsExtendedAXStatesInFullCompactRowsAndDeltas() throws {
        // Full snapshot (dict rows): canonical stateKeys order, bool/string/null/false/number shapes, and quiet defaults.
        let full: [String: Any] = [
            "url": "https://example.com/form",
            "elements": [
                ["role": "button", "name": "Plain", "ref": "e-0"],
                [
                    "role": "textbox",
                    "name": "Email",
                    "ref": "e-1",
                    "required": true,
                    "readonly": true,
                    "invalid": "true",
                    "pressed": NSNull(),
                    "multiselectable": NSNull(),
                ],
                ["role": "textbox", "name": "Grammar", "ref": "e-2", "invalid": "grammar"],
                ["role": "textbox", "name": "Spelling", "ref": "e-3", "invalid": "spelling"],
                ["role": "button", "name": "Bold", "ref": "e-4", "pressed": "true"],
                ["role": "button", "name": "Italic", "ref": "e-5", "pressed": "false"],
                ["role": "button", "name": "Align", "ref": "e-6", "pressed": "mixed"],
                ["role": "listbox", "name": "Tags", "ref": "e-7", "multiselectable": true, "level": 2, "frame": 1],
                [
                    "role": "textbox",
                    "name": "Synthetic",
                    "ref": "e-8",
                    "readonly": false,
                    "multiselectable": false,
                    "invalid": NSNumber(value: 0),
                    "pressed": NSNumber(value: 1),
                ],
            ],
        ]
        let fullRaw = String(decoding: try JSONSerialization.data(withJSONObject: full), as: UTF8.self)
        let fullOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: fullRaw)
        let expectedFull = [
            "https://example.com/form",
            #"- button "Plain" [e-0]"#,
            #"- textbox "Email" [e-1] required readonly invalid=true"#,
            #"- textbox "Grammar" [e-2] invalid=grammar"#,
            #"- textbox "Spelling" [e-3] invalid=spelling"#,
            #"- button "Bold" [e-4] pressed=true"#,
            #"- button "Italic" [e-5] pressed=false"#,
            #"- button "Align" [e-6] pressed=mixed"#,
            #"- listbox "Tags" [e-7] multiselectable l2 f1"#,
            #"- textbox "Synthetic" [e-8] readonly=false invalid=0 pressed=1 multiselectable=false"#,
        ].joined(separator: "\n")
        #expect(fullOut == expectedFull)

        // compact=true row arrays unpack attrs through the same stateKeys formatter.
        let compactRows: [String: Any] = [
            "url": "https://example.com/compact",
            "columns": MCPSnapshotCompact.columns,
            "elements": [
                ["textbox", "Code", "e-c1", ["readonly": true, "invalid": "spelling"]],
                ["button", "Mute", "e-c2", ["pressed": "mixed"]],
                ["listbox", "Roles", "e-c3", ["multiselectable": true]],
            ],
        ]
        let compactRaw = String(decoding: try JSONSerialization.data(withJSONObject: compactRows), as: UTF8.self)
        let compactOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: compactRaw)
        let expectedCompact = [
            "https://example.com/compact",
            #"- textbox "Code" [e-c1] readonly invalid=spelling"#,
            #"- button "Mute" [e-c2] pressed=mixed"#,
            #"- listbox "Roles" [e-c3] multiselectable"#,
        ].joined(separator: "\n")
        #expect(compactOut == expectedCompact)

        // since= deltas preserve new AX states alongside (was ...) previous values.
        let delta: [String: Any] = [
            "snapshotId": "s-ax-2",
            "since": "s-ax-1",
            "url": "https://example.com/form",
            "added": [
                ["role": "button", "name": "Mixed", "ref": "e-add", "pressed": "mixed"],
            ],
            "changed": [
                ["role": "button", "name": "Bold", "ref": "e-prs", "pressed": "true", "previous": ["pressed": "false"]],
                ["role": "textbox", "name": "Code", "ref": "e-inv", "invalid": "spelling", "previous": ["invalid": NSNull()]],
                ["role": "textbox", "name": "Email", "ref": "e-ro", "readonly": true, "previous": ["readonly": NSNull()]],
                ["role": "listbox", "name": "Tags", "ref": "e-ms", "multiselectable": true, "previous": ["multiselectable": NSNull()]],
                ["role": "textbox", "name": "Editable", "ref": "e-clr", "previous": ["readonly": true]],
            ],
            "removed": [
                ["role": "listbox", "name": "Old", "ref": "e-rm", "multiselectable": true, "invalid": "true"],
            ],
        ]
        let deltaRaw = String(decoding: try JSONSerialization.data(withJSONObject: delta), as: UTF8.self)
        let deltaOut = MCPCommandLineCompact.format(tool: "page_snapshot", text: deltaRaw)
        let expectedDelta = [
            "https://example.com/form [s-ax-2]",
            #"+ button "Mixed" [e-add] pressed=mixed"#,
            #"~ button "Bold" [e-prs] pressed=true (was pressed=false)"#,
            #"~ textbox "Code" [e-inv] invalid=spelling (was invalid=null)"#,
            #"~ textbox "Email" [e-ro] readonly (was readonly=null)"#,
            #"~ listbox "Tags" [e-ms] multiselectable (was multiselectable=null)"#,
            #"~ textbox "Editable" [e-clr] (was readonly=true)"#,
            #"- listbox "Old" [e-rm] invalid=true multiselectable"#,
        ].joined(separator: "\n")
        #expect(deltaOut == expectedDelta)
    }
}
