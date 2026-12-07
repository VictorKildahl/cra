import CraCore
import Foundation
import Testing

/// A copy in Extensions/ steps aside for the same extension loaded in place (GitHub #299).
struct UnpackedCopiesTests {
    let copyPath = "/Users/me/Library/Application Support/Cra/Extensions/my-extension"
    let copyID = "jmeeejjnkkghibefjnhgmkdjgkhmdbfh"
    let originalID = "igfpoiabpjinnjoopogaffjhdcgmkapk"
    let manifests = ["/Users/me/code/my-extension": "My Extension", "/Users/me/code/other/my-extension": "Something Else"]

    func loadedInPlace(folder: String = "my-extension", copyID: String? = nil, name: String? = "My Extension",
                       _ settings: [String: Any]) -> Bool {
        UnpackedCopies.isLoadedInPlace(copyFolder: folder, copyPath: copyPath, copyExtensionID: copyID ?? self.copyID,
                                       copyName: name, settings: settings) { manifests[$0] }
    }

    /// StopTheMadness Pro ships its Chromium extension inside its app, with no manifest key: Chromium gives it the ID of
    /// that folder's path, the only one the app's native messaging host allows. An import or Add Unpacked Extension…
    /// copied it into Extensions/, where it got another ID and never reached the app, and stayed at the copied version
    /// while the app updated the extension and its helper together. A folder inside an app's bundle is linked, not copied.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1328"))
    func anExtensionAnAppShipsLinksInPlace() {
        #expect(UnpackedCopies.linksInPlace(
            path: "/Applications/StopTheMadness Pro.app/Contents/MacOS/StopTheMadness Chrome.app/Contents/Resources/chromium"))
        #expect(UnpackedCopies.linksInPlace(path: "/Users/me/Applications/Some Tool.app/Contents/Resources/extension/"))
        #expect(UnpackedCopies.linksInPlace(path: "/Applications/Tool.APP/Contents/Resources/ext"), "names are case-insensitive")
        #expect(!UnpackedCopies.linksInPlace(path: "/Users/me/code/my-extension"), "a folder of one's own is copied, as before (#299)")
        #expect(!UnpackedCopies.linksInPlace(path: "/Users/me/Downloads/my.app/extension"), "a folder named .app that is no bundle")
        #expect(!UnpackedCopies.linksInPlace(path: "/Users/me/Library/Application Support/Arc/User Data/Default/Extensions/abc/1.0_0"))
        #expect(!UnpackedCopies.linksInPlace(path: "relative/Tool.app/Contents/ext"), "only a full path")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/299"))
    func addUnpackedCopyOfAFolderLoadedInPlace() {
        let unpacked: [String: Any] = [originalID: ["location": 4, "path": "/Users/me/code/my-extension"]]
        #expect(loadedInPlace(unpacked), "chrome://extensions loads the folder Add Unpacked Extension… copied")
        #expect(loadedInPlace(folder: "my-extension-2", unpacked), "the second copy of a name")
        #expect(!loadedInPlace(folder: "my-extension-x", unpacked))
        #expect(!loadedInPlace(folder: "my-extension-1", unpacked), "Add Unpacked Extension… numbers from 2")
        #expect(!loadedInPlace(name: "Another Extension", unpacked), "a different extension in a folder of the same name")
        #expect(!loadedInPlace(name: nil, unpacked))
        #expect(!loadedInPlace([originalID: ["location": 4, "path": "/Users/me/code/other/my-extension"]]),
                "same folder name, another extension")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/299"))
    func importedCopyIsNamedAfterTheOriginalsID() {
        let settings: [String: Any] = [originalID: ["location": 4, "path": "/Users/me/code/renamed"]]
        #expect(loadedInPlace(folder: originalID, name: "Whatever", settings), "the import names the copy after the source's ID")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/299"))
    func aManifestKeyGivesBothTheSameID() {
        let settings: [String: Any] = [copyID: ["location": 4, "path": "/Users/me/code/dist/chrome"]]
        #expect(loadedInPlace(name: "Lumno", settings))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/299"))
    func onlyAnUnpackedInstallFromElsewhereCounts() {
        #expect(!loadedInPlace([copyID: ["location": 8, "path": copyPath]]), "the copy's own --load-extension install")
        #expect(!loadedInPlace([copyID: ["location": 4, "path": copyPath + "/"]]), "the copy itself loaded unpacked")
        #expect(!loadedInPlace([copyID: ["location": 1, "path": "\(copyID)/1.0_0"]]), "a Web Store install (#203 handles those)")
        #expect(!loadedInPlace([originalID: ["location": 4, "path": "relative/my-extension"]]))
        #expect(!loadedInPlace([originalID: "not a dictionary"]))
        #expect(!loadedInPlace([:]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/299"))
    func theCopyStopsLoadingInThatProfileOnly() {
        var scopes = ExtensionProfiles()
        let all: Set<String> = ["Default", "Profile 1"]
        let goneAfterDefault = scopes.stopsLoading(folder: "my-extension", inProfile: "Default", allProfiles: all)
        #expect(!goneAfterDefault)
        #expect(scopes.commandLineValue(forFolders: ["my-extension"]) == "Profile 1")
        let goneAfterBoth = scopes.stopsLoading(folder: "my-extension", inProfile: "Profile 1", allProfiles: all)
        #expect(goneAfterBoth, "loads nowhere: the copy can go")
        #expect(scopes.folders.isEmpty)
    }
}
