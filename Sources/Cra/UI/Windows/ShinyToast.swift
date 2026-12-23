import AppKit
import QuartzCore

/// Arc's toast (Toasts.ShinyToastView): every short confirmation in Arc is one, "New Tab Created"
/// (⌘Return in the command bar with the sidebar hidden, GitHub #85), "Copied Current URL",
/// "Cannot Add New Pane" and the rest (`backgroundTabCreated`, `copyTabURL`, `maxNumberPanes`…), so
/// Cra shows all of its confirmations with this. Arc 1.171, measured 2 Nov 2026 at 1x: a 42 pt pill 8 pt below the top of the
/// page and 9 pt in from its right edge, 14 pt text with 12 pt either side. It springs in from its top centre
/// (≈0.3 s response, 4 % overshoot), stays 4.85 s after the last tab it announced (another one
/// bumps it by 4 %) and shrinks back into its top in 80 ms. Some of Arc's carry a button
/// ("Screenshot Copied to Clipboard" offers Save): a capsule after the text, and the toast stays
/// up while the pointer is on it.
///
/// Its look is Arc 1.177's (read from its binary, 14 Dec 2026, #1531; CraCore `ToastTones`): 12 pt continuous corners,
/// the theme's colours averaged at 80 % over the page, a black (dark) or white (light) sheen top to bottom, a one-pixel
/// black outline at 30 %, and semibold text.
@MainActor
final class ShinyToast {
    struct Action {
        let title: String
        /// A glyph button instead of the text capsule, given the button to anchor a menu to
        /// (Arc's Share on "Copied Current URL").
        var symbol: String? = nil
        let run: () -> Void
        var anchored: ((NSView, NSRect) -> Void)? = nil
        /// On a toast that stays: this button is its answer, so the toast goes with it (without
        /// its `onClose`, which is the ✕'s). Why? leaves the toast up.
        var answers = false

        /// Arc's Share glyph on "Copied Current URL" (Arc 1.171, browser windows and Little Arc):
        /// the macOS share menu for the address, from the button.
        static func share(_ url: String) -> Action {
            Action(title: L10n.tr("Share"), symbol: "square.and.arrow.up", run: {}, anchored: { view, rect in
                guard let u = SerializedURL.parse(url) else { return }
                NSSharingServicePicker(items: [u]).show(relativeTo: rect, of: view, preferredEdge: .minY)
            })
        }
    }

    /// The glyph button's toast (Arc 1.171, 3 Nov 2026, 2x captures): 47 pt tall, the text 13 pt in,
    /// 14.5 pt to a 29 × 27 pt button 13 pt from the end and 10 pt from the top and bottom.
    static let glyphHeight: CGFloat = 47
    static let glyphButton = CGSize(width: 29, height: 27)
    static let glyphPadding: CGFloat = 13
    static let glyphGap: CGFloat = 14.5

    static let height: CGFloat = 42
    static let padding: CGFloat = 12
    static let cornerRadius: CGFloat = 12
    /// Room around the pill in its panel, so the spring's overshoot isn't clipped.
    static let margin: CGFloat = 8
    static let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
    /// How long the toast stays up after the last message.
    static let visibleFor: TimeInterval = 4.85
    static let buttonFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let buttonHeight: CGFloat = 26
    static let buttonPadding: CGFloat = 10
    /// Between the text and the button.
    static let buttonGap: CGFloat = 10

