import AppKit
import ImageIO
import UniformTypeIdentifiers

/// What the canvas asks of the rest of the app (EaselServices.swift fills these in at launch; the
/// canvas tests leave them empty, and the canvas does without).
@MainActor
enum EaselHooks {
    /// Opens an address in a new tab, as a link card's click does.
    static var openURL: ((String) -> Void)?
    /// Reads a page's og: tags, its picture and its icon for a link card.
    static var fetchLink: ((String, @escaping @MainActor (EaselLinkMetadata?, _ picture: Data?, _ icon: Data?) -> Void) -> Void)?
    /// A dragged sidebar row (its .craSidebarItem payload) as an address and title.
    static var sidebarLink: ((Data) -> (url: String, title: String)?)?
    /// The site's icon for a capture's hover bar.
    static var favicon: ((String) -> NSImage?)?
    /// The live page behind a capture (EaselLivePage).
    static var live: ((Easel.Capture, String?) -> EaselLive?)?
    /// Arc's "Replace this screenshot with the live website?" on that window; true for Show Live Website.
    static var askLive: ((NSWindow, @escaping (Bool) -> Void) -> Void)?
}

/// A capture's live page, as the canvas sees it.
@MainActor
protocol EaselLive: AnyObject {
    var onFrame: (NSImage) -> Void { get set }
    var onFail: () -> Void { get set }
    /// Whether its easel's window is in sight: out of sight, no pictures are taken.
    var isSeen: () -> Bool { get set }
    func click(at p: Easel.Point, open: @escaping (String) -> Void)
    func close()
}

/// The Easel's colours for the app's appearance: Arc's white Easel in Light, its veiled dark one in Dark (CraCore
/// EaselTones, #1042). Read when drawn, so a change of appearance shows at the next draw.
@MainActor
enum EaselLook {
    /// The app's appearance: macOS's, or View ▸ Appearance's, which sets NSApp.appearance (#362).
    static var dark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    static var tones: EaselTones { EaselTones(dark: dark) }
    static func color(_ i: EaselTones.Ink) -> NSColor { NSColor(srgbRed: i.r, green: i.g, blue: i.b, alpha: i.alpha) }
}

extension NSPasteboard.PasteboardType {
    /// Easel items copied in Cra (Arc: company.thebrowser.Browser.easelObject): their JSON, and the
    /// easel whose pictures they name.
    static let craEaselItems = NSPasteboard.PasteboardType("dk.kildahl.cra.easel-items")
    /// A sidebar row being dragged (SpaceListView's .craSidebarItem).
    static let easelSidebarRow = NSPasteboard.PasteboardType("dk.kildahl.cra.sidebar-item")
}

/// What ⌘C puts on the pasteboard: the items and where their pictures are.
struct EaselClip: Codable {
    var easel: UUID
    var items: [Easel.Item]
}

/// Encodes and imports Easel pictures directly via ImageIO without NSImage.tiffRepresentation round-trips.
enum EaselImageEncoding {
    /// Encodes a CGImage directly to PNG data via ImageIO, preserving point size via DPI metadata.
    static func pngData(from cgImage: CGImage, pointSize: CGSize? = nil) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, dpiProperties(for: cgImage, pointSize: pointSize) as CFDictionary?)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Encodes an NSImage to PNG data, preferring direct CGImage encoding over TIFF round-trip.
    static func pngData(from image: NSImage) -> Data? {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return pngData(from: cgImage, pointSize: image.size)
        }
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let data = rep.representation(using: .png, properties: [:]) {
            return data
        }
        guard let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }

    /// Writes PNG data atomically into `url`'s directory, creating the directory only if `canWrite()` returns true.
    @discardableResult
    static func writePNGData(_ data: Data, to url: URL, canWrite: () -> Bool = { true }) -> Bool {
        guard canWrite() else { return false }
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Prepared image payload loaded off the main thread for `addPictureFromFile` / drag-drop.
    struct ImportedImage: @unchecked Sendable {
        let cgImage: CGImage
        let pointSize: CGSize
        let pngData: Data?
        let copySourceURL: URL?
    }

    /// Decodes an image file off the main thread. Valid PNGs are flagged for direct copy without re-encoding.
    static func loadImage(from sourceURL: URL) -> ImportedImage? {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let sourceType = CGImageSourceGetType(source) as String? else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let rawImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let orientation = props?[kCGImagePropertyOrientation] as? UInt32 ?? 1
        let cgImage: CGImage
        if orientation != 1 {
            let maxSide = max(rawImage.width, rawImage.height)
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) ?? rawImage
        } else {
            cgImage = rawImage
        }
        let size = pointSize(for: cgImage, properties: props, orientation: orientation)
        if sourceType == UTType.png.identifier {
            return ImportedImage(cgImage: cgImage, pointSize: size, pngData: nil, copySourceURL: sourceURL)
        }
        guard let data = pngData(from: cgImage, pointSize: size) else { return nil }
        return ImportedImage(cgImage: cgImage, pointSize: size, pngData: data, copySourceURL: nil)
    }

    /// Atomically persists an `ImportedImage` to `destinationURL` (direct file copy for PNGs, atomic write otherwise).
    @discardableResult
    static func persist(_ imported: ImportedImage, to destinationURL: URL) -> Bool {
        let fm = FileManager.default
        let dir = destinationURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let sourceURL = imported.copySourceURL {
                let temp = dir.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp")
                do {
                    try fm.copyItem(at: sourceURL, to: temp)
                    if fm.fileExists(atPath: destinationURL.path) {
                        _ = try fm.replaceItemAt(destinationURL, withItemAt: temp)
                    } else {
                        try fm.moveItem(at: temp, to: destinationURL)
                    }
                    return true
                } catch {
                    try? fm.removeItem(at: temp)
                    return false
                }
            }
            guard let data = imported.pngData else { return false }
            try data.write(to: destinationURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func dpiProperties(for cgImage: CGImage, pointSize: CGSize?) -> [CFString: Any]? {
        guard let pointSize, pointSize.width > 0, pointSize.height > 0, cgImage.width > 0, cgImage.height > 0 else {
            return nil
        }
        let dpiX = Double(cgImage.width) * 72.0 / Double(pointSize.width)
        let dpiY = Double(cgImage.height) * 72.0 / Double(pointSize.height)
        guard abs(dpiX - 72.0) > 0.5 || abs(dpiY - 72.0) > 0.5 else { return nil }
        return [
            kCGImagePropertyDPIWidth: dpiX,
            kCGImagePropertyDPIHeight: dpiY,
        ]
    }

    private static func pointSize(for cgImage: CGImage, properties: [CFString: Any]?, orientation: UInt32) -> CGSize {
        let rawDpiX = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72.0
        let rawDpiY = (properties?[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 72.0
        let swapped = (5...8).contains(orientation)
        let dpiX = (swapped ? rawDpiY : rawDpiX) > 0 ? (swapped ? rawDpiY : rawDpiX) : 72.0
        let dpiY = (swapped ? rawDpiX : rawDpiY) > 0 ? (swapped ? rawDpiX : rawDpiY) : 72.0
        return CGSize(
            width: Double(cgImage.width) * 72.0 / dpiX,
            height: Double(cgImage.height) * 72.0 / dpiY
        )
    }
}

/// Arc's Easel canvas (Arc 1.172.1, `easelCanvasView`): as wide as the page area and 2436 pt
/// tall, scrolling; the title box 894 pt wide, centred, 52 pt down, bold white; a toolbar at the
/// bottom left, 16 pt in: 36 pt buttons 38 pt apart on the palette's dark backgroundExtra, the
/// picked tool on a lighter fill with 8 pt corners, glyphs in its foreground. Shapes, arrows and
/// strokes are drawn with a drag, text with a click, pictures from a file or the clipboard.
@MainActor
final class EaselCanvasView: NSView {
    private(set) var document: Easel
    var onTitle: (String) -> Void = { _ in }
    private let store: JSONStore<Easel>
    private let scroll = EaselScrollView()
    private let sheet: EaselSheetView
    private let toolbar = EaselToolbar()
    /// Shown in a Peek, which has no backdrop behind the canvas (EaselBrowser.usePeekLook).
    var peekLook = false { didSet { if peekLook != oldValue { applyAppearance() } } }
    /// The appearance changed and the canvas took the other palette (#1042).
    var onAppearanceChange: (() -> Void)?

    /// Watches the app's appearance (View ▸ Appearance and macOS's setting both reach NSApp's): the window keeps an
    /// appearance of its own, so this view isn't told of the change (#1042).
    private var appearanceWatch: NSKeyValueObservation?
    private func watchAppearance() {
        appearanceWatch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.applyAppearance() }
        }
    }

    init(document: Easel) {
        self.document = document
        store = EaselFiles.store(document.id)
        sheet = EaselSheetView(document: document)
        super.init(frame: .zero)
        EaselFiles.opened(self)
        wantsLayer = true
        layer?.backgroundColor = EaselLook.color(EaselLook.tones.canvas).cgColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // Endless down and to the right, and zoomable (#580); like Arc's page it starts at the title (#2308).
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = Easel.zoomRange.lowerBound
        scroll.maxMagnification = Easel.zoomRange.upperBound
        scroll.documentView = sheet
        scroll.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(settleNow), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        center.addObserver(self, selector: #selector(settleNow), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
        scroll.onPinch = { [weak self] before, pointer in self?.pinched(from: before, pointer: pointer) }
        addSubview(scroll)
        addSubview(toolbar)
        watchAppearance()
        sheet.onChange = { [weak self] doc in self?.changed(doc) }
        sheet.onDragged = { [weak self] in self?.updateExtent(shrink: false) }
        sheet.onToolDone = { [weak self] in self?.toolbar.tool = .pointer; self?.sheet.tool = .pointer }
        toolbar.onDuplicate = { [weak self] in self?.sheet.duplicateSelected() }
        let pick: (Easel.Tool) -> Void = { [weak self] tool in
            guard let self else { return }
            if tool == .image { self.sheet.addPictureFromFile(); return }
            self.sheet.tool = tool
            self.toolbar.tool = tool
        }
        toolbar.onPick = pick
        // A tool's key, pressed on the canvas, picks it as a click on its button does.
        sheet.onToolKey = pick
    }

    var toolbarView: EaselToolbar { toolbar }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func changed(_ doc: Easel) {
        let renamed = doc.title != document.title
        document = doc
        settle()
        if EaselFiles.deleted.contains(doc.id) {
            // Drawn on after its file went (a reopened tab or Peek): the user is making it again.
            guard !FileManager.default.fileExists(atPath: store.url.path) else { return }
            EaselFiles.deleted.remove(doc.id)
            EaselFiles.listChanged()
        }
        edited = true
        store.save(doc)
        if renamed {
            onTitle(doc.title)
            EaselFiles.listChanged()
        }
    }

    /// Changed since it opened: an easel with no file (a row whose easel was deleted) is written only then.
    private var edited = false

    /// Closing: what is not on disk yet. A deleted easel's tab writes nothing back.
    func saveNow() { if edited, !EaselFiles.deleted.contains(document.id) { store.saveNow(document) } }

    func focus() { window?.makeFirstResponder(sheet) }

    /// The profile of the tab the easel is in: live captures load there.
    var profilePath: String? {
        get { sheet.profilePath }
        set { sheet.profilePath = newValue }
    }

    func closeLives() { sheet.closeLives() }

    /// A change made elsewhere (sync's merge): shown as Undo shows a step, saved, and not undoable.
    func replace(with easel: Easel) { sheet.replace(with: easel) }

    var sheetView: EaselSheetView { sheet }


    override func layout() {
        super.layout()
        scroll.frame = bounds
        updateExtent(shrink: true)
        toolbar.frame = NSRect(x: 16, y: bounds.height - 16 - EaselToolbarLayout.height,
                               width: EaselToolbarLayout.width, height: EaselToolbarLayout.height)
    }

    // MARK: The endless canvas (#580)

    /// The sheet's bounds are the part of the canvas that exists now (`Easel.extent`), in the items' own points:
    /// from the home sheet's top left (#2308), or an older easel's item further up or left, on down and right.
    private var adjusting = false
    private var placed = false

    @objc private func scrolled() { updateExtent(shrink: false) }
    @objc private func settleNow() { settle() }

    /// Fit the canvas round what is there now, once a scroll, zoom or edit is over.
    func settle() { updateExtent(shrink: true) }

    /// The canvas in the pane, in its own points. Not `visibleRect`, which leaves out what an open Library pushes past
    /// the window's edge: a page centred in that would be off its middle once the Library closes.
    private var view: NSRect { scroll.contentView.documentVisibleRect }

    /// Grow (or, with `shrink`, fit) the canvas to the home sheet, the items and the view, with a
    /// view's room past them. When its top or left edge moves, the view moves by as much, so the
    /// canvas under it stays put.
    func updateExtent(shrink: Bool) {
        guard !adjusting, bounds.width > 0, bounds.height > 0 else { return }
        let clip = scroll.contentView
        let home = Easel.home(width: max(Double(bounds.width), 300))
        sheet.home = NSRect(x: home.x, y: home.y, width: home.width, height: home.height)
        // Before the first fit the view is on the home sheet's top left.
        let visible = placed ? view : NSRect(origin: .zero, size: clip.bounds.size)
        let current = sheet.bounds
        let e = Easel.extent(home: home, items: sheet.document.items.map(\.frame),
                             visible: .init(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height),
                             keeping: shrink || !placed ? nil : .init(x: current.minX, y: current.minY, width: current.width, height: current.height))
        let extent = NSRect(x: e.x, y: e.y, width: e.width, height: e.height)
        if placed, extent == current { return }
        adjusting = true
        defer { adjusting = false }
        sheet.setFrameSize(extent.size)
        sheet.setBoundsOrigin(extent.origin)
        clip.scroll(to: NSPoint(x: visible.minX - extent.minX, y: visible.minY - extent.minY))
        scroll.reflectScrolledClipView(clip)
        placed = true
    }

    /// View ▸ Zoom In, Zoom Out and Actual Size (⌘+ ⌘− ⌘0) on an easel: its magnification, in a
    /// page's zoom steps, round the middle of the view.
    var zoomLevel: Double {
        get { Easel.zoomLevel(magnification: Double(scroll.magnification)) }
        set {
            let visible = view
            let middle = NSPoint(x: visible.midX, y: visible.midY)
            adjusting = true
            scroll.magnification = CGFloat(Easel.magnification(zoomLevel: newValue))
            adjusting = false
            // Grow the canvas round the new view first, then put the same canvas point back in its middle,
            // measured on the view as it is (insets and scrollers included).
            updateExtent(shrink: false)
            let clip = scroll.contentView
            let now = view
            // No further than the canvas goes, as a scroll: zooming out from the title keeps it at the top (#2308).
            var to = clip.bounds
            to.origin = NSPoint(x: to.minX + middle.x - now.midX, y: to.minY + middle.y - now.midY)
            clip.scroll(to: clip.constrainBoundsRect(to).origin)
            scroll.reflectScrolledClipView(clip)
            settle()
        }
    }

    /// AppKit zoomed a step of a pinch round the pointer: keep the home sheet in the middle, as ⌘− and
    /// Arc do (`Easel.pinched`, #2307). The next step goes on from here.
    private func pinched(from before: NSRect, pointer: CGFloat) {
        updateExtent(shrink: false)
        guard let home = sheet.home else { return }
        func rect(_ r: NSRect) -> Easel.Rect { .init(x: r.minX, y: r.minY, width: r.width, height: r.height) }
        let now = view
        let to = Easel.pinched(to: rect(now), from: rect(before), home: rect(home), pointer: Double(pointer))
        guard abs(to.x - now.minX) > 0.001 else { return }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX + to.x - now.minX, y: clip.bounds.minY))
        scroll.reflectScrolledClipView(clip)
    }
}

