import Foundation

/// Accumulates Chromium `IO.read` stream chunks with size and consecutive-empty-chunk bounds.
///
/// Chromium's `Page.printToPDF` (`transferMode: "ReturnAsStream"`) returns a handle read through
/// `IO.read`. Bounding consecutive empty non-EOF chunks prevents spinning forever on a stalled
/// stream while still allowing an empty final `eof: true` chunk, and separating base64 decoding
/// from the byte cap avoids misreporting corrupt payloads as oversized exports.
public struct MCPStreamReader: Sendable {
    public static let defaultMaxBytes = 16_777_216
    public static let defaultMaxConsecutiveEmptyChunks = 16

    public enum Failure: Error, Equatable, Sendable, LocalizedError {
        case invalidChunk
        case invalidBase64
        case exceedsLimit(maxBytes: Int)
        case stalled(emptyChunks: Int)

        public func message(label: String = "stream") -> String {
            switch self {
            case .invalidChunk:
                "Invalid \(label) chunk."
            case .invalidBase64:
                "Invalid base64 data in \(label) chunk."
            case .exceedsLimit(let maxBytes):
                maxBytes == MCPStreamReader.defaultMaxBytes
                    ? "\(label) exceeds 16 MiB."
                    : "\(label) exceeds \(maxBytes) bytes."
            case .stalled(let emptyChunks):
                "\(label) stream stalled after \(emptyChunks) empty chunks."
            }
        }

        public var errorDescription: String? { message() }
    }

    public let maxBytes: Int
    public let maxConsecutiveEmptyChunks: Int
    public private(set) var data = Data()
    public private(set) var consecutiveEmptyChunks = 0

    public init(
        maxBytes: Int = defaultMaxBytes,
        maxConsecutiveEmptyChunks: Int = defaultMaxConsecutiveEmptyChunks
    ) {
        self.maxBytes = max(0, maxBytes)
        self.maxConsecutiveEmptyChunks = max(1, maxConsecutiveEmptyChunks)
    }

    /// Validates, decodes, and appends one `IO.read` response chunk.
    /// Returns `true` when `eof` is reached, or `false` when more chunks should be read.
    public mutating func append(chunk: [String: Any]) throws -> Bool {
        guard let text = chunk["data"] as? String else {
            throw Failure.invalidChunk
        }
        let bytes: Data
        if chunk["base64Encoded"] as? Bool == true {
            guard let decoded = Data(base64Encoded: text) else {
                throw Failure.invalidBase64
            }
            bytes = decoded
        } else {
            bytes = Data(text.utf8)
        }
        guard bytes.count <= maxBytes - data.count else {
            throw Failure.exceedsLimit(maxBytes: maxBytes)
        }
        data.append(bytes)
        if chunk["eof"] as? Bool == true {
            consecutiveEmptyChunks = 0
            return true
        }
        if bytes.isEmpty {
            consecutiveEmptyChunks += 1
            if consecutiveEmptyChunks >= maxConsecutiveEmptyChunks {
                throw Failure.stalled(emptyChunks: consecutiveEmptyChunks)
            }
        } else {
            consecutiveEmptyChunks = 0
        }
        return false
    }

    /// Reads an entire stream using `readChunk` and invokes `close` exactly once on completion,
    /// error, or task cancellation. Close failures propagate only on the normal EOF path so the
    /// original stream error is preserved on failure.
    public static func readAll(
        maxBytes: Int = defaultMaxBytes,
        maxConsecutiveEmptyChunks: Int = defaultMaxConsecutiveEmptyChunks,
        readChunk: () async throws -> [String: Any],
        close: () async throws -> Void
    ) async throws -> Data {
        var reader = MCPStreamReader(
            maxBytes: maxBytes,
            maxConsecutiveEmptyChunks: maxConsecutiveEmptyChunks
        )
        var closed = false
        func closeOnce() async throws {
            guard !closed else { return }
            closed = true
            try await close()
        }
        do {
            while true {
                try Task.checkCancellation()
                let chunk = try await readChunk()
                if try reader.append(chunk: chunk) {
                    try await closeOnce()
                    return reader.data
                }
            }
        } catch {
            try? await closeOnce()
            throw error
        }
    }
}
