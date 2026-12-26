import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Window with Arc's taller title row: the traffic lights sit 24pt from the top.
/// They are AppKit's, drawn as in Apple's apps: in colour while the window is in use, grey while it isn't (Victor, 7 Dec
/// 2026, GitHub #1321; Arc mutes them to grey discs until hovered). See WindowLights.
final class CraWindow: NSWindow, FloatingLightsWindow, InWindowPanelHosting {
    /// While Cra comes forward for a press on Picture in Picture's window (#741), a browser window takes neither the
    /// keyboard nor main, nor do Settings and Little Windows (#1411): the window's overlay has the keyboard, and Cra's
    /// windows stay behind the app in use (PictureInPictureChrome.pressed).
    static var stayBehindWhileComingForward = false
    /// The find bar drawn in this window keeps the keys from the page it searches (FindBarKeys). The page gets them first,
    /// and the bar has them back before the next event, caret and all: a new page refused them found nothing it was
    /// searched for. Under the overlays drawn in the window (InWindowPanelRoster, makeFirstResponder below).
    private func makeFirstResponderKeepingFindBar(_ responder: NSResponder?) -> Bool {
        guard let page = responder as? NSView, NSStringFromClass(type(of: page)) == "RenderWidgetHostViewCocoa",
              let had = firstResponder as? NSView, let bar = PeekInWindowHost.around(had), bar.level == .find else {
            return super.makeFirstResponder(responder)
        }
        let press = NSApp.currentEvent.map { [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains($0.type) } ?? false
        // A Peek's bar is in its card, as its page is; the window's own is in neither.
        let own = PeekInWindowHost.around(page) === bar.superview as? PeekInWindowHost
        // A field's first responder is the window's editor, lent to it.
        let field = (had as? NSTextView)?.delegate as? NSTextField
        let caret = (had as? NSTextView)?.selectedRange()
        let took = super.makeFirstResponder(responder)
        guard took, FindBarKeys.barKeeps(fromItsOwnPage: own, onPress: press) else { return took }
        DispatchQueue.main.async { [weak self, weak bar, weak page, weak had, weak field] in
            guard let self, let page, self.firstResponder === page, bar?.window === self, let holder = field ?? had else { return }
            guard self.makeFirstResponder(holder), let caret, let editor = field?.currentEditor(),
                  NSMaxRange(caret) <= (editor.string as NSString).length else { return }
            editor.selectedRange = caret
        }
        return took
    }

    override var canBecomeKey: Bool { !Self.stayBehindWhileComingForward && super.canBecomeKey }
    override var canBecomeMain: Bool { !Self.stayBehindWhileComingForward && super.canBecomeMain }

    /// In the Dock too it is a standard window to accessibility, as Arc's (WindowManagers.browserWindowSubrole, #2576).
    /// Clients ask by attribute name, which NSWindow answers without its getter, so both answer.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        WindowManagers.browserWindowSubrole(appKit: super.accessibilitySubrole()?.rawValue, minimized: isMiniaturized)
            .map(NSAccessibility.Subrole.init(rawValue:))
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        let given = super.accessibilityAttributeValue(attribute)
        guard attribute == .subrole else { return given }
        return WindowManagers.browserWindowSubrole(appKit: given as? String, minimized: isMiniaturized)
    }