/// The canvas's scroll view: AppKit's own pinch, told step by step to the canvas (#2307).
@MainActor
final class EaselScrollView: NSScrollView {
    /// What was in view before the step and where the pointer was, across, in the canvas's points.
    var onPinch: (_ before: NSRect, _ pointer: CGFloat) -> Void = { _, _ in }

    override func magnify(with event: NSEvent) {
        guard let sheet = documentView, let window else { return super.magnify(with: event) }
        let before = documentVisibleRect
        // Where the mouse is, not the event: AppKit zooms round the mouse.
        let pointer = sheet.convert(window.mouseLocationOutsideOfEventStream, from: nil).x
        super.magnify(with: event)
        onPinch(before, pointer)
    }
}

/// The drawing itself.
@MainActor
final class EaselSheetView: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    private(set) var document: Easel {
        // The hands follow the items (#2247).
        didSet { if document.items.map(\.frame) != oldValue.items.map(\.frame) { window?.invalidateCursorRects(for: self) } }
    }
    var tool: Easel.Tool = .pointer { didSet { window?.invalidateCursorRects(for: self); placeColorPicker(); needsDisplay = true } }
    var onChange: (Easel) -> Void = { _ in }
    var onToolDone: () -> Void = {}
    /// Items moved under a drag: the canvas grows to take them in (#580).
    var onDragged: () -> Void = {}
    /// The home sheet the title is centred over (#580: the canvas around it has no edge). Unset, the bounds.
    var home: NSRect? { didSet { if home != oldValue { needsLayout = true } } }
    /// A tool's key was pressed (Arc: V, I, T, O, R, A, P), or Escape with a tool in hand.
    var onToolKey: (Easel.Tool) -> Void = { _ in }
    /// Arc's capture editor (#851): the sheet lies over a capture, with no title.
    var editsImage = false { didSet { title.isHidden = editsImage } }
    private let title = EaselTextField()
    private var texts: [UUID: NSTextField] = [:]
    /// The picked items, in the order they were picked (#580: ⌘- or ⇧-click and the drag box pick several).
    private(set) var picked: [UUID] = [] {
        didSet {
            guard picked != oldValue else { return }
            if !picked.isEmpty { titlePicked = false }
            needsDisplay = true; placeSizePill(); window?.invalidateCursorRects(for: self)
        }
    }
    /// The one picked item, when only one is: it alone shows corner handles, the size pill and a live page.
    private var selected: UUID? {
        get { picked.count == 1 ? picked[0] : nil }
        set { picked = newValue.map { [$0] } ?? [] }
    }
    /// The box being drawn from empty canvas, and the picks from before it (#580).
    private(set) var band: Easel.Rect?
    private var bandBefore: [UUID] = []
    /// ⌘ or ⇧ was held when the drag started.
    private var extending = false
    /// A plain click on an item of a picked group: it alone is picked if the click doesn't become a drag.
    private var soloOnUp: UUID?
    /// A corner of the picked item being dragged (Arc's AspectRatioControlPoints).
    private var resizing: (corner: Easel.Corner, from: Easel.Rect)?
    /// The title box is being typed in: the pill acts on it.
    private var titlePicked = false { didSet { placeSizePill() } }
    /// Arc's black pill beside a picked text box: +, Aa, − (text size).
    private let sizePill = EaselSizePill()
    /// Arc's colour picker over a picked shape.
    let colorPicker = EaselColorPicker()
    /// Outline was the last pick in this editor, for the shapes drawn next (#2154).
    private var drawsOutlined = false
    private var dragStart: Easel.Point?
    private var dragLast: Easel.Point?
    private var preview: Easel.Item?
    private var stroke: [Easel.Point] = []
    private var images: [String: NSImage] = [:]
    private var pendingWrites: [String: Task<Void, Never>] = [:]
    /// Undo and Redo (Edit ▸ Undo ⌘Z): the easel before each change.
    private(set) var history = EaselHistory()
    /// The easel before a drag that moves or resizes, recorded once the drag really moves.
    private var dragBefore: Easel?
    /// Arc's alignment guides while an item moves.
    private var guides: [Easel.Guide] = []
    /// Arc's space handle (#1059): the line's height while the pointer is at the canvas's left edge.
    private(set) var spaceLine: Double?
    /// A drag of the space handle: where it started, the easel before it and where the handle is now.
    private(set) var spaceDrag: (from: Double, before: Easel, now: Double)?
    /// Screen points to a canvas point (the zoom), so the handle and its line keep their size on screen.
    private var spaceScale: Double { max(Double(convert(NSSize(width: 1, height: 0), to: nil).width), 0.01) }
    static let guidesKey = "easelAlignmentGuides"
    static var usesGuides: Bool {
        get { UserDefaults.standard.object(forKey: guidesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: guidesKey) }
    }
    /// Live captures: their pages, and the latest picture of each.
    private var lives: [UUID: EaselLive] = [:]
    private(set) var liveImages: [UUID: NSImage] = [:]
    private(set) var liveFrameCount = 0
    /// The profile the easel's tab is in, for live pages.
    var profilePath: String?
    /// The capture under the pointer: its hover bar shows.
    private var hovered: UUID? { didSet { if hovered != oldValue { needsDisplay = true } } }
    /// Where the pointer last moved over the canvas, while it's over it.
    private var pointerAt: Easel.Point?
    /// The outline round a text box's text while the pointer is over it and it isn't picked, as Arc's (#2247).
    var hoverOutline: Easel.Rect? {
        guard let p = pointerAt else { return nil }
        let item = document.item(at: p)
        let editing = texts.first { $0.value.currentEditor() != nil }?.key
        return Easel.hoverOutline(of: item, longestLine: item.map(longestLine) ?? 0, visibleHeight: item.map(visibleHeight) ?? 0, picked: picked, editing: editing, tool: tool)
    }
    /// The shape a click here would pick, outlined along its lines on a capture (#2154). An easel's shapes show the hand alone.
    var hoveredShape: UUID? { editsImage ? document.hoveredShape(at: pointerAt, picked: picked, tool: tool) : nil }
    /// The canvas is dark: Arc's palette swaps black and white. Light in Light appearance (#1042).
    static var dark: Bool { EaselLook.dark }

    static var ink: NSColor { EaselLook.color(EaselLook.tones.ink) }
    static let selection = NSColor(srgbRed: 0.47, green: 0.71, blue: 0.95, alpha: 1)
    static let arcSelection = NSColor(srgbRed: 127 / 255, green: 184 / 255, blue: 214 / 255, alpha: 1)

    init(document: Easel) {
        self.document = document
        super.init(frame: .zero)
        matchAppearance()
        title.stringValue = document.typedTitle
        title.isBordered = false
        title.drawsBackground = false
        title.focusRingType = .none
        title.textColor = Self.ink
        title.placeholderString = L10n.tr("Untitled Easel")
        // One line: empty, the field is only as wide as the words above, and a point too little would wrap them.
        title.cell?.wraps = false
        title.cell?.isScrollable = true
        styleTitle()
        title.delegate = self
        title.onFocus = { [weak self] in self?.selected = nil; self?.titlePicked = true }
        title.onEnd = { [weak self] in self?.placeTitle() }
        addSubview(title)
        sizePill.isHidden = true
        sizePill.onStep = { [weak self] step in self?.resizeSelectedText(by: step) }
        sizePill.onStyle = { [weak self] in self?.cycleSelectedStyle() }
        addSubview(sizePill)
        colorPicker.isHidden = true
        colorPicker.onPick = { [weak self] shade in self?.setShade(shade) }
        colorPicker.onOutline = { [weak self] outline in self?.setOutlined(outline) }
        addSubview(colorPicker)
        // Boxes saved by Cra before #580 are one 240 pt line whatever their text: fit them to it.
        for i in self.document.items.indices {
            if case .text(let string, let size) = self.document.items[i].kind {
                self.document.items[i].frame = fittedTextFrame(self.document.items[i], string: string, size: size)
            }
        }
        for item in document.items { if case .text = item.kind { addTextField(for: item) } }
        registerForDraggedTypes([.fileURL, .png, .tiff, .URL, .string, .easelSidebarRow])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    // The window moves by its background: a drag here draws instead.
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let field = hit as? EaselTextField, field !== title, field.currentEditor() == nil { return self }
        // Without a name the title field is only as wide as its words (`placeTitle`): the box beside them is still the title's.
        if hit === self, !title.isHidden, titleBox.contains(convert(point, from: superview)) { return title }
        return hit
    }

    override func layout() {
        super.layout()
        placeTitle()
        for item in document.items { texts[item.id]?.frame = rect(item.frame) }
    }

    /// Arc's title box, centred over the home sheet.
    private var titleBox: NSRect {
        let area = home ?? bounds
        let w = min(CGFloat(Easel.titleWidth), area.width - 40)
        return NSRect(x: area.minX + (area.width - w) / 2, y: CGFloat(Easel.titleTop) + 24, width: w, height: 48)
    }

    /// The title's font: its Aa look and size.
    private func styleTitle() {
        title.font = Self.font(document.titleStyle, size: document.titleSize ?? 34, title: true)
        placeTitle()
    }

    private static func width(of text: String, font: NSFont?) -> Double {
        Double((text as NSString).size(withAttributes: font.map { [.font: $0] }).width)
    }

    /// The title field in its box: centred round its name, or with none, fitted to the placeholder's words
    /// (`Easel.titleField`), so the caret is in front of them. While it is typed in, this comes after anything that reads
    /// `title.stringValue`: reading that gives the editor the field's alignment back.
    private func placeTitle() {
        let editor = title.currentEditor() as? NSTextView
        let isEmpty = (editor?.string ?? title.stringValue).isEmpty, box = titleBox
        let alignment: NSTextAlignment = isEmpty ? .left : .center
        if let editor {
            // The field's own alignment waits for the typing to end: setting it takes the keyboard away.
            if editor.alignment != alignment { editor.alignment = alignment }
        } else if title.alignment != alignment {
            title.alignment = alignment
        }
        let words = Self.width(of: title.placeholderString ?? "", font: title.font)
        // The field keeps 2 pt beside its text, and 4 in an editor that began with a name: 4, or the last letter is cut.
        let field = Easel.titleField(x: box.minX, width: box.width, placeholderWidth: words, inset: 4, isEmpty: isEmpty)
        let frame = NSRect(x: field.x, y: box.minY, width: field.width, height: box.height)
        if title.frame != frame { title.frame = frame }
    }

    private func rect(_ r: Easel.Rect) -> NSRect { NSRect(x: r.x, y: r.y, width: r.width, height: r.height) }

    /// Nothing picked and no text being typed: the drawing as it goes into a capture (#851).
    func clearPicks() {
        window?.makeFirstResponder(self)
        picked = []
        // Or a shape under a resting pointer would keep its outline in the capture.
        pointerAt = nil
        needsDisplay = true
    }

    private func point(_ e: NSEvent) -> Easel.Point { let p = convert(e.locationInWindow, from: nil); return .init(p.x, p.y) }

    /// A change, undoable as `name` (Arc's undo labels: Move, Delete, Paste…).
    private func commit(_ name: String = L10n.tr("Change"), record: Bool = true, _ change: (inout Easel) -> Void) {
        let before = document
        change(&document)
        guard document != before else { return }
        if record { history.record(before, name) }
        needsDisplay = true
        onChange(document)
        syncLives()
    }

    /// The easel as it was or will be again (Undo, Redo): text boxes, pictures and live pages follow.
    private func show(_ easel: Easel) {
        document = easel
        let ids = Set(easel.items.map(\.id))
        for (id, f) in texts where !ids.contains(id) { f.removeFromSuperview(); texts[id] = nil }
        for item in easel.items {
            guard case .text(let string, let size) = item.kind else { continue }
            if let f = texts[item.id] {
                if f.stringValue != string { f.stringValue = string }
                f.font = textFont(item.style, size: size)
                f.textColor = textColor(of: item)
                f.frame = rect(item.frame)
            } else {
                addTextField(for: item)
            }
        }
        if title.stringValue != easel.typedTitle { title.stringValue = easel.typedTitle }
        styleTitle()
        picked = picked.filter(ids.contains)
        placeSizePill()
        needsDisplay = true
        onChange(document)
        syncLives()
    }

    /// The easel as changed elsewhere: nothing before it can be undone, so ⌘Z never takes the change back.
    func replace(with easel: Easel) {
        history = EaselHistory()
        dragBefore = nil
        show(easel)
    }

    @objc func undo(_ sender: Any?) {
        window?.makeFirstResponder(self)
        if let back = history.undo(document) { show(back) }
    }

    @objc func redo(_ sender: Any?) {
        if let next = history.redo(document) { show(next) }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let outlined = hoveredShape
        for item in document.items + [preview].compactMap({ $0 }) {
            if item.id == outlined, let lines = lines(of: item) {
                Self.arcSelection.setStroke()
                lines.lineWidth = Easel.shapeStroke + 2 * Easel.shapeHoverEdge
                lines.stroke()
            }
            draw(item)
        }
        if stroke.count > 1, let s = Easel.freehand(stroke) { draw(s) }
        // Arc's outline round a text box's text under the pointer (#2247): rounded, 2 pt, in Arc's selection blue.
        if let outline = hoverOutline {
            Self.arcSelection.setStroke()
            // On a capture, round the band.
            let field = pointerAt.flatMap { document.item(at: $0) }.flatMap { texts[$0.id] as? EaselCaptureTextField }
            let path = field.map { NSBezierPath(cgPath: $0.band.copy(using: [CGAffineTransform(translationX: $0.frame.minX, y: $0.frame.minY)]) ?? $0.band) } ?? NSBezierPath(roundedRect: rect(outline).insetBy(dx: -4, dy: -4), xRadius: 6, yRadius: 6)
            path.lineWidth = 2
            path.stroke()
        }
        for item in document.items where picked.contains(item.id) {
            if Easel.resizes(item.kind) {
                // Arc 1.172.1: a square 2 pt outline on the item's edge (#7FB8D6) and, at each corner,
                // a 7.5 pt ring of it round a 3 pt dark dot (8 Nov 2026, 2x stills). A text box keeps its rounded
                // outline, with the same four dots at its corners and none on its edges (Arc 1.174.1, #680).
                let isText: Bool = { if case .text = item.kind { return true }; return false }()
                let r = isText ? rect(item.frame).insetBy(dx: -4, dy: -4) : rect(item.frame)
                if isText {
                    Self.selection.setStroke()
                    let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
                    path.lineWidth = 2
                    path.stroke()
                } else {
                    Self.arcSelection.setStroke()
                    let path = NSBezierPath(rect: r.insetBy(dx: -1, dy: -1))
                    path.lineWidth = 2
                    path.stroke()
                }
                // Handles only when it is picked alone: a group doesn't resize.
                guard picked.count == 1 else { continue }
                for c in [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY), NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY)] {
                    Self.arcSelection.setFill()
                    NSBezierPath(ovalIn: NSRect(x: c.x - 3.75, y: c.y - 3.75, width: 7.5, height: 7.5)).fill()
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn: NSRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3)).fill()
                }
            } else if case .link = item.kind {
                // Arc: the card's own rounded edge, in the selection blue, no handles.
                Self.arcSelection.setStroke()
                let path = NSBezierPath(roundedRect: rect(item.frame).insetBy(dx: -1, dy: -1), xRadius: 11, yRadius: 11)
                path.lineWidth = 2
                path.stroke()
            } else {
                let r = rect(item.frame).insetBy(dx: -4, dy: -4)
                Self.selection.setStroke()
                let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
                path.lineWidth = 2
                path.stroke()
            }
        }
        // The selection box a drag from empty canvas draws (#580), as Finder's: a light fill, a thin edge.
        if let band {
            let r = rect(band)
            Self.arcSelection.withAlphaComponent(0.15).setFill()
            r.fill()
            Self.arcSelection.withAlphaComponent(0.8).setStroke()
            let edge = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
            edge.lineWidth = 1
            edge.stroke()
        }
        // Arc's alignment guides: a thin line along the edge a moving item shares.
        Self.arcSelection.setStroke()
        for g in guides {
            let p = NSBezierPath()
            if g.axis == .vertical { p.move(to: NSPoint(x: g.position, y: g.from)); p.line(to: NSPoint(x: g.position, y: g.to)) }
            else { p.move(to: NSPoint(x: g.from, y: g.position)); p.line(to: NSPoint(x: g.to, y: g.position)) }
            p.lineWidth = 1
            p.stroke()
        }
        drawSpaceHandle()
    }

    /// Arc's space handle (#1059): over the canvas's left edge, a faint line across at the pointer with the selection
    /// outline on what it would move; while the handle is dragged, the handle alone.
    private func drawSpaceHandle() {
        let k = spaceScale, h = Easel.SpaceHandle.self, view = visibleRect
        let y: Double
        if let line = spaceLine {
            y = line
            Self.arcSelection.setStroke()
            for id in document.movedBySpace(at: line) {
                guard let item = item(id) else { continue }
                let path = NSBezierPath(rect: rect(item.frame).insetBy(dx: -1, dy: -1))
                path.lineWidth = 2
                path.stroke()
            }
            NSColor.black.withAlphaComponent(h.lineAlpha).setFill()
            NSRect(x: view.minX, y: line - h.lineWidth / k / 2, width: view.width, height: h.lineWidth / k).fill()
        } else if let drag = spaceDrag {
            y = drag.now
        } else {
            return
        }
        let f = rect(h.frame(edge: Double(view.minX), y: y, scale: k))
        Self.arcSelection.setFill()
        NSBezierPath(roundedRect: f, xRadius: h.corner / k, yRadius: h.corner / k).fill()
        NSColor.black.setFill()
        let inner = f.insetBy(dx: h.ring / k, dy: h.ring / k), r = (h.corner - h.ring / 2) / k
        NSBezierPath(roundedRect: inner, xRadius: r, yRadius: r).fill()
    }

    /// A shade as Arc draws it: its hex in sRGB, or in Display P3 for the two Arc keeps there.
    static func color(_ shade: Easel.Shade, palette: Easel.Palette?, dark: Bool) -> NSColor {
        let hex = Easel.hex(shade, palette: palette, dark: dark)
        guard Easel.isDisplayP3(shade), let c = HexColor.components(hex) else { return NSColor(hexString: hex) ?? Self.ink }
        return NSColor(displayP3Red: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    /// A shape's colour: its shade in the easel's palette (an older easel's #RRGGBB, else the default).
    private func color(of item: Easel.Item) -> NSColor {
        if let shade = item.shade ?? (item.color == nil ? Easel.defaultShade(item.kind) : nil) {
            return Self.color(shade, palette: document.palette, dark: Self.dark)
        }
        return item.color.flatMap { NSColor(hexString: $0) } ?? Self.ink
    }

    /// A shape's lines, round at its joins and ends. Nil for what isn't a shape.
    private func lines(of item: Easel.Item) -> NSBezierPath? {
        let p: NSBezierPath
        switch item.kind {
        case .rectangle: p = NSBezierPath(rect: rect(item.frame))
        case .ellipse: p = NSBezierPath(ovalIn: rect(item.frame))
        case .arrow(let a, let b):
            // Arc's CGPath+Easel arrow: two flares at the tip, 45° off the line, min(32, 0.3 × length) long.
            p = NSBezierPath()
            p.move(to: NSPoint(x: a.x, y: a.y)); p.line(to: NSPoint(x: b.x, y: b.y))
            let dx = a.x - b.x, dy = a.y - b.y, length = max(hypot(dx, dy), 1)
            let k = min(32, 0.3 * length) / length
            for angle in [Double.pi / 4, -Double.pi / 4] {
                let fx = dx * k * cos(angle) - dy * k * sin(angle), fy = dx * k * sin(angle) + dy * k * cos(angle)
                p.move(to: NSPoint(x: b.x + fx, y: b.y + fy)); p.line(to: NSPoint(x: b.x, y: b.y))
            }
        case .freehand(let pts):
            guard let first = pts.first else { return nil }
            p = NSBezierPath()
            p.move(to: NSPoint(x: first.x, y: first.y))
            for q in pts.dropFirst() { p.line(to: NSPoint(x: q.x, y: q.y)) }
        case .image, .link, .capture, .text: return nil
        }
        p.lineJoinStyle = .round
        p.lineCapStyle = .round
        return p
    }

    private func draw(_ item: Easel.Item) {
        let color = color(of: item)
        let r = rect(item.frame)
        // Arc's shapes (EaselShapeView, its export viewer's renderShape): filled at 75 % and stroked
        // 2.5 pt in the same colour, round joins and caps.
        func paint(fill: Bool) {
            guard let p = lines(of: item) else { return }
            if fill { color.withAlphaComponent(Easel.shapeFillOpacity).setFill(); p.fill() }
            color.setStroke()
            p.lineWidth = Easel.shapeStroke
            p.stroke()
        }
        switch item.kind {
        case .rectangle, .ellipse: paint(fill: item.outlined != true)
        case .arrow, .freehand: paint(fill: false)
        case .image(let file):
            picture(file)?.draw(in: r)
        case .link(let link):
            EaselCards.drawLink(link, in: r, picture: link.image.flatMap(picture), favicon: link.icon.flatMap(picture) ?? EaselHooks.favicon?(link.url))
        case .capture(let capture):
            let shot = liveImages[item.id] ?? picture(capture.image)
            EaselCards.drawCapture(capture, in: r, picture: shot, live: liveImages[item.id] != nil,
                                   hovered: hovered == item.id, favicon: EaselHooks.favicon?(capture.url))
        case .text:
            break  // a text field of its own
        }
    }

    private func picture(_ file: String) -> NSImage? {
        if let cached = images[file] { return cached }
        let image = NSImage(contentsOf: EaselFiles.pictures(document.id).appendingPathComponent(file))
        images[file] = image
        return image
    }

    // MARK: Tools

    private func item(_ id: UUID?) -> Easel.Item? { id.flatMap { id in document.items.first { $0.id == id } } }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        titlePicked = false
        let p = point(event)
        dragStart = p
        dragLast = p
        dragBefore = nil
        band = nil
        soloOnUp = nil
        // The space handle at the canvas's left edge (#1059): what the line crosses and what is below it moves with the
        // drag; nothing is picked meanwhile.
        if tool == .pointer, !editsImage, Easel.SpaceHandle.reaches(x: p.x, edge: Double(visibleRect.minX), scale: spaceScale) {
            picked = []
            spaceLine = nil
            spaceDrag = (p.y, document, p.y)
            dragStart = nil
            needsDisplay = true
            return
        }
        switch tool {
        case .pointer:
            // ⌘ or ⇧ adds the clicked item to the picks or takes it out, as everywhere on the Mac (#580).
            extending = !event.modifierFlags.isDisjoint(with: [.command, .shift])
            let hit = document.item(at: p)
            if extending {
                picked = Easel.picked(picked, click: hit?.id, extend: true)
                if hit == nil { band = Easel.Rect(from: p, to: p); bandBefore = picked }
                // An item just taken out isn't dragged.
                if let hit, !picked.contains(hit.id) { dragStart = nil }
                return
            }
            // A corner of the picked picture, shape or text, or anywhere along a shape's or text box's edge (Arc's
            // ExtendedDragArea, #680), resizes it; anywhere else picks (and moves).
            if let item = item(selected), Easel.resizes(item.kind), let corner = Easel.corner(of: item.frame, at: p, kind: item.kind) {
                resizing = (corner, item.frame)
                return
            }
            // A double-click on empty canvas starts a text box there, as in Arc 1.178.2 (#2244).
            if Easel.startsText(clickCount: event.clickCount, tool: tool, onItem: hit != nil, extending: extending) {
                dragStart = nil
                startText(at: p)
                return
            }
            // Empty canvas starts a selection box.
            if hit == nil {
                picked = []
                band = Easel.Rect(from: p, to: p)
                bandBefore = []
                return
            }
            // A capture's hover bar (Arc's): ▶ shows the live website, ⏸ the screenshot again (#1168), ↗ opens its page.
            if let hit, case .capture(let c) = hit.kind, hovered == hit.id, let button = Easel.captureBarButton(at: p, c, card: hit.frame) {
                pressCaptureButton(button, on: hit.id, capture: c)
                dragStart = nil
                return
            }
            // A link card's ↗ opens the page.
            if let hit, case .link(let l) = hit.kind, EaselCards.linkChipRect(in: rect(hit.frame)).contains(NSPoint(x: p.x, y: p.y)) {
                EaselHooks.openURL?(l.url)
                dragStart = nil
                return
            }
            // A click on a picked live capture reaches its page.
            if let hit, hit.id == selected, event.clickCount == 1, case .capture = hit.kind, let live = lives[hit.id] {
                let f = hit.frame
                if case .capture(let c) = hit.kind, let area = c.area, f.width > 0 {
                    let k = area.width / f.width
                    live.click(at: .init((p.x - f.x) * k, (p.y - f.y) * k)) { EaselHooks.openURL?($0) }
                }
            }
            // A click on an item of a picked group keeps the group, to drag it; let go without a drag
            // and that item is picked alone.
            if let hit, picked.count > 1, picked.contains(hit.id), event.clickCount == 1 { soloOnUp = hit.id }
            picked = Easel.picked(picked, click: hit?.id, extend: false)
            if event.clickCount == 2, let hit {
                selected = hit.id
                dragStart = nil
                dragLast = nil
                if let field = texts[hit.id] { field.selectText(nil) }
                // A double click opens a link or a capture's page in a tab.
                switch hit.kind {
                case .link(let l): EaselHooks.openURL?(l.url)
                case .capture(let c): EaselHooks.openURL?(c.url)
                default: break
                }
            }
        case .text:
            startText(at: p)
            onToolDone()
        case .freehand:
            stroke = [p]
        default:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let space = spaceDrag {
            autoscroll(with: event)
            let y = point(event).y
            spaceDrag?.now = y
            document = space.before.makingSpace(at: space.from, by: y - space.from)
            for item in document.items { texts[item.id]?.frame = rect(item.frame) }
            needsDisplay = true
            onDragged()
            return
        }
        guard let start = dragStart, let last = dragLast else { return }
        // A drag past the view's edge scrolls on: the canvas has no edge (#580).
        autoscroll(with: event)
        defer { onDragged() }
        let p = point(event)
        dragLast = p
        switch tool {
        case .pointer:
            _ = last
            // The selection box: the items it touches are picked as it grows (#580).
            if band != nil {
                band = Easel.Rect(from: start, to: p)
                picked = Easel.picked(bandBefore, band: document.touching(band!), extend: extending)
                needsDisplay = true
                return
            }
            guard !picked.isEmpty else { return }
            soloOnUp = nil
            if dragBefore == nil { dragBefore = document }
            if let r = resizing, let id = selected, let i = document.items.firstIndex(where: { $0.id == id }) {
                if case .text(let string, let size) = document.items[i].kind {
                    // Arc: a corner or the left or right edge sets the width, the other side fixed, and the text
                    // wraps at it; the top and bottom edges move nothing, as the height is the text's (#680).
                    guard let w = Easel.resizedText(r.from, corner: r.corner, to: p) else { return }
                    var item = document.items[i]
                    item.frame = Easel.Rect(x: w.x, y: r.from.y, width: w.width, height: r.from.height)
                    item.fixedWidth = true
                    item.frame = fittedTextFrame(item, string: string, size: size)
                    document.items[i] = item
                    texts[id]?.frame = rect(item.frame)
                    placeSizePill()
                    placeColorPicker()
                    needsDisplay = true
                    return
                }
                let keep = Easel.keepsRatio(document.items[i].kind) || event.modifierFlags.contains(.shift)
                document.items[i].frame = Easel.resized(r.from, corner: r.corner, to: p, keepRatio: keep)
                placeColorPicker()
                needsDisplay = true
                return
            }
            // Where the drag puts the picked items, then onto their neighbours' edges as one box (Use
            // Alignment Guides; ⌘ held doesn't snap).
            guard let before = dragBefore else { return }
            let snap = Self.usesGuides && !event.modifierFlags.contains(.command)
            let page = home.map { Easel.Rect(x: Double($0.minX), y: Double($0.minY), width: Double($0.width), height: Double($0.height)) }
            let moved = before.moving(picked, by: .init(p.x - start.x, p.y - start.y), snap: snap, within: page)
            document = moved.easel
            guides = moved.guides
            for id in picked { if let item = item(id) { texts[id]?.frame = rect(item.frame) } }
            placeSizePill()
            needsDisplay = true
        case .freehand:
            stroke.append(p)
            needsDisplay = true
        default:
            preview = Easel.Item.drawn(tool, from: start, to: p).map(outlinedAsLast)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let space = spaceDrag {
            spaceDrag = nil
            if space.before != document {
                history.record(space.before, L10n.tr("Move"))
                onChange(document)
                window?.invalidateCursorRects(for: self)
            }
            needsDisplay = true
            return
        }
        defer { dragStart = nil; dragLast = nil; preview = nil; stroke = []; resizing = nil; dragBefore = nil; guides = []; band = nil; soloOnUp = nil }
        switch tool {
        case .pointer:
            if let solo = soloOnUp, dragBefore == nil { selected = solo }
            if let before = dragBefore, before != document {
                history.record(before, resizing == nil ? L10n.tr("Move") : L10n.tr("Resize"))
                onChange(document)
                window?.invalidateCursorRects(for: self)
            }
        case .freehand:
            if stroke.count > 1, let item = Easel.freehand(stroke) { commit(L10n.tr("Draw")) { $0.items.append(item) }; selected = nil }
        default:
            // A drag draws the box it spans; a click places Arc's 200 pt rectangle or ellipse.
            if let start = dragStart, let item = Easel.shape(tool, from: start, to: point(event)).map(outlinedAsLast) {
                commit(L10n.tr("Draw")) { $0.items.append(item) }
                selected = item.id
                onToolDone()
            }
        }
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    /// The capture under the pointer shows its hover bar.
    override func mouseMoved(with event: NSEvent) {
        let p = point(event)
        let line = tool == .pointer && !editsImage && Easel.SpaceHandle.reaches(x: p.x, edge: Double(visibleRect.minX), scale: spaceScale) ? p.y : nil
        if line != spaceLine { spaceLine = line; needsDisplay = true }
        let outline = hoverOutline, shape = hoveredShape
        pointerAt = p
        if hoverOutline != outline || hoveredShape != shape { needsDisplay = true }
        let hit = document.item(at: p)
        if let hit, case .capture = hit.kind { hovered = hit.id } else { hovered = nil }
        // Arc's tooltip over a link card: its whole title and its address.
        if let hit, case .link(let l) = hit.kind {
            let tip = [l.title, l.url].compactMap { $0 }.joined(separator: "\n")
            if toolTip != tip { toolTip = tip }
        } else if toolTip != nil {
            toolTip = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverOutline != nil || hoveredShape != nil { needsDisplay = true }
        pointerAt = nil
        hovered = nil
        if spaceLine != nil { spaceLine = nil; needsDisplay = true }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117, !picked.isEmpty {  // Delete, Forward Delete
            deleteSelected()
        } else if event.keyCode == 53 {
            picked = []
            // Arc: Escape with a tool in hand goes back to the pointer.
            if tool != .pointer { onToolKey(.pointer) }
        } else if let picked = Easel.Tool.picked(byKey: event.charactersIgnoringModifiers ?? "",
                                                 command: event.modifierFlags.contains(.command),
                                                 control: event.modifierFlags.contains(.control),
                                                 option: event.modifierFlags.contains(.option)) {
            onToolKey(picked)
        } else {
            super.keyDown(with: event)
        }
    }

    /// A capture sent here from a page (the capture menu's row for this easel): on the canvas at
    /// once, picked, and in view.
    func insert(_ item: Easel.Item) {
        commit(L10n.tr("Add Capture")) { $0.items.append(item) }
        selected = item.id
        scrollToVisible(rect(item.frame).insetBy(dx: -40, dy: -40))
    }

    func deleteSelected() {
        let ids = picked
        guard !ids.isEmpty else { return }
        for id in ids { texts.removeValue(forKey: id)?.removeFromSuperview() }
        picked = []
        commit(L10n.tr("Delete")) { $0.items.removeAll { ids.contains($0.id) } }
    }

    /// Edit ▸ Select All (⌘A) on the canvas: every item (#580).
    override func selectAll(_ sender: Any?) {
        window?.makeFirstResponder(self)
        picked = document.items.map(\.id)
    }

    // MARK: Menus (Arc's EaselObjectMenuProvider and EaselCanvasMenuProvider)

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = point(event)
        if let hit = document.item(at: p) {
            // A right click on one of several picked items acts on them all (#580).
            if !picked.contains(hit.id) { selected = hit.id }
            return objectMenu(for: hit)
        }
        picked = []
        return canvasMenu(at: NSPoint(x: p.x, y: p.y))
    }

    private func add(_ menu: NSMenu, _ title: String, key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, enabled: Bool = true, _ run: @escaping () -> Void) {
        let item = EaselMenuItem(title: title, run: run)
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.isEnabled = enabled
        menu.addItem(item)
    }

    /// Arc 1.172.2's object menu (EaselObjectMenuProvider, read over AX 11 Nov 2026): Bring to Front,
    /// Send to Back, Delete, —, Cut, Copy, Paste, —, Duplicate. Its other rows (alt text, the easel's
    /// thumbnail, a capture's address) follow for the kinds they belong to.
    /// With several items picked (#580) the rows act on them all, and the rows for one kind are left out.
    func objectMenu(for item: Easel.Item) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let id = item.id
        let group = picked.count > 1 && picked.contains(id) ? picked : [id]
        add(menu, L10n.tr("Bring to Front"), enabled: !document.isFront(group)) { [weak self] in self?.commit(L10n.tr("Bring to Front")) { $0.bringToFront(group) } }
        add(menu, L10n.tr("Send to Back"), enabled: !document.isBack(group)) { [weak self] in self?.commit(L10n.tr("Send to Back")) { $0.sendToBack(group) } }
        add(menu, L10n.tr("Delete")) { [weak self] in self?.deleteSelected() }
        menu.addItem(.separator())
        add(menu, L10n.tr("Cut"), key: "x") { [weak self] in self?.cut(nil) }
        add(menu, L10n.tr("Copy"), key: "c") { [weak self] in self?.copy(nil) }
        add(menu, L10n.tr("Paste"), key: "v", enabled: canPaste) { [weak self] in self?.paste(nil) }
        menu.addItem(.separator())
        add(menu, L10n.tr("Duplicate")) { [weak self] in self?.duplicateSelected() }
        var extra: [() -> Void] = []
        guard group.count == 1 else { return menu }
        switch item.kind {
        case .capture(let c):
            if c.canGoLive {
                if c.live == true {
                    extra.append { self.add(menu, L10n.tr("Show Screenshot")) { [weak self] in self?.setLive(false, for: id) } }
                } else {
                    extra.append { self.add(menu, L10n.tr("Show Live Website")) { [weak self] in self?.confirmLive(id) } }
                }
            }
            extra.append {
                self.add(menu, L10n.tr("Copy Capture URL")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CleanURL.withoutTrackers(c.url), forType: .string)
                }
            }
        case .image:
            extra.append { self.add(menu, item.altText == nil ? L10n.tr("Add Alt Text…") : L10n.tr("Edit Alt Text…")) { [weak self] in self?.editAltText(id) } }
        default:
            break
        }
        if Easel.canBeThumbnail(item.kind) {
            if document.thumbnail == id {
                extra.append { self.add(menu, L10n.tr("Reset to Default Thumbnail")) { [weak self] in self?.commit(L10n.tr("Reset Thumbnail")) { $0.thumbnail = nil } } }
            } else {
                extra.append { self.add(menu, L10n.tr("Set as Easel Thumbnail")) { [weak self] in self?.commit(L10n.tr("Set Thumbnail")) { $0.thumbnail = id } } }
            }
        }
        if !extra.isEmpty {
            menu.addItem(.separator())
            for row in extra { row() }
        }
        return menu
    }

    var canPaste: Bool {
        let pb = NSPasteboard.general
        return pb.data(forType: .craEaselItems) != nil || NSImage.canInit(with: pb)
            || (pb.string(forType: .string)).flatMap(Easel.webAddress) != nil
    }

    func canvasMenu(at p: NSPoint) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        add(menu, L10n.tr("Paste"), key: "v", enabled: canPaste) { [weak self] in self?.paste(nil) }
        menu.addItem(.separator())
        let palettes = NSMenu()
        let current: Easel.Palette = document.palette == .chill ? .chill : .vibrant
        for palette in Easel.Palette.menu {
            let row = EaselMenuItem(title: palette.title) { [weak self] in
                self?.commit(L10n.tr("Change Palette")) { $0.palette = palette == .vibrant ? nil : palette }
            }
            row.state = current == palette ? .on : .off
            palettes.addItem(row)
        }
        let paletteRow = NSMenuItem(title: L10n.tr("Color Palette"), action: nil, keyEquivalent: "")
        paletteRow.submenu = palettes
        menu.addItem(paletteRow)
        menu.addItem(.separator())
        let guidesRow = EaselMenuItem(title: L10n.tr("Use Alignment Guides")) { Self.usesGuides.toggle() }
        guidesRow.state = Self.usesGuides ? .on : .off
        menu.addItem(guidesRow)
        return menu
    }

    static func shadeName(_ shade: Easel.Shade) -> String {
        switch shade {
        case .black: L10n.tr("Black")
        case .gray: L10n.tr("Gray")
        case .white: L10n.tr("White")
        case .pink: L10n.tr("Pink")
        case .red: L10n.tr("Red")
        case .yellow: L10n.tr("Yellow")
        case .lightGreen: L10n.tr("Light Green")
        case .darkGreen: L10n.tr("Dark Green")
        case .lightBlue: L10n.tr("Light Blue")
        case .darkBlue: L10n.tr("Dark Blue")
        case .purple: L10n.tr("Purple")
        }
    }

    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            color.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill()
            NSColor(white: 0.5, alpha: 0.5).setStroke()
            NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
            return true
        }
    }

    /// Arc's dialog before a capture shows the live site (easel.liveWebCardEduDialogSeen: asked once).
    static let liveToldKey = "easelLiveCaptureTold"
    /// Whether it was asked. A scripted Cra (scenarios, CRA_COMMAND_FILE) shares the installed Cra's defaults, so it
    /// keeps this in memory: every run is asked afresh and the user's own answer stays as it was.
    private static let scripted = ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"] != nil
    private static var scriptedLiveTold = false
    static var liveTold: Bool {
        get { scripted ? scriptedLiveTold : UserDefaults.standard.bool(forKey: liveToldKey) }
        set { if scripted { scriptedLiveTold = newValue } else { UserDefaults.standard.set(newValue, forKey: liveToldKey) } }
    }
    func confirmLive(_ id: UUID) {
        guard !Self.liveTold, let window, let ask = EaselHooks.askLive else { setLive(true, for: id); return }
        ask(window) { [weak self] yes in
            guard yes else { return }
            Self.liveTold = true
            self?.setLive(true, for: id)
        }
    }

    /// Arc's Add Alt Text… / Edit Alt Text…: a picture's description for VoiceOver.
    func editAltText(_ id: UUID) {
        guard let window, let i = document.items.firstIndex(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = L10n.tr("Alt Text")
        alert.informativeText = L10n.tr("Describe this image for people who can't see it.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = document.items[i].altText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.tr("Save"))
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, let i = self.document.items.firstIndex(where: { $0.id == id }) else { return }
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            self.commit(L10n.tr("Edit Alt Text")) { $0.items[i].altText = text.isEmpty ? nil : text }
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return history.canUndo
        case #selector(redo(_:)): return history.canRedo
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)): return !picked.isEmpty
        case #selector(selectAll(_:)): return !document.items.isEmpty
        case #selector(paste(_:)): return canPaste
        default: return true
        }
    }

    /// cra://debug?easelPick=<n>: the n-th item picked, as a click picks it.
    func pick(index n: Int) -> Easel.Item? {
        guard document.items.indices.contains(n) else { return nil }
        selected = document.items[n].id
        return document.items[n]
    }

    /// cra://debug?easelDraw=1: a rectangle, an ellipse, an arrow and a stroke, each a step of its own.
    func debugDraw() {
        let y = 220.0
        for (tool, a, b) in [(Easel.Tool.rectangle, Easel.Point(120, y), Easel.Point(300, y + 120)), (.ellipse, .init(340, y), .init(500, y + 120)),
                             (.arrow, .init(540, y + 120), .init(700, y))] {
            if let item = Easel.Item.drawn(tool, from: a, to: b) { commit(L10n.tr("Draw")) { $0.items.append(item) } }
        }
        let wave = (0...20).map { Easel.Point(740 + Double($0) * 8, y + 60 + sin(Double($0) / 2) * 40) }
        if let item = Easel.freehand(wave) { commit(L10n.tr("Draw")) { $0.items.append(item) } }
    }

    // MARK: Live captures

    /// Live pages for the captures that show one, while the easel is on screen: in a window and not hidden. A hidden
    /// tab stays in its window, so its live pages kept taking a picture of their page every second. A paused card keeps
    /// its last picture until its page is back.
    func syncLives() {
        let live: [UUID: Easel.Capture] = Dictionary(uniqueKeysWithValues: document.items.compactMap { item in
            if case .capture(let c) = item.kind, c.live == true, c.canGoLive { return (item.id, c) }
            return nil
        })
        let wanted = window == nil || isHiddenOrHasHiddenAncestor ? [:] : live
        for (id, page) in lives where wanted[id] == nil {
            page.close()
            lives[id] = nil
        }
        for id in liveImages.keys where live[id] == nil {
            liveImages[id] = nil
            needsDisplay = true
        }
        for (id, capture) in wanted where lives[id] == nil {
            guard let live = EaselHooks.live?(capture, profilePath) else { continue }
            live.onFrame = { [weak self] image in
                guard let self, self.lives[id] != nil else { return }
                self.liveImages[id] = image
                self.liveFrameCount += 1
                if let item = self.item(id) { self.setNeedsDisplay(self.rect(item.frame).insetBy(dx: -2, dy: -2)) }
            }
            live.isSeen = { [weak self] in self.map { $0.windowIsSeen($0) && $0.isInView(id) } == true }
            live.onFail = { [weak self] in
                guard let self else { return }
                self.lives[id] = nil
                self.liveImages[id] = nil
                self.needsDisplay = true
            }
            lives[id] = live
        }
    }

    /// Whether the window can be seen. The harness stands in for it: its window never is.
    var windowIsSeen: (EaselSheetView) -> Bool = { $0.window?.occlusionState.contains(.visible) == true }

    /// Whether any of an item is in the part of the canvas the pane shows.
    func isInView(_ id: UUID) -> Bool { item(id).map { rect($0.frame).intersects(visibleRect) } == true }

    // A tab's page moves between its pane and the window's hidden pages by leaving its window and coming back in the
    // same turn (BrowserManager.show): live pages follow once the move has settled, not at each step. They were closed
    // and made again at every tab switch, 50 ms on the main thread (the easel scenario's budget).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncLivesSoon()
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncLivesSoon()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncLivesSoon()
    }

    private var livesSyncQueued = false

    private func syncLivesSoon() {
        guard !livesSyncQueued else { return }
        livesSyncQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.livesSyncQueued = false
            self.syncLives()
        }
    }

    /// Live pages running now, for cra://debug?easelLives=.
    var liveCount: Int { lives.count }

    func closeLives() {
        for live in lives.values { live.close() }
        lives = [:]
        liveImages = [:]
    }

    /// A button on a capture's hover bar, pressed.
    func pressCaptureButton(_ button: Easel.CaptureBarButton, on id: UUID, capture c: Easel.Capture) {
        switch button {
        case .open: EaselHooks.openURL?(c.url)
        case .showLive: confirmLive(id)
        case .showScreenshot: setLive(false, for: id)
        }
    }

    /// Arc's "Replace this screenshot with the live website?" and back.
    func setLive(_ live: Bool, for id: UUID) {
        guard let i = document.items.firstIndex(where: { $0.id == id }), case .capture(var c) = document.items[i].kind else { return }
        c.live = live ? true : nil
        commit(live ? L10n.tr("Show Live Website") : L10n.tr("Show Screenshot")) { $0.items[i].kind = .capture(c) }
    }

    // MARK: Copy and paste (Arc's object menu: Cut, Copy, Paste, Duplicate)

    @objc func copy(_ sender: Any?) {
        // Every picked item, bottom to top (#580).
        let items = document.items.filter { picked.contains($0.id) }
        guard let item = items.first, let data = try? JSONEncoder().encode(EaselClip(easel: document.id, items: items)) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        // Cra's own type for pasting on an easel, and what other apps can take (for one item).
        var other: [NSPasteboard.PasteboardType: Data] = [:]
        if items.count == 1 {
            switch item.kind {
            case .link(let l): other[.string] = Data(l.url.utf8); other[.URL] = Data(l.url.utf8)
            case .capture(let c): other[.png] = pictureData(c.image)
            case .image(let f): other[.png] = pictureData(f)
            case .text(let s, _): other[.string] = Data(s.utf8)
            default: break
            }
        }
        pb.declareTypes([.craEaselItems] + Array(other.keys), owner: nil)
        pb.setData(data, forType: .craEaselItems)
        for (type, value) in other { pb.setData(value, forType: type) }
    }

    @objc func cut(_ sender: Any?) {
        guard !picked.isEmpty else { return }
        copy(sender)
        deleteSelected()
    }

    @objc func delete(_ sender: Any?) { deleteSelected() }

    private func picturesURL(_ file: String) -> URL { EaselFiles.pictures(document.id).appendingPathComponent(file) }

    private func pictureData(_ file: String) -> Data? {
        if let data = try? Data(contentsOf: picturesURL(file)) { return data }
        return images[file].flatMap(EaselImageEncoding.pngData(from:))
    }

    /// Paste: easel items copied in Cra, else a web address as a link card, else a picture.
    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: .craEaselItems), let clip = try? JSONDecoder().decode(EaselClip.self, from: data) {
            pasteItems(clip)
            return
        }
        if let text = pb.string(forType: .string) ?? pb.string(forType: .URL), let url = Easel.webAddress(text) {
            addLink(url, title: nil, at: nil)
            return
        }
        guard let image = NSImage(pasteboard: pb) else { return }
        addPicture(image, at: nil)
    }

    private func pasteItems(_ clip: EaselClip) {
        // Pictures come along from the easel they were copied from.
        let from = EaselFiles.pictures(clip.easel), to = EaselFiles.pictures(document.id)
        func carry(_ file: String) -> String {
            guard clip.easel != document.id else { return file }
            let name = UUID().uuidString + "." + (file as NSString).pathExtension
            try? FileManager.default.copyItem(at: from.appendingPathComponent(file), to: to.appendingPathComponent(name))
            return name
        }
        let visible = enclosingScrollView?.documentVisibleRect ?? bounds
        var pasted: [Easel.Item] = []
        // Any app can write the pasteboard: an item naming a picture by a path is left out.
        let items = clip.items.filter { Easel.files(of: $0).allSatisfy(Easel.isPlainFileName) }
        // A copy pasted where its original is shows beside it; on another easel, in view. Several
        // items keep their places among themselves (#580).
        var shift: Easel.Point?
        if let box = Easel.bounds(of: items.map(\.frame)), clip.easel != document.id || !visible.intersects(rect(box)) {
            shift = .init(visible.midX - box.width / 2 - box.x, visible.midY - box.height / 2 - box.y)
        }
        for item in items {
            var copy = Easel.copy(of: item)
            if let shift { copy = Easel.copy(of: item, offset: 0).moved(by: shift) }
            switch copy.kind {
            case .image(let f): copy.kind = .image(file: carry(f))
            case .capture(var c): c.image = carry(c.image); copy.kind = .capture(c)
            case .link(var l): l.image = l.image.map(carry); l.icon = l.icon.map(carry); copy.kind = .link(l)
            default: break
            }
            pasted.append(copy)
        }
        commit(L10n.tr("Paste")) { $0.items.append(contentsOf: pasted) }
        for item in pasted { if case .text = item.kind { addTextField(for: item) } }
        picked = pasted.map(\.id)
    }

    /// Arc's Duplicate button: a copy of each picked item, 20 pt down and right, picked.
    func duplicateSelected() {
        let items = document.items.filter { picked.contains($0.id) }
        guard !items.isEmpty else { return }
        let easelID = document.id
        let folder = EaselFiles.picturesFolder(easelID)
        func clone(_ file: String) -> String {
            let name = UUID().uuidString + "." + (file as NSString).pathExtension
            if let cached = images[file] { images[name] = cached }
            if let pending = pendingWrites[file] {
                let sourceURL = folder.appendingPathComponent(file)
                let destinationURL = folder.appendingPathComponent(name)
                let task = Task.detached(priority: .userInitiated) { [weak self] in
                    await pending.value
                    guard await MainActor.run(body: { !EaselFiles.deleted.contains(easelID) }) else { return }
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                    await MainActor.run { [weak self] in self?.pendingWrites[name] = nil }
                }
                pendingWrites[name] = task
            } else {
                let pics = EaselFiles.pictures(easelID)
                try? FileManager.default.copyItem(at: pics.appendingPathComponent(file), to: pics.appendingPathComponent(name))
            }
            return name
        }
        let copies = items.map { item in
            var copy = Easel.copy(of: item)
            switch item.kind {
            case .image(let file): copy.kind = .image(file: clone(file))
            case .capture(var c): c.image = clone(c.image); copy.kind = .capture(c)
            default: break
            }
            return copy
        }
        commit(L10n.tr("Duplicate")) { $0.items.append(contentsOf: copies) }
        for copy in copies { if case .text = copy.kind { addTextField(for: copy) } }
        picked = copies.map(\.id)
    }

    func addPictureFromFile() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            self.addPictures(from: panel.urls, at: nil)
        }
    }

    private func addPictures(from urls: [URL], at point: NSPoint?) {
        guard !urls.isEmpty else { return }
        let easelID = document.id
        let folder = EaselFiles.picturesFolder(easelID)
        Task.detached(priority: .userInitiated) { [weak self] in
            for url in urls {
                guard let imported = EaselImageEncoding.loadImage(from: url) else { continue }
                guard await MainActor.run(body: { !EaselFiles.deleted.contains(easelID) }) else { return }
                let name = UUID().uuidString + ".png"
                let destination = folder.appendingPathComponent(name)
                guard EaselImageEncoding.persist(imported, to: destination) else { continue }
                await MainActor.run { [weak self] in
                    guard let self, self.document.id == easelID, !EaselFiles.deleted.contains(easelID) else { return }
                    let image = NSImage(cgImage: imported.cgImage, size: imported.pointSize)
                    self.placePicture(image, name: name, at: point)
                }
            }
        }
    }

    private func addPicture(_ image: NSImage, at point: NSPoint?) {
        guard !EaselFiles.deleted.contains(document.id) else { return }
        let name = UUID().uuidString + ".png"
        let easelID = document.id
        let folder = EaselFiles.picturesFolder(easelID)
        let destination = folder.appendingPathComponent(name)
        let pointSize = image.size
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let fallbackData: Data? = cgImage == nil ? EaselImageEncoding.pngData(from: image) : nil
        guard cgImage != nil || fallbackData != nil else { return }
        placePicture(image, name: name, at: point)
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let data = cgImage.flatMap { EaselImageEncoding.pngData(from: $0, pointSize: pointSize) } ?? fallbackData
            if let data {
                guard await MainActor.run(body: { !EaselFiles.deleted.contains(easelID) }) else {
                    await MainActor.run { [weak self] in self?.pendingWrites[name] = nil }
                    return
                }
                _ = EaselImageEncoding.writePNGData(data, to: destination)
            }
            await MainActor.run { [weak self] in self?.pendingWrites[name] = nil }
        }
        pendingWrites[name] = task
    }

    private func placePicture(_ image: NSImage, name: String, at point: NSPoint?) {
        let scale = min(1, 420 / max(image.size.width, image.size.height, 1))
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let visible = enclosingScrollView?.documentVisibleRect ?? bounds
        let center = point ?? NSPoint(x: visible.midX, y: visible.midY)
        let item = Easel.Item(kind: .image(file: name), frame: .init(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                                                     width: size.width, height: size.height))
        images[name] = image
        commit(L10n.tr("Add Image")) { $0.items.append(item) }
        selected = item.id
    }

    /// A link card for `url` (Arc's LinkData): placed at once, its title, text and picture filled in
    /// when the page's og: tags arrive.
    func addLink(_ url: String, title: String?, at point: NSPoint?) {
        let size = Easel.linkCardSize
        let visible = enclosingScrollView?.documentVisibleRect ?? bounds
        let center = point ?? NSPoint(x: visible.midX, y: visible.midY)
        let item = Easel.Item(kind: .link(Easel.Link(url: url, title: title)),
                              frame: .init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height))
        commit(L10n.tr("Add Link")) { $0.items.append(item) }
        selected = item.id
        let easel = document.id
        EaselHooks.fetchLink?(url) { [weak self] meta, picture, icon in
            // Deleted meanwhile: filling the card in would make the easel again.
            guard let self, self.document.id == easel, !EaselFiles.deleted.contains(easel),
                  let i = self.document.items.firstIndex(where: { $0.id == item.id }),
                  case .link(var link) = self.document.items[i].kind else { return }
            link.title = meta?.title ?? link.title
            link.summary = meta?.summary
            @MainActor func keep(_ data: Data?) -> String? {
                guard let data else { return nil }
                let name = UUID().uuidString + ".img"
                return (try? data.write(to: EaselFiles.pictures(easel).appendingPathComponent(name))) != nil ? name : nil
            }
            link.image = keep(picture) ?? link.image
            link.icon = keep(icon) ?? link.icon
            // Filling the card in isn't a step of its own: the step that added it covers it.
            self.document.items[i].kind = .link(link)
            self.needsDisplay = true
            self.onChange(self.document)
        }
    }

    // Pictures, image files, web addresses and sidebar tabs dropped on the canvas.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let at = convert(sender.draggingLocation, from: nil)
        let pb = sender.draggingPasteboard
        if let data = pb.data(forType: .easelSidebarRow), let tab = EaselHooks.sidebarLink?(data) {
            addLink(tab.url, title: tab.title, at: at)
            return true
        }
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL] ?? []
        if !urls.isEmpty {
            addPictures(from: urls, at: at)
            return true
        }
        if let image = NSImage(pasteboard: pb) {
            addPicture(image, at: at)
            return true
        }
        let web = (pb.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.absoluteString) + [pb.string(forType: .string)].compactMap { $0 }
        if let url = web.lazy.compactMap(Easel.webAddress).first {
            addLink(url, title: nil, at: at)
            return true
        }
        return false
    }

    // MARK: Text

    /// The Aa pill beside the picked text box or title, as Arc's (#2243): 14 pt clear of it, centred on a one-line box,
    /// level with the top of a taller one (`Easel.SizePill`). The view is the body and its point toward the box.
    private func placeSizePill() {
        placeColorPicker()
        let box: Easel.Rect
        if titlePicked {
            let b = titleBox
            box = Easel.Rect(x: b.minX, y: b.minY, width: b.width, height: b.height)
        } else if let id = selected, let item = document.items.first(where: { $0.id == id }), case .text = item.kind {
            box = item.frame
        } else {
            sizePill.isHidden = true
            return
        }
        sizePill.isHidden = false
        let body = Easel.SizePill.frame(beside: box)
        sizePill.frame = NSRect(x: body.x, y: body.y, width: body.width + Easel.SizePill.pointDepth, height: body.height)
    }

    /// The colour picker sits over the picked shapes, or the picked text, when it applies to every pick
    /// (Easel.pickerApplies; not while one is being dragged or drawn). Several show the colour they share, if they do.
    private func placeColorPicker() {
        let items = document.items.filter { picked.contains($0.id) }
        // Text on a capture is always white on its band, so Arc shows it no colours.
        let onlyText = items.allSatisfy { if case .text = $0.kind { return true } else { return false } }
        guard tool == .pointer, !items.isEmpty, !(editsImage && onlyText), Easel.pickerApplies(to: items.map(\.kind)),
              let box = Easel.bounds(of: items.map(\.frame)) else { colorPicker.isHidden = true; return }
        let shades = Set(items.map { $0.shade ?? ($0.color == nil ? Easel.defaultShade($0.kind) : nil) })
        colorPicker.palette = document.palette
        colorPicker.current = shades.count == 1 ? shades.first! : nil
        let outlines = Set(items.map { $0.outlined == true })
        colorPicker.offersFill = Easel.offersFill(to: items.map(\.kind), editsImage: editsImage)
        colorPicker.outlined = outlines.count == 1 ? outlines.first : nil
        colorPicker.frame = EaselColorPicker.frame(over: rect(box), offersFill: colorPicker.offersFill)
        colorPicker.isHidden = false
    }

    /// A colour from the picker for the picked shapes and text (#658).
    func setShade(_ shade: Easel.Shade) {
        let ids = picked
        guard !ids.isEmpty else { return }
        commit(L10n.tr("Change Color")) {
            for i in $0.items.indices where ids.contains($0.items[i].id) { $0.items[i].shade = shade; $0.items[i].color = nil }
        }
        for item in document.items where ids.contains(item.id) { texts[item.id]?.textColor = textColor(of: item) }
        placeColorPicker()
    }

    /// Filled or Outline from the picker, for the picked circles and rectangles and the ones drawn next (#2154).
    func setOutlined(_ outlined: Bool) {
        let ids = picked
        guard !ids.isEmpty else { return }
        drawsOutlined = outlined
        commit(L10n.tr("Change Fill")) {
            for i in $0.items.indices where ids.contains($0.items[i].id) { $0.items[i].outlined = outlined ? true : nil }
        }
        placeColorPicker()
    }

    /// A new circle or rectangle in the image editor has the fill last picked there.
    private func outlinedAsLast(_ item: Easel.Item) -> Easel.Item {
        guard drawsOutlined, Easel.offersFill(to: [item.kind], editsImage: editsImage) else { return item }
        var item = item
        item.outlined = true
        return item
    }

    /// A text's colour: its shade in the easel's palette (#658), else the canvas's ink (white, black in Light).
    private func textColor(of item: Easel.Item) -> NSColor {
        if editsImage { return .white }
        return item.shade.map { Self.color($0, palette: document.palette, dark: Self.dark) } ?? Self.ink
    }

    /// cra://debug?easelLook: the title's colour.
    var debugTitleColor: NSColor? { title.textColor }

    /// The sheet in the appearance its colours are for, whatever its window's: macOS draws "Untitled Easel" and an empty text
    /// box's words in the view's own, see-through black in a light window over a dark canvas.
    private func matchAppearance() { appearance = NSAppearance(named: Self.dark ? .darkAqua : .aqua) }

    /// The app's appearance changed (#1042): the title, the texts and the shapes take the other palette.
    func appearanceChanged() {
        matchAppearance()
        title.textColor = Self.ink
        for item in document.items { texts[item.id]?.textColor = textColor(of: item) }
        sizePill.needsDisplay = true  // white in Light, black in Dark (#2243)
        needsDisplay = true
    }

    /// Scenarios: the caret in the title, its text replaced by `text` (- clears it), then what it shows: "typed=<text|->
    /// words=#RRGGBB@0.55 caret=<pt from where the words start> centred=<0|1> dark=<0|1>".
    func debugTitle(_ text: String) -> String {
        window?.makeFirstResponder(title)
        guard let editor = title.currentEditor() as? NSTextView else { return "no editor" }
        editor.selectAll(nil)
        if text == "-" { editor.deleteBackward(nil) } else { editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        let typed = editor.string
        let shown = typed.isEmpty ? title.placeholderString ?? "" : typed
        var ink: NSColor?
        title.effectiveAppearance.performAsCurrentDrawingAppearance {
            ink = (typed.isEmpty ? NSColor.placeholderTextColor : title.textColor)?.usingColorSpace(.sRGB)
        }
        let hex = ink.map { String(format: "#%02X%02X%02X@%.2f", Int(($0.redComponent * 255).rounded()), Int(($0.greenComponent * 255).rounded()),
                                   Int(($0.blueComponent * 255).rounded()), $0.alphaComponent) } ?? "-"
        let caret = window.map { w in
            convert(w.convertFromScreen(editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)), from: nil).minX
        } ?? 0
        let start = titleBox.midX - Self.width(of: shown, font: title.font) / 2
        let centred = abs(title.frame.midX - titleBox.midX) < 1
        return "typed=\(typed.isEmpty ? "-" : typed) words=\(hex) caret=\(Int((caret - start).rounded())) centred=\(centred ? 1 : 0) dark=\(Self.dark ? 1 : 0)"
    }

    /// Scenarios (#658): the first text box picked, the picker's colour `name` applied as a click on its dot
    /// does, then "easel text color: picker=1 shade=red ink=#RRGGBB" (picker: whether it showed over the text).
    func debugTextColor(_ name: String) -> String {
        func firstText() -> Easel.Item? { document.items.first { if case .text = $0.kind { return true } else { return false } } }
        if firstText() == nil {
            let text = Easel.Item(kind: .text("Colour me", size: 24), frame: .init(x: 120, y: 420, width: 240, height: 40))
            commit(L10n.tr("Text")) { $0.items.append(text) }
            addTextField(for: text)
        }
        guard let item = firstText() else { return "no text" }
        picked = [item.id]
        selected = item.id
        placeColorPicker()
        let shown = !colorPicker.isHidden
        if let shade = Easel.Shade(rawValue: name) { setShade(shade) }
        let ink = texts[item.id]?.textColor?.usingColorSpace(.sRGB).map { c in
            String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
        } ?? "-"
        let shade = document.items.first { $0.id == item.id }?.shade.map(\.rawValue) ?? "none"
        return "picker=\(shown ? 1 : 0) shade=\(shade) ink=\(ink)"
    }

    /// Scenarios (#2154): a text box in the middle of a capture, `text` typed in it as the keyboard does.
    func debugType(_ text: String) {
        startText(at: .init(Double(bounds.midX) - 140, Double(bounds.midY)))
        (window?.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Scenarios (#2154): the last text box's frame, font size and band: "text=60,85 283x58 size=24 band=43,0 197x58".
    var debugText: String {
        guard let item = document.items.last(where: { if case .text = $0.kind { return true } else { return false } }), let field = texts[item.id] else { return "text=none" }
        func words(_ r: NSRect) -> String { "\(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))" }
        let band = (field as? EaselCaptureTextField).map { words($0.band.boundingBoxOfPath) } ?? "none"
        return "text=\(words(field.frame)) size=\(Int(field.font?.pointSize ?? 0)) band=\(band)"
    }

    /// Arc's four looks for the Aa button (Easel.FontStyle) in macOS's own designs.
    static func font(_ style: Easel.FontStyle?, size: Double, title: Bool) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: title ? .bold : .medium)
        switch style ?? .standard {
        case .standard: return base
        case .serif:
            let regular = NSFont.systemFont(ofSize: size, weight: .regular)
            return regular.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? regular
        case .wide: return NSFont.systemFont(ofSize: size, weight: .heavy, width: .expanded)
        case .mono: return NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        }
    }

    /// A text box's font: on a capture Arc's looks are bold (#2154).
    private func textFont(_ style: Easel.FontStyle?, size: Double) -> NSFont { Self.font(style, size: size, title: editsImage) }

    /// The room beside a text box's text in its box.
    private var textPadding: Double { editsImage ? 2 * Double(Easel.CaptureText.padding) : Easel.textPadding }

    private func cycleSelectedStyle() {
        if titlePicked {
            commit(L10n.tr("Change Font")) { $0.titleStyle = ($0.titleStyle ?? .standard).next }
            styleTitle()
            return
        }
        guard let id = selected, let i = document.items.firstIndex(where: { $0.id == id }), case .text(_, let size) = document.items[i].kind else { return }
        commit(L10n.tr("Change Font")) { $0.items[i].style = ($0.items[i].style ?? .standard).next }
        texts[id]?.font = textFont(document.items[i].style, size: size)
        refitText(id, record: false)
    }

    private func resizeSelectedText(by step: Double) {
        if titlePicked {
            let new = min(96, max(14, (document.titleSize ?? 34) + step))
            commit(L10n.tr("Change Text Size")) { $0.titleSize = new }
            styleTitle()
            return
        }
        guard let id = selected, let i = document.items.firstIndex(where: { $0.id == id }),
              case .text(let string, let size) = document.items[i].kind else { return }
        let new = min(96, max(10, size + step))
        let frame = fittedTextFrame(document.items[i], string: string, size: new)
        commit(L10n.tr("Change Text Size")) {
            $0.items[i].kind = .text(string, size: new)
            $0.items[i].frame = frame
        }
        texts[id]?.font = textFont(document.items[i].style, size: new)
        texts[id]?.frame = rect(document.items[i].frame)
        placeSizePill()
    }

    /// A new text box at `p`, picked and ready to type: the Text tool's click, or a double-click on empty canvas (#2244).
    private func startText(at p: Easel.Point) {
        let font = textFont(nil, size: Easel.CaptureText.size)
        let item = editsImage
            ? Easel.CaptureText.newText(at: p, placeholder: Self.width(of: Easel.textPlaceholder, font: font),
                                        lineHeight: Double(NSLayoutManager().defaultLineHeight(for: font).rounded(.up)))
            : Easel.newText(at: p)
        commit(L10n.tr("Add Text")) { $0.items.append(item) }
        addTextField(for: item)
        selected = item.id
        window?.makeFirstResponder(texts[item.id])
    }

    private func addTextField(for item: Easel.Item) {
        guard case .text(let string, let size) = item.kind else { return }
        // On a capture the text sits on Arc's black band (#2154).
        let f = editsImage ? EaselCaptureTextField(string: string) : EaselTextField(string: string)
        let id = item.id
        f.onFocus = { [weak self] in self?.selected = id }
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = textFont(item.style, size: size)
        f.textColor = textColor(of: item)
        f.placeholderString = Easel.textPlaceholder
        (f as? EaselCaptureTextField)?.fitWords()
        // Several lines that wrap in the box, as Arc's (#580).
        f.usesSingleLineMode = false
        f.cell?.wraps = true
        f.cell?.isScrollable = false
        f.lineBreakMode = .byWordWrapping
        f.maximumNumberOfLines = 0
        f.delegate = self
        f.identifier = NSUserInterfaceItemIdentifier(item.id.uuidString)
        f.frame = rect(item.frame)
        addSubview(f)
        texts[item.id] = f
    }

    /// A text box being typed in is the picked one: its size pill shows.
    func controlTextDidBeginEditing(_ obj: Notification) {
        guard let f = obj.object as? NSTextField else { return }
        // A whole typing session is one undo step.
        history.record(document, L10n.tr("Typing"))
        if f === title { selected = nil; titlePicked = true; return }
        guard let id = f.identifier.flatMap({ UUID(uuidString: $0.rawValue) }) else { return }
        selected = id
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        var key = EaselTextKey(command: NSStringFromSelector(commandSelector))
        // The title is one line: Return ends it.
        if control === title, key == .newline { key = .finish }
        switch key {
        case .pass: return false
        case .newline:
            // A text box's Return and ⇧Return start a line (#580).
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        case .finish:
            window?.makeFirstResponder(self)
            titlePicked = false
            return true
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField else { return }
        if f === title {
            let name = f.stringValue
            commit(record: false) { $0.title = name.isEmpty ? L10n.tr("Untitled Easel") : name }
            placeTitle()
            return
        }
        guard let id = f.identifier.flatMap({ UUID(uuidString: $0.rawValue) }),
              let i = document.items.firstIndex(where: { $0.id == id }), case .text(_, let size) = document.items[i].kind else { return }
        // An editable field has no intrinsic width, so the box stayed 240 pt and cut the rest off (#580).
        let frame = fittedTextFrame(document.items[i], string: f.stringValue, size: size)
        commit(record: false) {
            $0.items[i].kind = .text(f.stringValue, size: size)
            $0.items[i].frame = frame
        }
        f.frame = rect(frame)
        (f as? EaselCaptureTextField)?.fitWords()
        placeSizePill()
    }

    /// The boxes nothing was typed in: they don't go into a capture (#2154).
    func dropEmptyTexts() {
        let empty = document.items.filter { if case .text("", _) = $0.kind { return true } else { return false } }.map(\.id)
        guard !empty.isEmpty else { return }
        for id in empty { texts[id]?.removeFromSuperview(); texts[id] = nil }
        commit(record: false) { $0.items.removeAll { empty.contains($0.id) } }
    }

    /// The widest line of a text box's text, unwrapped, in its font; 0 for anything else.
    private func longestLine(_ item: Easel.Item) -> Double {
        guard case .text(let string, let size) = item.kind else { return 0 }
        let attrs: [NSAttributedString.Key: Any] = [.font: textFont(item.style, size: size)]
        return Double(string.components(separatedBy: "\n").map { ($0 as NSString).size(withAttributes: attrs).width }.max() ?? 0)
    }

    /// How tall a text box's text is without the empty lines at its end (`Easel.visibleText`), laid out at its width.
    private func visibleHeight(_ item: Easel.Item) -> Double {
        guard case .text(let string, let size) = item.kind else { return 0 }
        let attrs: [NSAttributedString.Key: Any] = [.font: textFont(item.style, size: size)]
        let bounds = NSSize(width: max(1, item.frame.width - textPadding), height: .greatestFiniteMagnitude)
        let text = Easel.visibleText(string) as NSString
        let height = Double(text.boundingRect(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs).height) + 4
        return Easel.textHeight(wrappedHeight: height, size: size)
    }

    /// `item`'s frame fitted to `string` at `size` in its font: as wide as its longest line up to Easel's
    /// widest text (#580), or the width a drag set (#680), wrapped there, and as tall as its lines.
    private func fittedTextFrame(_ item: Easel.Item, string: String, size: Double) -> Easel.Rect {
        let attrs: [NSAttributedString.Key: Any] = [.font: textFont(item.style, size: size)]
        let longest = string.components(separatedBy: "\n").map { ($0 as NSString).size(withAttributes: attrs).width }.max() ?? 0
        // A last empty line counts: it is where the caret is after Return.
        let measured = (string.isEmpty || string.hasSuffix("\n") ? string + " " : string) as NSString
        let width = Easel.textBoxWidth(item, longestLine: Double(longest))
        let bounds = NSSize(width: width - textPadding, height: .greatestFiniteMagnitude)
        let wrappedHeight = Double(measured.boundingRect(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs).height) + 4
        // On a capture the box is as tall as its band.
        let height = editsImage ? (wrappedHeight - 4).rounded(.up) : Easel.textHeight(wrappedHeight: wrappedHeight, size: size)
        return Easel.Rect(x: item.frame.x, y: item.frame.y, width: width, height: height)
    }

    /// The text box `id` fitted to its text again, after its font changed.
    private func refitText(_ id: UUID, record: Bool) {
        guard let i = document.items.firstIndex(where: { $0.id == id }), case .text(let string, let size) = document.items[i].kind else { return }
        let frame = fittedTextFrame(document.items[i], string: string, size: size)
        guard frame != document.items[i].frame else { return }
        commit(record: record) { $0.items[i].frame = frame }
        texts[id]?.frame = rect(frame)
        placeSizePill()
    }

    override func resetCursorRects() {
        for area in cursorAreas() { addCursorRect(area.rect, cursor: area.cursor) }
    }

    /// The cursor rects, in the order they're added: a later one wins where they overlap.
    func cursorAreas() -> [(rect: NSRect, cursor: NSCursor)] {
        var areas: [(rect: NSRect, cursor: NSCursor)] = [(bounds, tool == .pointer ? .arrow : (tool == .text ? .iBeam : .crosshair))]
        // A hand over every item, picked or not: a press there moves it, as in Arc 1.178.2 (#2247).
        areas += document.handAreas(tool: tool).map { (rect($0), NSCursor.openHand) }
        // The picked item's corners: the diagonal resize cursors. A shape's or text box's edges, along their whole
        // length: left-right or up-down, as Arc shows them (a text box's top and bottom too, which move nothing, #680).
        guard tool == .pointer, let id = selected, let item = document.items.first(where: { $0.id == id }), Easel.resizes(item.kind) else { return areas }
        let f = rect(item.frame), g = CGFloat(Easel.cornerGrab)
        if Easel.resizesFromEdges(item.kind) {
            let tall = max(0, f.height - 2 * g), wide = max(0, f.width - 2 * g)
            areas.append((NSRect(x: f.minX - g, y: f.minY + g, width: 2 * g, height: tall), .resizeLeftRight))
            areas.append((NSRect(x: f.maxX - g, y: f.minY + g, width: 2 * g, height: tall), .resizeLeftRight))
            areas.append((NSRect(x: f.minX + g, y: f.minY - g, width: wide, height: 2 * g), .resizeUpDown))
            areas.append((NSRect(x: f.minX + g, y: f.maxY - g, width: wide, height: 2 * g), .resizeUpDown))
        }
        for (falling, x, y) in [(true, f.minX, f.minY), (false, f.maxX, f.minY), (false, f.minX, f.maxY), (true, f.maxX, f.maxY)] {
            areas.append((NSRect(x: x - g, y: y - g, width: 2 * g, height: 2 * g), falling == isFlipped ? Self.nwseCursor : Self.neswCursor))
        }
        return areas
    }

    /// macOS's diagonal frame-resize cursors (macOS 15+), else the crosshair.
    static let nwseCursor: NSCursor = {
        if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .topLeft, directions: .all) }
        return .crosshair
    }()
    static let neswCursor: NSCursor = {
        if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .topRight, directions: .all) }
        return .crosshair
    }()
}

