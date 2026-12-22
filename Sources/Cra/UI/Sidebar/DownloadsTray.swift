import AppKit
import UniformTypeIdentifiers

/// Arc's downloads list: hovering the Library button lists the recent downloads over the
/// bottom of the sidebar, newest at the bottom, and the tab list behind them fades out.
/// Measured on Arc 1.170 (window captures at 60 fps, 27 Oct 2026): rows 56 pt apart, a
/// 40 pt thumbnail with 6 pt corners 8 pt in, the name at x 61 (14 pt, white 82 %) and
/// "54 seconds ago" under it (12 pt, white 50 %); the last row ends 2 pt below the list
/// area. The tab list is hidden from 3 pt above the first row and fades back in over the
/// 170 pt above that. When it opens and closes and how its rows move is CraCore's DownloadsTrayMotion (#1747).
enum DownloadsTrayMetrics {
    static let rowPitch: CGFloat = 56
    static let thumbnail: CGFloat = 40
    static let fade: CGFloat = 170
    static func listHeight(rows: Int) -> CGFloat { rows == 0 ? 0 : CGFloat(rows) * rowPitch - (rowPitch - thumbnail) }
}

extension SidebarUIState {
    func downloadsHoverChanged() {
        // The Downloads folder's files, read the first time the list may show, never at launch (#757, #1747).
        if libraryHovered && !downloadsListOpen { DownloadsFolderWatcher.shared.wanted() }
        downloadsListWork?.cancel()
        let open = (libraryHovered || downloadsListHovered) && !DownloadHistory.shared.recent(incognito: isIncognito).isEmpty
        guard open != downloadsListOpen else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.downloadsListOpen = open } }
        downloadsListWork = work
        let delay = open ? DownloadsTrayMotion.openDelay(binShown: recentDownload != nil) : DownloadsTrayMotion.closeDelay(pointerInDock: pointerInDock)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The bar with the Library button, the spaces and the +.
    private var pointerInDock: Bool {
        guard let dock = libraryAnchor?.superview, let window = dock.window else { return false }
        return dock.bounds.contains(dock.convert(PointerHover.pointer(window), from: nil))
    }

    /// Out of the bar, the list has no time left to wait for the pointer (#1747).
    func downloadsPointerLeftDock() {
        guard downloadsListOpen, !libraryHovered, !downloadsListHovered else { return }
        downloadsHoverChanged()
    }
}

