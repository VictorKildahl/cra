import AppKit
import Observation
import QuickLookThumbnailing
import SwiftUI

/// Library ▸ Media's files (MediaLibrary): the folders read off the main thread, top level only,
/// as Arc reads them. Reading Desktop and Documents asks macOS for access the first time. While a Media page shows,
/// its folders are watched and read again as files come and go, so a picture just saved or exported is there.
@MainActor
@Observable
final class MediaScanner {
    static let shared = MediaScanner()
    /// A tile is about 300 KB and the grid holds up to 500 of them.
    @ObservationIgnored private let thumbnails = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 32 << 20
        return cache
    }()

    static func url(_ folder: MediaLibrary.Folder) -> URL? {
        let fm = FileManager.default
        switch folder {
        case .documents: return fm.urls(for: .documentDirectory, in: .userDomainMask).first
        case .desktop: return fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        case .captures: return LibraryCaptures.folder
        case .downloads: return DownloadsFolder.current
        case .screenshots:
            // macOS's screenshot folder (Screenshot ▸ Options ▸ Save to), the Desktop by default.
            let set = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
            return set.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
                ?? fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        }
    }

    /// What a scan reads: the folders, and the search and the hidden files it keeps out (MediaLibrary.Newest).
    struct Request: Hashable, Sendable {
        var folders: [MediaLibrary.Folder]
        var query = ""
        var hidden: Set<String> = []
    }
    /// Each Media page's walk and files (MediaLibrary.Scans): a page reads its own, so one window's search leaves
    /// another's grid alone.
    @ObservationIgnored private var scans = MediaLibrary.Scans<Request, UUID>()
    /// Moves when a page's files change; the pages watch it and read theirs with `files(for:)`.
    private(set) var generation = 0

    /// The folders read so far: only those are watched, since opening one macOS hasn't asked about yet would wait on
    /// its question.
    @ObservationIgnored private var read: Set<MediaLibrary.Folder> = []
    @ObservationIgnored private lazy var watch = FolderWatch(scheduler: LiveScheduler.shared) { [weak self] in self?.foldersChanged() }
    /// Back in Cra from the app that exported: a file saved over an old one where it is changes nothing in its folder.
    @ObservationIgnored private var comingForward: NSObjectProtocol?

    func rescan(_ folders: [MediaLibrary.Folder], query: String = "", hidden: Set<String> = [], for page: UUID) {
        if let start = scans.ask(Request(folders: folders, query: query, hidden: hidden), for: page) { scan(start) }
    }

    func files(for page: UUID) -> [MediaLibrary.File] { scans.files(for: page) ?? [] }

    /// A page gone: its files go too.
    func forget(_ page: UUID) {
        scans.forget(page)
        watchFolders()
    }

    /// A page on something else than Media: nothing is watched for it.
    func rest(_ page: UUID) {
        scans.rest(page)
        watchFolders()
    }

    func foldersChanged() {
        if let start = scans.foldersChanged() { scan(start) }
    }

    /// Watches the folders the pages on Media show, once they were read; none while no page does. True when one is new.
    @discardableResult
    private func watchFolders() -> Bool {
        let shown = scans.requests.reduce(into: Set<MediaLibrary.Folder>()) { $0.formUnion($1.folders) }
        if shown.isEmpty {
            if let comingForward { NotificationCenter.default.removeObserver(comingForward) }
            comingForward = nil
        } else if comingForward == nil {
            comingForward = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.foldersChanged() }
            }
        }
        return watch.watch(Set(shown.intersection(read).compactMap { Self.url($0)?.path }))
    }

    private func scan(_ request: Request) {
        // One scan at a time; those asked for meanwhile are read next, once each.
        let urls = request.folders.compactMap(Self.url)
        Task.detached(priority: .utility) {
            let result = MediaFolderScan.newest(in: urls, query: request.query, hidden: request.hidden)
            await MainActor.run {
                let (changed, next) = self.scans.finished(result)
                if changed { self.generation &+= 1 }
                if let next { self.scan(next) }
                self.read.formUnion(request.folders)
                // What came between a folder's read and its watch is read now.
                if self.watchFolders() { self.foldersChanged() }
            }
        }
    }

    /// A Quick Look thumbnail, cached; nil until it is drawn, then `done` runs on the main thread.
    func thumbnail(_ file: MediaLibrary.File, size: CGFloat, done: @escaping @MainActor (NSImage) -> Void) -> NSImage? {
        let key = "\(file.path)|\(file.date.timeIntervalSince1970)|\(Int(size))" as NSString
        if let image = thumbnails.object(forKey: key) { return image }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: file.path), size: CGSize(width: size, height: size),
                                                   scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let image = rep?.nsImage else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.thumbnails.setObject(image, forKey: key, cost: Int(image.size.width * scale * image.size.height * scale * 4))
                    done(image)
                }
            }
        }
        return nil
    }
}

