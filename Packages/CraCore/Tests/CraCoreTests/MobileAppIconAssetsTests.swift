import CraCore
import Foundation
import Testing

struct MobileAppIconAssetsTests {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func everyIconUsesItsSharedIconComposerDocument() {
        let catalog = root.appendingPathComponent("iOS/Cra/Resources/Assets.xcassets")
        for icon in MobileAppIcon.allCases {
            let name = icon.alternateName ?? "AppIcon"
            let directory = icon == .segments ? "resources" : "resources/app-icons"
            let document = root.appendingPathComponent("\(directory)/\(name).icon/icon.json")
            #expect(FileManager.default.fileExists(atPath: document.path))
            #expect(!FileManager.default.fileExists(atPath: catalog.appendingPathComponent("\(name).appiconset").path))
            #expect(!FileManager.default.fileExists(atPath: catalog.appendingPathComponent("\(icon.previewName).imageset").path))
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/952"))
    func theAppsOwnIconIsTheMacsIconComposerFile() throws {
        #expect(MobileAppIcon.segments.alternateName == nil)
        let project = try String(contentsOf: root.appendingPathComponent("iOS/Cra.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(project.contains(#"path = "../resources/AppIcon.icon";"#))
        let localCopy = root.appendingPathComponent("iOS/Cra/Resources/AppIcon.icon")
        #expect(!FileManager.default.fileExists(atPath: localCopy.path))
        let document = try Data(contentsOf: root.appendingPathComponent("resources/AppIcon.icon/icon.json"))
        let icon = try JSONSerialization.jsonObject(with: document) as? [String: Any]
        let platforms = icon?["supported-platforms"] as? [String: Any]
        #expect(platforms?["squares"] as? String == "shared")
    }
}
