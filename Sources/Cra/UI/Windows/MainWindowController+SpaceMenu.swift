import AppKit
import SwiftUI

/// What Arc's space menu opens (the header's ••• and its right-click menu).
extension MainWindowController {
    /// Change Space Icon…: Arc's picker in a popover pointing up at the header's icon. It stays open after a pick, as in Arc
    /// (#2320), so several can be tried; a click outside or Esc closes it. Return in its symbol search and the user's own
    /// picture, which Arc doesn't have, close it.
    func showSpaceIconPicker(space: Space, anchor: NSView) {
        let popover = NSPopover()
        popover.behavior = .transient
        let id = space.id, store = self.store
        let close: () -> Void = { [weak popover] in popover?.performClose(nil) }
        let set: (SpaceIcon) -> Void = { icon in
            guard var s = store.space(id) else { return }
            s.icon = icon
            store.updateSpace(s)
        }
        // A new picture of one colour takes the theme's ink (Space.iconImageTinted); the Image tab's switch changes it.
        let pickImage: (Data) -> Void = { data in
            SpaceIconImage.setPicture(data, space: id, in: store)
            close()
        }
        let picker = SpaceIconPicker(current: space.emoji, currentSymbol: space.symbol, currentImage: space.iconImage,
                                     onPick: { set(.emoji($0)) }, onPickSymbol: { set(.symbol($0)) },
                                     onPickImage: pickImage, currentImageTinted: space.tintsIconImage,
                                     onTintImage: { on in
                                         guard var s = store.space(id) else { return }
                                         s.iconImageTinted = on ? true : nil
                                         store.updateSpace(s)
                                     },
                                     onRemove: { set(.none); close() }, onReturn: close)
        // A fixed size: NSPopover placed itself for the hosting view's first, larger size and then
        // shrank toward its bottom-left corner, which left it 52 pt low with the arrow off-centre.
        let host = NSHostingController(rootView: picker)
        host.sizingOptions = []
        host.preferredContentSize = NSSize(width: 272, height: 272)
        popover.contentViewController = host
        popover.contentSize = NSSize(width: 272, height: 272)
        guard let content = anchor.window?.contentView else { return }
        var rect = anchor.convert((anchor as? SpaceHeaderView)?.iconRect ?? anchor.bounds, to: content)
        // From the dock (#339) Arc opens it above the bar, its arrow pointing down at the icon.
        if anchor is SpaceCellView {
            popover.show(relativeTo: rect, of: content, preferredEdge: content.isFlipped ? .minY : .maxY)
            return
        }
        // Arc's arrow tip sits a point higher, at the icon box's last row.
        rect.origin.y += content.isFlipped ? -1 : 1
        popover.show(relativeTo: rect, of: content, preferredEdge: content.isFlipped ? .maxY : .minY)
    }

    /// Rename Space… from the list's empty part, the top bar, the dock, the Library and the menu bar: Arc 1.176.0's
    /// dialog (SpaceRenameDialog), the name selected in its field. The header's own menu renames in place.
    func showRenameSpaceDialog(space: Space) {
        guard let window, let current = store.space(space.id) else { return }
        let store = self.store, id = space.id
        // Arc's card, measured on the 2x capture: 450 pt wide, title caps 59 pt down, the field at 99.5 pt, the
        // buttons 21.5 pt under it.
        let dialog = AppDialog(title: SpaceRenameDialog.title(current.title), actions: SpaceRenameDialog.actions,
                               input: current.title, requiresInput: true, icon: .none, buttonSpacing: 21.5, top: 54.5, inputSpacing: 24)
        dialog.present(over: window) { response in
            guard response == .alertFirstButtonReturn, var s = store.space(id),
                  let name = SpaceRenameDialog.newName(dialog.input ?? "", current: s.title) else { return }
            s.rename(to: name)
            store.updateSpace(s)
        }
    }

    /// Rename… on a favorite, from its tile's menu or Rename Tab: Arc's Rename Tab… dialog (TabRenameDialog, #1372), the
    /// name selected in its field. A favorite's tile has no name to edit in place; the name shows once it is a row again.
    func showRenameTabDialog(_ id: UUID) {
        guard let window, let item = store.item(id) else { return }
        let store = self.store, shown = item.displayTitle
        let dialog = AppDialog(title: TabRenameDialog.title, actions: TabRenameDialog.actions,
                               input: shown, icon: .none, buttonSpacing: 21.5, top: 54.5, inputSpacing: 24)
        dialog.present(over: window) { response in
            guard response == .alertFirstButtonReturn, let now = store.item(id),
                  case .rename(let name) = TabRenameDialog.outcome(dialog.input ?? "", shown: shown, hasOwnName: now.title != nil)
            else { return }
            store.rename(id, to: name)
        }
    }

