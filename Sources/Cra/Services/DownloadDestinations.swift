import AppKit
import CraEngine

/// Where a download is saved (GitHub #190): the profile's Download location from Settings ▸
/// Profiles (Arc keeps one per profile), or a save panel when that profile asks for each file.
/// Chromium pages come in through CraEngineRuntime's download destination handler, WebKit pages
/// through WebKitBrowser.
@MainActor
enum DownloadDestinations {
    private static weak var store: SidebarStore?

    static func install(store: SidebarStore) {
        self.store = store
        // An engine from before #2321 doesn't say which downloads are Save Image As…: those go where any other does.
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setSaveAsDownloadDestinationHandler(_:))) else {
            CraEngineRuntime.setDownloadDestinationHandler { profilePath, name, completion in
                MainActor.assumeIsolated {
                    destination(profilePath: profilePath, suggestedName: name) { completion($0?.path) }
                }
            }
            return
        }
        CraEngineRuntime.setSaveAsDownloadDestinationHandler { profilePath, name, saveAs, completion in
            MainActor.assumeIsolated {
                destination(profilePath: profilePath, suggestedName: name, saveAs: saveAs) { completion($0?.path) }
            }
        }
    }

    /// CRA_TEST_HOLD_DOWNLOAD_DESTINATION=1: Chromium's question where a download goes waits
    /// until `cra://debug?downloadDestination=cancel` (or `=save&path=`) answers it, with no window
    /// on screen: a download that never gets a file name (#491), or a save panel's answer (#1091).
    private static let holdsAnswers = ProcessInfo.processInfo.environment["CRA_TEST_HOLD_DOWNLOAD_DESTINATION"] == "1"
    private static var held: [@MainActor (URL?) -> Void] = []

    /// For `cra://debug?downloadDestination=cancel`: the held questions answered as Cancel is;
    /// `=save&path=<file>`: as a save panel that saved there.
    static func debugAnswerHeld(_ file: URL?) {
        let answers = held
        held.removeAll()
        answers.forEach { $0(file) }
    }

    /// The user's Downloads folder, or a test run's (CRA_TEST_DOWNLOADS_DIR, scripts/scenario.sh).
    static var downloadsFolder: URL { DownloadsFolder.current }

    /// The profile a Chromium profile folder belongs to; nil is Default (and off the record).
    static func profileID(profilePath: String?) -> UUID? {
        guard let profilePath else { return nil }
        let dir = URL(fileURLWithPath: profilePath).lastPathComponent
        return store?.profiles.first { $0.directoryName == dir }?.id
    }

    static func location(profileID: UUID?) -> DownloadLocation {
        store?.settings.downloadLocation(profileID: profileID) ?? DownloadLocation()
    }

    /// The folder a profile saves to (the Library's Open Downloads Folder opens it too).
    static func folder(profileID: UUID?) -> URL {
        location(profileID: profileID).folderURL(downloads: downloadsFolder) { path in
            var dir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
        }
    }

    /// The file to save as, or nil when the user cancelled the save panel. A name with folders, an extension's
    /// chrome.downloads.download filename (#1982), is saved in them below the download folder, made as needed; the save
    /// panel gets its file's name. `saveAs`, a download the page's menu asked a place for (Save Image As…), opens the
    /// panel whatever the profile says (#2321).
    static func destination(profilePath: String?, suggestedName: String, saveAs: Bool = false, replaceExisting: Bool = false,
                            completion: @escaping @MainActor (URL?) -> Void) {
        let id = profileID(profilePath: profilePath)
        let folder = folder(profileID: id)
        guard location(profileID: id).asksWhereToSave(saveAs: saveAs) else {
            if holdsAnswers { held.append { _ in completion(nil) }; return }
            let file = DownloadFileName.unique(relative: suggestedName, in: folder) { FileManager.default.fileExists(atPath: $0) }
            let dir = file.deletingLastPathComponent()
            if dir.standardizedFileURL != folder.standardizedFileURL {
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                } catch {
                    CraLog.note("download folders couldn't be made: \(error.localizedDescription)")
                    prepare(DownloadFileName.unique(DownloadFileName.relativeParts(suggestedName).name, in: folder) {
                        FileManager.default.fileExists(atPath: $0)
                    }, replacing: false, completion: completion)
                    return
                }
            }
            prepare(file, replacing: false, completion: completion)
            return
        }
        // Chrome and Arc open the panel where the last download was saved (#1091).
        let start = location(profileID: id).savePanelFolder(downloads: downloadsFolder) { path in
            var dir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
        }
        let answer: @MainActor (URL?) -> Void = { file in
            if let file { store?.settings.rememberSave(file, profileID: id) }
            prepare(file, replacing: replaceExisting, completion: completion)
        }
        if holdsAnswers {
            CraLog.note("download save panel held: opens in \(start.path)")
            held.append(answer)
            return
        }
        asks.append { done in
            let panel = NSSavePanel()
            panel.directoryURL = start
            panel.nameFieldStringValue = DownloadFileName.sanitized(DownloadFileName.relativeParts(suggestedName).name)
            panel.canCreateDirectories = true
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                MainActor.assumeIsolated {
                    answer(response == .OK ? panel.url : nil)
                    // The sheet is still attached while its handler runs: the next one next turn.
                    DispatchQueue.main.async { done() }
                }
            }
            if let window = sheetWindow() {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }
        if asks.count == 1 { asks[0](next) }
    }

    /// Both engines reserve before their destination callback can start writing. WebKit also
    /// needs the approved existing file removed; Chromium handles that replacement itself.
    static func prepare(_ destination: URL?, replacing: Bool, service: TidyDownloadsService? = nil, completion: @escaping @MainActor (URL?) -> Void) {
        guard let destination else { completion(nil); return }
        let preparation = (service ?? .shared).prepareDestination(destination.path, replacing: replacing)
        Task { @MainActor in completion(await preparation.value ? destination : nil) }
    }

    /// The window the save panel is a sheet on (SavePanelHost), or nil for a panel of its own. On the window the download
    /// came from: a page's Chrome-style window is a child of it. Cra in the background has no key or main window, as
    /// after a click in a Little Window, a panel that doesn't bring Cra forward: then its own front to back. A window
    /// full screen on another Space is passed over: a sheet on it brought that Space forward over the Little Window the
    /// download started in (#1459).
    static func sheetWindow() -> NSWindow? {
        var seen = Set<ObjectIdentifier>()
        let asked: [NSWindow] = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }
            // Front to back, panels too: orderedWindows leaves panels out, and a Little Window is one.
            + NSApp.windows.filter { $0.isVisible && $0.parent == nil && $0.canBecomeMain }.sorted { $0.orderedIndex < $1.orderedIndex }
        let windows = asked
            .map { (w: NSWindow) -> NSWindow in
                var root = w
                while let parent = root.parent { root = parent }
                return root
            }
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
        let candidates = windows.map {
            SavePanelHost.Candidate(visible: $0.isVisible, onActiveSpace: $0.isOnActiveSpace, hasSheet: $0.attachedSheet != nil)
        }
        guard case let .sheet(on: i) = SavePanelHost.pick(candidates) else { return nil }
        return windows[i]
    }

    /// Save panels one at a time: a second download asks once the first panel has closed.
    private static var asks: [(@escaping @MainActor () -> Void) -> Void] = []

    private static func next() {
        asks.removeFirst()
        if let ask = asks.first { ask(next) }
    }
}
