import AppKit
import CraEngine

/// The app's side of EaselHooks: links open in tabs, link cards read the page they point at, a
/// dragged sidebar tab becomes its address, captures show their site's icon and go live.
extension EaselBrowser {
    static func registerServices(_ app: AppDelegate) {
        EaselHooks.openURL = { [weak app] url in
            guard let app else { return }
            _ = app.useNormalWindow()
            _ = app.store.createTab(url: url, select: true)
        }
        EaselHooks.fetchLink = { url, done in EaselLinkFetcher.fetch(url, done: done) }
        EaselHooks.sidebarLink = { [weak app] data in
            guard let app, let drag = try? JSONDecoder().decode(SidebarDragItem.self, from: data),
                  let tab = app.store.item(drag.id)?.tab, Easel.webAddress(tab.url) != nil else { return nil }
            return (tab.url, app.store.item(drag.id)?.displayTitle ?? "")
        }
        EaselHooks.favicon = { [weak app] url in app?.favicons.image(for: url) }
        EaselHooks.live = { capture, profile in EaselLivePage(capture: capture, profilePath: profile) }
        EaselHooks.askLive = { window, done in AppDialog.easelLive().present(over: window) { done($0 == .alertFirstButtonReturn) } }
    }
}

extension EaselLivePage: EaselLive {}

/// Reads a page once for its link card, as Arc's metaFetcher does: the HTML's head for the og: tags
/// (EaselLinkMetadata), then the og:image. Nothing else is sent; the request is the same as opening
/// the address, without cookies.
enum EaselLinkFetcher {
    static let maxImageBytes = 5 * 1024 * 1024

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
                                   "Accept": "text/html,application/xhtml+xml"]
        return URLSession(configuration: c)
    }()

    static func fetch(_ url: String, done: @escaping @MainActor (EaselLinkMetadata?, Data?, Data?) -> Void) {
        guard let u = URL(string: url) else { Task { @MainActor in done(nil, nil, nil) }; return }
        session.dataTask(with: u) { data, response, _ in
            guard let data, (response as? HTTPURLResponse).map({ (200..<400).contains($0.statusCode) }) ?? false else {
                Task { @MainActor in done(nil, nil, nil) }
                return
            }
            let head = data.prefix(EaselLinkMetadata.maxBytes)
            let html = String(data: head, encoding: .utf8) ?? String(decoding: head, as: UTF8.self)
            let meta = EaselLinkMetadata.parse(html: html, url: response?.url?.absoluteString ?? url)
            // The picture and the icon, each only if it is an image of a sane size.
            let group = DispatchGroup()
            var picture: Data?, icon: Data?
            for (address, store) in [(meta.image, { (d: Data) in picture = d }), (meta.icon, { (d: Data) in icon = d })] {
                guard let address, let u = URL(string: address) else { continue }
                group.enter()
                session.dataTask(with: u) { body, response, _ in
                    let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "image/"
                    if let body, body.count <= maxImageBytes, type.hasPrefix("image/"), NSImage(data: body) != nil { store(body) }
                    group.leave()
                }.resume()
            }
            group.notify(queue: .main) { [picture, icon] in MainActor.assumeIsolated { done(meta, picture, icon) } }
        }.resume()
    }
}