/// A text field that says when it takes the keyboard: clicking a text box picks it, and its
/// pill comes up before anything is typed.
class EaselTextField: NSTextField {
    var onFocus: () -> Void = {}
    /// Typing ended and the field has its own drawing back (its editor is gone, as it isn't yet for the delegate).
    var onEnd: () -> Void = {}
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onEnd()
    }
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus() }
        return took
    }

    /// Only here so that AppKit leaves the drawing to the cell. Without it a field at rest draws its placeholder twice (the
    /// cell and a label view inside it, macOS 26): darker than its colour until the field is clicked.
    override func draw(_ dirtyRect: NSRect) { super.draw(dirtyRect) }
}

/// A text box on a capture (#2154): Arc's black band behind each line (`Easel.CaptureText.band`), under the field's own
/// text and under its editor's. Without text the box shows its placeholder on a band, from the left so the caret is in
/// front of it; what is typed is centred.
final class EaselCaptureTextField: EaselTextField {
    override class var cellClass: AnyClass? {
        get { EaselCaptureTextCell.self }
        set {}
    }

    private var words: String { (currentEditor() as? NSTextView)?.string ?? stringValue }

    /// The text's alignment, and its band, for what is typed now.
    func fitWords() {
        let side: NSTextAlignment = words.isEmpty ? .left : .center
        if let editor = currentEditor() as? NSTextView {
            // The field's own waits for the typing to end: setting it takes the keyboard away.
            if editor.alignment != side { editor.alignment = side }
        } else if alignment != side {
            alignment = side
        }
        if let font {
            placeholderAttributedString = NSAttributedString(string: Easel.textPlaceholder, attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(Easel.CaptureText.placeholderOpacity)])
        }
        needsDisplay = true
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        fitWords()
    }

    /// The band behind the text as it is laid out now, in the field.
    var band: CGPath {
        let text = words.isEmpty ? Easel.textPlaceholder : words
        let style = NSMutableParagraphStyle()
        style.alignment = words.isEmpty ? .left : .center
        let storage = NSTextStorage(string: text, attributes: [.font: font ?? .systemFont(ofSize: Easel.CaptureText.size), .paragraphStyle: style])
        let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: bounds.width - 2 * EaselCaptureTextCell.inset, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = EaselCaptureTextCell.fieldPadding
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var lines: [CGRect] = []
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { rect, _, _, range, _ in
            // The words alone: not the spaces or the Return after them, as in Arc.
            var words = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
            let line = (text as NSString).substring(with: words)
            words.length -= (line as NSString).length - (line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) as NSString).length
            let ink = words.length == 0 ? .zero : layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: words, actualCharacterRange: nil), in: container)
            lines.append(CGRect(x: ink.minX + EaselCaptureTextCell.inset, y: rect.minY, width: ink.width, height: rect.height))
        }
        return Easel.CaptureText.band(lines)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        NSBezierPath(cgPath: band).fill()
        super.draw(dirtyRect)
    }
}

