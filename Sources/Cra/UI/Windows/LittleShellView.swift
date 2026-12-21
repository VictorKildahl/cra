import AppKit
import CraEngine
import SwiftUI

/// The navy strip on top, the page edge to edge below.
final class LittleShellView: NSView {
    private(set) var toolbarHost = NSView()
    let page = NSView()
    let headerBannerView = HeaderOverrideBannerView()
    let headerStripView = HeaderOverrideStripView()
    private(set) var headerBannerSummary: BrowserHeaders.BannerSummary?
    private(set) var headerBannerDismissed = false
    /// Reports the page area (window coordinates) so a Chrome-style page window can follow it.
    var onPageFrame: ((NSRect) -> Void)?
    var onHover: ((LittleHover) -> Void)?
    /// Where the pointer moved over the window, or nil once it left (for the floating bar).
    var onPointer: ((NSPoint?) -> Void)?
    var openButtonWidth: () -> CGFloat = { 160 }
    /// The profile chip's width in the pill, 0 while it is hidden.
    var profileChipWidth: () -> CGFloat = { 0 }
    var showsChevron: () -> Bool = { true }
    /// The puzzle piece is shown: the page's profile has an extension (#1157).
    var showsPuzzle: () -> Bool = { false }
    /// Whether the strip shows its Back arrow (`LittleNavButtons`: only with a page behind), which moves the pill.
    var showsBack: () -> Bool = { false }
    /// While the window grows open, lay out for this (final) size anchored top-left.
    var frozenSize: NSSize? { didSet { needsLayout = true } }
    /// Arc's Peek card: its own 32 pt bar, the page edge to edge, 8 pt corners all round.
    var isPeek = false {
        didSet {
            layer?.cornerRadius = isPeek ? PeekLayout.cornerRadius : 0
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = isPeek
            needsLayout = true
        }
    }
    private var hasBar: Bool { ToolbarAutoHide.littleWindowHasBar(barless: hidesBar, pageFullscreen: pageFullscreen) }
    private var barHeight: CGFloat { hasBar ? (isPeek ? PeekLayout.barHeight : LittleMetrics.barHeight) : 0 }
    /// Arc's Zap shelf (BoostZap) under the page, inside the window's rim, with the window's bottom corners; the page
    /// ends above it. A Boost opened from Library ▸ Boosts is edited here.
    var bottomBar: NSView? {
        didSet {
            guard bottomBar !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let bottomBar {
                bottomBar.wantsLayer = true
                addSubview(bottomBar)
            }
            needsLayout = true
        }
    }
    /// The shelf's height, 0 without one or while the page (a video) has the whole window.
    var bottomBarHeight: CGFloat { bottomBar == nil || pageFullscreen ? 0 : CGFloat(BoostZap.shelfHeight) }
    /// A page with no toolbar over it (an easel in Peek).
    var hidesBar = false { didSet { syncBarVisibility(); needsLayout = true } }
    /// The page (a video) is in full screen: it has the whole window, with no bar above or over it.
    var pageFullscreen = false {
        didSet {
            guard pageFullscreen != oldValue else { return }
            syncBarVisibility()
            needsLayout = true
        }
    }
    /// Settings ▸ Links ▸ "Hide the Little Window toolbar until you need it" (GitHub #435,
    /// `ToolbarAutoHide.littleWindowFloats`): the page takes the bar's room, inside the window's rim on
    /// every side, and the bar floats over its top, slid up out of the window until `barRevealed`. The
    /// page is a view in this one with the Chromium engine, so the bar can lie over it.
    var floatsBar = false {
        didSet {
            guard floatsBar != oldValue else { return }
            barRevealed = false
            // Over the page while it floats, under it otherwise (the window's open animation grows
            // the page from under the strip).
            addSubview(toolbarHost, positioned: floatsBar ? .above : .below, relativeTo: page)
            syncBarVisibility()
            needsLayout = true
        }
    }
    private(set) var barRevealed = false
    /// Whether the bar floats and is put away.
    var barAway: Bool { floatsBar && !barRevealed }

    /// A floating bar that is put away is up out of the window, where it can't be seen or clicked. It
    /// isn't hidden: Tab (with Full Keyboard Access) still reaches a Peek's buttons on it, and the
    /// controller brings it out for the one that gets the focus.
    /// A page in full screen has no bar at all (`ToolbarAutoHide.littleWindowHasBar`).
    private func syncBarVisibility() { toolbarHost.isHidden = !hasBar }
    /// Whether the bar can be seen: shown, and inside the window (not put away above it).
    var barInSight: Bool { !toolbarHost.isHidden && bounds.intersects(toolbarHost.frame) }

