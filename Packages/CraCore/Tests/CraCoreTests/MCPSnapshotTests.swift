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
}