    func dismissSpaceStyleEditor() {
        window?.childWindows?.compactMap { $0 as? StyleEditorPanel }.first(where: { !$0.isClosing })?.close()
    }

    /// Edit Theme Color…: Arc's editor in a panel against the sidebar's edge, at the height of the click (#1196).
    func showSpaceStyleEditor(space: Space, beside anchor: NSView? = nil, opener: NSView? = nil) {
        showSpaceStyleEditor(space: space, beside: anchor, opener: opener, click: StyleEditorPanel.clickPoint())
    }

    /// Every change shows in the space at once but is written only when the editor closes, as in
    /// Arc (offline Arc 1.171: StorableSidebar.json changed on Escape, not on the swatch press).
    /// It grows and fades in from where it was opened, the page behind it blurred under its card (#942): from the
    /// height of the click on screen, or the middle of the card when opened with the keyboard.
    /// A click on `opener`, the button that opened it, only closes it again. `above` (the home page's paintbrush) puts
    /// the card over that button instead, its right edge on the button's.
    func showSpaceStyleEditor(space: Space, beside anchor: NSView? = nil, above button: NSView? = nil, opener: NSView? = nil,
                              click: NSPoint?) {
        guard let window else { return }
        // A fresh editor replaces even the short, noninteractive tail of the old one.
        window.childWindows?.compactMap { $0 as? StyleEditorPanel }.forEach { $0.closeImmediately() }
        let store = self.store, id = space.id
        var lightCard: (Bool) -> Void = { _ in }
        // The sun and moon are Arc's View ▸ Appearance, websites included: every press sets it (#1144).
        // A space imported from Arc opens on the dots Arc's editor shows, not its baked stops (#1330).
        let arcPad = ArcImporter.pad(for: space.theme)
        if let arcPad { CraLog.note("theme editor pad from Arc's file: wheel=\(arcPad.wheel.rawValue) key=\(arcPad.key.joined(separator: ","))") }
        let editor = SpaceStyleEditor(theme: space.theme, pad: arcPad, blursBehind: true, onLightCard: { lightCard($0) }, onAppearance: { [weak self] pressed in
            let next = store.settings.websiteAppearance.pressedInThemeEditor(pressed)
            guard next != store.settings.websiteAppearance else { return }
            CraLog.note("theme editor appearance \(pressed): View ▸ Appearance \(next.title)")
            store.settings.websiteAppearance = next
            guard let self else { return }
            // The preview is already applied. Refresh the native chrome in the
            // same editor update; the setting observer still updates websites.
            self.app.stageWebsiteAppearanceChrome(next)
            self.refreshSpaceAppearance(for: self.focusedSpace)
            // Read by the theme-editor-click-material scenario, which runs the release build.
            let material = self.shownLightMaterial.map { $0 ? "light" : "dark" } ?? "unset"
            CraLog.note("theme editor press \(pressed) material: \(material)")
        }) { theme in
            store.previewTheme(theme, forSpace: id)
        }
        // The card sits 12 pt into its 382 × 534 pt window (19 pt above the bottom), room for the shadow.
        let size = NSSize(width: 382, height: 534)
        let inset = (top: CGFloat(12), bottom: CGFloat(19), side: CGFloat(13.5))
        // From a Spaces page card Arc puts it flush with the card's right edge. Beside the sidebar otherwise, also one out
        // over the page while it is hidden, which it covered from the window's edge (#1144).
        // Kept on the screen: a card near its right edge put the editor past it, out of reach, so it then stands to the
        // card's left (#1984).
        let floatingEdge = floatingSidebar?.isShown == true ? floatingSidebar?.panelWindow?.frame.maxX : nil
        let cardFrame = anchor.flatMap { v in v.window.map { $0.convertToScreen(v.convert(v.bounds, to: nil)) } }
        let display = anchor?.window?.screen ?? window.screen
        let screen = display?.visibleFrame
        let x = (cardFrame.map { card in
            screen.map { ThemeEditorPlacement.besideCard(cardMinX: card.minX, cardMaxX: card.maxX, panelWidth: size.width, side: inset.side,
                                                         screenMinX: $0.minX, screenMaxX: $0.maxX) } ?? card.maxX
        }
            ?? floatingEdge
            ?? window.frame.minX + (shell.sidebarVisible ? shell.sidebarWidth : 0)).rounded()
        if let card = cardFrame {
            let side = x >= card.maxX.rounded() ? "right of" : x + size.width <= card.minX.rounded() ? "left of" : "over"
            let onScreen = screen.map { x + inset.side >= $0.minX && x + size.width - inset.side <= $0.maxX } ?? true
            CraLog.note("theme editor beside a Spaces card: \(side) the card, \(onScreen ? "on the screen" : "past the screen's edge")"
                        + " (card \(Int(card.minX))–\(Int(card.maxX)), editor \(Int(x + inset.side))–\(Int(x + size.width - inset.side))"
                        + (screen.map { ", screen \(Int($0.minX))–\(Int($0.maxX))" } ?? "") + ")")
        }
        let brush = anchor == nil ? nil : opener.flatMap { v in v.window?.convertToScreen(v.convert(v.bounds, to: nil)) }
        let origin = click ?? brush.map { CGPoint(x: $0.midX, y: $0.midY) }
        var frame = NSRect(x: x, y: window.frame.maxY - size.height, width: size.width, height: size.height)
        if brush != nil, let origin, let display {
            // In the Library the panel can extend past the browser window, but not off the screen.
            frame.origin.y = ThemeEditorPlacement.panelBottom(clickY: origin.y, panelHeight: size.height,
                                                               screenTop: display.frame.maxY, visible: display.visibleFrame).rounded()
        } else if let button, let w = button.window {
            let b = w.convertToScreen(button.convert(button.bounds, to: nil))
            // Kept inside the window: a narrow window put the card's left past its edge (review, 11 Dec 2026).
            let left = max(window.frame.minX - inset.side, min(b.maxX + inset.side - size.width, window.frame.maxX + inset.side - size.width))
            frame.origin = NSPoint(x: left.rounded(), y: min(b.maxY + 8 - inset.bottom, window.frame.maxY - size.height).rounded())
        } else if anchor == nil {
            // A sidebar menu click stays inside the browser window (#1196).
            let top = ThemeEditorPlacement.cardTop(click: click.map { window.frame.maxY - $0.y },
                                                   cardHeight: size.height - inset.top - inset.bottom,
                                                   windowHeight: window.frame.height, margin: inset.top)
            frame.origin.y -= top - inset.top
        }
        let panel = StyleEditorPanel(contentRect: frame, opener: opener) {
            store.endThemePreview(forSpace: id, keep: true)
        }
        panel.spaceID = id
        panel.openedFromSpaceID = focusedSpaceID
        // The card is see-through now, so its shadow is drawn only outside it.
        let card = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let shadow = card.fill(Color.black).shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .mask(ZStack {
                Rectangle().padding(-40)
                card.frame(width: 355, height: 503).blendMode(.destinationOut)
            }.compositingGroup())
        let host = NSHostingView(rootView: editor.background(shadow)
            .padding(.top, inset.top).padding(.horizontal, inset.side).padding(.bottom, inset.bottom))
        host.sizingOptions = []
        // The blur is AppKit's, under the SwiftUI card: clipped by SwiftUI it drew flat, with nothing of the page in it.
        let content = StyleEditorRevealView(host: host, card: NSRect(x: inset.side, y: inset.bottom, width: size.width - 2 * inset.side,
                                                                     height: size.height - inset.top - inset.bottom), corner: 22)
        lightCard = { [weak content] in content?.lightCard = $0 }
        panel.contentView = content
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        var from = ThemeEditorReveal.anchor(click: origin.map { CGPoint(x: 0, y: frame.maxY - $0.y) },
                                            cardTop: inset.top, cardBottom: size.height - inset.bottom)
        if let brush { from.x = min(frame.width, max(0, brush.midX - frame.minX)) }
        content.reveal(from: from, fromSpaceBrush: brush != nil)
        CraLog.note(button != nil ? "theme editor over the home page's paintbrush: x=\(Int(frame.minX - window.frame.minX)) pt into the window"
                    : "theme editor beside the sidebar: x=\(Int(frame.minX - window.frame.minX)) pt into the window, sidebar "
                    + (floatingEdge != nil ? "out over the page" : shell.sidebarVisible ? "docked" : "hidden"))
        CraLog.note("theme editor card \(Int((window.frame.maxY - frame.maxY + inset.top).rounded())) pt below the window's top"
                    + (click.map { " (clicked \(Int((window.frame.maxY - $0.y).rounded())) pt down)" } ?? " (no click)"))
        CraLog.note("theme editor opens from (\(Int(from.x)), \(Int(from.y.rounded()))) of its \(Int(size.width)) × \(Int(size.height)) pt panel"
                    + String(format: ": scale %.2f and opacity %.2f to 1 on a %.2f s spring (damping %.2f), card over the page %@ at %.2f",
                             Double(ThemeEditorReveal.startScale), Double(ThemeEditorReveal.startOpacity), ThemeEditorReveal.response,
                             ThemeEditorReveal.dampingFraction, content.blurReadout, ThemeEditorCard.tint))
    }

