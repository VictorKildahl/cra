import AppKit
import CraEngine
import SwiftUI

/// `NSColor` for a white or black wash over the strip.
private extension NSColor {
    convenience init(_ wash: LittleChromeTones.Wash) { self.init(white: wash.white, alpha: wash.alpha) }
}

/// The strip's controls, drawn by AppKit: the address pill (search glyph, centred URL, the
/// extensions and copy-link icons) and the "Open in <Space> ⌘O | ⌄" button. Hover comes from
/// the shell's tracking (`state.hover`); clicks land here. They work on the first click even
/// when the page window holds key status, and only the empty parts of the strip drag the
/// window (a press on the pill or the button must not start a window-move session).
@MainActor
final class LittleToolbarView: NSView {
    private let state: LittleWindowState
    private let actions: LittleWindowActions
    private let store: SidebarStore
    private let gradient = CAGradientLayer()
    private let pill = NSView()
    /// The magnifier, or the open padlock for a page that isn't served over https (#330).
    private let search = NSImageView()
    private var isInsecure = false
    /// The open padlock before the address, when the profile indicator holds the left slot (#1157).
    private let labelPadlock = NSImageView()
    private var showsProfile = false
    /// For `cra://debug?littleShown`: whether the strip is drawn as light, the traffic lights' appearance, the
    /// address's colour, the strip's gradient ends and the space name's colour as drawn (#549), the padlock and the
    /// pill's text.
    var debugReadout: String {
        func hex(_ c: Any?) -> String {
            guard let c, CFGetTypeID(c as CFTypeRef) == CGColor.typeID else { return "-" }
            return NSColor(cgColor: c as! CGColor).map { Color(nsColor: $0).hexString } ?? "-"
        }
        let label = openLabel.attributedStringValue
        let name = label.length > 0 ? label.attribute(.foregroundColor, at: label.length - 1, effectiveRange: nil) as? NSColor : nil
        let lights = window?.standardWindowButton(.closeButton)?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        return "light=\(tones?.light == true ? 1 : 0) buttons=\(lights == .aqua ? "light" : lights == .darkAqua ? "dark" : "-") "
            + "text=\(urlLabel.textColor.map { Color(nsColor: $0).hexString } ?? "-") "
            + "gradient=\(hex(gradient.colors?.first))-\(hex(gradient.colors?.last)) name=\(name.map { Color(nsColor: $0).hexString } ?? "-") "
            + "padlock=\(isInsecure ? 1 : 0) address=\(urlLabel.stringValue)"
    }
    /// For `cra://debug?littleExtensions`: the pill's left slot (#1157): the profile indicator's x and width in the
    /// pill (- when hidden), the magnifier or padlock there, the padlock before the address, and the puzzle piece's x.
    var debugAccessory: String {
        layoutSubtreeIfNeeded()
        let chip = profileChip.isHidden ? "-" : "\(Int(profileChip.frame.minX)),\(Int(profileChip.frame.width))"
        let address = urlLabel.frame.minX + SidebarText.inset
        return "chip=\(chip) slot=\(search.isHidden ? "none" : isInsecure ? "padlock" : "magnifier") "
            + "labelPadlock=\(labelPadlock.isHidden ? 0 : 1) chipLeftOfAddress=\(!profileChip.isHidden && profileChip.frame.maxX <= address ? 1 : 0) "
            + "puzzleX=\(puzzle.isHidden ? "-" : "\(Int(puzzle.frame.midX))")"
    }
    /// For `cra://debug?littleNav`: whether the Back and Forward arrows act now, and whether a press on them would move
    /// the window instead (it must not: the mouse up would never reach them).
    var debugNav: String {
        let moves = [back, forward].contains { isOverControl?(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) != true }
        return "back=\(back.isEnabled ? 1 : 0) forward=\(forward.isEnabled ? 1 : 0) pressMoves=\(moves ? 1 : 0)"
    }

