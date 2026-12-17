import Foundation

/// A reference never changes identity. Navigation discards refs rather than reusing them.
public struct MCPReferences {
    private var document = ""
    private var sequence = 0
    /// Short 32-bit random prefix per instance prevents cross-tab, sleep, and restart collisions without full-UUID bloat.
    private let prefix = String(UUID().uuidString.prefix(8)).lowercased()
    private var nodes: [String: Int] = [:]
    private var refs: [Int: String] = [:]
    public init() {}

    public mutating func reference(node: Int, document: String) -> String? {
        if self.document != document {
            self.document = document
            nodes.removeAll(); refs.removeAll()
        }
        if let ref = refs[node] { return ref }
        guard nodes.count < 2000 else { return nil }
        sequence += 1
        let ref = "e-\(prefix)-\(sequence)"
        nodes[ref] = node; refs[node] = ref
        return ref
    }

    public mutating func retain(nodes current: Set<Int>, document: String) {
        guard self.document == document else {
            self.document = document
            nodes.removeAll()
            refs.removeAll()
            return
        }
        // Usually every previously referenced node is still present.
        let removed = refs.keys.filter { !current.contains($0) }
        for node in removed {
            if let ref = refs.removeValue(forKey: node) { nodes.removeValue(forKey: ref) }
        }
    }

    public func resolve(_ ref: String, document: String) -> Int? {
        guard self.document == document else { return nil }
        return nodes[ref]
    }
}

/// Keep labels for live refs and the most recent redraws, never for a previous document.
/// A stale label can suggest a replacement but never changes what a ref resolves to.
public struct MCPReferenceLabels {
    public struct Label {
        public let role: String
        public let name: String
        public let document: String
    }

    private var document = ""
    private var live: [String: Label] = [:]
    private var stale: [String: Label] = [:]
    private var history: [String] = []
    private var oldest = 0
    public init() {}

    public subscript(ref: String) -> Label? { live[ref] ?? stale[ref] }

    public mutating func record(_ ref: String, role: String, name: String) {
        live[ref] = Label(role: role, name: name, document: document)
    }

    public mutating func refresh(document: String, references: MCPReferences) {
        guard self.document == document else {
            self.document = document
            live.removeAll()
            stale.removeAll()
            history.removeAll()
            oldest = 0
            return
        }
        let removed = live.keys.filter { references.resolve($0, document: document) == nil }
        for ref in removed {
            if history.count < 2000 {
                history.append(ref)
            } else {
                stale.removeValue(forKey: history[oldest])
                history[oldest] = ref
                oldest = (oldest + 1) % history.count
            }
            stale[ref] = live.removeValue(forKey: ref)
        }
    }
}