    /// Slides the floating bar down over the page's top, or back up out of the window.
    func setBarRevealed(_ revealed: Bool, animated: Bool) {
        guard floatsBar, barRevealed != revealed else { return }
        barRevealed = revealed
        guard animated, window != nil else { syncBarVisibility(); needsLayout = true; layoutSubtreeIfNeeded(); return }
        if revealed { toolbarHost.isHidden = false }
        let target = barFrame(in: layoutBounds)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = revealed ? ToolbarAutoHide.revealDuration : ToolbarAutoHide.hideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: revealed ? .easeOut : .easeIn)
            toolbarHost.animator().frame = target
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.syncBarVisibility()
                self?.needsLayout = true
            }
        })
    }
    /// Optional slim warning and explicit Return-to-Agent strip for a live agent handoff window.
    var handoffBanner: LittleHandoffBannerView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let handoffBanner {
                addSubview(handoffBanner, positioned: .below, relativeTo: page)
            }
            needsLayout = true
        }
    }
    /// ⌥⌘N's card (#337): no page, Little Arc's own background where the bar doesn't reach.
    var isCard = false {
        didSet {
            cardBackground.isHidden = !isCard
            page.isHidden = isCard
            needsLayout = true
        }
    }
    private let cardBackground = CAGradientLayer()
    private var trackingArea: NSTrackingArea?
    /// Behind the strip and around the page: the strip's left colour.
    var stripColor = LittlePalette.barNS { didSet { layer?.backgroundColor = stripColor.cgColor } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = stripColor.cgColor
        // Top left to bottom right (the layer's y runs up).
        cardBackground.colors = [LittlePalette.cardTopLeft.cgColor, LittlePalette.cardBottomRight.cgColor]
        cardBackground.startPoint = CGPoint(x: 0, y: 1)
        cardBackground.endPoint = CGPoint(x: 1, y: 0)
        cardBackground.isHidden = true
        layer?.addSublayer(cardBackground)
        addSubview(toolbarHost)
        page.wantsLayer = true
        page.layer?.cornerCurve = .continuous
        page.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        page.layer?.masksToBounds = true
        page.layer?.backgroundColor = CraBrowser.pageCanvasColor.cgColor
        page.autoresizesSubviews = true
        headerBannerView.isHidden = true
        headerStripView.isHidden = true
        addSubview(headerBannerView)
        addSubview(headerStripView)
        addSubview(page)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setPeekBar(_ bar: PeekBarView) {
        toolbarHost.removeFromSuperview()
        toolbarHost = bar
        addSubview(bar, positioned: .below, relativeTo: page)
        needsLayout = true
    }

    func updateHeaderOverrideBanner(summary: BrowserHeaders.BannerSummary?, dismissed: Bool) {
        let changed = (headerBannerSummary != summary) || (headerBannerDismissed != dismissed)
        headerBannerSummary = summary
        headerBannerDismissed = dismissed
        if let summary {
            headerBannerView.configure(with: summary)
            headerStripView.configure(with: summary)
        }
        if changed {
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
    }

    func setToolbar(_ toolbar: LittleToolbarView) {
        toolbar.isOverControl = { [weak self] p in
            guard let self else { return false }
            // p is in the strip's own coordinates (flipped: y from the top).
            return self.hoverTarget(x: p.x, y: p.y) != .none
        }
        toolbarHost.removeFromSuperview()
        toolbarHost = toolbar
        addSubview(toolbar, positioned: .below, relativeTo: page)
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        // activeAlways: the strip must react while the page window (a child) is key.
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        // A Peek's bar shows its own hovers; the floating bar still wants the pointer (#493).
        guard !isPeek else { onPointer?(p); return }
        let inBar = !barAway && p.y > bounds.height - LittleMetrics.barHeight
        onHover?(inBar ? hoverTarget(x: p.x, y: bounds.height - p.y) : .none)
        onPointer?(p)
    }

    /// Mirrors LittleToolbarView's layout (Back while it shows, the pill after it, 10pt gap, button, 7pt margin).
    private func hoverTarget(x: CGFloat, y: CGFloat) -> LittleHover {
        guard y >= 8, y <= 8 + LittleMetrics.controlHeight else { return .none }
        let w = bounds.width
        let buttonLeft = w - LittleMetrics.rightMargin - openButtonWidth()
        let pillRight = buttonLeft - LittleMetrics.pillGap
        let showsBack = showsBack()
        if LittleNavButtons.isOnBack(x, showsBack: showsBack) { return .back }
        let pillLeft = LittleNavButtons.pillLeft(showsBack: showsBack)
        if x >= pillLeft, x < pillRight {
            if showsPuzzle(), abs(x - (pillRight - 46)) <= 13 { return .puzzle }
            if abs(x - (pillRight - 15)) <= 13 { return .link }
            // The profile indicator at the pill's left, where the magnifier would be (#1157).
            let chipW = profileChipWidth()
            let chipLeft = pillLeft + LittleMetrics.profileChipLeading
            if chipW > 0, x >= chipLeft, x < chipLeft + chipW { return .profile }
            return .pill
        }
        if x >= buttonLeft, x < w - LittleMetrics.rightMargin {
            return showsChevron() && x >= w - LittleMetrics.rightMargin - LittleMetrics.chevronWidth ? .chevron : .open
        }
        return .none
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover?(.none)
        onPointer?(nil)
    }

    /// The area laid out: the final size while the window grows open, anchored top left.
    private var layoutBounds: NSRect {
        let size = frozenSize ?? bounds.size
        return NSRect(x: 0, y: bounds.height - size.height, width: size.width, height: size.height)
    }

    /// The strip's frame: across the top, or just above the window while a floating bar is away.
    private func barFrame(in b: NSRect) -> NSRect {
        let barH = barHeight
        return NSRect(x: 0, y: barAway ? b.maxY + 1 : b.maxY - barH, width: b.width, height: barH)
    }

    override func layout() {
        super.layout()
        let b = layoutBounds
        let fullscreen = window?.styleMask.contains(.fullScreen) ?? false
        if isCard {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cardBackground.frame = bounds
            CATransaction.commit()
        }
        toolbarHost.frame = barFrame(in: b)
        let inset = fullscreen || isPeek ? 0 : LittleMetrics.edgeInset
        // A floating bar takes no room: the page reaches the rim at the top as on the other sides.
        var top = floatsBar ? inset : barHeight
        if let handoffBanner, !isCard, !fullscreen {
            let bannerH = LittleHandoffBannerView.height
            handoffBanner.frame = NSRect(x: inset, y: b.maxY - top - bannerH, width: max(0, b.width - 2 * inset), height: bannerH)
            top += bannerH
        }
        var pageFrame = NSRect(x: inset, y: b.minY + inset, width: max(0, b.width - 2 * inset), height: max(0, b.height - top - inset))
        let shelfH = min(bottomBarHeight, pageFrame.height)
        if let bottomBar {
            bottomBar.isHidden = shelfH == 0
            bottomBar.frame = NSRect(x: pageFrame.minX, y: pageFrame.minY, width: pageFrame.width, height: shelfH)
            if let layer = bottomBar.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.cornerRadius = pageCornerRadius
                layer.cornerCurve = .continuous
                layer.masksToBounds = true
                // A flipped view's layer has its bottom edge at MaxY.
                layer.maskedCorners = bottomBar.isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                CATransaction.commit()
            }
            pageFrame.origin.y += shelfH
            pageFrame.size.height -= shelfH
        }
        if !isCard, let _ = headerBannerSummary {
            if !headerBannerDismissed && pageFrame.width >= 120 && pageFrame.height >= HeaderOverrideBannerView.height + 40 {
                let bannerH = HeaderOverrideBannerView.height
                let gap: CGFloat = fullscreen ? 0 : 4
                headerBannerView.frame = NSRect(x: pageFrame.minX, y: pageFrame.maxY - bannerH, width: pageFrame.width, height: bannerH)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                headerBannerView.layer?.cornerRadius = min(pageCornerRadius, 10)
                CATransaction.commit()
                headerBannerView.isHidden = false
                headerStripView.isHidden = true
                pageFrame.size.height = max(0, pageFrame.height - bannerH - gap)
            } else if headerBannerDismissed && pageFrame.width >= 120 && pageFrame.height >= HeaderOverrideStripView.height + 40 {
                let stripH = HeaderOverrideStripView.height
                let gap: CGFloat = fullscreen ? 0 : 2
                headerStripView.frame = NSRect(x: pageFrame.minX, y: pageFrame.maxY - stripH, width: pageFrame.width, height: stripH)
                headerBannerView.isHidden = true
                headerStripView.isHidden = false
                pageFrame.size.height = max(0, pageFrame.height - stripH - gap)
            } else {
                headerBannerView.isHidden = true
                headerStripView.isHidden = true
            }
        } else {
            headerBannerView.isHidden = true
            headerStripView.isHidden = true
        }
        page.frame = pageFrame
        page.layer?.cornerRadius = pageCornerRadius
        // The bottom corners are the shelf's while there is one.
        let bottom: CACornerMask = shelfH > 0 ? [] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let corners: CACornerMask = floatsBar ? bottom.union([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) : bottom
        if page.layer?.maskedCorners != corners { page.layer?.maskedCorners = corners }
        for sub in page.subviews where sub.frame != page.bounds { sub.frame = page.bounds }
        onPageFrame?(convert(page.frame, to: nil))
    }

    /// A press on a Peek's card in the browser window doesn't drag that window (PeekInWindow.swift).
    override var mouseDownCanMoveWindow: Bool { !isPeek && super.mouseDownCanMoveWindow }

    /// The page's bottom corners follow the window's, just inside its rim.
    var pageCornerRadius: CGFloat {
        if isPeek { return PeekLayout.cornerRadius }
        guard let window = window as? LittleWindow, !window.styleMask.contains(.fullScreen) else { return 0 }
        return max(0, window.systemCornerRadius - LittleMetrics.edgeInset)
    }
}

extension StackedWindow {
    /// The windows on screen now, front to back.
    static func onScreen() -> [StackedWindow] {
        stack(from: CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
    }
}

/// Browser windows another app's window covered before a Little Window came up for a link from that app, each with the
/// window just in front of it (#607): macOS raised the browser window over the app the link came from, on its own display.
/// Arc's main window rises too; Cra's stays behind on purpose (docs/arc-parity.md).
struct BrowserWindowsBehind {
    static let none = BrowserWindowsBehind(pairs: [])
    private let pairs: [(window: NSWindow, anchor: Int)]

    private init(pairs: [(window: NSWindow, anchor: Int)]) { self.pairs = pairs }

    /// From the window order before Cra came forward.
    init(_ windows: [NSWindow], stack: [StackedWindow]) {
        let pid = getpid()
        pairs = windows.compactMap { w in
            guard w.isVisible, let anchor = LittleWindowRaise.anchor(for: w.windowNumber, in: stack, pid: pid) else { return nil }
            return (w, anchor)
        }
    }

    /// Every window of Cra's behind another app's as Cra comes forward for Picture in Picture's window, Settings and
    /// Little Windows too (#1411), in the order they go back (PictureInPictureFront.putBehind). `displays`: the active
    /// displays' bounds, so a window AeroSpace parked off them stays where it is.
    init(forPictureInPicture windows: [NSWindow], stack: [StackedWindow], displays: [CGRect]) {
        let facts = windows.map {
            PictureInPictureFront.OwnWindow(number: $0.windowNumber, shown: $0.isVisible && $0.alphaValue > 0,
                                            attached: $0.parent != nil || $0.sheetParent != nil,
                                            takesKeys: $0.canBecomeKey || $0.canBecomeMain)
        }
        pairs = PictureInPictureFront.putBehind(facts, stack: stack, pid: getpid(), displays: displays).compactMap { behind in
            windows.first { $0.windowNumber == behind.window }.map { ($0, behind.anchor) }
        }
    }

    /// Their classes, back to front, for cra.log.
    var names: String { pairs.map { String(describing: type(of: $0.window)) }.joined(separator: ",") }

    /// Back behind the window that was in front of each, as Cra comes forward for Picture in Picture's window (#741):
    /// AppKit raises Cra's windows as the activation lands, and called as it lands (NSApplication.didBecomeActive) this
    /// puts them back in the same turn, before the window server shows them in front. They stay on screen the whole time
    /// (#1882): taken out of sight instead, a window the other app only partly covered went away for a moment.
    func keepBehind() {
        for (w, anchor) in pairs where w.isVisible { w.order(.below, relativeTo: anchor) }
    }

    /// Each goes back behind its window. `clickedIfKey`: the Little Window has had the keys, so a browser window that has
    /// them now was clicked meanwhile and stays in front (LittleWindowRaise.goesBack).
    func putBack(clickedIfKey: Bool) {
        guard !pairs.isEmpty else { return }
        let stack = StackedWindow.onScreen()
        for (w, anchor) in pairs where w.isVisible
            && LittleWindowRaise.goesBack(w.windowNumber, behind: anchor, in: stack, isKey: w.isKeyWindow, clickedIfKey: clickedIfKey) {
            w.order(.below, relativeTo: anchor)
        }
    }
}

/// Traffic lights at Arc's spots (x 17/39/61, centred on the strip), drawn as in Apple's apps: in colour while
/// the window is in use, grey while it isn't (Victor, 7 Dec 2026, GitHub #1321; Arc keeps them grey until hovered).
/// A panel like Little Arc's, so it can open on another app's full-screen Space (#186), that
/// otherwise acts as the window it was: main when titled, Escape left to the page and the app.
final class LittleWindow: NSPanel {
    /// Arc's open animation: ~120 ms from a small rectangle to the full frame.
    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { LittleMetrics.openDuration }
    /// A Peek is borderless (Arc's card has no title bar) but still takes the keyboard, unless it
    /// waits on its tab out of sight (#242).
    var isParked = false

    // MARK: Drawn in the browser window (PeekInWindow.swift, CRA_FLAGS=sidebar=window)

    /// The Peek's card in the browser window, and that window; nil for a window of its own. With them this window is never
    /// ordered in, and answers for the browser window below.
    private(set) var host: PeekInWindowHost?
    private(set) weak var browserWindow: NSWindow?

    func draw(in window: NSWindow) {
        guard host == nil, let content = super.contentView else { return }
        super.contentView = NSView()
        let h = PeekInWindowHost(content, level: .card, panel: self)
        h.alphaValue = alphaValue
        browserWindow = window
        host = h
    }

    override var contentView: NSView? {
        get { host?.content ?? super.contentView }
        set { super.contentView = newValue }
    }
    override var isVisible: Bool { host.map { $0.superview != nil && browserWindow?.isVisible == true } ?? super.isVisible }
    override var parent: NSWindow? {
        get { host.map { $0.superview == nil ? nil : browserWindow } ?? super.parent }
        set { super.parent = newValue }
    }
    override var childWindows: [NSWindow]? {
        guard host != nil else { return super.childWindows }
        return browserWindow?.childWindows?.filter { PeekChildWindows.owner(of: $0) === self }
    }
    override func addChildWindow(_ child: NSWindow, ordered place: NSWindow.OrderingMode) {
        guard host != nil else { super.addChildWindow(child, ordered: place); return }
        browserWindow?.addChildWindow(child, ordered: place)
        PeekChildWindows.set(self, for: child)
    }
    override func removeChildWindow(_ child: NSWindow) {
        guard host != nil else { super.removeChildWindow(child); return }
        browserWindow?.removeChildWindow(child)
        PeekChildWindows.set(nil, for: child)
    }
    override func convertToScreen(_ rect: NSRect) -> NSRect { host == nil ? super.convertToScreen(rect) : browserWindow?.convertToScreen(rect) ?? rect }
    override func convertFromScreen(_ rect: NSRect) -> NSRect { host == nil ? super.convertFromScreen(rect) : browserWindow?.convertFromScreen(rect) ?? rect }
    override func convertPoint(toScreen point: NSPoint) -> NSPoint { host == nil ? super.convertPoint(toScreen: point) : browserWindow?.convertPoint(toScreen: point) ?? point }
    override func convertPoint(fromScreen point: NSPoint) -> NSPoint { host == nil ? super.convertPoint(fromScreen: point) : browserWindow?.convertPoint(fromScreen: point) ?? point }
    override var isOnActiveSpace: Bool { host == nil ? super.isOnActiveSpace : browserWindow?.isOnActiveSpace ?? false }
    override var screen: NSScreen? { host == nil ? super.screen : browserWindow?.screen }
    override var backingScaleFactor: CGFloat { host == nil ? super.backingScaleFactor : browserWindow?.backingScaleFactor ?? 2 }
    override var occlusionState: NSWindow.OcclusionState { host == nil ? super.occlusionState : browserWindow?.occlusionState ?? [] }
    override var isKeyWindow: Bool { host == nil ? super.isKeyWindow : browserWindow?.isKeyWindow == true && holdsFirstResponder }
    override var firstResponder: NSResponder? { host == nil ? super.firstResponder : holdsFirstResponder ? browserWindow?.firstResponder : nil }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard let host else { return super.makeFirstResponder(responder) }
        return browserWindow?.makeFirstResponder(responder ?? host) ?? false
    }
    override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        guard host != nil, let browserWindow else { super.beginSheet(sheet, completionHandler: handler); return }
        browserWindow.beginSheet(sheet, completionHandler: handler)
    }
    override var attachedSheet: NSWindow? { host == nil ? super.attachedSheet : browserWindow?.attachedSheet }

    private var holdsFirstResponder: Bool {
        guard let host, let view = browserWindow?.firstResponder as? NSView else { return false }
        // Its find bar, in the card too, has keys of its own, as the bar's panel does.
        return view.isDescendant(of: host) && PeekInWindowHost.around(view) === host
    }
    /// The card has the browser window's keys until its page takes them.
    private func takeKeysInWindow() {
        guard let host, !isParked, !holdsFirstResponder else { return }
        browserWindow?.makeFirstResponder(host)
    }
    override func makeKey() {
        guard host != nil else { super.makeKey(); return }
        guard canBecomeKey else { return }
        browserWindow?.makeKey()
        takeKeysInWindow()
    }
    override func orderFront(_ sender: Any?) {
        guard let host, let browserWindow else { super.orderFront(sender); return }
        host.attach(to: browserWindow)
    }
    override func orderFrontRegardless() {
        guard let host, let browserWindow else { super.orderFrontRegardless(); return }
        host.attach(to: browserWindow)
    }
    override func orderOut(_ sender: Any?) {
        guard let host else { super.orderOut(sender); return }
        host.removeFromSuperview()
    }

    override var canBecomeKey: Bool { !isParked && !CraWindow.stayBehindWhileComingForward }
    /// A Peek's card casts its shadow from the dim panel behind it (#2005): told when the card moves, shows or hides.
    var onCardChange: (() -> Void)?
    override var alphaValue: CGFloat { didSet { host?.alphaValue = alphaValue; onCardChange?() } }
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        host?.follow()
        onCardChange?()
    }
    /// A panel never becomes main; a titled window did, and the browser window's active look
    /// and the page's hover state follow the main window.
    override var canBecomeMain: Bool { styleMask.contains(.titled) && !CraWindow.stayBehindWhileComingForward }
    /// AppKit tells accessibility a non-activating panel is a system dialog, and window managers
    /// (Raycast, Rectangle, Magnet) leave those alone: their shortcuts did nothing to a Little
    /// Window (X, 17 Nov 2026). It is a window a person works in, so it answers as a standard one.
    /// A Peek (borderless) is part of the browser window and keeps AppKit's answer.
    /// Clients ask by attribute name, which NSWindow answers without its getter, so both answer.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        styleMask.contains(.titled) ? .standardWindow : super.accessibilitySubrole()
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .subrole, styleMask.contains(.titled) { return NSAccessibility.Subrole.standardWindow.rawValue }
        return super.accessibilityAttributeValue(attribute)
    }
    /// NSPanel closes itself on Escape; a window passes it on.
    override func cancelOperation(_ sender: Any?) {
        nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
    }

    /// A non-activating panel takes clicks without bringing Cra forward; a window brings it. Also once it is an ordinary
    /// panel on a desktop (#581): a click comes the same way as before then (#641).
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, AgentPill.isTakeOverKey(event),
           (windowController as? LittleWindowController)?.takeOverHandoff() == true { return }
        if styleMask.contains(.nonactivatingPanel) || styleMask.contains(.titled), !NSApp.isActive,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            NSApp.activate(ignoringOtherApps: true)
            // Cra comes forward on the click, but a non-activating panel isn't raised with it: the window
            // stayed behind the app it was clicked over (#641). It comes to the front of its level itself.
            orderFrontRegardless()
        }
        // The page is a Chromium child window. With it key, a press on the bar reached the button
        // but its release never came, so Back, Forward, Refresh, the address and "Open in" did
        // nothing (GitHub #195). The browser window makes the window under a click key first for
        // its own children (MainWindowController.installChildClickMonitor); this window does too.
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), !isKeyWindow, canBecomeKey,
           NSApp.isActive, NSApp.keyWindow?.parent === self {
            makeKey()
        }
        (windowController as? LittleWindowController)?.activatePageForContextMenu(event)
        super.sendEvent(event)
    }

    /// No longer a non-activating panel (#581). The style mask alone leaves AppKit's own flag, which is what the
    /// WindowServer goes by: picked in Mission Control, the window still lost the front as Mission Control closed. A
    /// panel made without the style keeps Cra in front, and so does this one once the flag is off too.
    func becomeActivating() {
        styleMask.remove(.nonactivatingPanel)
        let set = NSSelectorFromString("_setPreventsActivation:")
        guard responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method(for: set), to: Setter.self)(self, set, false)
    }

    /// AppKit's own flag (`_preventsActivation`); nil if AppKit has none.
    var preventsActivation: Bool? {
        let get = NSSelectorFromString("_preventsActivation")
        guard responds(to: get) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method(for: get), to: Getter.self)(self, get)
    }

    /// macOS's corner radius for this window (16 pt on macOS 26, larger than Arc's
    /// 10), read from the frame view's private `_cornerRadius`.
    var systemCornerRadius: CGFloat { Self.cornerRadius(of: self) }

    static func cornerRadius(of window: NSWindow) -> CGFloat {
        typealias RadiusIMP = @convention(c) (AnyObject, Selector) -> CGFloat
        let sel = NSSelectorFromString("_cornerRadius")
        guard let frameView = window.contentView?.superview, let method = class_getInstanceMethod(type(of: frameView), sel) else { return LittleMetrics.cornerRadius }
        let radius = unsafeBitCast(method_getImplementation(method), to: RadiusIMP.self)(frameView, sel)
        return radius > 0 ? radius : LittleMetrics.cornerRadius
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        positionTrafficLights()
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        if let host, let browserWindow {
            host.attach(to: browserWindow)
            guard canBecomeKey else { return }
            browserWindow.makeKeyAndOrderFront(sender)
            takeKeysInWindow()
            return
        }
        super.makeKeyAndOrderFront(sender)
        positionTrafficLights()
    }

    private func positionTrafficLights() {
        guard !styleMask.contains(.fullScreen) else { return }
        for (i, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = standardWindowButton(type), let sv = b.superview else { continue }
            let target = NSPoint(x: 17 + CGFloat(i) * 22 - b.frame.width / 2, y: sv.bounds.height - LittleMetrics.barHeight / 2 - b.frame.height / 2)
            if abs(b.frame.origin.x - target.x) > 0.5 || abs(b.frame.origin.y - target.y) > 0.5 { b.setFrameOrigin(target) }
        }
    }
}

