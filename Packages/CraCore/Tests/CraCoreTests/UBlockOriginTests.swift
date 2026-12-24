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

    /// Settings shares what Cra can put in another profile: the Web Store's extensions, and uBlock Origin from its own
    /// releases, which the store no longer has, on an engine that installs a package. Other packages have no source.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2521"))
    func uBlockOriginFromItsReleasesCanBeShared() {
        let id = UBlockOrigin.extensionID, other = "jeackjeedkojbpbfclolioidbpgjnnjg"
        #expect(ExtensionSource.of(id: id, fromWebStore: false, installsPackages: true) == .uBlockOriginReleases)
        #expect(ExtensionSource.of(id: id, fromWebStore: false, installsPackages: false) == nil, "an engine before -17")
        #expect(ExtensionSource.of(id: UBlockOrigin.webStoreID, fromWebStore: true, installsPackages: true) == .webStore)
        #expect(ExtensionSource.of(id: other, fromWebStore: true, installsPackages: false) == .webStore)
        #expect(ExtensionSource.of(id: other, fromWebStore: false, installsPackages: true) == nil, "a .crx someone picked")
    }

    /// Which blocker a page gets, from the choice and its engine: uBlock Origin can't run in Safari's engine, so those
    /// pages keep Cra's lists, and no page gets both.
    @Test(arguments: [(AdBlocker.cra, PageEngine.chromium, AdBlocker.cra), (.cra, .webKit, .cra),
                      (.uBlockOrigin, .chromium, .uBlockOrigin), (.uBlockOrigin, .webKit, .cra)])
    func aPageGetsOneBlocker(choice: AdBlocker, engine: PageEngine, blocker: AdBlocker) {
        #expect(choice.blocker(on: engine) == blocker)
    }

    /// The lists' own settings decide where Cra blocks: with every list off, Safari's engine gets nothing either.
    @Test func crasListsStayOnInSafarisEngine() {
        var settings = AppSettings()
        #expect(settings.craBlocks(on: .chromium) && settings.craBlocks(on: .webKit))
        settings.adBlocker = .uBlockOrigin
        #expect(!settings.craBlocks(on: .chromium) && settings.craBlocks(on: .webKit))
        #expect(settings.blocksAdsAndTrackers, "Cra's own switch keeps its choice")
        settings.blocksAdsAndTrackers = false
        #expect(!settings.craBlocks(on: .webKit))
    }

    /// The Web Store's old copy (cjpalhdl…), which no longer updates, is recognized beside the one from the releases.
    @Test func theOldWebStoreCopyIsRecognized() {
        #expect(UBlockOrigin.webStoreID == "cjpalhdlnbpafiamejdnhcphjbkeiagm")
        #expect(UBlockOrigin.copies(current: [], old: []) == .none)
        #expect(UBlockOrigin.copies(current: ["Default"], old: []) == .current)
        #expect(UBlockOrigin.copies(current: [], old: ["Default"]) == .old)
        #expect(UBlockOrigin.copies(current: ["Default"], old: ["Default", "Profile 1"]) == .both)
        #expect(UBlockOrigin.copies(current: ["Default"], old: ["Profile 1"]) == .current, "no profile has two")
    }

    /// Never two copies on in a profile: the old one runs only where it is the only one, and Cra's choice turns both off.
    @Test func onlyOneCopyRuns() {
        let current = UBlockOrigin.extensionID, old = UBlockOrigin.webStoreID
        #expect(UBlockOrigin.switches(for: .uBlockOrigin, hasCurrent: true, hasOld: true) == [current: true, old: false])
        #expect(UBlockOrigin.switches(for: .uBlockOrigin, hasCurrent: false, hasOld: true) == [old: true])
        #expect(UBlockOrigin.switches(for: .cra, hasCurrent: true, hasOld: true) == [current: false, old: false])
        #expect(UBlockOrigin.switches(for: .uBlockOrigin, hasCurrent: false, hasOld: false).isEmpty)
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