/// The list itself, pinned to the bottom of the tab list's area.
@MainActor
final class DownloadsTrayView: NSView {
    private let ui: SidebarUIState
    // Every change: the rows' hover and pressed fills are the space's (#896), not only light or dark.
    var colors = SidebarColors() { didSet { if colors != oldValue { for r in rows { r.colors = colors } } } }
    private var rows: [DownloadsTrayRowView] = []
    private var shownOpen = false
    private var ticker: Timer?
    private var folderObserver: NSObjectProtocol?
    /// How far the view reaches below the rows, down to the Library button's top: while the list is
    /// open, a pointer crossing the player or the banner on its way up keeps it open (#575). It
    /// takes no clicks there; they go to what is under it.
    var reach: CGFloat = 0 { didSet { if reach != oldValue { needsLayout = true } } }
    /// The rows' part of the view.
    private var listRect: NSRect { NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - reach)) }

    init(ui: SidebarUIState) {
        self.ui = ui
        super.init(frame: .zero)
        wantsLayer = true
        ui.downloadsTray = self
        observe()
        // The folder's first read lands after the hover began: with the pointer still there, the list opens now.
        folderObserver = NotificationCenter.default.addObserver(forName: DownloadsFolderWatcher.changed, object: nil, queue: .main) { [weak self] _ in
            // Only then: the list may also be open with no pointer on it, and stays as it is.
            MainActor.assumeIsolated {
                guard let ui = self?.ui, ui.libraryHovered || ui.downloadsListHovered else { return }
                ui.downloadsHoverChanged()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        ticker?.invalidate()
        if let folderObserver { NotificationCenter.default.removeObserver(folderObserver) }
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncTicker()
        if ticker != nil { refreshAges() }
    }

    private func observe() {
        let (entries, open, _) = withObservationTracking {
            (DownloadHistory.shared.recent(incognito: ui.isIncognito), ui.downloadsListOpen, DownloadHistory.shared.thumbnails.count)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        while rows.count < entries.count {
            let r = DownloadsTrayRowView()
            r.colors = colors
            r.alphaValue = shownOpen ? 1 : 0
            r.listOpen = shownOpen
            rows.append(r)
            addSubview(r)
        }
        while rows.count > entries.count { rows.removeLast().removeFromSuperview() }
        for (r, e) in zip(rows, entries) { r.show(e) }
        if open != shownOpen { animate(open: open) }
        syncTicker()
        needsLayout = true
    }

    private func syncTicker() {
        guard shownOpen, window != nil, rows.contains(where: \.showsAge) else {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAges() }
        }
    }

    private func refreshAges() {
        let now = Date()
        for r in rows where r.showsAge { r.refreshAge(now: now) }
    }

    /// Opening, the rows fan out of a stack over the Library button; closing, they fall back and fade, the bottom one
    /// first (DownloadsTrayMotion, #1747). The download standing on the button moves between there and its row.
    private func animate(open: Bool) {
        shownOpen = open
        for r in rows { r.listOpen = open }
        let still = ReduceMotion.isOn
        for (i, r) in rows.enumerated() {
            guard let layer = r.layer else { continue }
            let fromBottom = rows.count - 1 - i
            let button = still ? nil : buttonOffset(of: r, opening: open)
            let away = button?.offset ?? CGSize(width: 0, height: still ? 0 : open ? DownloadsTrayMotion.openOffset(row: fromBottom) : DownloadsTrayMotion.closeOffset)
            // Turned back halfway, it goes on from where it is.
            let moving = layer.animation(forKey: "openCloseY") != nil ? layer.presentation() : nil
            let now = moving.map { CGSize(width: ($0.value(forKeyPath: "sublayerTransform.translation.x") as? CGFloat) ?? 0,
                                          height: ($0.value(forKeyPath: "sublayerTransform.translation.y") as? CGFloat) ?? 0) }
            let shown = moving?.opacity ?? (open ? 0 : 1)
            let from = now ?? (open ? away : .zero), to = open ? CGSize.zero : away
            let start = layer.convertTime(CACurrentMediaTime(), from: nil) + (open ? 0 : DownloadsTrayMotion.closeDelay(row: fromBottom))
            func ease(_ keyPath: String, _ a: Any, _ b: Any) -> CABasicAnimation {
                let move: CABasicAnimation
                if open {
                    let spring = CASpringAnimation(keyPath: keyPath)
                    let w = DownloadsTrayMotion.openOmega
                    (spring.mass, spring.stiffness, spring.damping) = (1, w * w, 2 * w)
                    spring.duration = DownloadsTrayMotion.openDuration
                    move = spring
                } else {
                    move = CABasicAnimation(keyPath: keyPath)
                    move.duration = DownloadsTrayMotion.closeDuration
                    move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                }
                (move.fromValue, move.toValue) = (a, b)
                move.beginTime = start
                move.fillMode = .backwards
                return move
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            r.alphaValue = open ? 1 : 0
            layer.sublayerTransform = CATransform3DIdentity
            layer.add(ease("sublayerTransform.translation.x", from.width, to.width), forKey: "openCloseX")
            layer.add(ease("sublayerTransform.translation.y", from.height, to.height), forKey: "openCloseY")
            // The one from the button never fades: its picture is the button's, and only its words come and go.
            layer.add(ease("opacity", button == nil ? shown : 1, button == nil ? (open ? 1 : 0) : 1), forKey: "openCloseFade")
            r.wordsFade(button == nil ? nil : ease("opacity", open ? 0 : 1, open ? 1 : 0))
            r.pictureGrows(button.map { ease("transform", NSValue(caTransform3D: r.pictureScale(open ? $0.scale : 1)),
                                             NSValue(caTransform3D: r.pictureScale(open ? 1 : $0.scale))) })
            CATransaction.commit()
        }
    }

    /// Where the Library button's file or badge stands from this row's picture, when it is this row's download and moves
    /// with the list: into it as the list opens, back out only while it still runs.
    private func buttonOffset(of row: DownloadsTrayRowView, opening: Bool) -> (offset: CGSize, scale: CGFloat)? {
        guard let recent = ui.recentDownload, row.shows(recent), opening || DownloadsTrayMotion.returnsToButton(running: row.isRunning),
              let button = ui.libraryAnchor as? LibraryButtonView, button.window != nil, button.window === window else { return nil }
        let bin = row.convert(NSPoint(x: button.binFrame.midX, y: button.binFrame.midY), from: button), picture = row.pictureCentre
        return (CGSize(width: bin.x - picture.x, height: bin.y - picture.y),
                row.isRunning ? DownloadBin.badgeSize / DownloadBin.rowBadgeSize : button.binFrame.width / DownloadsTrayMetrics.thumbnail)
    }

    override func layout() {
        super.layout()
        // VStack spacing 16 between 40 pt rows, 2 pt lower than the area (.offset(y: 2)). Each row's
        // view is its hover card, 4 pt past the thumbnail above and below (#896).
        let pad = DownloadsTrayRow.pad
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 0, y: 2 + CGFloat(i) * DownloadsTrayMetrics.rowPitch - pad, width: bounds.width,
                             height: DownloadsTrayRow.height(thumbnail: DownloadsTrayMetrics.thumbnail))
        }
    }

    // MARK: Pointer

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard shownOpen, let superview, listRect.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { setHovered(holds(convert(event.locationInWindow, from: nil))) }
    override func mouseMoved(with event: NSEvent) { setHovered(holds(convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    /// Whether the pointer at `p` (in this view) keeps the list open: only an open list holds one.
    private func holds(_ p: NSPoint) -> Bool {
        ui.downloadsListOpen && DownloadsTrayHover.holds(p, list: listRect, buttonTop: bounds.height, open: true)
    }

    /// For `cra://debug?pointerOn=…&under=downloads` (#770): the middle of the open list's first download, in the window.
    var debugFirstRowInWindow: NSPoint? {
        guard shownOpen, !isHidden, let r = rows.first(where: { !$0.isHidden }) else { return nil }
        return r.convert(NSPoint(x: r.bounds.midX, y: r.bounds.midY), to: nil)
    }

    /// For `cra://debug?downloadsTray`: where the list's hover reaches while it is open, and what a press
    /// on the way up from the Library button lands on, as the window's hit test finds it (#575).
    var hoverReadout: String {
        guard let window, let root = window.contentView?.superview, !isHidden, reach > 0 else { return "rows only" }
        let mid = NSPoint(x: bounds.midX, y: listRect.maxY + reach / 2)
        let atButton = NSPoint(x: bounds.midX, y: bounds.height - 1)
        let inWindow = convert(mid, to: nil)
        let hit = root.hitTest(root.superview?.convert(inWindow, from: nil) ?? inWindow)
        let holdsMid = DownloadsTrayHover.holds(mid, list: listRect, buttonTop: bounds.height, open: true)
        let holdsButton = DownloadsTrayHover.holds(atButton, list: listRect, buttonTop: bounds.height, open: true)
        return "reach=\(Int(reach.rounded())) holds=\(holdsMid && holdsButton) press=\(hit === self || hit?.isDescendant(of: self) == true ? "the list" : hit.map { String(describing: type(of: $0)) } ?? "nothing")"
    }

    /// For `cra://debug?downloadsTray=…&running=1|cancel` (#1747): the first running, cancelled or failed row's picture
    /// and ✕; `cancel` first clicks its ✕.
    func debugLiveRow(_ action: String) -> String {
        guard let r = rows.first(where: \.isLive) else { return "live row=none" }
        let pressed = action == "cancel" ? (r.debugPressCancel() ? " pressed" : " no cancel") : ""
        return "live row:\(pressed) \(r.pictureReadout)"
    }

    /// For `cra://debug?downloadsTray=…&drag=<png path>` (#1747): the first finished row's drag image, written out, and
    /// its size against the row's card.
    func debugDragImage(to path: String) -> String {
        guard let r = rows.first(where: { !$0.isLive }), let image = r.dragImage() else { return "drag=none" }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
        return String(format: "drag=row %.0fx%.0f", Double(image.size.width), Double(image.size.height))
    }

    /// For `cra://debug?downloadsTray=…&row=hover|press|release|leave` (#896): the first row as AppKit
    /// would leave it after that pointer event, and its fill.
    func debugFirstRow(_ action: String?) -> String {
        guard let r = rows.first else { return "row=none" }
        switch action {
        case "hover": r.debugPointer(hovered: true, pressed: false)
        case "press": r.debugPointer(hovered: true, pressed: true)
        case "release": r.debugPointer(hovered: true, pressed: false)
        case "leave": r.debugPointer(hovered: false, pressed: false)
        default: break
        }
        return "row=\(r.fillReadout)"
    }

    private func setHovered(_ h: Bool) {
        guard ui.downloadsListHovered != h else { return }
        ui.downloadsListHovered = h
        ui.downloadsHoverChanged()
    }
}

extension CALayer {
    /// A scale about the layer's middle wherever its anchor point is (AppKit puts a view's layer's in its corner).
    func scaledAboutCentre(_ scale: CGFloat) -> CATransform3D {
        let x = bounds.width * (0.5 - anchorPoint.x), y = bounds.height * (0.5 - anchorPoint.y)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
    }
}

/// Also the Little Window's download card's row (#1928, LittleDownloadCardPanel): a larger badge, the ✕ only under the pointer.
final class DownloadsTrayRowView: NSView, NSDraggingSource {
    var colors = SidebarColors() { didSet { refresh() } }
    private var listed: DownloadHistory.Listed?
    fileprivate var showsAge: Bool { listed?.trayShowsAge == true }
    /// The finished file this row stands for (live rows have nothing to open or drag yet).
    private var entry: DownloadHistory.Entry? {
        if case .finished(let e)? = listed { return e }
        return nil
    }
    private let thumb = NSView()
    /// A running download's progress badge in the picture's place, and its ✕ (#1747).
    private let badge: DownloadProgressBadgeView
    /// The Little Window's card (#1928): its ✕ shows only while the pointer is over the row.
    private let cancelOnHover: Bool
    private let cancel = DownloadsTrayCancelButton()
    private let name = NSTextField.sidebarLabel(size: 14)
    private let age = NSTextField.sidebarLabel(size: 12)
    private var downAt: NSPoint?
    /// The hover card (#896): the space's hover fill under the pointer, the selected tab's while pressed.
    private let card = CALayer()
    private var hovered = false {
        didSet {
            guard hovered != oldValue else { return }
            if cancelOnHover { refresh() } else { refreshCard() }
        }
    }
    private var pressed = false { didSet { if pressed != oldValue { refreshCard() } } }
    /// The list is up: a closing list lights no row.
    var listOpen = false {
        didSet {
            guard listOpen != oldValue else { return }
            if !listOpen { hovered = false; pressed = false }
            // A list opening under a resting pointer lights the row under it.
            else if let w = window { hovered = bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
            refreshCard()
        }
    }

    init(badgeSide: CGFloat = DownloadBin.rowBadgeSize, cancelOnHover: Bool = false) {
        badge = DownloadProgressBadgeView(side: badgeSide)
        self.cancelOnHover = cancelOnHover
        super.init(frame: .zero)
        wantsLayer = true
        card.cornerRadius = DownloadsTrayRow.corner
        card.cornerCurve = .continuous
        card.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull()]
        layer?.addSublayer(card)
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.cornerCurve = .continuous
        thumb.layer?.masksToBounds = true
        thumb.layer?.contentsGravity = .resizeAspectFill
        addSubview(thumb)
        badge.isHidden = true
        addSubview(badge)
        name.lineBreakMode = .byTruncatingMiddle
        addSubview(name)
        addSubview(age)
        cancel.isHidden = true
        cancel.onPress = { [weak self] in
            guard case .live(let l)? = self?.listed, l.running else { return }
            DownloadHistory.shared.control(l.id, .cancel)
        }
        addSubview(cancel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Also when only a thumbnail arrived, and on every progress report.
    func show(_ l: DownloadHistory.Listed) {
        listed = l
        refresh()
    }

    private func refresh() {
        let ink: NSColor = colors.isDark ? .white : .black
        name.textColor = ink.withAlphaComponent(0.82)
        age.textColor = ink.withAlphaComponent(0.5)
        cancel.ink = ink.withAlphaComponent(0.5)
        cancel.boxFill = colors.hoverFill
        refreshCard()
        guard let listed else { return }
        var image: NSImage?
        let picture: DownloadsTrayRow.Picture
        switch listed {
        case .finished(let e):
            name.stringValue = (e.path as NSString).lastPathComponent
            image = DownloadHistory.shared.thumbnail(for: e.path)
            picture = .file
        case .live(let l):
            // Arc's (#1747): running, the Library button's badge; cancelled or failed, nothing.
            name.stringValue = l.name
            picture = DownloadsTrayRow.picture(finished: false, running: l.running)
            if picture == .badge { badge.set(progress: DownloadList.progress([l]) ?? 0) }
        }
        badge.isHidden = picture != .badge
        let showsCancel: Bool = if case .live(let l) = listed {
            cancelOnHover ? LittleDownloadCard.showsCancel(running: l.running, hovered: hovered) : DownloadsTrayRow.showsCancel(running: l.running)
        } else { false }
        if cancel.isHidden == showsCancel {
            cancel.isHidden = !showsCancel
            needsLayout = true
        }
        if picture != .file {
            thumb.layer?.contents = nil
            thumb.layer?.backgroundColor = nil
        } else if let image {
            // .aspectRatio(contentMode: .fill): the layer fills and crops.
            let scale = window?.backingScaleFactor ?? 2
            var rect = NSRect(x: 0, y: 0, width: DownloadsTrayMetrics.thumbnail, height: DownloadsTrayMetrics.thumbnail)
            thumb.layer?.contents = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
            thumb.layer?.contentsScale = scale
            thumb.layer?.backgroundColor = nil
        } else {
            thumb.layer?.contents = nil
            thumb.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
        }
        refreshAge(now: Date())
    }

    /// "54 seconds ago", "6 minutes ago"; progress, "Failed to Download" or "Cancelled · from site.com" (DownloadRow).
    fileprivate func refreshAge(now: Date) {
        guard let listed else { return }
        let state: DownloadRow.State
        var host: String?
        switch listed {
        case .finished(let e): state = .finished(at: e.date)
        case .live(let l): (state, host) = (l.row, l.host)
        }
        let s = DownloadRow.subtitle(state, now: now, host: host)
        if age.stringValue != s { age.stringValue = s }
    }

    private var fill: DownloadsTrayRow.Fill {
        DownloadsTrayRow.fill(open: listOpen, hovered: hovered, pressed: pressed, canOpen: entry != nil)
    }

    private func refreshCard() {
        let color: NSColor = switch fill {
        case .none: .clear
        case .hover: colors.hoverFill
        case .pressed: colors.selectedFill
        }
        card.backgroundColor = color.cgColor
        // Arc's ✕ takes the hover fill in its box while the row is hovered (#1747).
        cancel.boxShown = listOpen && hovered
    }

    /// For `cra://debug?downloadsTray=…&running=1` (#1747): what a running row shows in its picture's place and whether it
    /// has the ✕.
    var pictureReadout: String {
        let picture = !badge.isHidden ? "badge \(Int(badge.side))pt" : thumb.layer?.contents != nil ? "file" : "none"
        return "picture=\(picture) cancel=\(cancel.isHidden ? "none" : "shown")"
    }

    var isLive: Bool { if case .live? = listed { true } else { false } }
    var isRunning: Bool { if case .live(let l)? = listed { l.running } else { false } }

    /// Whether this row is the download standing on the Library button.
    func shows(_ recent: RecentDownload) -> Bool {
        switch listed {
        case .live(let l)?: l.id == recent.id
        case .finished(let e)?: !recent.path.isEmpty && e.path == recent.path
        case nil: false
        }
    }

    /// The middle of its picture, or of the badge in its place.
    var pictureCentre: NSPoint { NSPoint(x: thumb.frame.midX, y: thumb.frame.midY) }

    /// Its picture at `scale` about its middle (a view's layer turns about its corner).
    func pictureScale(_ scale: CGFloat) -> CATransform3D { (badge.isHidden ? thumb : badge).layer?.scaledAboutCentre(scale) ?? CATransform3DIdentity }

    func pictureGrows(_ animation: CAAnimation?) {
        for v in [thumb, badge] { v.layer?.removeAnimation(forKey: "openClose") }
        if let animation { (badge.isHidden ? thumb : badge).layer?.add(animation, forKey: "openClose") }
    }

    /// Everything but its picture, for a row that comes from the Library button.
    func wordsFade(_ animation: CAAnimation?) {
        for v in [name, age, cancel] as [NSView] {
            v.layer?.removeAnimation(forKey: "openClose")
            if let animation { v.layer?.add(animation, forKey: "openClose") }
        }
    }

    /// Scenarios (#1747): the ✕, as a click sends it.
    func debugPressCancel() -> Bool {
        guard !cancel.isHidden else { return false }
        cancel.onPress()
        return true
    }

    var fillReadout: String { "\(fill)" }

    func debugPointer(hovered h: Bool, pressed p: Bool) {
        hovered = h
        pressed = p
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func layout() {
        super.layout()
        let t = DownloadsTrayMetrics.thumbnail, pad = DownloadsTrayRow.pad
        card.frame = bounds.insetBy(dx: pad, dy: 0)
        thumb.frame = NSRect(x: 8, y: pad, width: t, height: t)
        let b = badge.side
        badge.frame = NSRect(x: thumb.frame.midX - b / 2, y: thumb.frame.midY - b / 2, width: b, height: b)
        let box = DownloadsTrayRow.cancelBox
        cancel.frame = NSRect(x: card.frame.maxX - DownloadsTrayRow.cancelInset - box, y: (bounds.height - box) / 2, width: box, height: box)
        // HStack(spacing: 13); VStack(spacing: -1) of 17 + 15 with 1 pt on top, centred. The name ends
        // 8 pt inside the hover card, as it starts 8 pt in from the card's thumbnail, or before the ✕.
        let end = cancel.isHidden ? card.frame.maxX : cancel.frame.minX
        let x = 8 + t + 13, w = max(0, end - 8 - x)
        let top = pad + (t - 32) / 2 + 1
        name.frame = NSRect(x: x - SidebarText.inset, y: top, width: w + 2 * SidebarText.inset, height: 17)
        age.frame = NSRect(x: x - SidebarText.inset, y: top + 16, width: w + 2 * SidebarText.inset, height: 15)
    }

    // MARK: Click and drag

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        downAt = event.locationInWindow
        pressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, let entry else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
        downAt = nil
        let item = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: entry.path) as NSURL)
        // Arc drags the row as it looks under the pointer, its hover card, picture, name and age (#1747); Cra dragged
        // the picture alone.
        if let image = dragImage() {
            item.setDraggingFrame(card.frame, contents: image)
        } else {
            let image = DownloadHistory.shared.thumbnail(for: entry.path) ?? NSWorkspace.shared.icon(forFile: entry.path)
            item.setDraggingFrame(thumb.frame, contents: image)
        }
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downAt = nil; pressed = false }
        guard downAt != nil, let entry, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: entry.path))
    }

    /// Arc's Download Context Menu, as on Library ▸ Downloads (#272): Cancel Download on a running
    /// row, Open, Copy and Show in Finder on a finished one.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let listed else { return nil }
        let menu = NSMenu()
        DownloadRowMenu.fill(menu, for: listed)
        return menu.items.isEmpty ? nil : menu
    }

    /// The row's hover card as it shows under the pointer, with its picture, name and age: Arc's drag image (#1747).
    func dragImage() -> NSImage? {
        guard let layer, card.frame.width > 0, card.frame.height > 0 else { return nil }
        let scale = window?.backingScaleFactor ?? 2
        let size = card.frame.size
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Drawn in the hover card's fill, whatever the press shows in place.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fill = card.backgroundColor
        card.backgroundColor = colors.hoverFill.cgColor
        ctx.scaleBy(x: scale, y: scale)
        // The row is flipped (y down); the bitmap's y goes up.
        ctx.translateBy(x: -card.frame.minX, y: size.height + card.frame.minY)
        ctx.scaleBy(x: 1, y: -1)
        layer.render(in: ctx)
        card.backgroundColor = fill
        CATransaction.commit()
        guard let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: size)
    }

    /// Dragged out, the row stays picked until the drop (#896).
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        pressed = false
        if let w = window { hovered = bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .generic] : .copy
    }
}