    private let panel: NSPanel
    private let view = ToastView()
    private let pill = CAGradientLayer()
    private let label = CATextLayer()
    /// A key cap inside the text and the words after it (Arc's tip after hiding the sidebar by
    /// dragging: "You can use [⌘S] to easily show and hide your Sidebar!", #287; 1x capture, cap
    /// about 36 × 25 pt, radius 6, 8 pt either side, a wash of the text colour).
    private let cap = CALayer()
    private let capLabel = CATextLayer()
    private let labelAfter = CATextLayer()
    static let capFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let capHeight: CGFloat = 25
    static let capPadding: CGFloat = 8
    static let capGap: CGFloat = 8
    private let button = CALayer()
    private let buttonLabel = CATextLayer()
    private let buttonGlyph = CALayer()
    /// A second text capsule after the first (the protected video prompt's Once and Always).
    private let secondButton = CALayer()
    private let secondLabel = CATextLayer()
    private var second: Action?
    /// Between two buttons.
    static let buttonSpacing: CGFloat = 6
    /// A toast that stays until it is closed: an ✕ at its end, a round wash like the text button's.
    /// Arc's accessory under the toast: "Edit the shortcut ↗" under the full-screen hint (#1512, tonibiocic's Arc 1.177
    /// picture in Discussion #1511, measured against the 42 pt toast): a capsule of the toast's own fill, about 18 pt tall,
    /// its right edge 12 pt in from the toast's, 2 pt under it; 9.5 pt semibold text 8 pt in, a ↗ 5 pt after it, 9 pt
    /// to the end. It goes with the toast (its spring and pulse) and runs its action like the toast's button.
    private let accessoryPill = CAGradientLayer()
    private let accessoryLabel = CATextLayer()
    private let accessoryGlyph = CALayer()
    private var accessory: Action?
    static let accessoryFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
    static let accessoryHeight: CGFloat = 18
    static let accessoryGap: CGFloat = 2
    static let accessoryInset: CGFloat = 12
    static let accessoryLead: CGFloat = 8
    static let accessoryTrail: CGFloat = 9
    static let accessoryGlyphGap: CGFloat = 5
    static let accessoryGlyphSize = CGSize(width: 7, height: 7)
    /// How far below the pill the panel reaches for the accessory (0 without one).
    private var below: CGFloat = 0
    /// A toast that hangs from an icon (the Safari engine notice under the compass in the address field): the icon's
    /// frame in window coordinates, nil for one at the top right. It has a caret on its top edge that points up at the
    /// icon, springs out of the caret's tip, and goes only when told: fold() into the icon, or dismiss().
    private var hanging: NSRect?
    /// The caret: the pill's fill and sheen, and its outline on the two slanted sides.
    private let caret = CALayer()
    private let caretFill = CAShapeLayer()
    private let caretSheen = CAShapeLayer()
    private let caretEdge = CAShapeLayer()
    static let caretWidth: CGFloat = 18
    static let caretHeight: CGFloat = 8
    /// How far above the pill the panel reaches for the caret (0 without one).
    private var above: CGFloat = 0
    /// fold(): the pill shrinks into its caret's tip, fading over the last part.
    static let foldDuration: TimeInterval = 0.45
    private let closeButton = CALayer()
    private let closeGlyph = CALayer()
    private var persistent = false
    private var onClose: (() -> Void)?
    static let closeSize: CGFloat = 26
    static let closeGap: CGFloat = 6
    private var hide: DispatchWorkItem?
    private var swipe = ToastSwipe()
    private var action: Action?
    /// The whole toast is a button (Arc's "New Tab Created" opens its tab, #543): a click anywhere on it
    /// runs this. Arc 1.173.1 (20 Nov 2026, live): the pointing hand over it and no change to its fill; after
    /// the click the tab is in front and the toast stays, going on its time.
    private var onTap: (() -> Void)?
    /// The toast up now opens something when clicked: a toast with nothing to open replaces it.
    var isTappable: Bool { isShown && onTap != nil }
    /// The text colour: the button is a wash of it.
    private var buttonTint = NSColor.black
    /// What show(…) was given besides the text, for follow(page:in:) to lay the toast out again in a window that
    /// cuts it more or less, and the toast's width before the window cuts it.
    /// The key cap the toast shows now, with the words after it (WindowFullscreenEscape's "again" hint, #1398).
    private(set) var keyCap: (keys: String, after: String)?
    private var colors: Colors?
    private var wantedWidth: CGFloat = 0

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 140, height: Self.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        view.frame = panel.contentLayoutRect
        view.wantsLayer = true
        panel.contentView = view
        pill.cornerRadius = Self.cornerRadius
        pill.cornerCurve = .continuous
        pill.borderWidth = 1
        label.font = Self.font
        label.fontSize = Self.font.pointSize
        label.alignmentMode = .center
        label.foregroundColor = NSColor.black.cgColor
        pill.addSublayer(label)
        for l in [labelAfter, capLabel] {
            l.alignmentMode = .left
            pill.addSublayer(l)
        }
        labelAfter.font = Self.font
        labelAfter.fontSize = Self.font.pointSize
        capLabel.font = Self.capFont
        capLabel.fontSize = Self.capFont.pointSize
        capLabel.alignmentMode = .center
        cap.cornerRadius = 6
        cap.cornerCurve = .continuous
        pill.insertSublayer(cap, below: capLabel)
        button.cornerRadius = Self.buttonHeight / 2
        button.cornerCurve = .continuous
        buttonLabel.font = Self.buttonFont
        buttonLabel.fontSize = Self.buttonFont.pointSize
        buttonLabel.alignmentMode = .center
        button.addSublayer(buttonLabel)
        buttonGlyph.contentsGravity = .center
        button.addSublayer(buttonGlyph)
        pill.addSublayer(button)
        secondButton.cornerRadius = Self.buttonHeight / 2
        secondButton.cornerCurve = .continuous
        secondLabel.font = Self.buttonFont
        secondLabel.fontSize = Self.buttonFont.pointSize
        secondLabel.alignmentMode = .center
        secondButton.addSublayer(secondLabel)
        pill.addSublayer(secondButton)
        closeButton.cornerRadius = Self.closeSize / 2
        closeGlyph.contentsGravity = .center
        closeButton.addSublayer(closeGlyph)
        pill.addSublayer(closeButton)
        accessoryPill.cornerCurve = .continuous
        accessoryPill.borderWidth = 1
        accessoryLabel.font = Self.accessoryFont
        accessoryLabel.fontSize = Self.accessoryFont.pointSize
        accessoryLabel.alignmentMode = .left
        accessoryPill.addSublayer(accessoryLabel)
        accessoryGlyph.contentsGravity = .resizeAspect
        accessoryPill.addSublayer(accessoryGlyph)
        accessoryPill.isHidden = true
        // In the pill's own layer, below its bounds, so the toast's spring and pulse carry it.
        pill.addSublayer(accessoryPill)
        // Above its bounds the same way, so the spring and the fold carry it.
        for l in [caretFill, caretSheen, caretEdge] { caret.addSublayer(l) }
        caretEdge.fillColor = nil
        caret.isHidden = true
        pill.addSublayer(caret)
        view.layer?.addSublayer(pill)
        view.onHover = { [weak self] inside in self?.hovered(inside) }
        view.onClick = { [weak self] point in self?.clicked(at: point) }
        view.onMove = { [weak self] point in self?.moved(to: point) }
        view.onScroll = { [weak self] event in self?.scrolled(event) }
        view.onPress = { [weak self] in self?.swipe.begin() }
        view.onDrag = { [weak self] dx, up in self?.dragged(dx: dx, up: up) }
    }

    /// cra://debug?toastSwipe: the scroll events of two fingers going `way` (right, left, up, down) `points` over the
    /// pill, made as a trackpad sends them and handed to the toast's view as the window server hands them.
    func debugSwipe(_ way: String, points: CGFloat) {
        guard isShown else { return }
        let at = panel.frame.insetBy(dx: Self.margin, dy: Self.margin)
        func event(_ phase: CGScrollPhase, dx: CGFloat, dy: CGFloat) -> NSEvent? {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx),
                                   wheel3: 0) else { return nil }
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(dy))
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: Double(dx))
            cg.location = CGPoint(x: at.midX, y: (NSScreen.screens.first?.frame.height ?? 0) - at.midY)
            return NSEvent(cgEvent: cg)
        }
        // The deltas follow the device's scroll direction setting; natural: the content goes the fingers' way.
        let natural = event(.began, dx: 0, dy: 0)?.isDirectionInvertedFromDevice ?? true
        let sign: CGFloat = natural ? 1 : -1
        let (fx, fy): (CGFloat, CGFloat) = way == "right" ? (1, 0) : way == "left" ? (-1, 0) : way == "up" ? (0, 1) : (0, -1)
        let steps = max(1, Int(points / 4))
        let events = [event(.began, dx: 0, dy: 0)]
            + (0..<steps).map { _ in event(.changed, dx: 4 * fx * sign, dy: -4 * fy * sign) } + [event(.ended, dx: 0, dy: 0)]
        for e in events.compactMap({ $0 }) where isShown { view.scrollWheel(with: e) }
    }

    var isShown: Bool { panel.parent != nil }
    /// What the toast says now (`cra://debug?toastShown`).
    private(set) var text = ""
    /// The pill on the screen, without the panel's margin (`cra://debug?toastFrame`).
    var frame: NSRect {
        let f = panel.frame.insetBy(dx: Self.margin, dy: Self.margin)
        return NSRect(x: f.minX, y: f.minY + below, width: f.width, height: f.height - below - above)
    }

    /// The tip of a hanging toast's caret on the screen, nil for a toast at the top right (`cra://debug?engineNotice`).
    var caretTip: NSPoint? {
        guard isShown, hanging != nil, !caret.isHidden else { return nil }
        return NSPoint(x: frame.minX + caret.frame.midX, y: frame.maxY + Self.caretHeight)
    }

    /// The panel's frame for the pill at `local` (window coordinates): the margin all round, and room under it for the
    /// accessory.
    private func panelFrame(_ local: NSRect, in window: NSWindow) -> NSRect {
        let room = NSRect(x: local.minX, y: local.minY - below, width: local.width, height: local.height + below + above)
        return window.convertToScreen(room.insetBy(dx: -Self.margin, dy: -Self.margin))
    }

    /// A point in the panel's view, in the pill's coordinates.
    private func pillPoint(_ point: NSPoint) -> NSPoint { NSPoint(x: point.x - Self.margin, y: point.y - Self.margin - below) }

    /// A click on the middle of the pill through the event queue, as the pointer's (cra://debug?clickToast=1,
    /// scenario background-tab-toast). False when no toast is up to take it.
    func testClick() -> Bool {
        guard isShown, !panel.ignoresMouseEvents else { return false }
        TestGesture.click(at: NSPoint(x: Self.margin + pill.bounds.width / 2, y: Self.margin + below + pill.bounds.height / 2), in: panel)
        return true
    }

    /// A toast that stays (onClose) keeps to the page's top right as the window resizes, sidebar
    /// toggles included; one that goes on its time isn't moved.
    func follow(page: NSRect, in window: NSWindow) {
        guard isShown, persistent, panel.parent === window else { return }
        let local = ToastPlacement.frame(size: CGSize(width: wantedWidth, height: pill.bounds.height), page: page,
                                         window: NSRect(origin: .zero, size: window.frame.size))
        // The window cuts it more or less than before: laid out again, its text ending in "…" or whole again.
        if local.width != pill.bounds.width, let colors { return layOut(page: page, in: window, colors: colors) }
        panel.setFrame(panelFrame(local, in: window), display: false)
    }

    /// Shows `text` at the top right of `page` (window coordinates) over `window`'s pages.
    /// `fill` under a gradient from `top` to `bottom`, inside an `outline` one pixel wide.
    typealias Colors = (fill: NSColor, top: NSColor, bottom: NSColor, outline: NSColor, text: NSColor)

    /// `onClose`: the toast stays until its ✕ is pressed (or its action runs), and this is told
    /// then; something Cra has to be sure the user saw. Without it, the toast goes on its time.
    /// `second`: another text button after `action`'s (neither with a glyph).
    /// `hanging`: the toast hangs under that frame (window coordinates) instead of the page's top right, and stays until
    /// fold() or dismiss().
    func show(_ text: String, keyCap: (keys: String, after: String)? = nil, action: Action? = nil, second: Action? = nil,
              accessory: Action? = nil, page: NSRect, in window: NSWindow, theme: SpaceTheme, onClose: (() -> Void)? = nil,
              onTap: (() -> Void)? = nil, hanging: NSRect? = nil) {
        show(text, keyCap: keyCap, action: action, second: second, accessory: accessory, page: page, in: window,
             colors: Self.colors(theme), onClose: onClose, onTap: onTap, hanging: hanging)
    }

    /// `keyCap`: `text`, then the keys in a cap, then `after` (no button with it). `accessory`: Arc's link under the
    /// toast (with a cap too). `onTap`: the whole toast is a button that runs it.
    func show(_ text: String, keyCap: (keys: String, after: String)? = nil, action: Action? = nil, second: Action? = nil,
              accessory: Action? = nil, page: NSRect, in window: NSWindow, colors: Colors, onClose: (() -> Void)? = nil,
              onTap: (() -> Void)? = nil, hanging: NSRect? = nil) {
        self.hanging = hanging
        self.action = action
        self.accessory = accessory
        self.second = action?.symbol == nil ? action.flatMap { _ in second } : nil
        self.onTap = onTap
        persistent = onClose != nil
        self.onClose = onClose
        self.text = text
        self.keyCap = keyCap
        self.colors = colors
        layOut(page: page, in: window, colors: colors)
        if !isShown {
            // Opening the tab's page holds the main thread for ~0.1 s, so the toast waits for the
            // next turn, invisible: started now, its first frame showed it most of the way in.
            setOpacity(0)
            window.addChildWindow(panel, ordered: .above)
            DispatchQueue.main.async { [weak self] in self?.springIn() }
        } else {
            if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
            setOpacity(1)
            // Another message while it is up: Arc bumps it (1 → 1.044 → 1 in ~0.2 s) and restarts its time.
            DispatchQueue.main.async { [weak self] in self?.pulse() }
        }
        scheduleHide()
    }

    /// Lays out what show(…) was given at the top right of `page` in `window`, cut to the window when the toast is
    /// wider (ToastPlacement), its text then ending in "…".
    private func layOut(page: NSRect, in window: NSWindow, colors: Colors) {
        let closeRoom = persistent ? Self.closeGap + Self.closeSize : 0
        let glyph = action?.symbol
        let measure = { (t: String, f: NSFont) in ceil((t as NSString).size(withAttributes: [.font: f]).width) }
        let capWidth = keyCap.map { measure($0.keys, Self.capFont) + 2 * Self.capPadding }
        let afterWidth = keyCap.map { measure($0.after, Self.font) } ?? 0
        let lead = measure(text, Self.font)
        // A cap that starts the toast (Arc's "[⎋] again to exit fullscreen") sits as far in from the pill's left edge as
        // from its top and bottom, with no gap before it.
        // capLead: from the text's start (`padding` in) to the cap.
        let capLead = lead > 0 ? lead + Self.capGap : (Self.height - Self.capHeight) / 2 - Self.padding
        let textWidth = capWidth.map { capLead + $0 + Self.capGap + afterWidth } ?? lead
        let buttonWidth = glyph != nil ? Self.glyphButton.width
            : action.map { ceil(($0.title as NSString).size(withAttributes: [.font: Self.buttonFont]).width) + 2 * Self.buttonPadding }
        let secondWidth = self.second.map { ceil(($0.title as NSString).size(withAttributes: [.font: Self.buttonFont]).width) + 2 * Self.buttonPadding }
        let secondRoom = secondWidth.map { $0 + Self.buttonSpacing } ?? 0
        let height = glyph != nil ? Self.glyphHeight : Self.height
        wantedWidth = glyph != nil ? Self.glyphPadding + textWidth + Self.glyphGap + Self.glyphButton.width + Self.glyphPadding
            : textWidth + 2 * Self.padding + (buttonWidth.map { $0 + Self.buttonGap - Self.padding + (Self.height - Self.buttonHeight) / 2 } ?? 0)
                + secondRoom + closeRoom
        // At the top right of what the window shows of the page, which runs past its edge beside the Library, and cut to
        // the window when it is wider: `cut` comes off the text, which then ends in "…".
        // Or under the icon it hangs from, its caret pointing up at it.
        let bounds = NSRect(origin: .zero, size: window.frame.size), size = CGSize(width: wantedWidth, height: height)
        let hung = hanging.map { ToastPlacement.hanging(size: size, under: $0, page: page, window: bounds, corner: Self.cornerRadius,
                                                        caretHalfWidth: Self.caretWidth / 2) }
        let local = hung?.frame ?? ToastPlacement.frame(size: size, page: page, window: bounds)
        let width = local.width, cut = wantedWidth - local.width
        below = accessory == nil ? 0 : Self.accessoryGap + Self.accessoryHeight
        above = hung == nil ? 0 : Self.caretHeight
        panel.setFrame(panelFrame(local, in: window), display: false)
        let scale = window.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Anchored at the top centre, where Arc's toast grows from; a hanging one at its caret's tip, the icon.
        pill.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if let hung {
            pill.anchorPoint = CGPoint(x: hung.caretX / width, y: (height + Self.caretHeight) / height)
            pill.position = CGPoint(x: Self.margin + hung.caretX, y: Self.margin + below + height + Self.caretHeight)
            layOutCaret(at: hung.caretX, top: height, colors: colors, scale: window.backingScaleFactor)
        } else {
            pill.anchorPoint = CGPoint(x: 0.5, y: 1)
            pill.position = CGPoint(x: Self.margin + width / 2, y: Self.margin + below + height)
        }
        caret.isHidden = hung == nil
        // Top to bottom (a layer's y runs up).
        pill.backgroundColor = colors.fill.cgColor
        pill.colors = [colors.bottom.cgColor, colors.top.cgColor]
        pill.borderColor = colors.outline.cgColor
        pill.borderWidth = 1 / scale
        label.foregroundColor = colors.text.cgColor
        label.contentsScale = scale
        label.string = text
        let lineHeight = ceil(Self.font.ascender - Self.font.descender)
        let textX = glyph != nil ? Self.glyphPadding : Self.padding
        label.frame = cut > 0 ? CGRect(x: textX, y: (height - lineHeight) / 2, width: ToastPlacement.texts([textWidth], cut: cut)[0], height: lineHeight)
            : CGRect(x: buttonWidth == nil ? 0 : textX, y: (height - lineHeight) / 2, width: buttonWidth == nil ? width : textWidth, height: lineHeight)
        // An uncut toast's text is drawn as before.
        label.truncationMode = cut > 0 ? .end : .none
        labelAfter.truncationMode = label.truncationMode
        cap.isHidden = keyCap == nil
        capLabel.isHidden = keyCap == nil
        labelAfter.isHidden = keyCap == nil
        if let keyCap, let capWidth {
            // Cut, the words after the cap give up their width first, then the words before it.
            let kept = ToastPlacement.texts([lead, afterWidth], cut: cut)
            label.alignmentMode = .left
            label.frame = CGRect(x: Self.padding, y: (height - lineHeight) / 2, width: kept[0], height: lineHeight)
            cap.frame = CGRect(x: Self.padding + capLead - (lead - kept[0]), y: (height - Self.capHeight) / 2, width: capWidth, height: Self.capHeight)
            cap.backgroundColor = colors.text.withAlphaComponent(0.1).cgColor
            let capLine = ceil(Self.capFont.ascender - Self.capFont.descender)
            capLabel.frame = CGRect(x: cap.frame.minX, y: (height - capLine) / 2, width: capWidth, height: capLine)
            capLabel.string = keyCap.keys
            capLabel.foregroundColor = colors.text.cgColor
            capLabel.contentsScale = scale
            labelAfter.frame = CGRect(x: cap.frame.maxX + Self.capGap, y: (height - lineHeight) / 2, width: kept[1], height: lineHeight)
            labelAfter.string = keyCap.after
            labelAfter.foregroundColor = colors.text.cgColor
            labelAfter.contentsScale = scale
        } else {
            label.alignmentMode = .center
        }
        button.isHidden = buttonWidth == nil
        buttonLabel.isHidden = glyph != nil
        buttonGlyph.isHidden = glyph == nil
        if let glyph {
            // A wash of white over the pill (60 % on a light toast, 15 % on a dark one) with an
            // outline of the text colour, the glyph in the text colour.
            let dark = (colors.text.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) > 0.5
            let b = Self.glyphButton
            button.frame = CGRect(x: width - Self.glyphPadding - b.width, y: (height - b.height) / 2, width: b.width, height: b.height)
            button.cornerRadius = 7
            button.borderWidth = 1
            button.borderColor = colors.text.withAlphaComponent(dark ? 0.2 : 0.3).cgColor
            let fill = colors.fill.withAlphaComponent(1)
            button.backgroundColor = (fill.blended(withFraction: dark ? 0.15 : 0.6, of: .white) ?? fill).cgColor
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [colors.text]))
            buttonGlyph.contents = NSImage(systemSymbolName: glyph, accessibilityDescription: action?.title)?.withSymbolConfiguration(config)
            buttonGlyph.contentsScale = scale
            buttonGlyph.frame = CGRect(origin: .zero, size: b)
        } else if let buttonWidth, let action {
            button.cornerRadius = Self.buttonHeight / 2
            button.borderWidth = 0
            let inset = (Self.height - Self.buttonHeight) / 2
            button.frame = CGRect(x: width - inset - closeRoom - secondRoom - buttonWidth, y: inset, width: buttonWidth, height: Self.buttonHeight)
            buttonTint = colors.text
            button.backgroundColor = colors.text.withAlphaComponent(0.1).cgColor
            buttonLabel.foregroundColor = colors.text.cgColor
            buttonLabel.contentsScale = scale
            buttonLabel.string = action.title
            let buttonLine = ceil(Self.buttonFont.ascender - Self.buttonFont.descender)
            buttonLabel.frame = CGRect(x: 0, y: (Self.buttonHeight - buttonLine) / 2, width: buttonWidth, height: buttonLine)
        }
        secondButton.isHidden = secondWidth == nil
        if let secondWidth, let second = self.second {
            let inset = (Self.height - Self.buttonHeight) / 2
            secondButton.frame = CGRect(x: width - inset - closeRoom - secondWidth, y: inset, width: secondWidth, height: Self.buttonHeight)
            secondButton.backgroundColor = colors.text.withAlphaComponent(0.1).cgColor
            secondLabel.foregroundColor = colors.text.cgColor
            secondLabel.contentsScale = scale
            secondLabel.string = second.title
            let line = ceil(Self.buttonFont.ascender - Self.buttonFont.descender)
            secondLabel.frame = CGRect(x: 0, y: (Self.buttonHeight - line) / 2, width: secondWidth, height: line)
        }
        accessoryPill.isHidden = accessory == nil
        if let accessory {
            let textWidth = ceil((accessory.title as NSString).size(withAttributes: [.font: Self.accessoryFont]).width)
            let g = Self.accessoryGlyphSize
            let w = Self.accessoryLead + textWidth + Self.accessoryGlyphGap + g.width + Self.accessoryTrail
            let h = Self.accessoryHeight
            accessoryPill.frame = CGRect(x: width - Self.accessoryInset - w, y: -Self.accessoryGap - h, width: w, height: h)
            accessoryPill.cornerRadius = h / 2
            accessoryPill.backgroundColor = colors.fill.cgColor
            accessoryPill.colors = [colors.bottom.cgColor, colors.top.cgColor]
            accessoryPill.borderColor = colors.outline.cgColor
            accessoryPill.borderWidth = 1 / scale
            let line = ceil(Self.accessoryFont.ascender - Self.accessoryFont.descender)
            accessoryLabel.frame = CGRect(x: Self.accessoryLead, y: (h - line) / 2, width: textWidth, height: line)
            accessoryLabel.string = accessory.title
            accessoryLabel.foregroundColor = colors.text.cgColor
            accessoryLabel.contentsScale = scale
            let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold).applying(.init(paletteColors: [colors.text]))
            accessoryGlyph.contents = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?.withSymbolConfiguration(config)
            accessoryGlyph.contentsScale = scale
            accessoryGlyph.frame = CGRect(x: Self.accessoryLead + textWidth + Self.accessoryGlyphGap, y: (h - g.height) / 2,
                                          width: g.width, height: g.height)
            buttonTint = colors.text
        }
        closeButton.isHidden = !persistent
        if persistent {
            let s = Self.closeSize
            closeButton.frame = CGRect(x: width - (height - s) / 2 - s, y: (height - s) / 2, width: s, height: s)
            // Only the glyph at rest; the round fill shows under the pointer (moved(to:)).
            closeButton.backgroundColor = NSColor.clear.cgColor
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [colors.text]))
            closeGlyph.contents = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.tr("Close"))?.withSymbolConfiguration(config)
            closeGlyph.contentsScale = scale
            closeGlyph.frame = CGRect(x: 0, y: 0, width: s, height: s)
            buttonTint = colors.text
        }
        CATransaction.commit()
        // Every toast at the page's top right takes the pointer over its pill: a swipe there sends it away (#1966), and a
        // click on one without a button stops there, as on Arc's toast window. One that hangs under an icon (the Safari's
        // engine notice) lets clicks through to the page unless it has a button: it sits over the site's own controls.
        let clickable = hanging == nil || action != nil || accessory != nil || persistent || onTap != nil
        panel.ignoresMouseEvents = !clickable
        view.handRect = onTap == nil ? .zero : NSRect(x: Self.margin, y: Self.margin + below, width: width, height: height)
        // With an accessory, the room under the pill is the toast's too.
        view.hitRect = !clickable ? .zero : NSRect(x: Self.margin, y: Self.margin, width: width, height: height + below)
    }

    /// The caret on the pill's top edge at `x`, in the pill's colours: its fill under the sheen's top colour, as the
    /// pill's top edge is drawn, and the outline along the two slanted sides.
    private func layOutCaret(at x: CGFloat, top: CGFloat, colors: Colors, scale: CGFloat) {
        let w = Self.caretWidth, h = Self.caretHeight
        caret.frame = CGRect(x: x - w / 2, y: top, width: w, height: h)
        let shape = CGMutablePath()
        shape.move(to: .zero)
        shape.addLine(to: CGPoint(x: w / 2, y: h))
        shape.addLine(to: CGPoint(x: w, y: 0))
        for l in [caretFill, caretSheen, caretEdge] {
            l.frame = caret.bounds
            l.path = shape
            l.contentsScale = scale
        }
        caretFill.fillColor = colors.fill.cgColor
        caretSheen.fillColor = colors.top.cgColor
        caretEdge.strokeColor = colors.outline.cgColor
        caretEdge.lineWidth = 1 / scale
    }

    private func scheduleHide() {
        hide?.cancel()
        // A toast that has to be seen stays until it is closed; one that hangs from an icon until it is folded.
        guard !persistent, hanging == nil else { hide = nil; return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleFor, execute: work)
    }

    /// The pointer on a toast with a button holds it up; leaving starts its time again.
    private func hovered(_ inside: Bool) {
        // ignoresMouseEvents: it is on its way out, and starting its time again would fade it twice.
        guard isShown, !panel.ignoresMouseEvents, action != nil || accessory != nil || persistent || onTap != nil else { return }
        if persistent {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if action?.symbol == nil { washButtons(inside) }
            if !inside { closeButton.backgroundColor = NSColor.clear.cgColor }
            CATransaction.commit()
            return
        }
        if inside {
            hide?.cancel()
        } else if hide?.isCancelled != false {
            scheduleHide()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if action?.symbol == nil { washButtons(inside) }
        CATransaction.commit()
    }

    private func washButtons(_ inside: Bool) {
        let wash = buttonTint.withAlphaComponent(inside ? 0.16 : 0.1).cgColor
        button.backgroundColor = wash
        secondButton.backgroundColor = wash
        // The accessory keeps the toast's fill; under the pointer its text is a shade brighter.
        accessoryLabel.opacity = inside ? 1 : 0.92
    }

    /// The ✕'s round fill follows the pointer onto it and off it.
    private func moved(to point: NSPoint) {
        guard isShown, persistent else { return }
        let local = pillPoint(point)
        let over = closeButton.frame.insetBy(dx: -4, dy: -4).contains(local)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        closeButton.backgroundColor = over ? buttonTint.withAlphaComponent(0.12).cgColor : NSColor.clear.cgColor
        CATransaction.commit()
    }

    /// Two fingers toward the toast's edge (right, the page's top right) or up send it away, as Arc's toast window does
    /// (#1966): any toast, one that waits for its ✕ as the ✕ sends it. Momentum after the lift doesn't count.
    private func scrolled(_ event: NSEvent) {
        guard isShown else { return }
        switch event.phase {
        case .mayBegin: return
        case .began: swipe.begin()
        case .changed: break
        default: return swipe.end()
        }
        guard swipe.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice) else { return }
        let closed = persistent ? onClose : nil
        CraLog.note("toast swiped away: \(text)")
        dismiss()
        closed?()
    }

    /// Dragged up with the button held: the same distance, the same toasts as the swipe.
    private func dragged(dx: CGFloat, up: CGFloat) {
        guard isShown, !persistent else { return }
        if swipe.move(right: dx, up: up) { dismiss() }
    }

    /// `point` in the content view: the button runs its action and the toast goes.
    private func clicked(at point: NSPoint) {
        // The button let go after a drag sent the toast away presses nothing.
        guard isShown, !panel.ignoresMouseEvents else { return }
        let local = pillPoint(point)
        if let accessory, !accessoryPill.isHidden, accessoryPill.frame.insetBy(dx: -4, dy: -2).contains(local) {
            dismiss()
            accessory.run()
            return
        }
        if persistent, closeButton.frame.insetBy(dx: -4, dy: -4).contains(local) {
            let closed = onClose
            dismiss()
            closed?()
            return
        }
        guard var action else {
            // A toast that is a button: anywhere on the pill, and it stays up (Arc).
            guard let tap = onTap, pill.bounds.contains(local) else { return }
            tap()
            return
        }
        // Two buttons share the gap between them: half each.
        let reach = second == nil ? 4 : Self.buttonSpacing / 2
        if let second, secondButton.frame.insetBy(dx: -reach, dy: -4).contains(local) {
            action = second
        } else {
            guard button.frame.insetBy(dx: -reach, dy: -4).contains(local) else { return }
        }
        if let anchored = action.anchored, let root = view.layer {
            // The menu hangs from the button, the toast stays up under it (Arc), then goes on its time.
            hide?.cancel()
            anchored(view, root.convert(button.frame, from: pill))
            scheduleHide()
            return
        }
        // A toast that stays keeps standing through its button (Why?): only the ✕ closes it.
        if persistent, !action.answers { return action.run() }
        dismiss()
        action.run()
    }

    /// The buttons' titles and whether the ✕ shows, for a scenario: "Once|Always|✕".
    var debugButtons: String {
        guard isShown else { return "" }
        return ([action?.title, second?.title, accessory.map { $0.title + " ↗" }].compactMap { $0 } + (persistent ? ["✕"] : []))
            .joined(separator: "|")
    }

    /// A scenario presses the button with that title ("✕" for the close button), as a click would.
    func debugPress(_ title: String) -> Bool {
        guard isShown else { return false }
        let frame = title == "✕" && persistent ? closeButton.frame : title == action?.title ? button.frame
            : title == second?.title ? secondButton.frame : title == accessory?.title ? accessoryPill.frame : nil
        guard let frame else { return false }
        clicked(at: NSPoint(x: frame.midX + Self.margin, y: frame.midY + Self.margin + below))
        return true
    }

    private func springIn() {
        guard isShown else { return }
        if ReduceMotion.isOn {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Design.Motion.fade
            pill.add(fade, forKey: "appear")
            return setOpacity(1)
        }
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.4
        spring.toValue = 1
        // ω = 2π / 0.3 s, damping ratio 0.67: Arc's 4 % overshoot ~0.2 s in, settled by 0.4 s.
        spring.mass = 1
        spring.stiffness = 440
        spring.damping = 28
        spring.duration = spring.settlingDuration
        // A new child window reaches the screen a frame or two late; hold the start until then.
        // No fade: Arc's first frame is the small pill at full colour (0.41 of its width).
        spring.beginTime = CACurrentMediaTime() + 0.03
        spring.fillMode = .backwards
        pill.add(spring, forKey: "appear")
        setOpacity(1)
    }

    private func pulse() {
        guard !ReduceMotion.isOn else { return }
        let bump = CAKeyframeAnimation(keyPath: "transform.scale")
        bump.values = [1, 1.044, 1]
        bump.keyTimes = [0, 0.2, 1]
        bump.duration = 0.21
        bump.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        pill.add(bump, forKey: "appear")
    }

    /// The model value only; the explicit animations above are the ones that show.
    private func setOpacity(_ value: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.opacity = value
        CATransaction.commit()
    }

    func dismiss() { dismiss(over: 0.08, to: 0.4, fadeFrom: 0) }

    /// A hanging toast folds into the icon it hangs from (the Safari engine notice into its compass): it shrinks into
    /// its caret's tip, faster as it goes, and fades over the last part.
    func fold() { dismiss(over: Self.foldDuration, to: 0.04, fadeFrom: 0.55) }

    /// Shrinks to `scale` of its size in `duration`, fading out from `fadeFrom` of it on, then leaves the window.
    private func dismiss(over duration: TimeInterval, to scale: CGFloat, fadeFrom: Double) {
        hide?.cancel()
        hide = nil
        persistent = false
        onClose = nil
        onTap = nil
        let folds = fadeFrom > 0
        hanging = nil
        guard isShown else { return }
        panel.ignoresMouseEvents = true
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hide == nil else { return }
                self.panel.parent?.removeChildWindow(self.panel)
                self.panel.orderOut(nil)
            }
        }
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = scale
        let fade: CAAnimation
        if folds {
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            let late = CAKeyframeAnimation(keyPath: "opacity")
            late.values = [1, 1, 0]
            late.keyTimes = [0, NSNumber(value: fadeFrom), 1]
            fade = late
        } else {
            let plain = CABasicAnimation(keyPath: "opacity")
            plain.fromValue = 1
            plain.toValue = 0
            fade = plain
        }
        let group = CAAnimationGroup()
        // Reduce Motion on: it fades where it is, long enough to be seen without the shrink.
        let still = ReduceMotion.isOn
        group.animations = still ? [fade] : [shrink, fade]
        group.duration = still ? max(duration, Design.Motion.fade) : duration
        pill.add(group, forKey: "fade")
        setOpacity(0)
        CATransaction.commit()
    }

    /// The window is about to leave full screen: a toast that goes on its time goes now, with no fade, and a toast
    /// that stays (onClose) stays. macOS draws the window's way out with the child windows it still has, and a
    /// toast in the middle of dismiss()'s fade showed as a small dark square where the hint was (#1398).
    func windowWillLeaveFullScreen() {
        guard isShown, !persistent else { return }
        hide?.cancel()
        hide = nil
        onTap = nil
        hanging = nil
        pill.removeAllAnimations()
        setOpacity(0)
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Arc 1.177's (CraCore `ToastTones`, #1531): the shown half's colours averaged at 80 %, a black sheen from 20 % to
    /// 40 % on a dark toast or a white one from 40 % to 20 % on a light one, a black outline at 30 %.
    static func colors(_ theme: SpaceTheme) -> Colors { colors(ToastTones(colors: theme.shown.colors)) }

    static func colors(_ tones: ToastTones) -> Colors {
        func color(_ c: RGB, _ alpha: Double = 1) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha) }
        return (color(tones.layer.color, tones.layer.opacity), color(tones.sheen, tones.sheenTop), color(tones.sheen, tones.sheenBottom),
                color(.black, ToastTones.outlineOpacity), color(tones.text))
    }
}