    /// Set Profile ▸ New Profile…: Arc's dialog over the dimmed window; Next asks which spaces use
    /// the profile (this one ticked) and Create Profile moves them into it (pages already open
    /// reload in it, BrowserManager).
    func showNewProfileDialog(forSpace id: UUID) {
        guard let window else { return }
        showNewProfileDialog(over: window, ticked: [id])
    }

    /// Settings ▸ Profiles ▸ Create Profile…: the same dialog over Settings, no space ticked.
    func showNewProfileDialog(over window: NSWindow, ticked: Set<UUID> = []) {
        DialogPanel.present(over: window) { close in
            NewProfileDialog(spaces: profileSpaces, ticked: ticked, syncOn: syncOn, onCreate: { [weak self] name, ids in
                self?.createProfile(name: name, forSpaces: ids)
                close()
            }, onCancel: close)
        }
    }

    /// Spaces ▸ Change Profile: Arc's "Change <space>’s Profile" dialog for the focused space.
    func showChangeProfileDialog(forSpace id: UUID) {
        guard let window, let space = store.space(id) else { return }
        let store = self.store
        DialogPanel.present(over: window) { close in
            ChangeProfileDialog(space: space, profiles: store.profiles, defaultName: store.profileName(nil), spaces: profileSpaces, syncOn: syncOn, onChange: { p in
                store.setProfile(p, forSpace: id)
                close()
            }, onCreate: { [weak self] name, ids in
                self?.createProfile(name: name, forSpaces: ids)
                close()
            }, onCancel: close)
        }
    }

