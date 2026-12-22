import AppKit
import CraEngine

/// What a window hands the page commands that both kinds of window run (#333): the page in front
/// (a browser window's open tab, or a Little Window's or Peek's own page), the window that holds it
/// and that window's toast.
@MainActor
protocol PageCommandHost: AnyObject {
    var commandBrowser: CraBrowser? { get }
    /// The page's address and title; nil when the window shows no page.
    var commandPage: (url: String, title: String)? { get }
    var commandWindow: NSWindow? { get }
    /// Where the page sits on screen: Share's list hangs from its top centre.
    var commandPageScreenRect: NSRect? { get }
    /// The page's colour as its toolbar takes it (a CSS hex), for Capture in Portrait Mode's Use Website Color.
    var commandPageColor: String? { get }
    func showCommandToast(_ text: String, action: ShinyToast.Action?)
}

/// Share…, Copy URL as Quote, Save Page As, the two page captures and Jump to Selection, on the
/// page of the window in front. A Little Window in front runs them on its own page, not on the tab
/// of the browser window behind it (#333).
@MainActor
enum PageCommands {
    /// File ▸ Share…'s list, kept while it is open.
    private static var sharePicker: NSSharingServicePicker?

    /// File ▸ Share… (GitHub #279): the system's whole share list for the page in front (Arc's has
    /// Add to Reading List, AirDrop, Mail, Notes, Copy, Edit Extensions…), hanging from the top
    /// centre of the page as Arc 1.172.1 shows it.
    static func share(_ host: PageCommandHost) {
        guard let url = host.commandPage.flatMap({ SerializedURL.parse($0.url) }),
              let window = host.commandWindow, let content = window.contentView else { return }
        let page = host.commandPageScreenRect.map { content.convert(window.convertFromScreen($0), from: nil) } ?? content.bounds
        let top = content.isFlipped ? page.minY : page.maxY
        let anchor = NSRect(x: page.midX - 1, y: content.isFlipped ? top : top - 1, width: 2, height: 1)
        let picker = NSSharingServicePicker(items: [url])
        sharePicker = picker
        picker.show(relativeTo: anchor, of: content, preferredEdge: content.isFlipped ? .maxY : .minY)
    }

