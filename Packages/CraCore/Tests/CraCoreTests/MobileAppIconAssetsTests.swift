import CraCore
import CoreGraphics
import Foundation
import Testing

struct MobileAppIconAssetsTests {
    /// Every icon the iPhone offers is in its asset catalog, as an icon set iOS can switch to and the picture the
    /// pickers show: 1024 px and without an alpha channel, which App Store Connect refuses. Without its set,
    /// `setAlternateIconName` fails and the home screen keeps the old icon (scripts/make-arc-icons.swift --ios and
    /// scripts/make-app-icons.swift --ios write them). Original, Midnight, Mono and Violet are Icon
    /// Composer icons instead (the two tests below).
    @Test func everyIconHasItsSetAndPicture() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("iOS/Cra/Resources/Assets.xcassets")
        for icon in MobileAppIcon.allCases where icon.alternateName != nil && !Self.layered.contains(icon) {
            let set = catalog.appendingPathComponent("\(icon.alternateName ?? "AppIcon").appiconset")
            let contents = try String(contentsOf: set.appendingPathComponent("Contents.json"), encoding: .utf8)
            #expect(contents.contains(#""filename" : "AppIcon.png""#) && contents.contains(#""size" : "1024x1024""#), "\(icon)")
            let png = try Data(contentsOf: set.appendingPathComponent("AppIcon.png"))
            #expect(Self.width(png) == 1024, "\(icon)'s icon is \(Self.width(png)) px")
            #expect(Self.colourType(png) == 2, "\(icon)'s icon has an alpha channel (PNG colour type \(Self.colourType(png)))")
        }
        for icon in MobileAppIcon.allCases {
            let preview = try Data(contentsOf: catalog.appendingPathComponent("\(icon.previewName).imageset/icon.png"))
            #expect(Self.width(preview) >= 512, "\(icon)'s picture is \(Self.width(preview)) px")
        }
    }

    /// The app's own icon is the Mac's Icon Composer file (resources/AppIcon.icon, #739), so iOS 26 and later draw it in
    /// the Home Screen's Light, Dark, Clear and Tinted styles, and actool renders the iOS 17–25 picture from it. A
    /// flat `AppIcon.appiconset` next to it would be a second icon of the same name that stays light in Dark mode.
    /// The iPhone's is a copy (actool can't export one through a symlink), kept equal by scripts/render-app-icon-preview.sh.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/952"))
    func theAppsOwnIconIsTheMacsIconComposerFile() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let mac = root.appendingPathComponent("resources/AppIcon.icon")
        let phone = root.appendingPathComponent("iOS/Cra/Resources/AppIcon.icon")
        #expect(MobileAppIcon.segments.alternateName == nil)
        let files = try FileManager.default.subpathsOfDirectory(atPath: mac.path).filter { !$0.hasPrefix(".") }
        #expect(files.contains("icon.json"))
        for file in files where !Self.isFolder(mac.appendingPathComponent(file)) {
            let phoneFile = try? Data(contentsOf: phone.appendingPathComponent(file))
            #expect(phoneFile == (try Data(contentsOf: mac.appendingPathComponent(file))), "the iPhone's AppIcon.icon differs from the Mac's at \(file): run scripts/render-app-icon-preview.sh")
        }
        let icon = try JSONSerialization.jsonObject(with: Data(contentsOf: mac.appendingPathComponent("icon.json"))) as? [String: Any]
        let platforms = icon?["supported-platforms"] as? [String: Any]
        #expect(platforms?["squares"] as? String == "shared", "the icon is drawn for the iPhone's square icons too")
        let flat = root.appendingPathComponent("iOS/Cra/Resources/Assets.xcassets/AppIcon.appiconset")
        #expect(!FileManager.default.fileExists(atPath: flat.path), "a flat AppIcon.appiconset shadows the adaptive icon")
    }

    /// Original was a flat picture on the iPhone, so it stayed light on a Dark Home Screen and took no tint (asked for
    /// on GitHub #1399, 10 Dec 2026). It is the Mac's Icon Composer file now, like the app's own icon: actool turns an
    /// .icon next to the catalog into an alternate icon of the same name, with the picture iOS 17 to 25 show. A flat
    /// AppIcon-Original.appiconset next to it would be a second icon of that name.
    /// One thing differs from the Mac's file: the border round the C stays white on a Dark Home Screen, as Arc Search's
    /// icon keeps its white outline there (asked for on PR #1471). Gilad's dark look greys it, which the Mac keeps.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399"))
    func originalIsTheMacsIconComposerFileToo() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let name = try #require(MobileAppIcon.original.alternateName)
        #expect(name == "AppIcon-Original")
        let mac = root.appendingPathComponent("resources/\(name).icon")
        let phone = root.appendingPathComponent("iOS/Cra/Resources/\(name).icon")
        let files = try FileManager.default.subpathsOfDirectory(atPath: mac.path).filter { !$0.hasPrefix(".") }
        #expect(files.contains("icon.json"))
        for file in files where file != "icon.json" && !Self.isFolder(mac.appendingPathComponent(file)) {
            let phoneFile = try? Data(contentsOf: phone.appendingPathComponent(file))
            #expect(phoneFile == (try Data(contentsOf: mac.appendingPathComponent(file))), "the iPhone's \(name).icon differs from the Mac's at \(file): run scripts/render-app-icon-preview.sh")
        }
        var icon = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: mac.appendingPathComponent("icon.json"))) as? [String: Any])
        let platforms = icon["supported-platforms"] as? [String: Any]
        #expect(platforms?["squares"] as? String == "shared", "Original is drawn for the iPhone's square icons too")
        // The Mac's file with the border's dark fill taken out is the iPhone's.
        var greyed = 0
        icon["groups"] = (icon["groups"] as? [[String: Any]] ?? []).map { group in
            var group = group
            group["layers"] = (group["layers"] as? [[String: Any]] ?? []).map { layer in
                guard layer["name"] as? String == "bubble" else { return layer }
                var layer = layer
                let fills = layer["fill-specializations"] as? [[String: Any]] ?? []
                layer["fill-specializations"] = fills.filter { $0["appearance"] as? String != "dark" }
                greyed += fills.count { $0["appearance"] as? String == "dark" }
                return layer
            }
            return group
        }
        #expect(greyed == 1, "the Mac's Original has no dark border to leave out")
        let phoneIcon = try? JSONSerialization.jsonObject(with: Data(contentsOf: phone.appendingPathComponent("icon.json"))) as? NSDictionary
        #expect(phoneIcon == icon as NSDictionary, "the iPhone's \(name).icon isn't the Mac's with a white border in Dark: run scripts/render-app-icon-preview.sh")
        let flat = root.appendingPathComponent("iOS/Cra/Resources/Assets.xcassets/\(name).appiconset")
        #expect(!FileManager.default.fileExists(atPath: flat.path), "a flat \(name).appiconset shadows the adaptive icon")
    }

    /// Midnight, Mono and Violet were flat pictures on the iPhone too (#1399). On the Mac they are composed icons that
    /// scripts/make-layered-app-icons.py writes at build time; the iPhone's are copies of what it writes, since Xcode
    /// compiles the .icon files it finds beside the catalog. A copy that differs is an icon the two apps draw differently.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399"))
    func midnightMonoAndVioletAreTheMacsComposedIcons() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("cra-phone-icons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let generator = Process()
        generator.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        generator.arguments = [root.appendingPathComponent("scripts/make-layered-app-icons.py").path, out.path]
        generator.standardOutput = FileHandle.nullDevice
        try generator.run()
        generator.waitUntilExit()
        #expect(generator.terminationStatus == 0)
        for icon in [MobileAppIcon.midnight, .mono, .violet] {
            let name = try #require(icon.alternateName)
            let mac = out.appendingPathComponent("AppIcon-\(icon.rawValue).icon")
            let phone = root.appendingPathComponent("iOS/Cra/Resources/\(name).icon")
            let files = try FileManager.default.subpathsOfDirectory(atPath: mac.path).filter { !$0.hasPrefix(".") }
            #expect(files.contains("icon.json"), "\(icon)")
            for file in files where !Self.isFolder(mac.appendingPathComponent(file)) {
                let phoneFile = try? Data(contentsOf: phone.appendingPathComponent(file))
                #expect(phoneFile == (try Data(contentsOf: mac.appendingPathComponent(file))), "the iPhone's \(name).icon differs from the Mac's at \(file): run scripts/render-app-icon-preview.sh")
            }
            let extra = ((try? FileManager.default.subpathsOfDirectory(atPath: phone.path)) ?? []).filter { !$0.hasPrefix(".") && !files.contains($0) }
            #expect(extra.isEmpty, "the iPhone's \(name).icon carries \(extra)")
            let flat = root.appendingPathComponent("iOS/Cra/Resources/Assets.xcassets/\(name).appiconset")
            #expect(!FileManager.default.fileExists(atPath: flat.path), "a flat \(name).appiconset shadows the adaptive icon")
        }
    }

    /// The alternates iOS draws from an Icon Composer icon; the rest are pictures.
    private static let layered: [MobileAppIcon] = [.original, .midnight, .mono, .violet]

    /// The iPhone's pictures of Segments and Original are drawn by macOS (scripts/render-app-icon-preview.sh), which rounds
    /// the tile and lights its rim. The picker and the Home Screen clip every picture with their own corners, so a rim left
    /// in the picture showed as a second, brighter edge just inside theirs, and a doubled corner (#1474). Along the middle
    /// of each side, the picture's outermost pixels look like the icon a little further in.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1474"))
    func macDrawnPicturesHaveNoRimOfTheirOwn() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("iOS/Cra/Resources/Assets.xcassets")
        let pictures = ["AppIcon-Preview.imageset/icon.png", "AppIcon-Original-Preview.imageset/icon.png"]
        for picture in pictures {
            let data = try Data(contentsOf: catalog.appendingPathComponent(picture))
            let image = try #require(CGDataProvider(data: data as CFData)
                .flatMap { CGImage(pngDataProviderSource: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) })
            let size = image.width
            let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            /// The mean of r, g and b over a short run of pixels, `inset` px in from a side, across its middle.
            func band(_ side: Int, _ inset: Int) -> Double {
                var total = 0.0
                for along in (size / 2 - size / 32)..<(size / 2 + size / 32) {
                    let (x, y) = [(inset, along), (size - 1 - inset, along), (along, inset), (along, size - 1 - inset)][side]
                    let offset = (y * size + x) * 4
                    total += (Double(pixels[offset]) + Double(pixels[offset + 1]) + Double(pixels[offset + 2])) / 3
                }
                return total / Double(size / 16)
            }
            for side in 0..<4 {
                let edge = band(side, 0), inside = band(side, size * 4 / 100)
                #expect(abs(edge - inside) < 6, "\(picture) side \(side): \(Int(edge)) at the edge, \(Int(inside)) further in")
            }
        }
    }

    private static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    /// The IHDR chunk's width and colour type (2 is RGB without alpha).
    private static func width(_ png: Data) -> Int { png.count > 24 ? Int(png[16]) << 24 | Int(png[17]) << 16 | Int(png[18]) << 8 | Int(png[19]) : 0 }
    private static func colourType(_ png: Data) -> Int { png.count > 25 ? Int(png[25]) : -1 }
}