    /// cra://debug?littleNav=…&click=back|forward: a mouse up on that arrow's centre, through the bar's own mouseUp.
    func debugClickNav(_ button: LittleNavButtons.Button) -> Bool {
        layoutSubtreeIfNeeded()
        let target = button == .back ? back : forward
        guard let window, target.frame.width > 0 else { return false }
        let at = convert(NSPoint(x: target.frame.midX, y: target.frame.midY), to: nil)
        guard let up = NSEvent.mouseEvent(with: .leftMouseUp, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        else { return false }
        mouseUp(with: up)
        return true
    }
    /// For `cra://debug?littleGlyphs`: the weights the puzzle piece and Copy Link are drawn in (PR #1905).
    var debugGlyphs: String { "puzzle=\(puzzle.weight.rawValue) link=\(link.weight.rawValue)" }
    /// The colours the strip is drawn in, from the page's colour and the Mac's appearance.
    private var tones: LittleChromeTones?
    /// Told the strip's colours, for the window behind the page's rim and its traffic lights; at once when set.
    var onStrip: ((LittleChromeTones) -> Void)? { didSet { if let tones { onStrip?(tones) } } }
    private let urlLabel = NSTextField.sidebarLabel(size: 13)
    private let puzzle = LittleIconView(symbol: "puzzlepiece.extension", size: 15, weight: ToolbarComposition.littleWindowGlyphWeight)
    private let link = LittleIconView(symbol: "link", size: 14, weight: ToolbarComposition.littleWindowGlyphWeight)
    private let profileChip = LittleProfileChip()
    /// Back and Forward, left of the pill (`LittleNavButtons`).
    private let back = LittleIconView(symbol: "chevron.left", size: 14, weight: ToolbarComposition.littleWindowGlyphWeight)
    private let forward = LittleIconView(symbol: "chevron.right", size: 14, weight: ToolbarComposition.littleWindowGlyphWeight)
    private let openButton = NSView()
    private let openPart = NSView()
    private let openLabel = NSTextField.sidebarLabel(size: 13, weight: .medium)
    private let badge = NSView()
    private let badgeLabel = NSTextField.sidebarLabel(size: 11, weight: .medium)
    private let divider = NSView()
    private let chevronPart = NSView()
    private let chevron = NSImageView()
    /// Asked by the shell: does a press here hit a control (else it moves the window)?
    var isOverControl: ((NSPoint) -> Bool)?

    init(state: LittleWindowState, actions: LittleWindowActions, store: SidebarStore) {
        self.state = state
        self.actions = actions
        self.store = store
        super.init(frame: .zero)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.insertSublayer(gradient, at: 0)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 8
        pill.layer?.cornerCurve = .continuous
        addSubview(pill)
        addSubview(back)
        addSubview(forward)
        search.wantsLayer = true
        search.layer?.cornerRadius = 5
        search.layer?.cornerCurve = .continuous
        search.imageScaling = .scaleNone
        showSecurity(insecure: false)
        pill.addSubview(search)
        urlLabel.alignment = .center
        pill.addSubview(urlLabel)
        labelPadlock.imageScaling = .scaleNone
        labelPadlock.isHidden = true
        pill.addSubview(labelPadlock)
        pill.addSubview(puzzle)
        pill.addSubview(link)
        pill.addSubview(profileChip)
        openButton.wantsLayer = true
        openButton.layer?.cornerRadius = 7
        openButton.layer?.cornerCurve = .continuous
        openButton.layer?.masksToBounds = true
        openButton.layer?.borderWidth = 1
        addSubview(openButton)
        openPart.wantsLayer = true
        openButton.addSubview(openPart)
        openPart.addSubview(openLabel)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4
        badge.layer?.cornerCurve = .continuous
        badgeLabel.stringValue = "⌘O"
        badge.addSubview(badgeLabel)
        openPart.addSubview(badge)
        divider.wantsLayer = true
        openButton.addSubview(divider)
        chevronPart.wantsLayer = true
        chevron.imageScaling = .scaleNone
        chevronPart.addSubview(chevron)
        openButton.addSubview(chevronPart)
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func observe() {
        let (url, hover, popupOpen, space, spaces, profile, waiting, tones, extensions, extensionsOpen, history) = withObservationTracking {
            (state.url, state.hover, state.popupOpen, store.space(state.targetSpaceID) ?? store.focusedSpace, store.spaceOrder.count,
             // Arc's shouldShowProfileIndicators: only once there is a profile besides Default.
             store.profiles.isEmpty ? nil : store.profileName(state.profileID), state.awaitsFirstResponse,
             state.chromeTones(store: store), state.extensionCount, state.extensionsOpen, (state.canGoBack, state.canGoForward))
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if tones != self.tones { paint(tones) }
        let chevronShown = LittleMoveMenu.showsChevron(spaces: spaces)
        if state.showsChevron != chevronShown { state.showsChevron = chevronShown }
        divider.isHidden = !chevronShown
        chevronPart.isHidden = !chevronShown
        // Arc shows the host alone; a page without one (an internal page, a file) keeps its address.
        urlLabel.stringValue = url.isEmpty ? "" : LittleAddress.host(of: url) ?? SuggestionEngine.humanURL(url)
        showsProfile = profile != nil
        // Arc keeps the magnifier while a first response is awaited.
        showSecurity(insecure: !waiting && LittleAddress.isInsecure(url))
        pill.toolTip = url
        pill.layer?.backgroundColor = NSColor(hover == .pill ? tones.pillHover : tones.pill).cgColor
        puzzle.hovered = hover == .puzzle || extensionsOpen
        puzzle.isHidden = !LittleExtensionsMenu.showsButton(extensions: extensions)
        link.hovered = hover == .link
        let backStep = LittleWindowBack.step(pageCanGoBack: history.0, hasPage: !url.isEmpty, peek: false)
        back.isEnabled = LittleNavButtons.isEnabled(.back, back: backStep, canGoForward: history.1)
        forward.isEnabled = LittleNavButtons.isEnabled(.forward, back: backStep, canGoForward: history.1)
        back.hovered = hover == .back && back.isEnabled
        forward.hovered = hover == .forward && forward.isEnabled
        profileChip.isHidden = profile == nil
        profileChip.name = profile ?? ""
        profileChip.hovered = hover == .profile
        let openTitle = SpaceMenuTitle.named(space.title, prefix: "Open in ")
        let text = NSMutableAttributedString(string: "Open in ", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                                                             .foregroundColor: NSColor(tones.label)])
        text.append(NSAttributedString(string: openTitle.displayedName, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold),
                                                                         .foregroundColor: NSColor(tones.spaceName)]))
        openLabel.attributedStringValue = text
        openButton.toolTip = "Open this page in \(space.title) as a tab (⌘O)"
        openPart.layer?.backgroundColor = hover == .open ? NSColor(tones.buttonHover).cgColor : nil
        chevronPart.layer?.backgroundColor = hover == .chevron ? NSColor(tones.buttonHover).cgColor : nil
        chevron.image = SidebarSymbols.image(popupOpen ? "chevron.up" : "chevron.down", size: 10, weight: .bold)
        needsLayout = true
    }

