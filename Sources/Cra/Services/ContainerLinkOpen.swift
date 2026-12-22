import AppKit
import CraCore

/// `ext+container:` links from other apps, scripts and the command line (#1716): a page in a new tab in the named tab
/// container, in the space in use when it is on Default, else in one on Default, the container made first when there is none by that name. The format is the Firefox
/// extension's (ContainerLink), so tools that sign in to several accounts of one site work with Cra as with Firefox.
/// Asked about first, as that extension asks about a link it can't check, and as a boost link is: a link could
/// otherwise put a page in the container that holds the person's sign-ins, or fill the list with containers.
@MainActor
enum ContainerLinkOpen {
    static func offer(_ link: String, over window: NSWindow?, from source: String) {
        guard let app = NSApp.delegate as? AppDelegate, let window = window ?? app.main?.window else { return }
        guard let parsed = ContainerLink.parse(link) else {
            CraLog.note("container link from \(source) refused: no name, or not an http or https page")
            AppDialog(title: L10n.tr("Cra Can’t Open This Container Link"),
                      message: L10n.tr("It needs a container name and a web page (http or https).")).present(over: window) { _ in }
            return
        }
        // One question at a time: another link while one is up gets nothing.
        guard window.attachedSheet == nil else {
            CraLog.note("container link from \(source) while a sheet is up, ignored")
            return
        }
        let store = app.store
        let existing = parsed.existing(in: store.tabContainers)
        let site = URL(string: parsed.url)?.host ?? parsed.url
        let message = existing.map { L10n.tr("Another app asked to open \(parsed.url) in the “\($0.name)” container, with its sign-ins.") }
            ?? L10n.tr("Another app asked to open \(parsed.url) in a new container named “\(parsed.name)”. Cra makes it for this page.")
        CraLog.note("container link from \(source) offers \(site) in \(existing == nil ? "new" : "existing") container")
        AppDialog(title: L10n.tr("Open \(site) in “\(existing?.name ?? parsed.name)”?"), message: message,
                  actions: [DialogAction(L10n.tr("Open")), .cancel]).present(over: window) { response in
            guard response == .alertFirstButtonReturn else {
                CraLog.note("container link: cancelled, \(store.tabContainers.count) containers")
                return
            }
            // The list may have changed while the question was up.
            let container = parsed.existing(in: store.tabContainers)
                ?? store.addContainer(name: parsed.name, color: parsed.colorForNew(among: store.tabContainers))
            // In a space on the container's profile (#2012); a new one is Default's, as Firefox's are.
            let (normal, space) = app.useContainerSpace(containerProfile: container.profileID)
            _ = store.createTab(url: parsed.url, in: space, select: true, window: normal.windowID, container: container.id)
            normal.showWindow(nil)
            CraLog.note("container link: opened \(site) in \(container.name) (\(container.color.rawValue)), \(store.tabContainers.count) containers")
            CraLog.note("container link: space \(store.space(space)?.title ?? "?") profile=\(store.profileName(store.space(space)?.profileID))")
        }
    }

    /// `Cra 'ext+container:…'` from a shell, as tools start Firefox: the link goes to this copy of Cra through macOS,
    /// as `open` hands it over, to the copy already running or to one it starts, and this process ends. Chromium never
    /// sees it as a page to open, and no second Cra starts on the same data folder. The environment comes along, so a
    /// copy started with its own CRA_DATA_DIR keeps it. Returns only when there is no link in `arguments`.
    nonisolated static func handOverFromCommandLine(_ arguments: [String]) {
        guard let link = ContainerLink.inArguments(arguments), let url = URL(string: link) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.environment = ProcessInfo.processInfo.environment
        config.activates = true
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var failure: Error?
        NSWorkspace.shared.open([url], withApplicationAt: Bundle.main.bundleURL, configuration: config) { _, error in
            failure = error
            done.signal()
        }
        _ = done.wait(timeout: .now() + 30)
        if let failure {
            FileHandle.standardError.write(Data("Cra: couldn’t hand the container link to Cra: \(failure.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }
}
