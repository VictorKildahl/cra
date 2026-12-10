import CraCore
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
        for file in files where !Self.isFolder(mac.appendingPathComponent(file)) {
            let phoneFile = try? Data(contentsOf: phone.appendingPathComponent(file))
            #expect(phoneFile == (try Data(contentsOf: mac.appendingPathComponent(file))), "the iPhone's \(name).icon differs from the Mac's at \(file): run scripts/render-app-icon-preview.sh")
        }
        let icon = try JSONSerialization.jsonObject(with: Data(contentsOf: mac.appendingPathComponent("icon.json"))) as? [String: Any]
        let platforms = icon?["supported-platforms"] as? [String: Any]
        #expect(platforms?["squares"] as? String == "shared", "Original is drawn for the iPhone's square icons too")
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

    private static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    /// The IHDR chunk's width and colour type (2 is RGB without alpha).
    private static func width(_ png: Data) -> Int { png.count > 24 ? Int(png[16]) << 24 | Int(png[17]) << 16 | Int(png[18]) << 8 | Int(png[19]) : 0 }
    private static func colourType(_ png: Data) -> Int { png.count > 25 ? Int(png[25]) : -1 }
}
