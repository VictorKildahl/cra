import Testing
@testable import CraCore

@Suite("MCPRequestURLMap")
struct MCPRequestURLMapTests {
    @Test("Default capacity is 1000 and starts empty")
    func defaults() {
        let map = MCPRequestURLMap()
        #expect(map.capacity == 1000)
        #expect(map.count == 0)
        #expect(map.isEmpty)
        #expect(map["missing"] == nil)
    }

    @Test("Non-positive capacity clamps to 1", arguments: [0, -1, -100, Int.min])
    func clampsNonPositiveCapacity(requested: Int) {
        var map = MCPRequestURLMap(capacity: requested)
        #expect(map.capacity == 1)
        map.set("https://a.example", for: "r1")
        map.set("https://b.example", for: "r2")
        #expect(map.count == 1)
        #expect(map["r1"] == nil)
        #expect(map["r2"] == "https://b.example")
    }

    @Test("Large capacity near Int.max does not overflow compaction threshold")
    func largeCapacityNoOverflow() {
        var map = MCPRequestURLMap(capacity: Int.max)
        #expect(map.capacity == Int.max)
        map.set("https://a.example", for: "r1")
        map.set("https://b.example", for: "r2")
        #expect(map.count == 2)
        #expect(map["r1"] == "https://a.example")
        #expect(map["r2"] == "https://b.example")
    }

    @Test("Empty requestID is ignored")
    func ignoresEmptyRequestID() {
        var map = MCPRequestURLMap(capacity: 2)
        map.set("https://a.example", for: "")
        #expect(map.isEmpty)
        #expect(map.count == 0)
        #expect(map[""] == nil)
        #expect(map.removeValue(forKey: "") == nil)
    }

    @Test("Basic insert, overwrite, remove, and removeAll")
    func basicOperations() {
        var map = MCPRequestURLMap(capacity: 4)
        map.set("https://one.example", for: "r1")
        map.set("https://two.example", for: "r2")
        #expect(map.count == 2)
        #expect(!map.isEmpty)
        #expect(map["r1"] == "https://one.example")
        #expect(map["r2"] == "https://two.example")

        map.set("https://one-redirect.example", for: "r1")
        #expect(map.count == 2)
        #expect(map["r1"] == "https://one-redirect.example")

        #expect(map.removeValue(forKey: "r2") == "https://two.example")
        #expect(map.removeValue(forKey: "r2") == nil)
        #expect(map["r2"] == nil)
        #expect(map.count == 1)

        map.removeAll()
        #expect(map.isEmpty)
        #expect(map.count == 0)
        #expect(map["r1"] == nil)
    }

    struct EvictionCase: Sendable, CustomTestStringConvertible {
        let name: String
        let capacity: Int
        let inserts: Int
        let testDescription: String

        init(_ name: String, capacity: Int, inserts: Int) {
            self.name = name
            self.capacity = capacity
            self.inserts = inserts
            self.testDescription = "\(name) (cap=\(capacity), inserts=\(inserts))"
        }
    }

    @Test(
        "Evicts only the oldest entries in FIFO order",
        arguments: [
            EvictionCase("cap 1 overflow", capacity: 1, inserts: 3),
            EvictionCase("cap 3 exact overflow by 1", capacity: 3, inserts: 4),
            EvictionCase("cap 3 multiple overflows", capacity: 3, inserts: 10),
            EvictionCase("default cap 1000 overflow by 1", capacity: MCPRequestURLMap.defaultCapacity, inserts: 1001),
            EvictionCase("default cap 1000 overflow by 500", capacity: MCPRequestURLMap.defaultCapacity, inserts: 1500),
        ]
    )
    func fifoEviction(tc: EvictionCase) {
        var map = MCPRequestURLMap(capacity: tc.capacity)
        for i in 1...tc.inserts {
            map.set("https://example.test/\(i)", for: "r\(i)")
        }

        let firstSurvivor = tc.inserts - tc.capacity + 1
        #expect(map.count == tc.capacity)
        for i in 1..<firstSurvivor {
            #expect(map["r\(i)"] == nil, "Expected evicted key r\(i) to be nil")
        }
        for i in firstSurvivor...tc.inserts {
            #expect(map["r\(i)"] == "https://example.test/\(i)", "Expected recent key r\(i) to survive FIFO eviction")
        }
    }

    @Test("Updating an existing requestID refreshes its order without evicting another entry")
    func redirectRefreshesWithoutEviction() {
        var map = MCPRequestURLMap(capacity: 3)
        map.set("https://one.example", for: "r1")
        map.set("https://two.example", for: "r2")
        map.set("https://three.example", for: "r3")

        // Redirect on r1 refreshes it to newest; r2 becomes oldest.
        map.set("https://one-hop.example", for: "r1")
        #expect(map.count == 3)
        #expect(map["r1"] == "https://one-hop.example")
        #expect(map["r2"] == "https://two.example")
        #expect(map["r3"] == "https://three.example")

        // Inserting r4 evicts r2 (now oldest), preserving r3, r1 (redirected), and r4.
        map.set("https://four.example", for: "r4")
        #expect(map.count == 3)
        #expect(map["r2"] == nil)
        #expect(map["r3"] == "https://three.example")
        #expect(map["r1"] == "https://one-hop.example")
        #expect(map["r4"] == "https://four.example")
    }

