import CraCore
import Foundation
import Testing

struct MCPSnapshotFrameTreeTests {
    private func frameNode(id: String, loaderID: String = "L1", children: [[String: Any]] = []) -> [String: Any] {
        var node: [String: Any] = ["frame": ["id": id, "loaderId": loaderID]]
        if !children.isEmpty {
            node["childFrames"] = children
        }
        return node
    }

    @Test func parsesMainAndNestedDirectLocalChildrenWithoutFlattening() {
        let payload = frameNode(
            id: "main",
            loaderID: "loader-1",
            children: [
                frameNode(
                    id: "child-a",
                    children: [
                        frameNode(id: "grandchild-1"),
                        frameNode(id: "grandchild-2"),
                    ]
                ),
                frameNode(id: "child-b"),
            ]
        )

        let parsed = MCPSnapshotFrameTree(frameTree: payload)
        #expect(parsed != nil)
        #expect(parsed?.mainFrameID == "main")
        #expect(parsed?.loaderID == "loader-1")
        #expect(parsed?.directLocalChildren(of: "main") == ["child-a", "child-b"])
        #expect(parsed?.directLocalChildren(of: "child-a") == ["grandchild-1", "grandchild-2"])
        #expect(parsed?.directLocalChildren(of: "child-b") == [])
        #expect(parsed?.directLocalChildren(of: "unknown") == [])
    }

    @Test func rejectsMissingFrameOrLoaderIDAndHandlesEmptyMainFrameID() {
        #expect(MCPSnapshotFrameTree(frameTree: [:]) == nil)
        #expect(MCPSnapshotFrameTree(frameTree: ["frame": ["id": "main"]]) == nil)

        let emptyMain = MCPSnapshotFrameTree(frameTree: [
            "frame": ["id": "", "loaderId": "L1"],
            "childFrames": [frameNode(id: "child-a")],
        ])
        #expect(emptyMain != nil)
        #expect(emptyMain?.mainFrameID == "")
        #expect(emptyMain?.directLocalChildrenByParent.isEmpty == true)
    }

    @Test func ignoresMalformedEmptyDuplicatesAndCyclicChildFrames() {
        let payload: [String: Any] = [
            "frame": ["id": "main", "loaderId": "L1"],
            "childFrames": [
                ["frame": ["id": ""]],
                ["notAFrame": true],
                frameNode(id: "child-a"),
                frameNode(id: "child-a"),
                frameNode(id: "main", children: [frameNode(id: "after-cycle")]),
                frameNode(id: "child-b", children: [frameNode(id: "child-a", children: [frameNode(id: "ignored-revisit")])]),
            ],
        ]

        let parsed = MCPSnapshotFrameTree(frameTree: payload)
        #expect(parsed?.directLocalChildren(of: "main") == ["child-a", "child-b"])
        #expect(parsed?.directLocalChildren(of: "child-b") == [])
        #expect(parsed?.directLocalChildren(of: "child-a") == [])
    }

    @Test func probePlanReturnsNoneWhenNoCandidatesOrBudgetExhausted() {
        let tree = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1"]]
        )

        #expect(tree.probePlan(forFrameID: "main", candidateCount: 0, remainingFrameBudget: 10) == .none)
        #expect(tree.probePlan(forFrameID: "main", candidateCount: 5, remainingFrameBudget: 0) == .none)
        #expect(tree.probePlan(forFrameID: "main", candidateCount: 5, remainingFrameBudget: -1) == .none)
    }

    @Test func probePlanMarksAllCrossSiteWithZeroRPCsWhenNoLocalChildren() {
        let tree = MCPSnapshotFrameTree(mainFrameID: "main", loaderID: "L1")

        #expect(tree.probePlan(forFrameID: "main", candidateCount: 15, remainingFrameBudget: 10) == .allCrossSite)
    }

    @Test func probePlanResolvesOwnersWhenLocalCountDoesNotExceedCandidatesAndCap() {
        let tree = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1", "c2"]]
        )

        #expect(tree.probePlan(forFrameID: "main", candidateCount: 2, remainingFrameBudget: 10) == .resolveOwners(frameIDs: ["c1", "c2"]))
        #expect(tree.probePlan(forFrameID: "main", candidateCount: 17, remainingFrameBudget: 10) == .resolveOwners(frameIDs: ["c1", "c2"]))
    }

    @Test func probePlanFallsBackToDescribeCandidatesWhenHiddenLocalFramesOrCapExceeded() {
        let hiddenHeavy = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1", "c2", "c3", "c4"]]
        )
        #expect(hiddenHeavy.probePlan(forFrameID: "main", candidateCount: 2, remainingFrameBudget: 10) == .describeCandidates(localChildIDs: ["c1", "c2", "c3", "c4"]))

        let overCap = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1", "c2", "c3"]]
        )
        #expect(
            overCap.probePlan(forFrameID: "main", candidateCount: 10, remainingFrameBudget: 10, maxOwnerLookups: 2)
                == .describeCandidates(localChildIDs: ["c1", "c2", "c3"])
        )

        let atDefaultCap = (1...MCPSnapshotFrameTree.maxOwnerLookups).map { "c\($0)" }
        let treeAtCap = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": atDefaultCap]
        )
        #expect(
            treeAtCap.probePlan(forFrameID: "main", candidateCount: atDefaultCap.count, remainingFrameBudget: 10)
                == .resolveOwners(frameIDs: atDefaultCap)
        )

        let overDefaultCap = atDefaultCap + ["c33"]
        let treeOverCap = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": overDefaultCap]
        )
        #expect(
            treeOverCap.probePlan(forFrameID: "main", candidateCount: overDefaultCap.count, remainingFrameBudget: 10)
                == .describeCandidates(localChildIDs: Set(overDefaultCap))
        )
    }

    @Test func detectsNewLocalChildrenInsertedMidSnapshotUnderVisitedParentsOnly() {
        let before = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1"], "c1": []]
        )
        let unchanged = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1"]]
        )
        let removedOnly = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: [:]
        )
        let addedUnderMain = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1", "c2"]]
        )
        let addedUnderUnvisited = MCPSnapshotFrameTree(
            mainFrameID: "main",
            loaderID: "L1",
            directLocalChildrenByParent: ["main": ["c1"], "unvisited": ["c9"]]
        )

        #expect(!before.hasNewLocalChildren(in: unchanged, under: ["main", "c1"]))
        #expect(!before.hasNewLocalChildren(in: removedOnly, under: ["main", "c1"]))
        #expect(before.hasNewLocalChildren(in: addedUnderMain, under: ["main"]))
        #expect(!before.hasNewLocalChildren(in: addedUnderUnvisited, under: ["main", "c1"]))
        #expect(before.hasNewLocalChildren(in: addedUnderUnvisited, under: ["unvisited"]))
    }

    @Test func extractsIframeBackendNodeIDsInTreeOrder() {
        let nodes: [[String: Any]] = [
            ["role": ["value": "RootWebArea"], "backendDOMNodeId": 1],
            ["role": ["value": "Iframe"], "backendDOMNodeId": 10],
            ["role": ["value": "Iframe"]],
            ["role": ["value": "button"], "backendDOMNodeId": 20],
            ["role": ["value": "Iframe"], "backendDOMNodeId": 30, "ignored": true],
        ]

        #expect(MCPSnapshotFrameTree.iframeBackendNodeIDs(in: nodes) == [10, 30])
    }
}