/// Keeps the band's room on both sides of the text, typed in or at rest.
final class EaselCaptureTextCell: NSTextFieldCell {
    /// What the cell keeps beside its text by itself, and what is left of the band's room.
    static let fieldPadding: CGFloat = 2
    static let inset = Easel.CaptureText.padding - fieldPadding

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: cellFrame.insetBy(dx: Self.inset, dy: 0), in: controlView)
    }
    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: rect.insetBy(dx: Self.inset, dy: 0), in: controlView, editor: textObj, delegate: delegate, event: event)
    }
    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: rect.insetBy(dx: Self.inset, dy: 0), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

/// Arc's text-size pill (AX "add", "FontIcon", "remove", 24 pt buttons on black).
@MainActor
/// The Aa pill (#2243): Arc 1.178.2's body with its point toward the box, white with dark glyphs in Light and black
/// with light ones in Dark, under a soft shadow. + makes the text bigger, Aa cycles its look, − makes it smaller.
final class EaselSizePill: NSView {
    var onStep: (Double) -> Void = { _ in }
    var onStyle: () -> Void = {}
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Arc's: the canvas a little darker below it, barely above it.
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.15)
        s.shadowBlurRadius = 8
        s.shadowOffset = NSSize(width: 0, height: -2)
        shadow = s
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The body and its point, in the view.
    static func outline(in bounds: NSRect) -> NSBezierPath {
        typealias P = Easel.SizePill
        let body = NSRect(x: bounds.minX, y: bounds.minY, width: P.width, height: P.height)
        let path = NSBezierPath(roundedRect: body, xRadius: P.cornerRadius, yRadius: P.cornerRadius)
        let tip = NSBezierPath()
        tip.move(to: NSPoint(x: body.maxX - 1, y: body.midY - P.pointHeight / 2))
        tip.line(to: NSPoint(x: body.maxX + P.pointDepth, y: body.midY))
        tip.line(to: NSPoint(x: body.maxX - 1, y: body.midY + P.pointHeight / 2))
        tip.close()
        path.append(tip)
        return path
    }

    /// Arc's Aa: a serif, whatever look the text has.
    static var letterFont: NSFont {
        let size = CGFloat(Easel.SizePill.letterSize)
        return NSFont(name: "Times New Roman", size: size)
            ?? NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
            ?? .systemFont(ofSize: size)
    }

    override func draw(_ dirtyRect: NSRect) {
        typealias P = Easel.SizePill
        let tones = EaselLook.tones
        EaselLook.color(tones.pillFill).setFill()
        Self.outline(in: bounds).fill()
        let config = NSImage.SymbolConfiguration(pointSize: CGFloat(P.stepSize), weight: .regular)
            .applying(.init(paletteColors: [EaselLook.color(tones.pillStep)]))
        for (button, name) in [(P.Button.bigger, "plus"), (.smaller, "minus")] {
            guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { continue }
            let mid = CGFloat(P.middle(of: button))
            img.draw(in: NSRect(x: CGFloat(P.width) / 2 - img.size.width / 2, y: mid - img.size.height / 2, width: img.size.width, height: img.size.height))
        }
        let letters = NSAttributedString(string: "Aa", attributes: [.font: Self.letterFont, .foregroundColor: EaselLook.color(tones.pillText)])
        let size = letters.size()
        letters.draw(at: NSPoint(x: CGFloat(P.width) / 2 - size.width / 2, y: CGFloat(P.middle(of: .style)) - size.height / 2))
    }

    override func mouseDown(with event: NSEvent) {
        switch Easel.SizePill.button(atY: Double(convert(event.locationInWindow, from: nil).y)) {
        case .bigger: onStep(4)
        case .style: onStyle()
        case .smaller: onStep(-4)
        }
    }
}

