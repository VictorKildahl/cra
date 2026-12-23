import Foundation

/// Local-frame hierarchy parsed from CDP's `Page.getFrameTree` response.
///
/// Chromium's `InspectorPageAgent::BuildObjectForFrameTree` only recurses into same-process
/// `LocalFrame` children—the exact frame set `Accessibility.getFullAXTree(frameId:)` can
/// inspect. Out-of-process cross-site iframes (`RemoteFrame`) never appear here, so snapshot
/// collection can skip serial `DOM.describeNode` + `Accessibility.getFullAXTree` round-trips
/// for them without caching frame state across snapshots.
public struct MCPSnapshotFrameTree: Equatable, Sendable {
    public enum ProbePlan: Equatable, Sendable {
        /// No candidate iframe nodes or the child-frame cap has already been reached.
        case none
        /// This frame has no same-process child frames; every candidate iframe is cross-site.
        case allCrossSite
        /// Resolve owning `backendNodeId`s for these direct local child frames via `DOM.getFrameOwner`.
        case resolveOwners(frameIDs: [String])
        /// Fall back to `DOM.describeNode` per candidate and only fetch AX trees for `localChildIDs`.
        case describeCandidates(localChildIDs: Set<String>)
    }

    public static let maxChildFrames = 10
    public static let maxOwnerLookups = 32

    public let mainFrameID: String
    public let loaderID: String
    public let directLocalChildrenByParent: [String: [String]]

    public init(mainFrameID: String, loaderID: String, directLocalChildrenByParent: [String: [String]] = [:]) {
        self.mainFrameID = mainFrameID
        self.loaderID = loaderID
        self.directLocalChildrenByParent = directLocalChildrenByParent
    }

    /// Parses the `frameTree` dictionary inside a `Page.getFrameTree` CDP response.
    public init?(frameTree: [String: Any]) {
        guard let frame = frameTree["frame"] as? [String: Any],
              let loaderID = frame["loaderId"] as? String else {
            return nil
        }
        let mainID = frame["id"] as? String ?? ""
        var childrenByParent: [String: [String]] = [:]
        if !mainID.isEmpty {
            var visited: Set<String> = [mainID]

            func walk(node: [String: Any], parentID: String) {
                guard let children = node["childFrames"] as? [[String: Any]], !children.isEmpty else { return }
                var direct: [String] = []
                for child in children {
                    guard let childFrame = child["frame"] as? [String: Any],
                          let childID = childFrame["id"] as? String, !childID.isEmpty,
                          visited.insert(childID).inserted else { continue }
                    direct.append(childID)
                    walk(node: child, parentID: childID)
                }
                if !direct.isEmpty {
                    childrenByParent[parentID] = direct
                }
            }

            walk(node: frameTree, parentID: mainID)
        }
        self.mainFrameID = mainID
        self.loaderID = loaderID
        self.directLocalChildrenByParent = childrenByParent
    }

    /// Direct same-process child frame IDs under `parentFrameID`, in frame-tree order.
    public func directLocalChildren(of parentFrameID: String) -> [String] {
        directLocalChildrenByParent[parentFrameID] ?? []
    }

    /// Chooses the minimal-RPC probing strategy for a frame's AX `Iframe` candidates.
    public func probePlan(
        forFrameID frameID: String,
        candidateCount: Int,
        remainingFrameBudget: Int,
        maxOwnerLookups: Int = MCPSnapshotFrameTree.maxOwnerLookups
    ) -> ProbePlan {
        guard candidateCount > 0, remainingFrameBudget > 0 else { return .none }
        let direct = directLocalChildren(of: frameID)
        guard !direct.isEmpty else { return .allCrossSite }
        if direct.count <= candidateCount, direct.count <= maxOwnerLookups {
            return .resolveOwners(frameIDs: direct)
        }
        return .describeCandidates(localChildIDs: Set(direct))
    }

    /// Returns whether `later` gained any direct local child frame under any frame in `visitedParentFrameIDs`.
    /// Catches a same-origin iframe inserted or swapped into process between the opening `Page.getFrameTree`
    /// and `Accessibility.getFullAXTree` while the main document's `loaderId` stayed unchanged.
    public func hasNewLocalChildren(in later: MCPSnapshotFrameTree, under visitedParentFrameIDs: [String]) -> Bool {
        for parentID in visitedParentFrameIDs {
            let before = Set(directLocalChildren(of: parentID))
            for childID in later.directLocalChildren(of: parentID) where !before.contains(childID) {
                return true
            }
        }
        return false
    }

    /// Extracts `backendDOMNodeId`s of `Iframe` AX nodes in tree order.
    public static func iframeBackendNodeIDs(in nodes: [[String: Any]]) -> [Int] {
        nodes.compactMap { node in
            guard (node["role"] as? [String: Any])?["value"] as? String == "Iframe",
                  let backend = node["backendDOMNodeId"] as? Int else { return nil }
            return backend
        }
    }
}
