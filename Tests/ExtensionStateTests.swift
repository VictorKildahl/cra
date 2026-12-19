import AppKit

/// GitHub #41: which extensions a Chromium profile has turned off (chrome://extensions).
@main
enum ExtensionStateTests {
    static func main() throws {
        let fm = FileManager.default
        let profile = fm.temporaryDirectory.appendingPathComponent("cra-extension-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: profile) }
        try fm.createDirectory(at: profile, withIntermediateDirectories: true)
        func write(_ name: String, _ settings: [String: Any]) throws {
            let json = try JSONSerialization.data(withJSONObject: ["extensions": ["settings": settings]])
            try json.write(to: profile.appendingPathComponent(name))
        }
        // A Web Store install with a folder, so extensions(inProfile:) lists it too.
        let store = profile.appendingPathComponent("Extensions/store/1.0", isDirectory: true)
        try fm.createDirectory(at: store, withIntermediateDirectories: true)
        try Data(#"{"name":"Store","version":"1.0"}"#.utf8).write(to: store.appendingPathComponent("manifest.json"))
        try write("Preferences", [
            "old": ["location": 1, "state": 0, "path": "/nowhere"],          // older Chromium: state 0
        ])
        try write("Secure Preferences", [
            "cmdoff": ["location": 8, "disable_reasons": [1], "path": "/x"], // --load-extension, turned off
            "cmdon": ["location": 8, "disable_reasons": [], "path": "/y"],
            "plain": ["location": 8, "path": "/z"],                          // no reasons at all
            "store": ["location": 1, "disable_reasons": [1], "path": "store/1.0"],
        ])
        var checks = 0
        func check(_ value: Bool, _ message: String) {
            precondition(value, message)
            checks += 1
        }
        let off = ExtensionImporter.disabledIDs(inProfile: profile)
        check(off == ["cmdoff", "old", "store"], "disabled IDs: \(off.sorted())")
        let listed = ExtensionImporter.extensions(inProfile: profile)
        check(listed.map(\.id) == ["store"], "importable: \(listed.map(\.id))")
        check(listed.first?.isEnabled == false, "the turned-off Web Store install reads as off")
        check(ExtensionImporter.disabledIDs(inProfile: profile.appendingPathComponent("missing")).isEmpty, "no prefs, nothing off")

        // GitHub #43: Cra's own profiles pass Chromium's live extensions.settings instead of the
        // files, which lag ~10 s behind an install. The same dictionary reads the same.
        let unpacked = profile.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpacked.appendingPathComponent("_locales/en"), withIntermediateDirectories: true)
        try Data(#"{"name":"__MSG_appName__","version":"1.0","default_locale":"en"}"#.utf8).write(to: unpacked.appendingPathComponent("manifest.json"))
        try Data(#"{"appName":{"message":"Unpacked"}}"#.utf8).write(to: unpacked.appendingPathComponent("_locales/en/messages.json"))
        let live = ExtensionImporter.settings(inProfile: profile).merging([
            "fresh": ["location": 4, "disable_reasons": [], "path": unpacked.path],   // just loaded unpacked
            "component": ["location": 5, "path": unpacked.path],
            "gone": ["location": 4, "path": profile.appendingPathComponent("removed").path],
            "noise": "not a dictionary",
        ]) { _, new in new }
        let fromLive = ExtensionImporter.extensions(settings: live, inProfile: profile)
        check(Set(fromLive.map(\.id)) == ["store", "fresh"], "live importable: \(fromLive.map(\.id).sorted())")
        let fresh = fromLive.first { $0.id == "fresh" }
        check(fresh?.isEnabled == true && fresh?.name == "Unpacked" && fresh?.folder.path == unpacked.path,
              "a just-loaded unpacked extension: on, localized name, its own folder")
        check(fromLive.first { $0.id == "store" }?.folder.path == store.path, "a relative path sits in the profile's Extensions")
        check(ExtensionImporter.disabledIDs(settings: live) == off, "live disabled IDs match the files'")

        // Settings must show extension descriptions, not manifest message keys (1Password and
        // LanguageTool). An unavailable optional description is hidden; names retain their fallback.
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LocalizedExtension")
        let localizedFolder = profile.appendingPathComponent("localized")
        try fm.copyItem(at: fixture, to: localizedFolder)
        let manifestData = try Data(contentsOf: localizedFolder.appendingPathComponent("manifest.json"))
        let manifest = try JSONSerialization.jsonObject(with: manifestData) as! [String: Any]
        check(ExtensionImporter.localizedDescription(manifest: manifest, folder: localizedFolder) == "Passwörter sicher verwalten.",
              "the actual fixture manifest resolves its description for Settings")
        func messages(_ locale: String, _ contents: String) throws {
            let dir = localizedFolder.appendingPathComponent("_locales/\(locale)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: dir.appendingPathComponent("messages.json"))
        }
        func description(_ value: String, folder: URL? = nil) -> String {
            var input = manifest
            input["description"] = value
            return ExtensionImporter.localizedDescription(manifest: input, folder: folder ?? localizedFolder)
        }
        check(description("__MSG_extDescription__") == "Passwörter sicher verwalten.", "default locale before English")
        check(description("__MSG_appDesc__") == "Texte prüfen – überall.", "LanguageTool key and Unicode")
        check(description("__MSG_EXTDESCRIPTION__") == "Passwörter sicher verwalten.", "case-insensitive message keys")
        check(description("A plain description") == "A plain description", "literal descriptions stay unchanged")
        check(description("").isEmpty, "empty descriptions stay empty")
        check(ExtensionImporter.localizedDescription(manifest: [:], folder: localizedFolder).isEmpty,
              "absent descriptions stay empty")
        check(ExtensionImporter.localizedDescription(manifest: ["description": 42], folder: localizedFolder).isEmpty,
              "invalid description type stays empty")
        check(description("__MSG_englishOnly__") == "English fallback", "missing default key falls back to English")
        check(description("__MSG_usOnly__") == "US fallback", "en_US fallback")
        check(description("__MSG_missing__").isEmpty, "missing key never appears in settings")
        try messages("en_US", #"{"invalid":{"message":42}}"#)
        check(description("__MSG_invalid__").isEmpty, "non-string translation is hidden")
        check(description("__MSG_extDescription__", folder: profile.appendingPathComponent("missing")).isEmpty,
              "missing locale files do not expose the key")
        check(ExtensionImporter.localized("__MSG_missing__", manifest: manifest, folder: unpacked) == "__MSG_missing__",
              "existing name fallback remains unchanged")
        try messages("de", "not JSON")
        check(description("__MSG_extDescription__") == "Manage passwords.", "invalid catalog falls back to English")
        check(description("__MSG_appDesc__").isEmpty, "invalid catalog without a fallback message hides the key")
        checks += turnedOffInChromeExtensions()
        checks += liveSettingsShowAJustLoadedExtension()
        checks += try settingsShowsEachExtensionsLogo()
        checks += memoizedSettingsLookupReadsEachProfileOnce()
        print("ExtensionStateTests: \(checks) checks passed")
    }

    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/ExtensionState", isDirectory: true)
    static let store = (off: "aaaabbbbccccddddeeeeffffgggghhhh", on: "iiiijjjjkkkkllllmmmmnnnnoooopppp")

    /// #41: an extension turned off in chrome://extensions reads as off from the profile's files,
    /// whatever its install location (an older Chromium's state 0, a Web Store install, a
    /// --load-extension copy), so Cra's toolbar leaves it out and never runs it. A turned-off Web
    /// Store install stays listed, as off, so its pin comes back when it is turned on again.
    // promise: #41
    static func turnedOffInChromeExtensions() -> Int {
        let profile = fixture.appendingPathComponent("Default", isDirectory: true)
        let off = ExtensionImporter.disabledIDs(inProfile: profile)
        precondition(off == ["olderchromiumoffaaaaaaaaaaaaaaaa", "commandlineoffaaaaaaaaaaaaaaaaaa", store.off],
                     "turned off: \(off.sorted())")
        let listed = ExtensionImporter.extensions(inProfile: profile).sorted { $0.name < $1.name }
        precondition(listed.map(\.id) == [store.off, store.on], "the Web Store installs: \(listed.map(\.id))")
        precondition(listed.map(\.isEnabled) == [false, true] && listed.map(\.name) == ["Store Off", "Store On"],
                     "listed with whether each is on")
        return 3
    }

    /// #43: the settings Chromium holds in memory (it writes the files about 10 s later) read
    /// like the files, so an extension just loaded unpacked is listed, on, at once, and one just
    /// turned off reads as off at once.
    // promise: #43
    static func liveSettingsShowAJustLoadedExtension() -> Int {
        let profile = fixture.appendingPathComponent("Default", isDirectory: true)
        let text = try! String(contentsOf: fixture.appendingPathComponent("live-extensions-settings.json"), encoding: .utf8)
            .replacingOccurrences(of: "${FIXTURE}", with: fixture.path)
        let live = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        let listed = ExtensionImporter.extensions(settings: live, inProfile: profile)
        let fresh = listed.first { $0.id == "unpackedjustloadedaaaaaaaaaaaaaa" }
        precondition(fresh?.isEnabled == true && fresh?.name == "Just Loaded"
                     && fresh?.folder.standardizedFileURL == fixture.appendingPathComponent("Unpacked").standardizedFileURL,
                     "the extension Load unpacked just added is listed, on, from its own folder")
        precondition(Set(listed.map(\.id)) == [store.off, store.on, "unpackedjustloadedaaaaaaaaaaaaaa"], "live list: \(listed.map(\.id))")
        let off = ExtensionImporter.disabledIDs(settings: live)
        precondition(off == ExtensionImporter.disabledIDs(inProfile: profile).union(["commandlineonaaaaaaaaaaaaaaaaaaa"]),
                     "the switch the files don't have yet already counts: \(off.sorted())")
        return 3
    }

    /// Settings ▸ Extensions draws each extension's logo before its name at 32 pt: the manifest's icons (the 48 px
    /// file for 1x screens, 128 px for Retina), not the action's grey toolbar icon; the action's icon when that is
    /// all there is, a string or sizes; nothing when there are no icons.
    static func settingsShowsEachExtensionsLogo() throws -> Int {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-extension-logo-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        func folder(_ name: String, manifest: String, pngs: [String: Int]) throws -> URL {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(manifest.utf8).write(to: dir.appendingPathComponent("manifest.json"))
            for (file, pixels) in pngs {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                           bytesPerRow: 0, bitsPerPixel: 0)!
                try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(file))
            }
            return dir
        }
        func pixels(_ image: NSImage?) -> [Int] { (image?.representations ?? []).map(\.pixelsWide) }
        func logo(_ dir: URL) -> NSImage? {
            let m = try! JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json"))) as! [String: Any]
            return ExtensionImporter.logo(manifest: m, folder: dir)
        }
        let both = try folder("both", manifest: #"{"name":"Both","icons":{"16":"16.png","48":"48.png","128":"128.png"},"action":{"default_icon":{"16":"grey16.png","32":"grey32.png"}}}"#,
                              pngs: ["16.png": 16, "48.png": 48, "128.png": 128, "grey16.png": 16, "grey32.png": 32])
        let image = logo(both)
        precondition(image?.size == NSSize(width: 32, height: 32) && pixels(image) == [48, 128],
                     "the manifest's logo at 32 pt, 48 and 128 px: \(String(describing: image?.size)) \(pixels(image))")
        let actionOnly = try folder("action", manifest: #"{"name":"Action","browser_action":{"default_icon":"button.png"}}"#,
                                    pngs: ["button.png": 38])
        precondition(logo(actionOnly)?.size == NSSize(width: 32, height: 32) && pixels(logo(actionOnly)) == [38],
                     "an action icon given as one file stands in: \(pixels(logo(actionOnly)))")
        let none = try folder("none", manifest: #"{"name":"None"}"#, pngs: [:])
        precondition(logo(none) == nil, "no icons, no logo")
        return 3
    }

    static func memoizedSettingsLookupReadsEachProfileOnce() -> Int {
        var reads: [String: Int] = [:]
        let lookup = ExtensionImporter.memoizedSettingsLookup { profile in
            reads[profile, default: 0] += 1
            return [profile: ["location": 1]]
        }
        for _ in 0..<5 {
            _ = lookup("Default")
            _ = lookup("Profile 1")
        }
        precondition(reads == ["Default": 1, "Profile 1": 1], "each profile read once (\(reads))")
        precondition(lookup("Default")["Default"] != nil && lookup("Profile 1")["Profile 1"] != nil, "cached values returned")
        return 2
    }
}