/// Arc's Easel toolbar: Pointer, Image, Text, Ellipse, Rectangle, Arrow, Freehand.
@MainActor
final class EaselToolbar: NSView {
    var onPick: (Easel.Tool) -> Void = { _ in }
    /// Arc's eighth button, Duplicate (AX "Duplicate"), after the tools.
    var onDuplicate: () -> Void = {}
    var tool: Easel.Tool = .pointer { didSet { needsDisplay = true } }
    /// Arc's capture editor shows the seven tools only (#851): no Duplicate and no line before it.
    var showsDuplicate = true { didSet { needsDisplay = true } }
    private var shownItems: [EaselToolbarLayout.Item] { EaselToolbarLayout.items.filter { showsDuplicate || $0 != .duplicate } }

    private static let symbols: [Easel.Tool: String] = [
        .pointer: "cursorarrow", .image: "photo", .text: "character", .ellipse: "circle",
        .rectangle: "square", .arrow: "arrow.up.right", .freehand: "scribble",
    ]
    private static let names: [Easel.Tool: String] = [
        .pointer: L10n.key("Select"), .image: L10n.key("Image"), .text: L10n.key("Text"), .ellipse: L10n.key("Ellipse"), .rectangle: L10n.key("Rectangle"), .arrow: L10n.key("Arrow"), .freehand: L10n.key("Draw"),
    ]
    // Measured on a gold space: bar #100D00 (backgroundExtra), picked #716328, glyphs #FAEEC2.
    private static var bar: NSColor { EaselLook.color(EaselLook.tones.toolBar) }
    /// cra://debug?easelLook: the bar's fill.
    var debugFill: NSColor { Self.bar }
    private static var picked: NSColor { EaselLook.color(EaselLook.tones.toolPicked) }
    private static var glyph: NSColor { EaselLook.color(EaselLook.tones.toolGlyph) }
    // Arc 1.173.1 on a purple space (17 Nov 2026): bar #080913, picked #4E4F7F, under the
    // pointer #393A58, the line before Duplicate #20212A. Here as the same steps over Cra's bar.
    // In Light (#1042): Arc's FloatingElementBackground white, ToolbarIcon glyphs, CaptureButtonHovered / Pressed.
    private static var hover: NSColor { EaselLook.color(EaselLook.tones.toolHover) }
    private static var line: NSColor { EaselLook.color(EaselLook.tones.toolLine) }

