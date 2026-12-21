import AppKit

@main
enum SidebarCreationMenuTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let mark = CAShapeLayer()
        mark.bounds = CGRect(origin: .zero, size: SidebarPlusMark.size)
        mark.path = SidebarPlusMark.path
        mark.lineWidth = SidebarPlusMark.lineWidth
        mark.lineCap = .round
        let inked = SidebarPlusMark.path.copy(strokingWithWidth: SidebarPlusMark.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10).boundingBox
        expect(inked.size == CGSize(width: 14, height: 14), "Arc's visible plus occupies 14 by 14 points")
        expect(abs(inked.midX - 7) < 0.001 && abs(inked.midY - 7) < 0.001, "the plus turns about its own centre")
        SidebarPlusMark.turn(mark, open: true, animated: true)
        let turn = mark.animation(forKey: "turn") as? CASpringAnimation
        // The layer's y runs up: a clockwise turn is a negative angle (#944: Cra turned it the other way).
        expect(abs(mark.transform.m12 - sin(-.pi / 4)) < 0.0001 && abs(mark.transform.m11 - cos(.pi / 4)) < 0.0001,
               "an open menu leaves the plus turned 45° clockwise into an ×, as Arc turns it")
        expect(turn.map { abs($0.stiffness - pow(2 * .pi / 0.2, 2)) < 0.01 && abs($0.damping - 4 * .pi * 0.5 / 0.2) < 0.01
                          && ($0.toValue as? CGFloat) == -.pi / 4 } == true, "the plus springs open, clockwise")
        SidebarPlusMark.turn(mark, open: false, animated: false)
        expect(mark.transform.m12 == 0 && mark.animation(forKey: "turn") == nil, "closing without animation puts the plus straight back")
        // The space header's chevron (#944) turns about its own centre: AppKit's frameCenterRotation moved the view's
        // frame through the turn, so the chevron swung about another point on its way.
        let chevron = ChevronTurnView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        chevron.layout()
        guard let turn = chevron.layer?.sublayers?.first else { return expect(false, "the chevron draws in a layer of its own") }
        expect(turn.anchorPoint == CGPoint(x: 0.5, y: 0.5) && turn.position == CGPoint(x: 10, y: 10), "the chevron's layer turns about the box's centre")
        chevron.turn(to: .pi / 2, duration: 0.12)
        let spin = turn.animation(forKey: "turn") as? CABasicAnimation
        expect(spin?.keyPath == "transform.rotation.z" && (spin?.toValue as? CGFloat) == .pi / 2 && spin?.duration == 0.12,
               "collapsing turns it a quarter in 0.12 s")
        expect(abs(turn.frame.midX - 10) < 0.001 && abs(turn.frame.midY - 10) < 0.001 && chevron.frame.origin == .zero,
               "turned, its centre and the view's frame stay where they were")
        chevron.turn(to: 0, duration: nil)
        expect(turn.animation(forKey: "turn") == nil && chevron.angle == 0, "without a window it points down again at once")
        // Sample inside each badge, away from the card, brush or split frame it decorates.
        let badges: [(SidebarCreationSymbol, Int, Int)] = [(.space, 13, 14), (.boost, 6, 5), (.split, 17, 12)]
        for (symbol, x, y) in badges {
            let image = symbol.image()
            let bitmap = image?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
            let ink = bitmap.flatMap { $0.colorAt(x: x * $0.pixelsWide / 24, y: y * $0.pixelsHigh / 24) }
            expect(image?.isTemplate == true && (ink?.alphaComponent ?? 0) > 0.4,
                   "\(symbol) draws its badge in the tintable menu icon")
        }
        let entries: [(String, SidebarCreationSymbol, String, Bool)] = [
            ("New Space", .space, "", true),
            ("New Folder", .folder, "", true),
            ("New Easel", .easel, "⌃⇧E", true),
            ("New Boost", .boost, "", false),
            ("New Split", .split, "⌃⇧=", false),
            ("New Tab", .tab, "⌘T", true),
        ]
        var actions: [Int] = []
        let items = entries.enumerated().map { index, entry in
            SidebarCreationMenuItem(title: entry.0, symbol: entry.1, shortcut: entry.2, enabled: entry.3) { actions.append(index) }
        }
        var picks: [Int?] = []
        let menu = SidebarCreationMenuView(items: items) { picks.append($0) }
        expect(menu.selected == 5, "Arc opens the menu with New Tab picked")
        expect(menu.handleKey(key(36)) && picks == [5], "Return on a fresh menu makes a new tab")
        for _ in 0..<4 { _ = menu.handleKey(key(125)) }
        _ = menu.handleKey(key(36))
        expect(picks == [5, 5], "Down skips disabled Boost and Split rows")
        _ = menu.handleKey(key(125))
        _ = menu.handleKey(key(36))
        expect(picks.last == 0, "Down wraps from the last row to the first")
        _ = menu.handleKey(key(126))
        _ = menu.handleKey(key(36))
        expect(picks.last == 5, "Up wraps from the first row to the last")
        _ = menu.handleKey(key(53))
        expect(picks.count == 5 && picks[4] == nil, "Escape dismisses without choosing a row")
        expect(SidebarCreationMenuView.shortcutText("⌃⇧=") == "⌃+" && SidebarCreationMenuView.shortcutText("⌃⇧E") == "⌃⇧E",
               "Arc shows Add Split View's ⌃⇧= as ⌃+")
        expect(!menu.handleKey(key(0, characters: "a")), "unhandled keys can reach the browser's shortcuts")
        let buttons = menu.subviews.compactMap { $0 as? NSButton }
        buttons[2].performClick(nil)
        expect(picks.last == 2, "accessibility buttons select their own action")
        let pickCount = picks.count
        buttons[3].performClick(nil)
        expect(picks.count == pickCount, "disabled accessibility buttons cannot invoke an action")

        let parent = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.contentView = menu
        let point = menu.convert(NSPoint(x: 80, y: 165), to: nil)
        menu.mouseDown(with: mouse(.leftMouseDown, point: point, window: parent))
        menu.mouseUp(with: mouse(.leftMouseUp, point: point, window: parent))
        expect(picks.count == pickCount, "clicking a disabled row does not pick it")
        let folder = menu.convert(NSPoint(x: 80, y: 68), to: nil)
        menu.mouseDown(with: mouse(.leftMouseDown, point: folder, window: parent))
        menu.mouseUp(with: mouse(.leftMouseUp, point: folder, window: parent))
        expect(picks.last == 1, "a complete click chooses the folder row")

        let anchor = NSView(frame: NSRect(x: 180, y: 12, width: 28, height: 28))
        parent.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        parent.contentView?.addSubview(anchor)
        let controller = SidebarCreationMenuController()
        var openStates: [Bool] = []
        controller.toggle(from: anchor, items: items) { openStates.append($0) }
        expect(parent.childWindows?.count == 1, "the menu belongs to the source browser window")
        let popup = parent.childWindows!.first!
        expect(!(popup is NSPanel) && popup.styleMask == .borderless && popup.animationBehavior == .default,
               "ArcMenu uses a borderless NSWindow with AppKit's default presentation")
        let popupMenu = popup.contentView as! SidebarCreationMenuView
        // #2279: the + is 194 pt into the window, where Arc's 194 pt hang would meet the window's left edge.
        let plusOnScreen = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        expect(popup.frame.minX == parent.frame.minX + SidebarCreationMenuLayout.windowInset,
               "the menu stays 6 pt inside the window, as Arc keeps it")
        expect(popup.frame.minX + popupMenu.arrowX == plusOnScreen.midX - SidebarCreationMenuLayout.tailOffset,
               "the tail still points at the + after the menu moved inside the window")
        expect(controller.debugGeometry == "left=6.0 right=\(String(format: "%.1f", parent.frame.width - 6 - popup.frame.width)) tail=-3.5",
               "the scenarios' readout says where the menu hangs")
        guard let layer = popupMenu.layer,
              let openingScale = layer.animation(forKey: "creationMenuTransform") as? CABasicAnimation,
              let openingFade = layer.animation(forKey: "creationMenuOpacity") as? CABasicAnimation else {
            fatalError("the menu must animate its scale and opacity when it opens")
        }
        expect(openingScale.duration == 0.1 && openingFade.duration == 0.05,
               "Arc opens with a 100 ms scale and a 50 ms fade")
        let small = (openingScale.fromValue as! NSValue).caTransform3DValue
        expect(abs(small.m11 - 0.95) < 0.00001 && abs(small.m22 - 0.95) < 0.00001,
               "the menu grows from 95 percent of its resting size")
        let tip = CGPoint(x: popupMenu.arrowX, y: popupMenu.bounds.maxY)
        popup.displayIfNeeded()
        let parentLayer = layer.superlayer!
        let restingTip = layer.convert(popupMenu.convertToLayer(tip), to: parentLayer)
        layer.transform = small
        let openingTip = layer.convert(popupMenu.convertToLayer(tip), to: parentLayer)
        layer.transform = CATransform3DIdentity
        expect(hypot(openingTip.x - restingTip.x, openingTip.y - restingTip.y) < 0.00001,
               "the bottom tail stays fixed in the window when the menu starts opening")
        expect((openingFade.fromValue as? NSNumber)?.doubleValue == 0
               && (openingFade.toValue as? NSNumber)?.doubleValue == 1,
               "the menu fades in rather than showing its first frame fully opaque")
        let folderButton = popupMenu.subviews[1] as! NSButton
        NSApp.sendAction(folderButton.action!, to: folderButton.target, from: folderButton)
        expect(actions == [1] && popup.ignoresMouseEvents,
               "choosing an action disables pointer input while the menu fades away")
        let closingScale = layer.animation(forKey: "creationMenuTransform") as! CABasicAnimation
        let closingFade = layer.animation(forKey: "creationMenuOpacity") as! CABasicAnimation
        expect(closingScale.duration == 0.07 && closingFade.duration == 0.07
               && (closingFade.toValue as? NSNumber)?.doubleValue == 0,
               "Arc closes with a 70 ms shrink and fade")
        let closingTip = layer.convert(popupMenu.convertToLayer(tip), to: parentLayer)
        expect(hypot(closingTip.x - restingTip.x, closingTip.y - restingTip.y) < 0.00001,
               "the menu shrinks back to the same bottom tail on dismissal")
        closingFade.delegate?.animationDidStop?(closingFade, finished: true)
        expect(parent.childWindows?.isEmpty != false && !popup.isVisible,
               "the animation's completion detaches and hides the old menu")
        expect(openStates == [true, false], "choosing resets the plus button's open state")
        controller.toggle(from: anchor, items: items) { openStates.append($0) }
        let toggledPopup = parent.childWindows!.first!
        controller.toggle(from: anchor, items: items) { openStates.append($0) }
        let toggleFade = toggledPopup.contentView!.layer!.animation(forKey: "creationMenuOpacity")!
        toggleFade.delegate?.animationDidStop?(toggleFade, finished: true)
        expect(parent.childWindows?.isEmpty != false && openStates.suffix(2) == [true, false], "the plus button toggles the menu closed")
        controller.toggle(from: anchor, items: items) { openStates.append($0) }
        let fadingPopup = parent.childWindows!.first!
        controller.close()
        let oldFade = fadingPopup.contentView!.layer!.animation(forKey: "creationMenuOpacity")!
        controller.toggle(from: anchor, items: items) { openStates.append($0) }
        let reopenedPopup = parent.childWindows!.first { $0 !== fadingPopup }!
        oldFade.delegate?.animationDidStop?(oldFade, finished: true)
        expect(!reopenedPopup.ignoresMouseEvents && parent.childWindows?.contains(reopenedPopup) == true && openStates.last == true,
               "finishing an old dismissal cannot close a newly reopened menu")
        controller.close(animated: false)
        expect(controller.debugGeometry == "closed", "no readout without an open menu")
        controller.toggle(from: anchor, items: items) { openStates.append($0) }
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: parent)
        expect(parent.childWindows?.isEmpty != false && openStates.last == false, "moving the parent dismisses its menu")
        controller.close()

        if let path = ProcessInfo.processInfo.environment["CRA_CREATION_MENU_SNAPSHOT"] {
            let preview = SidebarCreationMenuView(items: items) { _ in }
            parent.setContentSize(preview.frame.size)
            parent.contentView = preview
            preview.layoutSubtreeIfNeeded()
            let bitmap = preview.bitmapImageRepForCachingDisplay(in: preview.bounds)!
            preview.cacheDisplay(in: preview.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
        parent.close()
        print("Sidebar creation menu: \(checks) checks passed")
    }

    private static func key(_ code: UInt16, characters: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private static func mouse(_ type: NSEvent.EventType, point: NSPoint, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() { fatalError(message) }
    }
}