/// Arc 1.177's Media grid: in a 304 pt column the 132 pt tiles sit 12 pt in on each side,
/// with 16 pt between columns and 8 pt between rows. The picture's 4 pt rim sits outside its 13 pt inset.
enum MediaGridMetrics {
    static let gap: CGFloat = 16
    static let inset: CGFloat = 12
    static let trailing: CGFloat = 13
    static let rowGap: CGFloat = 8
    static let bottomPadding: CGFloat = 4
    /// The Media scroll area starts on the rail's divider, one point to the left of the list.
    static let viewportOffset: CGFloat = 1
    static func tile(width: CGFloat, trailing: CGFloat = MediaGridMetrics.trailing) -> CGFloat {
        max(60, ((width - inset - trailing - gap) / 2).rounded(.down))
    }
    static func rowHeight(width: CGFloat) -> CGFloat { tile(width: width) + rowGap }
    static func mediaTile(width: CGFloat) -> CGFloat { tile(width: width.rounded(), trailing: inset) }
    /// The thumbnail's pixel size to ask for.
    static let tile: CGFloat = 138
    static let padding: CGFloat = 13
    static let frame: CGFloat = 4
    static let rimRadius: CGFloat = 2
}

final class MediaRowCell: NSView {
    private var tiles: [MediaTile] = []
    /// The picked file and where its picture is drawn, in screen points.
    var open: (MediaLibrary.File, NSRect?) -> Void = { _, _ in }
    var fileMenu: (MediaLibrary.File) -> NSMenu? = { _ in nil }

    override var isFlipped: Bool { true }

    func show(_ files: [MediaLibrary.File], ink: NSColor) {
        while tiles.count < 2 {
            let t = MediaTile()
            t.open = { [weak self] in self?.open($0, $1) }
            t.contextMenu = { [weak self] in self?.fileMenu($0) }
            tiles.append(t)
            addSubview(t)
        }
        for (i, t) in tiles.enumerated() {
            t.isHidden = i >= files.count
            if i < files.count { t.show(files[i], ink: ink) }
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let m = MediaGridMetrics.self
        // Use the viewport's width, as the row-height delegate does. AppKit can inset the cell by a fraction of a point.
        let w = m.mediaTile(width: enclosingScrollView?.bounds.width ?? bounds.width)
        for (i, t) in tiles.enumerated() {
            t.frame = NSRect(x: m.inset + CGFloat(i) * (w + m.gap), y: 0, width: w, height: w)
        }
    }

    func thumbnailFrame(for file: MediaLibrary.File) -> NSRect? {
        tiles.lazy.compactMap { $0.thumbnailFrame(for: file) }.first
    }
}

final class MediaTile: NSView, NSDraggingSource {
    private static let hoverScale: CGFloat = 1.05

    static func hoverOverhang(side: CGFloat) -> CGFloat { (side * (hoverScale - 1) / 2).rounded(.up) + 1 }

