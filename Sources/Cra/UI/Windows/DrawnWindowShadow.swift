import AppKit
import QuartzCore

/// The window that holds a drawn shadow: never key or main, and clicks go through it.
final class DrawnShadowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Where it is put: round the window, up to the menu bar's bottom above a window right under it. AppKit kept windows
    /// out of the menu bar as they went on screen, so the shadow went down by as much and its edge ran under the window's.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A see-through browser window's shadow, drawn once in a click-through window right under it (WindowShadow.Kind, #1068).
/// That window isn't attached to the browser window, except during a drag: Mission Control outlines a window together with
/// the windows attached to it, and the shadow made the outline 38 to 74 pt too wide (#1693). Cra keeps it under the window
/// itself (DrawnShadowPlacement), and as a transient window Mission Control leaves it out.
/// macOS redraws the system shadow of a see-through window whenever anything on the screen changes, so an idle Cra
/// window kept WindowServer's GPU busy, several times as busy as without it. This shadow is a still picture the window
/// server only places: a nine-part image of the system's shadow (DrawnShadowLook), stretched to the window's size.
@MainActor
final class DrawnWindowShadow {
    private weak var owner: NSWindow?
    private var panel: DrawnShadowPanel?
    /// The shadow's picture, laid out round the whole window in the panel's view, which cuts it off at the menu bar.
    private var picture: CALayer?
    /// The look on screen, nil while hidden.
    private(set) var look: DrawnShadowLook?
    private var imageKey: ImageKey?
    private var shownState: ShownState?
    /// Asks whether Mission Control is up, from the shadow's window going out of sight until it has closed (#2495).
    private var missionControl = ShadowInMissionControl()
    private var missionControlTimer: Timer?
    private var openingObserver: NSObjectProtocol?
    /// The shadow's window went out of sight: on macOS 27 that may be Mission Control as well (#2810).
    private var unseenObserver: NSObjectProtocol?

    private struct ImageKey: Hashable {
        var active: Bool
        var dark: Bool
        var radius: CGFloat
        var scale: CGFloat
    }

    private struct ShownState: Equatable {
        var look: DrawnShadowLook
        var imageKey: ImageKey
        var ownerFrame: NSRect
        var ownerLevel: NSWindow.Level
        var ownerVisible: Bool
        var ownerMiniaturized: Bool
        var screenFrame: NSRect?
        var screenVisibleFrame: NSRect?
    }

    /// One image per look, corner radius and screen scale, made once.
    private static var images: [ImageKey: CGImage] = [:]

    /// Drops cached shadow tiles under memory pressure; active layers retain their own `contents`.
    static func clearCache() {
        images.removeAll()
    }

    /// The macOS it runs on, for WindowShadow.kind (#1672, #2266). `cra://debug?shadowMacOS=<n>` or `<n>.<m>` plays
    /// another one (`27` is 27.0), 0 the real one.
    static var macOSOverride: (major: Int, minor: Int)?
    static var macOS: (major: Int, minor: Int) {
        let real = ProcessInfo.processInfo.operatingSystemVersion
        return macOSOverride ?? (real.majorVersion, real.minorVersion)
    }

    init(owner: NSWindow) {
        self.owner = owner
    }

    deinit {
        missionControlTimer?.invalidate()
        for o in [openingObserver, unseenObserver] { o.map(NotificationCenter.default.removeObserver) }
    }

    var isShown: Bool { look != nil && panel?.isVisible == true }

    /// Under the window, with the key window's look or any other window's.
    func show(active: Bool) {
        guard let owner else { return }
        let dark = owner.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let key = ImageKey(active: active, dark: dark, radius: Self.cornerRadius(of: owner), scale: max(1, owner.backingScaleFactor))
        let look = DrawnShadowLook.look(active: active, dark: dark, scale: key.scale)
        let screen = owner.screen ?? NSScreen.main
        let state = ShownState(look: look, imageKey: key, ownerFrame: owner.frame, ownerLevel: owner.level,
                               ownerVisible: owner.isVisible, ownerMiniaturized: owner.isMiniaturized,
                               screenFrame: screen?.frame, screenVisibleFrame: screen?.visibleFrame)
        // Skip WindowServer sub-level/order IPC when window geometry, level, visibility, and look are unchanged.
        if let panel, self.look == look, shownState == state,
           (panel.isVisible == (owner.isVisible && !owner.isMiniaturized)) || panel.parent === owner {
            return
        }
        let panel = self.panel ?? makePanel()
        if key != imageKey, let image = Self.image(for: key, look: look), let layer = picture {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = image
            layer.contentsScale = key.scale
            layer.contentsCenter = Self.renderStretchableCenter(for: look, radius: Double(key.radius))
            CATransaction.commit()
            imageKey = key
        }
        self.look = look
        fit(syncLevel: false)
        place()
        shownState = state
    }

