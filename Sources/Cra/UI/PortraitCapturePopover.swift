import AppKit

/// Arc's Capture in Portrait Mode popover (ContentPanel's WindowScreenshotPopoverContent, Arc 1.176.1, GitHub #1295):
/// File ▸ Capture in Portrait Mode hangs it off the page's left edge. A preview of the page framed on its background,
/// the watermark switch in the preview's corner, then the site's colour, a colour slider and the desktop wallpaper;
/// its Capture in Portrait Mode button copies the full-size image and closes it. Geometry and image in CraCore's
/// PortraitCapture; the choices are remembered (UserDefaults, under Arc's key names).
@MainActor
final class PortraitCapturePopover: NSObject, NSPopoverDelegate {
    static let shared = PortraitCapturePopover()

    struct Source {
        /// The visible page, as the engine painted it.
        var page: NSImage
        /// The site's colour (the toolbar's), for Use Website Color.
        var siteColor: PortraitCapture.RGB?
        /// The desktop picture of the window's screen, when the Mac gives one.
        var wallpaperURL: URL?
        var wallpaper: NSImage?
    }

    private var popover: NSPopover?
    private(set) weak var content: PortraitCaptureView?
    var isShown: Bool { popover?.isShown == true }

    private var hoverTask: Task<Void, Never>?
    private var previewDeadline: ContinuousClock.Instant?
    private weak var hoverButton: ToolbarGlyphButton?

    func cancelHover() {
        hoverTask?.cancel()
        hoverTask = nil
        hoverButton = nil
        previewDeadline = nil
    }

    /// Prepare the page during the dwell so capture time does not add to the hover delay.
    func hover(_ button: ToolbarGlyphButton, inside: Bool) {
        guard inside else {
            if hoverButton === button {
                if isShown { checkExit() } else { cancelHover() }
            }
            return
        }
        guard !isShown, PortraitCapture.opensOnHover(
            secondsSinceMove: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)) else { return }
        cancelHover()
        hoverButton = button
        previewDeadline = .now + .milliseconds(150)
        hoverTask = Task { [weak button] in
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, let button, Self.takesHover(button.window),
                  !button.isHiddenOrHasHiddenAncestor, NSEvent.pressedMouseButtons == 0, !isShown else { return }
            button.action()
        }
    }

    /// Cra's window is the one in use. After a click in a Chromium page the page's own window has the keyboard, and the
    /// browser window is only the main one.
    static func takesHover(_ window: NSWindow?) -> Bool {
        guard let window, NSApp.isActive else { return false }
        return window.isKeyWindow || window.isMainWindow
    }

    private func checkExit() {
        hoverTask?.cancel()
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let point = NSEvent.mouseLocation
            if let b = hoverButton, let w = b.window, w.convertToScreen(b.convert(b.bounds, to: nil)).contains(point) { return }
            if content?.window?.frame.contains(point) == true { return }
            cancelHover()
            popover?.animates = false
            popover?.close()
        }
    }

    func deadline(for view: NSView?) -> ContinuousClock.Instant? {
        guard let view, hoverButton === view else { return nil }
        return previewDeadline
    }

    func show(relativeTo rect: NSRect, of view: NSView, edge: NSRectEdge, source: Source, capture: @escaping (Data, CGSize) -> Void) {
        popover?.performClose(nil)
        shownEdge = edge
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        p.appearance = NSAppearance(named: SystemAppearance.shared.isDark ? .darkAqua : .aqua)
        let v = PortraitCaptureView(source: source)
        v.onCapture = { [weak p] in
            let choices = PortraitCaptureChoices.current
            var source = source
            if choices.background == .wallpaper, let url = source.wallpaperURL {
                source.wallpaper = NSImage(contentsOf: url)
            }
            guard let image = PortraitCaptureRenderer.render(source: source, choices: choices) else { return }
            // Closed at once, not animated: the click is the capture, as in Arc.
            p?.close()
            // A 5088 px image takes a while to encode: off the main thread, then onto the clipboard.
            let size = image.size
            DispatchQueue.global(qos: .userInitiated).async {
                guard let png = image.rep.representation(using: .png, properties: [:]) else { return }
                DispatchQueue.main.async { capture(png, size) }
            }
        }
        let host = NSViewController()
        host.view = v
        host.preferredContentSize = v.frame.size
        p.contentViewController = host
        popover = p
        content = v
        if hoverButton === view {
            v.onExit = { [weak self] in self?.checkExit() }
        }
        p.show(relativeTo: rect, of: view, preferredEdge: edge)
    }

    func close() { popover?.performClose(nil) }

    // AppKit sends the outside click to the transient popover before its anchor.
    // Keep the preview for that first click, then let the next one dismiss it (#1295).
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard NSApp.currentEvent?.type == .leftMouseDown, let button = hoverButton,
              let window = button.window,
              window.convertToScreen(button.convert(button.bounds, to: nil)).contains(NSEvent.mouseLocation) else { return true }
        cancelHover()
        content?.onExit = nil
        return false
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        cancelHover()
        popover = nil
        content = nil
    }

    /// "portrait capture <label>: shown=… background=… position=… watermark=… page=WxH image=WxH" for scenarios.
    /// The side of its anchor the popover hangs off: .minX beside the page (File menu), .minY under the developer bar's button.
    private var shownEdge: NSRectEdge = .minX

    func debugState(_ label: String) -> String {
        let c = PortraitCaptureChoices.current
        guard let v = content, isShown else { return "portrait capture \(label): shown=0 background=\(c.background) watermark=\(c.hidesWatermark ? 0 : 1)" }
        let page = v.source.page.size
        let layout = PortraitCapture.layout(page: page, watermarkAspect: c.hidesWatermark ? nil : PortraitCaptureRenderer.watermarkAspect)
        return "portrait capture \(label): shown=1 background=\(c.background) position=\(String(format: "%.2f", c.colorPosition))"
            + " watermark=\(c.hidesWatermark ? 0 : 1) site=\(v.source.siteColor.map { $0.bytes.map(String.init).joined(separator: "/") } ?? "none")"
            + " wallpaper=\(v.source.wallpaper == nil ? 0 : 1) image=\(Int(layout.canvas.width))x\(Int(layout.canvas.height))"
            + " edge=\(shownEdge == .minY ? "under" : shownEdge == .minX ? "beside" : "other")"
    }

    /// What a click on the popover's controls does, for scenarios: website, wallpaper, watermark, color:<0…1>, capture.
    func debugPick(_ what: String) -> Bool {
        guard let v = content, isShown else { return false }
        return v.pick(what)
    }
}

