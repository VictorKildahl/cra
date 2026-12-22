import CraCore
import Foundation
import Testing

struct MCPReferencesTests {
    @Test func redrawHistoryKeepsLiveLabelsAndExpiresOnNavigation() {
        var refs = MCPReferences()
        var labels = MCPReferenceLabels()
        labels.refresh(document: "a", references: refs)
        let live = refs.reference(node: 1, document: "a")!
        labels.record(live, role: "button", name: "Live")
        var retired: [String] = []
        for _ in 0...2000 {
            let ref = refs.reference(node: 2, document: "a")!
            retired.append(ref)
            labels.record(ref, role: "link", name: "Old")
            refs.retain(nodes: [1], document: "a")
            labels.refresh(document: "a", references: refs)
        }
        #expect(labels[live]?.name == "Live")
        #expect(labels[retired[0]] == nil)
        #expect(labels[retired[1]]?.name == "Old")
        #expect(refs.resolve(retired[1], document: "a") == nil)
        refs.retain(nodes: [], document: "b")
        labels.refresh(document: "b", references: refs)
        #expect(labels[retired[2000]] == nil)
        #expect(labels[live] == nil)
        #expect(refs.resolve(live, document: "a") == nil)
        #expect(refs.reference(node: 1, document: "a") != live)
    }

    @Test func identityNeverMoves() throws {
        var refs = MCPReferences()
        let firstValue = refs.reference(node: 7, document: "doc1")
        let first = try #require(firstValue)
        #expect(refs.reference(node: 7, document: "doc1") == first)
        #expect(refs.resolve(first, document: "doc1") == 7)
        #expect(refs.resolve(first, document: "doc2") == nil)
        let nextValue = refs.reference(node: 7, document: "doc2")
        let next = try #require(nextValue)
        #expect(next != first)
        #expect(refs.resolve(first, document: "doc2") == nil)
        var other = MCPReferences()
        #expect(other.reference(node: 7, document: "doc2") != next)
    }
    @Test func compactFormatAndCrossInstanceIsolation() throws {
        var refs = MCPReferences()
        let firstValue = refs.reference(node: 10, document: "doc1")
        let secondValue = refs.reference(node: 20, document: "doc1")
        let navigatedValue = refs.reference(node: 10, document: "doc2")
        let first = try #require(firstValue)
        let second = try #require(secondValue)
        let navigated = try #require(navigatedValue)
        let pattern = #"^e-[0-9a-f]{8}-[1-9][0-9]*$"#
        for ref in [first, second, navigated] {
            #expect(ref.range(of: pattern, options: .regularExpression) != nil)
        }
        #expect(first.hasSuffix("-1") && second.hasSuffix("-2") && navigated.hasSuffix("-3"))
        #expect(first.utf8.count == 12 && navigated.utf8.count == 12)
        #expect(first.prefix(10) == second.prefix(10) && first.prefix(10) == navigated.prefix(10))

        var prefixes: Set<Substring> = []
        for _ in 0..<20 {
            var instance = MCPReferences()
            let refValue = instance.reference(node: 1, document: "doc")
            let ref = try #require(refValue)
            #expect(ref.range(of: #"^e-[0-9a-f]{8}-1$"#, options: .regularExpression) != nil)
            prefixes.insert(ref.dropFirst(2).prefix(8))
        }
        #expect(prefixes.count == 20)
    }
    @Test func compactRefsShrinkHundredElementSnapshot() throws {
        var refs = MCPReferences()
        let elements: [[String: Any]] = try (1...100).map { index in
            let refValue = refs.reference(node: index, document: "doc")
            let ref = try #require(refValue)
            return ["role": "button", "name": "Action \(index)", "ref": ref]
        }
        let snapshot: [String: Any] = ["url": "https://example.com", "elements": elements, "truncated": false, "frames": 0, "contentTrust": "untrusted", "document": "doc"]
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        let fullBytes = try JSONSerialization.data(withJSONObject: snapshot, options: options).count
        let compactBytes = try JSONSerialization.data(withJSONObject: MCPSnapshotCompact.encode(snapshot), options: options).count
        #expect(fullBytes == 5_999)
        #expect(compactBytes == 4_039)
    }
    @Test func boundedWithoutEviction() {
        var refs = MCPReferences()
        let first = refs.reference(node: 1, document: "doc")!
        for node in 2...2000 { #expect(refs.reference(node: node, document: "doc") != nil) }
        #expect(refs.reference(node: 2001, document: "doc") == nil)
        refs.retain(nodes: [1], document: "doc")
        let added = refs.reference(node: 2001, document: "doc")
        #expect(added != nil)
        #expect(refs.resolve(first, document: "doc") == 1)
        #expect(refs.reference(node: 1, document: "doc") == first)
        #expect(refs.reference(node: 2001, document: "next") != nil)
    }
    @Test func expandedArguments() {
        #expect(MCPProtocol.validate(name: "page_click", arguments: ["tabId": "id", "ref": "e1"]))
        #expect(!MCPProtocol.validate(name: "page_click", arguments: ["tabId": "id", "ref": "e1", "selector": "a"]))
        #expect(!MCPProtocol.validate(name: "page_click", arguments: ["tabId": "id"]))
        for value: Any in [true, "100", 0, 2001, 1.5] {
            #expect(!MCPProtocol.validate(name: "page_scroll", arguments: ["tabId": "id", "selector": "body", "dy": value]))
        }
        #expect(MCPProtocol.validate(name: "page_scroll", arguments: ["tabId": "id", "selector": "body", "dy": -800]))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 0]))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 30000]))
        #expect(!MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 30001]))
        #expect(!MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "state": "visible"]))
        #expect(!MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "selector": "a", "state": "banana"]))
        #expect(!MCPProtocol.validate(name: "page_history", arguments: ["tabId": "id", "action": "close"]))
        #expect(MCPProtocol.modifierFlags("Meta+Shift") == 12)
        #expect(MCPProtocol.modifierFlags("Shift+Shift") == nil)
        #expect(MCPProtocol.modifierFlags("Meta+") == nil)
        #expect(MCPProtocol.modifierFlags("Hyper") == nil)
    }
}
