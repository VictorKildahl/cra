import Darwin
import Foundation
import Testing
@testable import CraCore

/// The private copies page_upload makes, and how big they can be (discussion #2660).
struct MCPUploadCopyTests {
    private func inFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-upload-copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func copy(_ source: URL, to destination: URL, clones: Bool = true, isCancelled: () -> Bool = { false }) throws -> MCPUploadCopy.Way {
        let fd = open(source.path, O_RDONLY)
        try #require(fd >= 0)
        defer { close(fd) }
        var info = stat()
        try #require(fstat(fd, &info) == 0)
        return try MCPUploadCopy.make(from: fd, size: Int64(info.st_size), to: destination.path, clones: clones, isCancelled: isCancelled)
    }

    private func mode(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    /// 16 MiB a file was too little for Google Drive: a video of 1.5 GB goes, four of 2 GiB fill a tab.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660")) func aFileCanBeTwoGigabytes() {
        let gigabyte: Int64 = 1 << 30
        #expect(MCPUploadLimits.allows(bytes: 16 * 1024 * 1024 + 1, staged: 0))
        #expect(MCPUploadLimits.allows(bytes: 2 * gigabyte, staged: 6 * gigabyte))
        #expect(!MCPUploadLimits.allows(bytes: 2 * gigabyte + 1, staged: 0))
        #expect(!MCPUploadLimits.allows(bytes: 1, staged: 8 * gigabyte))
        #expect(!MCPUploadLimits.allows(bytes: -1, staged: 0))
        #expect(!MCPUploadLimits.allows(bytes: .max, staged: 1))
    }

    /// A slow disk gets the time the request has, and the answer still comes before the request times out.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660")) func anUploadHasTimeToCopy() {
        let call: [String: Any] = ["method": "tools/call", "params": ["name": "page_upload", "arguments": ["tabId": "a"]]]
        #expect(MCPInputPlan.uploadBudget > MCPInputPlan.durationBudget(text: ""))
        #expect(MCPInputPlan.uploadBudget < MCPProtocol.responseTimeout(parsed: call))
        #expect(MCPInputPlan.uploadBudget * 20_000_000 > Double(MCPUploadLimits.fileBytes))
    }

    /// A written copy never fills the disk; a small file goes as before, whatever is left.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660")) func aWrittenCopyLeavesRoomOnTheDisk() {
        let gigabyte: Int64 = 1 << 30
        #expect(MCPUploadLimits.fits(bytes: gigabyte, free: 2 * gigabyte))
        #expect(!MCPUploadLimits.fits(bytes: gigabyte, free: 2 * gigabyte - 1))
        #expect(MCPUploadLimits.fits(bytes: MCPUploadLimits.smallBytes, free: 0))
        #expect(MCPUploadLimits.fits(bytes: gigabyte, free: nil))
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660"), arguments: [true, false])
    func theCopyIsPrivateAndKeepsTheBytes(clones: Bool) throws {
        try inFolder { folder in
            let source = folder.appendingPathComponent("a.bin"), destination = folder.appendingPathComponent("b.bin")
            // More than one buffer, and not a whole number of them.
            let bytes = Data((0..<600_001).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            try bytes.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: source.path)
            let way = try copy(source, to: destination, clones: clones)
            if !clones { #expect(way == .written) }
            #expect(try Data(contentsOf: destination) == bytes)
            #expect(try mode(destination) == 0o600)
            // What happens to the file afterwards doesn't reach the copy.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
            try Data("changed".utf8).write(to: source)
            #expect(try Data(contentsOf: destination) == bytes)
        }
    }

    /// A file locked in the Finder: its copy isn't locked, so it can be removed with the tab.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660")) func aLockedFilesCopyCanBeRemoved() throws {
        try inFolder { folder in
            let source = folder.appendingPathComponent("locked.txt"), destination = folder.appendingPathComponent("copy.txt")
            try Data("locked".utf8).write(to: source)
            #expect(chflags(source.path, UInt32(UF_IMMUTABLE)) == 0)
            defer { _ = chflags(source.path, 0) }
            _ = try copy(source, to: destination)
            #expect(unlink(destination.path) == 0)
        }
    }

    /// A cancelled upload stops writing at once instead of finishing gigabytes nobody wants.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660")) func aCancelledCopyStops() throws {
        try inFolder { folder in
            let source = folder.appendingPathComponent("a.bin"), destination = folder.appendingPathComponent("b.bin")
            try Data(count: 2_000_000).write(to: source)
            var asked = 0
            #expect(throws: MCPUploadCopy.Failure.cancelled) {
                try copy(source, to: destination, clones: false) { asked += 1; return asked > 2 }
            }
            #expect(try Data(contentsOf: destination).count < 2_000_000)
        }
    }

    /// A file that grew after its size was allowed isn't copied, so it can't get past the limits.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660"), arguments: [true, false])
    func aFileThatGrewIsRefused(clones: Bool) throws {
        try inFolder { folder in
            let source = folder.appendingPathComponent("a.txt"), destination = folder.appendingPathComponent("b.txt")
            try Data("longer now".utf8).write(to: source)
            let fd = open(source.path, O_RDONLY)
            defer { close(fd) }
            #expect(throws: MCPUploadCopy.Failure.changed) {
                try MCPUploadCopy.make(from: fd, size: 4, to: destination.path, clones: clones)
            }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/2660"), arguments: [true, false])
    func aCopyNeverReplacesAFile(clones: Bool) throws {
        try inFolder { folder in
            let source = folder.appendingPathComponent("a.txt"), destination = folder.appendingPathComponent("b.txt")
            try Data("new".utf8).write(to: source)
            try Data("old".utf8).write(to: destination)
            #expect(throws: MCPUploadCopy.Failure.create) { try copy(source, to: destination, clones: clones) }
            #expect(try Data(contentsOf: destination) == Data("old".utf8))
        }
    }
}