/// Borderless, non-activating tooltip panel (never takes key status).
final class LittleTooltipPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 120, height: 28),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}

/// Arc's hover tip: 28pt navy pill, 14pt semibold text, 20pt key caps.
final class LittleTooltipView: NSView {
    init(text: String, caps: [String]) {
        super.init(frame: .zero)
        let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        let textW = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let capsW = caps.isEmpty ? 0 : 2 + CGFloat(caps.count) * 20 + CGFloat(caps.count - 1) * 4
        let pillW = 10 + textW + (caps.isEmpty ? 0 : 6 + capsW) + (caps.isEmpty ? 10 : 6)
        // .padding(2) around the 28 pt pill.
        setFrameSize(NSSize(width: pillW + 4, height: 32))
        let pill = NSView(frame: NSRect(x: 2, y: 2, width: pillW, height: 28))
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor(LittlePalette.tooltip).cgColor
        pill.layer?.cornerRadius = 10
        pill.layer?.cornerCurve = .continuous
        pill.layer?.borderWidth = 1
        pill.layer?.borderColor = NSColor(LittlePalette.tooltipBorder).cgColor
        addSubview(pill)
        let label = NSTextField.sidebarLabel(size: 14, weight: .semibold)
        label.stringValue = text
        label.textColor = NSColor(LittlePalette.tooltipText)
        label.frame = NSRect(x: 10 - SidebarText.inset, y: (28 - 17) / 2, width: textW + 2 * SidebarText.inset, height: 17)
        pill.addSubview(label)
        var x = 10 + textW + 6 + 2
        for c in caps {
            let cap = NSView(frame: NSRect(x: x, y: 4, width: 20, height: 20))
            cap.wantsLayer = true
            cap.layer?.backgroundColor = NSColor(LittlePalette.tooltipCap).cgColor
            cap.layer?.cornerRadius = 5
            cap.layer?.cornerCurve = .continuous
            let glyph = NSTextField.sidebarLabel(size: 12, weight: .semibold)
            glyph.stringValue = c
            glyph.textColor = NSColor(LittlePalette.tooltipCapGlyph)
            glyph.alignment = .center
            glyph.frame = NSRect(x: -SidebarText.inset, y: (20 - 15) / 2, width: 20 + 2 * SidebarText.inset, height: 15)
            cap.addSubview(glyph)
            pill.addSubview(cap)
            x += 24
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Borderless child panel for the spaces menu; takes the keyboard for filtering.
final class LittlePopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Room round the menu for its shadow. Arc draws the menu in a transparent window with a soft shadow and no
    /// rim; the window server's shadow drew a grey rim round Arc's light menu.
    static let shadowMargin: CGFloat = 12
    private let menuShadow = CALayer()
    /// The menu, inset by the shadow's margin.
    var spaces: LittleSpacesPopup? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let spaces, let host = contentView else { return }
            spaces.frame = host.bounds.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin)
            spaces.autoresizingMask = [.width, .height]
            host.addSubview(spaces)
        }
    }
    /// The menu's own frame on screen (the window is larger by the shadow's margin).
    var menuFrame: NSRect {
        get { frame.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin) }
        set { setFrame(newValue.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin), display: true) }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: LittleMoveMenu.width, height: 150),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        let host = LittlePopupShadowView(shadowLayer: menuShadow)
        host.wantsLayer = true
        menuShadow.shadowColor = NSColor.black.cgColor
        menuShadow.shadowOpacity = 0.2
        menuShadow.shadowRadius = 5
        menuShadow.shadowOffset = CGSize(width: 0, height: -2)
        host.layer?.addSublayer(menuShadow)
        contentView = host
        hidesOnDeactivate = false
        // Arc's menu is whole in the first frame after the click (#331): no system fade.
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}

