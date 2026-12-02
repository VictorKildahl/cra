import CraCore
import Foundation
import Testing

/// The names `readdir` gives Settings Sync's bundle prune (BundleDirectory.names) and Library ▸ Media (MediaFolderScan).
struct DirectoryEntryTests {
    /// 0.1.61 crashed in Settings Sync's prune: each name was copied out of its entry as all 1024 bytes of `d_name`, but
    /// readdir packs entries only as long as their names, so a short last entry at the end of readdir's buffer was read
    /// past the buffer, into memory that wasn't there. Here the entry ends right where an unreadable page starts.
    @Test(.bug(id: "crash-readdir-name-overread"))
    func aShortEntryAtTheEndOfTheBufferIsReadOnlyAsFarAsItsName() throws {
        let page = Int(getpagesize())
        let mapped = mmap(nil, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
        let memory = try #require(mapped == MAP_FAILED ? nil : mapped)
        defer { munmap(memory, 2 * page) }
        // The page after the entry can't be read: reading past the entry's name stops the test with a bus error.
        #expect(mprotect(memory + page, page, PROT_NONE) == 0)

        let name = Array("a.json".utf8)
        let nameAt = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
        let length = (nameAt + name.count + 1 + 7) & ~7  // as getdirentries packs one: the name, its NUL, 8-byte aligned
        let entry = memory + page - length
        entry.initializeMemory(as: UInt8.self, repeating: 0, count: length)
        entry.storeBytes(of: UInt64(42), toByteOffset: MemoryLayout<dirent>.offset(of: \dirent.d_ino)!, as: UInt64.self)
        entry.storeBytes(of: UInt16(length), toByteOffset: MemoryLayout<dirent>.offset(of: \dirent.d_reclen)!, as: UInt16.self)
        entry.storeBytes(of: UInt16(name.count), toByteOffset: MemoryLayout<dirent>.offset(of: \dirent.d_namlen)!, as: UInt16.self)
        entry.storeBytes(of: UInt8(DT_REG), toByteOffset: MemoryLayout<dirent>.offset(of: \dirent.d_type)!, as: UInt8.self)
        name.withUnsafeBytes { (entry + nameAt).copyMemory(from: $0.baseAddress!, byteCount: name.count) }

        #expect(DirectoryEntry.name(entry.assumingMemoryBound(to: dirent.self)) == "a.json")
    }

    /// Every name in a real folder comes back whole: short, the longest a name can be, and not ASCII.
    @Test(.bug(id: "crash-readdir-name-overread"))
    func aFoldersNamesComeBackWhole() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-dirent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var made: Set<String> = ["a", "sidebar.json", ".hidden.tmp", "Ærø æblegrød 🍎.png", String(repeating: "x", count: 255)]
        for i in 0..<300 { made.insert("easel-\(i).json") }  // more than one readdir buffer
        for name in made { #expect(FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data())) }

        let dir = try #require(opendir(folder.path))
        defer { closedir(dir) }
        var listed: Set<String> = []
        while let entry = readdir(dir) { listed.insert(DirectoryEntry.name(entry)) }
        listed.subtract([".", ".."])
        #expect(listed.count == made.count)
        #expect(listed == Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)))
    }
}
