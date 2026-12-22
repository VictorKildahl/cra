import AppKit
import SwiftUI

/// Arc's Peek card bar (1.171, 3 Nov 2026): the page card's own 32 pt toolbar, not Little Arc's
/// strip. Back, forward and refresh from the card's edge as on a browser window's bar, the
/// address centred with its copy-link glyph, in the page's colour (white until it reports one).
@MainActor
final class PeekBarView: NSView {
    var onBack: () -> Void = {}
    var onForward: () -> Void = {}
    var onReload: () -> Void = {}
    var onEditURL: () -> Void = {}
    var onCopy: () -> Void = {}

    private let state: LittleWindowState
    private let back = ToolbarGlyphButton()
    private let forward = ToolbarGlyphButton()
    private let reload = ToolbarGlyphButton()
    private let url = ToolbarURLButton()

    init(state: LittleWindowState) {
        self.state = state
        super.init(frame: .zero)
        wantsLayer = true
        for b in [back, forward, reload] { addSubview(b) }
        addSubview(url)
        back.action = { [weak self] in self?.onBack() }
        forward.action = { [weak self] in self?.onForward() }
        reload.action = { [weak self] in self?.onReload() }
        url.action = { [weak self] in self?.onEditURL() }
        url.onCopy = { [weak self] in self?.onCopy() }
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private struct Shown: Equatable {
        var url = "", themeColor = ""
        var canGoBack = false, canGoForward = false, isLoading = false
    }

    private func observe() {
        observeChanges(of: { [weak state] in
            state.map { Shown(url: $0.url, themeColor: $0.themeColor, canGoBack: $0.canGoBack, canGoForward: $0.canGoForward, isLoading: $0.isLoading) }
        }, apply: { [weak self] shown in
            if let shown { self?.apply(shown) }
        })
    }

    /// PaneToolbarView's colours for a page card: the page's report, else white.
    private func apply(_ state: Shown) {
        let hex = ToolbarColor.hex(reported: state.themeColor, remembered: nil)
        let light = (hex.flatMap(HexColor.luminance) ?? 1) > 0.6
        let fill = hex.map { NSColor(hex: $0) } ?? .white
        let fg = light ? NSColor.black.withAlphaComponent(0.8) : NSColor(hex: "#E4E0D4")
        let fgDim = light ? NSColor.black.withAlphaComponent(0.6) : NSColor(hex: "#F0E6CC").withAlphaComponent(0.9)
        // The page toolbar's own rule (#694): Arc's grey on a light bar, where white didn't show.
        let buttonFill = Design.Ink.glyphHover(light: light), addressFill = ToolbarColor.addressHover(light: light)
        let hover = NSColor(white: buttonFill.white, alpha: buttonFill.alpha)
        let urlHover = NSColor(white: addressFill.white, alpha: addressFill.alpha)
        layer?.backgroundColor = fill.cgColor
        back.configure(symbol: "arrow.left", image: nil, help: L10n.tr("Go Back (⌘[)"), enabled: state.canGoBack, width: 37, iconSize: 15, tint: fgDim, hover: hover)
        forward.configure(symbol: "arrow.right", image: nil, help: L10n.tr("Go Forward (⌘])"), enabled: state.canGoForward, width: 37, iconSize: 15,
                          tint: fgDim, hover: hover)
        reload.configure(symbol: state.isLoading ? "xmark" : "arrow.clockwise", image: nil, help: L10n.tr("Refresh (⌘R)"), enabled: true, width: 37,
                         iconSize: 15, tint: fgDim, hover: hover, animated: true)
        let human = SuggestionEngine.humanURL(state.url)
        let host = AppSettings.siteKey(for: state.url) ?? human
        // Arc's Peek shows the path too ("example.com/peek"), dimmed after the host.
        url.isHidden = state.url.isEmpty
        url.show(host: host, path: human.hasPrefix(host) ? String(human.dropFirst(host.count)) : "", url: state.url, developer: false,
                 fg: fg, fgDim: fgDim, hover: urlHover, copyHover: hover)
        hovers = (hover, urlHover)
        needsLayout = true
    }

    private var hovers: (buttons: NSColor, address: NSColor) = (.clear, .clear)

    /// cra://debug?peekHover=<label>: the fills under the pointer on this bar, "bar=F6F8FA hover=black 5% url=black 5%", as
    /// toolbarHover reads the page's (#694). `hold`: the first button and refresh wear theirs, for a picture.
    func debugHover(hold: Bool) -> String {
        if hold { for b in [back, reload] { b.pointerHoverChecked(true) } }
        let bar = ToolbarColor.hex(reported: state.themeColor, remembered: nil).map { $0.replacingOccurrences(of: "#", with: "") } ?? "white"
        return "bar=\(bar) hover=\(PaneToolbarView.fillName(hovers.buttons)) url=\(PaneToolbarView.fillName(hovers.address))"
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        var x: CGFloat = 2.5
        for b in [back, forward, reload] {
            b.iconRowHeight = 26
            b.frame = NSRect(x: x, y: (h - 26) / 2, width: b.width, height: 26)
            x += b.width
        }
        // Centred on the card, clear of the buttons on either side.
        let room = max(0, bounds.width - 2 * (x + 6 + 8))
        let uw = min(url.idealWidth, room)
        url.frame = NSRect(x: (bounds.width - uw) / 2, y: (h - 28) / 2, width: uw, height: 28)
    }
}

/// Close, Expand and Add To Split beside the Peek card (Arc's confirmCloseModal,
/// openInSpaceExpander and openInSplit): round buttons in the space's darkest tone with its light
/// foreground for the glyph, each with Arc's tip. They rise under the pointer and give under a
/// press, and a shortcut presses its button as a click does (PeekControlLook, GitHub #385).
@MainActor
final class PeekControlsPanel: NSPanel {
    struct Button {
        let control: PeekControl
        let symbol: String
        let help: String
        let run: () -> Void
    }