    @Test("Delete then reinsert does not let old tombstone evict the new entry")
    func deleteThenReinsertTombstoneSafety() {
        var map = MCPRequestURLMap(capacity: 3)
        map.set("https://old-r1.example", for: "r1")
        map.set("https://r2.example", for: "r2")
        map.set("https://r3.example", for: "r3")

        #expect(map.removeValue(forKey: "r1") == "https://old-r1.example")
        // Reinserting r1 puts it at the newest slot; r2 is now oldest.
        map.set("https://new-r1.example", for: "r1")
        #expect(map.count == 3)

        map.set("https://r4.example", for: "r4")
        #expect(map.count == 3)
        #expect(map["r2"] == nil)
        #expect(map["r3"] == "https://r3.example")
        #expect(map["r1"] == "https://new-r1.example")
        #expect(map["r4"] == "https://r4.example")
    }

    @Test("Delete then insert at capacity does not prematurely evict another live entry")
    func deleteThenInsertAtCapacityNoExtraEviction() {
        var map = MCPRequestURLMap(capacity: 3)
        map.set("https://r1.example", for: "r1")
        map.set("https://r2.example", for: "r2")
        map.set("https://r3.example", for: "r3")

        // Remove middle key; count drops to 2.
        #expect(map.removeValue(forKey: "r2") == "https://r2.example")
        // Insert r4; fills freed slot without evicting r1.
        map.set("https://r4.example", for: "r4")
        #expect(map.count == 3)
        #expect(map["r1"] == "https://r1.example")
        #expect(map["r2"] == nil)
        #expect(map["r3"] == "https://r3.example")
        #expect(map["r4"] == "https://r4.example")
    }

    @Test("Removing last entry leaves map empty and reusable")
    func removeLastEntryResetsCleanly() {
        var map = MCPRequestURLMap(capacity: 2)
        map.set("https://a.example", for: "r1")
        map.set("https://b.example", for: "r2")
        #expect(map.removeValue(forKey: "r1") == "https://a.example")
        #expect(map.removeValue(forKey: "r2") == "https://b.example")
        #expect(map.isEmpty)
        #expect(map.count == 0)

        map.set("https://c.example", for: "r3")
        map.set("https://d.example", for: "r4")
        map.set("https://e.example", for: "r5")
        #expect(map.count == 2)
        #expect(map["r3"] == nil)
        #expect(map["r4"] == "https://d.example")
        #expect(map["r5"] == "https://e.example")
    }

    @Test("removeAll followed by insertions preserves FIFO order")
    func removeAllThenReuse() {
        var map = MCPRequestURLMap(capacity: 2)
        map.set("https://a.example", for: "r1")
        map.set("https://b.example", for: "r2")
        map.removeAll()
        #expect(map.isEmpty)

        map.set("https://c.example", for: "r3")
        map.set("https://d.example", for: "r4")
        map.set("https://e.example", for: "r5")
        #expect(map.count == 2)
        #expect(map["r3"] == nil)
        #expect(map["r4"] == "https://d.example")
        #expect(map["r5"] == "https://e.example")
    }

    @Test("Stress: 20k sequential inserts preserve newest 1000")
    func stressSequentialInserts() {
        var map = MCPRequestURLMap()
        let total = 20_000
        for i in 1...total {
            map.set("https://example.test/\(i)", for: "req-\(i)")
        }
        #expect(map.count == MCPRequestURLMap.defaultCapacity)
        #expect(map["req-1"] == nil)
        #expect(map["req-\(total - MCPRequestURLMap.defaultCapacity)"] == nil)
        #expect(map["req-\(total - MCPRequestURLMap.defaultCapacity + 1)"] == "https://example.test/\(total - MCPRequestURLMap.defaultCapacity + 1)")
        #expect(map["req-\(total)"] == "https://example.test/\(total)")
    }

    @Test("Stress: 20k alternating insert and remove keeps count bounded and accurate")
    func stressAlternatingInsertRemove() {
        var map = MCPRequestURLMap()
        // Populate to 999 steady entries, then churn 1 key 20k times.
        for i in 1...999 {
            map.set("https://keep.example/\(i)", for: "keep-\(i)")
        }
        for i in 1...20_000 {
            let key = "churn-\(i)"
            map.set("https://churn.example/\(i)", for: key)
            #expect(map.count == 1000)
            #expect(map.removeValue(forKey: key) == "https://churn.example/\(i)")
            #expect(map.count == 999)
        }
        #expect(map["keep-1"] == "https://keep.example/1")
        #expect(map["keep-999"] == "https://keep.example/999")
    }

    @Test("Stress: 20k single-entry insert/remove churn empties cleanly")
    func stressSingleEntryChurn() {
        var map = MCPRequestURLMap()
        for i in 1...20_000 {
            map.set("https://single.example/\(i)", for: "s")
            #expect(map["s"] == "https://single.example/\(i)")
            #expect(map.removeValue(forKey: "s") == "https://single.example/\(i)")
        }
        #expect(map.isEmpty)
    }

    @Test("Stress: 10k repeated redirects on one key do not evict peers")
    func stressRepeatedRedirects() {
        var map = MCPRequestURLMap()
        for i in 1...1000 {
            map.set("https://peer.example/\(i)", for: "peer-\(i)")
        }
        for hop in 1...10_000 {
            map.set("https://redirect.example/\(hop)", for: "peer-1")
        }
        #expect(map.count == 1000)
        #expect(map["peer-1"] == "https://redirect.example/10000")
        #expect(map["peer-2"] == "https://peer.example/2")
        #expect(map["peer-1000"] == "https://peer.example/1000")

        // Next new insert evicts peer-2 (oldest un-redirected key).
        map.set("https://new.example", for: "new-1")
        #expect(map.count == 1000)
        #expect(map["peer-2"] == nil)
        #expect(map["peer-3"] == "https://peer.example/3")
        #expect(map["peer-1"] == "https://redirect.example/10000")
        #expect(map["new-1"] == "https://new.example")
    }
}