    /// The button under the pointer (Arc: a darker fill than the picked tool's, and the tool's key).
    private(set) var hovered: EaselToolbarLayout.Item? { didSet { if hovered != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        Self.bar.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        if showsDuplicate {
            Self.line.setFill()
            EaselToolbarLayout.divider.fill()
        }
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold).applying(.init(paletteColors: [Self.glyph]))
        for item in shownItems {
            let r = EaselToolbarLayout.rect(of: item)
            let look = EaselToolbarLayout.look(of: item, picked: tool, hovered: hovered)
            if look.fill != .none {
                (look.fill == .picked ? Self.picked : Self.hover).setFill()
                NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            }
            let symbol: String, name: String?
            switch item {
            case .tool(let t): (symbol, name) = (Self.symbols[t] ?? "circle", Self.names[t].map(L10n.lookup))
            case .duplicate: (symbol, name) = ("square.on.square", L10n.tr("Duplicate"))
            }
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(config) {
                img.draw(in: NSRect(x: r.midX - img.size.width / 2, y: r.midY - img.size.height / 2, width: img.size.width, height: img.size.height))
            }
            if let hint = look.hint {
                let font = NSFont.systemFont(ofSize: EaselToolbarLayout.hintSize, weight: .bold)
                let text = NSAttributedString(string: hint, attributes: [.font: font, .foregroundColor: Self.glyph])
                let baseline = r.maxY - EaselToolbarLayout.hintBaseline
                text.draw(at: NSPoint(x: r.maxX - EaselToolbarLayout.hintTrailing - text.size().width, y: baseline - font.ascender))
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        switch shownItem(at: convert(event.locationInWindow, from: nil)) {
        case .tool(let t)?: onPick(t)
        case .duplicate?: onDuplicate()
        case nil: break
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    /// The pointer at `point` (the toolbar's coordinates), or gone (nil). Also the test hook's way in.
    func hover(at point: NSPoint?) { hovered = point.flatMap { shownItem(at: $0) } }

    private func shownItem(at point: NSPoint) -> EaselToolbarLayout.Item? {
        EaselToolbarLayout.item(at: point).flatMap { shownItems.contains($0) ? $0 : nil }
    }

    /// For cra.log: the picked tool, the button under the pointer and each letter that shows.
    var debugLine: String {
        let hints = EaselToolbarLayout.items.compactMap { EaselToolbarLayout.look(of: $0, picked: tool, hovered: hovered).hint }
        let over: String = switch hovered {
        case .tool(let t)?: t.rawValue
        case .duplicate?: "duplicate"
        case nil: "none"
        }
        return "picked=\(tool.rawValue) hover=\(over) letters=\(hints.joined(separator: ","))"
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .toolbar }
    override func accessibilityLabel() -> String? { L10n.tr("Easel tools") }
}

extension NSColor {
    convenience init?(hexString: String) {
        guard let c = HexColor.components(hexString) else { return nil }
        self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }
}

/// A menu row that runs a closure.
final class EaselMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

extension EaselCanvasView {
    /// The app's appearance changed (View ▸ Appearance, or macOS's): the canvas, its sheet and the tool bar take the
    /// other palette (#1042), and `onAppearanceChange` tells the page's browser, which reports the toolbar colour.
    func applyAppearance() {
        layer?.backgroundColor = EaselLook.color(peekLook ? EaselLook.tones.peekCanvas : EaselLook.tones.canvas).cgColor
        sheet.appearanceChanged()
        toolbar.needsDisplay = true
        onAppearanceChange?()
    }
}

extension EaselCanvasView {
    /// cra://debug?easelLook (#1042): "canvas=#RRGGBBAA title=#RRGGBB tools=#RRGGBB dark=<0|1>", the colours drawn now.
    var debugLook: String {
        func hex(_ c: NSColor?) -> String {
            guard let c = c?.usingColorSpace(.sRGB) else { return "-" }
            return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                          Int((c.blueComponent * 255).rounded())) + (c.alphaComponent < 1 ? String(format: "@%.2f", c.alphaComponent) : "")
        }
        let canvas = layer?.backgroundColor.flatMap(NSColor.init(cgColor:))
        return "canvas=\(hex(canvas)) title=\(hex(sheet.debugTitleColor)) tools=\(hex(toolbar.debugFill)) dark=\(EaselLook.dark ? 1 : 0)"
    }
}
