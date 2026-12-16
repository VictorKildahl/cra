import Foundation

/// A bounded pool shares one agent connection. Each worker owns its target until cleanup
/// finishes. Results stay in request order even when a slow site finishes last.
@MainActor
public enum MCPParallelRead {
    public static func run(_ targets: [String], canContinue: @escaping () -> Bool,
                           read: @escaping @MainActor (String) async -> [String: Any]) async -> [String: Any] {
        var next = 0
        var rows = Array(repeating: MCPProtocol.content("Cancelled before reading.", failed: true), count: targets.count)
        let workers = (0..<min(targets.count, 4)).map { _ in
            Task { @MainActor in
                while next < targets.count && canContinue() {
                    let index = next
                    next += 1
                    rows[index] = await read(targets[index])
                }
            }
        }
        for worker in workers { await worker.value }
        var failed = 0
        // Keep the page's already-encoded JSON. One block per target avoids a second copy
        // of every excerpt and lets callers distinguish a failed read from a missing page.
        let content = rows.map { row -> [String: String] in
            let text = (row["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
            if row["isError"] as? Bool != true && !text.isEmpty { return ["type": "text", "text": text] }
            failed += 1
            let error = try! JSONEncoder().encode(["error": String(text.prefix(1000))])
            return ["type": "text", "text": String(decoding: error, as: UTF8.self)]
        }
        return ["content": content, "isError": failed == targets.count]
    }
}