    /// Draws the strip and its controls in `tones`: the page's colour, or Arc's strip for the Mac's
    /// appearance before the page has one.
    private func paint(_ tones: LittleChromeTones) {
        self.tones = tones
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [NSColor(tones.left).cgColor, NSColor(tones.right).cgColor]
        openButton.layer?.backgroundColor = NSColor(tones.button).cgColor
        openButton.layer?.borderColor = NSColor(tones.buttonBorder).cgColor
        badge.layer?.backgroundColor = NSColor(tones.badge).cgColor
        divider.layer?.backgroundColor = NSColor(tones.buttonBorder).cgColor
        CATransaction.commit()
        urlLabel.textColor = NSColor(tones.text)
        badgeLabel.textColor = NSColor(tones.badgeText)
        chevron.contentTintColor = NSColor(tones.label)
        showSecurity(insecure: isInsecure)
        puzzle.tones = tones
        link.tones = tones
        back.tones = tones
        forward.tones = tones
        profileChip.tones = tones
        onStrip?(tones)
    }

    /// The pill starts with a magnifier; a page that isn't served over https gets Arc's open padlock
    /// instead, orange on a pale orange tile (#330).
    /// With the profile indicator in that slot (Arc's URLField.Accessory, #1157), neither shows there: the padlock
    /// goes before the address instead (URLField.shouldShowInsecureIconInLabel).
    private func showSecurity(insecure: Bool) {
        isInsecure = insecure
        let padlock = tones.map { NSColor($0.padlock) } ?? LittlePalette.insecure
        search.isHidden = LittleAddressAccessory.pick(showsProfile: showsProfile, insecure: insecure) == .profileIndicator
        search.layer?.backgroundColor = insecure ? padlock.withAlphaComponent(0.10).cgColor : nil
        search.image = SidebarSymbols.addressImage(insecure ? "lock.open" : "magnifyingglass", size: 13)
        search.contentTintColor = insecure ? padlock : tones.map { NSColor($0.icon) }
        labelPadlock.isHidden = !LittleAddressAccessory.padlockInLabel(showsProfile: showsProfile, insecure: insecure)
        labelPadlock.image = SidebarSymbols.image("lock.open", size: 12, weight: .medium)
        labelPadlock.contentTintColor = padlock
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
        let w = bounds.width, ch = LittleMetrics.controlHeight, y: CGFloat = 8
        // Open button: 10 + "Open in <space>" + 6 + ⌘O (5 + text + 5) + 8 | 1 | 29 (no ⌄ with one space).
        let tw = ceil(openLabel.attributedStringValue.size().width)
        let bw = ceil(badgeLabel.attributedStringValue.size().width) + 10
        let partW = 10 + tw + 6 + bw + 8
        let openW = partW + (state.showsChevron ? 1 + LittleMetrics.chevronWidth : 0)
        if state.openButtonWidth != openW { state.openButtonWidth = openW }
        openButton.frame = NSRect(x: w - LittleMetrics.rightMargin - openW, y: y, width: openW, height: ch)
        openPart.frame = NSRect(x: 0, y: 0, width: partW, height: ch)
        openLabel.frame = NSRect(x: 10 - SidebarText.inset, y: (ch - 16) / 2, width: tw + 2 * SidebarText.inset, height: 16)
        badge.frame = NSRect(x: 10 + tw + 6, y: (ch - 16) / 2, width: bw, height: 16)
        badgeLabel.frame = NSRect(x: 5 - SidebarText.inset, y: (16 - 14) / 2, width: bw - 10 + 2 * SidebarText.inset, height: 14)
        divider.frame = NSRect(x: partW, y: 0, width: 1, height: ch)
        chevronPart.frame = NSRect(x: partW + 1, y: 0, width: LittleMetrics.chevronWidth, height: ch)
        chevron.frame = chevronPart.bounds
        let navSize = LittleNavButtons.size
        back.frame = NSRect(x: LittleNavButtons.backLeft, y: y + (ch - navSize) / 2, width: navSize, height: navSize)
        forward.frame = NSRect(x: LittleNavButtons.forwardLeft, y: y + (ch - navSize) / 2, width: navSize, height: navSize)
        // The pill fills the rest, after the arrows.
        let pillW = max(0, openButton.frame.minX - LittleMetrics.pillGap - LittleMetrics.pillLeft)
        pill.frame = NSRect(x: LittleMetrics.pillLeft, y: y, width: pillW, height: ch)
        // The padlock's tile sits 4 pt in from the pill's left and top, 22 pt square.
        search.frame = isInsecure ? NSRect(x: 4, y: 4, width: 22, height: ch - 8) : NSRect(x: 0, y: 0, width: 34, height: ch)
        // The URL is centred over the whole pill, 80 pt clear of each end.
        link.frame = NSRect(x: pillW - 2 - 26, y: 2, width: 26, height: 26)
        puzzle.frame = NSRect(x: pillW - 2 - 26 - 5 - 26, y: 2, width: 26, height: 26)
        let chipW = profileChip.isHidden ? 0 : profileChip.fittingWidth
        profileChip.frame = NSRect(x: LittleMetrics.profileChipLeading, y: (ch - LittleProfileChip.height) / 2,
                                   width: chipW, height: LittleProfileChip.height)
        if state.profileChipWidth != chipW { state.profileChipWidth = chipW }
        // The URL stays centred, clear of the chip on both sides.
        let clear = max(80, chipW > 0 ? LittleMetrics.profileChipLeading + chipW + 8 : 80)
        urlLabel.frame = NSRect(x: clear - SidebarText.inset, y: (ch - 16) / 2, width: max(0, pillW - 2 * clear) + 2 * SidebarText.inset, height: 16)
        // The padlock before the centred address, 4 pt clear of it.
        let textW = min(ceil(urlLabel.attributedStringValue.size().width), max(0, pillW - 2 * clear))
        labelPadlock.frame = NSRect(x: pillW / 2 - textW / 2 - 4 - 14, y: (ch - 14) / 2, width: 14, height: 14)
    }