    private let views: [PeekControlButton]
    private let controls: [PeekControl]
    /// For scenarios: the buttons beside the card, top to bottom.
    var debugControls: [PeekControl] { controls }
    /// Each button's round frame (screen), as the window last placed them.
    private var frames: [NSRect] = []
    /// The Close button's pill is up (GitHub #425): its frame, and the panel, are wide enough for it.
    private var hold: PeekCloseHold?
    private var narrowing: DispatchWorkItem?

    init(buttons: [Button]) {
        views = buttons.map { PeekControlButton(symbol: $0.symbol, help: $0.help, run: $0.run) }
        controls = buttons.map(\.control)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        let content = NSView()
        for v in views { content.addSubview(v) }
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// With the Peek in the browser window (PeekInWindow.swift), the view there that holds the buttons.
    var inWindowHost: PeekInWindowHost?
    /// The view the buttons are in, wherever it is.
    var content: NSView? { inWindowHost?.content ?? contentView }
    override var alphaValue: CGFloat { didSet { inWindowHost?.alphaValue = alphaValue } }
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        inWindowHost?.follow()
    }

    /// `frames`: each button's screen frame, top first.
    func place(_ frames: [NSRect], theme: SpaceTheme) {
        self.frames = frames
        layoutFrames(wide: hold != nil)
        // In the browser's appearance, as Arc's: white with the space's colour in Light (#1869).
        let tones = PeekControlTones(theme: theme, darkAppearance: SystemAppearance.shared.isDark,
                                     systemDark: SystemAppearance.shared.isDark)
        let fill = NSColor(srgbRed: tones.fill.r, green: tones.fill.g, blue: tones.fill.b, alpha: 1)
        let ink = NSColor(srgbRed: tones.ink.r, green: tones.ink.g, blue: tones.ink.b, alpha: 1)
        let scale = inWindowHost?.window?.backingScaleFactor ?? backingScaleFactor
        for v in views { v.paint(fill: fill, ink: ink, scale: scale) }
    }

    /// The panel around the buttons' frames, the Close button's as wide as its pill when `wide`.
    private func layoutFrames(wide: Bool) {
        let margin: CGFloat = 8  // room for the buttons' shadows
        var placed = frames
        if wide, let i = controls.firstIndex(of: .close), i < placed.count {
            placed[i].size.width = views[i].pillWidth
        }
        let all = placed.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -margin, dy: -margin)
        setFrame(all, display: false)
        for (v, f) in zip(views, placed) {
            v.frame = NSRect(x: f.minX - all.minX, y: f.minY - all.minY, width: f.width, height: f.height)
        }
    }

    /// Close becomes Arc's red Confirm pill (`hold`), or the round button again (nil), on Arc's spring.
    /// The panel widens at once and narrows once the pill has shrunk back.
    func showHold(_ hold: PeekCloseHold?) {
        guard hold != self.hold, let i = controls.firstIndex(of: .close) else { return }
        self.hold = hold
        narrowing?.cancel()
        narrowing = nil
        if hold != nil { layoutFrames(wide: true) }
        views[i].showHold(hold)
        guard hold == nil else { return }
        let narrow = DispatchWorkItem { [weak self] in
            guard let self, self.hold == nil else { return }
            self.layoutFrames(wide: false)
        }
        narrowing = narrow
        DispatchQueue.main.asyncAfter(deadline: .now() + views[i].holdSettling, execute: narrow)
    }

    /// Every button's tones, top first, for `cra://debug?peekControls` (#1869).
    func tonesReadout() -> String { views.map(\.tonesReadout).joined(separator: ", ") }

    /// The Close button for `cra://debug?peekClose`.
    func closeReadout() -> String {
        guard let i = controls.firstIndex(of: .close) else { return "-" }
        return views[i].readout
    }

    /// A shortcut for one of the buttons ran (PeekControl.pressed(byAction:)): it gives as under a
    /// click, at once, and springs back a moment later. The action doesn't wait for it.
    func pressFromKey(_ control: PeekControl) {
        guard let i = controls.firstIndex(of: control) else { return }
        views[i].pressBriefly()
    }
}

