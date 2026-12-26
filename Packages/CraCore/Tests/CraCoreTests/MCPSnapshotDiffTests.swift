import CoreFoundation
import CraCore
import Foundation
import Testing

struct MCPSnapshotDiffTests {
    private static func makeSnapshot(
        elements: [[String: Any]],
        document: String = "doc-1",
        url: String = "https://example.com/app",
        truncated: Bool = false,
        frames: Int = 0,
        rootRef: String? = nil,
        truncatedBy: String? = nil,
        nextOffset: Int? = nil,
        hint: String? = nil
    ) -> [String: Any] {
        var snapshot: [String: Any] = [
            "url": url,
            "elements": elements,
            "truncated": truncated,
            "frames": frames,
            "contentTrust": "untrusted",
            "document": document,
        ]
        if let rootRef { snapshot["rootRef"] = rootRef }
        if let truncatedBy { snapshot["truncatedBy"] = truncatedBy }
        if let nextOffset { snapshot["nextOffset"] = nextOffset }
        if let hint { snapshot["hint"] = hint }
        return snapshot
    }

    private static func makeRows(_ count: Int, prefix: String = "e-test") -> [[String: Any]] {
        (1...count).map { index in
            var row: [String: Any] = [
                "role": index % 5 == 0 ? "button" : "link",
                "name": "Workspace item \(index) documentation entry",
                "ref": "\(prefix)-\(index)",
            ]
            if index % 5 == 0 {
                row["expanded"] = false
            }
            if index % 7 == 0 {
                row["level"] = 2
            }
            return row
        }
    }

