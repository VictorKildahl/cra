import Foundation

/// Pure accessibility-tree scoping for `page_snapshot(rootRef:)`.
public enum MCPSnapshotSubtree {
    public struct Scope: Equatable, Sendable {
        public let treeIndex: Int
        public let depth: Int
        public let allowedNodeIDs: Set<String>

        public init(treeIndex: Int, depth: Int, allowedNodeIDs: Set<String>) {
            self.treeIndex = treeIndex
            self.depth = depth
            self.allowedNodeIDs = allowedNodeIDs
        }
    }

    public static let staleRootRefMessage = "Stale or unknown rootRef. Run page_snapshot again; refs never retarget another node."
    public static let missingSelectorScopeMessage = "Selector target is not present in the accessibility tree (it may be hidden or inside an editable field)."

    private static let skippedRoles: Set<String> = ["InlineTextBox", "generic", "none"]
    private static let nonRefRoles: Set<String> = ["InlineTextBox", "generic", "none", "StaticText", "LineBreak"]

    /// Computes child adjacency from `childIds` plus any `parentId`-only links.
    private static func childMap(in nodes: [[String: Any]]) -> [String: [String]] {
        var children: [String: [String]] = [:]
        var seen: [String: Set<String>] = [:]
        func link(parent: String, child: String) {
            if seen[parent, default: []].insert(child).inserted {
                children[parent, default: []].append(child)
            }
        }
        for node in nodes {
            guard let id = node["nodeId"] as? String else { continue }
            for child in node["childIds"] as? [String] ?? [] {
                link(parent: id, child: child)
            }
            if let parent = node["parentId"] as? String {
                link(parent: parent, child: id)
            }
        }
        return children
    }

    /// Returns accessibility node IDs suppressed because they descend from an editable control.
    /// Computed on each full frame tree before subtree scoping so sensitive values/children never leak.
    public static func suppressedNodeIDs(in nodes: [[String: Any]]) -> Set<String> {
        let children = childMap(in: nodes)
        var suppressed: Set<String> = []
        var stack: [String] = []
        for node in nodes {
            let role = (node["role"] as? [String: Any])?["value"] as? String ?? ""
            let editable = (node["properties"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == "editable" }
            if editable || ["textbox", "searchbox", "combobox"].contains(role),
               let id = node["nodeId"] as? String {
                stack += children[id] ?? []
            }
        }
        while let id = stack.popLast() {
            if suppressed.insert(id).inserted {
                stack += children[id] ?? []
            }
        }
        return suppressed
    }

    /// Whether an AX node is eligible to hold a `page_snapshot` ref in `treeIndex`.
    public static func isRefEligible(_ node: [String: Any], treeIndex: Int) -> Bool {
        guard node["ignored"] as? Bool != true else { return false }
        let role = (node["role"] as? [String: Any])?["value"] as? String ?? ""
        if nonRefRoles.contains(role) { return false }
        if treeIndex > 0 && role == "RootWebArea" { return false }
        return true
    }

    /// Locates the ref-eligible root AX node for `rootBackendNodeID` across frame trees and collects
    /// its full descendant `nodeId` set (traversing through ignored/generic wrapper nodes).
    /// Returns nil when absent, ignored, suppressed, or non-ref-eligible; never falls back to the page.
    public static func scope(
        rootBackendNodeID: Int,
        trees: [[[String: Any]]],
        frameTrees: [Int: Int],
        suppressedByTree: [Set<String>]
    ) -> Scope? {
        findScope(rootBackendNodeID: rootBackendNodeID, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressedByTree, allowNonRefContainers: false)
    }

    /// Locates the DOM element's AX subtree for `page_snapshot(selector:)`, allowing generic/ignored container nodes
    /// while still excluding anything suppressed under an editable control.
    public static func scopeForSelector(
        rootBackendNodeID: Int,
        trees: [[[String: Any]]],
        frameTrees: [Int: Int],
        suppressedByTree: [Set<String>]
    ) -> Scope? {
        findScope(rootBackendNodeID: rootBackendNodeID, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressedByTree, allowNonRefContainers: true)
    }

    private static func findScope(
        rootBackendNodeID: Int,
        trees: [[[String: Any]]],
        frameTrees: [Int: Int],
        suppressedByTree: [Set<String>],
        allowNonRefContainers: Bool
    ) -> Scope? {
        guard !trees.isEmpty else { return nil }
        var visitedTrees: Set<Int> = []

        func descendants(from rootID: String, in nodes: [[String: Any]]) -> Set<String> {
            let children = childMap(in: nodes)
            var allowed: Set<String> = []
            var stack = [rootID]
            while let id = stack.popLast() {
                if allowed.insert(id).inserted {
                    stack += children[id] ?? []
                }
            }
            return allowed
        }

        func search(_ index: Int, depth: Int) -> Scope? {
            guard trees.indices.contains(index), visitedTrees.insert(index).inserted else { return nil }
            let nodes = trees[index]
            let suppressed = suppressedByTree.indices.contains(index) ? suppressedByTree[index] : []
            var fallbackMatchID: String?
            for node in nodes {
                guard let id = node["nodeId"] as? String, !suppressed.contains(id) else { continue }
                let ignored = node["ignored"] as? Bool == true
                let role = (node["role"] as? [String: Any])?["value"] as? String ?? ""
                let backend = node["backendDOMNodeId"] as? Int
                if !ignored && !skippedRoles.contains(role) && !(index > 0 && role == "RootWebArea") {
                    if isRefEligible(node, treeIndex: index), backend == rootBackendNodeID {
                        return Scope(treeIndex: index, depth: depth, allowedNodeIDs: descendants(from: id, in: nodes))
                    }
                    if let backend, let inner = frameTrees[backend], let found = search(inner, depth: depth + 1) {
                        return found
                    }
                }
                if allowNonRefContainers, fallbackMatchID == nil, backend == rootBackendNodeID {
                    fallbackMatchID = id
                }
            }
            if let fallbackMatchID {
                return Scope(treeIndex: index, depth: depth, allowedNodeIDs: descendants(from: fallbackMatchID, in: nodes))
            }
            return nil
        }

        return search(0, depth: 0)
    }

    /// Counts distinct same-site descendant frames reachable inside `scope`.
    public static func descendantFrameCount(
        scope: Scope,
        trees: [[[String: Any]]],
        frameTrees: [Int: Int],
        suppressedByTree: [Set<String>]
    ) -> Int {
        var visitedTrees: Set<Int> = [scope.treeIndex]
        var count = 0

        func walk(_ index: Int, allowed: Set<String>?) {
            guard trees.indices.contains(index) else { return }
            let suppressed = suppressedByTree.indices.contains(index) ? suppressedByTree[index] : []
            for node in trees[index] where node["ignored"] as? Bool != true {
                guard let id = node["nodeId"] as? String else { continue }
                if let allowed, !allowed.contains(id) { continue }
                if suppressed.contains(id) { continue }
                let role = (node["role"] as? [String: Any])?["value"] as? String ?? ""
                if skippedRoles.contains(role) || (index > 0 && role == "RootWebArea") { continue }
                if let backend = node["backendDOMNodeId"] as? Int,
                   let inner = frameTrees[backend],
                   visitedTrees.insert(inner).inserted {
                    count += 1
                    walk(inner, allowed: nil)
                }
            }
        }

        walk(scope.treeIndex, allowed: scope.allowedNodeIDs)
        return count
    }
}
