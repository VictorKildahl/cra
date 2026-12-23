import AppKit

/// The sidebar's menu + (Arc's PlusMenuIcon): two 2 pt round-capped strokes 14 pt end to end,
/// turned 45° clockwise into an × on a spring while the creation menu is open, as Arc turns it (#944; the layer's
/// y runs up, so clockwise is a negative angle).
@MainActor
enum SidebarPlusMark {
    static let size = CGSize(width: 14, height: 14)
    static let lineWidth: CGFloat = 2

    static let path: CGPath = {
        let p = CGMutablePath()
        let r = lineWidth / 2
        p.move(to: CGPoint(x: r, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width - r, y: size.height / 2))
        p.move(to: CGPoint(x: size.width / 2, y: r)); p.addLine(to: CGPoint(x: size.width / 2, y: size.height - r))
        return p
    }()

    /// SwiftUI's spring(response: 0.2, dampingFraction: 0.5): stiffness (2π / response)², damping 4π · fraction / response.
    static func spring(from: CGFloat, to: CGFloat) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: "transform.rotation.z")
        a.mass = 1
        a.stiffness = pow(2 * .pi / 0.2, 2)
        a.damping = 4 * .pi * 0.5 / 0.2
        a.fromValue = from
        a.toValue = to
        a.duration = a.settlingDuration
        return a
    }

    /// Sets the layer's resting angle, then springs to it from where it is on screen.
    static func turn(_ layer: CALayer, open: Bool, animated: Bool) {
        let angle: CGFloat = open ? -.pi / 4 : 0
        let from = (layer.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? (open ? 0 : -.pi / 4)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        if animated { layer.add(spring(from: from, to: angle), forKey: "turn") } else { layer.removeAnimation(forKey: "turn") }
        CATransaction.commit()
    }
}

/// The menu's colours, from the half of the space's semantic palette that matches the Mac's appearance (CraCore ArcMenuTones).
struct SidebarCreationMenuColors {
    var fill = NSColor(srgbRed: 5 / 255, green: 6 / 255, blue: 39 / 255, alpha: 1)
    var hover = NSColor(srgbRed: 47 / 255, green: 51 / 255, blue: 145 / 255, alpha: 1)
    var separator = NSColor(srgbRed: 47 / 255, green: 51 / 255, blue: 145 / 255, alpha: 1)
    var shortcut = NSColor(srgbRed: 118 / 255, green: 119 / 255, blue: 128 / 255, alpha: 1)
    var disabled = NSColor(srgbRed: 121 / 255, green: 120 / 255, blue: 129 / 255, alpha: 1)
    /// Titles and enabled glyphs: white in Dark mode, black in Light (ArcMenuTones.ink, #822).
    var ink = NSColor.white
    /// The menu is dark (Dark mode), its titles white.
    var isDark = true
}

enum SidebarCreationSymbol: String {
    case space = "rectangle.portrait.on.rectangle.portrait.angled"
    case folder
    case group = "rectangle.stack"
    case easel = "scribble"
    case boost = "paintbrush"
    case split = "rectangle.split.2x1"
    case tab = "plus.rectangle"