    /// Arc's Edit ▸ Copy URL as Quote (⌃⇧⌘C): the page's selection in quotes with a link that
    /// scrolls to it (CleanURL.quote; Arc's own link goes through arc.net).
    static func copyURLAsQuote(_ host: PageCommandHost) {
        guard let b = host.commandBrowser, let url = host.commandPage?.url else { return }
        b.sendDevToolsMethod("Runtime.evaluate", params: #"{"expression":"getSelection().toString()","returnByValue":true}"#) { [weak host] result, _ in
            MainActor.assumeIsolated {
                let value = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let text = (value?["result"] as? [String: Any])?["value"] as? String ?? ""
                guard let quote = CleanURL.quote(text, url: url) else { host?.showCommandToast(L10n.tr("Select Text to Copy as a Quote"), action: nil); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(quote, forType: .string)
                host?.showCommandToast(L10n.tr("Copied URL as Quote"), action: nil)
            }
        }
    }

    /// Arc's File ▸ Save Page As (⇧⌘S): Chrome's two formats, a single-file web archive or the
    /// page's HTML. A PDF is saved as itself, downloaded from its address, as Arc does (GitHub #1699).
    static func savePageAs(_ host: PageCommandHost) {
        guard let b = host.commandBrowser, host.commandPage != nil else { return }
        b.sendDevToolsMethod(SavePageAs.probe.method, params: SavePageAs.probe.params) { [weak host, weak b] result, _ in
            MainActor.assumeIsolated {
                guard let host, let b else { return }
                let type = SavePageAs.contentType(fromProbeReply: result)
                switch SavePageAs.action(contentType: type) {
                case .downloadDocument:
                    CraLog.note("save page as: \(type ?? "?") downloads itself")
                    b.sendDevToolsMethod(SavePageAs.download.method, params: SavePageAs.download.params) { _, error in
                        guard let error else { return }
                        NSLog("Cra: save PDF failed: %@", error)
                        MainActor.assumeIsolated { host.showCommandToast(L10n.tr("Couldn’t Save the Page"), action: nil) }
                    }
                case .chooseFormat:
                    chooseFormatAndSave(host, b)
                }
            }
        }
    }

    private static func chooseFormatAndSave(_ host: PageCommandHost, _ b: CraBrowser) {
        guard let window = host.commandWindow, let page = host.commandPage else { return }
        SavePageFormat.choose(title: page.title, over: window) { [weak host] selected, dest in
            let request = selected.request
            b.sendDevToolsMethod(request.method, params: request.params) { result, error in
                MainActor.assumeIsolated {
                    let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    let text = selected == .singleFile ? o?["data"] as? String : (o?["result"] as? [String: Any])?["value"] as? String
                    guard let text, (try? Data(text.utf8).write(to: dest, options: .atomic)) != nil else {
                        NSLog("Cra: save page failed: %@", error ?? "no data")
                        host?.showCommandToast(L10n.tr("Couldn’t Save the Page"), action: nil)
                        return
                    }
                    host?.showCommandToast(L10n.tr("Page Saved"), action: nil)
                }
            }
        }
    }

    /// Arc's "Capture the full page": the whole document, beyond the viewport, as a PNG.
    static func captureFullPage(_ host: PageCommandHost) {
        guard let b = host.commandBrowser else { return }
        host.showCommandToast(L10n.tr("Capture in Progress"), action: nil)
        // Both completions come on the main queue.
        b.sendDevToolsMethod("Page.getLayoutMetrics", params: "{}") { [weak host] result, error in
            guard let result, let m = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
                  let size = (m["cssContentSize"] ?? m["contentSize"]) as? [String: Any],
                  let w = size["width"] as? Double, let h = size["height"] as? Double else {
                MainActor.assumeIsolated { host.map { finishCapture($0, nil, error: error) } }
                return
            }
            let params = #"{"format":"png","captureBeyondViewport":true,"clip":{"x":0,"y":0,"width":\#(w),"height":\#(min(h, 16384)),"scale":1}}"#
            b.captureScreenshot(params: params) { shot, error in
                MainActor.assumeIsolated { host.map { finishCapture($0, shot, error: error) } }
            }
        }
    }

    /// Arc's Capture in Portrait Mode (GitHub #1295): the visible page, as laid out in the window, in Arc's popover
    /// (PortraitCapturePopover), hung off the page's left edge as Arc 1.176.1 does from File ▸ Capture in Portrait
    /// Mode, or under `anchor` (a button). Its button copies the framed image with the shutter sound and the toast.
    /// Set by the developer bar's Capture Window button just before it asks for the capture, so the popover hangs
    /// under that button as Arc's does; File ▸ Capture in Portrait Mode leaves it nil (the page's left edge).
    static var nextPortraitAnchor: (view: NSView, rect: NSRect, edge: NSRectEdge)?

    static func capturePortrait(_ host: PageCommandHost, anchor: (view: NSView, rect: NSRect, edge: NSRectEdge)? = nil) {
        let anchor = anchor ?? nextPortraitAnchor
        nextPortraitAnchor = nil
        guard let b = host.commandBrowser, let window = host.commandWindow, let content = window.contentView else { return }
        if PortraitCapturePopover.shared.isShown { PortraitCapturePopover.shared.close(); return }
        let deadline = PortraitCapturePopover.shared.deadline(for: anchor?.view)
        let siteColor = PortraitCapture.parseColor(host.commandPageColor)
        b.captureScreenshot(params: #"{"format":"png","optimizeForSpeed":true}"#) { [weak host, weak window] shot, error in
            Task { @MainActor [weak host, weak window] in
                if let deadline, PortraitCapturePopover.shared.deadline(for: anchor?.view) != deadline { return }
                guard let host, let window, window.isVisible else { return }
                guard let shot, let o = try? JSONSerialization.jsonObject(with: Data(shot.utf8)) as? [String: Any],
                      let b64 = o["data"] as? String, let png = Data(base64Encoded: b64), let page = NSImage(data: png),
                      page.size.width > 0, page.size.height > 0 else {
                    NSLog("Cra: portrait capture failed: %@", error ?? "no data")
                    host.showCommandToast(L10n.tr("Capture Failed"), action: nil)
                    return
                }
                let pageRect = host.commandPageScreenRect.map { content.convert(window.convertFromScreen($0), from: nil) } ?? content.bounds
                let place = anchor.flatMap { $0.view.window === window ? $0 : nil } ?? (content, pageRect, .minX)
                let source = PortraitCapturePopover.Source(page: page, siteColor: siteColor, wallpaperURL: desktopPicture(for: window))
                if let deadline {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    guard PortraitCapturePopover.shared.deadline(for: anchor?.view) == deadline,
                          anchor?.view.window === window, PortraitCapturePopover.takesHover(window), host.commandBrowser === b else { return }
                }
                PortraitCapturePopover.shared.show(relativeTo: place.rect, of: place.view, edge: place.edge, source: source) { [weak host] png, size in
                    guard let host else { return }
                    CraLog.note("portrait capture copied \(Int(size.width))x\(Int(size.height))")
                    deliverCapture(host, png)
                }
            }
        }
    }

    /// The window's screen's desktop picture, for Use Desktop Wallpaper; nil when macOS gives none it can draw.
    private static func desktopPicture(for window: NSWindow) -> URL? {
        guard let screen = window.screen ?? NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
              let image = NSImage(contentsOf: url), image.size.width > 0 else { return nil }
        return url
    }

    /// Arc's (and Chrome's) Edit ▸ Find ▸ Jump to Selection (⌘J): the page scrolls its selection into view.
    static func jumpToSelection(_ browser: CraBrowser?) {
        browser?.executeJavaScript("(()=>{const s=getSelection();if(!s.rangeCount)return;const n=s.getRangeAt(0).startContainer;"
            + "(n.nodeType===1?n:n.parentElement)?.scrollIntoView({block:'center'});})()")
    }

    /// As Arc does with a capture: the image goes on the clipboard with the shutter sound, and
    /// the toast's Save puts it in a file. Finder stays where it is (GitHub #90).
    private static func finishCapture(_ host: PageCommandHost, _ shot: String?, error: String?) {
        guard let shot, let o = try? JSONSerialization.jsonObject(with: Data(shot.utf8)) as? [String: Any],
              let b64 = o["data"] as? String, let png = Data(base64Encoded: b64), NSImage(data: png) != nil else {
            NSLog("Cra: capture failed: %@", error ?? "no data")
            host.showCommandToast(L10n.tr("Capture Failed"), action: nil)
            return
        }
        deliverCapture(host, png)
    }

    /// The clipboard, the shutter and the toast with Save, for every page capture.
    private static func deliverCapture(_ host: PageCommandHost, _ png: Data) {
        copyCapture(png)
        CaptureSound.play()
        host.showCommandToast(L10n.tr("Screenshot Copied to Clipboard"), action: ShinyToast.Action(title: L10n.tr("Save")) { [weak host] in
            guard let host, let window = host.commandWindow else { return }
            saveCapture(png, over: window, host: host)
        })
    }

    static func copyCapture(_ png: Data) {
        // The test copy's own board with CRA_TEST_PASTEBOARD, so a scenario never overwrites what the user copied.
        let pasteboard = AppDelegate.pasteboard
        pasteboard.declareTypes([.png, .tiff], owner: nil)
        pasteboard.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }
    }