    /// After every ordering of the window: orderFront, orderOut, makeKeyAndOrderFront and the rest all come through
    /// order(_:relativeTo:). The drawn shadow, which isn't attached to the window, follows it from here (#1693).
    var onOrdered: (() -> Void)?

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        onOrdered?()
    }

    /// Esc that nothing in the window used comes here: AppKit sends cancelOperation: up from the first responder, and
    /// a rename, an Easel canvas or the Library's own views take it before the window (a field with no use for it
    /// passes it on, and keeps it: LibraryEscape). With the Spaces page's search field hidden the window itself has
    /// the keys, and Esc reached nothing that knew the Library.
    /// macOS 27 no longer turns an Esc that reaches the window's keyDown: into cancelOperation:, so with the window itself
    /// holding the keys (the Library's Spaces page) Esc left nothing (GitHub's macOS 27.0.1 virtual Mac, 8 Dec 2026:
    /// keyDown 53, no cancelOperation). The window takes that Esc here first; macOS 26 still sends cancelOperation: too,
    /// which finds the Library gone and passes it on. In the user's full screen the window's Esc comes before the
    /// Library's (#1398): over a page the Library still closes first, and a press the window used never goes on.
    override func keyDown(with event: NSEvent) {
        if escapeUsed(event) { return }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if escapeUsed(NSApp.currentEvent) { return }
        super.cancelOperation(sender)
    }

    /// Esc that nothing in the window used: the window's full screen (#1398), then the Library.
    private func escapeUsed(_ event: NSEvent?) -> Bool {
        guard let main = windowController as? MainWindowController else { return false }
        if main.escapeLeavesWindowFullscreen(event, origin: .window, from: "nothing in the window used it") { return true }
        return main.escapeLeavesLibrary(event, from: "nothing in the window used it")
    }

    /// The real title bar is hidden under the content, so double-clicks on the
    /// header strip never reach AppKit's zoom handling. The SwiftUI header rows
    /// call this on a double-click of their empty parts; it performs the system
    /// "double-click a window's title bar" action from System Settings.
    func performTitleDoubleClickAction() {
        guard !styleMask.contains(.fullScreen) else { return }
        switch TitleBarDoubleClick(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
        case .nothing: break
        case .minimize: miniaturize(nil)
        case .zoom: zoom(nil)
        }
    }

    /// The strip above the content card (the window's inset margin) stands in for the
    /// title bar there. It reaches 4 pt into the toolbar card, above its buttons, so a
    /// press just past the card's edge still counts. Movable-by-background only drags,
    /// and the toolbar takes a click as "edit URL", so the strip's presses are handled
    /// here: a double-click runs the title bar action, anything else drags the window.
    /// Edge to edge there is no margin, so only the 4 pt reaching into the toolbar (or the page) is left.
    /// The margin is the one Settings ▸ Pages ▸ Margin sets (Ideas #366, PageMargin.titleStrip).
    private var titleStripHeight: CGFloat {
        guard let shell = contentView as? ShellView else { return CGFloat(PageMargin.titleStrip(margin: PageMargin.arc, edgeToEdge: false)) }
        return CGFloat(PageMargin.titleStrip(margin: shell.pageMargin, edgeToEdge: shell.edgeToEdge))
    }

    /// Full screen is the system's to place (#308): no drag moves the window inside its Space,
    /// whether AppKit's own (title bar, background) or one of ours (`performDrag` from the title
    /// strip, the toolbar and the sidebar's top). Arc's full-screen window stays put the same way.
    /// The flags the sidebar sets while the pointer is over a draggable row stay as they were and
    /// apply again once the window leaves full screen.
    override var isMovable: Bool {
        get { super.isMovable && !styleMask.contains(.fullScreen) }
        set { super.isMovable = newValue }
    }

    override var isMovableByWindowBackground: Bool {
        get { super.isMovableByWindowBackground && !styleMask.contains(.fullScreen) }
        set { super.isMovableByWindowBackground = newValue }
    }

    override func performDrag(with event: NSEvent) {
        guard isMovable else { return }
        super.performDrag(with: event)
    }

    /// AppKit's screen-layout manager adjusts a window's frame on a move that takes it to another
    /// display (`_setFrameAfterMove:`, the server's report of a move, calls this): to the frame the
    /// window last had on that display, or, with none saved, to a proportional place on it. Meant
    /// for a display coming or going, it runs on a drag's moves and on its release as well, for a
    /// window an NSWindowController owns (a plain window is left alone), so the window jumped away
    /// from the pointer at each crossing, or at the release, and the offsets added up (three
    /// displays at 1x, 2x and 1x, 16 Nov 2026). Chromium's NativeWidgetMacNSWindow skips the same
    /// two callbacks while its move loop drags a tab across displays. Here the adjustment is skipped
    /// for every move the server reports, drags and their release; a display change, which comes
    /// another way, still gets AppKit's own adjustment.
    ///
    /// At a display crossing that adjustment is also what records the moved frame in AppKit. Skipped,
    /// AppKit kept the frame from before the crossing while the window was on the other display, and
    /// every menu opened away from the window: a `<select>`'s popup sat a display's width from its
    /// control (21 Nov 2026). So the frame the server reports is recorded here instead, where the
    /// window already is.
    @objc(_setFrameAfterMove:)
    func setFrameAfterMove(_ frameRect: NSRect) {
        guard let method = class_getInstanceMethod(NSWindow.self, Self.frameAfterMoveSelector) else { return }
        inFrameAfterMove = true
        skippedAdjustment = false
        typealias After = @convention(c) (NSWindow, Selector, NSRect) -> Void
        unsafeBitCast(method_getImplementation(method), to: After.self)(self, Self.frameAfterMoveSelector, frameRect)
        inFrameAfterMove = false
        if skippedAdjustment, frame != frameRect { setFrame(frameRect, display: false) }
    }

    @objc(_setFrame:fromAdjustmentToScreen:anchorIfNeeded:animate:)
    func setFrame(_ frameRect: NSRect, fromAdjustmentToScreen screen: NSScreen?, anchorIfNeeded anchor: UnsafePointer<CGPoint>?, animate: Bool) {
        if inFrameAfterMove {
            skippedAdjustment = true
            return
        }
        guard let method = class_getInstanceMethod(NSWindow.self, Self.frameAdjustmentSelector) else { return }
        typealias Adjust = @convention(c) (NSWindow, Selector, NSRect, NSScreen?, UnsafePointer<CGPoint>?, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Adjust.self)(self, Self.frameAdjustmentSelector, frameRect, screen, anchor, animate)
    }

    private var inFrameAfterMove = false
    private var skippedAdjustment = false
    private static let frameAfterMoveSelector = NSSelectorFromString("_setFrameAfterMove:")
    private static let frameAdjustmentSelector = NSSelectorFromString("_setFrame:fromAdjustmentToScreen:anchorIfNeeded:animate:")

    /// `cra://debug?frameAfterMove=1`: the report the window server sends after a drag, for a move
    /// onto another display, and whether AppKit's frame is the reported frame afterwards. A menu,
    /// a `<select>`'s popup or a tooltip opens where AppKit thinks the window is.
    func frameAfterMoveReadout() -> String {
        guard let here = screen, let there = NSScreen.screens.first(where: { $0 != here }) else {
            return "frame after move: one display"
        }
        let moved = NSRect(origin: NSPoint(x: there.visibleFrame.minX + 40, y: there.visibleFrame.maxY - 40 - frame.height), size: frame.size)
        setFrameAfterMove(moved)
        let result = frame == moved ? "recorded" : "stale \(NSStringFromRect(frame)) for \(NSStringFromRect(moved))"
        return "frame after move: \(result)"
    }

    /// `cra://debug?stripDoubleClick=<label>`: in window coordinates, a point half a point below the window's top edge,
    /// where AppKit takes a press to resize the window, and one in the strip above the card that this window takes
    /// (6 pt down, or less with a narrower strip), both at the first spot from 60 % of the way across that the strip has.
    func debugTitleStripPoints() -> (edge: NSPoint, strip: NSPoint)? {
        guard let content = contentView else { return nil }
        let top = content.bounds.height
        let y = top - min(6, titleStripHeight - 1)
        let x = stride(from: content.bounds.width * 0.6, to: content.bounds.width - 20, by: 4).first { x in
            isTitleStrip(content.hitTest(NSPoint(x: x, y: y)))
        }
        guard let x else { return nil }
        return (content.convert(NSPoint(x: x, y: top - 0.5), to: nil), content.convert(NSPoint(x: x, y: y), to: nil))
    }

    /// For the windowState readout: `own` when this class answers the adjustment and AppKit still
    /// has both callbacks, `appkit` when AppKit's run, `none` when AppKit no longer has them.
    static var frameAdjustment: String {
        let selectors = [frameAfterMoveSelector, frameAdjustmentSelector]
        guard selectors.allSatisfy(NSWindow.instancesRespond(to:)) else { return "none" }
        let own = selectors.allSatisfy { class_getMethodImplementation(CraWindow.self, $0) != class_getMethodImplementation(NSWindow.self, $0) }
        return own ? "own" : "appkit"
    }

    /// The press the strip above the card took, whose drags and release stay with it (TitleStripPress).
    private var stripPress = TitleStripPress()

    override func sendEvent(_ event: NSEvent) {
        tellKeyIfMismatched(before: event)
        // A press or key of an overlay drawn in the window (#1927) goes to it, as it went to the overlay's own window.
        if let panel = inWindowPanels.panel(taking: event) {
            if event.type == .keyDown, panel.takesHostedKey(event) { return }
            if event.type == .leftMouseDown { _ = stripPress.keeps(.press(takenByStrip: false)) }
            super.sendEvent(event)
            return
        }
        // A press beside the overlay with the keys takes them first, on a view that asks for none too (#2278). That closes
        // the command bar, so what the press found open is read before: the bar takes it, not the Library (#1136).
        let barWasOpen = event.type == .leftMouseDown && (windowController as? MainWindowController)?.commandBar.isOpen == true
        inWindowPanels.pressOutside(event)
        // A press the strip takes keeps its drags and its release from the views under it. AppKit sends a release to the
        // view that had the last press AppKit saw: after a click on the window's top edge, its own title bar, which ran a
        // double click's zoom a second time and the window went straight back (TitleStripPress).
        let stripTakesPress = event.type == .leftMouseDown && stripTakes(event)
        switch event.type {
        case .leftMouseDown: _ = stripPress.keeps(.press(takenByStrip: stripTakesPress))
        case .leftMouseDragged: if stripPress.keeps(.drag) { return }
        case .leftMouseUp: if stripPress.keeps(.release) { return }
        default: break
        }
        // The key pressed, for the Esc Chrome makes of a page's ⌘. (CommandPeriodKey, #1955): a page's key comes
        // here past the app's key monitors.
        if event.type == .keyDown { BrowserManager.lastKeyDown = event }
        // ⌘. while an agent's pill is up here: Take Over (AgentPill). Here, because a key for the
        // page goes from Chrome's application straight to this window: no local key monitor
        // sees it, and the page would make it Escape before the menu's Stop Loading.
        if event.type == .keyDown, AgentPill.isTakeOverKey(event),
           (windowController as? MainWindowController)?.takeOverFromAgent() == true { return }
        // The open tab switcher (⌃Tab held) has every key, a page's too, which reach here past the app's monitors (#1611).
        if event.type == .keyDown, (windowController as? MainWindowController)?.tabSwitcher.takesKey(event) == true { return }
        // ⌥⌘⌫ in the home page's search deletes the selected visited page, as the ⌘T bar's panel does (#779): the field
        // editor never turns it into a command.
        if event.type == .keyDown, SuggestionDeletion.isShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue),
           let main = windowController as? MainWindowController, main.homeShown, main.homePage.searching, main.commandBar.isOpen {
            _ = main.commandBar.delete()
            return
        }
        // Esc or a click outside a sidebar ⌃Space slid out sends it back (#1094); a click goes on to what it hit.
        if [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           (windowController as? MainWindowController)?.endKeyRevealIfAsked(by: event) == true { return }
        // ⌃Space's ring with the address in the sidebar has the keys; a press ends it and goes on (#1387).
        if [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           (windowController as? MainWindowController)?.keyRingTakes(event) == true { return }
        // ⌃⌘ and an arrow moves the focus between a split's panes. Here, before the page: with a text field of the page's
        // focused its view asks macOS's text input about the key first, which knows no such command and beeps.
        if event.type == .keyDown, (windowController as? MainWindowController)?.app.movesPaneFocusBeforePage(event) == true { return }
        if stripTakesPress {
            takeKeysForStripPress(event)
            if event.clickCount == 2 { performTitleDoubleClickAction() } else { performDrag(with: event) }
            return
        }
        // A press on the page beside the open Library that leaves it, with its drags and release, before AppKit hands
        // them to the page (Settings ▸ Tabs ▸ "Click beside the Library closes it").
        if (windowController as? MainWindowController)?.keepsClickBesideLibrary(event, commandBarWasOpen: barWasOpen) == true { return }
        (windowController as? MainWindowController)?.activatePageForContextMenu(event)
        super.sendEvent(pressOnLowLight(event) ?? event)
    }

    /// The press the strip took puts the window in use (TitleStripPress.putsWindowInUse), as AppKit does with those it gets.
    ///
    /// The click that brings Cra to the front is where it shows: AppKit marks the app as being activated by the mouse, makes
    /// no window key while it is, and takes the mark off as it handles the press. Kept from it, the mark stayed, and from
    /// then on `makeKeyWindow` did nothing: Cra in front with a grey window, and ⌘T's bar in it without the keys, until a
    /// click AppKit got (read in AppKit's `makeKeyWindow` and `_handleMouseDownEvent:`, macOS 26.7.5, 26 Dec 2026; #2848).
    private func takeKeysForStripPress(_ press: NSEvent) {
        let endMouseActivation = NSSelectorFromString("_setMouseActivationInProgress:")
        if NSApp.responds(to: endMouseActivation) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(NSApp.method(for: endMouseActivation), to: Setter.self)(NSApp, endMouseActivation, false)
        }
        guard canBecomeKey, TitleStripPress.putsWindowInUse(windowIsKey: isKeyWindow, command: press.modifierFlags.contains(.command)) else { return }
        makeKeyAndOrderFront(nil)
        // During the activation AppKit only notes which window is key and main, and tells them at the end of its own handling
        // of the press: the window is told here (KeyWindowMismatch).
        if NSApp.isActive, NSApp.mainWindow === self, !isMainWindow { becomeMain() }
        if KeyWindowMismatch.tellsWindow(appActive: NSApp.isActive, isAppsKeyWindow: NSApp.keyWindow === self, saysItIsKey: isKeyWindow) { becomeKey() }
    }

    /// A press on the part of a traffic light that hangs below AppKit's title bar, moved up to the part AppKit takes
    /// presses on (TrafficLightLayout.pressHeight, #2507). Only the press: the button follows the pointer from there.
    private func pressOnLowLight(_ event: NSEvent) -> NSEvent? {
        guard event.type == .leftMouseDown else { return nil }
        let shown = nativeSpaceLights.filter { !$0.isHidden && $0.alphaValue > 0 }
        guard let bar = shown.first?.superview else { return nil }
        let lights = shown.map { b -> TrafficLightLayout.Light in
            let f = b.convert(b.bounds, to: nil)
            return .init(x: f.minX, y: f.minY, width: f.width, height: f.height, alpha: b.alphaValue)
        }
        let at = event.locationInWindow
        guard let y = TrafficLightLayout.pressHeight(x: at.x, y: at.y, lights: lights, barBottom: bar.convert(bar.bounds, to: nil).minY) else { return nil }
        return NSEvent.mouseEvent(with: event.type, location: NSPoint(x: at.x, y: y), modifierFlags: event.modifierFlags,
                                  timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                  eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure)
    }

    /// Whether a left press belongs to the strip above the card (with the 4 pt of the toolbar card it reaches into).
    private func stripTakes(_ event: NSEvent) -> Bool {
        guard WindowDragRegion.allows(event, in: self), let content = contentView,
              event.locationInWindow.y >= content.bounds.height - titleStripHeight else { return false }
        return isTitleStrip(content.hitTest(content.convert(event.locationInWindow, from: nil)))
    }

    /// The sidebar, web content and native controls handle their own presses. Content
    /// fullscreen also leaves no title strip to drag.
    private func isTitleStrip(_ view: NSView?) -> Bool {
        var v = view
        while let current = v {
            if current is SidebarView || current is NSControl || current is NSTextView
                || NSStringFromClass(type(of: current)) == "WebContentsViewCocoa" { return false }
            if let shell = current as? ShellView, shell.contentFullscreen { return false }
            if current is PeekInWindowHost { return false }
            v = current.superview
        }
        return view != nil
    }

    /// Arc hides the traffic lights with the sidebar; the floating sidebar carries its
    /// own set (FloatingSidebarController). Full screen keeps them in the revealed title bar.
    var trafficLightsHidden = false {
        didSet { if trafficLightsHidden != oldValue { updateTrafficLights(animated: fadesTrafficLights && isVisible) } }
    }
    private var fadesTrafficLights = true

    /// Shown or hidden at once, without the fade: riding the sidebar's slide (⌘S), they come in from the edge with it
    /// and go once it has taken them out (TrafficLightLayout.windowButtonsRideSlide, #2022).
    func setTrafficLightsHidden(_ hidden: Bool, fading: Bool) {
        fadesTrafficLights = fading
        defer { fadesTrafficLights = true }
        trafficLightsHidden = hidden
    }
    private var appliedTrafficLightsHidden = false
    /// The floating sidebar is out inside the window (FloatingSidebarController.inWindow), and the window's own
    /// lights show in its top row, this far right and down of their docked place.
    var floatingLightsShift: CGSize? {
        didSet {
            guard floatingLightsShift != oldValue else { return }
            updateTrafficLights(animated: false)
            positionTrafficLights()
        }
    }

    /// The frame's hover area for the lights (Option, and the ×, − and + on hover) is laid out once, where AppKit put the
    /// buttons, and never follows them: moved buttons only lit for a pointer where they used to be.
    ///
    /// `_updateMouseTracking` rebuilds it from where the buttons are now: a sidebar on the right takes them there (#464),
    /// and one drawn in the window (CRA_FLAGS=sidebar=window) into its row. It runs once they have stopped moving, not on
    /// every frame of the sidebar's slide.
    private func refitLightsHoverOnceStill() {
        lightsHoverRefit?.cancel()
        let refit = DispatchWorkItem { [weak self] in
            self?.lightsHoverRefit = nil
            self?.refitLightsHover()
        }
        lightsHoverRefit = refit
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lightsStillAfter, execute: refit)
    }
    private var lightsHoverRefit: DispatchWorkItem?
    /// Longer than a frame of the slide, so the slide's moves count as one.
    private static let lightsStillAfter: TimeInterval = 0.1

    private func refitLightsHover() {
        guard let frame = contentView?.superview else { return }
        let sel = NSSelectorFromString("_updateMouseTracking")
        guard frame.responds(to: sel) else { CraLog.note("lights hover: frame has no _updateMouseTracking"); return }
        frame.perform(sel)
    }

    /// For `cra://debug?windowState`: whether AppKit's hover area for the lights is on them (`on`), so the pointer over them
    /// brings out their ×, − and +, or was left somewhere else (`off`); `hidden` while they are.
    var lightsHoverReadout: String {
        guard let frame = contentView?.superview else { return "-" }
        let lights = nativeSpaceLights
        guard !lights.isEmpty, !lights.contains(where: \.isHidden) else { return "hidden" }
        let row = lights.map { $0.convert($0.bounds, to: frame) }.reduce(NSRect.null) { $0.union($1) }
        // The three share one area, the frame's own and a light tall; the green one has another for its tiling menu.
        let areas = frame.trackingAreas.filter { ($0.owner as AnyObject?) === frame && $0.rect.height < 2 * row.height }
        return areas.contains { $0.rect.insetBy(dx: -1, dy: -1).contains(row) } ? "on" : "off"
    }

    struct DockedLibraryControls: Equatable {
        var offset: CGFloat
        var opacity: CGFloat
        var showsSpaceRow = false
    }

    private var spaceLightImages: [NSImage]?

    var dockedLibraryControls: DockedLibraryControls? {
        didSet {
            guard dockedLibraryControls != oldValue else { return }
            let sidebar = (contentView as? ShellView)?.sidebarHost as? SidebarView
            guard !styleMask.contains(.fullScreen), !leavingFullScreen else {
                sidebar?.showSpaceTitlePreview(nil)
                return
            }
            if dockedLibraryControls?.showsSpaceRow == true {
                if spaceLightImages == nil { spaceLightImages = captureSpaceLightImages() }
                sidebar?.showSpaceTitlePreview(spaceLightImages)
            } else {
                sidebar?.showSpaceTitlePreview(nil)
                if dockedLibraryControls == nil { spaceLightImages = nil }
            }
            positionTrafficLights()
            let preview = dockedLibraryControls?.showsSpaceRow == true && sidebar?.hasSpaceTitlePreview == true
            let opacity = preview ? 0 : libraryRail?.opacity ?? (appliedTrafficLightsHidden && floatingLightsShift == nil ? 0 : 1)
            for button in nativeSpaceLights {
                // AppKit still needs nonzero alpha on its hidden Minimize button.
                button.alphaValue = opacity > 0 ? opacity : 1
                button.isHidden = opacity == 0
            }
        }
    }

    /// The Library's rail that has the window's lights. With the floating sidebar's lights in its card (floatingLightsShift),
    /// a Library swiping in under it takes them only once the rail shows its buttons: until then they stay in the card.
    private var libraryRail: DockedLibraryControls? {
        guard floatingLightsShift != nil else { return dockedLibraryControls }
        return dockedLibraryControls.flatMap { $0.opacity > 0 ? $0 : nil }
    }

    private var nativeSpaceLights: [NSButton] {
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        return types.compactMap { standardWindowButton($0) }
    }

    private func captureSpaceLightImages() -> [NSImage]? {
        let buttons = nativeSpaceLights
        guard buttons.count == 3 else { return nil }
        let images = buttons.compactMap { button -> NSImage? in
            let wasHidden = button.isHidden, alpha = button.alphaValue
            defer { button.isHidden = wasHidden; button.alphaValue = alpha }
            button.isHidden = false
            button.alphaValue = 1
            guard let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { return nil }
            button.cacheDisplay(in: button.bounds, to: rep)
            let image = NSImage(size: button.bounds.size)
            image.addRepresentation(rep)
            return image
        }
        return images.count == buttons.count ? images : nil
    }

    /// Every way in and out of full screen comes here: ⌃⌘F, the green button, a window closed in full screen (#1238).
    override func toggleFullScreen(_ sender: Any?) {
        if let main = windowController as? MainWindowController, main.holdsFullScreenToggle(self) { return }
        super.toggleFullScreen(sender)
    }

    /// Entering or leaving full screen changes whether the lights show (#308), so they are
    /// recomputed then rather than waiting for a layout pass to reach `layoutIfNeeded`.
    func fullScreenChanged() {
        leavingFullScreen = false
        updateTrafficLights(animated: false, fullScreenChanged: true)
    }

    /// AppKit announced the way out of full screen: with the sidebar hidden the lights go now, not once it has ended (#1175).
    func fullScreenWillExit() {
        leavingFullScreen = true
        updateTrafficLights(animated: false)
    }
    private var leavingFullScreen = false

    /// Scenarios (#1177): the window's lights shown again as it leaves full screen, as AppKit does on macOS 27 when it
    /// puts the title bar back into the window (cra://debug?fullScreenExitShowsLights=1).
    static var exitShowsLightsForTests = false
    func showLightsAsAppKitDoes() {
        guard Self.exitShowsLightsForTests else { return }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(type)?.isHidden = false }
    }

    private func updateTrafficLights(animated: Bool, fullScreenChanged: Bool = false) {
        let hide = TrafficLightLayout.windowButtonsHidden(sidebarHidden: trafficLightsHidden && floatingLightsShift == nil, fullScreen: styleMask.contains(.fullScreen),
                                                          leavingFullScreen: leavingFullScreen)
        // The end of a way into or out of full screen sets them again: AppKit can show them as it puts the title bar
        // back, and hidden as the exit started they stayed over the toolbar in the window (#1177).
        guard TrafficLightLayout.setsWindowButtons(hidden: hide, applied: appliedTrafficLightsHidden,
                                                   fullScreenChanged: fullScreenChanged) else { return }
        appliedTrafficLightsHidden = hide
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        // Hidden buttons rest at alpha 1: AppKit refuses to miniaturize a window whose
        // minimize button has alpha 0 (⌘M and the floating sidebar's yellow button did nothing).
        guard animated, !(hide && buttons.allSatisfy(\.isHidden)) else {
            for b in buttons { b.alphaValue = 1; b.isHidden = hide }
            parkTrafficLights(hide)
            // Already parked, they may still be where AppKit put them back (#1177).
            if fullScreenChanged { positionTrafficLights() }
            return
        }
        if !hide {
            parkTrafficLights(false)
            for b in buttons where b.isHidden { b.alphaValue = 0; b.isHidden = false }
        }
        // Same timing as the sidebar's slide (ShellView.animateSidebar).
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = SidebarMotion.duration
            for b in buttons { b.animator().alphaValue = hide ? 0 : 1 }
        } completionHandler: { [weak self] in
            guard let self, self.appliedTrafficLightsHidden == hide else { return }
            for b in buttons { b.isHidden = hide; b.alphaValue = 1 }
            if hide { self.parkTrafficLights(true) }
        }
    }

    /// Hidden lights also wait outside the window, `parkedShift` left of their spot and spaced as they
    /// were. With the sidebar hidden the toolbar's toggle and ← sit where they were, and on macOS 27.2
    /// a click on ← there did nothing or zoomed the window (GitHub #449; on 26 the toolbar gets it).
    /// Out of the window, hidden buttons can't take a press on any macOS.
    private var trafficLightsParked = false
    private static let parkedShift: CGFloat = 1000

    private func parkTrafficLights(_ parked: Bool) {
        guard parked != trafficLightsParked else { return }
        trafficLightsParked = parked
        positionTrafficLights()
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        positionTrafficLights()
        updateTrafficLights(animated: false)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        positionTrafficLights()
    }

    // MARK: Overlays drawn in the window (#1927)

    /// The overlay panels drawn in this window (InWindowPanel), with CRA_FLAGS=sidebar=window.
    private(set) lazy var inWindowPanels: InWindowPanelRoster = {
        let roster = InWindowPanelRoster(window: self)
        // A Peek is still a window over this one: the overlays opened meanwhile are windows too, so the ⌘T bar opened
        // from it stays over it (#379), and a folder's preview from the sidebar slid out over it isn't under it.
        roster.drawsOverlays = { [weak self] in (self?.windowController as? MainWindowController)?.peekOver != true }
        // The window's own edges: a resize under the open ⌘T bar leaves it open, as in Arc (#2747).
        roster.startsResize = { [unowned self] in WindowDragRegion.resizes(at: $0.locationInWindow, in: self) }
        roster.isPage = { NSStringFromClass(type(of: $0)) == "RenderWidgetHostViewCocoa" }
        return roster
    }()

    /// With the sidebar in the window, an overlay panel added here is drawn in the window instead, as Arc's are.
    override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
        guard FloatingSidebarController.inWindow, inWindowPanels.add(childWin) else {
            (childWin as? InWindowPanel)?.leaveWindow()
            return super.addChildWindow(childWin, ordered: place)
        }
    }

    override func removeChildWindow(_ childWin: NSWindow) {
        guard inWindowPanels.remove(childWin) else { return super.removeChildWindow(childWin) }
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        // The command bar and a folder's preview keep the keys first (#1927), then the find bar (#2137).
        inWindowPanels.makeFirstResponder(responder) { makeFirstResponderKeepingFindBar($0) }
    }

    override func becomeKey() {
        super.becomeKey()
        inWindowPanels.syncKeys()
    }

    override func resignKey() {
        super.resignKey()
        inWindowPanels.syncKeys()
    }

    /// Also from the shell's layout while the sidebar is on the right, where the lights go with it.
    func positionTrafficLights() {
        // Full screen is the system's to place, except lights still out of the window (#449).
        let fullScreen = styleMask.contains(.fullScreen)
        // The system's spacing between the buttons stays (20 pt on macOS 15, 23 on 26, #445).
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        // In the sidebar's top row, wherever the sidebar docks (#464). Parked lights wait left of the
        // window whatever the side (#449: 1000 pt left of a right-hand sidebar's would still be inside),
        // and full screen's come back to the system's left-hand spot.
        // The docked Library fade can hide buttons while their row is still inside the
        // window. Park those buttons as well so AppKit cannot intercept a click (#449).
        let library = libraryRail
        let parked = fullScreen || leavingFullScreen
            ? trafficLightsParked
            : library.map { $0.opacity == 0 } ?? trafficLightsParked
        // While ⌘S slides the docked sidebar they ride in its top row (#2022).
        let shell = contentView as? ShellView
        let offset = parked || fullScreen ? 0
            : Double(library?.offset ?? ((shell?.trafficLightsOffset ?? 0) + (shell?.trafficLightsSlideShift ?? 0)))
        let shift = fullScreen || parked || library != nil ? .zero : (floatingLightsShift ?? .zero)
        // The Library rail aligns with its search field. During a swipe the outgoing Space
        // row keeps its own position until the Library takes over the native buttons.
        let inLibrary = !fullScreen && !parked && (library.map { !$0.showsSpaceRow }
            ?? ((windowController as? MainWindowController)?.sidebarUI.libraryPage != nil))
        let leading = inLibrary ? 16 : TrafficLightLayout.leading
        let center = inLibrary ? LibraryMetrics.searchCenterY : CraMetrics.titleRowCenter
        var moved = false
        let xs = TrafficLightLayout.originsX(system: buttons.map { Double($0.frame.minX) }, leading: leading + offset)
        for (b, x) in zip(buttons, xs) {
            guard let sv = b.superview else { continue }
            if fullScreen, trafficLightsParked || b.frame.minX > -Self.parkedShift / 2 { continue }
            let x = CGFloat(x) + shift.width - (parked ? Self.parkedShift : 0)
            let y = sv.bounds.height - center - b.frame.height / 2 - shift.height
            let target = NSPoint(x: x, y: y)
            if abs(b.frame.origin.x - target.x) > 0.5 || abs(b.frame.origin.y - target.y) > 0.5 {
                b.setFrameOrigin(target)
                moved = true
            }
        }
        // The hover goes with them once they stop (refitLightsHoverOnceStill).
        if moved { refitLightsHoverOnceStill() }
    }
}

/// A sidebar swipe's ticks (performSwipeHaptic: page detents and the new-space ring, none with Settings' "Haptic feedback
/// when switching spaces" off, #1392). It counts for scenarios, as `SidebarReorderTick` does (#942).
@MainActor
enum SidebarSwipeTick {
    static var count = 0
    /// Those asked for after the fingers lifted, which a Force Touch trackpad can't play (#1392).
    static var lifted = 0
}

extension NSWindow {
    /// AppKit's key window that says it isn't key is told so before a key or a click goes on to it (KeyWindowMismatch, #2585).
    func tellKeyIfMismatched(before event: NSEvent) {
        guard [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
              KeyWindowMismatch.tellsWindow(appActive: NSApp.isActive, isAppsKeyWindow: NSApp.keyWindow === self, saysItIsKey: isKeyWindow)
        else { return }
        CraLog.note("key window said it wasn't key: told before a \(event.type == .keyDown ? "key" : "click")")
        becomeKey()
    }
}
