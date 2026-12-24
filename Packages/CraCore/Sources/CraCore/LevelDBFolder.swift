import Foundation

/// Reads another app's LevelDB database from its files, without opening or locking it (#1858). A damaged file, or one
/// that is gone, leaves out what it held; nothing is ever written.
enum LevelDBFolder {
    /// The newest value of every key that starts with `prefix`.
    static func values(in folder: URL, prefix: [UInt8]) -> [[UInt8]: [UInt8]] {
        func read(_ name: String) -> [UInt8]? {
            (try? Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe)).map { [UInt8]($0) }
        }
        guard let current = read("CURRENT") else { return [:] }
        let manifest = String(decoding: current, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !manifest.contains("/"), let edits = read(manifest) else { return [:] }
        let live = liveFiles(edits)

        // A nil value is a deletion, which hides an older value in another file.
        var newest: [[UInt8]: (sequence: UInt64, value: [UInt8]?)] = [:]
        func take(_ key: ArraySlice<UInt8>, _ sequence: UInt64, _ value: ArraySlice<UInt8>?) {
            guard key.starts(with: prefix) else { return }
            let key = Array(key)
            if let known = newest[key], known.sequence > sequence { return }
            newest[key] = (sequence, value.map { Array($0) })
        }
        func name(_ number: Int, _ type: String) -> String {
            let digits = String(number)
            return String(repeating: "0", count: max(0, 6 - digits.count)) + digits + "." + type
        }
        for number in live.tables {
            guard let table = read(name(number, "ldb")) ?? read(name(number, "sst")) else { continue }
            readTable(table, prefix: prefix, take)
        }
        let logs = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".log") }.compactMap { Int($0.dropLast(4)) }
        for number in logs where number >= live.log {
            if let log = read(name(number, "log")) { records(log).forEach { readBatch($0, take) } }
        }
        return newest.compactMapValues(\.value)
    }

    typealias Take = (_ key: ArraySlice<UInt8>, _ sequence: UInt64, _ value: ArraySlice<UInt8>?) -> Void

    // MARK: The manifest

    /// The tables in use and the oldest log not yet written to one, from the manifest's edits.
    private static func liveFiles(_ manifest: [UInt8]) -> (tables: Set<Int>, log: Int) {
        var tables: Set<Int> = [], log = 0
        for record in records(manifest) {
            var r = ByteReader(record[...])
            edit: while let tag = r.varint() {
                switch tag {
                case 1: guard r.sized() != nil else { break edit }
                case 2: guard let number = r.varint() else { break edit }; log = number
                case 3, 4, 9: guard r.varint() != nil else { break edit }
                case 5: guard r.varint() != nil, r.sized() != nil else { break edit }
                case 6: guard r.varint() != nil, let number = r.varint() else { break edit }; tables.remove(number)
                case 7:
                    guard r.varint() != nil, let number = r.varint(), r.varint() != nil, r.sized() != nil, r.sized() != nil else { break edit }
                    tables.insert(number)
                default: break edit
                }
            }
        }
        return (tables, log)
    }

    // MARK: Logs

    /// A log's records (the manifest is one too): cut into pieces that never cross a 32 KB block.
    private static func records(_ log: [UInt8]) -> [[UInt8]] {
        let block = 32_768
        var out: [[UInt8]] = [], open: [UInt8]?, at = 0
        while at + 7 <= log.count {
            let left = block - at % block
            if left < 7 { at += left; continue }
            let length = Int(log[at + 4]) | Int(log[at + 5]) << 8, type = log[at + 6]
            at += 7
            guard (1...4).contains(type), at + length <= log.count else { break }
            let piece = log[at..<at + length]
            at += length
            if type <= 2 { open = Array(piece) } else { open?.append(contentsOf: piece) }
            if type == 1 || type == 4 {
                if let open { out.append(open) }
                open = nil
            }
        }
        return out
    }

    private static func readBatch(_ batch: [UInt8], _ take: Take) {
        guard batch.count >= 12 else { return }
        var sequence = batch[0..<8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        var r = ByteReader(batch[12...])
        while let type = r.byte(), let key = r.sized() {
            if type == 1 {
                guard let value = r.sized() else { return }
                take(key, sequence, value)
            } else {
                take(key, sequence, nil)
            }
            sequence &+= 1
        }
    }

    // MARK: Tables

    private static func readTable(_ table: [UInt8], prefix: [UInt8], _ take: Take) {
        let magic: [UInt8] = [0x57, 0xFB, 0x80, 0x8B, 0x24, 0x75, 0x47, 0xDB]
        guard table.count >= 48, table.suffix(8).elementsEqual(magic) else { return }
        var footer = ByteReader(table.suffix(48))
        guard footer.varint() != nil, footer.varint() != nil, let index = block(table, at: &footer) else { return }
        entries(index) { last, handle in
            // Each index key is at or past its block's last key: only the blocks that can hold the prefix are unpacked.
            let last = last.dropLast(8)
            if last.lexicographicallyPrecedes(prefix) { return true }
            var handle = ByteReader(handle)
            if let data = block(table, at: &handle) {
                entries(data) { key, value in
                    guard key.count >= 8 else { return false }
                    let tag = key.suffix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                    take(key.dropLast(8), tag >> 8, tag & 0xFF == 1 ? value : nil)
                    return true
                }
            }
            return last.starts(with: prefix)
        }
    }

    private static func block(_ table: [UInt8], at handle: inout ByteReader) -> [UInt8]? {
        guard let offset = handle.varint(), let size = handle.varint(), offset < table.count, size < table.count - offset else { return nil }
        let data = table[offset..<offset + size]
        switch table[offset + size] {
        case 0: return Array(data)
        case 1: return unsnappy(data)
        default: return nil
        }
    }

    /// A block's entries in order, each key sharing its start with the one before, until `body` returns false.
    private static func entries(_ block: [UInt8], _ body: (ArraySlice<UInt8>, ArraySlice<UInt8>) -> Bool) {
        guard block.count >= 4 else { return }
        let restarts = block.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard restarts <= (block.count - 4) / 4 else { return }
        var r = ByteReader(block[..<(block.count - 4 - restarts * 4)])
        var key: [UInt8] = []
        while let shared = r.varint(), let own = r.varint(), let length = r.varint(),
              shared <= key.count, let rest = r.take(own), let value = r.take(length) {
            key.removeLast(key.count - shared)
            key.append(contentsOf: rest)
            guard body(key[...], value) else { return }
        }
    }

    /// Snappy's block format, nil when it is damaged.
    static func unsnappy(_ data: ArraySlice<UInt8>) -> [UInt8]? {
        var r = ByteReader(data)
        guard let size = r.varint(), size <= 64 << 20 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(size)
        while let tag = r.byte() {
            var length = Int(tag >> 2) + 1
            let distance: Int
            switch tag & 3 {
            case 0:
                if length > 60 {
                    guard let bytes = r.take(length - 60) else { return nil }
                    length = bytes.reversed().reduce(0) { $0 << 8 | Int($1) } + 1
                }
                guard let literal = r.take(length) else { return nil }
                out.append(contentsOf: literal)
                continue
            case 1:
                guard let low = r.byte() else { return nil }
                length = Int(tag >> 2 & 7) + 4
                distance = Int(tag >> 5) << 8 | Int(low)
            default:
                guard let bytes = r.take(tag & 3 == 2 ? 2 : 4) else { return nil }
                distance = bytes.reversed().reduce(0) { $0 << 8 | Int($1) }
            }
            guard distance > 0, distance <= out.count, out.count + length <= size else { return nil }
            // One at a time: a copy may run into what it is writing.
            for _ in 0..<length { out.append(out[out.count - distance]) }
        }
        return out.count == size ? out : nil
    }
}

/// Steps through bytes; nil once a read would pass the end.
struct ByteReader {
    private var rest: ArraySlice<UInt8>
    init(_ bytes: ArraySlice<UInt8>) { rest = bytes }

    mutating func byte() -> UInt8? { rest.popFirst() }

    mutating func varint() -> Int? {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard let b = rest.popFirst() else { return nil }
            value |= UInt64(b & 0x7F) << shift
            if b < 0x80 { return Int(exactly: value) }
        }
        return nil
    }

    mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
        guard count >= 0, count <= rest.count else { return nil }
        defer { rest = rest.dropFirst(count) }
        return rest.prefix(count)
    }

    /// A length, then that many bytes.
    mutating func sized() -> ArraySlice<UInt8>? { varint().flatMap { take($0) } }
}