    // MARK: Swipes

    private var swipe = LittleBarSwipe()

    /// Two fingers across the bar go back or forward, as over the page, where Chromium's history
    /// swipe takes them (#495, bensk). It needs System Settings' "Swipe between pages" on two fingers,
    /// as Chromium's does.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled else {
            super.scrollWheel(with: event)
            return
        }
        switch event.phase {
        case .mayBegin, .began:
            swipe.begin()
            if event.phase == .began, swipe.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                                 inverted: event.isDirectionInvertedFromDevice) { return }
        case .changed:
            if swipe.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice) { return }
        case .ended, .cancelled:
            if let direction = swipe.end(cancelled: event.phase == .cancelled) {
                actions.swipe(direction)
                return
            }
        default: break
        }
        super.scrollWheel(with: event)
    }

    // MARK: Clicks

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var mouseDownCanMoveWindow: Bool {
        guard let window, let isOverControl else { return true }
        return !isOverControl(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// Presses on the empty strip move the window before they get here (mouseDownCanMoveWindow).
    override func mouseDown(with event: NSEvent) {}

    /// cra://debug?littleToolbar=clickOpen: a mouse up on the "Open in" button's name, left of its ⌄ (#852).
    func debugClickOpen() -> Bool {
        guard let window, !openButton.isHidden, openButton.frame.width > 0 else { return false }
        let at = convert(NSPoint(x: openButton.frame.minX + 12, y: openButton.frame.midY), to: nil)
        guard let up = NSEvent.mouseEvent(with: .leftMouseUp, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        else { return false }
        mouseUp(with: up)
        return true
    }

    /// cra://debug?littleExtensions=…&click=puzzle: a mouse up on the puzzle piece's centre, through the bar's own
    /// mouseUp, as a pointer's would (#1157).
    func debugClick(_ part: String) -> Bool {
        guard let window, part == "puzzle" else { return false }
        let target = puzzle
        guard !target.isHidden, target.frame.width > 0 else { return false }
        let at = convert(pill.convert(NSPoint(x: target.frame.midX, y: target.frame.midY), to: self), to: nil)
        guard let up = NSEvent.mouseEvent(with: .leftMouseUp, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        else { return false }
        mouseUp(with: up)
        return true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if back.frame.contains(p) {
            if back.isEnabled { actions.navigate(.back) }
        } else if forward.frame.contains(p) {
            if forward.isEnabled { actions.navigate(.forward) }
        } else if openButton.frame.contains(p) {
            if !chevronPart.isHidden, chevronPart.frame.contains(openButton.convert(p, from: self)) { actions.togglePopup() }
            else if !state.url.isEmpty { actions.promote(nil) }
        } else if pill.frame.contains(p) {
            let q = pill.convert(p, from: self)
            if link.frame.contains(q) { actions.copyURL() }
            else if !profileChip.isHidden, profileChip.frame.contains(q) { actions.showProfileMenu(profileChip) }
            else if !puzzle.isHidden, puzzle.frame.contains(q) { actions.toggleExtensions() }
            else { actions.openCommandBar() }
        }
    }
}

/// Arc's ProfileIndicatorView in the Little Arc's address field (URLField.Accessory.profileIndicator):
/// the profile smiley ("archie"), the profile's name and a chevron, as it opens the profile menu, on
/// ProfileIndicatorBackgroundColor (dark: white at 31/255). Sized like the profile pill in Arc's tips.
final class LittleProfileChip: NSView {
    static let height: CGFloat = 22
    private let face = ProfileAvatarView(frame: NSRect(x: 6, y: 4, width: 14, height: 14))
    private let label = NSTextField.sidebarLabel(size: 11, weight: .medium)
    private let chevron = NSImageView()
    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    var name = "" { didSet { if name != oldValue { label.stringValue = name; needsLayout = true } } }
    var hovered = false { didSet { paint() } }
    /// The strip's colours: white at 31/255 on a dark strip as Arc draws it, black on a light one.
    var tones: LittleChromeTones? { didSet { paint() } }

    private func paint() {
        guard let tones else { return }
        layer?.backgroundColor = NSColor(hovered ? tones.chipHover : tones.chip).cgColor
        let ink = NSColor(hovered ? tones.iconHot : tones.text)
        label.textColor = ink
        face.ink = ink
        chevron.contentTintColor = ink
    }

    var fittingWidth: CGFloat {
        let textW = ceil((name as NSString).size(withAttributes: [.font: Self.font]).width)
        return 6 + 14 + 3 + textW + 4 + 8 + 6
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 60, height: Self.height))
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        label.font = Self.font
        label.lineBreakMode = .byClipping
        chevron.image = SidebarSymbols.image("chevron.down", size: 8, weight: .bold)
        chevron.imageScaling = .scaleNone
        addSubview(face)
        addSubview(label)
        addSubview(chevron)
        hovered = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let textW = ceil((name as NSString).size(withAttributes: [.font: Self.font]).width)
        let th = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 6 + 14 + 3 - SidebarText.inset, y: (Self.height - th) / 2, width: textW + 2 * SidebarText.inset, height: th)
        chevron.frame = NSRect(x: 6 + 14 + 3 + textW + 4, y: 0, width: 8, height: Self.height)
    }
}