    /// Settings ▸ General ▸ Sync is on (iCloud or a folder): Create a new Profile says the profile syncs (#1453).
    private var syncOn: Bool { app.composition.sync.location != nil }

    /// The spaces a profile can be given to: every space but incognito ones, in sidebar order.
    private var profileSpaces: [Space] { store.orderedSpaces.filter { !store.isIncognito(space: $0.id) } }

    private func createProfile(name: String, forSpaces ids: Set<UUID>) {
        let p = store.createProfile(name: name)
        for s in profileSpaces where ids.contains(s.id) { store.setProfile(p.id, forSpace: s.id) }
    }
    /// Manage Spaces…: the Library on its Spaces page, every space side by side.
    func showManageSpaces() { showLibrary(.spaces) }
}

/// The theme editor's content: the card, grown and faded in from the point it was opened from on Arc's spring
/// (ThemeEditorReveal, #942). It appeared at once before.
final class StyleEditorRevealView: NSView {
    private let host: NSView
    /// What is behind the panel, blurred, under the card (ThemeEditorCard): the HUD material, as FolderPreview's.
    private let blur = NSVisualEffectView()
    private let card: NSRect
    private var dismissalAnchor = CGPoint.zero
    private var dismissalDuration = ThemeEditorDismissal.duration
    private var dismissal: (started: CFTimeInterval, scale: CGFloat, alpha: CGFloat, pivot: CGPoint, offset: CGPoint)?
    private var dismissalLink: CADisplayLink?
    private var dismissalTimeout: DispatchWorkItem?
    private var dismissalCompletion: (() -> Void)?
    /// The card's light or dark, which the blur takes.
    var lightCard = false { didSet { blur.appearance = NSAppearance(named: lightCard ? .aqua : .darkAqua) } }

    init(host: NSView, card: NSRect, corner: CGFloat) {
        self.host = host
        self.card = card
        super.init(frame: .zero)
        wantsLayer = true
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.maskImage = NSImage.roundedMask(radius: corner)
        addSubview(blur)
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        blur.frame = card
        host.frame = bounds
    }

    /// The blur under the card, for scenarios: its material and how it blends.
    var blurReadout: String {
        return "blurred (\(blur.material == .hudWindow ? "hudWindow" : "material \(blur.material.rawValue)"), "
            + "\(blur.blendingMode == .behindWindow ? "behind the window" : "within it"))"
    }