/// One round Peek button. Its fill, shadow and glyph are layers of its own (`face` inside
/// `scaler`), not the view's backing layer, which AppKit places: the press scales `scaler` about
/// its centre on Arc's press spring, the pointer lifts `face` and deepens its shadow on the hover
/// spring. Close also widens into Arc's red Confirm pill while a close waits (GitHub #425): `face`
/// grows from its left edge, its glyph stays put and "Confirm" slides in after it, inside `clip`.
final class PeekControlButton: NSView {
    private let run: () -> Void
    private let symbol: String
    private let help: String
    private let scaler = CALayer()
    private let face = CALayer()
    /// The capsule the glyphs and the text are cut to (`face` keeps its shadow unclipped).
    private let clip = CALayer()
    private let glyph = CALayer()
    /// The pill's glyph, white: `symbol`, or a hang-up phone for a call.
    private let holdGlyph = CALayer()
    private let label = CATextLayer()
    private var tooltip: ArcTooltipAnchorView?
    private var hovered = false
    private var pressed = false
    private var hold: PeekCloseHold?
    private var fill = NSColor.black
    private var ink = NSColor.white
    private var keyRelease: DispatchWorkItem?

    private static let labelFont = NSFont.systemFont(ofSize: PeekCloseHold.textSize, weight: .medium)
    private static let labelWidth = ceil((PeekCloseHold.text as NSString).size(withAttributes: [.font: labelFont]).width)

