import CraCore
import Foundation
import Testing

struct MCPStreamReaderTests {
    @Test func readsMultiChunkUTF8AndBase64UntilEOF() throws {
        var reader = MCPStreamReader()
        let first = try reader.append(chunk: ["data": "%PDF-1.7\n", "eof": false])
        #expect(!first)
        #expect(reader.consecutiveEmptyChunks == 0)

        let secondBytes = Data([0x00, 0x01, 0x02, 0xFF])
        let second = try reader.append(chunk: [
            "data": secondBytes.base64EncodedString(),
            "base64Encoded": true,
            "eof": false,
        ])
        #expect(!second)

        let done = try reader.append(chunk: ["data": "%%EOF", "eof": true])
        #expect(done)
        #expect(reader.data == Data("%PDF-1.7\n".utf8) + secondBytes + Data("%%EOF".utf8))
    }

    @Test func allowsEmptyFinalEOFChunk() throws {
        var reader = MCPStreamReader(maxConsecutiveEmptyChunks: 2)
        #expect(try !reader.append(chunk: ["data": "abc", "eof": false]))
        #expect(try !reader.append(chunk: ["data": "", "eof": false]))
        #expect(reader.consecutiveEmptyChunks == 1)
        // Final empty chunk with eof=true must succeed even at threshold - 1.
        #expect(try reader.append(chunk: ["data": "", "eof": true]))
        #expect(reader.consecutiveEmptyChunks == 0)
        #expect(reader.data == Data("abc".utf8))
    }

    @Test func transientEmptyChunksResetWhenDataArrives() throws {
        var reader = MCPStreamReader(maxConsecutiveEmptyChunks: 3)
        #expect(try !reader.append(chunk: ["data": "", "eof": false]))
        #expect(try !reader.append(chunk: ["data": ""]))
        #expect(reader.consecutiveEmptyChunks == 2)
        // Non-empty chunk resets the empty counter.
        #expect(try !reader.append(chunk: ["data": "x", "eof": false]))
        #expect(reader.consecutiveEmptyChunks == 0)
        #expect(try !reader.append(chunk: ["data": "", "eof": false]))
        #expect(try !reader.append(chunk: ["data": "", "eof": false]))
        #expect(reader.consecutiveEmptyChunks == 2)
        #expect(try reader.append(chunk: ["data": "y", "eof": true]))
        #expect(reader.data == Data("xy".utf8))
    }