/// The menu's window behind it: transparent, with the menu's shadow, which follows its size.
private final class LittlePopupShadowView: NSView {
    private let shadowLayer: CALayer

    init(shadowLayer: CALayer) {
        self.shadowLayer = shadowLayer
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let menu = bounds.insetBy(dx: LittlePopupPanel.shadowMargin, dy: LittlePopupPanel.shadowMargin)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = CGPath(roundedRect: menu, cornerWidth: LittleMoveMenu.cornerRadius, cornerHeight: LittleMoveMenu.cornerRadius,
                                   transform: nil)
        CATransaction.commit()
    }

    /// Only the menu takes clicks; its shadow doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

// MARK: - Strip

final class LittleHandoffBannerView: NSView {
    static let height: CGFloat = 34
    private let label = NSTextField(labelWithString: "")
    private let returnButton = NSButton(title: L10n.tr("Return to Agent"), target: nil, action: nil)
    private let bottomHairline = NSView()
    private var lastPresentation: MCPHandoffBanner.Presentation?
    private var reduceTransparencyObserver: NSObjectProtocol?
    var onReturn: (() -> Void)?

    var displayedText: String { label.stringValue }
    var buttonTitle: String { returnButton.title }
    var isButtonVisible: Bool { !returnButton.isHidden }