    func image() -> NSImage? {
        func symbol(_ name: String, size: CGFloat = 20) -> NSImage? {
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        }
        guard let base = symbol(rawValue) else { return nil }
        let badge: String
        let box: NSRect
        let mark: NSRect
        switch self {
        case .space:
            badge = Self.tab.rawValue
            box = NSRect(x: 0, y: 0, width: 24, height: 24)
            mark = NSRect(x: 8.25, y: 3.75, width: 11.5, height: 11.5)
        case .boost:
            badge = "sparkle"
            box = NSRect(x: 3, y: 0, width: 22, height: 24)
            mark = NSRect(x: 2, y: 14.5, width: 10, height: 10)
        case .split:
            badge = Self.tab.rawValue
            box = NSRect(x: 0, y: 2, width: 24, height: 20)
            mark = NSRect(x: 12.75, y: 6.25, width: 11.5, height: 11.5)
        default:
            return base
        }
        guard let accent = symbol(badge, size: self == .boost ? mark.height : 20) else { return base }
        func draw(_ image: NSImage, fitting box: NSRect) {
            let scale = min(box.width / image.size.width, box.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                                  width: size.width, height: size.height))
        }
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
            draw(base, fitting: box)
            if self == .split {
                // Centre the opening on the visible SF plus inside its image bounds.
                mark.insetBy(dx: 0.5, dy: 1).offsetBy(dx: 0, dy: -0.5).fill(using: .clear)
            }
            if self == .boost {
                draw(accent, fitting: mark)
            } else {
                // Use the centre of New Tab’s symbol at its menu size so all three pluses match.
                NSGraphicsContext.saveGraphicsState()
                mark.insetBy(dx: 1.25, dy: 1.25).clip()
                draw(accent, fitting: NSRect(x: mark.midX - 12, y: mark.midY - 12, width: 24, height: 24))
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct SidebarCreationMenuItem {
    let title: String
    let symbol: SidebarCreationSymbol
    let shortcut: String
    let enabled: Bool
    let action: () -> Void
}

/// A view an ArcMenu window shows: the + menu, or Back and Forward's history (#416).
@MainActor
protocol ArcMenuContent: NSView {
    /// The tail's x in the view.
    var arrowX: CGFloat { get set }
    func animate(opening: Bool, delegate: CAAnimationDelegate?)
    /// Arrows, Return and Escape; false lets the key through to the browser.
    func handleKey(_ event: NSEvent) -> Bool
}

/// ArcMenu's open and close: from 95 % about the tail's tip, 100 ms scale and 50 ms fade in, 70 ms out.
@MainActor
enum ArcMenuMotion {
    /// `tip` is the pivot for the layer transform.
    static func animate(_ view: NSView, tip: CGPoint, opening: Bool, delegate: CAAnimationDelegate?) {
        guard let layer = view.layer else { return }
        let x = tip.x - view.bounds.width * layer.anchorPoint.x
        let y = tip.y - view.bounds.height * layer.anchorPoint.y
        var small = CATransform3DMakeTranslation(x, y, 0)
        small = CATransform3DScale(small, 0.95, 0.95, 1)
        small = CATransform3DTranslate(small, -x, -y, 0)
        let oldScale = layer.animation(forKey: "creationMenuTransform") as? CABasicAnimation
        let oldFade = layer.animation(forKey: "creationMenuOpacity") as? CABasicAnimation
        let presented = layer.presentation()
        let fromTransform = presented?.transform ?? (oldScale?.fromValue as? NSValue)?.caTransform3DValue ?? layer.transform
        let fromOpacity = presented?.opacity ?? (oldFade?.fromValue as? NSNumber)?.floatValue ?? layer.opacity
        let targetTransform = opening ? CATransform3DIdentity : small
        let targetOpacity: Float = opening ? 1 : 0
        let timing = CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1)
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = NSValue(caTransform3D: opening ? small : fromTransform)
        scale.toValue = NSValue(caTransform3D: targetTransform)
        scale.duration = opening ? 0.1 : 0.07
        scale.timingFunction = timing
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opening ? 0 : fromOpacity
        fade.toValue = targetOpacity
        fade.duration = opening ? 0.05 : 0.07
        fade.timingFunction = timing
        fade.delegate = delegate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = targetTransform
        layer.opacity = targetOpacity
        layer.add(scale, forKey: "creationMenuTransform")
        layer.add(fade, forKey: "creationMenuOpacity")
        CATransaction.commit()
    }
}

@MainActor
final class SidebarCreationMenuController {
    private var panel: SidebarCreationMenuWindow?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var onOpenChange: ((Bool) -> Void)?

    var isOpen: Bool { panel != nil }
    /// What is showing and the button it hangs from (debug readouts).
    var content: NSView? { panel?.contentView }
    private(set) weak var anchor: NSView?

    func toggle(from anchor: NSView, items: [SidebarCreationMenuItem], colors: SidebarCreationMenuColors = .init(),
                onOpenChange: @escaping (Bool) -> Void) {
        if panel != nil { close(); return }
        guard let parent = anchor.window else { return }
        let menu = SidebarCreationMenuView(items: items, colors: colors) { [weak self] index in
            self?.close()
            if let index { items[index].action() }
        }
        let rect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = parent.screen?.visibleFrame ?? rect.insetBy(dx: -1000, dy: -1000)
        // Inside the window as Arc keeps it, its tail on the + (#2279).
        let placement = SidebarCreationMenuLayout.place(button: rect, size: menu.frame.size, window: parent.frame,
                                                        screen: screen)
        menu.arrowX = placement.arrowX
        present(menu, frame: placement.frame, from: anchor, anchorTakesClicks: true,
                parentMoveNotification: NSWindow.willMoveNotification, onOpenChange: onOpenChange)
    }