    func hide() {
        look = nil
        shownState = nil
        guard let panel, panel.parent != nil || panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Right under the window while it shows on the Space in front, out while it doesn't (DrawnShadowPlacement). Called as
    /// the window is ordered, comes forward, goes to the Dock, or is seen again; an attached shadow (a drag) is AppKit's.
    func place() {
        guard let owner, let panel, look != nil, panel.parent !== owner else { return }
        switch DrawnShadowPlacement.of(windowShown: owner.isVisible, minimized: owner.isMiniaturized,
                                       windowOnSpaceInFront: owner.isOnActiveSpace, shadowOnSpaceInFront: panel.isOnActiveSpace,
                                       outForMissionControl: missionControl.isOut) {
        case .under:
            if panel.level != owner.level { panel.level = owner.level }
            Self.syncSubLevel(of: panel, to: owner)
            panel.order(.below, relativeTo: owner.windowNumber)
        case .out:
            if panel.isVisible { panel.orderOut(nil) }
        case .stays:
            break
        }
    }

    /// Mission Control may be opening. Nothing is asked before that, and nothing at all on a macOS that puts the shadow back
    /// under its window (ShadowInMissionControl).
    private func missionControlOpening(event: UInt32) {
        guard ShadowInMissionControl.mayOpen(event: event, macOSMajor: Self.macOS.major, macOSMinor: Self.macOS.minor),
              !missionControl.isOut, let panel, panel.isVisible else { return }
        // Asking already, for the app switch just before: the quick asks start over.
        missionControlTimer?.invalidate()
        missionControl = ShadowInMissionControl(macOSMajor: Self.macOS.major)
        askMissionControl()
    }

    private func askMissionControlLater() {
        let timer = Timer(timeInterval: missionControl.untilNextAsk, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.askMissionControl() }
        }
        missionControlTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func askMissionControl() {
        switch missionControl.tick(missionControl: MainWindowController.missionControlShowing()) {
        case .wait: return askMissionControlLater()
        case .takeOut:
            CraLog.note("window shadow: out for Mission Control")
            place()
            return askMissionControlLater()
        case .putBack:
            CraLog.note("window shadow: back after Mission Control")
            shownState = nil
            fit()
            place()
        case .stop: break
        }
        missionControlTimer?.invalidate()
        missionControlTimer = nil
    }

    /// The user starts dragging the window: the shadow is attached for the drag, so AppKit moves it in the same frame, and
    /// taken off again once the button is up (DrawnShadowPlacement.attachedWhileDragging).
    func dragBegan() {
        guard let owner, let panel, look != nil, panel.isVisible,
              DrawnShadowPlacement.attachedWhileDragging(Self.buttonDown()), panel.parent !== owner else { return }
        owner.addChildWindow(panel, ordered: .below)
        watchDragEnd()
    }

    private func watchDragEnd() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, let panel = self.panel, let owner = self.owner, panel.parent === owner else { return }
            if DrawnShadowPlacement.attachedWhileDragging(Self.buttonDown()) { self.watchDragEnd(); return }
            owner.removeChildWindow(panel)
            self.shownState = nil
            self.fit()
            self.place()
        }
    }

    /// Whether the left mouse button is down, as the hardware has it; a test stands in.
    static var buttonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    /// The window moved or changed size: the shadow follows, stopped at the menu bar.
    func fit(syncLevel: Bool = true) {
        guard let owner, let panel, let look else { return }
        let whole = look.frame(around: owner.frame)
        let frame = Self.frame(around: owner, look: look)
        let layout = CGRect(origin: .zero, size: whole.size)
        guard panel.frame != frame || picture?.frame != layout else {
            if syncLevel, panel.parent !== owner, Self.syncSubLevel(of: panel, to: owner) {
                panel.order(.below, relativeTo: owner.windowNumber)
            }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture?.frame = layout
        panel.setFrame(frame, display: false)
        CATransaction.commit()
        if syncLevel, panel.parent !== owner, Self.syncSubLevel(of: panel, to: owner) {
            panel.order(.below, relativeTo: owner.windowNumber)
        }
    }

    /// The shadow's window round `owner`, stopped at the bottom of the menu bar of the screen it is on: any window that
    /// reaches into the menu bar gives it a solid backing from the desktop picture (DrawnShadowLook.frame(around:under:)).
    static func frame(around owner: NSWindow, look: DrawnShadowLook) -> CGRect {
        guard let screen = owner.screen ?? NSScreen.main else { return look.frame(around: owner.frame) }
        // The menu bar shows on every screen with separate Spaces, else on the first one only.
        let hasMenuBar = NSScreen.screensHaveSeparateSpaces || screen == NSScreen.screens.first
        let height = hasMenuBar ? Double(NSApp.mainMenu?.menuBarHeight ?? 0) : 0
        let ceiling = DrawnShadowLook.menuBarBottom(screenTop: screen.frame.maxY, visibleTop: screen.visibleFrame.maxY,
                                                    menuBarHeight: height)
        return look.frame(around: owner.frame, under: ceiling)
    }

    /// For cra://debug?windowShadow: "drawn=active frame=…" or "drawn=none".
    var readout: String {
        guard look != nil, let imageKey, let panel else { return "drawn=none" }
        // The shadow round the whole window, as it is laid out; its window stops at the menu bar (menuBarReadout).
        let f = CGRect(origin: panel.frame.origin, size: picture?.frame.size ?? panel.frame.size)
        return "drawn=\(imageKey.active ? "active" : "inactive") visible=\(panel.isVisible) below=\(isRightUnder)"
            + String(format: " frame=%.0f,%.0f,%.0fx%.0f", f.minX, f.minY, f.width, f.height)
    }

    /// Whether the shadow's window is where `look` puts it round the window's frame, stopped at the menu bar, with its
    /// picture laid out round the whole window, for cra://debug?drawnShadowFits.
    var fits: Bool {
        guard let owner, let panel, let look, let picture else { return false }
        return panel.frame == Self.frame(around: owner, look: look)
            && picture.frame == CGRect(origin: .zero, size: look.frame(around: owner.frame).size)
    }

    /// For cra://debug?drawnShadowMenuBar: "clear=true top=… menuBar=…", whether the shadow's window stays out of the
    /// menu bar of the window's screen.
    var menuBarReadout: String {
        guard let owner, let panel, let screen = owner.screen else { return "clear=false drawn=none" }
        let menuBar = screen.frame.maxY - Double(NSApp.mainMenu?.menuBarHeight ?? 0)
        let bottom = min(screen.visibleFrame.maxY, menuBar)
        return "clear=\(panel.frame.maxY <= bottom)" + String(format: " top=%.0f menuBar=%.0f window=%.0f", panel.frame.maxY, bottom, owner.frame.maxY)
    }

    /// Whether the shadow's window is under the browser window with no other app's window between them, as the screen
    /// orders them (CGWindowList, front to back).
    private var isRightUnder: Bool {
        guard let owner, let panel, panel.isVisible,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenBelowWindow], CGWindowID(owner.windowNumber)) as? [[String: Any]]
        else { return false }
        let pid = ProcessInfo.processInfo.processIdentifier
        for w in list {
            if (w[kCGWindowNumber as String] as? Int) == panel.windowNumber { return true }
            if (w[kCGWindowOwnerPID as String] as? Int32) != pid { return false }
        }
        return false
    }

    /// The appearance whose shadow is on screen, for cra://debug?drawnShadow: "dark", "light" or "none".
    var shownAppearance: String { look == nil ? "none" : imageKey.map { $0.dark ? "dark" : "light" } ?? "none" }

    /// The window number of the shadow's window, for a capture of it alone (cra://debug?drawnShadow).
    var windowNumber: Int? { isShown ? panel?.windowNumber : nil }

    private func makePanel() -> DrawnShadowPanel {
        let p = DrawnShadowPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.isExcludedFromWindowsMenu = true
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        // Transient: Mission Control leaves it out (with the window's outline its own, #1693), and it still belongs to its
        // Space and slides with it.
        p.collectionBehavior = [.ignoresCycle, .transient]
        p.setAccessibilityElement(false)
        let view = NSView(frame: p.contentLayoutRect)
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .never
        view.layer?.masksToBounds = true
        let picture = CALayer()
        picture.contentsGravity = .resize
        picture.anchorPoint = .zero
        view.layer?.addSublayer(picture)
        self.picture = picture
        view.setAccessibilityElement(false)
        p.contentView = view
        panel = p
        MissionControlOpening.watch()
        openingObserver = NotificationCenter.default.addObserver(forName: MissionControlOpening.name, object: nil, queue: .main) { [weak self] n in
            let event = (n.userInfo?[MissionControlOpening.eventKey] as? UInt32) ?? 0
            MainActor.assumeIsolated { self?.missionControlOpening(event: event) }
        }
        unseenObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: p, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, !panel.occlusionState.contains(.visible) else { return }
                self.missionControlOpening(event: ShadowInMissionControl.shadowUnseen)
            }
        }
        return p
    }

    /// Matches `panel`'s WindowServer sub-level to `owner`'s so `order(.below, relativeTo:)` can actually
    /// place the shadow below `owner` when a tiling WM (e.g. yabai) lowers tiled windows to a negative
    /// sub-level (`LAYER_BELOW`, -20) while leaving unmanaged shadow panels at 0. Returns true when changed.
    private static let subLevelAPI: (cid: Int32, get: @convention(c) (Int32, UInt32) -> Int32,
                                     set: @convention(c) (Int32, UInt32, Int32) -> CGError)? = {
        let any = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let main = dlsym(any, "CGSMainConnectionID"),
              let get = dlsym(any, "CGSGetWindowSubLevel"),
              let set = dlsym(any, "CGSSetWindowSubLevel") else { return nil }
        let cid = unsafeBitCast(main, to: (@convention(c) () -> Int32).self)()
        return (cid,
                unsafeBitCast(get, to: (@convention(c) (Int32, UInt32) -> Int32).self),
                unsafeBitCast(set, to: (@convention(c) (Int32, UInt32, Int32) -> CGError).self))
    }()

    @discardableResult
    private static func syncSubLevel(of panel: NSWindow, to owner: NSWindow) -> Bool {
        guard let api = subLevelAPI, owner.windowNumber > 0, panel.windowNumber > 0 else { return false }
        let ownerSub = api.get(api.cid, UInt32(owner.windowNumber))
        let shadowSub = api.get(api.cid, UInt32(panel.windowNumber))
        guard let target = DrawnShadowPlacement.targetSubLevel(owner: ownerSub, shadow: shadowSub) else { return false }
        _ = api.set(api.cid, UInt32(panel.windowNumber), target)
        return true
    }

    /// The window's corner radius as AppKit draws it (16 pt on macOS 26), read where AppKit answers.
    static func cornerRadius(of window: NSWindow) -> CGFloat {
        if window.responds(to: NSSelectorFromString("_cornerRadius")),
           let r = (window.value(forKey: "_cornerRadius") as? NSNumber).map({ CGFloat($0.doubleValue) }), r > 0, r < 64 {
            return r
        }
        return 16
    }

    /// The window shape inside the cached nine-part tile needs only corner radius + blur on each side of the
    /// stretchable center (the outer reach already lives in the left/right/top/bottom margins).
    private static func renderShapeSize(for look: DrawnShadowLook, radius: Double) -> CGSize {
        let side = 2 * (radius + look.blur) + 2
        return CGSize(width: side, height: side)
    }

    private static func renderStretchableCenter(for look: DrawnShadowLook, radius: Double) -> CGRect {
        let shape = renderShapeSize(for: look, radius: radius)
        let width = shape.width + look.left + look.right, height = shape.height + look.top + look.bottom
        return CGRect(x: (look.left + shape.width / 2 - 0.5) / width, y: (look.bottom + shape.height / 2 - 0.5) / height,
                      width: 1 / width, height: 1 / height)
    }

    /// The shadow of the window's shape at its size in the image (renderShapeSize), cut out where the window is,
    /// with the ring round it: what the system draws, in pixels at `key.scale`.
    private static func image(for key: ImageKey, look: DrawnShadowLook) -> CGImage? {
        if let made = images[key] { return made }
        let s = key.scale
        let shape = renderShapeSize(for: look, radius: Double(key.radius))
        let width = Int(((shape.width + look.left + look.right) * s).rounded()), height = Int(((shape.height + look.top + look.bottom) * s).rounded())
        // CoreGraphics is y up here: the bottom reach comes first.
        let shapeRect = CGRect(x: CGFloat(look.left) * s, y: CGFloat(look.bottom) * s, width: shape.width * s, height: shape.height * s)
        let outer = shapeRect.insetBy(dx: -1, dy: -1)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let window = shapeImage(size: shapeRect.size, radius: key.radius * s),
              let outline = shapeImage(size: outer.size, radius: key.radius * s + 1, corner: look.corner) else { return nil }
        // Cast from outside the bitmap. Erasing a black shape with its own antialiased mask
        // leaves some black at every partially covered corner pixel.
        let shift = shapeRect.maxX
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: shift, height: -CGFloat(look.drop) * s), blur: CGFloat(look.blur) * s,
                      color: CGColor(gray: 0, alpha: CGFloat(look.opacity)))
        ctx.draw(window, in: shapeRect.offsetBy(dx: -shift, dy: 0))
        ctx.restoreGState()
        if look.feather > 0 {
            ctx.setAlpha(look.feather)
            ctx.draw(outline, in: outer.insetBy(dx: -1, dy: -1))
        }
        ctx.setAlpha(look.ringOpacity)
        ctx.draw(outline, in: outer)
        ctx.setAlpha(1)
        // Nothing under the window itself: its see-through parts show what is behind it, as with the system's shadow.
        ctx.setBlendMode(.destinationOut)
        let cutout = look.corner == .solid ? solidPart(of: window) ?? window : window
        ctx.draw(cutout, in: shapeRect)
        let image = ctx.makeImage()
        images[key] = image
        return image
    }

    // The window already antialiases its edge. Erasing those pixels a second time thins the 1× outline.
    // Black on white gives a mask where only fully covered pixels are black.
    private static func solidPart(of window: CGImage) -> CGImage? {
        guard let mask = CGContext(data: nil, width: window.width, height: window.height, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: window.width, height: window.height)
        mask.setFillColor(gray: 1, alpha: 1)
        mask.fill(bounds)
        mask.draw(window, in: bounds)
        return mask.makeImage()?.copy(maskingColorComponents: [1, 255])
    }

    /// The window's shape, black, with the continuous corners macOS gives windows.
    private static func shapeImage(size: CGSize, radius: CGFloat, corner: DrawnShadowLook.Corner = .plain) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: width, height: height)
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.cornerCurve = .continuous
        layer.masksToBounds = corner != .solid
        switch corner {
        case .plain:
            layer.cornerRadius = radius
        case .solid:
            // The border follows the fill's curve. Clipping the layer would soften it twice.
            layer.cornerRadius = radius
            layer.borderWidth = 1
            layer.borderColor = CGColor(gray: 0, alpha: DrawnShadowLook.cornerBlend)
        case .blended:
            // Blend adjacent curves on the outline alone. The window cutout keeps its exact radius.
            ctx.setAlpha(DrawnShadowLook.cornerBlend)
            layer.cornerRadius = radius - 1
            layer.render(in: ctx)
            ctx.setAlpha(1)
            layer.cornerRadius = radius + 1
        }
        layer.render(in: ctx)
        return ctx.makeImage()
    }
}