    @Test func abortsAtConsecutiveEmptyChunkThreshold() throws {
        var reader = MCPStreamReader(maxConsecutiveEmptyChunks: 3)
        #expect(try !reader.append(chunk: ["data": "", "eof": false]))
        #expect(try !reader.append(chunk: ["data": "", "base64Encoded": true, "eof": false]))
        #expect(throws: MCPStreamReader.Failure.stalled(emptyChunks: 3)) {
            _ = try reader.append(chunk: ["data": "", "eof": false])
        }
    }

    @Test func rejectsMissingOrNonStringData() {
        var reader = MCPStreamReader()
        #expect(throws: MCPStreamReader.Failure.invalidChunk) {
            _ = try reader.append(chunk: ["eof": true])
        }
        #expect(throws: MCPStreamReader.Failure.invalidChunk) {
            _ = try reader.append(chunk: ["data": 42, "eof": true])
        }
    }

    @Test func distinguishesInvalidBase64FromSizeOverflow() {
        var reader = MCPStreamReader(maxBytes: 100)
        #expect(throws: MCPStreamReader.Failure.invalidBase64) {
            _ = try reader.append(chunk: ["data": "!!!not-base64!!!", "base64Encoded": true, "eof": false])
        }
        #expect(MCPStreamReader.Failure.invalidBase64.message(label: "PDF") !=
                MCPStreamReader.Failure.exceedsLimit(maxBytes: 100).message(label: "PDF"))
    }

    @Test func enforcesExactDefault16MiBBoundary() throws {
        #expect(MCPStreamReader.defaultMaxBytes == 16_777_216)

        var exact = MCPStreamReader()
        let full = String(repeating: "A", count: MCPStreamReader.defaultMaxBytes)
        #expect(try exact.append(chunk: ["data": full, "eof": true]))
        #expect(exact.data.count == MCPStreamReader.defaultMaxBytes)

        var over = MCPStreamReader()
        #expect(try !over.append(chunk: ["data": full, "eof": false]))
        #expect(throws: MCPStreamReader.Failure.exceedsLimit(maxBytes: MCPStreamReader.defaultMaxBytes)) {
            _ = try over.append(chunk: ["data": "B", "eof": true])
        }
    }

    @Test func failureMessagesUseLabelAndReadableLimit() {
        #expect(MCPStreamReader.Failure.invalidChunk.message(label: "PDF") == "Invalid PDF chunk.")
        #expect(MCPStreamReader.Failure.invalidBase64.message(label: "PDF") == "Invalid base64 data in PDF chunk.")
        #expect(MCPStreamReader.Failure.exceedsLimit(maxBytes: 16_777_216).message(label: "PDF") == "PDF exceeds 16 MiB.")
        #expect(MCPStreamReader.Failure.exceedsLimit(maxBytes: 1024).message(label: "PDF") == "PDF exceeds 1024 bytes.")
        #expect(MCPStreamReader.Failure.stalled(emptyChunks: 16).message(label: "PDF") == "PDF stream stalled after 16 empty chunks.")
        #expect(MCPStreamReader.Failure.invalidChunk.errorDescription == "Invalid stream chunk.")
    }

    @Test func clampsNonPositiveConfiguration() {
        let reader = MCPStreamReader(maxBytes: -10, maxConsecutiveEmptyChunks: 0)
        #expect(reader.maxBytes == 0)
        #expect(reader.maxConsecutiveEmptyChunks == 1)
    }

    @Test func readAllClosesOnceOnSuccess() async throws {
        var chunks: [[String: Any]] = [
            ["data": "%PDF-", "eof": false],
            ["data": "1.7", "eof": true],
        ]
        var closeCount = 0
        let data = try await MCPStreamReader.readAll(
            readChunk: { chunks.removeFirst() },
            close: { closeCount += 1 }
        )
        #expect(data == Data("%PDF-1.7".utf8))
        #expect(closeCount == 1)
    }

    @Test func readAllClosesOnceOnHappyPathCloseError() async {
        struct CloseFailed: Error, Equatable {}
        var closeCount = 0
        await #expect(throws: CloseFailed.self) {
            _ = try await MCPStreamReader.readAll(
                readChunk: { ["data": "ok", "eof": true] },
                close: {
                    closeCount += 1
                    throw CloseFailed()
                }
            )
        }
        #expect(closeCount == 1)
    }

    @Test func readAllClosesOnceOnEmptySpinAndPreservesOriginalError() async {
        struct CloseFailed: Error {}
        var closeCount = 0
        var reads = 0
        await #expect(throws: MCPStreamReader.Failure.stalled(emptyChunks: 2)) {
            _ = try await MCPStreamReader.readAll(
                maxConsecutiveEmptyChunks: 2,
                readChunk: {
                    reads += 1
                    return ["data": "", "eof": false]
                },
                close: {
                    closeCount += 1
                    throw CloseFailed()
                }
            )
        }
        #expect(reads == 2)
        #expect(closeCount == 1)
    }

    @Test func readAllClosesOnceOnReadError() async {
        struct ReadFailed: Error, Equatable {}
        var closeCount = 0
        await #expect(throws: ReadFailed.self) {
            _ = try await MCPStreamReader.readAll(
                readChunk: { throw ReadFailed() },
                close: { closeCount += 1 }
            )
        }
        #expect(closeCount == 1)
    }

    @Test func readAllClosesOnceWhenPreCancelled() async {
        var closeCount = 0
        var reads = 0
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MCPStreamReader.readAll(
                readChunk: {
                    reads += 1
                    return ["data": "a", "eof": false]
                },
                close: {
                    closeCount += 1
                }
            )
        }
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(reads == 0)
        #expect(closeCount == 1)
    }

    @Test func readAllClosesOnceOnTaskCancellation() async {
        var closeCount = 0
        var reads = 0
        let task = Task {
            try await MCPStreamReader.readAll(
                readChunk: {
                    reads += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                    return ["data": "a", "eof": false]
                },
                close: {
                    closeCount += 1
                }
            )
        }
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(reads == 1)
        #expect(closeCount == 1)
    }
}