    /// Scenarios (#2279): where the open menu hangs, in points: its left edge from the window's, its right edge from the
    /// window's right edge, and its tail's tip from the button's centre; "closed" without one.
    var debugGeometry: String {
        guard let menu = content as? (NSView & ArcMenuContent), let popup = menu.window,
              let anchor, let parent = anchor.window else { return "closed" }
        let button = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        func pt(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        return "left=\(pt(popup.frame.minX - parent.frame.minX)) right=\(pt(parent.frame.maxX - popup.frame.maxX))"
            + " tail=\(pt(popup.frame.minX + menu.arrowX - button.midX))"
    }

    /// Shows `menu` at `frame` (screen) as a child of `anchor`'s window. `anchorTakesClicks`: a left
    /// click on the anchor goes to it (the + toggles its menu); otherwise any click on the anchor
    /// only closes the menu, as a click outside a menu does.
    /// `systemShadow`: the window's own shadow (the + menu); false when the menu draws its own.
    /// Wait for an actual move by default: a held history button can trigger `willMove` while the window stays put.
    func present(_ menu: NSView & ArcMenuContent, frame: NSRect, from anchor: NSView, anchorTakesClicks: Bool = false,
                 systemShadow: Bool = true, parentMoveNotification: Notification.Name = NSWindow.didMoveNotification,
                 onOpenChange: ((Bool) -> Void)? = nil) {
        close(animated: false)
        guard let parent = anchor.window else { return }
        let popup = SidebarCreationMenuWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        popup.backgroundColor = .clear
        popup.isOpaque = false
        popup.hasShadow = systemShadow
        popup.isReleasedWhenClosed = false
        popup.hidesOnDeactivate = false
        popup.animationBehavior = .default
        popup.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        popup.contentView = menu
        panel = popup
        self.anchor = anchor
        self.onOpenChange = onOpenChange
        menu.layoutSubtreeIfNeeded()
        menu.animate(opening: true, delegate: nil)
        parent.addChildWindow(popup, ordered: .above)
        popup.makeKeyAndOrderFront(nil)
        popup.makeFirstResponder(menu)
        onOpenChange?(true)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self, weak popup, weak anchor] event in
            guard let self, let popup else { return event }
            if event.type == .keyDown {
                if menu.handleKey(event) { return nil }
                self.close()
            } else if event.window !== popup {
                let overAnchor = event.window === parent
                    && anchor.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } == true
                if overAnchor, !anchorTakesClicks { self.close(); return nil }
                if overAnchor, event.type == .leftMouseDown { return event }
                self.close()
            }
            return event
        }
        // A click in another app closes it, as in Arc. Not in a test copy behind other apps (CRA_TEST_BACKGROUND):
        // those clicks are the person's at the Mac, never meant for it, and closed a scenario's menu mid-test.
        if ProcessInfo.processInfo.environment["CRA_TEST_BACKGROUND"] != "1" {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        }
        let center = NotificationCenter.default
        for name in [NSWindow.willCloseNotification, parentMoveNotification, NSWindow.didResizeNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(animated: false) }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    func close(animated: Bool = true) {
        guard let popup = panel else { return }
        panel = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        let parent = popup.parent
        let wasKey = popup.isKeyWindow
        popup.dismiss(animated: animated)
        if wasKey { parent?.makeKey() }
        let done = onOpenChange
        onOpenChange = nil
        done?(false)
    }
}

/// The + menu's window, and the Arc menus SidebarCreationMenuController presents: a floating sidebar stays out while one
/// hangs from it (#1981).
final class SidebarCreationMenuWindow: NSWindow, CAAnimationDelegate {
    private var isDismissing = false

    override var canBecomeKey: Bool { !isDismissing }
    override var canBecomeMain: Bool { false }

    func dismiss(animated: Bool) {
        ignoresMouseEvents = true
        guard animated, let menu = contentView as? ArcMenuContent, menu.layer != nil else {
            finishDismissal()
            return
        }
        isDismissing = true
        menu.animate(opening: false, delegate: self)
    }

    func animationDidStop(_ animation: CAAnimation, finished flag: Bool) {
        if isDismissing { finishDismissal() }
    }