extension EaselCanvasView {
    /// cra://debug?easelCaptureButton=<showLive|showScreenshot|-> (#1168): the pointer over the open easel's first
    /// capture and a click on that button of its hover bar, through the canvas's own mouseMoved and mouseDown ("-" only
    /// reads); then the bar's buttons, whether the card is live and its live pages, logged.
    func debugCaptureButton(_ name: String) {
        let sheet = sheetView
        func first() -> (Easel.Item, Easel.Capture)? {
            for item in sheet.document.items { if case .capture(let c) = item.kind { return (item, c) } }
            return nil
        }
        guard let (item, c) = first(), let window = sheet.window else { CraLog.note("easel capture bar: no capture"); return }
        if let button = Easel.CaptureBarButton(rawValue: name),
           let rect = Easel.captureBarButtonRects(c, card: item.frame).first(where: { $0.0 == button })?.1 {
            let at = sheet.convert(NSPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            if let moved = event(.mouseMoved) { sheet.mouseMoved(with: moved) }
            if let down = event(.leftMouseDown) { sheet.mouseDown(with: down) }
            if let up = event(.leftMouseUp) { sheet.mouseUp(with: up) }
        } else if name != "-" {
            CraLog.note("easel capture bar: no \(name) button"); return
        }
        guard case .capture(let now) = sheet.document.items.first(where: { $0.id == item.id })?.kind else { return }
        let buttons = Easel.captureBarButtons(now).map(\.rawValue).joined(separator: ",")
        CraLog.note("easel capture bar: buttons=\(buttons) live=\(now.live == true) dialog=\(AppDialog.presented.flatMap { $0.isShowing ? $0.title : nil } ?? "none") running=\(sheet.liveCount)")
    }

    /// cra://debug?easelLive=<s>: the first capture goes live; what it holds and the pictures it got, logged.
    func debugLive(after wait: Double) {
        guard let item = sheetView.document.items.first(where: { if case .capture = $0.kind { return true }; return false }),
              case .capture(let c) = item.kind else { CraLog.note("easel live: no capture"); return }
        let vp = c.viewport.map { "\(Int($0.width))x\(Int($0.height))" } ?? "none"
        let area = c.area.map { "\(Int($0.width))x\(Int($0.height))@\(Int($0.x)),\(Int($0.y))" } ?? "none"
        CraLog.note("easel capture: host=\(URL(string: c.url)?.host ?? "?") viewport=\(vp) area=\(area) canGoLive=\(c.canGoLive)")
        sheetView.setLive(true, for: item.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            let image = self.sheetView.liveImages[item.id]
            CraLog.note("easel live: frames=\(self.sheetView.liveFrameCount) image=\(image.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "none")")
        }
    }

    /// cra://debug?easelCanvas=<x>,<y> (or "-" to stay): the view scrolled a view at a time, as a scroll
    /// does, until the canvas point x,y is its top left or the canvas ends; then the zoom, the view, the canvas and whether
    /// a whole view's room lies past the view down and to the right (#580, #2308), logged.
    func debugCanvas(_ target: String) {
        let sheet = sheetView
        guard let scroll = sheet.enclosingScrollView else { CraLog.note("easel canvas: none"); return }
        let parts = target.split(separator: ",").compactMap { Double($0) }.filter(\.isFinite)
        if parts.count == 2 {
            for _ in 0..<1000 {
                let v = sheet.visibleRect
                let dx = max(-v.width, min(v.width, parts[0] - v.minX)), dy = max(-v.height, min(v.height, parts[1] - v.minY))
                if abs(dx) < 0.5, abs(dy) < 0.5 { break }
                let o = sheet.bounds.origin
                // `scroll(to:)` goes past the canvas's edge, where a trackpad's scroll stops: stop there too.
                var to = scroll.contentView.bounds
                to.origin = NSPoint(x: v.minX + dx - o.x, y: v.minY + dy - o.y)
                to = scroll.contentView.constrainBoundsRect(to)
                scroll.contentView.scroll(to: to.origin)
                scroll.reflectScrolledClipView(scroll.contentView)
                if sheet.visibleRect.origin == v.origin { break }
            }
        }
        let v = scroll.documentVisibleRect, e = sheet.bounds
        let room = e.maxX >= v.maxX + v.width - 0.5 && e.maxY >= v.maxY + v.height - 0.5
        func r(_ r: NSRect) -> String { [r.minX, r.minY, r.width, r.height].map { String(Int($0.rounded())) }.joined(separator: ",") }
        CraLog.note("easel canvas: zoom=\(String(format: "%.2f", scroll.magnification)) view=\(r(v)) extent=\(r(e)) room=\(room ? "yes" : "no")")
    }

    /// cra://debug?easelPinch=<step>,<step>…: a trackpad pinch where the mouse is, each step AppKit's share of
    /// the zoom (-0.1 is a tenth smaller), then the zoom and how far the page's middle is from the view's, in
    /// points on screen, logged once the pinch has settled (#2307).
    func debugPinch(_ steps: String) {
        let sheet = sheetView
        guard let scroll = sheet.enclosingScrollView else { CraLog.note("easel pinch: none"); return }
        /// A gesture event of the zoom kind (110 = 8): 113 is the step, 132 the phase (1 began, 2 changed, 4 ended).
        func pinch(_ step: Double, phase: Int64) {
            guard let event = CGEvent(source: nil), let type = CGEventType(rawValue: 29), let kind = CGEventField(rawValue: 110),
                  let zoom = CGEventField(rawValue: 113), let stage = CGEventField(rawValue: 132) else { return }
            event.type = type
            event.setIntegerValueField(kind, value: 8)
            event.setDoubleValueField(zoom, value: step)
            event.setIntegerValueField(stage, value: phase)
            if let e = NSEvent(cgEvent: event), e.type == .magnify { scroll.magnify(with: e) }
        }
        pinch(0, phase: 1)
        for step in steps.split(separator: ",").compactMap({ Double($0) }) { pinch(step, phase: 2) }
        pinch(0, phase: 4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard let home = sheet.home else { return }
            let off = (home.midX - sheet.visibleRect.midX) * scroll.magnification
            CraLog.note("easel pinch: zoom=\(String(format: "%.2f", scroll.magnification)) off=\(abs(Int(off.rounded())))")
        }
    }

    /// cra://debug?easelPick=<n>: what a picked item shows: the colour picker and its colour, and the menu's rows.
    func debugPick(_ n: Int) {
        guard let item = sheetView.pick(index: n) else { CraLog.note("easel pick: none"); return }
        let picker = sheetView.colorPicker
        let rows = sheetView.objectMenu(for: item).items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: "|")
        CraLog.note("easel pick: picker=\(picker.isHidden ? "hidden" : "shown") color=\(picker.current?.rawValue ?? "none") menu=\(rows)")
    }

    /// cra://debug?easelTool=<key>&hover=<tool>: a key pressed on the canvas ("esc" for Escape, "-"
    /// for none) and the pointer put over a toolbar button ("duplicate", "none"); what the toolbar
    /// shows then, logged.
    func debugTool(key: String, hover: String?) {
        if key != "-", !key.isEmpty {
            let escape = key == "esc"
            let characters = escape ? "\u{1B}" : key
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: escape ? 53 : 0) {
                sheetView.keyDown(with: event)
            }
        }
        if let hover {
            let item: EaselToolbarLayout.Item? = hover == "duplicate" ? .duplicate : Easel.Tool(rawValue: hover).map { .tool($0) }
            let rect = item.map(EaselToolbarLayout.rect(of:))
            toolbarView.hover(at: rect.map { NSPoint(x: $0.midX, y: $0.midY) })
        }
        CraLog.note("easel toolbar: \(toolbarView.debugLine)")
    }

    /// cra://debug?easelLink=<url>: a link card, as if pasted; what it read, logged once filled in.
    func debugLink(_ url: String) {
        sheetView.addLink(url, title: nil, at: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, case .link(let l)? = self.sheetView.document.items.last?.kind else { CraLog.note("easel link: none"); return }
            CraLog.note("easel link: host=\(l.host) title=\(l.title ?? "none") summary=\(l.summary == nil ? "no" : "yes") picture=\(l.image == nil ? "no" : "yes")")
        }
    }
}