    /// The toast's Save: Arc's "Save Capture Image" panel, in Downloads.
    static func saveCapture(_ png: Data, over window: NSWindow, host: PageCommandHost, done: @escaping () -> Void = {}) {
        let panel = NSSavePanel()
        panel.title = L10n.tr("Save Capture Image")
        panel.nameFieldStringValue = captureFileName()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = DownloadsFolder.current
        panel.beginSheetModal(for: window) { [weak host] response in
            defer { done() }
            guard response == .OK, let url = panel.url else { return }
            do {
                try png.write(to: url)
            } catch {
                NSLog("Cra: saving a capture failed: %@", error.localizedDescription)
                host?.showCommandToast(L10n.tr("Failed to Save Capture"), action: nil)
            }
        }
    }

    static func captureFileName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Cra Capture \(f.string(from: Date())).png"
    }
}

/// Save Page As's Format pop-up (Chrome's "Web Page, Single File" and "Web Page, HTML Only");
/// switching it swaps the name's extension.
@MainActor
private final class SavePageFormat: NSObject {
    let view: NSView
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private weak var panel: NSSavePanel?
    var selected: PageExportFormat { popup.indexOfSelectedItem == 0 ? .singleFile : .htmlOnly }

    static func choose(title: String, over window: NSWindow, completion: @escaping (PageExportFormat, URL) -> Void) {
        // A scenario supplies the sheet's answer inside its own data folder.
        let env = ProcessInfo.processInfo.environment
        if env["CRA_TEST_SAVE_PAGE_HTML"] == "1", env["CRA_DATA_DIR"]?.isEmpty == false {
            completion(.htmlOnly, AppPaths.file("saved-page.html"))
            return
        }
        let panel = NSSavePanel()
        let format = SavePageFormat(panel: panel)
        panel.accessoryView = format.view
        let base = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = (base.isEmpty ? L10n.tr("Page") : base) + ".mhtml"
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let dest = panel.url else { return }
            completion(format.selected, dest)
        }
    }

    init(panel: NSSavePanel) {
        self.panel = panel
        let label = NSTextField(labelWithString: L10n.tr("Format:"))
        popup.addItems(withTitles: [L10n.tr("Web Page, Single File"), L10n.tr("Web Page, HTML Only")])
        let row = NSStackView(views: [label, popup])
        row.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        view = row
        super.init()
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc private func changed() {
        guard let panel else { return }
        let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = name + (selected == .singleFile ? ".mhtml" : ".html")
    }
}