    var open: (MediaLibrary.File, NSRect?) -> Void = { _, _ in }
    var contextMenu: (MediaLibrary.File) -> NSMenu? = { _ in nil }

    override func menu(for event: NSEvent) -> NSMenu? { file.flatMap(contextMenu) }
    private var file: MediaLibrary.File?
    private var ink: NSColor = .white
    private let rim = CALayer()
    private let picture = CALayer()
    /// Arc marks a video with a white ▶ over its picture.
    private let play = NSImageView()
    private var hovering = false { didSet { if hovering != oldValue { refresh(animated: true) } } }
    private var downAt: NSPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        // The rim sits outside the fitted picture, so it leaves the whole thumbnail visible.
        rim.backgroundColor = NSColor.white.cgColor
        rim.cornerRadius = MediaGridMetrics.rimRadius
        rim.shadowColor = NSColor.black.cgColor
        rim.shadowOpacity = 0.18
        rim.shadowRadius = 3
        rim.shadowOffset = CGSize(width: 0, height: -1)
        layer?.addSublayer(rim)
        picture.contentsGravity = .resizeAspect
        layer?.addSublayer(picture)
        play.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: L10n.tr("Video"))?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .regular))
        play.contentTintColor = .white
        play.imageScaling = .scaleNone
        play.wantsLayer = true
        play.shadow = { let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.35); sh.shadowBlurRadius = 4; return sh }()
        play.isHidden = true
        addSubview(play)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ file: MediaLibrary.File, ink: NSColor) {
        self.ink = ink
        toolTip = file.name
        guard file != self.file else { refresh(); return }
        self.file = file
        play.isHidden = !MediaLibrary.isVideo(file.path)
        picture.contents = nil
        if let image = MediaScanner.shared.thumbnail(file, size: MediaGridMetrics.tile, done: { [weak self] image in
            guard self?.file == file else { return }
            self?.picture.contents = image
            self?.needsLayout = true
        }) {
            picture.contents = image
        }
        refresh()
        needsLayout = true
    }

    private func refresh(animated: Bool = false) {
        guard let layer else { return }
        let fill = ink.withAlphaComponent(hovering ? 0.13 : 0.04).cgColor
        let current = layer.presentation()
        if animated && !ReduceMotion.isOn {
            let tint = CABasicAnimation(keyPath: "backgroundColor")
            tint.fromValue = current?.backgroundColor ?? layer.backgroundColor
            tint.toValue = fill
            tint.duration = EaselTileHover.duration
            tint.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(tint, forKey: "media-hover-tint")

            // Scale about the middle without moving AppKit's layer anchor or the tile's hit target.
            let s = hovering ? Self.hoverScale : 1
            let x = bounds.width * (0.5 - layer.anchorPoint.x) * (1 - s)
            let y = bounds.height * (0.5 - layer.anchorPoint.y) * (1 - s)
            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = NSValue(caTransform3D: current?.transform ?? CATransform3DIdentity)
            scale.toValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), s, s, 1))
            scale.duration = EaselTileHover.duration
            scale.timingFunction = tint.timingFunction
            scale.fillMode = .forwards
            scale.isRemovedOnCompletion = !hovering
            layer.add(scale, forKey: "media-hover-scale")
        } else if animated {
            layer.removeAnimation(forKey: "media-hover-tint")
            layer.removeAnimation(forKey: "media-hover-scale")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.zPosition = hovering ? 1 : 0
        layer.backgroundColor = fill
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let box = bounds.insetBy(dx: MediaGridMetrics.padding, dy: MediaGridMetrics.padding)
        var size = (picture.contents as? NSImage)?.size ?? NSSize(width: 4, height: 3)
        if size.width <= 0 || size.height <= 0 { size = NSSize(width: 4, height: 3) }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = (size.width * scale).rounded(), h = (size.height * scale).rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = NSRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
        rim.frame = picture.frame.insetBy(dx: -MediaGridMetrics.frame, dy: -MediaGridMetrics.frame)
        rim.shadowPath = CGPath(roundedRect: rim.bounds, cornerWidth: MediaGridMetrics.rimRadius,
                                cornerHeight: MediaGridMetrics.rimRadius, transform: nil)
        CATransaction.commit()
        play.frame = NSRect(x: box.midX - 16, y: box.midY - 16, width: 32, height: 32)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer(options: [.activeInActiveApp, .inVisibleRect])
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { downAt = event.locationInWindow }

    /// Dragging a tile out hands the file over, as dragging a download does: into a page's upload
    /// field, a message, the Finder.
    override func mouseDragged(with event: NSEvent) {
        guard let file, let start = downAt, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        downAt = nil
        let item = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: file.path) as NSURL)
        item.setDraggingFrame(picture.frame, contents: (picture.contents as? NSImage) ?? NSWorkspace.shared.icon(forFile: file.path))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downAt = nil }
        guard downAt != nil, let file, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        let frame = picture.frame
        let scale = layer?.presentation()?.transform.m11 ?? 1
        let thumb = NSRect(x: bounds.midX + (frame.minX - bounds.midX) * scale,
                           y: bounds.midY + (frame.minY - bounds.midY) * scale,
                           width: frame.width * scale, height: frame.height * scale)
        open(file, window.map { $0.convertToScreen(convert(thumb, to: nil)) })
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.copy, .generic]
    }

    func thumbnailFrame(for file: MediaLibrary.File) -> NSRect? {
        guard self.file == file, !isHiddenOrHasHiddenAncestor, let window, visibleRect.intersects(picture.frame) else { return nil }
        var rect = picture.frame
        if let layer = layer?.presentation() {
            let x = bounds.minX + layer.anchorPoint.x * bounds.width
            let y = bounds.minY + layer.anchorPoint.y * bounds.height
            rect = rect.offsetBy(dx: -x, dy: -y).applying(layer.affineTransform()).offsetBy(dx: x, dy: y)
        }
        return window.convertToScreen(convert(rect, to: nil))
    }
}

