import Foundation
import Testing

/// macOS 26 draws an app's icon in the Dark, Clear and Tinted icon styles (System Settings ▸ Appearance ▸ Icon &
/// widget style) only from the bundle's own Icon Composer icon: an asset catalog (Assets.car) that names it in
/// CFBundleIconName. A legacy .icns stays as drawn in Dark, on Apple's grid or not: 0.1.58's sand Segments tile did
/// (GitHub #739). resources/AppIcon.icon (Gilad's, PR #690) is that icon, and scripts/compile-app-icon.sh compiles it
/// as scripts/build.sh does for Cra.app, with the .icns actool makes from it for macOS 14 and 15.
struct AppIconCatalogTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/739")) func theBundledIconHasALightADarkAndATintedLook() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("cra-app-icon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let compiled = try Self.run(Self.root.appendingPathComponent("scripts/compile-app-icon.sh").path, out.path)
        #expect(compiled.status == 0, "compile-app-icon.sh: \(compiled.output)")

        let plist = try #require(NSDictionary(contentsOf: out.appendingPathComponent("partial.plist")))
        #expect(plist["CFBundleIconName"] as? String == "AppIcon")

        let info = try Self.run("/usr/bin/xcrun", "--sdk", "macosx", "assetutil", "--info", out.appendingPathComponent("Assets.car").path)
        let entries = try #require(try JSONSerialization.jsonObject(with: Data(info.output.utf8)) as? [[String: Any]])
        let looks = Set(entries.filter { $0["AssetType"] as? String == "IconImageStack" && $0["Name"] as? String == "AppIcon" }
            .compactMap { $0["Appearance"] as? String })
        #expect(looks.isSuperset(of: ["NSAppearanceNameAqua", "NSAppearanceNameDarkAqua", "ISAppearanceTintable"]), "\(looks)")
    }

    /// The icon is Gilad's as he made it in Icon Composer (PR #690), with the macOS 27 features Xcode 27's actool renders
    /// (refraction, the specular highlight inside each segment). 3225cbae took them out so Xcode 26.6 could compile it,
    /// which made it flatter than designed; Victor, 27 Nov: "we need to use his proper versions". On an older Xcode,
    /// scripts/compile-app-icon.sh compiles a copy without them, and refuses to for a release.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/739")) func theIconKeepsGiladsMacOS27Features() throws {
        let json = try Data(contentsOf: Self.root.appendingPathComponent("resources/AppIcon.icon/icon.json"))
        let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(Set(icon["features"] as? [String] ?? []) == ["refractivity", "specular-location"])
        let groups = icon["groups"] as? [[String: Any]] ?? []
        #expect(groups.count == 4)
        for group in groups { #expect(group["specular"] as? String == "inside") }
    }

    /// Segments and Original are Gilad's icons with the white border round the C (Victor on PR #935, 28 Nov 2026). As he
    /// made them, Icon Composer drew the border but the app didn't, for two reasons:
    /// - The border was a fifth group, and an icon has at most four: actool says "Too many visible groups" and fails the
    ///   build, though it still writes a catalog. Each icon now shares one group between two segments, picked so the
    ///   overlaps stay as designed: Original's 1 and 3, which never touch; in Segments the green and yellow, the
    ///   smallest overlap, where green now covers yellow without the glass between them.
    /// - Its SVG was an 8-wide stroke on an empty `fill:none` artboard rectangle. ictool draws that as designed, but the
    ///   icon macOS draws from Assets.car (Finder, the Dock) paints every shape in the layer's fill, so the rectangle
    ///   filled the whole tile, and clips a layer to its paths' bounds, which cut the stroke's outer half off. The
    ///   border is now the stroke's outline as one filled path.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/935")) func theBorderRoundTheCIsDrawnByMacOS() throws {
        for name in ["AppIcon.icon", "AppIcon-Original.icon"] {
            let folder = Self.root.appendingPathComponent("resources/\(name)")
            let json = try Data(contentsOf: folder.appendingPathComponent("icon.json"))
            let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any], "\(name) is missing")
            let groups = icon["groups"] as? [[String: Any]] ?? []
            #expect(groups.count <= 4, "\(name) has \(groups.count) groups; macOS draws at most four")
            let layers = groups.flatMap { $0["layers"] as? [[String: Any]] ?? [] }
            let border = layers.first { $0["name"] as? String == "bubble" }
            #expect(border != nil, "\(name) has no border round the C")
            #expect(border?["hidden"] as? Bool != true, "\(name)'s border is hidden")
            for image in layers.compactMap({ $0["image-name"] as? String }) {
                let svg = try String(contentsOf: folder.appendingPathComponent("Assets/\(image)"), encoding: .utf8)
                #expect(!svg.contains("fill:none") && !svg.contains("fill=\"none\""), "\(name)/\(image) has an unfilled shape macOS fills")
                #expect(!svg.contains("stroke:") && !svg.contains("stroke="), "\(name)/\(image) has a stroke macOS cuts off")
            }
        }
    }

    /// On Gilad's white tile the white glass border hardly showed (Victor, 29 Nov 2026), so the light look keeps his icons
    /// on the tiles Cra had before: Segments on the original logo's sand (#f2e3c4 to #e8d3aa, top to bottom) and
    /// Original on the grey the old Original's frosted tile showed in Settings (#b8b8b8 to #cbcbcb). Dark, Clear and
    /// Tinted draw macOS's own tile.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/935")) func theBorderStandsOutOnSandAndGrey() throws {
        for (name, top, bottom) in [("AppIcon.icon", "f2e3c4", "e8d3aa"), ("AppIcon-Original.icon", "b8b8b8", "cbcbcb")] {
            let json = try Data(contentsOf: Self.root.appendingPathComponent("resources/\(name)/icon.json"))
            let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            let fill = try #require(icon["fill"] as? [String: Any], "\(name) has no background")
            let stops = (fill["linear-gradient"] as? [String] ?? []).map(Self.hex)
            #expect(stops == [top, bottom], "\(name)'s background is \(stops)")
            let orientation = fill["orientation"] as? [String: [String: Double]]
            #expect(orientation?["start"]?["y"] == 1 && orientation?["stop"]?["y"] == 0, "\(name)'s gradient runs top to bottom")
        }
    }

    /// "srgb:0.94902,0.89020,0.76863,1.00000" as "f2e3c4".
    private static func hex(_ colour: String) -> String {
        let parts = colour.split(separator: ":")
        guard parts.count == 2, parts[0] == "srgb" else { return colour }
        return parts[1].split(separator: ",").prefix(3)
            .map { String(format: "%02x", Int((Double($0) ?? 0) * 255 + 0.5)) }.joined()
    }

    private static func run(_ tool: String, _ arguments: String...) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
