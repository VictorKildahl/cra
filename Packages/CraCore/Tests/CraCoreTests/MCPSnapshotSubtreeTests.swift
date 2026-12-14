import CraCore
import Foundation
import Testing

struct MCPSnapshotSubtreeTests {
    private func axNode(
        id: String,
        role: String,
        backend: Int? = nil,
        children: [String] = [],
        parent: String? = nil,
        ignored: Bool = false,
        editable: Bool = false
    ) -> [String: Any] {
        var node: [String: Any] = [
            "nodeId": id,
            "role": ["value": role],
            "childIds": children,
            "ignored": ignored,
        ]
        if let backend { node["backendDOMNodeId"] = backend }
        if let parent { node["parentId"] = parent }
        if editable { node["properties"] = [["name": "editable", "value": ["value": "plaintext"]]] }
        return node
    }

    @Test func scopesToRootAndDescendantsThroughWrapperNodesOnly() throws {
        let mainTree: [[String: Any]] = [
            axNode(id: "0", role: "RootWebArea", backend: 1, children: ["1", "2", "6"]),
            axNode(id: "1", role: "region", backend: 10, children: ["1a"]),
            axNode(id: "1a", role: "button", backend: 11),
            axNode(id: "2", role: "region", backend: 100, children: ["3"]),
            axNode(id: "3", role: "generic", backend: 101, children: ["4"], ignored: true),
            axNode(id: "4", role: "none", children: ["5"]),
            axNode(id: "5", role: "button", backend: 102),
            axNode(id: "6", role: "button", backend: 200),
        ]
        let suppressed = [MCPSnapshotSubtree.suppressedNodeIDs(in: mainTree)]
        let scope = try #require(MCPSnapshotSubtree.scope(
            rootBackendNodeID: 100,
            trees: [mainTree],
            frameTrees: [:],
            suppressedByTree: suppressed
        ))
        #expect(scope.treeIndex == 0)
        #expect(scope.depth == 0)
        #expect(scope.allowedNodeIDs == Set(["2", "3", "4", "5"]))
        #expect(!scope.allowedNodeIDs.contains("0"))
        #expect(!scope.allowedNodeIDs.contains("1"))
        #expect(!scope.allowedNodeIDs.contains("1a"))
        #expect(!scope.allowedNodeIDs.contains("6"))
        #expect(MCPSnapshotSubtree.descendantFrameCount(scope: scope, trees: [mainTree], frameTrees: [:], suppressedByTree: suppressed) == 0)
    }

    @Test func scopesInsideSameSiteIframesAndCountsDescendantFramesOnly() throws {
        let mainTree: [[String: Any]] = [
            axNode(id: "m0", role: "RootWebArea", backend: 1, children: ["m1", "m2"]),
            axNode(id: "m1", role: "Iframe", backend: 200),
            axNode(id: "m2", role: "Iframe", backend: 201),
        ]
        let frame1: [[String: Any]] = [
            axNode(id: "f1r", role: "RootWebArea", backend: 250, children: ["f1p", "f1s"]),
            axNode(id: "f1p", role: "region", backend: 300, children: ["f1b", "f1i"]),
            axNode(id: "f1b", role: "button", backend: 301),
            axNode(id: "f1i", role: "Iframe", backend: 302),
            axNode(id: "f1s", role: "button", backend: 303),
        ]
        let frame2: [[String: Any]] = [
            axNode(id: "f2r", role: "RootWebArea", backend: 260, children: ["f2b"]),
            axNode(id: "f2b", role: "button", backend: 400),
        ]
        let frame3: [[String: Any]] = [
            axNode(id: "f3r", role: "RootWebArea", backend: 270, children: ["f3b"]),
            axNode(id: "f3b", role: "button", backend: 500),
        ]
        let trees = [mainTree, frame1, frame2, frame3]
        let frameTrees = [200: 1, 201: 2, 302: 3]
        let suppressed = trees.map(MCPSnapshotSubtree.suppressedNodeIDs(in:))

        let panelScope = try #require(MCPSnapshotSubtree.scope(rootBackendNodeID: 300, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed))
        #expect(panelScope.treeIndex == 1 && panelScope.depth == 1)
        #expect(panelScope.allowedNodeIDs == Set(["f1p", "f1b", "f1i"]))
        #expect(MCPSnapshotSubtree.descendantFrameCount(scope: panelScope, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == 1)

        let iframeScope = try #require(MCPSnapshotSubtree.scope(rootBackendNodeID: 200, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed))
        #expect(iframeScope.treeIndex == 0 && iframeScope.depth == 0)
        #expect(iframeScope.allowedNodeIDs == Set(["m1"]))
        #expect(MCPSnapshotSubtree.descendantFrameCount(scope: iframeScope, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == 2)

        let deepScope = try #require(MCPSnapshotSubtree.scope(rootBackendNodeID: 500, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed))
        #expect(deepScope.treeIndex == 3 && deepScope.depth == 2)
        #expect(deepScope.allowedNodeIDs == Set(["f3b"]))
        #expect(MCPSnapshotSubtree.descendantFrameCount(scope: deepScope, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == 0)
    }

    @Test func preservesSensitiveEditableContentSuppression() throws {
        let mainTree: [[String: Any]] = [
            axNode(id: "0", role: "RootWebArea", backend: 1, children: ["1"]),
            axNode(id: "1", role: "textbox", backend: 500, children: ["2", "3", "4"]),
            axNode(id: "2", role: "StaticText", backend: 501),
            axNode(id: "3", role: "button", backend: 502),
            axNode(id: "4", role: "Iframe", backend: 503),
        ]
        let innerTree: [[String: Any]] = [
            axNode(id: "i0", role: "RootWebArea", backend: 600, children: ["i1"]),
            axNode(id: "i1", role: "button", backend: 601),
        ]
        let trees = [mainTree, innerTree]
        let frameTrees = [503: 1]
        let suppressed = trees.map(MCPSnapshotSubtree.suppressedNodeIDs(in:))
        #expect(!suppressed[0].contains("1"))
        #expect(suppressed[0] == Set(["2", "3", "4"]))

        let textboxScope = try #require(MCPSnapshotSubtree.scope(rootBackendNodeID: 500, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed))
        #expect(textboxScope.treeIndex == 0 && textboxScope.allowedNodeIDs.contains("1"))
        #expect(MCPSnapshotSubtree.descendantFrameCount(scope: textboxScope, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == 0)
        #expect(MCPSnapshotSubtree.scope(rootBackendNodeID: 502, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == nil)
        #expect(MCPSnapshotSubtree.scope(rootBackendNodeID: 601, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == nil)
    }

    @Test func rejectsStaleIgnoredAndNonRefEligibleRootsWithoutFallback() {
        let mainTree: [[String: Any]] = [
            axNode(id: "0", role: "RootWebArea", backend: 1, children: ["1", "2", "3", "4", "5"]),
            axNode(id: "1", role: "button", backend: 10, ignored: true),
            axNode(id: "2", role: "generic", backend: 11),
            axNode(id: "3", role: "StaticText", backend: 12),
            axNode(id: "4", role: "LineBreak", backend: 13),
            axNode(id: "5", role: "Iframe", backend: 14),
        ]
        let childTree: [[String: Any]] = [
            axNode(id: "c0", role: "RootWebArea", backend: 20),
        ]
        let trees = [mainTree, childTree]
        let frameTrees = [14: 1]
        let suppressed = trees.map(MCPSnapshotSubtree.suppressedNodeIDs(in:))

        for bad in [999, 10, 11, 12, 13, 20] {
            #expect(MCPSnapshotSubtree.scope(rootBackendNodeID: bad, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) == nil)
        }
        #expect(MCPSnapshotSubtree.scope(rootBackendNodeID: 1, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressed) != nil)
    }

    @Test func resolvesRefEligibleTwinAndHandlesParentLinksAndCycles() throws {
        let tree: [[String: Any]] = [
            axNode(id: "0", role: "RootWebArea", backend: 1, children: ["1", "2", "3"]),
            axNode(id: "1", role: "generic", backend: 777, ignored: true),
            axNode(id: "2", role: "StaticText", backend: 777),
            axNode(id: "3", role: "region", backend: 777, children: ["4"]),
            axNode(id: "4", role: "button", backend: 778, children: ["3"]),
            axNode(id: "5", role: "link", backend: 779, parent: "4"),
        ]
        let suppressed = [MCPSnapshotSubtree.suppressedNodeIDs(in: tree)]
        let scope = try #require(MCPSnapshotSubtree.scope(rootBackendNodeID: 777, trees: [tree], frameTrees: [:], suppressedByTree: suppressed))
        #expect(scope.allowedNodeIDs == Set(["3", "4", "5"]))
    }

    @Test func scopeForSelectorAllowsGenericContainerAndKeepsEditableSuppression() throws {
        let tree: [[String: Any]] = [
            axNode(id: "1", role: "RootWebArea", backend: 100, children: ["2", "5"]),
            axNode(id: "2", role: "generic", backend: 200, children: ["3", "4"]),
            axNode(id: "3", role: "button", backend: 201),
            axNode(id: "4", role: "textbox", backend: 202, children: ["40"]),
            axNode(id: "40", role: "StaticText", backend: 203),
            axNode(id: "5", role: "generic", backend: 300, children: ["6"], ignored: true),
            axNode(id: "6", role: "link", backend: 301),
        ]
        let suppressed = [MCPSnapshotSubtree.suppressedNodeIDs(in: tree)]
        #expect(MCPSnapshotSubtree.scope(rootBackendNodeID: 200, trees: [tree], frameTrees: [:], suppressedByTree: suppressed) == nil)
        let genericScope = try #require(MCPSnapshotSubtree.scopeForSelector(rootBackendNodeID: 200, trees: [tree], frameTrees: [:], suppressedByTree: suppressed))
        #expect(genericScope.allowedNodeIDs == Set(["2", "3", "4", "40"]))
        #expect(suppressed[0].contains("40"))
        let ignoredScope = try #require(MCPSnapshotSubtree.scopeForSelector(rootBackendNodeID: 300, trees: [tree], frameTrees: [:], suppressedByTree: suppressed))
        #expect(ignoredScope.allowedNodeIDs == Set(["5", "6"]))
        #expect(MCPSnapshotSubtree.scopeForSelector(rootBackendNodeID: 203, trees: [tree], frameTrees: [:], suppressedByTree: suppressed) == nil)
        #expect(MCPSnapshotSubtree.scopeForSelector(rootBackendNodeID: 999, trees: [tree], frameTrees: [:], suppressedByTree: suppressed) == nil)
    }
}