/// The toast's content: tracks the pointer over the pill and takes the click on its button
/// without making Cra active first.
private final class ToastView: NSView {
    var hitRect: NSRect = .zero { didSet { updateTrackingAreas() } }
    /// Where the pointing hand shows: a toast that is a button (#543).
    var handRect: NSRect = .zero
    var onHover: (Bool) -> Void = { _ in }
    var onClick: (NSPoint) -> Void = { _ in }
    /// The pointer over the pill, in this view (the ✕ fills only under it).
    var onMove: (NSPoint) -> Void = { _ in }
    var onScroll: (NSEvent) -> Void = { _ in }
    var onPress: () -> Void = {}
    var onDrag: (_ dx: CGFloat, _ up: CGFloat) -> Void = { _, _ in }
    private var dragPoint = NSPoint.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        hitRect.contains(convert(point, from: superview)) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        guard !hitRect.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: hitRect, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover(true); updateCursor(event) }
    override func mouseExited(with event: NSEvent) { onHover(false); if !handRect.isEmpty { NSCursor.arrow.set() } }
    override func mouseMoved(with event: NSEvent) { onMove(convert(event.locationInWindow, from: nil)); updateCursor(event) }
    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }

    /// The panel never becomes key, so cursor rects don't apply: the hand is set as the pointer moves.
    private func updateCursor(_ event: NSEvent) {
        guard !handRect.isEmpty else { return }
        (handRect.contains(convert(event.locationInWindow, from: nil)) ? NSCursor.pointingHand : NSCursor.arrow).set()
    }
    override func scrollWheel(with event: NSEvent) { onScroll(event) }
    override func mouseDown(with event: NSEvent) {
        dragPoint = event.locationInWindow
        onPress()
    }
    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        onDrag(p.x - dragPoint.x, p.y - dragPoint.y)
        dragPoint = p
    }
    override func mouseUp(with event: NSEvent) { onClick(convert(event.locationInWindow, from: nil)) }
}
