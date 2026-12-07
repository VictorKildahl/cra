import Foundation

/// Splits what arrives on an MCP connection into its newline-ended messages. A message over the limit is skipped up to
/// its newline, not read: it comes out as `.oversize` with its first and last bytes, which hold its id
/// (MCPProtocol.oversizeReply), so the sender is told why and the connection goes on. Memory stays bounded by the limit
/// however long the line. Before this, a line over 1 MB ended the connection: one agent's oversized call took Cra's
/// tools away for the rest of its session (the `Cra --mcp` bridge stopped reading).
public struct MCPLines {
    public enum Piece: Equatable {
        case line(Data)
        case oversize(head: Data, tail: Data)
    }

    /// Bytes kept from each end of a skipped line.
    public static let kept = 256
    public let limit: Int
    private var pending = Data()
    private var skipping: (head: Data, tail: Data)?

    public init(limit: Int = MCPProtocol.messageLimit) {
        self.limit = limit
    }

    /// The messages `data` completes, in order.
    public mutating func feed(_ data: Data) -> [Piece] {
        pending.append(data)
        var pieces: [Piece] = []
        while let end = pending.firstIndex(of: 10) {
            let chunk = Data(pending[pending.startIndex..<end])
            pending = Data(pending[pending.index(after: end)...])
            if let skipped = skipping {
                pieces.append(.oversize(head: skipped.head, tail: Data((skipped.tail + chunk).suffix(Self.kept))))
                skipping = nil
            } else if chunk.count <= limit {
                pieces.append(.line(chunk))
            } else {
                pieces.append(.oversize(head: Data(chunk.prefix(Self.kept)), tail: Data(chunk.suffix(Self.kept))))
            }
        }
        if var skipped = skipping {
            skipped.tail = Data((skipped.tail + pending).suffix(Self.kept))
            skipping = skipped
            pending = Data()
        } else if pending.count > limit {
            skipping = (Data(pending.prefix(Self.kept)), Data(pending.suffix(Self.kept)))
            pending = Data()
        }
        return pieces
    }
}

extension MCPProtocol {
    /// The answer to a skipped message: an error with its id when its first or last bytes show the top-level one
    /// (`{"jsonrpc":"2.0","id":…` at the start, `"id":…}` at the very end), else a null id.
    public static func oversizeReply(head: Data, tail: Data) -> Data {
        let id = oversizeID(head: head, tail: tail) ?? NSNull()
        return (try? JSONSerialization.data(withJSONObject: error(id: id, code: -32600, message: oversizeMessage), options: [.sortedKeys])) ?? Data()
    }

    static func oversizeID(head: Data, tail: Data) -> Any? {
        let value = #"(-?\d{1,15}|"(?:[^"\\]|\\.){0,200}")"#
        let patterns = [(String(decoding: head, as: UTF8.self), #"^\s*\{\s*(?:"jsonrpc"\s*:\s*"2\.0"\s*,\s*)?"id"\s*:\s*"# + value),
                        (String(decoding: tail, as: UTF8.self), #"[,{]\s*"id"\s*:\s*"# + value + #"\s*\}\s*$"#)]
        for (text, pattern) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            if let parsed = try? JSONSerialization.jsonObject(with: Data(text[range].utf8), options: [.fragmentsAllowed]) { return parsed }
        }
        return nil
    }
}