/// Whether Media's introduction was closed with its × since Cra started, in every window (MediaLibrary.content).
@MainActor
@Observable
final class MediaIntroduction {
    static let shared = MediaIntroduction()
    var closed = false
}

/// The first visit is a preview only. Never populate these rows from the user's folders.
struct MediaOptInCard: View {
    private typealias Look = MediaWelcomeLook
    var dark: Bool
    let close: () -> Void
    let show: () -> Void

    private let accent = LinearGradient(
        colors: [Color(red: 0.88, green: 0.57, blue: 0.73), Color(red: 0.26, green: 0.40, blue: 0.98)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    section(L10n.tr("Today"), count: 5)
                    section(L10n.tr("Yesterday"), count: max(0, Int(proxy.size.height / 60) - 5))
                }
                .padding(.horizontal, 11)
                .accessibilityHidden(true)
                .allowsHitTesting(false)

                ScrollView(.vertical, showsIndicators: false) {
                    prompt.padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .clipped()
    }

    @ViewBuilder private func section(_ title: String, count: Int) -> some View {
        Text(title).font(.system(size: Look.sectionTitleSize, weight: .semibold))
            .foregroundStyle(.primary.opacity(Look.sectionTitleInk))
            .frame(height: 27, alignment: .top)
        ForEach(0..<count, id: \.self) { _ in
            RoundedRectangle(cornerRadius: Look.rowCorner, style: .continuous)
                .fill(.primary.opacity(Look.rowFill)).frame(height: 48).padding(.bottom, 12)
        }
    }

    private var prompt: some View {
        let shape = RoundedRectangle(cornerRadius: Look.cardCorner, style: .continuous)
        return VStack(spacing: 0) {
            Image(systemName: "photo.on.rectangle.angled")
                .resizable().fontWeight(.semibold).frame(width: 43, height: 36)
                .foregroundStyle(LinearGradient(
                    colors: [Color(red: 0.7, green: 0.53, blue: 0.8), Color(red: 0.48, green: 0.47, blue: 0.91)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .accessibilityHidden(true)
            Text(L10n.tr("Your Media in the Library"))
                .font(.system(size: Look.titleSize, weight: .bold)).padding(.top, 10)
            Text(L10n.tr("Quickly grab screenshots, images, and videos from your computer by showing them in the Cra Library!"))
                .font(.system(size: Look.bodySize)).tracking(-0.2).lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            Button(action: show) {
                Text(L10n.tr("Show Media")).font(.system(size: Look.buttonTitleSize)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 41)
                    .background(accent, in: RoundedRectangle(cornerRadius: Look.buttonCorner))
                    .overlay(RoundedRectangle(cornerRadius: Look.buttonCorner).strokeBorder(.white.opacity(Look.buttonEdge)))
                    .shadow(color: .blue.opacity(0.18), radius: 5, y: 2)
            }
            .buttonStyle(.plain).padding(.top, 11)
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.shield").font(.system(size: Look.lockSize))
                Text(L10n.tr("Media never leaves your computer and is not viewable by anyone but you."))
                    .font(.system(size: Look.noteSize))
            }
            .padding(.horizontal, -2)
            .foregroundStyle(.primary.opacity(Look.noteInk)).padding(.top, 11)
        }
        .padding(.horizontal, 13.5).padding(.top, 31).padding(.bottom, 14)
        .frame(width: 249)
        .background {
            shape.fill(dark ? Color(white: Look.darkCard) : .white)
                .shadow(color: Color(red: 0.96, green: 0.55, blue: 0.64).opacity(0.5), radius: 22, x: -9, y: -12)
                .shadow(color: Color(red: 0.22, green: 0.37, blue: 1).opacity(0.56), radius: 21, x: 10, y: 13)
                .overlay(shape.fill(accent.opacity(0.08)))
                .overlay(shape.strokeBorder(accent.opacity(0.5), lineWidth: 0.5))
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: Look.closeSize, weight: .bold))
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(14).accessibilityLabel(L10n.tr("Close"))
        }
    }
}

/// Arc's menu on a media pick (the tile's right-click, the preview's ⋯): Copy Image, Send via
/// iMessage, AirDrop, Show in Finder, Hide from Cra (CraCore MediaLibrary.Action). `hide` replaces hiding it from Media.
@MainActor
enum MediaMenu {
    static func make(for file: MediaLibrary.File, store: SidebarStore, hide: ((MediaLibrary.File) -> Void)? = nil,
                     done: @escaping (MediaLibrary.Action) -> Void = { _ in }) -> NSMenu {
        let url = URL(fileURLWithPath: file.path)
        let video = MediaLibrary.isVideo(file.path)
        let m = NSMenu()
        m.autoenablesItems = false
        for action in MediaLibrary.Action.allCases {
            if action.startsGroup { m.addItem(.separator()) }
            MenuItems.add(m, action.title(isVideo: video)) {
                switch action {
                case .copy:
                    FileCopy.put(url, on: AppDelegate.pasteboard)
                case .sendMessage: NSSharingService(named: .composeMessage)?.perform(withItems: [url])
                case .airDrop: NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [url])
                case .showInFinder: NSWorkspace.shared.activateFileViewerSelecting([url])
                case .hide:
                    if let hide { hide(file) } else if !store.settings.mediaHidden.contains(file.path) { store.settings.mediaHidden.append(file.path) }
                }
                done(action)
            }
        }
        return m
    }
}

extension MediaTile: PointerHovering {
    var pointerHovered: Bool { hovering }
    var pointerHoverNeedsActiveApp: Bool { true }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}
