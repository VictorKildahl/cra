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

    @Test func invalidManifestPathsAndVersionsAreRejected() throws {
        func manifest(codebase: String? = "https://github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0_1.77.4.chromium.crx",
                      version: String? = "1.77.4") -> String {
            let codebaseAttr = codebase.map { #" codebase="\#($0)""# } ?? ""
            let versionAttr = version.map { #" version="\#($0)""# } ?? ""
            return """
            <?xml version="1.0" encoding="UTF-8"?>
            <gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">
              <app appid="\(UBlockOrigin.extensionID)">
                <updatecheck\(codebaseAttr)\(versionAttr) />
              </app>
            </gupdate>
            """
        }

        let releases = "https://github.com/gorhill/uBlock/releases/download/"
        let invalidURLs = [
            // Unencoded dot segments and traversal.
            releases + "1.77.4/..",
            releases + "1.77.4/.",
            releases + "../uBlock0.crx",
            releases + "./uBlock0.crx",
            releases + "1.77.4/../1.77.3/uBlock0.crx",
            releases + "1.77.4/./uBlock0.crx",
            releases + "../../other/repo/releases/download/1.77.4/uBlock0.crx",
            // Empty, incomplete, extra, or doubled path segments.
            releases,
            releases + "1.77.4",
            releases + "1.77.4/",
            releases + "uBlock0.crx",
            releases + "1.77.4/uBlock0.crx/",
            releases + "1.77.4/sub/uBlock0.crx",
            releases + "/1.77.4/uBlock0.crx",
            releases + "1.77.4//uBlock0.crx",
            // Percent-encoded dot segments, separators, backslashes, null/control, and bad escapes.
            releases + "1.77.4/%2e/uBlock0.crx",
            releases + "1.77.4/%2E/uBlock0.crx",
            releases + "1.77.4/%2e%2e/uBlock0.crx",
            releases + "1.77.4/%2E%2E/uBlock0.crx",
            releases + "1.77.4/.%2e/uBlock0.crx",
            releases + "1.77.4/%2e./uBlock0.crx",
            releases + "1.77.4/%2e%2e",
            releases + "%2e/uBlock0.crx",
            releases + "%2E/uBlock0.crx",
            releases + "%2e%2e/uBlock0.crx",
            releases + "%2E%2E/uBlock0.crx",
            releases + ".%2e/uBlock0.crx",
            releases + "%2e./uBlock0.crx",
            releases + "%252e%252e/uBlock0.crx",
            releases + "1.77.4/%252525252e%252525252e",
            releases + "1.77.4/foo%2f..%2fbar.crx",
            releases + "1.77.4/foo%2Fbar.crx",
            releases + "1.77.4/foo%5cbar.crx",
            releases + "1.77.4/foo%5Cbar.crx",
            releases + #"1.77.4/..\uBlock0.crx"#,
            releases + "1.77.4/%252e%252e/uBlock0.crx",
            releases + "1.77.4/foo%252fbar.crx",
            releases + "1.77.4/%00uBlock0.crx",
            releases + "1.77.4/bad%ZZ.crx",
            releases + "1.77.4/%20",
            // Query, fragment, userinfo, port, casing, and whitespace.
            releases + "1.77.4/uBlock0.crx?download=1",
            releases + "1.77.4/uBlock0.crx?",
            releases + "1.77.4/uBlock0.crx#frag",
            releases + "1.77.4/uBlock0.crx#",
            "https://user@github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0.crx",
            "https://user:pass@github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0.crx",
            "https://github.com:443/gorhill/uBlock/releases/download/1.77.4/uBlock0.crx",
            "https://GITHUB.COM/gorhill/uBlock/releases/download/1.77.4/uBlock0.crx",
            "HTTPS://github.com/gorhill/uBlock/releases/download/1.77.4/uBlock0.crx",
            releases + "1.77.4/uBlock0.crx ",
            releases + "1.77.4/uBlock0.crx&#x0a;",
            "",
        ]
        for url in invalidURLs {
            #expect(UBlockOrigin.package(updateManifest: manifest(codebase: url)) == nil, "should reject \(url)")
        }
        #expect(UBlockOrigin.package(updateManifest: manifest(codebase: nil)) == nil)

        for version in ["", "   ", "\t", " 1.77.4", "1.77.4 ", "1.77.4&#x0a;", "1.77.4&#x09;"] {
            #expect(UBlockOrigin.package(updateManifest: manifest(version: version)) == nil, "should reject version \(String(reflecting: version))")
        }
        #expect(UBlockOrigin.package(updateManifest: manifest(version: nil)) == nil)

        let valid = [
            ("1.77.4/uBlock0_1.77.4.chromium.crx", "1.77.4"),
            ("1.77.5b0/uBlock0_1.77.5b0.chromium.crx", "1.77.5b0"),
            ("1.77.4.1/uBlock0_1.77.4.1.chromium.crx", "1.77.4.1"),
            ("v1.77.4-rc.1/uBlock0_1.77.4-rc.1.chromium.crx", "1.77.4-rc.1"),
            ("1.77.4/uBlock0%20beta.chromium.crx", "1.77.4"),
        ]
        for (path, version) in valid {
            let expectedURL = releases + path
            let package = try #require(UBlockOrigin.package(updateManifest: manifest(codebase: expectedURL, version: version)))
            #expect(package.url.absoluteString == expectedURL)
            #expect(package.version == version)
        }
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