/// Icon in the pill: 26pt hover square, brighter glyph.
private final class LittleIconView: NSView {
    private let glyph = NSImageView()
    /// The weight its glyph is drawn in.
    let weight: ToolbarComposition.GlyphWeight
    var hovered = false { didSet { paint() } }
    var tones: LittleChromeTones? { didSet { paint() } }
    /// Dimmed while it can't act (Forward with no page ahead).
    var isEnabled = true { didSet { if isEnabled != oldValue { paint() } } }

    private func paint() {
        guard let tones else { return }
        let tint = NSColor(hovered ? tones.iconHot : tones.icon)
        glyph.contentTintColor = isEnabled ? tint : tint.withAlphaComponent(tint.alphaComponent * 0.35)
        layer?.backgroundColor = hovered ? NSColor(tones.iconHover).cgColor : nil
    }

    init(symbol: String, size: CGFloat, weight: ToolbarComposition.GlyphWeight) {
        self.weight = weight
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        glyph.image = SidebarSymbols.image(symbol, size: size, weight: weight.nsWeight)
        glyph.imageScaling = .scaleNone
        glyph.frame = bounds
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Arc's LittleBrowserMoveMenu (`LittleMoveMenu`): "Search Spaces…" with a chevron-up button, then
/// one 46 pt row per space (a 26 pt tile with the emoji on the space colour) in a list that
/// scrolls past 350 pt, or "No results". The space "Open in" names leads, highlighted.
@MainActor
final class LittleSpacesPopup: NSView, NSTextFieldDelegate {
    private let state: LittleWindowState
    private let store: SidebarStore
    private let onPick: (UUID) -> Void
    private let onClose: () -> Void
    private let field = NSTextField()
    private let close = NSView()
    private let divider = NSView()
    private let scroll = NSScrollView()
    private let listView = FlippedView()
    private let empty = NSTextField.sidebarLabel(size: 13)
    private var rows: [NSView] = []
    private var list: [Space] = []
    /// "<space>:<tile>/<icon>" for each row whose space has an icon, for the debug readout.
    private var iconColors: [String] = []
    private var selected = 0 { didSet { refreshSelection(); revealSelected() } }
    private var revealOnLayout = true
    /// The strip's colours as the menu opens: Arc's light menu under a light strip, its navy one under a
    /// dark strip.
    private let tones: LittleChromeTones

    init(state: LittleWindowState, store: SidebarStore, onPick: @escaping (UUID) -> Void, onClose: @escaping () -> Void) {
        self.state = state
        self.store = store
        self.onPick = onPick
        self.onClose = onClose
        tones = state.chromeTones(store: store)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(tones.button).cgColor
        layer?.cornerRadius = LittleMoveMenu.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = LittleMoveMenu.border
        layer?.borderColor = NSColor(tones.buttonBorder).cgColor
        let h = LittleMoveMenu.headerHeight
        let glass = NSImageView(frame: NSRect(x: 16, y: 0, width: 14, height: h))
        glass.image = SidebarSymbols.image("magnifyingglass", size: 13, weight: .medium)
        glass.contentTintColor = NSColor(tones.menuGlyph)
        glass.imageScaling = .scaleNone
        addSubview(glass)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = tones.light ? NSColor(tones.menuTitle) : NSColor.white.withAlphaComponent(0.9)
        field.placeholderAttributedString = NSAttributedString(string: "Search Spaces...", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(tones.menuPlaceholder)])
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)
        // Arc 1.172.1: a plain ∧ after an 18 pt rule (1.168 had a filled 28 pt button).
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(tones.buttonBorder).cgColor
        addSubview(divider)
        let up = NSImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        up.image = SidebarSymbols.image("chevron.up", size: 11, weight: .semibold)
        up.contentTintColor = NSColor(tones.menuGlyph)
        up.imageScaling = .scaleNone
        close.addSubview(up)
        addSubview(close)
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .allowed
        scroll.documentView = listView
        addSubview(scroll)
        empty.stringValue = "No results"
        empty.alignment = .center
        empty.textColor = NSColor(tones.menuGlyph)
        addSubview(empty)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(field)
    }