    init(presentation: MCPHandoffBanner.Presentation) {
        super.init(frame: .zero)
        wantsLayer = true
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.maximumNumberOfLines = 1
        addSubview(label)

        returnButton.bezelStyle = .rounded
        returnButton.controlSize = .small
        returnButton.font = .systemFont(ofSize: 11, weight: .semibold)
        returnButton.target = self
        returnButton.action = #selector(returnPressed)
        addSubview(returnButton)

        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)

        reduceTransparencyObserver = NotificationCenter.default.addObserver(
            forName: ReduceTransparency.changed,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyColors() }
        }
        configure(with: presentation)
    }

    deinit {
        if let reduceTransparencyObserver {
            NotificationCenter.default.removeObserver(reduceTransparencyObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with presentation: MCPHandoffBanner.Presentation) {
        guard presentation != lastPresentation else { return }
        lastPresentation = presentation
        toolTip = presentation.bannerToolTip
        returnButton.isHidden = !presentation.buttonVisible
        returnButton.isEnabled = presentation.buttonVisible
        returnButton.title = presentation.buttonTitle ?? ""
        returnButton.toolTip = presentation.buttonToolTip
        returnButton.bezelColor = presentation.buttonProminent ? .controlAccentColor : nil
        applyColors()
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let reduceTransparency = ReduceTransparency.shared.isOn
        let bg = dark
            ? NSColor(srgbRed: 0.22, green: 0.16, blue: 0.08, alpha: reduceTransparency ? 1.0 : 0.96)
            : NSColor(srgbRed: 0.99, green: 0.95, blue: 0.86, alpha: reduceTransparency ? 1.0 : 0.98)
        let border = dark
            ? NSColor(srgbRed: 0.45, green: 0.31, blue: 0.12, alpha: reduceTransparency ? 1.0 : 0.90)
            : NSColor(srgbRed: 0.90, green: 0.76, blue: 0.48, alpha: reduceTransparency ? 1.0 : 0.95)
        let fg = dark
            ? NSColor(srgbRed: 0.99, green: 0.88, blue: 0.68, alpha: 1.0)
            : NSColor(srgbRed: 0.41, green: 0.26, blue: 0.03, alpha: 1.0)
        let originFg = dark
            ? NSColor.white
            : NSColor(srgbRed: 0.22, green: 0.13, blue: 0.01, alpha: 1.0)
        let reasonFg = fg.withAlphaComponent(dark ? 0.78 : 0.82)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = bg.cgColor
        bottomHairline.layer?.backgroundColor = border.cgColor
        CATransaction.commit()

        if let presentation = lastPresentation {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let text = NSMutableAttributedString(
                string: presentation.origin,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .bold),
                    .foregroundColor: originFg,
                    .paragraphStyle: paragraph,
                ]
            )
            text.append(NSAttributedString(
                string: presentation.warningText,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: fg,
                    .paragraphStyle: paragraph,
                ]
            ))
            if let quotedReason = presentation.quotedReason {
                text.append(NSAttributedString(
                    string: quotedReason,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                        .foregroundColor: reasonFg,
                        .paragraphStyle: paragraph,
                    ]
                ))
            }
            label.attributedStringValue = text
            if presentation.buttonVisible {
                if presentation.buttonProminent {
                    returnButton.font = .systemFont(ofSize: 11, weight: .semibold)
                    returnButton.title = presentation.buttonTitle ?? L10n.tr("Return to Agent")
                } else {
                    returnButton.attributedTitle = NSAttributedString(
                        string: presentation.buttonTitle ?? L10n.tr("Return (Not Waiting)"),
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor,
                        ]
                    )
                }
            }
        }
    }

    @objc private func returnPressed() { onReturn?() }

    override func layout() {
        super.layout()
        let scale = max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        func px(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

        bottomHairline.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1 / scale)
        let labelX = px(10)
        let labelH = px(16)
        let labelY = px((bounds.height - labelH) / 2)
        if returnButton.isHidden {
            label.frame = NSRect(x: labelX, y: labelY, width: max(0, bounds.width - px(20)), height: labelH)
        } else {
            returnButton.sizeToFit()
            let btnW = ceil(max(106, returnButton.frame.width))
            let btnH = ceil(returnButton.frame.height)
            let btnX = px(max(8, bounds.width - btnW - 8))
            let btnY = px((bounds.height - btnH) / 2)
            returnButton.frame = NSRect(x: btnX, y: btnY, width: btnW, height: btnH)
            let labelW = max(0, btnX - labelX - px(8))
            label.frame = NSRect(x: labelX, y: labelY, width: labelW, height: labelH)
        }
    }
}