/// Arc's ✕ on a running download's row (#1747): a 10 pt cross in the age line's grey, in a 24 pt box with 6 pt
/// corners that takes the hover fill while the row is hovered. A click cancels the download.
@MainActor
private final class DownloadsTrayCancelButton: NSView {
    var onPress: () -> Void = {}
    var ink = NSColor.white.withAlphaComponent(0.5) { didSet { glyph.contentTintColor = ink } }
    var boxFill = NSColor.clear { didSet { refresh() } }
    var boxShown = false { didSet { if boxShown != oldValue { refresh() } } }
    private let glyph = NSImageView()
    private var down = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = DownloadsTrayRow.cancelCorner
        layer?.cornerCurve = .continuous
        glyph.imageScaling = .scaleNone
        glyph.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: DownloadsTrayRow.cancelGlyph + 2, weight: .regular))
        glyph.contentTintColor = ink
        addSubview(glyph)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.tr("Cancel Download"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func refresh() {
        layer?.backgroundColor = boxShown ? boxFill.cgColor : nil
    }

    override func layout() {
        super.layout()
        glyph.frame = bounds
    }

    override func mouseDown(with event: NSEvent) { down = true }

    override func mouseUp(with event: NSEvent) {
        defer { down = false }
        guard down, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

/// Only the leaving half (#1546): whether the pointer holds the list open is mouseMoved's to say.
extension DownloadsTrayView: PointerHovering {
    var pointerHovered: Bool { ui.downloadsListHovered }
    func pointerHoverChecked(_ inside: Bool) {
        if !inside { setHovered(false) }
    }
}