    private func rebuild() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let spaces = LittleMoveMenu.order(store.orderedSpaces.map(\.id), target: state.targetSpaceID).compactMap(store.space)
        list = q.isEmpty ? spaces : spaces.filter { $0.title.lowercased().contains(q) }
        rows.forEach { $0.removeFromSuperview() }
        iconColors = []
        let rh = LittleMoveMenu.rowHeight, ts = LittleMoveMenu.tileSize
        rows = list.map { s in
            let row = FlippedView()
            row.wantsLayer = true
            let tile = NSView(frame: NSRect(x: LittleMoveMenu.tileX, y: (rh - ts) / 2, width: ts, height: ts))
            tile.wantsLayer = true
            tile.layer?.cornerRadius = LittleMoveMenu.tileRadius
            tile.layer?.cornerCurve = .continuous
            let fill = s.theme.shown.accent ?? s.theme.shown.colors.first ?? "#888888"
            tile.layer?.backgroundColor = NSColor(hex: fill).cgColor
            // Arc 1.172.1: a 12 pt emoji, centred (a 🍎 12.5 pt wide in the 26 pt tile).
            let emoji = NSTextField.sidebarLabel(size: 12)
            emoji.stringValue = s.emoji
            emoji.alignment = .center
            emoji.frame = NSRect(x: -SidebarText.inset, y: (ts - 15) / 2 + 1, width: ts + 2 * SidebarText.inset, height: 15)
            tile.addSubview(emoji)
            if let image = SpaceIconImage.glyph(for: s, points: 11) {
                let glyph = NSImageView(frame: NSRect(x: 0, y: 0, width: ts, height: ts))
                glyph.image = image
                glyph.imageScaling = .scaleNone
                let icon = LittleMoveMenu.iconColor(onTile: fill)
                glyph.contentTintColor = NSColor(icon)
                iconColors.append(String(format: "%@:%@/#%02X%02X%02X", s.title, fill, Int((icon.r * 255).rounded()),
                                         Int((icon.g * 255).rounded()), Int((icon.b * 255).rounded())))
                tile.addSubview(glyph)
            }
            row.addSubview(tile)
            let title = NSTextField.sidebarLabel(size: LittleMoveMenu.titleSize, weight: .semibold)
            title.stringValue = s.title
            title.textColor = NSColor(tones.menuTitle)
            let tx = LittleMoveMenu.textX
            title.frame = NSRect(x: tx - SidebarText.inset, y: (rh - 16) / 2,
                                 width: LittleMoveMenu.width - tx - 14 + 2 * SidebarText.inset, height: 16)
            row.addSubview(title)
            listView.addSubview(row)
            return row
        }
        empty.isHidden = !list.isEmpty
        // The menu grows and shrinks with the list, its top edge where it was.
        if let panel = window as? LittlePopupPanel {
            let f = panel.menuFrame, h = LittleMoveMenu.frame(rows: list.count, in: .zero).height
            if f.height != h { panel.menuFrame = NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h) }
        }
        needsLayout = true
        refreshSelection()
    }

    private func refreshSelection() {
        for (i, r) in rows.enumerated() {
            r.layer?.backgroundColor = i == selected ? NSColor(tones.buttonHover).cgColor : nil
        }
    }

    /// Scrolls the list so the selected row is whole (arrow keys past the visible rows).
    private func revealSelected() {
        guard rows.indices.contains(selected) else { return }
        let clip = scroll.contentView
        let y = LittleMoveMenu.scrollOffset(showing: selected, from: clip.bounds.minY, rows: rows.count)
        guard y != clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    override func layout() {
        super.layout()
        let h = LittleMoveMenu.headerHeight, w = bounds.width
        // Measured from the menu's right edge: the ∧ centred 22 pt in, the rule 38 pt in.
        close.frame = NSRect(x: w - 22 - 8, y: (h - 16) / 2, width: 16, height: 16)
        divider.frame = NSRect(x: w - 38, y: (h - 18) / 2, width: 1, height: 18)
        let fx = LittleMoveMenu.textX
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: fx - SidebarText.inset, y: (h - fh) / 2, width: divider.frame.minX - 8 - fx + 2 * SidebarText.inset, height: fh)
        let rh = LittleMoveMenu.rowHeight
        scroll.frame = NSRect(x: 0, y: h, width: w, height: max(0, bounds.height - h))
        listView.frame = NSRect(x: 0, y: 0, width: w, height: CGFloat(rows.count) * rh)
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 0, y: CGFloat(i) * rh, width: w, height: rh)
        }
        empty.frame = NSRect(x: -SidebarText.inset, y: h + (LittleMoveMenu.noResultsHeight - 16) / 2, width: w + 2 * SidebarText.inset, height: 16)
        if revealOnLayout { revealOnLayout = false; revealSelected() }
    }

    // MARK: Debug (cra://debug?littleMenu=…)

    /// rows, the first row, the highlighted one, how far the list is scrolled, whether the
    /// highlighted row is whole in view, and each space icon's tile and colour.
    var debugState: String {
        layoutSubtreeIfNeeded()
        let clip = scroll.contentView.bounds
        let shown = rows.indices.contains(selected) && clip.contains(rows[selected].frame)
        let name = { (i: Int) in self.list.indices.contains(i) ? self.list[i].title : "-" }
        return String(format: "rows=%d first=%@ selected=%@ scroll=%.0f inView=%d empty=%d", list.count, name(0), name(selected),
                      clip.minY, shown ? 1 : 0, empty.isHidden ? 0 : 1)
            + " fill=\(Color(tones.button).hexString) names=\(Color(tones.menuTitle).hexString)"
            + (iconColors.isEmpty ? "" : " icons=" + iconColors.joined(separator: ","))
    }

    func debugMove(down n: Int) {
        for _ in 0..<n where !list.isEmpty { selected = (selected + 1) % list.count }
    }

    func debugType(_ text: String) {
        field.stringValue = text
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    // MARK: Keys and pointer

    func controlTextDidChange(_ obj: Notification) {
        rebuild()
        layoutSubtreeIfNeeded()
        selected = 0
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if list.indices.contains(selected) { onPick(list[selected].id) }
        case #selector(NSResponder.cancelOperation(_:)):
            onClose()
        case #selector(NSResponder.moveDown(_:)):
            if !list.isEmpty { selected = (selected + 1) % list.count }
        case #selector(NSResponder.moveUp(_:)):
            if !list.isEmpty { selected = (selected - 1 + list.count) % list.count }
        default:
            return false
        }
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// The row under the pointer, if it is over the visible list.
    private func row(at event: NSEvent) -> Int? {
        guard scroll.frame.contains(convert(event.locationInWindow, from: nil)) else { return nil }
        let p = listView.convert(event.locationInWindow, from: nil)
        return rows.firstIndex { $0.frame.contains(p) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let i = row(at: event), i != selected { selected = i }
    }

    /// Clicks on the list land here (the rows only draw); its scroller keeps its own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, hit !== scroll, hit.isDescendant(of: scroll), !(hit is NSScroller) { return self }
        return hit
    }

    override func scrollWheel(with event: NSEvent) {
        if scroll.frame.contains(convert(event.locationInWindow, from: nil)) { scroll.scrollWheel(with: event) }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if close.frame.contains(convert(event.locationInWindow, from: nil)) { onClose(); return }
        if let i = row(at: event), list.indices.contains(i) { onPick(list[i].id) }
    }
}
