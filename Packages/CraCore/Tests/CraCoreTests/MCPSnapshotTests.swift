import CoreFoundation
import CraCore
import Foundation
import Testing

struct MCPSnapshotTests {
    @Test func exactLimitsFitUntilAnotherElementMatches() {
        for size in [50, 200] { // 600 × 200 reaches both limits at once.
            var budget = MCPSnapshotBudget()
            let accepted = (0..<600).filter { _ in budget.accept(rowBytes: size) }
            #expect(accepted.count == 600)
            #expect(budget.cutoff == nil && budget.hint == nil)
            let extra = budget.accept(rowBytes: size)
            #expect(!extra && budget.cutoff == .elements)
            #expect(budget.hint?.hasPrefix("Cut off at 600 elements.") == true)
        }
    }

    @Test func byteLimitCountsOnlyAcceptedRows() {
        var budget = MCPSnapshotBudget()
        let accepted = (0..<300).filter { _ in budget.accept(rowBytes: 542) }
        #expect(accepted.count == 221)
        #expect(budget.cutoff == .bytes)
        #expect(budget.hint?.contains("120,000-byte limit after 221 elements") == true)
        let smaller = budget.accept(rowBytes: 1)
        #expect(!smaller)
    }

    @Test func oneByteOverBudget() {
        var budget = MCPSnapshotBudget()
        let first = budget.accept(rowBytes: 120_000)
        #expect(first && budget.cutoff == nil)
        let extra = budget.accept(rowBytes: 1)
        #expect(!extra && budget.cutoff == .bytes)
        #expect(budget.hint?.contains("after 1 element.") == true)
        var empty = MCPSnapshotBudget()
        let oversized = empty.accept(rowBytes: 120_001)
        #expect(!oversized && empty.cutoff == .bytes)
        #expect(empty.nextOffset == nil)
        #expect(empty.hint?.contains("after 0 elements") == true)
    }

    @Test func paginatesAcrossElementCutoffToExactBoundary() {
        var page1 = MCPSnapshotBudget(offset: 0)
        var emitted1: [Int] = []
        for index in 0..<1200 {
            if page1.skip() { continue }
            guard page1.accept(rowBytes: 50) else { break }
            emitted1.append(index)
        }
        #expect(emitted1 == Array(0..<600))
        #expect(page1.cutoff == .elements)
        #expect(page1.nextOffset == 600)
        #expect(page1.hint?.hasPrefix("Cut off at 600 elements.") == true)
        #expect(page1.hint?.contains("offset=600") == true)
        #expect(page1.hint?.contains("page changes") == true)

        var page2 = MCPSnapshotBudget(offset: page1.nextOffset!)
        var emitted2: [Int] = []
        for index in 0..<1200 {
            if page2.skip() { continue }
            guard page2.accept(rowBytes: 50) else { break }
            emitted2.append(index)
        }
        #expect(emitted2 == Array(600..<1200))
        #expect(page2.cutoff == nil)
        #expect(page2.nextOffset == nil)
        #expect(page2.hint == nil)
    }

    @Test func paginatesAcrossByteCutoffWithoutDuplicatesOrGaps() {
        let total = 300
        var offset = 0
        var collected: [Int] = []
        var pages = 0
        while true {
            pages += 1
            var budget = MCPSnapshotBudget(offset: offset)
            for index in 0..<total {
                if budget.skip() { continue }
                guard budget.accept(rowBytes: 542) else { break }
                collected.append(index)
            }
            if let next = budget.nextOffset {
                #expect(budget.cutoff == .bytes)
                #expect(next > offset)
                #expect(budget.hint?.contains("offset=\(next)") == true)
                offset = next
            } else {
                #expect(budget.cutoff == nil)
                #expect(budget.hint == nil)
                break
            }
        }
        #expect(pages == 2)
        #expect(collected == Array(0..<total))
    }