extension MainWindowController: PageCommandHost {
    var commandBrowser: CraBrowser? { currentBrowser }
    var commandPage: (url: String, title: String)? {
        guard let item = selectedTabID.flatMap({ store.item($0) }), let tab = item.tab else { return nil }
        return (tab.url, item.displayTitle)
    }
    var commandWindow: NSWindow? { window }
    var commandPageScreenRect: NSRect? { browsers.visibleRuntime.flatMap(pageScreenRect) }
    var commandPageColor: String? { browsers.visibleRuntime?.themeColor }
    func showCommandToast(_ text: String, action: ShinyToast.Action?) { showToast(text, action: action) }
}

extension LittleWindowController: PageCommandHost {
    var commandBrowser: CraBrowser? { browser }
    var commandPage: (url: String, title: String)? {
        hasPage ? (currentURL, browser?.currentTitle ?? state.title) : nil
    }
    var commandWindow: NSWindow? { window }
    var commandPageScreenRect: NSRect? {
        guard let view = browser?.containerView, let w = view.window, w === window, !view.isHiddenOrHasHiddenAncestor else { return nil }
        return w.convertToScreen(view.convert(view.bounds, to: nil))
    }
    var commandPageColor: String? { state.themeColor }
    func showCommandToast(_ text: String, action: ShinyToast.Action?) { showToast(text, action: action) }
}

/// Messages' compose window for a capture (#2154): shown over the capture's window, and `done` once it has gone, sent or
/// not, so the capture it came from takes the keys back.
@MainActor
final class CaptureShare: NSObject, NSSharingServiceDelegate {
    private static var live: Set<CaptureShare> = []
    private let window: NSWindow?
    private let done: () -> Void

    private init(window: NSWindow?, done: @escaping () -> Void) {
        self.window = window
        self.done = done
    }

    static func perform(_ service: NSSharingService, items: [Any], from window: NSWindow?, done: @escaping () -> Void) {
        let share = CaptureShare(window: window, done: done)
        live.insert(share)
        service.delegate = share
        service.perform(withItems: items)
    }

    private func end() {
        guard Self.live.remove(self) != nil else { return }
        done()
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, sourceWindowForShareItems items: [Any],
                                    sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        MainActor.assumeIsolated { window }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { end() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        MainActor.assumeIsolated { end() }
    }
}
