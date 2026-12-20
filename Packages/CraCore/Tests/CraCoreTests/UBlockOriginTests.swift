import CraCore
import Foundation
import Testing

/// Settings ▸ Privacy ▸ Ad blocker (not in Arc): Cra's own lists, or uBlock Origin installed from its own signed package and
/// kept current by Chrome from uBlock Origin's update address. Never both at once.
struct UBlockOriginTests {
    /// uBlock Origin's update manifest for Chromium, as dist/chromium/update.xml had it on 20 Dec 2026.
    private static let manifest = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">
      <app appid="fkgkibajhfbepljeaefdnfnegdcjomkh">
        <updatecheck codebase="https://github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0_1.77.4.chromium.crx" version="1.77.4" />
      </app>
    </gupdate>
    """

    @Test func theUpdateManifestNamesTheCurrentPackage() throws {
        let package = try #require(UBlockOrigin.package(updateManifest: Self.manifest))
        #expect(package.version == "1.77.4")
        #expect(package.url.absoluteString == "https://github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0_1.77.4.chromium.crx")
    }

    /// Only uBlock Origin's own releases, for its own ID: a manifest that names another app or sends Cra elsewhere gives
    /// nothing to download.
    @Test func onlyUBlockOriginsOwnReleasesAreTaken() {
        let otherApp = Self.manifest.replacingOccurrences(of: "fkgkibajhfbepljeaefdnfnegdcjomkh", with: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        #expect(UBlockOrigin.package(updateManifest: otherApp) == nil)
        let elsewhere = Self.manifest.replacingOccurrences(of: "https://github.com/gorhill/uBlock/releases/download/",
                                                           with: "https://example.com/gorhill/uBlock/releases/download/")
        #expect(UBlockOrigin.package(updateManifest: elsewhere) == nil)
        let plainHTTP = Self.manifest.replacingOccurrences(of: "https://github.com", with: "http://github.com")
        #expect(UBlockOrigin.package(updateManifest: plainHTTP) == nil)
        #expect(UBlockOrigin.package(updateManifest: "<gupdate/>") == nil)
    }

    /// The ID a package says it is, from its signed header (Chrome checks that the signature covers it): uBlock Origin's
    /// GitHub release 1.77.4, whose header is the fixture.
    @Test func aPackageSaysWhichExtensionItIs() throws {
        let url = try #require(Bundle.module.url(forResource: "uBlock0_1.77.4-header", withExtension: "crx", subdirectory: "Fixtures/UBlockOrigin"))
        let header = try [UInt8](Data(contentsOf: url))
        #expect(CrxPackage.extensionID(header) == UBlockOrigin.extensionID)
        #expect(CrxPackage.extensionID(Array(header.prefix(40))) == nil, "a cut-off header says nothing")
        #expect(CrxPackage.extensionID(Array("PK\u{3}\u{4}".utf8)) == nil, "a zip isn't a package")
    }

    /// While uBlock Origin is the ad blocker, Cra's own lists, My filters and built-in lists aren't handed to the engine,
    /// so pages aren't filtered twice; the choices stay as they were for switching back.
    @Test func craBlocksNothingWhileUBlockOriginDoes() {
        var settings = AppSettings()
        settings.customBlocklists = ["https://easylist.to/easylist/easylist.txt"]
        settings.personalBlockFilters = "example.org##.ad"
        #expect(settings.adBlocker == .cra)
        #expect(settings.craBlocklists == settings.customBlocklists)
        #expect(settings.craPersonalFilters == "example.org##.ad")
        #expect(settings.craBundledSources == ["adaway", "anudeep"])
        #expect(settings.craContentBlocking)

        settings.adBlocker = .uBlockOrigin
        #expect(settings.craBlocklists.isEmpty && settings.craPersonalFilters == nil && settings.craBundledSources.isEmpty)
        #expect(!settings.craContentBlocking)
        #expect(settings.customBlocklists == ["https://easylist.to/easylist/easylist.txt"], "kept for switching back")
        #expect(settings.blocksAdsAndTrackers, "Cra's own switch keeps its choice")
    }

    /// settings.json from before the choice has no key: Cra's blocker, as before. The choice is saved and read back.
    @Test func theChoiceIsSavedAndOlderSettingsKeepCra() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(older.adBlocker == .cra)
        var settings = AppSettings()
        settings.adBlocker = .uBlockOrigin
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).adBlocker == .uBlockOrigin)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"adBlocker":"someday"}"#.utf8))
        #expect(unknown.adBlocker == .cra, "a value from a newer Cra reads as Cra's blocker")
    }
}