    private func finishDismissal() {
        isDismissing = false
        contentView?.layer?.removeAnimation(forKey: "creationMenuTransform")
        contentView?.layer?.removeAnimation(forKey: "creationMenuOpacity")
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

@MainActor
final class SidebarCreationMenuView: NSView, ArcMenuContent {
    private let items: [SidebarCreationMenuItem]
    private let onPick: (Int?) -> Void
    private let rowOrigins: [CGFloat] = [8, 48, 105, 145, 202, 242]
    private let colors: SidebarCreationMenuColors
    /// Arc opens the menu with its last row (New Tab) picked, so Return makes a tab.
    private(set) var selected: Int? { didSet { needsDisplay = true } }
    private var pressed: Int?
    var arrowX: CGFloat = 190.5 { didSet { needsDisplay = true } }

    init(items: [SidebarCreationMenuItem], colors: SidebarCreationMenuColors = .init(), onPick: @escaping (Int?) -> Void) {
        self.items = items
        self.colors = colors
        self.onPick = onPick
        selected = items.indices.last { items[$0].enabled }
        super.init(frame: NSRect(x: 0, y: 0, width: 210, height: 296))
        wantsLayer = true
        setAccessibilityRole(.menu)
        for (index, item) in items.enumerated() {
            let row = NSButton(frame: rowRect(index))
            row.cell = SidebarCreationMenuCell(textCell: item.title)
            row.isBordered = false
            row.isEnabled = item.enabled
            row.setAccessibilityRole(.menuItem)
            row.setAccessibilityLabel(item.title)
            row.target = self
            row.action = #selector(choose(_:))
            row.tag = index
            let icon = NSImageView(frame: NSRect(x: 9, y: 8, width: 24, height: 24))
            icon.image = item.symbol.image()
            icon.contentTintColor = item.enabled ? colors.ink : colors.disabled
            icon.imageScaling = .scaleProportionallyDown
            row.addSubview(icon)
            addSubview(row)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func animate(opening: Bool, delegate: CAAnimationDelegate? = nil) {
        // The drawing is flipped, but the window applies the scale in upward-growing coordinates.
        let tip = convert(CGPoint(x: arrowX, y: bounds.maxY), to: nil)
        ArcMenuMotion.animate(self, tip: tip, opening: opening, delegate: delegate)
    }

    private func rowRect(_ index: Int) -> NSRect {
        NSRect(x: 8, y: rowOrigins[index], width: bounds.width - 16, height: 40)
    }

    override func draw(_ dirtyRect: NSRect) {
        colors.fill.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width, height: 290), xRadius: 12, yRadius: 12).fill()
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: arrowX - 6, y: 289))
        arrow.line(to: NSPoint(x: arrowX, y: 296))
        arrow.line(to: NSPoint(x: arrowX + 6, y: 289))
        arrow.close()
        arrow.fill()
        if let selected {
            colors.hover.setFill()
            NSBezierPath(roundedRect: rowRect(selected), xRadius: 7, yRadius: 7).fill()
        }
        colors.separator.setFill()
        for y: CGFloat in [96, 193] {
            NSRect(x: 10, y: y, width: bounds.width - 20, height: 1).fill()
        }
        for (index, item) in items.enumerated() {
            let rect = rowRect(index)
            let ink = item.enabled ? colors.ink : colors.disabled
            let shortcutInk = item.enabled ? colors.shortcut : colors.disabled
            let text = item.title as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: ink]
            let height = text.size(withAttributes: attributes).height
            text.draw(at: NSPoint(x: 50, y: rect.midY - height / 2), withAttributes: attributes)
            let shortcut = Self.shortcutText(item.shortcut) as NSString
            let shortcutAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: shortcutInk,
                                                                     .kern: 2.5]
            let size = shortcut.size(withAttributes: shortcutAttributes)
            // The kern also trails the last glyph; Arc's shortcuts end 21 pt from the edge.
            shortcut.draw(at: NSPoint(x: bounds.width - 21 - size.width + 2.5, y: rect.midY - size.height / 2), withAttributes: shortcutAttributes)
        }
    }

    /// Arc's menu shows the key equivalents of its main menu: ⌃⇧= reads "⌃+".
    static func shortcutText(_ display: String) -> String { display.replacingOccurrences(of: "⇧=", with: "+") }

    @objc private func choose(_ sender: NSButton) {
        if items[sender.tag].enabled { onPick(sender.tag) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    private func index(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return items.indices.first { items[$0].enabled && rowRect($0).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) { selected = index(at: event) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { selected = nil }
    override func mouseDown(with event: NSEvent) { pressed = index(at: event) }
    override func mouseUp(with event: NSEvent) {
        if let pressed, index(at: event) == pressed { onPick(pressed) }
        pressed = nil
    }

    func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: onPick(nil)
        case 36, 76:
            if let selected { onPick(selected) }
        case 125, 126:
            let enabled = items.indices.filter { items[$0].enabled }
            guard !enabled.isEmpty else { return true }
            let step = event.keyCode == 125 ? 1 : -1
            let current = selected.flatMap { enabled.firstIndex(of: $0) } ?? (step == 1 ? -1 : 0)
            selected = enabled[(current + step + enabled.count) % enabled.count]
        default: return false
        }
        return true
    }
}

private final class SidebarCreationMenuCell: NSButtonCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {}
}