    // AppKit's backing layer can have its anchor at the corner. Convert from top-down panel coordinates.
    private func pivot(for point: CGPoint, in layer: CALayer) -> CGPoint {
        CGPoint(x: point.x - bounds.width * layer.anchorPoint.x,
                y: bounds.height * (1 - layer.anchorPoint.y) - point.y)
    }

    /// Grows from `anchor` (y down from the top) and fades in, one spring for both.
    func reveal(from anchor: CGPoint, fromSpaceBrush: Bool) {
        // Return to the same edge for a Spaces brush. Other entry points keep their inset dismissal.
        dismissalDuration = fromSpaceBrush ? 0.10 : ThemeEditorDismissal.duration
        dismissalAnchor = fromSpaceBrush ? anchor : CGPoint(x: max(anchor.x, card.minX + card.width * 0.20), y: anchor.y)
        guard let layer else { return }
        layoutSubtreeIfNeeded()
        let pivot = pivot(for: anchor, in: layer)
        // Nothing is no size at all: a sliver of one, as a zero scale has no inverse.
        let s0 = max(0.001, ThemeEditorReveal.startScale)
        func spring(_ key: String, from: Any, to: Any) -> CASpringAnimation {
            let a = CASpringAnimation(keyPath: key)
            a.mass = 1
            a.stiffness = ThemeEditorReveal.stiffness
            a.damping = ThemeEditorReveal.damping
            a.initialVelocity = 0
            a.fromValue = from
            a.toValue = to
            a.duration = a.settlingDuration
            return a
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DIdentity
        layer.opacity = 1
        var start = CATransform3DMakeScale(s0, s0, 1)
        start.m41 = (1 - s0) * pivot.x
        start.m42 = (1 - s0) * pivot.y
        layer.add(spring("sublayerTransform", from: NSValue(caTransform3D: start),
                         to: NSValue(caTransform3D: CATransform3DIdentity)), forKey: "reveal.scale")
        layer.add(spring("opacity", from: Float(ThemeEditorReveal.startOpacity), to: Float(1)), forKey: "reveal.fade")
        CATransaction.commit()
    }

    /// Fade the entire window (including AppKit's backdrop and the shadow). A layer-only fade
    /// let the blur remain visible after the controls had almost collapsed into a narrow strip.
    func animateDismissal(completion: @escaping () -> Void) {
        guard let layer, let window else { completion(); return }
        let pivot = pivot(for: dismissalAnchor, in: layer)
        if HitchMonitor.background {
            CraLog.note("theme editor shrinks toward (\(Int(dismissalAnchor.x)), \(Int(dismissalAnchor.y.rounded()))) in \(Int(dismissalDuration * 1000)) ms")
        }
        let from = layer.presentation() ?? layer
        let transform = from.sublayerTransform
        let scale = max(0.001, transform.m11)
        let alpha = window.alphaValue * CGFloat(from.opacity)
        let offset = CGPoint(x: transform.m41 - (1 - scale) * pivot.x, y: transform.m42 - (1 - scale) * pivot.y)
        dismissal = (CACurrentMediaTime(), scale, alpha, pivot, offset)
        dismissalCompletion = completion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        layer.opacity = 1
        layer.removeAnimation(forKey: "reveal.scale")
        layer.removeAnimation(forKey: "reveal.fade")
        window.alphaValue = alpha
        CATransaction.commit()
        let link = displayLink(target: self, selector: #selector(stepDismissal(_:)))
        dismissalLink = link
        link.add(to: .main, forMode: .common)
        // No orphaned overlay if the screen sleeps or the window stops getting display frames.
        let timeout = DispatchWorkItem { [weak self] in self?.finishDismissal() }
        dismissalTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + dismissalDuration + 0.12, execute: timeout)
    }

    @objc private func stepDismissal(_ link: CADisplayLink) {
        guard let d = dismissal, let layer, let window else { finishDismissal(); return }
        let time = max(0, link.targetTimestamp - d.started)
        let frame = ThemeEditorDismissal.sample(at: time, duration: dismissalDuration)
        let scale = d.scale * frame.scale
        // Ease the difference from a just-interrupted opening to zero without a jump.
        let offset = CGFloat(max(0, 1 - time / dismissalDuration))
        var t = CATransform3DMakeScale(scale, scale, 1)
        t.m41 = (1 - scale) * d.pivot.x + offset * d.offset.x
        t.m42 = (1 - scale) * d.pivot.y + offset * d.offset.y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = t
        window.alphaValue = d.alpha * frame.opacity
        CATransaction.commit()
        if time >= dismissalDuration { finishDismissal() }
    }

    fileprivate func cancelDismissal() {
        dismissalLink?.invalidate()
        dismissalLink = nil
        dismissalTimeout?.cancel()
        dismissalTimeout = nil
        dismissalCompletion = nil
        dismissal = nil
    }

    private func finishDismissal() {
        let completion = dismissalCompletion
        cancelDismissal()
        window?.alphaValue = 0
        completion?()
    }

}

/// The theme editor's window: borderless and see-through around its card. Escape, a click anywhere
/// else in the app, the app going to the background or the browser window closing closes it and
/// keeps the change, as Arc's editor does. A click on the button that opened it only closes it
/// (ThemeEditorClick).
final class StyleEditorPanel: NSPanel {
    private var monitor: Any?
    private var resignObserver: Any?
    private var parentObserver: Any?
    private var onClose: (() -> Void)?
    private(set) var isClosing = false
    private var didFinishClose = false
    /// The button that opened it (a Spaces page card's brush); nil for a menu row or a command.
    private weak var opener: NSView?
    /// The space whose theme it edits, for cra://debug?themeEditorShown.
    var spaceID: UUID?
    /// A brush can edit a different Space. Dismiss on navigation from the Space that actually owned the window.
    var openedFromSpaceID: UUID?