/// The window server's word that Mission Control may be opening, posted as `name`: it made a Space, as it does for
/// Mission Control within 0.1 s of it opening, and otherwise only for a new desktop, an app going full screen or a screen
/// recording. AppKit has no word for it: a window's occlusion state changes as Mission Control opens only with Reduce
/// motion on (both on macOS 15.8.3, 24 Dec 2026).
@MainActor
enum MissionControlOpening {
    static let name = Notification.Name("CraMissionControlOpening")
    /// The window server's event it is posted for (ShadowInMissionControl.mayOpen).
    static let eventKey = "event"
    private static var watching = false

    private typealias Handler = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void

    /// Once per run; without the call, or on a macOS that never sends it, nothing is posted.
    static func watch() {
        guard !watching else { return }
        watching = true
        let any = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let main = dlsym(any, "CGSMainConnectionID"),
              let register = dlsym(any, "SLSRegisterConnectionNotifyProc") ?? dlsym(any, "CGSRegisterConnectionNotifyProc") else { return }
        let cid = unsafeBitCast(main, to: (@convention(c) () -> Int32).self)()
        let handler: Handler = { event, _, _, _, _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: MissionControlOpening.name, object: nil, userInfo: [MissionControlOpening.eventKey: event])
            }
        }
        for event in [ShadowInMissionControl.spaceMade, ShadowInMissionControl.frontChanged] {
            _ = unsafeBitCast(register, to: (@convention(c) (Int32, Handler, UInt32, UnsafeMutableRawPointer?) -> Int32).self)(cid, handler, event, nil)
        }
    }
}