    @Test func noProgressOversizedRowOmitsNextOffsetAtAnyOffset() {
        var budget = MCPSnapshotBudget(offset: 5)
        for _ in 0..<5 { let skipped = budget.skip(); #expect(skipped) }
        let atOffset = budget.skip()
        #expect(!atOffset)
        let accepted = budget.accept(rowBytes: 120_001)
        #expect(!accepted)
        #expect(budget.cutoff == .bytes)
        #expect(budget.nextOffset == nil)
        #expect(budget.hint?.contains("after 0 elements") == true)
        #expect(budget.hint?.contains("cannot continue") == true)
    }

    @Test func pastEndOffsetReportsStalenessHintWithoutTruncation() {
        for (offset, total) in [(600, 600), (25, 10), (1, 0)] {
            var budget = MCPSnapshotBudget(offset: offset)
            for _ in 0..<total { let skipped = budget.skip(); #expect(skipped) }
            #expect(budget.cutoff == nil)
            #expect(budget.nextOffset == nil)
            #expect(budget.hint?.contains("Offset \(offset)") == true)
            #expect(budget.hint?.contains("offset=0") == true)
            #expect(budget.hint?.contains("page changes") == true)
        }
        let zeroEmpty = MCPSnapshotBudget(offset: 0)
        #expect(zeroEmpty.cutoff == nil && zeroEmpty.nextOffset == nil && zeroEmpty.hint == nil)
    }

    @Test func customMaxElementsPaginatesToExactBoundaryAndPreservesSingularHint() {
        var page1 = MCPSnapshotBudget(offset: 1, maxElements: 1)
        let skipped = page1.skip()
        #expect(skipped)
        let first = page1.accept(rowBytes: 50)
        let second = page1.accept(rowBytes: 50)
        #expect(first && !second)
        #expect(page1.cutoff == .elements)
        #expect(page1.nextOffset == 2)
        #expect(page1.hint?.hasPrefix("Cut off at 1 element.") == true)
        #expect(page1.hint?.contains("offset=2") == true)

        var exact = MCPSnapshotBudget(offset: 0, maxElements: 3)
        let exactAccepted = (0..<3).filter { _ in exact.accept(rowBytes: 50) }
        #expect(exactAccepted.count == 3)
        #expect(exact.cutoff == nil && exact.nextOffset == nil && exact.hint == nil)
    }

    @Test func byteLimitStillAppliesUnderCustomMaxElementsAndClampsBounds() {
        var byteCapped = MCPSnapshotBudget(offset: 0, maxElements: 10)
        let b1 = byteCapped.accept(rowBytes: 70_000)
        let b2 = byteCapped.accept(rowBytes: 70_000)
        #expect(b1 && !b2)
        #expect(byteCapped.cutoff == .bytes)
        #expect(byteCapped.nextOffset == 1)
        #expect(byteCapped.hint?.contains("120,000-byte limit after 1 element.") == true)

        var clampedLow = MCPSnapshotBudget(offset: 0, maxElements: 0)
        let c1 = clampedLow.accept(rowBytes: 10)
        let c2 = clampedLow.accept(rowBytes: 10)
        #expect(c1 && !c2)
        #expect(clampedLow.cutoff == .elements)

        var clampedHigh = MCPSnapshotBudget(offset: 0, maxElements: 999)
        let accepted = (0..<601).filter { _ in clampedHigh.accept(rowBytes: 10) }
        #expect(accepted.count == 600 && clampedHigh.cutoff == .elements)
    }

    private func decodeCompact(_ snapshot: [String: Any]) throws -> [String: Any] {
        #expect(snapshot["columns"] as? [String] == MCPSnapshotCompact.columns)
        let rows = try #require(snapshot["elements"] as? [[Any]])
        let elements: [[String: Any]] = try rows.map { row in
            #expect(row.count == 3 || row.count == 4)
            var item: [String: Any] = ["role": try #require(row[0] as? String), "name": try #require(row[1] as? String)]
            if let ref = row[2] as? String { item["ref"] = ref } else { #expect(row[2] is NSNull) }
            if row.count == 4 {
                let attrs = try #require(row[3] as? [String: Any])
                #expect(!attrs.isEmpty)
                for (key, value) in attrs { item[key] = value }
            }
            return item
        }
        var decoded = snapshot
        decoded.removeValue(forKey: "columns")
        decoded["elements"] = elements
        return decoded
    }

    @Test func compactEncodingIsReversibleAndShrinksMultiRowJSON() throws {
        let original: [String: Any] = [
            "url": "https://example.com/form",
            "elements": [
                ["role": "button", "name": "Submit", "ref": "e1"],
                ["role": "StaticText", "name": "Quote \"\\\n\t/ 标题 🦊\u{2028}\u{2029}"],
                ["role": "checkbox", "name": "Opt in", "ref": "e2", "checked": false, "disabled": false, "focused": true, "level": 0],
                ["role": "Iframe", "name": "External", "frame": 1, "crossSite": "Content of another site: use page_screenshot and x/y."],
            ] + (0..<80).map { i -> [String: Any] in
                i % 2 == 0 ? ["role": "button", "name": "Action \(i)", "ref": "e\(i + 10)"] : ["role": "StaticText", "name": "Row \(i)"]
            },
            "truncated": true,
            "truncatedBy": "bytes",
            "nextOffset": 84,
            "hint": "Cut off at the 120,000-byte limit after 84 elements.",
            "frames": 1,
            "contentTrust": "untrusted",
            "document": "loader-42",
            "notes": ["site": "example.com", "text": "Saved note"],
        ]
        let compact = MCPSnapshotCompact.encode(original)
        let rows = try #require(compact["elements"] as? [[Any]])
        #expect(rows[0].count == 3 && rows[1].count == 3 && rows[1][2] is NSNull && rows[2].count == 4 && rows[3].count == 4)
        let checkboxAttrs = try #require(rows[2][3] as? [String: Any])
        let checked = try #require(checkboxAttrs["checked"] as? NSNumber)
        #expect(CFGetTypeID(checked) == CFBooleanGetTypeID() && checked.boolValue == false)
        let defaultBytes = try JSONSerialization.data(withJSONObject: original, options: [.withoutEscapingSlashes]).count
        let compactData = try JSONSerialization.data(withJSONObject: compact, options: [.withoutEscapingSlashes])
        #expect(compactData.count < defaultBytes)
        let parsed = try #require(try JSONSerialization.jsonObject(with: compactData) as? [String: Any])
        let decoded = try decodeCompact(parsed)
        let canonical: (Any) throws -> Data = { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) }
        #expect(try canonical(decoded) == canonical(original))

        let empty: [String: Any] = ["url": "https://example.com/", "elements": [[String: Any]](), "truncated": false, "frames": 0, "contentTrust": "untrusted", "document": "d"]
        #expect(try canonical(try decodeCompact(MCPSnapshotCompact.encode(empty))) == canonical(empty))
    }

    private func metrics(x: Double = 0, y: Double = 0, w: Double = 800, h: Double = 500) -> [String: Any] {
        ["cssVisualViewport": ["pageX": x, "pageY": y, "clientWidth": w, "clientHeight": h]]
    }

    private func doc(
        frameIdIndex: Int,
        scrollX: Double = 0,
        scrollY: Double = 0,
        nodes: [(backend: Int, bounds: [Double], clientRect: [Double]?, childDoc: Int?)]
    ) -> [String: Any] {
        var contentIndex: [Int] = []
        var contentValue: [Int] = []
        for (i, node) in nodes.enumerated() {
            if let child = node.childDoc {
                contentIndex.append(i)
                contentValue.append(child)
            }
        }
        var nodeDict: [String: Any] = ["backendNodeId": nodes.map(\.backend)]
        if !contentIndex.isEmpty {
            nodeDict["contentDocumentIndex"] = ["index": contentIndex, "value": contentValue]
        }
        let layoutDict: [String: Any] = [
            "nodeIndex": Array(0..<nodes.count),
            "bounds": nodes.map(\.bounds),
            "clientRects": nodes.map { $0.clientRect ?? [] },
        ]
        return [
            "frameId": frameIdIndex,
            "scrollOffsetX": scrollX,
            "scrollOffsetY": scrollY,
            "nodes": nodeDict,
            "layout": layoutDict,
        ]
    }

    @Test func viewportPositiveAreaIntersectionRules() throws {
        let snap: [String: Any] = [
            "strings": ["main"],
            "documents": [doc(frameIdIndex: 0, nodes: [
                (1, [10, 10, 100, 40], nil, nil),      // fully inside
                (2, [790, 10, 40, 40], nil, nil),      // partially intersecting right edge
                (3, [-20, 490, 40, 40], nil, nil),     // partially intersecting left+bottom edge
                (4, [800, 10, 40, 40], nil, nil),      // touching right edge (0 area)
                (5, [10, 500, 40, 40], nil, nil),      // touching bottom edge (0 area)
                (6, [10, 10, 0, 40], nil, nil),        // zero width
                (7, [10, 10, 40, 0], nil, nil),        // zero height
                (8, [10, 900, 100, 40], nil, nil),     // below viewport
                (9, [1200, 10, 100, 40], nil, nil),    // right of viewport
            ])],
        ]
        let filter = try #require(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: metrics(), rootFrameID: "main"))
        #expect(filter.contains(backendNodeID: 1, frameID: "main"))
        #expect(filter.contains(backendNodeID: 2, frameID: "main"))
        #expect(filter.contains(backendNodeID: 3, frameID: "main"))
        for excluded in [4, 5, 6, 7, 8, 9, 999] {
            #expect(!filter.contains(backendNodeID: excluded, frameID: "main"))
        }
    }

    @Test func viewportTracksScrollHorizontalAndRejectsInvalidInputs() throws {
        let nodes: [(Int, [Double], [Double]?, Int?)] = [
            (1, [20, 20, 100, 40], nil, nil),          // top-left
            (2, [20, 1200, 100, 40], nil, nil),        // below fold
            (3, [1500, 1200, 100, 40], nil, nil),      // far bottom-right
            (4, [1420, 1210, 100, 40], nil, nil),      // fixed header projected at scrolled viewport
        ]
        let snap: [String: Any] = ["strings": ["main"], "documents": [doc(frameIdIndex: 0, scrollX: 1400, scrollY: 1100, nodes: nodes)]]
        let scrolled = try #require(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: metrics(x: 1400, y: 1100, w: 800, h: 500), rootFrameID: "main"))
        #expect(!scrolled.contains(backendNodeID: 1, frameID: "main"))
        #expect(!scrolled.contains(backendNodeID: 2, frameID: "main"))
        #expect(scrolled.contains(backendNodeID: 3, frameID: "main"))
        #expect(scrolled.contains(backendNodeID: 4, frameID: "main"))

        // Missing or mismatched geometry returns nil so callers fail explicitly instead of falling back.
        #expect(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: [:], rootFrameID: "main") == nil)
        #expect(MCPSnapshotViewport(domSnapshot: [:], layoutMetrics: metrics(), rootFrameID: "main") == nil)
        #expect(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: metrics(), rootFrameID: "other") == nil)
        let zeroViewport = try #require(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: metrics(w: 0, h: 500), rootFrameID: "main"))
        #expect(!zeroViewport.contains(backendNodeID: 1, frameID: "main"))
        #expect(!zeroViewport.frameHasVisibleArea(frameID: "main"))
    }

    @Test func viewportProjectsSameOriginAndNestedIframesWithCrossSiteOuterOnly() throws {
        // Main viewport: (0, 0, 800, 500).
        // Frame 1 at (100, 100, 320, 220) with 10px border (clientRect [10, 10, 300, 200]), scrolled by y=50.
        // Nested Frame 2 inside Frame 1 at (20, 100, 200, 120) -> visible slice in Frame 1 is y=[100, 250], so Frame 2 y=[0, 120] visible.
        // Offscreen Frame 3 at (100, 900, 300, 200) -> completely outside main viewport.
        // Cross-site iframe (no child doc) at (500, 100, 200, 100) -> outer box visible.
        let snap: [String: Any] = [
            "strings": ["main", "child1", "child2", "offscreen"],
            "documents": [
                doc(frameIdIndex: 0, nodes: [
                    (10, [100, 100, 320, 220], [10, 10, 300, 200], 1),
                    (11, [100, 900, 300, 200], [0, 0, 300, 200], 3),
                    (12, [500, 100, 200, 100], nil, nil),
                ]),
                doc(frameIdIndex: 1, scrollY: 50, nodes: [
                    (20, [10, 10, 80, 30], nil, nil),          // scrolled above child1 top (y=10..40 < scrollY=50)
                    (21, [10, 60, 80, 30], nil, nil),          // inside child1 visible window (y=50..250)
                    (22, [10, 260, 80, 30], nil, nil),         // below child1 visible window (y=260 > 250)
                    (23, [20, 100, 200, 120], [0, 0, 200, 120], 2),
                ]),
                doc(frameIdIndex: 2, nodes: [
                    (30, [10, 10, 50, 30], nil, nil),          // visible inside nested child2
                    (31, [10, 150, 50, 30], nil, nil),         // below nested child2 height (120)
                ]),
                doc(frameIdIndex: 3, nodes: [
                    (40, [10, 10, 50, 30], nil, nil),          // inside offscreen iframe
                ]),
            ],
        ]
        let filter = try #require(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: metrics(), rootFrameID: "main"))
        #expect(filter.contains(backendNodeID: 10, frameID: "main"))
        #expect(!filter.contains(backendNodeID: 11, frameID: "main"))
        #expect(filter.contains(backendNodeID: 12, frameID: "main"))
        #expect(filter.frameHasVisibleArea(frameID: "child1"))
        #expect(!filter.contains(backendNodeID: 20, frameID: "child1"))
        #expect(filter.contains(backendNodeID: 21, frameID: "child1"))
        #expect(!filter.contains(backendNodeID: 22, frameID: "child1"))
        #expect(filter.frameHasVisibleArea(frameID: "child2"))
        #expect(filter.contains(backendNodeID: 30, frameID: "child2"))
        #expect(!filter.contains(backendNodeID: 31, frameID: "child2"))
        #expect(!filter.frameHasVisibleArea(frameID: "offscreen"))
        #expect(!filter.contains(backendNodeID: 40, frameID: "offscreen"))
    }

    @Test func viewportFiltersBeforeOffsetAndBudget() throws {
        var nodes: [(Int, [Double], [Double]?, Int?)] = []
        for i in 1...650 {
            nodes.append((i, [10, 1000 + Double(i * 40), 100, 30], nil, nil))
        }
        nodes.append((701, [10, 20, 100, 30], nil, nil))
        nodes.append((702, [10, 70, 100, 30], nil, nil))
        nodes.append((703, [10, 120, 100, 30], nil, nil))
        let snap: [String: Any] = ["strings": ["main"], "documents": [doc(frameIdIndex: 0, nodes: nodes)]]
        let filter = try #require(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: metrics(), rootFrameID: "main"))

        var budget = MCPSnapshotBudget(offset: 1)
        var emitted: [Int] = []
        for node in nodes where filter.contains(backendNodeID: node.0, frameID: "main") {
            if budget.skip() { continue }
            guard budget.accept(rowBytes: 60) else { break }
            emitted.append(node.0)
        }
        #expect(emitted == [702, 703])
        #expect(budget.cutoff == nil)
        #expect(budget.nextOffset == nil)
    }

    @Test func viewportCalibratesRetinaLayoutScaleForBoundsScrollAndIframeClientRects() throws {
        // Simulates Retina 2x Blink output: cssVisualViewport & clientRects in CSS px,
        // while DOMSnapshot bounds, scrollOffset and contentWidth are 2x physical layout px.
        let retinaMetrics: [String: Any] = [
            "cssVisualViewport": ["pageX": 0.0, "pageY": 1000.0, "clientWidth": 800.0, "clientHeight": 500.0],
            "cssContentSize": ["width": 2200.0, "height": 2200.0],
            "cssLayoutViewport": ["clientWidth": 800.0, "clientHeight": 500.0],
            "layoutViewport": ["clientWidth": 1600.0, "clientHeight": 1000.0],
        ]
        var mainDoc = doc(frameIdIndex: 0, scrollY: 2000, nodes: [
            (1, [40, 40, 280, 80], nil, nil),                     // top (CSS y=20) -> offscreen
            (2, [1560, 2040, 160, 80], nil, nil),                 // partial right at CSS x=780, y=1020 -> visible
            (3, [1600, 2040, 160, 80], nil, nil),                 // touching right at CSS x=800 -> excluded
            (4, [520, 2300, 456, 296], [4, 4, 220, 140], 1),      // iframe with 4px CSS border
        ])
        mainDoc["contentWidth"] = 4400.0
        let snap: [String: Any] = [
            "strings": ["main", "child"],
            "documents": [
                mainDoc,
                doc(frameIdIndex: 1, scrollY: 400, nodes: [
                    (10, [20, 420, 200, 60], nil, nil),           // inside child visible window (2x y=400..680)
                    (11, [20, 20, 200, 60], nil, nil),            // scrolled above child top
                ]),
            ],
        ]
        let filter = try #require(MCPSnapshotViewport(domSnapshot: snap, layoutMetrics: retinaMetrics, rootFrameID: "main"))
        #expect(!filter.contains(backendNodeID: 1, frameID: "main"))
        #expect(filter.contains(backendNodeID: 2, frameID: "main"))
        #expect(!filter.contains(backendNodeID: 3, frameID: "main"))
        #expect(filter.contains(backendNodeID: 4, frameID: "main"))
        #expect(filter.contains(backendNodeID: 10, frameID: "child"))
        #expect(!filter.contains(backendNodeID: 11, frameID: "child"))
    }

    @Test func queryMatchesAllWordsAcrossNameAndRole() {
        #expect(MCPSnapshotQuery(nil).matches(name: "Submit", role: "button"))
        #expect(MCPSnapshotQuery("   ").matches(name: "Submit", role: "button"))
        let single = MCPSnapshotQuery("button")
        #expect(single.matches(name: "Save", role: "button"))
        #expect(!single.matches(name: "Save", role: "link"))
        let multi = MCPSnapshotQuery("express shipping")
        #expect(multi.matches(name: "Express Overnight Shipping", role: "button"))
        #expect(!multi.matches(name: "Express Delivery", role: "button"))
        let roleAndName = MCPSnapshotQuery("button cart")
        #expect(roleAndName.matches(name: "Add to Cart", role: "button"))
        #expect(!roleAndName.matches(name: "Add to Cart", role: "link"))
    }

    @Test func estimatedJSONBytesMatchesSerializedRowSize() throws {
        let rows: [[String: Any]] = [
            ["role": "button", "name": "Submit/Save", "ref": "e-1234-1", "level": NSNumber(value: 1)],
            ["role": "StaticText", "name": "Quote \"\\\n\t 标题 🦊\u{0001}"],
            ["role": "checkbox", "name": "Agree", "ref": "e-1234-2", "checked": true, "disabled": false, "level": 2],
            ["role": "Iframe", "name": "External", "frame": 1, "crossSite": "Content of another site"],
        ]
        for row in rows {
            let actual = try JSONSerialization.data(withJSONObject: row).count
            let estimated = MCPSnapshotBudget.estimatedJSONBytes(of: row)
            #expect(estimated == actual)
        }
    }

    @Test func truncatedHintMentionsAllNarrowingOptions() throws {
        var elementCapped = MCPSnapshotBudget(maxElements: 1)
        let firstAccepted = elementCapped.accept(rowBytes: 50)
        let secondAccepted = elementCapped.accept(rowBytes: 50)
        #expect(firstAccepted && !secondAccepted)
        let elementHint = try #require(elementCapped.hint)

        var byteCapped = MCPSnapshotBudget()
        let oversizedAccepted = byteCapped.accept(rowBytes: 120_001)
        #expect(!oversizedAccepted)
        let byteHint = try #require(byteCapped.hint)

        for hint in [elementHint, byteHint] {
            for option in ["rootRef", "selector", "viewport", "interactive", "query", "maxElements", "compact"] {
                #expect(hint.contains(option), "Truncated hint missing \(option): \(hint)")
            }
        }
    }

    @Test func truncationObservabilityIsNilWhenCompleteAndTracksCutoffCounts() {
        // Non-truncated snapshots emit nil metadata (zero noise / byte-identical).
        var complete = MCPSnapshotBudget(offset: 0, maxElements: 5)
        complete.recordOmitted(role: "button") // no-op before cutoff
        let completeAccepted = (0..<5).filter { _ in complete.accept(rowBytes: 50, role: "button") }
        #expect(completeAccepted.count == 5)
        #expect(complete.cutoff == nil)
        #expect(complete.totalMatched == nil)
        #expect(complete.omittedRoles == nil)

        // Past-end offset without cutoff also keeps totalMatched/omittedRoles nil.
        var pastEnd = MCPSnapshotBudget(offset: 10, maxElements: 5)
        let skippedPastEnd = (0..<3).filter { _ in pastEnd.skip() }
        #expect(skippedPastEnd.count == 3)
        pastEnd.recordOmitted(role: "link") // still no-op without cutoff
        #expect(pastEnd.cutoff == nil)
        #expect(pastEnd.totalMatched == nil)
        #expect(pastEnd.omittedRoles == nil)

        // Element cutoff with offset > 0: totalMatched == skipped + elements + omitted.
        var elementCut = MCPSnapshotBudget(offset: 2, maxElements: 3)
        let s1 = elementCut.skip()
        let s2 = elementCut.skip()
        let s3 = elementCut.skip()
        #expect(s1 && s2 && !s3)
        let elemAccepted = (0..<3).filter { _ in elementCut.accept(rowBytes: 50, role: "link") }
        #expect(elemAccepted.count == 3)
        let triggersCutoff = elementCut.accept(rowBytes: 50, role: "button") // triggers cutoff + records button
        let afterCutoff = elementCut.accept(rowBytes: 50, role: "ignored") // ignored after cutoff (no double-count)
        #expect(!triggersCutoff && !afterCutoff)
        elementCut.recordOmitted(role: "") // normalized to "unknown"
        elementCut.recordOmitted(role: "button")
        elementCut.recordOmitted(role: "StaticText")
        #expect(elementCut.cutoff == .elements)
        #expect(elementCut.nextOffset == 5)
        #expect(elementCut.totalMatched == 9) // 2 skipped + 3 accepted + 4 omitted
        #expect(elementCut.omittedRoles == ["button": 2, "unknown": 1, "StaticText": 1])

        // Byte cutoff with nil role increments totalMatched without populating omittedRoles.
        var byteCut = MCPSnapshotBudget(offset: 1, maxElements: 10)
        let bs = byteCut.skip()
        let b1 = byteCut.accept(rowBytes: 100_000, role: "article")
        let b2 = byteCut.accept(rowBytes: 30_000) // nil role
        let b3 = byteCut.accept(rowBytes: 10, role: "ignored") // no double-count
        #expect(bs && b1 && !b2 && !b3)
        #expect(byteCut.cutoff == .bytes)
        #expect(byteCut.totalMatched == 3) // 1 skipped + 1 accepted + 1 omitted
        #expect(byteCut.omittedRoles == nil)

        // Byte cutoff recording roles after cutoff.
        var byteCutRoles = MCPSnapshotBudget(offset: 0, maxElements: 10)
        let br1 = byteCutRoles.accept(rowBytes: 120_000, role: "main")
        let br2 = byteCutRoles.accept(rowBytes: 1, role: "link")
        #expect(br1 && !br2)
        byteCutRoles.recordOmitted(role: "StaticText")
        #expect(byteCutRoles.cutoff == .bytes)
        #expect(byteCutRoles.totalMatched == 3)
        #expect(byteCutRoles.omittedRoles == ["link": 1, "StaticText": 1])

        // maxElements == 1 failing .bytes on the very first row: nextOffset == nil, totalMatched == 1.
        var firstOversized = MCPSnapshotBudget(offset: 0, maxElements: 1)
        let fo1 = firstOversized.accept(rowBytes: 120_001, role: "article")
        #expect(!fo1)
        #expect(firstOversized.cutoff == .bytes)
        #expect(firstOversized.nextOffset == nil)
        #expect(firstOversized.totalMatched == 1)
        #expect(firstOversized.omittedRoles == ["article": 1])
    }

    @Test func omittedRolesCapsCardinalityAndFoldsTailIntoOtherSafely() {
        // Case 1: no existing "other" role -> top 9 kept + "other" = 10 keys, exact sum.
        var noOther = MCPSnapshotBudget(maxElements: 1)
        let n1 = noOther.accept(rowBytes: 10, role: "root")
        let count1 = 12
        let n2 = noOther.accept(rowBytes: 10, role: "r01")
        #expect(n1 && !n2)
        for i in 1...count1 {
            let role = String(format: "r%02d", i)
            let repeats = count1 + 1 - i // r01 has 12(+1), r02 has 11, ..., r12 has 1
            for _ in 0..<repeats { noOther.recordOmitted(role: role) }
        }
        let roles1 = noOther.omittedRoles!
        #expect(roles1.count == MCPSnapshotBudget.maxOmittedRoles)
        #expect(roles1.values.reduce(0, +) == (1...count1).reduce(0, +) + 1)
        #expect(roles1["r01"] == 13)
        #expect(roles1["r09"] == 4)
        #expect(roles1["other"] == 3 + 2 + 1) // r10 + r11 + r12
        #expect(roles1["r10"] == nil && roles1["r11"] == nil && roles1["r12"] == nil)

        // Case 2: "other" already in top entries -> never dropped or overwritten, keys <= maxOmittedRoles, exact sum.
        var otherInTop = MCPSnapshotBudget(maxElements: 1)
        let o1 = otherInTop.accept(rowBytes: 10, role: "root")
        let o2 = otherInTop.accept(rowBytes: 10, role: "other")
        #expect(o1 && !o2)
        for _ in 0..<19 { otherInTop.recordOmitted(role: "other") } // total "other" = 20
        for i in 1...11 {
            let role = String(format: "t%02d", i)
            let repeats = 12 - i // t01=11, ..., t10=2, t11=1
            for _ in 0..<repeats { otherInTop.recordOmitted(role: role) }
        }
        let roles2 = otherInTop.omittedRoles!
        let expectedSum2 = 20 + (1...11).reduce(0, +)
        #expect(roles2.count == MCPSnapshotBudget.maxOmittedRoles)
        #expect(roles2.values.reduce(0, +) == expectedSum2)
        #expect(roles2["other"] == 20 + 2 + 1) // preserved 20 + folded t10(2) + t11(1)
        #expect(roles2["t01"] == 11)
        #expect(roles2["t09"] == 3)
        #expect(roles2["t10"] == nil && roles2["t11"] == nil)

        // Case 3: "other" in tail -> merged with rest of tail into "other", keys == maxOmittedRoles, exact sum.
        var otherInTail = MCPSnapshotBudget(maxElements: 1)
        let z1 = otherInTail.accept(rowBytes: 10, role: "root")
        let z2 = otherInTail.accept(rowBytes: 10, role: "other") // total "other" = 1 (in tail)
        #expect(z1 && !z2)
        for i in 1...10 {
            let role = String(format: "z%02d", i)
            let repeats = 20 - i // z01=19, ..., z09=11, z10=10
            for _ in 0..<repeats { otherInTail.recordOmitted(role: role) }
        }
        let roles3 = otherInTail.omittedRoles!
        let expectedSum3 = 1 + (1...10).reduce(0) { $0 + (20 - $1) }
        #expect(roles3.count == MCPSnapshotBudget.maxOmittedRoles)
        #expect(roles3.values.reduce(0, +) == expectedSum3)
        #expect(roles3["z09"] == 11)
        #expect(roles3["other"] == 10 + 1) // z10 + original other
        #expect(roles3["z10"] == nil)
    }

    @Test func filterDropsLineBreakAndBlankOrInvisibleStaticTextOnly() {
        // LineBreak is always dropped regardless of name (empty, whitespace, or non-empty).
        for name in ["", "\n", " ", "\u{00A0}", "newline"] {
            #expect(MCPSnapshotFilter.shouldOmit(role: "LineBreak", name: name))
        }

        // StaticText with empty, ASCII whitespace, newlines, NBSP, Unicode spaces, or zero-width scalars.
        let invisibleStaticTexts = [
            "",
            " ",
            "   \t\r\n\u{000B}\u{000C}  ",
            "\u{0085}",              // NEL
            "\u{00A0}",              // NBSP
            "\u{00A0} \t\n\u{00A0}", // mixed NBSP and whitespace
            "\u{1680}",              // Ogham space mark
            "\u{2000}\u{2002}\u{2003}\u{2009}\u{200A}", // Unicode spaces
            "\u{2028}\u{2029}",      // line/paragraph separators
            "\u{202F}\u{205F}\u{3000}", // narrow NBSP, MMSP, ideographic space
            "\u{00AD}",              // soft hyphen
            "\u{200B}",              // ZWSP
            "\u{200C}",              // ZWNJ
            "\u{200D}",              // ZWJ
            "\u{2060}",              // Word Joiner
            "\u{FEFF}",              // BOM / ZWNBSP
            "\u{200B}\u{00A0}\u{200C}\u{200D}\u{2060}\u{FEFF}\u{00AD}\n", // combination
        ]
        for name in invisibleStaticTexts {
            #expect(MCPSnapshotFilter.shouldOmit(role: "StaticText", name: name), "Expected omit for StaticText \(name.debugDescription)")
        }

        // StaticText with any visible character is kept (including text containing NBSP, ZWSP, ZWJ emoji, CJK, punctuation, Braille blank).
        let visibleStaticTexts = [
            "Hello",
            " a ",
            "a\u{00A0}b",
            "co\u{00AD}op",
            "\u{200B}Hi\u{200B}",
            "0",
            ".",
            "-",
            "|",
            "·",
            "—",
            "标题",
            "👨‍👩‍👧‍👦",
            "👩🏽‍💻",
            "🏳️‍🌈",
            "🦊",
            "\u{2800}", // Braille blank: intentionally kept
            "\u{3164}", // Hangul filler: intentionally kept
        ]
        for name in visibleStaticTexts {
            #expect(!MCPSnapshotFilter.shouldOmit(role: "StaticText", name: name), "Expected keep for StaticText \(name.debugDescription)")
        }

        // Empty-named or whitespace-named non-text roles (controls, links, images, headings, iframes, etc.) are never dropped.
        for role in ["button", "link", "textbox", "searchbox", "combobox", "checkbox", "radio", "switch", "heading", "image", "img", "Iframe", "RootWebArea", "article", ""] {
            for name in ["", " ", "\u{00A0}", "\u{200B}", "Submit"] {
                #expect(!MCPSnapshotFilter.shouldOmit(role: role, name: name), "Expected keep for \(role) \(name.debugDescription)")
            }
        }
    }

    @Test func filterBeforeBudgetKeepsRealRowsOutOfCutoffAndPagination() {
        let nodes: [(role: String, name: String)] =
            (0..<400).flatMap { i in
                [
                    ("LineBreak", "\n"),
                    ("StaticText", ""),
                    ("StaticText", "\u{00A0}\u{200B}"),
                    ("StaticText", "Item \(i)"),
                ]
            }
        var budget = MCPSnapshotBudget(offset: 0, maxElements: 600)
        var kept: [(role: String, name: String)] = []
        for node in nodes where !MCPSnapshotFilter.shouldOmit(role: node.role, name: node.name) {
            if budget.cutoff != nil {
                budget.recordOmitted(role: node.role)
            } else if !budget.skip() {
                if budget.accept(rowBytes: 40, role: node.role) {
                    kept.append(node)
                }
            }
        }
        #expect(kept.count == 400)
        #expect(budget.cutoff == nil)
        #expect(budget.nextOffset == nil)
        #expect(budget.totalMatched == nil)
        #expect(budget.omittedRoles == nil)
    }

    @Test func snapshotPropertiesKeysAndNormalization() throws {
        #expect(MCPSnapshotProperties.stateKeys == [
            "checked", "selected", "expanded", "disabled", "focused", "required",
            "readonly", "invalid", "pressed", "multiselectable",
        ])
        #expect(MCPSnapshotProperties.keptKeys == Set(MCPSnapshotProperties.stateKeys).union(["level"]))

        // Unknown keys and NSNull are always dropped.
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "value", rawValue: "secret") == nil)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "unknown", rawValue: true) == nil)
        for key in MCPSnapshotProperties.keptKeys {
            #expect(MCPSnapshotProperties.normalizedValue(forProperty: key, rawValue: NSNull()) == nil,
                    "Expected NSNull to be dropped for \(key)")
        }

        // Existing 7 keys pass through unchanged (including false and 0).
        let existingFalse = MCPSnapshotProperties.normalizedValue(forProperty: "expanded", rawValue: false) as? NSNumber
        #expect(existingFalse != nil && CFGetTypeID(existingFalse!) == CFBooleanGetTypeID() && existingFalse!.boolValue == false)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "checked", rawValue: "false") as? String == "false")
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "selected", rawValue: false) as? Bool == false)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "disabled", rawValue: false) as? Bool == false)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "focused", rawValue: true) as? Bool == true)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "required", rawValue: false) as? Bool == false)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "level", rawValue: 0) as? Int == 0)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "level", rawValue: 3) as? Int == 3)

        // readonly & multiselectable: genuine JSON boolean true only.
        for key in ["readonly", "multiselectable"] {
            let fromBool = try #require(MCPSnapshotProperties.normalizedValue(forProperty: key, rawValue: true) as? NSNumber)
            #expect(CFGetTypeID(fromBool) == CFBooleanGetTypeID() && fromBool.boolValue == true)
            let fromNSBool = try #require(MCPSnapshotProperties.normalizedValue(forProperty: key, rawValue: NSNumber(value: true)) as? NSNumber)
            #expect(CFGetTypeID(fromNSBool) == CFBooleanGetTypeID() && fromNSBool.boolValue == true)
            let fromCFBool = try #require(MCPSnapshotProperties.normalizedValue(forProperty: key, rawValue: kCFBooleanTrue!) as? NSNumber)
            #expect(CFGetTypeID(fromCFBool) == CFBooleanGetTypeID() && fromCFBool.boolValue == true)

            let rejected: [Any] = [false, NSNumber(value: false), kCFBooleanFalse!, 1, 0, NSNumber(value: 1), 1.0, "true", "false", "", ["nested": true], [true]]
            for value in rejected {
                #expect(MCPSnapshotProperties.normalizedValue(forProperty: key, rawValue: value) == nil,
                        "Expected \(key) to reject \(value)")
            }
        }

        // invalid: normalized token allowlist {"true", "grammar", "spelling"}.
        for (raw, expected) in [("true", "true"), (" TRUE ", "true"), ("grammar", "grammar"), ("Grammar", "grammar"), ("spelling", "spelling"), ("\tSPELLING\n", "spelling")] {
            #expect(MCPSnapshotProperties.normalizedValue(forProperty: "invalid", rawValue: raw) as? String == expected)
        }
        let rejectedInvalid: [Any] = ["false", " FALSE ", "", "   ", "other", "none", "mixed", true, false, NSNumber(value: true), 1, 0, ["token": "true"], ["true"]]
        for value in rejectedInvalid {
            #expect(MCPSnapshotProperties.normalizedValue(forProperty: "invalid", rawValue: value) == nil,
                    "Expected invalid to reject \(value)")
        }

        // pressed: normalized tristate allowlist {"true", "false", "mixed"}.
        for (raw, expected) in [("true", "true"), (" True ", "true"), ("false", "false"), ("FALSE", "false"), ("mixed", "mixed"), ("\tmixed\n", "mixed")] {
            #expect(MCPSnapshotProperties.normalizedValue(forProperty: "pressed", rawValue: raw) as? String == expected)
        }
        let rejectedPressed: [Any] = ["none", "", "   ", "other", "grammar", true, false, NSNumber(value: true), NSNumber(value: false), 1, 0, ["state": "true"], ["mixed"]]
        for value in rejectedPressed {
            #expect(MCPSnapshotProperties.normalizedValue(forProperty: "pressed", rawValue: value) == nil,
                    "Expected pressed to reject \(value)")
        }
    }

    @Test func snapshotPropertiesStateStringCanonicalOrderAndCFBooleanFormatting() {
        #expect(MCPSnapshotProperties.stateString(for: ["role": "button", "name": "Plain", "ref": "e1"]) == "")
        #expect(MCPSnapshotProperties.stateString(for: ["role": "button", "name": "H1", "level": 2, "unknown": "x"]) == "")

        let row: [String: Any] = [
            "multiselectable": NSNumber(value: true),
            "pressed": "mixed",
            "invalid": "spelling",
            "readonly": kCFBooleanTrue!,
            "required": NSNumber(value: false),
            "focused": NSNumber(value: true),
            "disabled": NSNull(),
            "expanded": false,
            "checked": "true",
            "level": 3,
        ]
        #expect(MCPSnapshotProperties.stateString(for: row) == "checked=true, expanded=false, focused=true, required=false, readonly=true, invalid=spelling, pressed=mixed, multiselectable=true")

        // Ensure JSON-deserialized __NSCFBoolean values never stringify as "1"/"0".
        let jsonData = #"{"checked":true,"disabled":false,"readonly":true}"#.data(using: .utf8)!
        let parsed = try! JSONSerialization.jsonObject(with: jsonData) as! [String: Any]
        #expect(MCPSnapshotProperties.stateString(for: parsed) == "checked=true, disabled=false, readonly=true")

        // Numeric NSNumber values stay numeric rather than coercing to "true"/"false".
        #expect(MCPSnapshotProperties.stateString(for: ["checked": NSNumber(value: 1), "disabled": NSNumber(value: 0)]) == "checked=1, disabled=0")

        // Oversized strings (>64 UTF-8 bytes) are rejected cleanly.
        let oversized = String(repeating: " ", count: 65) + "true"
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "invalid", rawValue: oversized) == nil)
        #expect(MCPSnapshotProperties.normalizedValue(forProperty: "pressed", rawValue: oversized) == nil)
    }
}
