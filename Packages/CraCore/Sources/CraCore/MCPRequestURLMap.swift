import Foundation

/// Bounded FIFO map of in-flight CDP `requestId` → URL strings for `MCPPage`.
/// Updating an existing `requestId` (HTTP redirect) refreshes its position to the newest end
/// without evicting another live request; inserting a new key at capacity evicts only the oldest
/// live entry in amortized O(1) time.
public struct MCPRequestURLMap: Sendable {
    public static let defaultCapacity = 1000

    public let capacity: Int
    private var entries: [String: (url: String, generation: UInt64)] = [:]
    private var order: [(key: String, generation: UInt64)] = []
    private var head = 0
    private var nextGeneration: UInt64 = 1

    public init(capacity: Int = Self.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }

    public subscript(_ requestID: String) -> String? {
        entries[requestID]?.url
    }

    public mutating func set(_ url: String, for requestID: String) {
        guard !requestID.isEmpty else { return }
        if entries[requestID] == nil {
            while entries.count >= capacity, head < order.count {
                let oldest = order[head]
                head += 1
                if entries[oldest.key]?.generation == oldest.generation {
                    entries.removeValue(forKey: oldest.key)
                }
            }
        }
        let generation = nextGeneration
        nextGeneration &+= 1
        entries[requestID] = (url: url, generation: generation)
        order.append((key: requestID, generation: generation))
        compactIfNeeded()
    }

    @discardableResult
    public mutating func removeValue(forKey requestID: String) -> String? {
        guard let removed = entries.removeValue(forKey: requestID) else { return nil }
        if entries.isEmpty {
            order.removeAll()
            head = 0
            nextGeneration = 1
        }
        return removed.url
    }

    public mutating func removeAll() {
        entries.removeAll()
        order.removeAll()
        head = 0
        nextGeneration = 1
    }

    private mutating func compactIfNeeded() {
        let doubled = capacity.multipliedReportingOverflow(by: 2)
        let threshold = doubled.overflow ? Int.max : max(doubled.partialValue, 64)
        guard order.count >= threshold else { return }
        var live: [(key: String, generation: UInt64)] = []
        live.reserveCapacity(entries.count)
        for slot in order[head...] {
            if entries[slot.key]?.generation == slot.generation {
                live.append(slot)
            }
        }
        order = live
        head = 0
    }
}
