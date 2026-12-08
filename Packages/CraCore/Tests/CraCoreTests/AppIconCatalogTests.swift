import CraCore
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

    /// Next to the old Original in the Dock (Victor, 30 Nov 2026) Gilad's C was too big and its border not white enough:
    /// the border was white at 64 % with glass, so the tile showed through. The C, border included, is now the old
    /// icons' size, 0.66 of the tile's width (every group at 0.88 of Gilad's scale), and the border is opaque white
    /// like the old sticker edge in the light look; Dark and Tinted keep Gilad's. Under it, a full-strength neutral shadow,
    /// the closest of Icon Composer's to the old Original's soft shadow straight down (Victor picked it, 30 Nov 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/935")) func theCIsTheOldSizeInASolidWhiteBorder() throws {
        for name in ["AppIcon.icon", "AppIcon-Original.icon"] {
            let json = try Data(contentsOf: Self.root.appendingPathComponent("resources/\(name)/icon.json"))
            let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            let groups = icon["groups"] as? [[String: Any]] ?? []
            for group in groups where group["name"] as? String != "bubble" {
                let positions = (group["position-specializations"] as? [[String: Any]] ?? [])
                    .compactMap { $0["value"] as? [String: Any] }.compactMap { $0["scale"] as? Double }
                #expect(!positions.isEmpty && positions.allSatisfy { $0 <= 3.52 + 0.001 }, "\(name)'s C is at \(positions)")
            }
            let border = try #require(groups.first { $0["name"] as? String == "bubble" }, "\(name) has no border")
            let layer = try #require((border["layers"] as? [[String: Any]])?.first)
            let scales = (layer["position-specializations"] as? [[String: Any]] ?? [])
                .compactMap { ($0["value"] as? [String: Any])?["scale"] as? Double }
            #expect(!scales.isEmpty && scales.allSatisfy { abs($0 - 13.728) < 0.001 }, "\(name)'s border is at \(scales)")
            let light = (layer["fill-specializations"] as? [[String: Any]] ?? []).first { $0["appearance"] == nil }
            #expect((light?["value"] as? [String: Any])?["solid"] as? String == "srgb:1.00000,1.00000,1.00000,1.00000",
                    "\(name)'s border isn't opaque white")
            #expect((border["translucency"] as? [String: Any])?["enabled"] as? Bool == false, "\(name)'s border lets the tile through")
            let shadow = border["shadow"] as? [String: Any]
            #expect(shadow?["kind"] as? String == "neutral" && shadow?["opacity"] as? Double == 1, "\(name)'s border shadow is \(String(describing: shadow))")
        }
    }

    /// In the Dock, Gilad's glass made Segments' C hard to spot (Victor, 30 Nov 2026): each segment was 30 % see-through
    /// over a frosted blur with a glow of its own colour, so the colours went pale and the edges soft. Victor picked "J":
    /// solid segments with no glow or blur. "J" also had the original logo's overlaps, the shapes where two segments
    /// cross in their colours multiplied (#3b254c, #4a4127, #4c9125); under glass those were three near-black blobs on
    /// the C, and Victor had them taken out (8 Dec 2026, with #1399), so each segment covers the one below it. It
    /// covers it whole: each segment's shape was a picture at 92 % opacity clipped to its outline, which let the
    /// segment under it through as a darker patch, and is now the outline itself, filled.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/935")) func segmentsIsSolidWithoutOverlapBlobs() throws {
        let folder = Self.root.appendingPathComponent("resources/AppIcon.icon")
        let json = try Data(contentsOf: folder.appendingPathComponent("icon.json"))
        let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        let groups = (icon["groups"] as? [[String: Any]] ?? []).filter { $0["name"] as? String != "bubble" }
        #expect(groups.count == 3)
        for group in groups {
            #expect((group["translucency"] as? [String: Any])?["enabled"] as? Bool == false, "group \(group["name"] ?? "") is see-through")
            #expect((group["shadow"] as? [String: Any])?["opacity"] as? Double == 0, "group \(group["name"] ?? "") glows")
            #expect(group["blur-material"] as? Double == 0, "group \(group["name"] ?? "") is frosted")
        }
        let layers = groups.flatMap { $0["layers"] as? [[String: Any]] ?? [] }.compactMap { $0["name"] as? String }
        #expect(layers.sorted() == ["cra-1", "cra-2", "cra-3", "cra-4"], "\(layers)")
        let shapes = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Assets").path)
        #expect(!shapes.contains { $0.contains("overlap") }, "\(shapes)")
        for shape in ["cra-1.svg", "cra-2.svg", "cra-3.svg", "cra-4.svg"] {
            let svg = try String(contentsOf: folder.appendingPathComponent("Assets/\(shape)"), encoding: .utf8)
            #expect(svg.contains("<path d=\"M") && !svg.contains("<image"), "\(shape) is a picture, which can be see-through")
        }
    }

    /// GitHub #1399: Settings ▸ Icon composes the icon from a mark and a background, and every pair but Segments on
    /// sand (Cra.app's own icon) is an Icon Composer icon scripts/make-layered-app-icons.py writes at build time. Its
    /// ids are the picks the app looks for a bundle of (AppIconBundle.layeredIDs), in the same order.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func theGeneratorWritesEveryLayeredPick() throws {
        let listed = try Self.run("/usr/bin/python3", Self.root.appendingPathComponent("scripts/make-layered-app-icons.py").path, "--list")
        #expect(listed.status == 0)
        #expect(listed.output.split(separator: "\n").map(String.init) == AppIconBundle.layeredIDs)
    }

    /// Each generated icon is one macOS draws: at most four groups (actool fails on more), and it ships exactly the
    /// layers it names, so none is missing from the catalog and none is carried for nothing (#1399).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func everyGeneratedIconIsOneMacOSDraws() throws {
        let out = try Self.generate()
        defer { try? FileManager.default.removeItem(at: out) }
        let written = try FileManager.default.contentsOfDirectory(atPath: out.path)
        #expect(Set(written) == Set(AppIconBundle.layeredIDs.map { "AppIcon-\($0).icon" }), "\(written.sorted())")
        for id in AppIconBundle.layeredIDs {
            let folder = out.appendingPathComponent("AppIcon-\(id).icon")
            let json = try Data(contentsOf: folder.appendingPathComponent("icon.json"))
            let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any], "\(id)")
            let groups = icon["groups"] as? [[String: Any]] ?? []
            #expect(!groups.isEmpty && groups.count <= 4, "\(id) has \(groups.count) groups; macOS draws one to four")
            let named = Set(groups.flatMap { $0["layers"] as? [[String: Any]] ?? [] }.compactMap { $0["image-name"] as? String })
            let shipped = Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Assets").path))
            #expect(named == shipped, "\(id) names \(named.sorted()) and ships \(shipped.sorted())")
        }
    }

    /// A generated pick looks in the Dark icon style as in the default one: the tile keeps the picked background and
    /// every layer its colour. Left to macOS, every background became its black tile, the same icon for all eight, and
    /// the preview in Settings showed Original on Forest without the forest (#1399). Original on silver is Gilad's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func aGeneratedPickKeepsItsLookInTheDarkStyle() throws {
        let out = try Self.generate()
        defer { try? FileManager.default.removeItem(at: out) }
        func looks(_ specs: Any?) -> (light: NSDictionary?, dark: NSDictionary?) {
            let specs = specs as? [[String: Any]] ?? []
            return (specs.first { $0["appearance"] == nil }?["value"] as? NSDictionary,
                    specs.first { $0["appearance"] as? String == "dark" }?["value"] as? NSDictionary)
        }
        for id in AppIconBundle.layeredIDs where id != "original" {
            let json = try Data(contentsOf: out.appendingPathComponent("AppIcon-\(id).icon/icon.json"))
            let icon = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any], "\(id)")
            let tile = looks(icon["fill-specializations"])
            #expect(icon["fill"] == nil && tile.light != nil && tile.dark == tile.light, "\(id)'s tile")
            for layer in (icon["groups"] as? [[String: Any]] ?? []).flatMap({ $0["layers"] as? [[String: Any]] ?? [] }) {
                let fill = looks(layer["fill-specializations"])
                #expect(fill.light != nil && fill.dark == fill.light, "\(id) \(layer["name"] ?? "")")
            }
        }
    }

    /// Original on silver is Gilad's Original as he made it, not a copy put together again (#1399).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func originalIsGiladsIconUnchanged() throws {
        let out = try Self.generate()
        defer { try? FileManager.default.removeItem(at: out) }
        let made = out.appendingPathComponent("AppIcon-original.icon")
        let source = Self.root.appendingPathComponent("resources/AppIcon-Original.icon")
        let files = try #require(FileManager.default.subpaths(atPath: source.path)).filter { $0.contains(".") }
        #expect(Set(try #require(FileManager.default.subpaths(atPath: made.path))) == Set(try #require(FileManager.default.subpaths(atPath: source.path))))
        for file in files {
            #expect(try Data(contentsOf: made.appendingPathComponent(file)) == Data(contentsOf: source.appendingPathComponent(file)), "\(file)")
        }
    }

    /// Each layered pick is built into app-icons/<id>.prefPane, a bundle macOS reads the icon of from its catalog
    /// (named by CFBundleIconName) with a light, a dark and a tinted look, and with no executable to run; a pick without
    /// a committed picture for macOS 14 and 15 (resources/app-icons/<id>.png) gets one drawn beside it, and one with a
    /// committed picture gets <id>-glass.png, the drawing Settings ▸ Icon's tiles show on macOS 26 (#1399).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func theLayeredPicksCompileIntoBundlesMacOSDraws() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("cra-layered-icons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let compiled = try Self.run(Self.root.appendingPathComponent("scripts/compile-layered-app-icons.sh").path, out.path)
        #expect(compiled.status == 0, "compile-layered-app-icons.sh: \(compiled.output)")
        for id in AppIconBundle.layeredIDs {
            let bundle = out.appendingPathComponent("\(id).\(AppIconBundle.layeredBundleExtension)")
            let plist = try #require(NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")), "\(id)")
            let name = "AppIcon-\(id)"
            #expect(plist["CFBundleIconName"] as? String == name)
            #expect(plist["CFBundleExecutable"] == nil, "\(id)")
            let info = try Self.run("/usr/bin/xcrun", "--sdk", "macosx", "assetutil", "--info",
                                    bundle.appendingPathComponent("Contents/Resources/Assets.car").path)
            let entries = try #require(try JSONSerialization.jsonObject(with: Data(info.output.utf8)) as? [[String: Any]], "\(id)")
            let looks = Set(entries.filter { $0["AssetType"] as? String == "IconImageStack" && $0["Name"] as? String == name }
                .compactMap { $0["Appearance"] as? String })
            #expect(looks.isSuperset(of: ["NSAppearanceNameAqua", "NSAppearanceNameDarkAqua", "ISAppearanceTintable"]), "\(id): \(looks)")
            let committed = FileManager.default.fileExists(
                atPath: Self.root.appendingPathComponent("resources/app-icons/\(id).png").path)
            #expect(committed == AppIconBundle.picturedBeforeLayered.contains(id), "\(id)")
            // A PNG's width is the big-endian word at byte 16, in its IHDR chunk.
            let png = (try? Data(contentsOf: out.appendingPathComponent(committed ? "\(id)-glass.png" : "\(id).png"))) ?? Data()
            let width = png.count > 20 ? png[16..<20].reduce(0) { $0 << 8 | Int($1) } : 0
            #expect(width == 512, "\(id) has no 512 px picture drawn at build time")
        }
    }

    /// scripts/make-layered-app-icons.py's icons in a folder of their own.
    private static func generate() throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("cra-composed-icons-\(UUID().uuidString)")
        let made = try run("/usr/bin/python3", root.appendingPathComponent("scripts/make-layered-app-icons.py").path, out.path)
        #expect(made.status == 0, "make-layered-app-icons.py: \(made.output)")
        return out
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
