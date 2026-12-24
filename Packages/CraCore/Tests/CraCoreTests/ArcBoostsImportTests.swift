@testable import CraCore
import Foundation
import Testing

/// Arc's Boosts from its account cache, here the made-up one in Tests/Fixtures/Arc (its README says what each Boost is for).
struct ArcBoostsImportTests {
    private static let cache = (1...5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        .appendingPathComponent("Tests/Fixtures/Arc/firestore/Arc/bcny-arc-server/main", isDirectory: true)

    private static func id(_ n: Int) -> UUID { UUID(uuidString: "B0057000-0000-4000-8000-00000000000\(n)")! }

    @Test func arcsBoostsComeWithEverythingTheyChange() throws {
        let boosts = ArcBoostsImport.boosts(in: Self.cache)
        #expect(boosts.map(\.id) == [Self.id(1), Self.id(3), Self.id(8), Self.id(2)], "the last edited first; deleted, empty and stale ones left out")
        #expect(boosts.filter { !$0.enabled }.map(\.id) == [Self.id(8)], "each with the switch it has in Arc")

        var matte = Boost(id: Self.id(1), host: "example.com", name: "Matte Example")
        matte.zapped = ["#promo", ".ad > div"]
        matte.font = Boost.fonts.firstIndex(of: "Georgia")
        matte.textCase = .upper
        matte.textScale = 1.25
        matte.hue = 0.25; matte.strength = 0.5; matte.darkHue = 0.125; matte.invert = true
        matte.brightness = 60; matte.contrast = 70; matte.saturation = 0
        #expect(boosts.first == matte, "the newer copy in the log, not the one in the table")

        let notes = try #require(boosts.first { $0.id == Self.id(3) })
        #expect(notes.host == "docs.example.com" && notes.js == "document.title = 'Notes';" && notes.font == nil)
        #expect(notes.css == "body, body * { font-family: \"Made Up Sans\", sans-serif !important; }")
    }

    @Test func importedBoostsJoinTheOnesHere() {
        let arc = ArcBoostsImport.boosts(in: Self.cache)
        let added = ArcBoostsImport.adding(arc, to: [])
        #expect(added.filter(\.enabled).map(\.id) == [Self.id(1)], "one on per site, the last edited; one with JavaScript comes switched off")
        #expect(added.first { $0.id == Self.id(2) }?.name == "My Boost")

        var edited = added
        edited[0].name = "Renamed in Cra"
        edited.removeAll { $0.id == Self.id(3) }
        #expect(ArcBoostsImport.adding(arc, to: edited).prefix(edited.count) == edited[...], "importing again keeps your edits")

        let own = Boost(host: "example.com", name: "Made in Cra")
        #expect(ArcBoostsImport.adding(arc, to: [own]).filter(\.enabled) == [own], "the site's Boost in Cra stays the one on")
    }

    @Test func aDamagedCacheNeverStopsAnImport() throws {
        let files = FileManager.default, copy = files.temporaryDirectory.appendingPathComponent("arc-boosts-\(UUID().uuidString)", isDirectory: true)
        try files.copyItem(at: Self.cache, to: copy)
        defer { try? files.removeItem(at: copy) }
        for name in try files.contentsOfDirectory(atPath: copy.path) {
            let file = copy.appendingPathComponent(name), whole = try Data(contentsOf: file)
            for cut in stride(from: 0, to: whole.count, by: 7) {
                try whole.prefix(cut).write(to: file)
                #expect(ArcBoostsImport.boosts(in: copy).count <= 5)
                var flipped = whole
                flipped[cut] ^= 0xFF
                try flipped.write(to: file)
                #expect(ArcBoostsImport.boosts(in: copy).count <= 6)
            }
            try whole.write(to: file)
        }
        #expect(ArcBoostsImport.boosts(in: copy.appendingPathComponent("gone")).isEmpty)
    }

    @Test func snappyCopiesMayOverlap() {
        #expect(LevelDBFolder.unsnappy([10, 0, 97, 0b0001_0001, 1]) == nil, "shorter than it says")
        #expect(LevelDBFolder.unsnappy([9, 0, 97, 0b001_1110, 1, 0]) == Array(repeating: 97, count: 9))
        #expect(LevelDBFolder.unsnappy([4, 0, 97, 0b000_1010, 2, 0]) == nil, "a copy from before the start")
    }
}
