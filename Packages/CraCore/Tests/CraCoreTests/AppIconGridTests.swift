import CoreGraphics
import Foundation
import ImageIO
import Testing

/// The .icns Cra.app is bundled with (its icon on macOS 14 and 15, the Alerts helper's and the DMG's) sits on Apple's icon
/// grid: the tile 824 of 1024 px, centred, with a transparent margin, like the Dock's other icons (EzraNz on #739,
/// 0.1.57). Since Gilad's Icon Composer icon became Cra's (27 Nov), actool renders it from resources/AppIcon.icon
/// (scripts/compile-app-icon.sh, as scripts/build.sh does); macOS 26 and later draw the catalog (AppIconCatalogTests).
struct AppIconGridTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/739")) func theBundledIconSitsOnApplesGrid() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("cra-app-icon-grid-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let process = Process()
        process.executableURL = root.appendingPathComponent("scripts/compile-app-icon.sh")
        process.arguments = [out.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let icns = out.appendingPathComponent("AppIcon.icns")
        let source = try #require(CGImageSourceCreateWithURL(icns as CFURL, nil))
        let largest = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
            .max { $0.width < $1.width }
        let image = try #require(largest)
        #expect(image.width == 1024)
        let box = try #require(Self.opaqueBox(image))
        // Apple's grid: the tile from 100 to 924 px. Its shadow may reach a little further down.
        #expect(box.minX >= 90 && box.minY >= 90, "the tile starts at \(box.minX), \(box.minY)")
        #expect(box.maxX <= 934 && box.maxY <= 950, "the tile ends at \(box.maxX), \(box.maxY)")
        #expect(box.width >= 800, "the tile is \(box.width) px wide")
    }

    /// Settings ▸ Icon's Segments tile on macOS 26 (resources/app-icons/segments-glass.png, scripts/render-app-icon-preview.sh
    /// renders it from resources/AppIcon.icon) sits on the grid like the picker's other tiles: 412 of 512 px, centred (#865).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/865")) func theGlassSegmentsTileSitsOnTheGrid() throws {
        let png = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("resources/app-icons/segments-glass.png")
        let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil), "segments-glass.png is missing")
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 512 && image.height == 512)
        let box = try #require(Self.opaqueBox(image))
        #expect(box.minX >= 45 && box.minY >= 45 && box.maxX <= 467 && box.maxY <= 475, "the tile is at \(box)")
        #expect(box.width >= 400, "the tile is \(box.width) px wide")
    }

    /// Original's tile in Settings ▸ Icon, and the picture the Dock is given when it's picked, is Gilad's bordered icon
    /// (resources/AppIcon-Original.icon, PR #935) rendered by scripts/render-app-icon-preview.sh on the grid: 412 of 512 px.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/935")) func theOriginalTileIsGiladsOnTheGrid() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("resources/AppIcon-Original.icon/icon.json").path))
        let png = root.appendingPathComponent("resources/app-icons/original.png")
        let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil), "original.png is missing")
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 512 && image.height == 512)
        let box = try #require(Self.opaqueBox(image))
        #expect(box.minX >= 45 && box.minY >= 45 && box.maxX <= 467 && box.maxY <= 475, "the tile is at \(box)")
        #expect(box.width >= 400, "the tile is \(box.width) px wide")
    }

    /// Settings ▸ Icon's tiles of Segments and Original are the icons as macOS draws them in the Dock, glass shine
    /// included (scripts/render-icon-as-macos.sh). They were Icon Composer's ictool renderings, which draw the same file
    /// flatter, so the tile didn't look like the Dock beside it (Victor, 30 Nov 2026). The old flat Segments tile is
    /// 11 645 channels more than 40 off this; a fresh render of the same icon on the same Mac is 0.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/935")) func theTilesAreTheIconsAsMacOSDrawsThem() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for (icon, tile) in [("AppIcon.icon", "segments-glass.png"), ("AppIcon-Original.icon", "original.png")] {
            let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("cra-icon-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: fresh) }
            let process = Process()
            process.executableURL = root.appendingPathComponent("scripts/render-icon-as-macos.sh")
            process.arguments = [root.appendingPathComponent("resources/\(icon)").path, fresh.path, "512"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0, "macOS couldn't draw \(icon)")
            let drawn = try #require(Self.rgba(fresh), "no picture of \(icon)")
            let committed = try #require(Self.rgba(root.appendingPathComponent("resources/app-icons/\(tile)")), "\(tile) is missing")
            #expect(drawn.count == committed.count)
            let off = zip(drawn, committed).filter { abs(Int($0) - Int($1)) > 40 }.count
            #expect(off < 2000, "\(tile) is \(off) channels off \(icon) as macOS draws it: run scripts/render-app-icon-preview.sh")
        }
    }

    /// The C sits in the middle of its tile, side to side (Victor, 10 Dec 2026: "they should be in the center"). In both of
    /// Gilad's icons every colour layer was drawn 5 pt left of the middle and the border with it, so in the Dock the C's
    /// outline sat 7 px left of the middle of a 412 px tile (0.1.60 to 0.1.70). Measured as macOS draws the icon, against
    /// the same icon with every group hidden: the C is where the two differ by more than its soft shadow does.
    @Test func theCIsInTheMiddleOfTheDockIcon() throws {
        let root = Self.root
        for icon in ["AppIcon.icon", "AppIcon-Original.icon"] {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("cra-icon-centre-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: work) }
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let bare = work.appendingPathComponent(icon)
            try FileManager.default.copyItem(at: root.appendingPathComponent("resources/\(icon)"), to: bare)
            let json = bare.appendingPathComponent("icon.json")
            var document = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])
            document["groups"] = (document["groups"] as? [[String: Any]] ?? []).map { group in
                var hidden = group
                hidden["hidden"] = true
                return hidden
            }
            try JSONSerialization.data(withJSONObject: document).write(to: json)
            let drawn = try #require(try Self.drawAsMacOS(root.appendingPathComponent("resources/\(icon)"), to: work.appendingPathComponent("drawn.png")))
            let tile = try #require(try Self.drawAsMacOS(bare, to: work.appendingPathComponent("tile.png")))
            let (tileFrom, tileTo) = try #require(Self.opaqueColumns(tile))
            var from = 512, to = -1
            for y in 0..<512 { for x in tileFrom...tileTo {
                let i = (y * 512 + x) * 4
                guard tile[i + 3] > 250 else { continue }
                if (0..<3).map({ abs(Int(drawn[i + $0]) - Int(tile[i + $0])) }).reduce(0, +) > 90 { from = min(from, x); to = max(to, x) }
            } }
            #expect(to > from, "no C in \(icon)")
            let off = Double(from + to) / 2 - Double(tileFrom + tileTo) / 2
            #expect(abs(off) <= 1.5, "\(icon)'s C is \(off) px off the middle of its tile (\(from)…\(to) of \(tileFrom)…\(tileTo))")
        }
    }

    /// The flat pictures in Settings ▸ Icon have their C in the middle too. Segments, Midnight, Violet and Mono
    /// (scripts/make-app-icons.swift, from brand/cra-segments-icon.svg) placed the C's ring in the middle, so the gap on
    /// its right left the C 20 px left of the middle; Provok's icons (brand/arc-icons, scripts/make-arc-icons.swift)
    /// were 6 px left. The C is what stands out from the tile, the tile taken row by row from its two sides.
    @Test func theCIsInTheMiddleOfEveryFlatPicture() throws {
        for id in ["segments", "midnight", "violet", "mono", "colorful", "canary", "candy", "schoolbook", "early-birds"] {
            let pixels = try #require(Self.rgba(Self.root.appendingPathComponent("resources/app-icons/\(id).png")), "\(id).png is missing")
            let (tileFrom, tileTo) = try #require(Self.opaqueColumns(pixels))
            let inset = 28, left = tileFrom + inset, right = tileTo - inset
            var from = 512, to = -1
            for y in (tileFrom + inset)..<(tileTo - inset) {
                let a = (y * 512 + left) * 4, b = (y * 512 + right) * 4
                for x in left...right {
                    let i = (y * 512 + x) * 4, k = Double(x - left) / Double(right - left)
                    let off = (0..<3).map { c in abs(Double(pixels[i + c]) - (Double(pixels[a + c]) * (1 - k) + Double(pixels[b + c]) * k)) }
                    if off.reduce(0, +) > 75 { from = min(from, x); to = max(to, x) }
                }
            }
            #expect(to > from, "no C in \(id).png")
            let off = Double(from + to) / 2 - Double(tileFrom + tileTo) / 2
            #expect(abs(off) <= 2, "\(id).png's C is \(off) px off the middle of its tile (\(from)…\(to) of \(tileFrom)…\(tileTo))")
        }
    }

    /// Provok's icons grow their C 10 % about its own centre (500.5, 512), which is 11.5 px left of the tile's (512, 512;
    /// Fluted Glass draws its strips inside translate(100 100), so 400.5 and 412). The C goes to the tile's centre as it
    /// grows: Hologram's, Neon's and Fluted Glass's glows and strips are too busy to measure in their pictures.
    @Test func provoksIconsGrowTheirCIntoTheMiddle() throws {
        let folder = Self.root.appendingPathComponent("brand/arc-icons")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".svg") }
        #expect(names.count == 8)
        let grow = #/translate\(([\d.]+) ([\d.]+)\) scale\(1\.1\) translate\(-([\d.]+) -([\d.]+)\)/#
        for name in names {
            let svg = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            let centre = name == "fluted-glass.svg" ? "412" : "512"
            let matches = svg.matches(of: grow)
            #expect(!matches.isEmpty, "\(name) doesn't grow its C")
            let into = Set(matches.map { "(\($0.output.1), \($0.output.2))" })
            #expect(into == ["(\(centre), \(centre))"], "\(name) grows its C into \(into.sorted()), not the tile's centre")
        }
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// An Icon Composer icon as macOS draws it in the Dock, 512 px, RGBA (scripts/render-icon-as-macos.sh).
    private static func drawAsMacOS(_ icon: URL, to png: URL) throws -> [UInt8]? {
        let process = Process()
        process.executableURL = root.appendingPathComponent("scripts/render-icon-as-macos.sh")
        process.arguments = [icon.path, png.path, "512"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? rgba(png) : nil
    }

    /// The first and last column of a 512 px picture's opaque tile.
    private static func opaqueColumns(_ pixels: [UInt8]) -> (Int, Int)? {
        let columns = (0..<512).filter { x in (0..<512).contains { y in pixels[(y * 512 + x) * 4 + 3] > 250 } }
        guard let first = columns.first, let last = columns.last else { return nil }
        return (first, last)
    }

    /// A 512 px picture's RGBA bytes.
    private static func rgba(_ url: URL) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 512 * 512 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 512))
            return true
        }
        return drawn ? pixels : nil
    }

    /// The smallest rectangle holding every pixel more than 6 % opaque, in pixels from the top left.
    private static func opaqueBox(_ image: CGImage) -> CGRect? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 16 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        return maxX < 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