    init(symbol: String, help: String, run: @escaping () -> Void) {
        self.run = run
        self.symbol = symbol
        self.help = help
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        face.shadowColor = NSColor.black.cgColor
        face.shadowOffset = CGSize(width: 0, height: -PeekControlLook.shadowDrop)
        face.anchorPoint = CGPoint(x: 0, y: 0.5)
        clip.anchorPoint = .zero
        clip.masksToBounds = true
        for l in [glyph, holdGlyph] { l.contentsGravity = .center }
        holdGlyph.opacity = 0
        label.string = PeekCloseHold.text
        label.font = Self.labelFont
        label.fontSize = PeekCloseHold.textSize
        label.foregroundColor = NSColor(srgbRed: PeekCloseHold.ink.r, green: PeekCloseHold.ink.g, blue: PeekCloseHold.ink.b, alpha: 1).cgColor
        label.anchorPoint = CGPoint(x: 0, y: 0.5)
        label.opacity = 0
        clip.addSublayer(glyph)
        clip.addSublayer(holdGlyph)
        clip.addSublayer(label)
        face.addSublayer(clip)
        scaler.addSublayer(face)
        layer?.addSublayer(scaler)
        show(.of(hovered: false, pressed: false), spring: nil)
        tooltip = ArcTooltipAnchorView.attach(to: self, help: help)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The width of the Confirm pill, for a button of this height.
    var pillWidth: CGFloat { PeekCloseHold.pillWidth(textWidth: Self.labelWidth, button: PeekLayout.buttonSize) }
    /// How long the pill takes to settle, open or shut.
    var holdSettling: TimeInterval {
        let s = PeekCloseHold.spring
        let a = CASpringAnimation()
        (a.mass, a.stiffness, a.damping) = (1, s.stiffness, s.damping)
        return a.settlingDuration
    }

    func paint(fill: NSColor, ink: NSColor, scale: CGFloat) {
        self.fill = fill
        self.ink = ink
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.backgroundColor = (hold == nil ? fill : Self.holdFill).cgColor
        set(glyph, symbol: symbol, ink: ink, scale: scale)
        label.contentsScale = scale
        CATransaction.commit()
        needsLayout = true
    }

    private static var holdFill: NSColor {
        NSColor(srgbRed: PeekCloseHold.fill.r, green: PeekCloseHold.fill.g, blue: PeekCloseHold.fill.b, alpha: 1)
    }

    private func set(_ layer: CALayer, symbol: String, ink: NSColor, scale: CGFloat) {
        guard let image = SidebarSymbols.image(symbol, size: 15, weight: .semibold) else { return }
        let tinted = NSImage(size: image.size, flipped: false) { r in
            image.draw(in: r)
            ink.set()
            r.fill(using: .sourceAtop)
            return true
        }
        let s = tinted.recommendedLayerContentsScale(scale)
        layer.contents = tinted.layerContents(forContentsScale: s)
        layer.contentsScale = s
    }

    /// The round button's frame inside this view, which is wider while the pill is up.
    private var roundFrame: CGRect { CGRect(x: 0, y: 0, width: min(bounds.width, PeekLayout.buttonSize.width), height: bounds.height) }
    private func faceWidth(_ hold: PeekCloseHold?) -> CGFloat { hold == nil ? roundFrame.width : max(roundFrame.width, pillWidth) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scaler.bounds = bounds
        scaler.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = roundFrame
        let width = faceWidth(hold)
        face.bounds = CGRect(x: 0, y: 0, width: width, height: r.height)
        face.position = CGPoint(x: 0, y: r.midY)
        face.cornerRadius = r.height / 2
        face.shadowPath = Self.capsule(width: width, height: r.height)
        clip.bounds = face.bounds
        clip.position = .zero
        clip.cornerRadius = face.cornerRadius
        for l in [glyph, holdGlyph] {
            l.bounds = r
            l.position = CGPoint(x: r.midX, y: r.midY)
        }
        let size = label.preferredFrameSize()
        label.bounds = CGRect(origin: .zero, size: size)
        label.position = CGPoint(x: PeekCloseHold.textMinX(button: r.size) + (hold == nil ? Self.labelHiddenShift : 0), y: r.midY)
        CATransaction.commit()
    }

    /// Arc's `.move(edge: .leading)`: the text comes in from behind the glyph.
    private static var labelHiddenShift: CGFloat { -(PeekCloseHold.textMinX(button: PeekLayout.buttonSize) + labelWidth) }

    private static func capsule(width: CGFloat, height: CGFloat) -> CGPath {
        let radius = min(width, height) / 2
        return CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// For cra://debug?peekControls: its fill and its glyph's colour as sRGB hex, "fill=FDFDFF ink=212AFB" (#1869).
    var tonesReadout: String {
        func hex(_ c: NSColor) -> String {
            guard let s = c.usingColorSpace(.sRGB) else { return "-" }
            // Arc's shadedDark can leave 0...1 (extended sRGB): the byte the screen shows.
            func byte(_ v: CGFloat) -> Int { min(255, max(0, Int(round(v * 255)))) }
            return String(format: "%02X%02X%02X", byte(s.redComponent), byte(s.greenComponent), byte(s.blueComponent))
        }
        return "fill=\(hex(fill)) ink=\(hex(ink))"
    }

    /// Its face as drawn once settled (model values): size, fill as sRGB hex, the text's opacity and tip.
    var readout: String {
        let c = face.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
        let hex = c.map { String(format: "%02X%02X%02X", Int(round($0.redComponent * 255)), Int(round($0.greenComponent * 255)), Int(round($0.blueComponent * 255))) } ?? "-"
        return "\(Int(face.bounds.width))x\(Int(face.bounds.height)) fill=\(hex) text=\(String(format: "%.0f", label.opacity)) tip=\(tooltip?.text ?? "-")"
    }

    /// Close waits for a second close (`hold`), or is itself again (nil).
    func showHold(_ hold: PeekCloseHold?) {
        guard hold != self.hold else { return }
        self.hold = hold
        if let hold {
            set(holdGlyph, symbol: hold.symbol, ink: .white, scale: window?.backingScaleFactor ?? 2)
            tooltip.map { ($0.text, $0.keys) = TooltipShortcut.split(hold.help) }
        } else {
            tooltip.map { ($0.text, $0.keys) = TooltipShortcut.split(help) }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        let r = roundFrame
        let width = faceWidth(hold)
        let on = hold != nil
        let labelX = PeekCloseHold.textMinX(button: r.size) + (on ? 0 : Self.labelHiddenShift)
        animate([
            (face, "bounds.size.width", width),
            (face, "shadowPath", Self.capsule(width: width, height: r.height)),
            (face, "backgroundColor", (on ? Self.holdFill : fill).cgColor),
            (clip, "bounds.size.width", width),
            (glyph, "opacity", Float(on ? 0 : 1)),
            (holdGlyph, "opacity", Float(on ? 1 : 0)),
            (label, "opacity", Float(on ? 1 : 0)),
            (label, "position.x", labelX),
        ], spring: PeekCloseHold.spring)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        // activeAlways: the key window is the Peek's page, never this panel.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { setState(hovered: true, pressed: pressed, spring: PeekControlLook.hoverSpring) }
    override func mouseExited(with event: NSEvent) { setState(hovered: false, pressed: pressed, spring: PeekControlLook.hoverSpring) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        keyRelease?.cancel()
        setState(hovered: hovered, pressed: true, spring: PeekControlLook.pressSpring)
    }
    override func mouseDragged(with event: NSEvent) {
        // Arc's button lets go as the pointer leaves it and gives again as it comes back.
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        setState(hovered: inside, pressed: inside, spring: PeekControlLook.pressSpring)
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let ran = pressed && inside
        setState(hovered: inside, pressed: false, spring: PeekControlLook.pressSpring)
        if ran { run() }
    }

    /// A shortcut's press: down now, up after PeekControlLook.keyPressHold.
    func pressBriefly() {
        keyRelease?.cancel()
        setState(hovered: hovered, pressed: true, spring: PeekControlLook.pressSpring)
        let release = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.setState(hovered: self.hovered, pressed: false, spring: PeekControlLook.pressSpring)
        }
        keyRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekControlLook.keyPressHold, execute: release)
    }

    private func setState(hovered: Bool, pressed: Bool, spring: PeekControlLook.Spring) {
        guard hovered != self.hovered || pressed != self.pressed else { return }
        self.hovered = hovered
        self.pressed = pressed
        show(.of(hovered: hovered, pressed: pressed), spring: spring)
    }

    /// The layers' model values become `new` (so a picture taken now shows it), each springing
    /// there from where it is on screen.
    private func show(_ new: PeekControlLook, spring: PeekControlLook.Spring?) {
        let scale = CATransform3DMakeScale(new.scale, new.scale, 1)
        let lift = CATransform3DMakeTranslation(0, new.lift, 0)  // the layer's y is up
        animate([
            (scaler, "transform", NSValue(caTransform3D: scale)),
            (face, "transform", NSValue(caTransform3D: lift)),
            (face, "shadowOpacity", Float(new.shadowOpacity)),
            (face, "shadowRadius", new.shadowRadius),
        ], spring: spring)
    }

    private func animate(_ changes: [(CALayer, String, Any)], spring: PeekControlLook.Spring?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (l, key, value) in changes {
            let from = l.presentation()?.value(forKeyPath: key) ?? l.value(forKeyPath: key)
            l.setValue(value, forKeyPath: key)
            // Arc's SwiftUI springs run under Reduce Motion too.
            guard let spring else {
                l.removeAnimation(forKey: key)
                continue
            }
            let a = CASpringAnimation(keyPath: key)
            a.mass = 1
            a.stiffness = spring.stiffness
            a.damping = spring.damping
            a.fromValue = from
            a.toValue = value
            a.duration = a.settlingDuration
            l.add(a, forKey: key)
        }
        CATransaction.commit()
    }
}

/// The link or click the Peek grew out of, in the window's coordinates.
struct PeekSource {
    let tabID: UUID
    let rect: NSRect
    let fromLink: Bool
    /// How long a Peek waits for Chromium's answers before it opens or closes without them.
    static var wait: TimeInterval { forcedWait ?? 0.09 }
    /// `cra://debug?peekWait=<seconds>` (off: the 90 ms): a scenario on GitHub's slower virtual Mac, where the page's
    /// answer took longer and the Peek grew from the whole area, checks which link it uses, not how fast it answers.
    nonisolated(unsafe) static var forcedWait: TimeInterval?
    /// `cra://debug?peekOpening=<seconds>` (off: `PeekLayout.openDuration`): a scenario of what the card shows while it
    /// opens, on a machine whose page answers after the card has landed.
    nonisolated(unsafe) static var forcedOpening: TimeInterval?

    /// A Runtime.evaluate result's value (returnByValue), when it is an object.
    static func value(_ result: String?) -> [String: Any]? {
        result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .flatMap { ($0["result"] as? [String: Any])?["value"] as? [String: Any] }
    }

    /// A source script's answer: the rect (fractions), nil inside when the script answered null (no such link),
    /// nil outside when it didn't answer (an exception, or no result at all, #682).
    static func answer(_ result: String?) -> CGRect?? {
        guard let json = result.flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }),
              json["exceptionDetails"] == nil, let r = json["result"] as? [String: Any] else { return .none }
        if let v = r["value"] as? [String: Any] { return .some(PeekLayout.fraction(fromScript: v)) }
        if r["subtype"] as? String == "null" || r["value"] is NSNull { return .some(nil) }
        return .none
    }