/// The remembered choices, read and written through UserDefaults (Arc keeps them in its defaults too). A test
/// instance (CRA_DATA_DIR) keeps them in a file in its own data folder, as Picture in Picture's placement, so a
/// scenario never changes the user's.
enum PortraitCaptureChoices {
    private static let keys = [PortraitCapture.Choices.backgroundKey, PortraitCapture.Choices.colorPositionKey, PortraitCapture.Choices.hidesWatermarkKey]
    private static let testFile = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] == nil ? nil : AppPaths.file("portrait-capture.plist")

    static var current: PortraitCapture.Choices {
        get {
            if let testFile { return PortraitCapture.Choices(stored: (NSDictionary(contentsOf: testFile) as? [String: Any]) ?? [:]) }
            var stored: [String: Any] = [:]
            for k in keys { if let v = UserDefaults.standard.object(forKey: k) { stored[k] = v } }
            return PortraitCapture.Choices(stored: stored)
        }
        set {
            if let testFile { (newValue.stored as NSDictionary).write(to: testFile, atomically: true); return }
            for (k, v) in newValue.stored { UserDefaults.standard.set(v, forKey: k) }
        }
    }
}

/// Draws the framed page (the popover's preview and the copied image share it).
@MainActor
enum PortraitCaptureRenderer {
    /// "Captured with Cra": Cra's mark and the words, white, in Arc's 254 × 32 shape (ArcCaptureWatermark).
    static let watermark: NSImage = {
        let font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        let text = NSAttributedString(string: L10n.tr("Captured with Cra"), attributes: [.font: font, .foregroundColor: NSColor.black])
        let textSize = text.size()
        let size = NSSize(width: (40 + textSize.width + 1).rounded(.up), height: 32)
        return NSImage(size: size, flipped: false) { rect in
            if let url = Bundle.main.url(forResource: "cra-mark-mono", withExtension: "png", subdirectory: "brand"), let mark = NSImage(contentsOf: url) {
                mark.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
            }
            text.draw(at: NSPoint(x: 40, y: (32 - textSize.height) / 2 + 1))
            NSColor.white.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }()

    static var watermarkAspect: CGFloat { watermark.size.width / watermark.size.height }

    /// The copied image at Arc's size (5088 px wide), drawn; the caller encodes it.
    static func render(source: PortraitCaptureView.Source, choices: PortraitCapture.Choices) -> (rep: NSBitmapImageRep, size: CGSize)? {
        let layout = PortraitCapture.layout(page: source.page.size, watermarkAspect: choices.hidesWatermark ? nil : watermarkAspect)
        let w = Int(layout.canvas.width), h = Int(layout.canvas.height)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let srgb = rep.retagging(with: .sRGB), let ctx = NSGraphicsContext(bitmapImageRep: srgb) else { return nil }
        srgb.size = NSSize(width: w, height: h)
        // Drawn top-down, as the layout is given.
        ctx.cgContext.translateBy(x: 0, y: CGFloat(h))
        ctx.cgContext.scaleBy(x: 1, y: -1)
        let flipped = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped
        draw(source: source, choices: choices, canvas: CGRect(origin: .zero, size: layout.canvas), page: layout.page,
             frameWidth: PortraitCapture.frameWidth, rim: PortraitCapture.rimWidth, outerRadius: PortraitCapture.frameRadius,
             pageRadius: PortraitCapture.pageRadius, watermark: layout.watermark)
        NSGraphicsContext.restoreGraphicsState()
        return (srgb, layout.canvas)
    }

    /// The background, the glass ring, the page and the watermark, in a flipped context.
    static func draw(source: PortraitCaptureView.Source, choices: PortraitCapture.Choices, canvas: CGRect, page: CGRect,
                     frameWidth: CGFloat, rim: CGFloat, outerRadius: CGFloat, pageRadius: CGFloat, watermark: CGRect?) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: canvas).addClip()
        drawBackground(source: source, choices: choices, in: canvas)
        let frame = page.insetBy(dx: -frameWidth, dy: -frameWidth)
        NSColor.white.withAlphaComponent(PortraitCapture.frameAlpha).setFill()
        NSBezierPath(roundedRect: frame, xRadius: outerRadius, yRadius: outerRadius).fill()
        NSColor.white.withAlphaComponent(PortraitCapture.rimAlpha).setStroke()
        let rimPath = NSBezierPath(roundedRect: frame.insetBy(dx: rim / 2, dy: rim / 2), xRadius: outerRadius - rim / 2, yRadius: outerRadius - rim / 2)
        rimPath.lineWidth = rim
        rimPath.stroke()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: page, xRadius: pageRadius, yRadius: pageRadius).addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.page.draw(in: page, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        if let watermark {
            self.watermark.draw(in: watermark, from: .zero, operation: .sourceOver, fraction: PortraitCapture.watermarkAlpha,
                                respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    static func drawBackground(source: PortraitCaptureView.Source, choices: PortraitCapture.Choices, in rect: CGRect) {
        if choices.background == .wallpaper, let wallpaper = source.wallpaper, wallpaper.size.width > 0, wallpaper.size.height > 0 {
            // Aspect fill, centred.
            let scale = max(rect.width / wallpaper.size.width, rect.height / wallpaper.size.height)
            let size = CGSize(width: wallpaper.size.width * scale, height: wallpaper.size.height * scale)
            NSGraphicsContext.current?.imageInterpolation = .high
            wallpaper.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                           from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        let base = choices.background == .color ? PortraitCapture.sliderColor(at: choices.colorPosition)
            : source.siteColor ?? PortraitCapture.sliderColor(at: choices.colorPosition)
        let g = PortraitCapture.gradient(for: base)
        guard let gradient = NSGradient(starting: color(g.leading), ending: color(g.trailing)) else { return }
        // Along an axis 12° below the horizontal, from the top left (flipped: y grows down).
        let a = PortraitCapture.gradientAngle * .pi / 180
        let length = rect.width * cos(a) + rect.height * sin(a)
        let start = CGPoint(x: rect.minX, y: rect.minY)
        let end = CGPoint(x: rect.minX + length * cos(a), y: rect.minY + length * sin(a))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        gradient.draw(from: start, to: end, options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        NSGraphicsContext.restoreGraphicsState()
    }

    static func color(_ c: PortraitCapture.RGB) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
}

/// The popover's content: one view that draws Arc's controls and answers clicks on them.
@MainActor
final class PortraitCaptureView: NSView {
    var onExit: (() -> Void)? {
        didSet {
            guard onExit != nil else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited], owner: self))
        }
    }

    override func mouseExited(with event: NSEvent) { onExit?() }

    typealias Source = PortraitCapturePopover.Source
    private typealias L = PortraitCapture.Popover
    private(set) var source: Source
    var onCapture: () -> Void = {}
    private lazy var captureButton = SiteActionButton(title: L10n.tr("Capture in Portrait Mode"),
                                                      colors: SiteControlCenterColors(dark: SystemAppearance.shared.isDark)) { [weak self] in
        self?.onCapture()
    }
    private let watermark = PortraitWatermarkButton(frame: L.watermarkSwitch)
    private var dragging = false

    init(source: Source) {
        self.source = source
        super.init(frame: NSRect(origin: .zero, size: L.size))
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Capture in Portrait Mode"))
        captureButton.frame = L.button
        addSubview(captureButton)
        watermark.onClick = { [weak self] in self?.choices.hidesWatermark.toggle() }
        addSubview(watermark)
        updateWatermark()
        // A desktop picture can be 6K. Decode only a preview off the main thread.
        if let url = source.wallpaperURL {
            let pixels = Int(L.preview.width * 2)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                               kCGImageSourceThumbnailMaxPixelSize: pixels,
                               kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, options) else { return }
                DispatchQueue.main.async {
                    self?.source.wallpaper = NSImage(cgImage: thumbnail, size: .zero)
                    self?.needsDisplay = true
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var choices: PortraitCapture.Choices {
        get { PortraitCaptureChoices.current }
        set { PortraitCaptureChoices.current = newValue; updateWatermark(); needsDisplay = true }
    }

    private func updateWatermark() {
        let c = choices
        let color = c.background == .website ? source.siteColor : nil
        let base = PortraitCapture.gradient(for: color ?? PortraitCapture.sliderColor(at: c.colorPosition)).leading
        let light = c.background != .wallpaper && 0.299 * base.r + 0.587 * base.g + 0.114 * base.b > 0.5
        watermark.update(hidden: c.hidesWatermark, ink: light ? .black : .white)
    }

    private var websiteDot: CGRect { dotRect(x: L.websiteDotX) }
    private var wallpaperDot: CGRect { dotRect(x: L.wallpaperDotX) }
    private func dotRect(x: CGFloat) -> CGRect { CGRect(x: x - L.ring / 2, y: L.choiceMidY - L.ring / 2, width: L.ring, height: L.ring) }
    private var sliderHit: CGRect { L.slider.insetBy(dx: -2, dy: -6) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let c = choices
        // The preview: the background with the page in its small frame (no watermark: the switch says it).
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: L.preview, xRadius: L.previewRadius, yRadius: L.previewRadius).addClip()
        let page = L.pageRect(for: source.page.size)
        PortraitCaptureRenderer.draw(source: source, choices: c, canvas: L.preview, page: page, frameWidth: L.previewFrame, rim: 0.5,
                                     outerRadius: 3.5, pageRadius: 2, watermark: nil)
        NSGraphicsContext.restoreGraphicsState()
        // The site's colour.
        let site = source.siteColor.map(PortraitCaptureRenderer.color) ?? PortraitCaptureRenderer.color(PortraitCapture.sliderColor(at: c.colorPosition))
        drawDot(at: L.websiteDotX, chosen: c.background == .website) { rect in
            site.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
        drawSlider(position: c.colorPosition)
        drawDot(at: L.wallpaperDotX, chosen: c.background == .wallpaper && source.wallpaper != nil, size: L.wallpaperDot) { rect in
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: rect).addClip()
            if let w = source.wallpaper {
                let s = max(rect.width / w.size.width, rect.height / w.size.height)
                let size = CGSize(width: w.size.width * s, height: w.size.height * s)
                w.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                NSColor.secondaryLabelColor.withAlphaComponent(0.3).setFill()
                rect.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// A choice's dot; the chosen one sits in a white ring (Arc's selection).
    private func drawDot(at x: CGFloat, chosen: Bool, size: CGFloat = PortraitCapture.Popover.dot, fill: (CGRect) -> Void) {
        if chosen {
            NSColor.white.setFill()
            NSBezierPath(ovalIn: dotRect(x: x)).fill()
        }
        let d = chosen ? min(size, L.ring - 7) : size
        fill(CGRect(x: x - d / 2, y: L.choiceMidY - d / 2, width: d, height: d))
    }

    private func drawSlider(position: Double) {
        let track = L.slider
        let colors = PortraitCapture.sliderStops.map(PortraitCaptureRenderer.color)
        let locations = colors.indices.map { CGFloat($0) / CGFloat(colors.count - 1) }
        let path = NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2)
        locations.withUnsafeBufferPointer { buf in
            NSGradient(colors: colors, atLocations: buf.baseAddress!, colorSpace: .sRGB)?.draw(in: path, angle: 0)
        }
        let x = L.knobCenterX(for: position)
        let knob = CGRect(x: x - L.knob / 2, y: track.midY - L.knob / 2, width: L.knob, height: L.knob)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knob).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Clicks

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if sliderHit.contains(p) {
            dragging = true
            pickColor(at: p.x)
        } else if websiteDot.contains(p) {
            choices.background = .website
        } else if wallpaperDot.contains(p), source.wallpaper != nil {
            choices.background = .wallpaper
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if dragging { pickColor(at: p.x) }
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
    }

    private func pickColor(at x: CGFloat) {
        var c = choices
        c.background = .color
        c.colorPosition = L.sliderPosition(atX: x)
        choices = c
    }

    /// Scenarios' clicks (PortraitCapturePopover.debugPick).
    func pick(_ what: String) -> Bool {
        switch what {
        case "website": choices.background = .website
        case "wallpaper": guard source.wallpaper != nil else { return false }; choices.background = .wallpaper
        case "watermark": choices.hidesWatermark.toggle()
        case "capture": onCapture()
        default:
            guard what.hasPrefix("color:"), let v = Double(what.dropFirst(6)) else { return false }
            pickColor(at: L.knobCenterX(for: v))
        }
        return true
    }

    // MARK: Accessibility: Arc's buttons, pressable.

    /// Kept on the view: AppKit asks the same elements again and again.
    private lazy var axButtons: [Any] = [
        captureButton,
        watermark,
        PortraitCaptureAXButton(view: self, rect: websiteDot, label: { L10n.tr("Use Website Color") }) { [weak self] in _ = self?.pick("website") },
        PortraitCaptureAXButton(view: self, rect: wallpaperDot, label: { L10n.tr("Use Desktop Wallpaper") }) { [weak self] in _ = self?.pick("wallpaper") },
    ]

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityChildren() -> [Any]? { axButtons }
}

private final class PortraitWatermarkButton: SiteHoverView {
    private lazy var tip = ArcTooltipAnchorView.attach(to: self, help: "")
    private var slashed = false
    private var ink = NSColor.white
    private let mark = Bundle.main.url(forResource: "cra-mark-mono", withExtension: "png", subdirectory: "brand").flatMap { NSImage(contentsOf: $0) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        alphaValue = 0.5
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(hidden: Bool, ink: NSColor) {
        if hidden != slashed { tip.withdrawTip() }
        slashed = hidden
        self.ink = ink
        tip.text = hidden ? L10n.tr("Show Watermark") : L10n.tr("Hide Watermark")
        setAccessibilityLabel(tip.text)
        needsDisplay = true
    }

    override func refresh() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = ReduceMotion.isOn ? 0 : SiteHoverView.fadeDuration
            animator().alphaValue = hovered ? 1 : 0.5
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        ink.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        let glyph = r.insetBy(dx: 6, dy: 6)
        if let mark {
            let tinted = NSImage(size: glyph.size, flipped: false) { [ink] rect in
                mark.draw(in: rect)
                ink.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: glyph, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if slashed {
            ink.setStroke()
            let slash = NSBezierPath()
            slash.move(to: CGPoint(x: glyph.maxX - 1, y: glyph.minY + 1))
            slash.line(to: CGPoint(x: glyph.minX + 1, y: glyph.maxY - 1))
            slash.lineWidth = 1.5
            slash.lineCapStyle = .round
            slash.stroke()
        }
    }
}

private final class PortraitCaptureAXButton: NSAccessibilityElement {
    private weak var view: NSView?
    private let rect: CGRect
    private let label: () -> String
    private let press: () -> Void

    init(view: NSView, rect: CGRect, label: @escaping () -> String, press: @escaping () -> Void) {
        (self.view, self.rect, self.label, self.press) = (view, rect, label, press)
        super.init()
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label() }
    override func accessibilityParent() -> Any? { view }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityFrame() -> NSRect {
        guard let view, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(rect, to: nil))
    }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}