    private static func isJSONBool(_ value: Any?) -> Bool {
        guard let num = value as? NSNumber else { return false }
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private static func jsonBytes(_ object: [String: Any]) throws -> Int {
        try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]).count
    }

    // MARK: - Cursor issuance, deduplication, and unchanged

    @Test func initialCursorAndDeduplicationAcrossCompactAndTruncated() {
        var history = MCPSnapshotHistory(prefix: "abcd1234")
        let scope = MCPSnapshotDiff.Scope()
        let rows = Self.makeRows(5)
        let snap = Self.makeSnapshot(elements: rows)

        let first = history.apply(snapshot: snap, scope: scope, since: nil, compact: false)
        let cursor = first["snapshotId"] as? String
        #expect(cursor == "s-abcd1234-1")
        #expect(first["since"] == nil)
        #expect(first["diffFallback"] == nil)
        #expect(history.count == 1)

        // Calling again with compact=true on identical rows reuses the exact same snapshotId and slot.
        let secondCompact = history.apply(snapshot: snap, scope: scope, since: nil, compact: true)
        #expect(secondCompact["snapshotId"] as? String == "s-abcd1234-1")
        #expect(history.count == 1)

        // Truncated identical snapshots also deduplicate to a single lightweight marker.
        let truncatedSnap = Self.makeSnapshot(elements: rows, truncated: true, truncatedBy: "elements", nextOffset: 5, hint: "Cut off")
        let truncFirst = history.apply(snapshot: truncatedSnap, scope: scope, since: nil, compact: false)
        let truncCursor = truncFirst["snapshotId"] as? String
        #expect(truncCursor == "s-abcd1234-2")
        #expect(history.count == 2)

        let truncSecond = history.apply(snapshot: truncatedSnap, scope: scope, since: nil, compact: true)
        #expect(truncSecond["snapshotId"] as? String == "s-abcd1234-2")
        #expect(history.count == 2)

        // Passing the truncated cursor as since yields truncated fallback, not expired.
        let truncFollow = history.apply(snapshot: truncatedSnap, scope: scope, since: truncCursor, compact: false)
        #expect(truncFollow["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.truncated.rawValue)
        #expect(truncFollow["since"] as? String == truncCursor)
        #expect(truncFollow["snapshotId"] as? String == truncCursor)
    }

    @Test func unchangedPreservesCursorHandlesEmptyPageAndRefreshesLRU() {
        var history = MCPSnapshotHistory(maxEntries: 2, prefix: "11223344")
        let scope = MCPSnapshotDiff.Scope(interactive: true)
        let rowsA = Self.makeRows(3)
        let rowsB = Self.makeRows(4)
        let rowsC = Self.makeRows(5)

        let snapA = Self.makeSnapshot(elements: rowsA, rootRef: "e-root-1")
        let idA = history.apply(snapshot: snapA, scope: scope, since: nil)["snapshotId"] as! String
        let idB = history.apply(snapshot: Self.makeSnapshot(elements: rowsB, rootRef: "e-root-1"), scope: scope, since: nil)["snapshotId"] as! String

        // Unchanged poll on A returns concise unchanged payload, preserves idA, and refreshes A's LRU recency.
        let unchanged = history.apply(snapshot: snapA, scope: scope, since: idA)
        #expect(unchanged["unchanged"] as? Bool == true)
        #expect(unchanged["snapshotId"] as? String == idA)
        #expect(unchanged["since"] as? String == idA)
        #expect(unchanged["rootRef"] as? String == "e-root-1")
        #expect(unchanged["elements"] == nil)
        #expect(unchanged["notes"] == nil)

        // Inserting C should evict B (now LRU), keeping A alive.
        _ = history.apply(snapshot: Self.makeSnapshot(elements: rowsC, rootRef: "e-root-1"), scope: scope, since: nil)
        let stillA = history.apply(snapshot: snapA, scope: scope, since: idA)
        #expect(stillA["unchanged"] as? Bool == true)
        let evictedB = history.apply(snapshot: Self.makeSnapshot(elements: rowsB, rootRef: "e-root-1"), scope: scope, since: idB)
        #expect(evictedB["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.expired.rawValue)

        // Empty page unchanged.
        var emptyHistory = MCPSnapshotHistory(prefix: "eeeeeeee")
        let empty = Self.makeSnapshot(elements: [])
        let emptyID = emptyHistory.apply(snapshot: empty, scope: scope, since: nil)["snapshotId"] as! String
        let emptyAgain = emptyHistory.apply(snapshot: empty, scope: scope, since: emptyID)
        #expect(emptyAgain["unchanged"] as? Bool == true)
        #expect(emptyAgain["snapshotId"] as? String == emptyID)
    }

    // MARK: - Ref-bearing diff & typed attributes

    @Test func refBearingDiffTracksAddedChangedRemovedAndTypedAttrs() {
        var history = MCPSnapshotHistory(prefix: "beef0001")
        let scope = MCPSnapshotDiff.Scope()
        var beforeRows = Self.makeRows(20)
        // Row 0 (index 0): bool attr changes false -> true, new attr added (required: true), level removed.
        beforeRows[0] = ["role": "button", "name": "Menu", "ref": "e-1", "expanded": false, "level": 2]
        // Row 1 (index 1): role & name change.
        beforeRows[1] = ["role": "link", "name": "Old label", "ref": "e-2"]
        // Row 2 (index 2): bool false vs int 0 must NOT look equal, and new attr "checked" sorts before existing "disabled".
        beforeRows[2] = ["role": "checkbox", "name": "Flag", "ref": "e-3", "expanded": false]
        // Row 3 (index 3): will be removed.
        beforeRows[3] = ["role": "button", "name": "Delete me", "ref": "e-4"]
        // Row 4 (index 4): newly added attr "checked" sorts alphabetically before existing "disabled".
        beforeRows[4] = ["role": "checkbox", "name": "Opt-in", "ref": "e-5", "disabled": false]

        let baseID = history.apply(snapshot: Self.makeSnapshot(elements: beforeRows), scope: scope, since: nil)["snapshotId"] as! String

        var afterRows = beforeRows
        afterRows[0] = ["role": "button", "name": "Menu", "ref": "e-1", "expanded": true, "required": true]
        afterRows[1] = ["role": "button", "name": "New label", "ref": "e-2"]
        afterRows[2] = ["role": "checkbox", "name": "Flag", "ref": "e-3", "expanded": 0]
        afterRows[4] = ["role": "checkbox", "name": "Opt-in", "ref": "e-5", "checked": true, "disabled": false]
        afterRows.remove(at: 3)
        afterRows.append(["role": "link", "name": "Added link", "ref": "e-99"])

        let delta = history.apply(snapshot: Self.makeSnapshot(elements: afterRows), scope: scope, since: baseID)
        #expect(delta["diffFallback"] == nil)
        #expect(delta["unchanged"] == nil)
        #expect(delta["elements"] == nil)
        #expect(delta["since"] as? String == baseID)
        #expect(delta["snapshotId"] as? String == "s-beef0001-2")
        #expect(delta["reordered"] == nil)

        let added = delta["added"] as? [[String: Any]] ?? []
        #expect(added.count == 1)
        #expect(added[0]["ref"] as? String == "e-99")

        let removed = delta["removed"] as? [[String: Any]] ?? []
        #expect(removed.count == 1)
        #expect(removed[0]["ref"] as? String == "e-4")

        let changed = delta["changed"] as? [[String: Any]] ?? []
        #expect(changed.count == 4)

        let c1 = changed.first { $0["ref"] as? String == "e-1" }!
        #expect(Self.isJSONBool(c1["expanded"]) && (c1["expanded"] as? Bool) == true)
        #expect(Self.isJSONBool(c1["required"]) && (c1["required"] as? Bool) == true)
        #expect(c1["level"] == nil)
        let p1 = c1["previous"] as! [String: Any]
        #expect(Self.isJSONBool(p1["expanded"]) && (p1["expanded"] as? Bool) == false)
        #expect(p1["required"] is NSNull)
        #expect((p1["level"] as? Int) == 2)
        #expect(p1["role"] == nil && p1["name"] == nil)

        let c2 = changed.first { $0["ref"] as? String == "e-2" }!
        let p2 = c2["previous"] as! [String: Any]
        #expect(p2["role"] as? String == "link")
        #expect(p2["name"] as? String == "Old label")

        let c3 = changed.first { $0["ref"] as? String == "e-3" }!
        #expect(!Self.isJSONBool(c3["expanded"]) && (c3["expanded"] as? Int) == 0)
        let p3 = c3["previous"] as! [String: Any]
        #expect(Self.isJSONBool(p3["expanded"]) && (p3["expanded"] as? Bool) == false)

        let c5 = changed.first { $0["ref"] as? String == "e-5" }!
        #expect(Self.isJSONBool(c5["checked"]) && (c5["checked"] as? Bool) == true)
        let p5 = c5["previous"] as! [String: Any]
        #expect(p5["checked"] is NSNull)
        #expect(p5["disabled"] == nil)
    }

    // MARK: - Non-ref multiset diff

    @Test func nonRefRowsUseMultisetDiffAndPureReorderFallsBack() {
        var history = MCPSnapshotHistory(prefix: "cafe0001")
        let scope = MCPSnapshotDiff.Scope()
        let anchorRows = Self.makeRows(15)
        let textA: [String: Any] = ["role": "StaticText", "name": "Alpha"]
        let textB: [String: Any] = ["role": "StaticText", "name": "Beta"]
        let textC: [String: Any] = ["role": "StaticText", "name": "Gamma"]

        // Duplicate count change: 2 -> 1 Alpha removes one; 1 -> 2 Beta adds one.
        let before = anchorRows + [textA, textB, textA]
        let baseID = history.apply(snapshot: Self.makeSnapshot(elements: before), scope: scope, since: nil)["snapshotId"] as! String

        let afterCountChange = anchorRows + [textA, textB, textB]
        let countDelta = history.apply(snapshot: Self.makeSnapshot(elements: afterCountChange), scope: scope, since: baseID)
        #expect(countDelta["diffFallback"] == nil)
        #expect((countDelta["added"] as? [[String: Any]])?.count == 1)
        #expect((countDelta["added"] as? [[String: Any]])?.first?["name"] as? String == "Beta")
        #expect((countDelta["removed"] as? [[String: Any]])?.count == 1)
        #expect((countDelta["removed"] as? [[String: Any]])?.first?["name"] as? String == "Alpha")

        // Text edit on non-ref row emits removed old + added new.
        let afterTextEdit = anchorRows + [textA, textC, textA]
        let editDelta = history.apply(snapshot: Self.makeSnapshot(elements: afterTextEdit), scope: scope, since: baseID)
        #expect(editDelta["diffFallback"] == nil)
        #expect((editDelta["added"] as? [[String: Any]])?.first?["name"] as? String == "Gamma")
        #expect((editDelta["removed"] as? [[String: Any]])?.first?["name"] as? String == "Beta")

        // Pure reorder of non-ref rows with identical multiset falls back to changed_too_much.
        let reorderedNonRef = anchorRows + [textB, textA, textA]
        let reorderResult = history.apply(snapshot: Self.makeSnapshot(elements: reorderedNonRef), scope: scope, since: baseID)
        #expect(reorderResult["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)
    }

    @Test func unifiedLISCatchesCrossCategorySwapAndNonRefReverseWithAddition() {
        let scope = MCPSnapshotDiff.Scope()

        // Cross-category swap: [button(e1), StaticText("X")] -> [StaticText("X"), button(e1)] must NOT report unchanged.
        var swapHistory = MCPSnapshotHistory(prefix: "5a000001")
        let swapBefore: [[String: Any]] = [
            ["role": "button", "name": "Act", "ref": "e-1"],
            ["role": "StaticText", "name": "X"],
        ]
        let swapAfter = Array(swapBefore.reversed())
        let swapID = swapHistory.apply(snapshot: Self.makeSnapshot(elements: swapBefore), scope: scope, since: nil)["snapshotId"] as! String
        let swapResult = swapHistory.apply(snapshot: Self.makeSnapshot(elements: swapAfter), scope: scope, since: swapID)
        #expect(swapResult["unchanged"] == nil)
        #expect(swapResult["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)

        // Non-ref reverse + 1 addition: [A..E] -> [E..A, F] must detect reorder and fall back to changed_too_much.
        var revHistory = MCPSnapshotHistory(prefix: "5a000002")
        let labels = ["A", "B", "C", "D", "E"].map { ["role": "StaticText", "name": $0] as [String: Any] }
        let revWithAdd = Array(labels.reversed()) + [["role": "StaticText", "name": "F"]]
        let revID = revHistory.apply(snapshot: Self.makeSnapshot(elements: labels), scope: scope, since: nil)["snapshotId"] as! String
        let revResult = revHistory.apply(snapshot: Self.makeSnapshot(elements: revWithAdd), scope: scope, since: revID)
        #expect(revResult["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)
    }

    @Test func nonFiniteDoublesAreDroppedSoRowsStayJSONSerializable() {
        #expect(MCPSnapshotDiff.AttrValue(any: Double.nan) == nil)
        #expect(MCPSnapshotDiff.AttrValue(any: Double.infinity) == nil)
        #expect(MCPSnapshotDiff.AttrValue(any: -Double.infinity) == nil)
        #expect(MCPSnapshotDiff.AttrValue(any: 1.5) == .double(1.5))

        let row = MCPSnapshotDiff.Row(dictionary: [
            "role": "slider",
            "name": "Volume",
            "ref": "e-1",
            "nanVal": Double.nan,
            "infVal": Double.infinity,
            "negInfVal": -Double.infinity,
            "good": 0.5,
        ])
        let dict = row.toDictionary()
        #expect(dict["nanVal"] == nil && dict["infVal"] == nil && dict["negInfVal"] == nil)
        #expect((dict["good"] as? Double) == 0.5)
        #expect(JSONSerialization.isValidJSONObject(dict))
    }

    // MARK: - LIS movedCount & reordered

    @Test func lisDistinguishesMinorReorderFromMajorReorder() {
        #expect(MCPSnapshotDiff.lisLength([]) == 0)
        #expect(MCPSnapshotDiff.lisLength([0, 1, 2, 3]) == 4)
        #expect(MCPSnapshotDiff.lisLength([0, 2, 1, 3]) == 3)
        #expect(MCPSnapshotDiff.lisLength([3, 2, 1, 0]) == 1)

        var history = MCPSnapshotHistory(prefix: "f00d0001")
        let scope = MCPSnapshotDiff.Scope()
        let baseRows = Self.makeRows(20)
        let baseID = history.apply(snapshot: Self.makeSnapshot(elements: baseRows), scope: scope, since: nil)["snapshotId"] as! String

        // Minor swap of 2 items + 1 new item: movedCount=1, added=1, total=2/21 (~9.5%) -> delta with reordered=true.
        var minor = baseRows
        minor.swapAt(0, 1)
        minor.append(["role": "link", "name": "New", "ref": "e-new"])
        let minorDelta = history.apply(snapshot: Self.makeSnapshot(elements: minor), scope: scope, since: baseID)
        #expect(minorDelta["diffFallback"] == nil)
        #expect(minorDelta["reordered"] as? Bool == true)
        #expect((minorDelta["added"] as? [[String: Any]])?.count == 1)

        // Full reverse + 1 new item: movedCount=19, ratio > 0.40 -> changed_too_much.
        let reversed = Array(baseRows.reversed()) + [["role": "link", "name": "New", "ref": "e-new2"]]
        let majorFallback = history.apply(snapshot: Self.makeSnapshot(elements: reversed), scope: scope, since: baseID)
        #expect(majorFallback["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)
    }

    // MARK: - All 5 fallback reasons

    @Test func allFiveFallbackReasons() {
        // 1. navigated (via didNavigate and via document change)
        var navHistory = MCPSnapshotHistory(prefix: "aaaa0001")
        let scope = MCPSnapshotDiff.Scope()
        let rows = Self.makeRows(10)
        let id1 = navHistory.apply(snapshot: Self.makeSnapshot(elements: rows, document: "doc-1"), scope: scope, since: nil)["snapshotId"] as! String
        navHistory.didNavigate()
        let afterNav = navHistory.apply(snapshot: Self.makeSnapshot(elements: rows, document: "doc-2"), scope: scope, since: id1)
        #expect(afterNav["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.navigated.rawValue)

        let id2 = afterNav["snapshotId"] as! String
        let afterDocSwap = navHistory.apply(snapshot: Self.makeSnapshot(elements: rows, document: "doc-3"), scope: scope, since: id2)
        #expect(afterDocSwap["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.navigated.rawValue)

        // 2. expired (unknown, cross-tab prefix, LRU maxEntries, LRU maxTotalBytes)
        let unknown = navHistory.apply(snapshot: Self.makeSnapshot(elements: rows, document: "doc-3"), scope: scope, since: "s-other000-1")
        #expect(unknown["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.expired.rawValue)

        var byteHistory = MCPSnapshotHistory(maxEntries: 6, maxTotalBytes: 900, prefix: "bbbb0002")
        let smallRows = Self.makeRows(4)
        let byteID1 = byteHistory.apply(snapshot: Self.makeSnapshot(elements: smallRows), scope: scope, since: nil)["snapshotId"] as! String
        _ = byteHistory.apply(snapshot: Self.makeSnapshot(elements: Self.makeRows(6, prefix: "b")), scope: scope, since: nil)
        _ = byteHistory.apply(snapshot: Self.makeSnapshot(elements: Self.makeRows(6, prefix: "c")), scope: scope, since: nil)
        let byteEvicted = byteHistory.apply(snapshot: Self.makeSnapshot(elements: smallRows), scope: scope, since: byteID1)
        #expect(byteEvicted["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.expired.rawValue)

        // Oversized single snapshot is not retained in buffer.
        var tinyBudget = MCPSnapshotHistory(maxEntries: 6, maxTotalBytes: 100, prefix: "tiny0001")
        let bigID = tinyBudget.apply(snapshot: Self.makeSnapshot(elements: rows), scope: scope, since: nil)["snapshotId"] as! String
        #expect(tinyBudget.count == 0)
        #expect(tinyBudget.retainedBytes == 0)
        let bigFollow = tinyBudget.apply(snapshot: Self.makeSnapshot(elements: rows), scope: scope, since: bigID)
        #expect(bigFollow["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.expired.rawValue)

        // 3. scope_mismatch for every Scope field; compact mismatch does NOT fall back.
        var scopeHistory = MCPSnapshotHistory(prefix: "cccc0003")
        let baseScope = MCPSnapshotDiff.Scope(rootRef: nil, selector: nil, interactive: false, query: "  Save   Item  ", offset: 0, maxElements: 600, viewport: false)
        let baseID = scopeHistory.apply(snapshot: Self.makeSnapshot(elements: rows), scope: baseScope, since: nil, compact: false)["snapshotId"] as! String

        // Normalized query + compact difference still matches.
        let normalizedSameScope = MCPSnapshotDiff.Scope(query: "save item")
        let sameResult = scopeHistory.apply(snapshot: Self.makeSnapshot(elements: rows), scope: normalizedSameScope, since: baseID, compact: true)
        #expect(sameResult["unchanged"] as? Bool == true)

        let mismatchedScopes: [(String, MCPSnapshotDiff.Scope)] = [
            ("interactive", MCPSnapshotDiff.Scope(interactive: true, query: "save item")),
            ("viewport", MCPSnapshotDiff.Scope(query: "save item", viewport: true)),
            ("rootRef", MCPSnapshotDiff.Scope(rootRef: "e-1", query: "save item")),
            ("selector", MCPSnapshotDiff.Scope(selector: "#main", query: "save item")),
            ("query", MCPSnapshotDiff.Scope(query: "cancel item")),
            ("offset", MCPSnapshotDiff.Scope(query: "save item", offset: 1)),
            ("maxElements", MCPSnapshotDiff.Scope(query: "save item", maxElements: 100)),
        ]
        for (label, mismatch) in mismatchedScopes {
            var caseHistory = MCPSnapshotHistory(prefix: "cccc0003")
            let caseBaseID = caseHistory.apply(snapshot: Self.makeSnapshot(elements: rows), scope: baseScope, since: nil, compact: false)["snapshotId"] as! String
            let result = caseHistory.apply(snapshot: Self.makeSnapshot(elements: rows), scope: mismatch, since: caseBaseID)
            #expect(result["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.scopeMismatch.rawValue, "expected scope_mismatch for \(label)")
        }

        // 4. truncated (baseline truncated, current truncated, both truncated)
        var truncHistory = MCPSnapshotHistory(prefix: "dddd0004")
        let fullID = truncHistory.apply(snapshot: Self.makeSnapshot(elements: rows, truncated: false), scope: scope, since: nil)["snapshotId"] as! String
        let currTrunc = truncHistory.apply(snapshot: Self.makeSnapshot(elements: rows, truncated: true), scope: scope, since: fullID)
        #expect(currTrunc["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.truncated.rawValue)
        let truncID = currTrunc["snapshotId"] as! String
        let baseTrunc = truncHistory.apply(snapshot: Self.makeSnapshot(elements: rows, truncated: false), scope: scope, since: truncID)
        #expect(baseTrunc["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.truncated.rawValue)
        let bothTrunc = truncHistory.apply(snapshot: Self.makeSnapshot(elements: rows, truncated: true), scope: scope, since: truncID)
        #expect(bothTrunc["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.truncated.rawValue)

        // 5. changed_too_much (ratio > 0.40, byte ratio >= 0.50, empty->non-empty, non-empty->empty, pure reorder)
        var changeHistory = MCPSnapshotHistory(prefix: "eeee0005")
        let emptyID = changeHistory.apply(snapshot: Self.makeSnapshot(elements: []), scope: scope, since: nil)["snapshotId"] as! String
        let emptyToNonEmpty = changeHistory.apply(snapshot: Self.makeSnapshot(elements: [["role": "button", "name": "Hi", "ref": "e-1"]]), scope: scope, since: emptyID)
        #expect(emptyToNonEmpty["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)
        let oneID = emptyToNonEmpty["snapshotId"] as! String
        let nonEmptyToEmpty = changeHistory.apply(snapshot: Self.makeSnapshot(elements: []), scope: scope, since: oneID)
        #expect(nonEmptyToEmpty["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)

        // Ratio > 0.40 (5 of 10 changed).
        let tenRows = Self.makeRows(10)
        let tenID = changeHistory.apply(snapshot: Self.makeSnapshot(elements: tenRows), scope: scope, since: nil)["snapshotId"] as! String
        var fiveChanged = tenRows
        for i in 0..<5 { fiveChanged[i]["name"] = "Updated \(i)" }
        let ratioFallback = changeHistory.apply(snapshot: Self.makeSnapshot(elements: fiveChanged), scope: scope, since: tenID)
        #expect(ratioFallback["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)

        // Byte ratio >= 0.50 even when row change ratio <= 0.40 (2 of 10 rows get long names).
        var hugeDelta = tenRows
        hugeDelta[0]["name"] = String(repeating: "x", count: 800)
        hugeDelta[1]["name"] = String(repeating: "y", count: 800)
        let byteFallback = changeHistory.apply(snapshot: Self.makeSnapshot(elements: hugeDelta), scope: scope, since: tenID, compact: true)
        #expect(byteFallback["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.changedTooMuch.rawValue)
    }

    // MARK: - Multi-client isolation & clear()

    @Test func multiClientCursorsDoNotPolluteEachOtherAndClearDropsAll() {
        var history = MCPSnapshotHistory(prefix: "99887766")
        let scope = MCPSnapshotDiff.Scope()
        let v1 = Self.makeRows(25)
        let idA = history.apply(snapshot: Self.makeSnapshot(elements: v1), scope: scope, since: nil)["snapshotId"] as! String

        var v2 = v1
        v2[0]["name"] = "V2 change"
        let deltaB = history.apply(snapshot: Self.makeSnapshot(elements: v2), scope: scope, since: idA)
        let idB = deltaB["snapshotId"] as! String
        #expect(idB != idA)
        #expect((deltaB["changed"] as? [[String: Any]])?.count == 1)

        var v3 = v2
        v3.append(["role": "button", "name": "V3 button", "ref": "e-v3"])

        // Client A still diffs from idA cleanly.
        let fromA = history.apply(snapshot: Self.makeSnapshot(elements: v3), scope: scope, since: idA)
        #expect(fromA["diffFallback"] == nil)
        #expect((fromA["changed"] as? [[String: Any]])?.count == 1)
        #expect((fromA["added"] as? [[String: Any]])?.count == 1)

        // Client B diffs from idB cleanly and only sees the V3 addition.
        let fromB = history.apply(snapshot: Self.makeSnapshot(elements: v3), scope: scope, since: idB)
        #expect(fromB["diffFallback"] == nil)
        #expect(fromB["changed"] == nil)
        #expect((fromB["added"] as? [[String: Any]])?.count == 1)

        // clear() wipes everything without marking cursors as navigated.
        history.clear()
        #expect(history.count == 0)
        #expect(history.retainedBytes == 0)
        let afterClear = history.apply(snapshot: Self.makeSnapshot(elements: v3), scope: scope, since: idA)
        #expect(afterClear["diffFallback"] as? String == MCPSnapshotDiff.FallbackReason.expired.rawValue)
    }

    // MARK: - Benchmark measurement (300-element realistic page)

    @Test func benchmarkMultiTurnByteAndTokenSavings() throws {
        let baseRows = Self.makeRows(300, prefix: "e-bench")
        let scope = MCPSnapshotDiff.Scope()

        func runScenario(compact: Bool) throws -> (full: Int, unchanged: Int, smallEdit: Int, tenTurnFull: Int, tenTurnSince: Int) {
            var history = MCPSnapshotHistory(prefix: compact ? "cmp00001" : "def00001")
            func encode(_ payload: [String: Any]) -> [String: Any] {
                compact && payload["elements"] != nil ? MCPSnapshotCompact.encode(payload) : payload
            }

            let initial = history.apply(snapshot: Self.makeSnapshot(elements: baseRows), scope: scope, since: nil, compact: compact)
            var cursor = initial["snapshotId"] as! String
            let fullBytes = try Self.jsonBytes(encode(initial))

            let unchanged = history.apply(snapshot: Self.makeSnapshot(elements: baseRows), scope: scope, since: cursor, compact: compact)
            let unchangedBytes = try Self.jsonBytes(encode(unchanged))

            var edited = baseRows
            edited[10]["name"] = "Updated workspace item 11"
            edited.remove(at: 50)
            edited.append(["role": "button", "name": "Confirm changes", "ref": "e-bench-new-1"])
            let smallDelta = history.apply(snapshot: Self.makeSnapshot(elements: edited), scope: scope, since: cursor, compact: compact)
            let smallEditBytes = try Self.jsonBytes(encode(smallDelta))

            // 10-turn realistic workflow: 1 initial + 5 unchanged polls + 4 small edits.
            var workflowHistory = MCPSnapshotHistory(prefix: compact ? "wcmp0001" : "wdef0001")
            var currentRows = baseRows
            var totalFull = 0
            var totalSince = 0

            let turn0 = workflowHistory.apply(snapshot: Self.makeSnapshot(elements: currentRows), scope: scope, since: nil, compact: compact)
            cursor = turn0["snapshotId"] as! String
            let turn0Bytes = try Self.jsonBytes(encode(turn0))
            totalFull += turn0Bytes
            totalSince += turn0Bytes

            for turn in 1...9 {
                if turn % 2 == 0 {
                    currentRows[turn * 10]["name"] = "Turn \(turn) updated item"
                }
                let rawSnap = Self.makeSnapshot(elements: currentRows)
                var baselineOnly = MCPSnapshotHistory(prefix: "base0001")
                let fullTurn = baselineOnly.apply(snapshot: rawSnap, scope: scope, since: nil, compact: compact)
                totalFull += try Self.jsonBytes(encode(fullTurn))

                let sinceTurn = workflowHistory.apply(snapshot: rawSnap, scope: scope, since: cursor, compact: compact)
                cursor = sinceTurn["snapshotId"] as! String
                totalSince += try Self.jsonBytes(encode(sinceTurn))
            }

            return (fullBytes, unchangedBytes, smallEditBytes, totalFull, totalSince)
        }

        let def = try runScenario(compact: false)
        let cmp = try runScenario(compact: true)

        func tokens(_ bytes: Int) -> Int { Int((Double(bytes) / 3.5).rounded()) }
        let report = """
        BENCHMARK 300-element page:
          default: full=\(def.full)B (~\(tokens(def.full))tok), unchanged=\(def.unchanged)B (~\(tokens(def.unchanged))tok), smallEdit=\(def.smallEdit)B (~\(tokens(def.smallEdit))tok), 10-turn=\(def.tenTurnSince)B vs \(def.tenTurnFull)B (~\(tokens(def.tenTurnSince)) vs ~\(tokens(def.tenTurnFull))tok)
          compact: full=\(cmp.full)B (~\(tokens(cmp.full))tok), unchanged=\(cmp.unchanged)B (~\(tokens(cmp.unchanged))tok), smallEdit=\(cmp.smallEdit)B (~\(tokens(cmp.smallEdit))tok), 10-turn=\(cmp.tenTurnSince)B vs \(cmp.tenTurnFull)B (~\(tokens(cmp.tenTurnSince)) vs ~\(tokens(cmp.tenTurnFull))tok)
        """
        print(report)

        #expect(def.unchanged < def.full / 50)
        #expect(def.smallEdit < def.full / 20)
        #expect(def.tenTurnSince < def.tenTurnFull / 5)
        #expect(cmp.unchanged < cmp.full / 50)
        #expect(cmp.smallEdit < cmp.full / 20)
        #expect(cmp.tenTurnSince < cmp.tenTurnFull / 5)
    }

    // MARK: - AX state transitions (readonly, invalid, pressed, multiselectable)

    @Test func diffAndCompactTrackNewAXStateTransitions() throws {
        var history = MCPSnapshotHistory(prefix: "ax000001")
        let scope = MCPSnapshotDiff.Scope()
        let baseRows: [[String: Any]] = Self.makeRows(15) + [
            ["role": "textbox", "name": "Email", "ref": "e-ro"],
            ["role": "textbox", "name": "Code", "ref": "e-inv"],
            ["role": "button", "name": "Bold", "ref": "e-prs", "pressed": "false"],
            ["role": "listbox", "name": "Tags", "ref": "e-ms"],
        ]
        let baseID = history.apply(snapshot: Self.makeSnapshot(elements: baseRows), scope: scope, since: nil, compact: true)["snapshotId"] as! String

        // Transition 1: add readonly, invalid="true", pressed "false"->"true", add multiselectable.
        var step1 = baseRows
        step1[15]["readonly"] = true
        step1[16]["invalid"] = "true"
        step1[17]["pressed"] = "true"
        step1[18]["multiselectable"] = true
        let delta1 = history.apply(snapshot: Self.makeSnapshot(elements: step1), scope: scope, since: baseID, compact: true)
        #expect(delta1["diffFallback"] == nil)
        let id1 = delta1["snapshotId"] as! String
        let changed1 = delta1["changed"] as! [[String: Any]]
        #expect(changed1.count == 4)

        let ro1 = changed1.first { $0["ref"] as? String == "e-ro" }!
        #expect(Self.isJSONBool(ro1["readonly"]) && ro1["readonly"] as? Bool == true)
        #expect((ro1["previous"] as! [String: Any])["readonly"] is NSNull)

        let inv1 = changed1.first { $0["ref"] as? String == "e-inv" }!
        #expect(inv1["invalid"] as? String == "true")
        #expect((inv1["previous"] as! [String: Any])["invalid"] is NSNull)

        let prs1 = changed1.first { $0["ref"] as? String == "e-prs" }!
        #expect(prs1["pressed"] as? String == "true")
        #expect((prs1["previous"] as! [String: Any])["pressed"] as? String == "false")

        let ms1 = changed1.first { $0["ref"] as? String == "e-ms" }!
        #expect(Self.isJSONBool(ms1["multiselectable"]) && ms1["multiselectable"] as? Bool == true)
        #expect((ms1["previous"] as! [String: Any])["multiselectable"] is NSNull)

        // Compact encoding on full snapshot preserves new AX state types cleanly.
        let compactStep1 = MCPSnapshotCompact.encode(Self.makeSnapshot(elements: step1))
        let compactRows = compactStep1["elements"] as! [[Any]]
        let compactInv = compactRows.first { ($0[2] as? String) == "e-inv" }!
        #expect((compactInv[3] as! [String: Any])["invalid"] as? String == "true")
        let compactRo = compactRows.first { ($0[2] as? String) == "e-ro" }!
        #expect(Self.isJSONBool((compactRo[3] as! [String: Any])["readonly"]))

        // Transition 2: remove readonly/multiselectable, invalid "true"->"spelling", pressed "true"->"mixed".
        var step2 = step1
        step2[15].removeValue(forKey: "readonly")
        step2[16]["invalid"] = "spelling"
        step2[17]["pressed"] = "mixed"
        step2[18].removeValue(forKey: "multiselectable")
        let delta2 = history.apply(snapshot: Self.makeSnapshot(elements: step2), scope: scope, since: id1, compact: false)
        #expect(delta2["diffFallback"] == nil)
        let id2 = delta2["snapshotId"] as! String
        let changed2 = delta2["changed"] as! [[String: Any]]
        #expect(changed2.count == 4)

        let ro2 = changed2.first { $0["ref"] as? String == "e-ro" }!
        #expect(ro2["readonly"] == nil)
        #expect(Self.isJSONBool((ro2["previous"] as! [String: Any])["readonly"]) && (ro2["previous"] as! [String: Any])["readonly"] as? Bool == true)

        let inv2 = changed2.first { $0["ref"] as? String == "e-inv" }!
        #expect(inv2["invalid"] as? String == "spelling")
        #expect((inv2["previous"] as! [String: Any])["invalid"] as? String == "true")

        let prs2 = changed2.first { $0["ref"] as? String == "e-prs" }!
        #expect(prs2["pressed"] as? String == "mixed")
        #expect((prs2["previous"] as! [String: Any])["pressed"] as? String == "true")

        let ms2 = changed2.first { $0["ref"] as? String == "e-ms" }!
        #expect(ms2["multiselectable"] == nil)
        #expect(Self.isJSONBool((ms2["previous"] as! [String: Any])["multiselectable"]) && (ms2["previous"] as! [String: Any])["multiselectable"] as? Bool == true)

        // Transition 3: clear invalid ("spelling" -> absent) and pressed ("mixed" -> absent).
        var step3 = step2
        step3[16].removeValue(forKey: "invalid")
        step3[17].removeValue(forKey: "pressed")
        let delta3 = history.apply(snapshot: Self.makeSnapshot(elements: step3), scope: scope, since: id2, compact: false)
        #expect(delta3["diffFallback"] == nil)
        let changed3 = delta3["changed"] as! [[String: Any]]
        #expect(changed3.count == 2)
        let inv3 = changed3.first { $0["ref"] as? String == "e-inv" }!
        #expect(inv3["invalid"] == nil && (inv3["previous"] as! [String: Any])["invalid"] as? String == "spelling")
        let prs3 = changed3.first { $0["ref"] as? String == "e-prs" }!
        #expect(prs3["pressed"] == nil && (prs3["previous"] as! [String: Any])["pressed"] as? String == "mixed")
    }
}