    /// Page.captureScreenshot's picture.
    static func image(fromScreenshot shot: String?) -> CGImage? {
        shot.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) }
            .flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}

/// The Peek card and its buttons animate in a panel while the live window waits at its final size.
/// The transition uses the link's coordinates. The link itself stays on the page behind the panel.
/// The window server draws frames from PeekLayout without resizing the live page.
@MainActor
final class PeekTransition {
    /// The pictures' window, or with the Peek in the browser window the view there.
    private var panel: NSPanel?
    private var host: PeekInWindowHost?
    /// The card's shadow and clipped picture fade together.
    private let group = CALayer()
    private let shadow = CALayer()
    private let clip = CALayer()
    private let card = CALayer()
    private let buttons = CALayer()
    private let cardFrame: NSRect
    private let columnFrame: NSRect
    private let source: NSRect
    var pagePicture: CGImage?
    var swipeRequest: UUID?
    static let easeOutCubic = CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1)

    /// `card`, `column` and `source` (the link, or the whole area) in `window`'s coordinates; the
    /// pictures at the window's scale.
    init(over window: NSWindow, card frame: NSRect, cardImage: CGImage?, column: NSRect, columnImage: CGImage?,
         source: NSRect) {
        cardFrame = frame
        columnFrame = column
        self.source = source
        let view = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        view.wantsLayer = true
        if PeekInWindowHost.isOn {
            host = PeekInWindowHost(view, level: .transition, panel: nil)
        } else {
            panel = Self.makePanel(over: window, showing: view)
        }
        let scale = window.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        group.frame = view.bounds
        shadow.shadowColor = NSColor.black.cgColor
        // The card's own shadow (#2005), so the real card takes over from its picture without a change.
        shadow.shadowOpacity = PeekLayout.shadowOpacity
        shadow.shadowRadius = PeekLayout.shadowRadius
        shadow.shadowOffset = CGSize(width: 0, height: -PeekLayout.shadowDrop)
        clip.cornerRadius = PeekLayout.cornerRadius
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        card.contents = cardImage
        card.contentsGravity = .resize
        card.contentsScale = scale
        buttons.contents = columnImage
        buttons.contentsGravity = .resize
        buttons.contentsScale = scale
        clip.addSublayer(card)
        group.addSublayer(shadow)
        group.addSublayer(clip)
        view.layer?.addSublayer(group)
        view.layer?.addSublayer(buttons)
        place(PeekLayout.Moment(frame: frame, sourceOpacity: 0, buttonsOpacity: 1))
        // Nothing shows until open() or close() animates it: the panel reaches the screen before
        // the animations do, and its first frame showed the card at its final size.
        group.opacity = 0
        buttons.opacity = 0
        CATransaction.commit()
        host?.attach(to: window)
        if let panel {
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    private static func makePanel(over window: NSWindow, showing view: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = view
        return panel
    }

    /// The layers' places at one moment, without animation.
    private func place(_ m: PeekLayout.Moment) {
        let v = values(m)
        for (layer, frame) in [(shadow, v.frame), (clip, v.frame), (card, v.content), (buttons, v.column)] {
            layer.bounds = CGRect(origin: .zero, size: frame.size)
            layer.position = CGPoint(x: frame.midX, y: frame.midY)
        }
        shadow.shadowPath = v.shadowPath
    }

    private struct Values {
        var frame: CGRect, content: CGRect, column: CGRect, shadowPath: CGPath
    }

    private func values(_ m: PeekLayout.Moment) -> Values {
        let f = m.frame
        let r = min(PeekLayout.cornerRadius, f.width / 2, f.height / 2)
        return Values(frame: f, content: PeekLayout.content(in: f, card: cardFrame),
                      column: m.column ?? PeekLayout.column(columnFrame, card: cardFrame, frame: f),
                      shadowPath: CGPath(roundedRect: CGRect(origin: .zero, size: f.size), cornerWidth: r, cornerHeight: r, transform: nil))
    }

    /// Runs `moments` (sampled every 1/120 s over `duration`) on every layer, starting `lead` ahead.
    private func run(_ moments: [PeekLayout.Moment], duration: Double, keepEnd: Bool, lead: CFTimeInterval = PeekTransition.lead,
                     done: @escaping () -> Void) {
        let begin = CACurrentMediaTime() + lead
        let times = moments.indices.map { NSNumber(value: Double($0) / Double(max(1, moments.count - 1))) }
        let all = moments.map(values)
        func animate(_ layer: CALayer, _ keyPath: String, _ vals: [Any]) {
            let a = CAKeyframeAnimation(keyPath: keyPath)
            a.values = vals
            a.keyTimes = times
            a.calculationMode = .linear
            a.beginTime = layer.convertTime(begin, from: nil)
            a.duration = duration
            a.fillMode = keepEnd ? .both : .backwards
            a.isRemovedOnCompletion = !keepEnd
            layer.add(a, forKey: keyPath)
        }
        func frames(_ layer: CALayer, _ pick: (Values) -> CGRect) {
            animate(layer, "bounds", all.map { NSValue(rect: CGRect(origin: .zero, size: pick($0).size)) })
            animate(layer, "position", all.map { NSValue(point: CGPoint(x: pick($0).midX, y: pick($0).midY)) })
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        frames(shadow) { $0.frame }
        frames(clip) { $0.frame }
        frames(card) { $0.content }
        frames(buttons) { $0.column }
        animate(shadow, "shadowPath", all.map(\.shadowPath))
        animate(group, "opacity", moments.map { Float($0.cardOpacity) })
        animate(buttons, "opacity", moments.map { Float($0.buttonsOpacity) })
        let end = moments.last!
        place(end)
        group.opacity = Float(end.cardOpacity)
        buttons.opacity = Float(end.buttonsOpacity)
        CATransaction.commit()
    }

    private static func samples(_ duration: Double, _ moment: (Double) -> PeekLayout.Moment) -> [PeekLayout.Moment] {
        let n = max(2, Int((duration * 120).rounded(.up)) + 1)
        return (0..<n).map { moment(duration * Double($0) / Double(n - 1)) }
    }

    /// A new panel reaches the screen a frame or two after it is ordered in, and the main thread
    /// still has the page to focus: animations clocked from now lost their first 60 ms. They start
    /// this far ahead instead, held at their first frame until then.
    static let lead: CFTimeInterval = 1.0 / 60

    /// Swap in the first page without restarting the geometry animations.
    func updateOpeningCard(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.contents = image
        CATransaction.commit()
        CraLog.note("peek opening card shows the page after \(Int((CACurrentMediaTime() - openingStart) * 1000)) ms")
    }

    /// Expand's bounce (#1827): the card swells around `center` and settles, sampled from PeekLayout.expandPop. None with
    /// Reduce Motion on.
    static func pop(_ view: NSView, around center: CGPoint) {
        guard let layer = view.layer, !ReduceMotion.isOn else { return }
        let anchor = CGPoint(x: layer.bounds.minX + layer.bounds.width * layer.anchorPoint.x,
                             y: layer.bounds.minY + layer.bounds.height * layer.anchorPoint.y)
        let d = PeekLayout.expandPopDuration
        let n = Int((d * 120).rounded(.up)) + 1
        let animation = CAKeyframeAnimation(keyPath: "sublayerTransform")
        animation.values = (0..<n).map { i in
            let scale = CGFloat(PeekLayout.expandPop(at: d * Double(i) / Double(n - 1)))
            return NSValue(caTransform3D: CATransform3DMakeAffineTransform(PeekLayout.backdropTransform(scale: scale, around: center, anchor: anchor)))
        }
        animation.duration = d
        animation.calculationMode = .linear
        layer.add(animation, forKey: "peekBackdropScale")
    }

    /// The page behind a Peek drawn back to `scale` (across and down) around `center` (the view's coordinates), on
    /// `spring` from wherever it is now; at once without one, or with Reduce Motion on.
    static func scaleBackdrop(_ view: NSView, around center: CGPoint, to scale: CGSize, spring: PeekControlLook.Spring?) {
        guard let layer = view.layer else { return }
        let spring = ReduceMotion.isOn ? nil : spring
        let anchor = CGPoint(x: layer.bounds.minX + layer.bounds.width * layer.anchorPoint.x,
                             y: layer.bounds.minY + layer.bounds.height * layer.anchorPoint.y)
        let transform = CATransform3DMakeAffineTransform(PeekLayout.backdropTransform(scale: scale, around: center, anchor: anchor))
        let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        backdropTravels = spring != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        if let spring {
            let animation = backdropAnimation("sublayerTransform", spring)
            animation.fromValue = NSValue(caTransform3D: from)
            animation.toValue = NSValue(caTransform3D: transform)
            layer.add(animation, forKey: "peekBackdropScale")
        } else {
            layer.removeAnimation(forKey: "peekBackdropScale")
        }
        CATransaction.commit()
    }

    /// The page behind a Peek faded to `alpha` on `spring` from wherever it is now; at once without one.
    static func fadeBackdrop(_ view: NSView, to alpha: CGFloat, spring: PeekControlLook.Spring?) {
        guard let layer = view.layer else { view.alphaValue = alpha; return }
        let from = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.alphaValue = alpha
        layer.opacity = Float(alpha)
        if let spring {
            let animation = backdropAnimation("opacity", spring)
            animation.fromValue = from
            animation.toValue = Float(alpha)
            layer.add(animation, forKey: "peekBackdropFade")
        } else {
            layer.removeAnimation(forKey: "peekBackdropFade")
        }
        CATransaction.commit()
    }

    /// Arc's Peek springs as Core Animation takes them (PeekLayout.backdropSpring, #1826).
    static func backdropAnimation(_ keyPath: String, _ spring: PeekControlLook.Spring) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.mass = 1
        animation.stiffness = spring.stiffness
        animation.damping = spring.damping
        animation.duration = animation.settlingDuration
        return animation
    }

    /// Tests (cra://debug?peekShown): how far a layer drawn back by scaleBackdrop sits in from its bounds at the sides and at the
    /// top and bottom, as set now.
    static func inset(of layer: CALayer) -> CGSize {
        let t = CATransform3DGetAffineTransform(layer.sublayerTransform)
        return CGSize(width: layer.bounds.width * (1 - t.a) / 2, height: layer.bounds.height * (1 - t.d) / 2)
    }

    /// How long `spring` runs before it rests.
    static func settles(_ spring: PeekControlLook.Spring) -> TimeInterval { backdropAnimation("opacity", spring).settlingDuration }

    private var openingStart: CFTimeInterval = 0

    /// Out of the link (or the area) to the card's frame; `done` once it has landed.
    func open(done: @escaping () -> Void) {
        openingStart = CACurrentMediaTime()
        let still = ReduceMotion.isOn
        let d = PeekLayout.openDuration(reduceMotion: still)
        let runs = PeekSource.forcedOpening ?? d
        run(Self.samples(d) { PeekLayout.opening(from: self.source, to: self.cardFrame, at: $0, reduceMotion: still) },
            duration: runs, keepEnd: false, done: done)
        if let label = Self.bounceLabel { noteBounce(label, over: runs) }
        noteMotion("opens", over: runs)
    }

    /// `cra://debug?peekBounce=<label>`: the next Peek logs how far past its place the card goes as it opens (#2363).
    static var bounceLabel: String?

    private func noteBounce(_ label: String, over duration: Double) {
        Self.bounceLabel = nil
        var widest: CGFloat = 0
        for ms in stride(from: 200, through: Int(duration * 1000), by: 10) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.lead + Double(ms) / 1000) { [clip] in
                widest = max(widest, clip.presentation()?.bounds.width ?? 0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lead + duration + 0.1) { [clip, cardFrame, source] in
            let way = max(1, cardFrame.width - source.width)
            CraLog.note(String(format: "Cra peek bounce %@: past=%.2f%% rests=%.2f", label, 100 * (widest - cardFrame.width) / way,
                               clip.bounds.width - cardFrame.width))
        }
    }

    /// `cra://debug?peekMotion=<label>` (off: none): each Peek logs, as it opens and closes, how narrow its card got on the
    /// way against its own width, and whether the page behind moved: "Cra peek motion <label>: opens narrowest=0.21
    /// behind=moves". With Reduce Motion on the card stays at its place (1.00) and the page behind doesn't travel (still).
    static var motionLabel: String?
    private static var backdropTravels = false

    private func noteMotion(_ way: String, over duration: Double) {
        guard let label = Self.motionLabel else { return }
        let behind = Self.backdropTravels ? "moves" : "still"
        var narrowest = CGFloat.greatestFiniteMagnitude
        for ms in stride(from: 0, through: Int(duration * 1000), by: 10) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.lead + Double(ms) / 1000) { [clip] in
                narrowest = min(narrowest, clip.presentation()?.bounds.width ?? narrowest)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lead + duration + 0.05) { [cardFrame] in
            CraLog.note(String(format: "Cra peek motion %@: %@ narrowest=%.2f behind=%@", label, way, narrowest / max(1, cardFrame.width), behind))
        }
    }

    /// The card back into its link (or out to the area), from where it is or where a swipe left it; returns how long
    /// the motion runs.
    @discardableResult
    func close(to target: PeekLayout.CloseTarget, done: @escaping () -> Void) -> Double {
        let start = swipeMoment ?? .init(frame: cardFrame, sourceOpacity: 0, buttonsOpacity: 1)
        let lead = swipeMoment == nil ? 0 : Self.lead
        // Arc's 0.16 s into the link or the area; from a swipe, eased from where it left the card (#1757).
        let swiped = swipeMoment != nil
        let still = ReduceMotion.isOn
        let duration = PeekLayout.closeDuration(to: target, swiped: swiped, reduceMotion: still)
        run(Self.samples(duration) { PeekLayout.closing(from: start, to: target, swiped: swiped, at: $0, reduceMotion: still) },
            duration: duration, keepEnd: true, lead: lead, done: done)
        noteMotion("closes", over: duration)
        return duration
    }

    // MARK: Swipe to dismiss (#944)

    /// The buttons under the card: as a swipe shrinks the card and slides it right, it goes over them (Arc).
    private func putButtonsUnderCard() {
        guard let root = group.superlayer else { return }
        buttons.removeFromSuperlayer()
        root.insertSublayer(buttons, below: group)
    }

    /// Shows the pictures where a swipe has the card now, at once: the card whole, the buttons beside it.
    func follow(_ m: PeekLayout.Moment) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if group.superlayer?.sublayers?.last === buttons { putButtonsUnderCard() }
        for layer in [shadow, clip, card, buttons, group] { layer.removeAllAnimations() }
        place(m)
        group.opacity = 1
        buttons.opacity = Float(m.buttonsOpacity)
        CATransaction.commit()
        swipeMoment = m
    }

    /// Where the last `follow` put the card and its buttons.
    private(set) var swipeMoment: PeekLayout.Moment?


    /// Back to its place from `tug` on Arc's curve; `done` once it is there.
    func settle(from tug: CGFloat, done: @escaping () -> Void) {
        let d = PeekSwipe.settleDuration
        let rest = columnFrame
        run(Self.samples(d) { PeekSwipe.moment(card: self.cardFrame, column: rest, tug: PeekSwipe.settling(from: tug, at: $0)) },
            duration: d, keepEnd: true, lead: 0, done: done)
        swipeMoment = nil
    }

    func remove() {
        host?.removeFromSuperview()
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// A view's own drawing at its window's scale (the layer tree: Cra's views, not a page
    /// window), with `page` drawn over `pageRect` (the view's coordinates, y up) when given.
    static func picture(of view: NSView, page: CGImage? = nil, pageRect: NSRect = .zero) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        // AppKit hangs the subviews' layers under the view's only when the window displays;
        // before that render(in:) drew the card's navy background alone, without its bar or page.
        if let window = view.window { window.display() } else { view.displayIfNeeded() }
        guard let layer = view.layer else { return nil }
        let scale = view.window?.backingScaleFactor ?? 2
        let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.saveGState()
        if layer.isGeometryFlipped || view.isFlipped {
            ctx.translateBy(x: 0, y: view.bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx)
        ctx.restoreGState()
        if let page { ctx.draw(page, in: pageRect) }
        return ctx.makeImage()
    }
}