    init(contentRect: NSRect, opener: NSView? = nil, onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.opener = opener
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown {
                // Escape closes it wherever the key goes (SwiftUI keeps it from cancelOperation).
                guard e.keyCode == 53 else { return e }
                self.close()
                return nil
            }
            // On the shown part of the brush only: the cards scroll, and one scrolled under the rail is not clicked.
            let onOpener = self.opener?.shows(e) ?? false
            switch ThemeEditorClick.outcome(inEditor: e.window === self, onOpener: onOpener, leftButton: e.type == .leftMouseDown) {
            case .keep:
                return e
            case .close:
                self.close()
                return e
            case .closeOnly:
                self.close()
                // The button acts on mouse-up: eat that one too, or it opens the editor again.
                var up: Any?
                up = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { _ in
                    if let m = up { NSEvent.removeMonitor(m) }
                    up = nil
                    return nil
                }
                return nil
            }
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeImmediately() }
        }
        // The browser window closing under it commits too.
        parentObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil,
                                                                queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let w = note.object as? NSWindow, w === self.parent else { return }
                self.closeImmediately()
            }
        }
    }

    override var canBecomeKey: Bool { !isClosing }
    override func cancelOperation(_ sender: Any?) { close() }

    /// Where the click that is opening the editor was, on screen: the pointer, when a mouse click (a menu row's, a
    /// button's) is what opened it; nil for a key or a command.
    static func clickPoint() -> NSPoint? {
        switch NSApp.currentEvent?.type {
        case .leftMouseUp?, .leftMouseDown?, .rightMouseUp?, .rightMouseDown?, .otherMouseUp?: NSEvent.mouseLocation
        default: nil
        }
    }

    override func close() { beginClose(animated: true) }

    func closeImmediately() {
        if isClosing { finishClose(); return }
        beginClose(animated: false)
    }

    private func beginClose(animated: Bool) {
        guard !isClosing else { return }
        isClosing = true
        ignoresMouseEvents = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let done = onClose
        onClose = nil
        done?()
        guard !didFinishClose else { return }
        guard animated, isVisible, !ReduceMotion.isOn, let content = contentView as? StyleEditorRevealView else {
            finishClose()
            return
        }
        if isKeyWindow, NSApp.isActive { parent?.makeKey() }
        CraLog.note("theme editor closes with shrink and fade")
        content.animateDismissal { [weak self] in self?.finishClose() }
        if HitchMonitor.background {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self, weak content] in
                guard let self, self.parent != nil, let frame = content?.layer?.presentation() else { return }
                CraLog.note(String(format: "theme editor dismissal frame: scale=%.2f opacity=%.2f passive=%d",
                                   frame.sublayerTransform.m11, self.alphaValue, self.ignoresMouseEvents ? 1 : 0))
            }
        }
    }

    private func finishClose() {
        guard !didFinishClose else { return }
        didFinishClose = true
        (contentView as? StyleEditorRevealView)?.cancelDismissal()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        if let parentObserver { NotificationCenter.default.removeObserver(parentObserver) }
        parentObserver = nil
        parent?.removeChildWindow(self)
        super.close()
    }
}
