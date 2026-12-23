import CraCore
import Foundation
import Testing

struct LiveFolderPluginTests {
    @Test func packageRejectsEscapingSymlinksAndCatalogKeepsValidPackages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = root.appendingPathComponent("valid")
        let invalid = root.appendingPathComponent("invalid")
        for directory in [valid, invalid] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(#"{"id":"test.plugin","name":"Test","version":"1","apiVersion":1,"entry":"main.js","sessionOrigins":[]}"#.utf8)
                .write(to: directory.appendingPathComponent("manifest.json"))
        }
        try Data("return {};".utf8).write(to: valid.appendingPathComponent("main.js"))
        try FileManager.default.createSymbolicLink(at: invalid.appendingPathComponent("main.js"), withDestinationURL: valid.appendingPathComponent("main.js"))
        #expect(throws: LiveFolderPluginError.self) { try LiveFolderPluginPackage(directory: invalid) }
        let catalog = LiveFolderPluginCatalog(directories: [invalid, valid, valid])
        #expect(catalog.packages.count == 1 && catalog.failures.count == 2)
    }

    /// An app run from a path under /private (App Translocation from Downloads or the DMG,
    /// /private/tmp) saw its own GitHub and GitLab plugins as installed ones and refused them:
    /// the package path is resolved to /tmp/…, the bundle's path is not.
    @Test func builtInPluginsStayBuiltInUnderASymlinkedPath() throws {
        let root = URL(fileURLWithPath: "/private/tmp/cra-plugins-\(UUID().uuidString)/Resources/live-folder-plugins")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }
        let github = root.appendingPathComponent("github")
        try FileManager.default.createDirectory(at: github, withIntermediateDirectories: true)
        try Data(#"{"id":"cra.github","name":"GitHub","version":"1","apiVersion":1,"entry":"main.js","sessionOrigins":[]}"#.utf8)
            .write(to: github.appendingPathComponent("manifest.json"))
        try Data("return {};".utf8).write(to: github.appendingPathComponent("main.js"))
        let package = try LiveFolderPluginPackage(directory: github)
        #expect(package.isInside(root))
        #expect(package.isInside(root.deletingLastPathComponent()))
        #expect(!package.isInside(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")))
    }

    @Test func pluginConfigurationRoundTripsWithSessionIsolation() throws {
        var folder = LiveFolderData()
        folder.plugin = LiveFolderPluginConfiguration(id: "custom.feed", settings: ["server": "https://example.test:8443/app"],
            filters: ["unread"], sessionOrigins: ["https://example.test:8443"])
        let restored = try JSONDecoder().decode(LiveFolderData.self, from: JSONEncoder().encode(folder))
        #expect(restored == folder)
        #expect(LiveFolderPluginConfiguration.normalizedAddress(" HTTPS://Example.test:443/app/ ") == "https://example.test/app")
        #expect(LiveFolderPluginConfiguration.normalizedAddress("https://example.test/feed?format=rss") == nil)
        #expect(LiveFolderPluginConfiguration.normalizedAddress("https://example.test/feed?format=rss", allowQuery: true) == "https://example.test/feed?format=rss")
        #expect(LiveFolderPluginConfiguration.normalizedAddress("https://user:secret@example.test") == nil)

        var snapshot = LiveFolderPluginSnapshot(items: [], state: ["feedURL": "https://example.test/feed.xml"], folderTitle: "Example Feed")
        snapshot.warning = nil
        let restoredSnapshot = try JSONDecoder().decode(LiveFolderPluginSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(restoredSnapshot == snapshot)

        let presentationJSON = """
        {
          "folderTitle": "RSS Feed",
          "menuTitle": "RSS Feed",
          "icon": "icon.svg",
          "filters": [],
          "optionGroups": [
            {
              "id": "limit",
              "title": "Item Limit",
              "choices": [
                {"id": "5", "title": "5 items"},
                {"id": "25", "title": "25 items", "enabledByDefault": true}
              ]
            }
          ],
          "defaultRefreshInterval": 900,
          "refreshIntervals": [300, 900],
          "statusMessages": {}
        }
        """
        let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: Data(presentationJSON.utf8))
        try presentation.validate()
        let config = LiveFolderPluginConfiguration(id: "cra.rss", settings: [:], filters: [], sessionOrigins: [])
        #expect(config.selectedOption(for: presentation.optionGroups![0]) == "25")
        var customized = config
        customized.settings["limit"] = "5"
        #expect(customized.selectedOption(for: presentation.optionGroups![0]) == "5")
        try snapshot.validate()
    }

    @Test func optionGroupsRefreshIntervalsAllowQueryAndSnapshotSettingsAreValidatedAndDecoded() throws {
        let json = """
        {
          "folderTitle": "RSS Feed",
          "menuTitle": "RSS Feed",
          "icon": "icon.svg",
          "filters": [],
          "optionGroups": [
            {
              "id": "order",
              "title": "Order",
              "choices": [
                {"id": "newest", "title": "Newest First"},
                {"id": "feed", "title": "Feed Order"}
              ]
            }
          ],
          "defaultRefreshInterval": 900,
          "refreshIntervals": [300, 900, 3600],
          "setup": {
            "key": "feedURL",
            "title": "Add RSS Feed",
            "message": "Enter a feed URL",
            "placeholder": "https://example.com/feed.xml",
            "defaultValue": "",
            "invalidTitle": "Invalid URL",
            "invalidMessage": "Enter an http or https URL.",
            "allowQuery": true
          },
          "statusMessages": {}
        }
        """
        let valid = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: Data(json.utf8))
        try valid.validate()
        #expect(valid.setup?.allowQuery == true)
        #expect(valid.defaultRefreshInterval == 900)
        #expect(valid.refreshIntervals == [300, 900, 3600])

        var unknownSetting = LiveFolderPluginConfiguration(id: "cra.rss", settings: ["order": "invalid"], filters: [], sessionOrigins: [])
        unknownSetting.snapshotSettings = ["limit": "25"]
        let roundTripped = try JSONDecoder().decode(LiveFolderPluginConfiguration.self, from: JSONEncoder().encode(unknownSetting))
        #expect(roundTripped.snapshotSettings == ["limit": "25"])
        #expect(roundTripped.selectedOption(for: valid.optionGroups![0]) == "newest")

        var duplicateGroup = valid
        duplicateGroup.optionGroups = [valid.optionGroups![0], valid.optionGroups![0]]
        #expect(throws: LiveFolderPluginError.self) { try duplicateGroup.validate() }

        var duplicateChoice = valid
        var badChoicesGroup = valid.optionGroups![0]
        badChoicesGroup.choices = [badChoicesGroup.choices[0], badChoicesGroup.choices[0]]
        duplicateChoice.optionGroups = [badChoicesGroup]
        #expect(throws: LiveFolderPluginError.self) { try duplicateChoice.validate() }

        var emptyChoices = valid
        var emptyGroup = valid.optionGroups![0]
        emptyGroup.choices = []
        emptyChoices.optionGroups = [emptyGroup]
        #expect(throws: LiveFolderPluginError.self) { try emptyChoices.validate() }

        var badDefaultRefresh = valid
        badDefaultRefresh.defaultRefreshInterval = 0
        #expect(throws: LiveFolderPluginError.self) { try badDefaultRefresh.validate() }

        var badRefreshList = valid
        badRefreshList.refreshIntervals = [300, -60]
        #expect(throws: LiveFolderPluginError.self) { try badRefreshList.validate() }
    }

    @Test func sessionRequestsStayOnTheGrantedOrigin() throws {
        let origin = try LiveFolderSessionOrigin("https://git.example.test:8443")
        #expect(origin.permits(URL(string: "https://git.example.test:8443/api/v4/user")!))
        for address in ["http://git.example.test:8443/api", "https://git.example.test/api",
                        "https://sub.git.example.test:8443/api", "https://git.example.test.evil.test:8443/api",
                        "https://git.example.test:8443@evil.test/api", "file:///api",
                        "https://user:password@git.example.test:8443/api"] {
            #expect(!origin.permits(URL(string: address)!))
        }
    }

    @Test func defaultPortsAndHostCaseAreEquivalent() throws {
        let origin = try LiveFolderSessionOrigin("https://GIT.EXAMPLE.TEST/")
        #expect(origin.permits(URL(string: "https://git.example.test:443/api")!))
        #expect(!origin.permits(URL(string: "https://git.example.test:444/api")!))
    }

    @Test func originsCannotContainPathsOrCredentials() {
        for value in ["https://*.example.test", "https://example.test/path", "https://example.test?x=1",
                      "https://example.test#fragment", "https://user@example.test", "file://example.test",
                      "example.test", "https://example.test:0"] {
            #expect(throws: LiveFolderPluginError.self) { try LiveFolderSessionOrigin(value) }
        }
    }

    @Test func manifestRejectsUnsupportedVersionsAndEscapingEntries() throws {
        func manifest(entry: String = "main.js", apiVersion: Int = 1) throws -> LiveFolderPluginManifest {
            let data = try JSONSerialization.data(withJSONObject: [
                "id": "cra.gitlab", "name": "GitLab", "version": "1.0.0",
                "apiVersion": apiVersion, "entry": entry, "sessionOrigins": ["https://gitlab.com"]
            ])
            return try JSONDecoder().decode(LiveFolderPluginManifest.self, from: data)
        }
        try manifest().validate()
        for entry in ["../main.js", "/main.js", "lib/../../main.js", "lib\\main.js", "https://example.test/main.js", ""] {
            #expect(throws: LiveFolderPluginError.self) { try manifest(entry: entry).validate() }
        }
        #expect(throws: LiveFolderPluginError.self) { try manifest(apiVersion: 2).validate() }
    }

    private func postingManifest(_ posts: [String]?, id: String = "cra.documents") throws -> LiveFolderPluginManifest {
        var object: [String: Any] = ["id": id, "name": "Documents", "version": "1.0.0", "apiVersion": 1, "entry": "main.js",
                                     "sessionOrigins": ["https://drive.google.com", "https://app.notion.com"]]
        object["sessionPosts"] = posts
        return try JSONDecoder().decode(LiveFolderPluginManifest.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// A POST can change things on a site the user is signed in to, so a plugin names each address it posts to, on its
    /// own sites, and only one that ships with Cra may name any.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1918"))
    func onlyABundledPluginMayPostAndOnlyToAddressesItNames() throws {
        let posting = try postingManifest(["https://app.notion.com/api/v3/getSpaces"])
        try posting.validate()
        #expect(posting.needsBundledPackage)
        #expect(try !postingManifest(nil).needsBundledPackage)
        for address in ["https://evil.example/api", "https://notion.com/api/v3/getSpaces", "https://app.notion.com/api?x=1",
                        "https://app.notion.com/api#x", "http://app.notion.com/api", "getSpaces", ""] {
            #expect(throws: LiveFolderPluginError.self, "\(address)") { try postingManifest([address]).validate() }
        }
    }

    /// A Documents folder made before Notion was added saved Google's address only. It gets Notion's with the update; an
    /// installed plugin's folder keeps the sites the user agreed to.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1918"))
    func aBundledPluginsOlderFoldersGetItsNewSites() throws {
        let manifest = try postingManifest(nil)
        let old = LiveFolderPluginConfiguration(id: "cra.documents", settings: [:], filters: ["docs"], sessionOrigins: ["https://drive.google.com"])
        #expect(old.allowedOrigins(manifest, bundled: true) == ["https://drive.google.com", "https://app.notion.com"])
        #expect(old.allowedOrigins(manifest, bundled: false) == ["https://drive.google.com"])
        let server = LiveFolderPluginConfiguration(id: "cra.jira", settings: [:], filters: [], sessionOrigins: ["https://jira.example.test"])
        #expect(server.allowedOrigins(manifest, bundled: true).first == "https://jira.example.test")
    }

    /// A routine poll skips the plugin's sign-in call once its link and labels are known (PR #2027); a forced refresh,
    /// after the folder's settings or filters changed, asks again, since the labels follow them (a GitLab server).
    @Test func signInIsReadOnceAndAgainWhenSettingsChange() {
        var config = LiveFolderPluginConfiguration(id: "cra.gitlab", settings: ["server": "https://gitlab.example"], filters: [], sessionOrigins: [])
        #expect(config.readsSignIn(force: false))
        config.signIn = .init(title: "Sign in to GitLab", url: "https://gitlab.example/users/sign_in")
        #expect(!config.readsSignIn(force: false))
        #expect(config.readsSignIn(force: true))
    }
}
