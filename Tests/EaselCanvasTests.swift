import AppKit

@main
enum EaselCanvasTests {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let item = Easel.Item(kind: .text("Move this text", size: 18), frame: .init(x: 150, y: 200, width: 240, height: 26))
        let sheet = EaselSheetView(document: Easel(items: [item]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == item.id.uuidString }!
        let title = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0 !== field }!
        let pill = sheet.subviews.compactMap { $0 as? EaselSizePill }.first!
        var changes: [Easel] = []
        sheet.onChange = { changes.append($0) }

        func mouse(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) -> NSEvent {
            makeMouse(type, point, clicks: clicks)
        }
        func makeMouse(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(point, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 0)!
        }
        func click(_ point: NSPoint, clicks: Int = 1) {
            let hit = sheet.hitTest(sheet.convert(point, to: sheet.superview))!
            hit.mouseDown(with: mouse(.leftMouseDown, point, clicks: clicks))
            hit.mouseUp(with: mouse(.leftMouseUp, point, clicks: clicks))
        }
        let point = NSPoint(x: 180, y: 210)
        precondition(sheet.hitTest(sheet.convert(point, to: sheet.superview)) === sheet, "unselected text clicks reach the canvas")
        click(point)
        precondition(window.firstResponder === sheet && field.currentEditor() == nil, "one click selects the block without editing")
        precondition(!pill.isHidden, "selecting text shows its size controls")
        let pillOrigin = pill.frame.origin
        let hit = sheet.hitTest(sheet.convert(point, to: sheet.superview))!
        hit.mouseDown(with: mouse(.leftMouseDown, point))
        hit.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 220, y: 240)))
        hit.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 220, y: 240)))
        precondition(sheet.document.items[0].frame.x == 190 && sheet.document.items[0].frame.y == 230, "dragging text moves the block")
        precondition(field.frame.origin == NSPoint(x: 190, y: 230), "the text view follows the model")
        precondition(pill.frame.origin == NSPoint(x: pillOrigin.x + 40, y: pillOrigin.y + 30), "size controls follow the moved text")
        precondition(changes.last == sheet.document, "the moved document is saved")

        click(NSPoint(x: 220, y: 240), clicks: 2)
        guard let editor = field.currentEditor() as? NSTextView else { fatalError("double click must start editing") }
        precondition(window.firstResponder === editor, "editing keeps normal text input")
        precondition(sheet.hitTest(sheet.convert(NSPoint(x: 220, y: 240), to: sheet.superview)) !== sheet, "editing text keeps its mouse events")
        editor.string = "Edited text"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        precondition(sheet.document.items[0].kind == .text("Edited text", size: 18), "text edits update the document")
        precondition(sheet.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))), "Escape finishes editing")
        precondition(window.firstResponder === sheet && field.currentEditor() == nil, "Escape returns focus to the canvas")
        click(NSPoint(x: 220, y: 240), clicks: 2)
        let secondEditor = field.currentEditor() as! NSTextView
        secondEditor.deleteBackward(nil)
        precondition(sheet.document.items.count == 1 && field.superview === sheet, "deleting characters while editing keeps the block")
        precondition(!sheet.control(field, textView: secondEditor, doCommandBy: #selector(NSResponder.moveLeft(_:))), "ordinary editing commands stay with the text editor")
        precondition(sheet.control(field, textView: secondEditor, doCommandBy: #selector(NSResponder.insertNewline(_:))), "Return is the text box's")
        precondition(window.firstResponder === secondEditor && secondEditor.string.hasSuffix("\n"), "Return starts a new line and typing goes on (#580)")
        precondition(sheet.control(field, textView: secondEditor, doCommandBy: #selector(NSResponder.cancelOperation(_:))), "Escape finishes editing")
        precondition(window.firstResponder === sheet, "Escape returns focus to the canvas")
        click(NSPoint(x: 600, y: 400))
        precondition(pill.isHidden, "clicking empty canvas clears the text selection")
        click(NSPoint(x: 220, y: 240))
        precondition(!pill.isHidden && field.currentEditor() == nil, "an edited block can be selected again")
        let delete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 2,
                                      windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                      isARepeat: false, keyCode: 51)!
        sheet.keyDown(with: delete)
        precondition(sheet.document.items.isEmpty && field.superview == nil, "Delete removes the selected text block")
        precondition(changes.last?.items.isEmpty == true && pill.isHidden, "deleting persists the document and hides size controls")
        precondition(sheet.hitTest(sheet.convert(NSPoint(x: title.frame.midX, y: title.frame.midY), to: sheet.superview)) === title, "the title remains directly editable")
        for code: UInt16 in [51, 117] {
            sheet.tool = .text
            var toolFinished = false
            sheet.onToolDone = { sheet.tool = .pointer; toolFinished = true }
            click(NSPoint(x: 180, y: 300))
            precondition(toolFinished && sheet.document.items.count == 1, "the text tool creates one block and returns to selection")
            let created = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == sheet.document.items[0].id.uuidString }!
            guard let createdEditor = created.currentEditor() as? NSTextView else { fatalError("new text starts editing immediately") }
            precondition(sheet.control(created, textView: createdEditor, doCommandBy: #selector(NSResponder.cancelOperation(_:))), "new text exits editing with Escape")
            sheet.duplicateSelected()
            precondition(sheet.document.items.count == 2, "selected text can be duplicated")
            let forwardDelete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 3,
                                                 windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                                 isARepeat: false, keyCode: code)!
            sheet.keyDown(with: forwardDelete)
            precondition(sheet.document.items.count == 1, "either Delete key removes the selected duplicate only")
            click(NSPoint(x: 180, y: 300))
            sheet.keyDown(with: forwardDelete)
            precondition(sheet.document.items.isEmpty, "newly created text can also be selected and deleted")
        }
        sheet.tool = .rectangle
        sheet.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: 400, y: 400)))
        sheet.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 450, y: 430)))
        sheet.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 450, y: 430)))
        precondition(sheet.document.items.count == 1 && sheet.document.items[0].kind == .rectangle, "other canvas tools still draw normally")
        sheet.tool = .pointer
        objectsAndHistory(sheet, window) { makeMouse($0, $1, clicks: $2) }
        drawingAndMenus(window)
        longText()
        severalItems()
        resizeLikeArc()
        untitledTitle()
        hoverLikeArc()
        doubleClickStartsText()
        sizePillLikeArc()
        endlessCanvas()
        pinchStaysCentred()
        captureEditor()
        captureText()
        captureShapeHover()
        captureShapeOutline()
        captureColorPickerStaysInCard()
        captureEditorGlides()
        reopenCaptureEditor()
        makeSpace()
        imageEncoding()
        addedPictures()
        window.close()
        print("Easel canvas: selection, movement, editing and deletion passed")
    }

    // promise: #580 #2308
    /// "It should be an endless canvas to put ideas on board, but it isn't" (#580). The canvas was the
    /// window's width and 2436 pt tall: an item further down or to the left was off it. Now the canvas
    /// holds every item with a view's room below and right of it, grows as you scroll down or right without
    /// moving what is in view, keeps the title over the home sheet, and zooms (View ▸ Zoom, a pinch). Like
    /// Arc's page it starts at the title and the page's left edge (#2308), and zoomed out sits in the middle.
    @MainActor
    static func endlessCanvas() {
        let low = Easel.Item(kind: .rectangle, frame: .init(x: 200, y: 3000, width: 100, height: 100))
        let left = Easel.Item(kind: .ellipse, frame: .init(x: -400, y: 100, width: 100, height: 100))
        let canvas = EaselCanvasView(document: Easel(items: [low, left]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        canvas.layoutSubtreeIfNeeded()
        defer { window.close() }
        let sheet = canvas.sheetView
        guard let scroll = sheet.enclosingScrollView else { fatalError("the canvas scrolls") }
        let clip = scroll.contentView
        func contains(_ outer: NSRect, _ f: Easel.Rect) -> Bool { outer.contains(NSRect(x: f.x, y: f.y, width: f.width, height: f.height)) }
        precondition(contains(sheet.bounds, low.frame), "an item below Arc's 2436 pt is on the canvas: \(sheet.bounds)")
        precondition(contains(sheet.bounds, left.frame), "an item left of the home sheet is on the canvas: \(sheet.bounds)")
        precondition(sheet.bounds.maxY >= 3100 + 700 && sheet.bounds.minX == -400 && sheet.bounds.minY == 0,
                     "a view's room below the furthest items, nothing above the title or past an older item on the left (#2308): \(sheet.bounds)")
        precondition(sheet.visibleRect.minX == 0 && sheet.visibleRect.minY == 0, "it opens on the home sheet's top left: \(sheet.visibleRect)")
        let title = sheet.subviews.compactMap { $0 as? NSTextField }.first!
        precondition(abs(title.frame.midX - 450) < 1, "the title stays centred over the home sheet: \(title.frame)")

        // Scrolled to the bottom right end of the canvas, there is more past it, and the view stays put.
        clip.scroll(to: NSPoint(x: sheet.frame.width - clip.bounds.width, y: sheet.frame.height - clip.bounds.height))
        scroll.reflectScrolledClipView(clip)
        let atEnd = sheet.visibleRect
        precondition(sheet.bounds.maxX >= atEnd.maxX + 900 && sheet.bounds.maxY >= atEnd.maxY + 700, "scrolling to the end grows the canvas: \(sheet.bounds) \(atEnd)")
        // Up and to the left it ends at the title and the page's edge (#2308, as Arc's page), and settling there
        // doesn't move the canvas under the view.
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        let atStart = sheet.visibleRect
        precondition(sheet.bounds.minX == atStart.minX && sheet.bounds.minY == 0 && atStart.minY == 0,
                     "scrolled to the start, the canvas doesn't grow up or left: \(sheet.bounds) \(atStart)")
        let anchor = sheet.convert(NSPoint(x: atStart.midX, y: atStart.midY), to: nil)
        canvas.settle()
        let after = sheet.convert(anchor, from: nil)
        precondition(abs(after.x - atStart.midX) < 1 && abs(after.y - atStart.midY) < 1, "the canvas under the view doesn't move when it grows or shrinks")
        precondition(contains(sheet.bounds, low.frame) && contains(sheet.bounds, left.frame), "settling keeps every item on the canvas")

        // An item dragged far up and left stops at the title; one an older easel put left of the page goes no further.
        func event(_ type: NSEvent.EventType, _ q: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(q, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        let from = NSPoint(x: left.frame.x + 50, y: left.frame.y + 50), to = NSPoint(x: left.frame.x - 950, y: left.frame.y - 750)
        sheet.mouseDown(with: event(.leftMouseDown, from))
        sheet.mouseDragged(with: event(.leftMouseDragged, to))
        sheet.mouseUp(with: event(.leftMouseUp, to))
        let moved = sheet.document.items.first { $0.id == left.id }!.frame
        precondition(moved.x == left.frame.x && moved.y == 0, "held at the title, no further left than it was: \(moved)")
        precondition(sheet.bounds.minY == 0 && sheet.visibleRect.minY == 0, "the drag made no room above the title: \(sheet.bounds) \(sheet.visibleRect)")

        // View ▸ Zoom In and Out (and a pinch) magnify the canvas, within Easel.zoomRange.
        precondition(scroll.allowsMagnification && scroll.minMagnification == 0.1 && scroll.maxMagnification == 4, "the canvas zooms with a pinch")
        clip.scroll(to: NSPoint(x: 300, y: 900))
        scroll.reflectScrolledClipView(clip)
        let middle = NSPoint(x: sheet.visibleRect.midX, y: sheet.visibleRect.midY)
        canvas.zoomLevel = 2
        precondition(abs(scroll.magnification - Easel.magnification(zoomLevel: 2)) < 0.001, "Zoom In magnifies the canvas: \(scroll.magnification)")
        precondition(abs(sheet.visibleRect.midX - middle.x) < 2 && abs(sheet.visibleRect.midY - middle.y) < 2,
                     "zooming keeps the middle of the view where it was: \(middle) → \(sheet.visibleRect)")
        precondition(abs(canvas.zoomLevel - 2) < 0.001, "the zoom level reads back for View ▸ Zoom")
        // Zoomed out from the title, the view stops at the canvas's edge as a scroll does: the title stays at the top
        // (#2308), where keeping the view's middle would show empty space above it that a scroll then snaps away.
        canvas.zoomLevel = 0
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        canvas.zoomLevel = -1
        precondition(sheet.visibleRect.minY == 0 && sheet.bounds.minX <= sheet.visibleRect.minX,
                     "⌘− from the title keeps it at the top: \(sheet.visibleRect) in \(sheet.bounds)")
        canvas.zoomLevel = -6
        precondition(abs(scroll.magnification - Easel.magnification(zoomLevel: -6)) < 0.001, "Zoom Out shrinks the canvas: \(scroll.magnification)")
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        canvas.settle()
        precondition(sheet.visibleRect.width > 1300 && sheet.bounds.minX == (450 - sheet.visibleRect.width / 2).rounded(.down),
                     "zoomed out, the canvas ends as far left of the page as centres it (#2308): \(sheet.bounds) \(sheet.visibleRect)")
        canvas.zoomLevel = 0
        precondition(scroll.magnification == 1, "Actual Size goes back to 1×")
        print("Easel canvas: endless down and to the right, from the title, zooms (#580, #2308)")
    }

    // promise: #2307
    /// A trackpad pinch out keeps the title in the middle of the view, as ⌘− does and as Arc does. The
    /// pinch is AppKit's own, from gesture events, with the pointer near the left edge.
    @MainActor
    static func pinchStaysCentred() {
        let canvas = EaselCanvasView(document: Easel(items: []))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        canvas.layoutSubtreeIfNeeded()
        defer { window.close() }
        let sheet = canvas.sheetView
        guard let scroll = sheet.enclosingScrollView else { fatalError("the canvas scrolls") }
        let title = sheet.subviews.compactMap { $0 as? NSTextField }.first!
        var ended = false
        let watch = NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: nil) { _ in ended = true }
        defer { NotificationCenter.default.removeObserver(watch) }
        /// A gesture event of the zoom kind (110 = 8): 113 is the step, 132 the phase (1 began, 2 changed, 4 ended).
        /// AppKit zooms round the mouse, so the window (never shown) is put where the mouse is at `x` in it.
        func pinch(_ step: Double, phase: Int64, x: CGFloat) -> NSEvent {
            let mouse = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: mouse.x - x, y: mouse.y - 350))
            let event = CGEvent(source: nil)!
            event.type = CGEventType(rawValue: 29)!
            event.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)
            event.setDoubleValueField(CGEventField(rawValue: 113)!, value: step)
            event.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
            return NSEvent(cgEvent: event)!
        }
        /// The title's middle from the view's, in points on screen.
        func offCentre() -> CGFloat { (title.frame.midX - sheet.visibleRect.midX) * scroll.magnification }
        func gesture(_ steps: [Double], x: CGFloat) {
            ended = false
            scroll.magnify(with: pinch(0, phase: 1, x: x))
            for step in steps {
                scroll.magnify(with: pinch(step, phase: 2, x: x))
                precondition(abs(offCentre()) < 1, "during the pinch the title stays in the middle: \(offCentre()) pt off at \(scroll.magnification)")
            }
            scroll.magnify(with: pinch(0, phase: 4, x: x))
            let limit = Date().addingTimeInterval(5)
            while !ended, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(ended, "the pinch ends")
        }
        precondition(pinch(0, phase: 1, x: 90).type == .magnify, "the event is a pinch")
        precondition(abs(offCentre()) < 1, "it opens centred")
        gesture([-0.1, -0.15, -0.2, -0.2], x: 90)
        precondition(scroll.magnification < 0.6, "the pinch zooms out: \(scroll.magnification)")
        precondition(abs(offCentre()) < 1, "after the pinch the title is in the middle: \(offCentre()) pt off")
        // On out to where AppKit holds back near the smallest zoom, with the pointer at the other side.
        gesture([-0.4, -0.5, -0.5, -0.5], x: 850)
        precondition(scroll.magnification < 0.2, "the pinch goes on out: \(scroll.magnification)")
        precondition(abs(offCentre()) < 1, "and still in the middle: \(offCentre()) pt off")
        // Back in over the sheet it is still centred when it fits the view's width, then zooms at the pointer.
        canvas.zoomLevel = 0
        precondition(abs(offCentre()) < 1, "Actual Size is centred too: \(offCentre())")
        ended = false
        scroll.magnify(with: pinch(0, phase: 1, x: 800))
        let under = sheet.convert(NSPoint(x: 800, y: 350), from: nil).x
        scroll.magnify(with: pinch(0.5, phase: 2, x: 800))
        let now = sheet.convert(NSPoint(x: 800, y: 350), from: nil).x
        precondition(abs(now - under) < 1, "zooming in, the place under the pointer stays there: \(under) → \(now)")
        scroll.magnify(with: pinch(0, phase: 4, x: 800))
        print("Easel canvas: a pinch out keeps the page centred (#2307)")
    }

    // promise: #580
    /// A long text widens its box up to 560 pt, then wraps and grows down; Return adds a line; a box saved
    /// by older Cra as one 240 pt line is fitted to its text when the easel opens (#580: "…hover over" lost "over").
    @MainActor
    static func longText() {
        let long = String(repeating: "Lorem ipsum dolor sit amet, hover over ", count: 4)
        let saved = Easel.Item(kind: .text(long, size: 18), frame: .init(x: 40, y: 60, width: 240, height: 26))
        let sheet = EaselSheetView(document: Easel(items: [saved]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == saved.id.uuidString }!
        var frame = sheet.document.items[0].frame
        precondition(frame.width == 560 && frame.height > 2 * 27, "an older box is fitted to its whole text when the easel opens: \(frame)")
        precondition(field.frame == NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height), "the text field shows the fitted box")
        precondition(field.cell?.wraps == true && field.cell?.isScrollable == false, "the text wraps in its box instead of scrolling out of it")

        precondition(window.makeFirstResponder(field), "the text box takes the keyboard")
        guard let editor = field.currentEditor() as? NSTextView else { fatalError("the text box edits") }
        editor.string = "Short"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        frame = sheet.document.items[0].frame
        precondition(frame.width == 240 && frame.height == 27, "a short text keeps one 240 pt line: \(frame)")
        editor.string = "Lorem ipsum dolor sit amet, consectetur"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        frame = sheet.document.items[0].frame
        precondition(frame.width > 240 && frame.width < 560 && frame.height == 27, "a longer line widens the box on one line: \(frame)")
        let oneLine = frame.height
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        precondition(sheet.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))), "Return is the text box's")
        frame = sheet.document.items[0].frame
        precondition(sheet.document.items[0].kind == .text("Lorem ipsum dolor sit amet, consectetur\n", size: 18), "Return adds a line to the text")
        precondition(frame.height > oneLine + 15, "the box grows down by the new line: \(frame)")
        precondition(field.frame.height == frame.height, "the text field grows with it")
        editor.string = long
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        frame = sheet.document.items[0].frame
        precondition(frame.width == 560 && frame.height > 2 * 27, "past 560 pt the text wraps and the box grows down: \(frame)")
        print("Easel canvas: long text widens, wraps and takes Return (#580)")
    }

    // promise: #680
    /// Arc 1.174.1's handles (22 Nov 2026): a shape resizes from anywhere along an edge, that side only; a text box takes
    /// its width from its left or right edge and wraps at it, stays as tall as its text (its bottom edge moves nothing),
    /// and keeps that width as it's typed in. Before, text didn't resize and shapes only from their corners.
    @MainActor
    static func resizeLikeArc() {
        let shape = Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 150, width: 200, height: 100))
        let note = Easel.Item(kind: .text("Hello there, a note on the easel", size: 18), frame: .init(x: 100, y: 450, width: 240, height: 27))
        let sheet = EaselSheetView(document: Easel(items: [shape, note]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == note.id.uuidString }!
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func click(_ p: NSPoint) { sheet.mouseDown(with: event(.leftMouseDown, p)); sheet.mouseUp(with: event(.leftMouseUp, p)) }
        func drag(_ from: NSPoint, _ to: NSPoint) {
            sheet.mouseDown(with: event(.leftMouseDown, from))
            sheet.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)))
            sheet.mouseDragged(with: event(.leftMouseDragged, to))
            sheet.mouseUp(with: event(.leftMouseUp, to))
        }
        func item(_ id: UUID) -> Easel.Item { sheet.document.items.first { $0.id == id }! }

        // The shape: its right edge near the top (not its middle) widens it; its top edge raises it.
        click(NSPoint(x: 200, y: 200))
        drag(NSPoint(x: 300, y: 165), NSPoint(x: 400, y: 165))
        precondition(item(shape.id).frame == .init(x: 100, y: 150, width: 300, height: 100), "a shape's edge resizes that side: \(item(shape.id).frame)")
        drag(NSPoint(x: 330, y: 150), NSPoint(x: 330, y: 120))
        precondition(item(shape.id).frame == .init(x: 100, y: 120, width: 300, height: 130), "its top edge too: \(item(shape.id).frame)")

        // The text box: wider from its right edge, on one line, as tall as before.
        click(NSPoint(x: 150, y: 460))
        let fitted = item(note.id).frame
        drag(NSPoint(x: fitted.x + fitted.width, y: fitted.y + 4), NSPoint(x: fitted.x + fitted.width + 200, y: fitted.y + 4))
        let wide = item(note.id)
        precondition(wide.fixedWidth == true && wide.frame.x == fitted.x && wide.frame.width == fitted.width + 200 && wide.frame.height == fitted.height,
                     "a text box's right edge sets its width: \(fitted) → \(wide.frame)")
        // Narrower than its line: it wraps and grows down, its height still its text's.
        drag(NSPoint(x: wide.frame.x + wide.frame.width, y: wide.frame.y + 4), NSPoint(x: wide.frame.x + 120, y: wide.frame.y + 4))
        let narrow = item(note.id)
        precondition(narrow.frame.width == 120 && narrow.frame.height > fitted.height * 1.5, "narrowed, the text wraps: \(narrow.frame)")
        // Its bottom edge moves nothing.
        drag(NSPoint(x: narrow.frame.x + 60, y: narrow.frame.y + narrow.frame.height), NSPoint(x: narrow.frame.x + 60, y: narrow.frame.y + narrow.frame.height + 80))
        precondition(item(note.id).frame == narrow.frame, "a text box's bottom edge leaves it as tall as its text: \(item(note.id).frame)")
        // Typing keeps the width the drag set (Easel.textBoxWidth): the box grows down, not across.
        field.stringValue = "Hello there, a note on the easel, now a good deal longer than before"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        precondition(item(note.id).frame.width == 120 && item(note.id).frame.height > narrow.frame.height, "typing keeps the width: \(item(note.id).frame)")
        // Undo goes back through the drags; the first one takes the box back to fitting its text.
        sheet.undo(nil); sheet.undo(nil); sheet.undo(nil)
        precondition(item(note.id).fixedWidth == nil && item(note.id).frame.width == fitted.width, "Undo takes the width back: \(item(note.id))")
        print("Easel canvas: shapes resize from their edges, text boxes take a dragged width and keep it (#680)")
    }

    /// An Easel without a name (an X DM, 22 Dec 2026): "Untitled Easel" is a see-through version of the canvas's ink, in a window of
    /// the other appearance too (it was the system's placeholder black on the dark canvas), with the caret in front of its
    /// U (it was in the middle of the words). Typing centres the name; clearing it brings the words back.
    @MainActor
    static func untitledTitle() {
        for dark in [true, false] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let empty = Easel.Item(kind: .text("", size: 18), frame: .init(x: 100, y: 450, width: 240, height: 27))
            let sheet = EaselSheetView(document: Easel(items: [empty]))
            let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
            let grey = MidGrey(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
            window.contentView = grey
            sheet.frame = grey.bounds
            grey.addSubview(sheet)
            sheet.layoutSubtreeIfNeeded()
            defer { window.close() }
            let fields = sheet.subviews.compactMap { $0 as? NSTextField }
            let title = fields.first { $0.identifier == nil }!, note = fields.first { $0.identifier != nil }!

            /// Where the ink in `area` starts and ends, and how far it takes a mid grey toward white (1) or black (-1).
            func drawn(_ area: NSRect) -> (minX: Double, maxX: Double, level: Double)? {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(area.width), pixelsHigh: Int(area.height), bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                grey.cacheDisplay(in: grey.convert(area, from: sheet), to: rep)
                var from = Int.max, to = -1, level = 0.0
                for x in 0..<rep.pixelsWide {
                    for y in 0..<rep.pixelsHigh {
                        let ink = (Double(rep.colorAt(x: x, y: y)!.redComponent) - 0.5) * 2
                        guard abs(ink) > 0.08 else { continue }
                        (from, to) = (min(from, x), max(to, x))
                        if abs(ink) > abs(level) { level = ink }
                    }
                }
                return to < 0 ? nil : (area.minX + Double(from), area.minX + Double(to), level)
            }
            let band = NSRect(x: 40, y: 70, width: 760, height: 60)
            func caret() -> Double {
                let editor = title.currentEditor() as! NSTextView
                let onScreen = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
                return sheet.convert(window.convertFromScreen(onScreen), from: nil).minX
            }
            func isSeeThroughInk(_ level: Double) -> Bool { dark ? (0.2...0.6).contains(level) : (-0.6 ... -0.2).contains(level) }
            func expectUntitled(_ when: String) {
                guard let words = drawn(band) else { fatalError("\(when): the words show") }
                precondition(isSeeThroughInk(words.level), "\(when), dark=\(dark): see-through \(dark ? "white" : "black"), not \(words.level)")
                precondition(abs((words.minX + words.maxX) / 2 - 450) < 5, "\(when): the words are centred: \(words)")
                guard title.currentEditor() != nil else { return }
                precondition(caret() <= words.minX + 1 && words.minX - caret() < 6, "\(when): the caret is in front of the U: \(caret()) and \(words.minX)")
            }

            expectUntitled("new")
            precondition(sheet.document.title == "Untitled Easel", "the sidebar and Library still have a name for it")
            let hint = drawn(note.frame)
            precondition(hint.map { isSeeThroughInk($0.level) } == true, "an empty text box's words too: \(String(describing: hint))")
            // The whole title box still takes the click, left of the words too.
            for x in [title.frame.midX, 60, 780] {
                precondition(sheet.hitTest(sheet.convert(NSPoint(x: x, y: 100), to: sheet.superview)) === title, "a click at \(x) reaches the title")
            }
            window.makeFirstResponder(title)
            expectUntitled("clicked")
            let pill = sheet.subviews.compactMap { $0 as? EaselSizePill }.first!
            let pillAt = pill.frame

            var editor = title.currentEditor() as! NSTextView
            func type(_ s: String) { editor.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            // An input method's unfinished letters stay unfinished while the name moves to the middle.
            editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            precondition(title.currentEditor() === editor && editor.hasMarkedText(), "typing through an input method goes on")
            type("日")
            precondition(sheet.document.title == "日", "and gives one name: \(sheet.document.title)")
            editor.selectAll(nil); type("P"); type("lan")
            precondition(title.currentEditor() === editor && sheet.document.title == "Plan", "typing goes on past the first letter")
            let name = drawn(band)!
            precondition(abs((name.minX + name.maxX) / 2 - 450) < 5 && abs(name.level) > 0.85, "a name is centred, in full ink: \(name)")
            precondition(abs(caret() - name.maxX) < 6, "the caret after it: \(caret())")
            precondition(pill.frame == pillAt, "the Aa pill stays put")
            editor.selectAll(nil); editor.deleteBackward(nil)
            expectUntitled("cleared")
            precondition(sheet.document.title == "Untitled Easel", "cleared: no name")
            pill.onStyle(); pill.onStep(4)
            expectUntitled("in another font and size")
            window.makeFirstResponder(sheet)
            expectUntitled("left empty")
            let whole = drawn(band)!
            window.makeFirstResponder(title)
            editor = title.currentEditor() as! NSTextView
            type("Trip")
            window.makeFirstResponder(sheet)
            let kept = drawn(band)!
            precondition(abs((kept.minX + kept.maxX) / 2 - 450) < 5, "a name stays centred when typing ends: \(kept)")
            // A name longer than its box stays on its line, the caret in view at its end.
            window.makeFirstResponder(title)
            editor = title.currentEditor() as! NSTextView
            editor.selectAll(nil); type(String(repeating: "A long name for a trip ", count: 6))
            // AppKit draws the caret in the field editor's clip view, which is a few points wider than the title field
            // (20…880 here), by an amount that depends on the font. So measure that view: 883.5 is in it on macOS 27.3.
            let scrolled = sheet.convert(editor.visibleRect, from: editor)
            precondition(caret() <= scrolled.maxX && caret() > 700, "a long name scrolls along: \(caret()) in \(scrolled)")
            editor.selectAll(nil); type("Trip")
            window.makeFirstResponder(sheet)
            // A named title clicked again and cleared, as in an easel opened later.
            window.makeFirstResponder(title)
            editor = title.currentEditor() as! NSTextView
            editor.selectAll(nil); editor.deleteBackward(nil)
            expectUntitled("a name cleared later")
            let cleared = drawn(band)!
            precondition(abs((cleared.maxX - cleared.minX) - (whole.maxX - whole.minX)) <= 1, "to its last letter: \(cleared), \(whole)")
            type("Trip")
            window.makeFirstResponder(sheet)
            // Back to the name the last two sessions started from (one step: it was the same), then to before it.
            sheet.undo(nil)
            precondition(title.stringValue == "Trip", "undone to the name")
            sheet.undo(nil)
            expectUntitled("undone")
            sheet.redo(nil)
            let again = drawn(band)!
            precondition(title.stringValue == "Trip" && abs((again.minX + again.maxX) / 2 - 450) < 5, "redone: \(again)")
            NSApp.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
            sheet.undo(nil)
            sheet.appearanceChanged()
            precondition(drawn(band).map { isSeeThroughInk(-$0.level) } == true, "the words follow the appearance")
        }
        NSApp.appearance = nil
        print("Easel canvas: an easel without a name says so in see-through ink, the caret in front of it")
    }

    // promise: #2247
    /// Arc 1.178.2's pointer over an easel's items: a hand over each, picked or not, the resize cursors still on a
    /// picked item's corners and edges; a text box that isn't picked outlined round its text as the pointer passes.
    @MainActor
    static func hoverLikeArc() {
        let shape = Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 150, width: 200, height: 100))
        let note = Easel.Item(kind: .text("Hi", size: 18), frame: .init(x: 100, y: 450, width: 240, height: 27))
        let sheet = EaselSheetView(document: Easel(items: [shape, note]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func move(_ p: NSPoint) { sheet.mouseMoved(with: event(.mouseMoved, p)) }
        func cursor(at p: NSPoint) -> NSCursor? { sheet.cursorAreas().last { $0.rect.contains(p) }?.cursor }

        precondition(cursor(at: NSPoint(x: 600, y: 300)) == .arrow, "empty canvas: the arrow")
        precondition(cursor(at: NSPoint(x: 200, y: 200)) == .openHand, "over a shape: the hand")
        precondition(cursor(at: NSPoint(x: 300, y: 460)) == .openHand, "over a text box, past its text too: the hand")

        // The pointer over the text box: an outline round "Hi", not round the 240 pt box.
        move(NSPoint(x: 110, y: 460))
        let outline = sheet.hoverOutline
        precondition(outline != nil && outline!.x == 100 && outline!.width < 60 && outline!.height == 27, "outlined round its text: \(String(describing: outline))")
        sheet.display()  // draws it
        window.resetCursorRects()  // the window takes the cursor areas
        move(NSPoint(x: 600, y: 300))
        precondition(sheet.hoverOutline == nil, "off it, no outline")
        // Three empty lines under the last word: the outline stops at the word, as Arc's.
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == note.id.uuidString }!
        field.stringValue = "Hi\n\n\n"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        let grown = sheet.document.items.first { $0.id == note.id }!.frame
        precondition(grown.height > 27 * 2, "the box grows down a line at a time: \(grown)")
        move(NSPoint(x: 110, y: 460))
        precondition(sheet.hoverOutline?.height == outline!.height, "empty lines below are left out: \(String(describing: sheet.hoverOutline))")
        move(NSPoint(x: 600, y: 300))
        move(NSPoint(x: 200, y: 200))
        precondition(sheet.hoverOutline == nil, "a shape gets the hand alone")
        move(NSPoint(x: 110, y: 460))
        sheet.mouseExited(with: NSEvent.enterExitEvent(with: .mouseExited, location: sheet.convert(NSPoint(x: 950, y: 460), to: nil), modifierFlags: [],
                                                       timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
        precondition(sheet.hoverOutline == nil, "the pointer leaving the canvas takes the outline")

        // Picked, the text box shows its own outline; the hand stays over its middle, the resize cursors on its edges.
        move(NSPoint(x: 110, y: 460))
        sheet.mouseDown(with: event(.leftMouseDown, NSPoint(x: 110, y: 460)))
        sheet.mouseUp(with: event(.leftMouseUp, NSPoint(x: 110, y: 460)))
        precondition(sheet.hoverOutline == nil, "picked: no hover outline")
        precondition(cursor(at: NSPoint(x: 200, y: 463)) == .openHand, "picked, its middle still the hand")
        precondition(cursor(at: NSPoint(x: 100, y: 463)) == .resizeLeftRight, "its left edge resizes, as Arc and #680")
        precondition(cursor(at: NSPoint(x: 340, y: 463)) == .resizeLeftRight, "its right edge too")

        // Another tool draws: no hand and no outline.
        sheet.tool = .rectangle
        move(NSPoint(x: 200, y: 200))
        precondition(cursor(at: NSPoint(x: 200, y: 200)) == .crosshair && sheet.hoverOutline == nil, "drawing tools keep their cursor")
        sheet.tool = .pointer
        print("Easel canvas: a hand over items and an outline round an unpicked text box's text (#2247)")
    }

    // promise: #2244
    /// Arc 1.178.2: a double-click on an empty spot of an easel starts a text box there, picked and ready to type, with
    /// the Pointer tool still on. One click there only clears the picks; a double-click on an item doesn't add one.
    @MainActor
    static func doubleClickStartsText() {
        let shape = Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 150, width: 200, height: 100))
        let sheet = EaselSheetView(document: Easel(items: [shape]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        var toolDone = false
        sheet.onToolDone = { toolDone = true }
        func press(_ p: NSPoint, clicks: Int, flags: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: flags, timestamp: 1,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 0)!
                // Through the view the window would send it to, as a real click goes.
                let hit = sheet.hitTest(sheet.convert(p, to: sheet.superview))!
                type == .leftMouseDown ? hit.mouseDown(with: e) : hit.mouseUp(with: e)
            }
        }
        func doubleClick(_ p: NSPoint, flags: NSEvent.ModifierFlags = []) { press(p, clicks: 1, flags: flags); press(p, clicks: 2, flags: flags) }

        press(NSPoint(x: 500, y: 400), clicks: 1)
        precondition(sheet.document.items.count == 1, "one click on empty canvas adds nothing")
        doubleClick(NSPoint(x: 500, y: 400))
        precondition(sheet.document.items.count == 2, "a double-click on empty canvas starts a text box")
        let note = sheet.document.items[1]
        precondition(note.kind == .text("", size: 18) && note.frame == Easel.Rect(x: 500, y: 388, width: Easel.textMinWidth, height: 26),
                     "the box starts at the point, as the Text tool's: \(note)")
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == note.id.uuidString }!
        guard let editor = field.currentEditor() as? NSTextView else { fatalError("the new box takes the typing") }
        precondition(window.firstResponder === editor, "ready to type")
        precondition(field.placeholderString == Easel.textPlaceholder, "Arc's words in the empty box")
        precondition(sheet.tool == .pointer && !toolDone, "the Pointer tool stays on")
        precondition(sheet.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))), "Escape finishes typing")

        doubleClick(NSPoint(x: 200, y: 200))
        precondition(sheet.document.items.count == 2, "a double-click on a shape adds no text")
        doubleClick(NSPoint(x: 600, y: 550), flags: .shift)
        precondition(sheet.document.items.count == 2, "⇧ held, a double-click on empty canvas only picks")
        print("Easel canvas: a double-click on empty canvas starts a text box, as in Arc (#2244)")
    }

    // promise: #2243
    /// Arc 1.178.2's Aa pill: 36 × 80 pt with a point toward the box, 14 pt clear of it and centred on a one-line box,
    /// white in Light and black in Dark. Cra's stayed a black 24 × 72 pt bar in both. Its + still makes the text bigger.
    @MainActor
    static func sizePillLikeArc() {
        let before = NSApp.appearance
        defer { NSApp.appearance = before }
        let note = Easel.Item(kind: .text("Hi", size: 18), frame: .init(x: 300, y: 300, width: 240, height: 27))
        let sheet = EaselSheetView(document: Easel(items: [note]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        func press(_ view: NSView, _ p: NSPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
                type == .leftMouseDown ? view.mouseDown(with: e) : view.mouseUp(with: e)
            }
        }
        let pill = sheet.subviews.compactMap { $0 as? EaselSizePill }.first!
        press(sheet, NSPoint(x: 310, y: 310))
        precondition(!pill.isHidden, "a picked text box shows its pill")
        precondition(pill.frame == NSRect(x: 250, y: 273.5, width: 42, height: 80),
                     "Arc's 36 × 80 pt body and 6 pt point, 14 pt clear of the box, centred on it: \(pill.frame)")

        /// The pill's fill, beside its glyphs.
        func fill() -> NSColor {
            let rep = pill.bitmapImageRepForCachingDisplay(in: pill.bounds)!
            pill.cacheDisplay(in: pill.bounds, to: rep)
            let k = CGFloat(rep.pixelsWide) / pill.bounds.width
            return rep.colorAt(x: Int(4 * k), y: Int(40 * k))!.usingColorSpace(.sRGB)!
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        sheet.appearanceChanged()
        precondition(fill().brightnessComponent > 0.97, "white in Light, as Arc's: \(fill())")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        sheet.appearanceChanged()
        precondition(fill().brightnessComponent < 0.03, "black in Dark: \(fill())")

        press(pill, NSPoint(x: 18, y: CGFloat(Easel.SizePill.middle(of: .bigger))))
        precondition(sheet.document.items[0].kind == .text("Hi", size: 22), "+ makes the text bigger: \(sheet.document.items[0].kind)")
        print("Easel canvas: the Aa pill is Arc's size and follows the appearance (#2243)")
    }

    // promise: #1059
    /// Arc's space handle: the pointer at the canvas's left edge shows a line with the selection outline on what it would
    /// move; dragging from there moves what the line crosses and what is below it, picks nothing, and undoes as one step.
    @MainActor
    static func makeSpace() {
        let above = Easel.Item(kind: .rectangle, frame: .init(x: 300, y: 100, width: 100, height: 100))
        let crossed = Easel.Item(kind: .ellipse, frame: .init(x: 300, y: 300, width: 100, height: 100))
        let note = Easel.Item(kind: .text("Below", size: 18), frame: .init(x: 300, y: 500, width: 240, height: 27))
        let sheet = EaselSheetView(document: Easel(items: [above, crossed, note]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        var changes = 0
        sheet.onChange = { _ in changes += 1 }
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == note.id.uuidString }!
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func frame(_ id: UUID) -> Easel.Rect { sheet.document.items.first { $0.id == id }!.frame }

        sheet.mouseMoved(with: event(.mouseMoved, NSPoint(x: 6, y: 350)))
        precondition(sheet.spaceLine == 350, "the pointer at the left edge shows the line at its height")
        sheet.mouseMoved(with: event(.mouseMoved, NSPoint(x: 120, y: 350)))
        precondition(sheet.spaceLine == nil, "away from the edge, no line")

        // Something picked first: the handle's drag picks nothing.
        sheet.mouseDown(with: event(.leftMouseDown, NSPoint(x: 350, y: 150)))
        sheet.mouseUp(with: event(.leftMouseUp, NSPoint(x: 350, y: 150)))
        precondition(sheet.picked == [above.id])
        sheet.mouseMoved(with: event(.mouseMoved, NSPoint(x: 6, y: 350)))
        sheet.mouseDown(with: event(.leftMouseDown, NSPoint(x: 6, y: 350)))
        precondition(sheet.picked.isEmpty, "nothing is picked while the handle moves")
        sheet.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 6, y: 380)))
        sheet.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 6, y: 410)))
        precondition(sheet.spaceDrag?.now == 410 && sheet.spaceLine == nil, "while dragging, the handle follows and the line is gone")
        precondition(frame(above.id) == above.frame, "what is above the line stays")
        precondition(frame(crossed.id).y == 360 && frame(note.id).y == 560, "what the line crosses and what is below move by the drag")
        precondition(field.frame.minY == 560, "a text box's field moves with it")
        sheet.mouseUp(with: event(.leftMouseUp, NSPoint(x: 6, y: 410)))
        precondition(changes == 1 && sheet.spaceDrag == nil, "the drag is saved once")
        sheet.undo(nil)
        precondition(frame(crossed.id).y == 300 && frame(note.id).y == 500, "one undo puts the room back")

        // An ordinary drag elsewhere still moves just the item.
        sheet.mouseDown(with: event(.leftMouseDown, NSPoint(x: 350, y: 150)))
        sheet.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 360, y: 150)))
        sheet.mouseUp(with: event(.leftMouseUp, NSPoint(x: 360, y: 150)))
        precondition(frame(above.id).x == 310 && frame(crossed.id).y == 300, "a drag on an item moves only it")
    }

    // promise: #580
    /// Picking several items as on the rest of the Mac (#580): ⌘- and ⇧-click add and remove, a drag from
    /// empty canvas draws a box that picks what it touches, and the picked items move, snap, colour,
    /// layer, duplicate, copy, paste, delete and undo together. ⌘A picks them all.
    @MainActor
    static func severalItems() {
        let saved = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        } ?? []
        defer { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(saved) }
        let a = Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 150, width: 100, height: 100))
        let b = Easel.Item(kind: .ellipse, frame: .init(x: 300, y: 150, width: 100, height: 100))
        let t = Easel.Item(kind: .text("Note", size: 18), frame: .init(x: 100, y: 450, width: 240, height: 27))
        let sheet = EaselSheetView(document: Easel(items: [a, b, t]))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        sheet.layoutSubtreeIfNeeded()
        defer { window.close() }
        let field = sheet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == t.id.uuidString }!
        func event(_ type: NSEvent.EventType, _ p: NSPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: flags, timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func click(_ p: NSPoint, _ flags: NSEvent.ModifierFlags = []) {
            sheet.mouseDown(with: event(.leftMouseDown, p, flags))
            sheet.mouseUp(with: event(.leftMouseUp, p, flags))
        }
        func drag(_ from: NSPoint, _ to: NSPoint, _ flags: NSEvent.ModifierFlags = [], check: () -> Void = {}) {
            sheet.mouseDown(with: event(.leftMouseDown, from, flags))
            sheet.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), flags))
            sheet.mouseDragged(with: event(.leftMouseDragged, to, flags))
            check()
            sheet.mouseUp(with: event(.leftMouseUp, to, flags))
        }
        func frame(_ id: UUID) -> Easel.Rect { sheet.document.items.first { $0.id == id }!.frame }

        click(NSPoint(x: 150, y: 200))
        precondition(sheet.picked == [a.id], "a click picks one item")
        click(NSPoint(x: 350, y: 200), .command)
        precondition(sheet.picked == [a.id, b.id], "⌘-click adds an item to the picks")
        click(NSPoint(x: 150, y: 200), .shift)
        precondition(sheet.picked == [b.id], "⇧-click takes a picked item out")
        click(NSPoint(x: 150, y: 200), .shift)
        precondition(sheet.picked == [b.id, a.id], "⇧-click adds it back")
        precondition(!sheet.colorPicker.isHidden, "two shapes show the colour picker")
        sheet.setShade(.purple)
        precondition(sheet.document.items[0].shade == .purple && sheet.document.items[1].shade == .purple, "a colour goes to every picked shape")

        // Dragging one of them moves both by the same amount; the text box stays.
        drag(NSPoint(x: 150, y: 200), NSPoint(x: 170, y: 230))
        precondition(frame(a.id) == .init(x: 120, y: 180, width: 100, height: 100) && frame(b.id) == .init(x: 320, y: 180, width: 100, height: 100),
                     "the picked items move together: \(frame(a.id)) \(frame(b.id))")
        precondition(frame(t.id) == t.frame && sheet.picked == [b.id, a.id], "the others stay, and the group stays picked")
        sheet.undo(nil)
        precondition(frame(a.id) == a.frame && frame(b.id) == b.frame, "one Undo puts the whole group back")
        // The group snaps as one box: its left edge 4 pt off the text box's lands on it.
        drag(NSPoint(x: 150, y: 200), NSPoint(x: 154, y: 200))
        precondition(frame(a.id).x == 100 && frame(b.id).x == 300, "the group snaps onto the text box's left edge")

        // A plain click on one of the group, without dragging, picks it alone.
        click(NSPoint(x: 350, y: 200))
        precondition(sheet.picked == [b.id], "a click on one picked item, let go, picks it alone")

        // A drag from empty canvas draws a box; the items it touches are picked as it grows.
        drag(NSPoint(x: 60, y: 120), NSPoint(x: 320, y: 300)) {
            precondition(sheet.band == Easel.Rect(x: 60, y: 120, width: 260, height: 180), "the drag draws the box it spans")
            precondition(sheet.picked == [a.id, b.id], "the box picks every item it touches: \(sheet.picked)")
        }
        precondition(sheet.band == nil && sheet.picked == [a.id, b.id], "letting go keeps the picks and drops the box")
        precondition(frame(a.id) == a.frame, "drawing the box moves nothing")
        // ⌘ held: the box's items flip in the picks from before.
        drag(NSPoint(x: 60, y: 420), NSPoint(x: 160, y: 500), .command)
        precondition(sheet.picked == [a.id, b.id, t.id], "a ⌘-drag box adds what it touches")
        precondition(sheet.colorPicker.isHidden, "a text box among the picks hides the colour picker")
        click(NSPoint(x: 700, y: 600))
        precondition(sheet.picked.isEmpty, "a click on empty canvas picks nothing")
        precondition(window.makeFirstResponder(sheet) && NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: sheet, from: nil),
                     "Select All reaches the canvas")
        precondition(sheet.picked == [a.id, b.id, t.id], "⌘A picks every item")

        // The object menu acts on the whole group.
        click(NSPoint(x: 700, y: 600))
        click(NSPoint(x: 150, y: 200)); click(NSPoint(x: 350, y: 200), .command)
        let menu = sheet.menu(for: event(.rightMouseDown, NSPoint(x: 150, y: 200)))!
        precondition(sheet.picked == [a.id, b.id], "a right click on a picked item keeps the group")
        precondition(menu.items.map(\.title) == ["Bring to Front", "Send to Back", "Delete", "", "Cut", "Copy", "Paste", "", "Duplicate"],
                     "the group's menu: \(menu.items.map(\.title))")
        let front = menu.items.first { $0.title == "Bring to Front" }!
        _ = front.target?.perform(front.action, with: front)
        precondition(sheet.document.items.map(\.id) == [t.id, a.id, b.id], "Bring to Front lifts the group, in its order")

        // Duplicate, copy and paste, and Delete work on every picked item.
        sheet.duplicateSelected()
        precondition(sheet.document.items.count == 5 && sheet.picked.count == 2 && !sheet.picked.contains(a.id), "Duplicate copies each picked item and picks the copies")
        precondition(frame(sheet.picked[0]) == a.frame.offset(by: .init(20, 20)), "each copy sits 20 pt down and right of its original")
        let delete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 2, windowNumber: window.windowNumber,
                                      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 51)!
        sheet.keyDown(with: delete)
        precondition(sheet.document.items.map(\.id) == [t.id, a.id, b.id] && sheet.picked.isEmpty, "Delete removes every picked item")
        click(NSPoint(x: 150, y: 200)); click(NSPoint(x: 150, y: 460), .command)
        precondition(sheet.picked == [a.id, t.id], "a text box can join the picks")
        sheet.copy(nil)
        sheet.paste(nil)
        let pasted = sheet.picked
        precondition(sheet.document.items.count == 5 && pasted.count == 2 && !pasted.contains(a.id), "paste adds every copied item and picks them")
        let pastedText = sheet.document.items.first { pasted.contains($0.id) && $0.kind == t.kind }!
        precondition(sheet.subviews.contains { ($0 as? NSTextField)?.identifier?.rawValue == pastedText.id.uuidString && $0 !== field },
                     "the pasted text box gets its own field")
        sheet.cut(nil)
        precondition(sheet.document.items.count == 3 && sheet.picked.isEmpty, "Cut removes every picked item")
        print("Easel canvas: several items picked, moved, layered, copied and deleted together (#580)")
    }

    @MainActor
    static func reopenCaptureEditor() {
        let image = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = CaptureEditorView(frame: window.contentView!.bounds, image: image)
        var results: [CGImage] = []
        editor.onDone = { results.append($0) }
        func open() {
            window.contentView!.addSubview(editor)
            editor.layoutSubtreeIfNeeded()
            editor.focus()
        }
        open()
        let box = Easel.Item(kind: .rectangle, frame: .init(x: 20, y: 20, width: 100, height: 80))
        editor.sheet.insert(box)
        editor.finish()
        open()
        let sheet = editor.sheet
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(NSPoint(x: 70, y: 60), to: nil), modifierFlags: [],
                               timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        sheet.mouseDown(with: mouse(.leftMouseDown))
        sheet.mouseUp(with: mouse(.leftMouseUp))
        precondition(sheet.picked == [box.id], "the rectangle can still be selected")
        sheet.undo(nil)
        editor.finish()
        precondition(results.count == 2 && results[0] !== image && results[1] === image, "Undo after reopening returns the original capture")
    }

    /// Arc's image editor for a capture (Capture ▸ Edit, #851): the capture in a card in the middle at a point per
    /// pixel, Easel's seven tools without Duplicate, and what is drawn on it goes into the capture, at its pixels, when
    /// a click lands on the dark page around the card. Closing with nothing drawn hands back the capture as it was.
    // promise: #851
    @MainActor
    static func captureEditor() {
        let ctx = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let capture = ctx.makeImage()!
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        func open() -> CaptureEditorView {
            let editor = CaptureEditorView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800), image: capture)
            window.contentView = NSView(frame: editor.frame)
            window.contentView!.addSubview(editor)
            editor.layoutSubtreeIfNeeded()
            return editor
        }
        let editor = open()
        precondition(editor.cardFrame == NSRect(x: 300, y: 250, width: 400, height: 300), "the capture is in the middle, a point per pixel")
        precondition(!editor.toolbar.showsDuplicate && editor.toolbar.frame == NSRect(x: 12, y: 300 - 12 - 44, width: 272, height: 44),
                     "Easel's seven tools at the card's bottom left")
        precondition(editor.sheet.editsImage, "the sheet has no title over a capture")
        editor.sheet.insert(Easel.Item(kind: .rectangle, frame: .init(x: 20, y: 20, width: 100, height: 80)))
        var out: CGImage?
        editor.onDone = { out = $0 }
        // A click on the dark page around the card closes the editor.
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: editor.convert(NSPoint(x: 10, y: 10), to: nil), modifierFlags: [],
                                       timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        editor.mouseDown(with: click)
        guard let out else { preconditionFailure("a click beside the card closes the editor with the capture") }
        precondition(out.width == 400 && out.height == 300 && editor.superview == nil, "the edited capture keeps its pixels and the editor goes")
        let rep = NSBitmapImageRep(cgImage: out)
        let inside = rep.colorAt(x: 70, y: 60)!.usingColorSpace(.deviceRGB)!, outside = rep.colorAt(x: 300, y: 250)!.usingColorSpace(.deviceRGB)!
        precondition(abs(inside.redComponent - 1) + abs(inside.greenComponent - 1) + abs(inside.blueComponent - 1) > 0.2,
                     "the rectangle is drawn into the capture")
        precondition(outside.redComponent > 0.98 && outside.greenComponent > 0.98 && outside.blueComponent > 0.98, "the rest of the capture is as taken")
        let untouched = open()
        var back: CGImage?
        untouched.onDone = { back = $0 }
        untouched.finish()
        precondition(back === capture, "with nothing drawn the capture comes back as it was")
        window.close()
        print("Easel canvas: Capture ▸ Edit draws on the capture as Arc's editor does (#851)")
    }

    /// A white capture in its editor, in a window of its own.
    @MainActor
    private static func openCapture(_ color: CGColor, in window: NSWindow) -> CaptureEditorView {
        let ctx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let editor = CaptureEditorView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800), image: ctx.makeImage()!)
        window.contentView = NSView(frame: editor.frame)
        window.contentView!.wantsLayer = true
        window.contentView!.addSubview(editor)
        editor.layoutSubtreeIfNeeded()
        return editor
    }

    /// The capture `editor` hands back when it is done.
    @MainActor
    private static func finished(_ editor: CaptureEditorView) -> CGImage {
        var out: CGImage?
        editor.onDone = { out = $0 }
        editor.finish()
        let end = Date().addingTimeInterval(3)
        while out == nil, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        guard let out else { preconditionFailure("the editor closes") }
        return out
    }

    /// A shape on a capture is outlined along its lines while the pointer is over it, so it shows it can be picked, as in
    /// Arc (#2154); the outline never goes into the capture.
    // promise: #2154
    @MainActor
    static func captureShapeHover() {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.close() }
        let editor = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        let sheet = editor.sheet
        let box = Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 100, width: 120, height: 80))
        sheet.insert(box)
        sheet.clearPicks()
        func move(_ x: CGFloat, _ y: CGFloat) {
            sheet.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: sheet.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 1,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        /// How much more blue than red the point left of the box's left line has: some of the line's own 1.25 pt, and the outline.
        func edge(_ image: CGImage) -> CGFloat {
            let k = max(1, Int((CGFloat(image.width) / sheet.bounds.width).rounded())), rep = NSBitmapImageRep(cgImage: image)
            return (98 * k..<99 * k).reduce(CGFloat(0)) { sum, x in
                let c = rep.colorAt(x: x, y: 140 * k)!.usingColorSpace(.deviceRGB)!
                return sum + (c.blueComponent - c.redComponent) * c.alphaComponent / CGFloat(k)
            }
        }
        func drawn() -> CGImage {
            let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds)!
            sheet.cacheDisplay(in: sheet.bounds, to: rep)
            return rep.cgImage!
        }
        move(400, 300)
        let bare = edge(drawn())
        precondition(sheet.hoveredShape == nil, "off it, no outline")
        move(160, 140)
        precondition(sheet.hoveredShape == box.id && edge(drawn()) > bare + 0.05, "over it, a blue edge outside its line: \(bare) \(edge(drawn()))")
        // Against the same capture without a pointer, not against `bare`: a view's cached picture has the display's colours,
        // and on macOS 27.3 those read 0.08 off the capture's (#2686).
        let out = finished(editor)
        let other = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        other.sheet.insert(box)
        let plain = finished(other)
        precondition(edge(plain) > 0.05, "the shape's own line is in the capture: \(edge(plain))")
        precondition(abs(edge(out) - edge(plain)) < 0.01, "the capture has the shape without the outline: \(edge(plain)) \(edge(out))")
        print("Easel canvas: a shape on a capture is outlined under the pointer (#2154)")
    }

    /// A circle or rectangle on a capture can be its line alone (#2154): the picker over it has Filled and Outline, what is
    /// inside it shows through, the next shape drawn is outlined too, and an easel's picker stays Arc's.
    // promise: #2154
    @MainActor
    static func captureShapeOutline() {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.close() }
        let editor = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        let sheet = editor.sheet, picker = sheet.colorPicker
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func draw(_ tool: Easel.Tool, _ a: NSPoint, _ b: NSPoint) {
            sheet.tool = tool
            sheet.mouseDown(with: mouse(.leftMouseDown, a))
            sheet.mouseDragged(with: mouse(.leftMouseDragged, b))
            sheet.mouseUp(with: mouse(.leftMouseUp, b))
            sheet.tool = .pointer
        }
        func press(outline: Bool) {
            let r = picker.fillRect(outline: outline)
            picker.mouseDown(with: mouse(.leftMouseDown, picker.convert(NSPoint(x: r.midX, y: r.midY), to: sheet)))
        }
        /// How far from white the middle of a shape is.
        func tint(_ item: Easel.Item) -> CGFloat {
            let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds)!
            sheet.cacheDisplay(in: sheet.bounds, to: rep)
            let k = CGFloat(rep.pixelsWide) / sheet.bounds.width
            let c = rep.colorAt(x: Int((item.frame.x + item.frame.width / 2) * Double(k)), y: Int((item.frame.y + item.frame.height / 2) * Double(k)))!
                .usingColorSpace(.deviceRGB)!
            return c.alphaComponent * (3 - c.redComponent - c.greenComponent - c.blueComponent)
        }
        draw(.rectangle, NSPoint(x: 100, y: 200), NSPoint(x: 300, y: 320))
        _ = sheet.pick(index: 0)
        precondition(!picker.isHidden && picker.offersFill && picker.outlined == false, "a rectangle on a capture is filled, and can be outlined")
        precondition(tint(sheet.document.items[0]) > 0.3, "its fill shows: \(tint(sheet.document.items[0]))")
        press(outline: true)
        precondition(sheet.document.items[0].outlined == true && picker.outlined == true, "Outline takes the fill away")
        precondition(tint(sheet.document.items[0]) < 0.05, "what is inside it shows through: \(tint(sheet.document.items[0]))")
        // Arc's colours are where they were, and still pick a colour.
        let purple = picker.dotRect(row: 1, column: 2)
        picker.mouseDown(with: mouse(.leftMouseDown, picker.convert(NSPoint(x: purple.midX, y: purple.midY), to: sheet)))
        precondition(sheet.document.items[0].shade == .purple && sheet.document.items[0].outlined == true, "an outlined one takes a colour")
        draw(.ellipse, NSPoint(x: 400, y: 200), NSPoint(x: 520, y: 320))
        precondition(sheet.document.items.last!.kind == .ellipse && sheet.document.items.last!.outlined == true, "the next shape is outlined too")
        draw(.arrow, NSPoint(x: 600, y: 200), NSPoint(x: 700, y: 300))
        precondition(sheet.document.items.last!.outlined == nil, "an arrow has no fill to leave out")
        _ = sheet.pick(index: 2)
        precondition(!picker.offersFill && picker.frame.width == EaselColorPicker.size.width, "and its picker is Arc's")
        _ = sheet.pick(index: 0)
        press(outline: false)
        precondition(sheet.document.items[0].outlined == nil && tint(sheet.document.items[0]) > 0.3, "Filled brings the fill back")
        sheet.undo(nil)
        precondition(sheet.document.items[0].outlined == true, "and Undo takes that back")

        let easel = EaselSheetView(document: Easel(items: [Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 200, width: 120, height: 80))]))
        easel.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        _ = easel.pick(index: 0)
        precondition(!easel.colorPicker.isHidden && !easel.colorPicker.offersFill, "an easel's picker is Arc's")
        print("Easel canvas: a circle or rectangle on a capture can be an outline (#2154)")
    }

    /// The colour picker stays inside the capture's card when a picked shape sits near an edge (#2710): a line near the top
    /// shows it below, a rectangle near the right keeps Filled and Outline inside too, and a tall shape stays clear of the
    /// toolbar. It was always put above the shape and clipped away by the card.
    // promise: #2710
    @MainActor
    static func captureColorPickerStaysInCard() {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.close() }
        let editor = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        let sheet = editor.sheet, picker = sheet.colorPicker
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func draw(_ tool: Easel.Tool, _ a: NSPoint, _ b: NSPoint) {
            sheet.tool = tool
            sheet.mouseDown(with: mouse(.leftMouseDown, a))
            sheet.mouseDragged(with: mouse(.leftMouseDragged, b))
            sheet.mouseUp(with: mouse(.leftMouseUp, b))
            sheet.tool = .pointer
        }
        // A line near the top of the capture: the bar flips below it so its colours stay in the card and pickable.
        draw(.freehand, NSPoint(x: 220, y: 14), NSPoint(x: 340, y: 20))
        _ = sheet.pick(index: 0)
        let topLine = sheet.document.items[0].frame
        precondition(!picker.isHidden, "the picked top line shows the picker")
        precondition(sheet.bounds.contains(picker.frame), "the picker stays inside the capture card: \(picker.frame) in \(sheet.bounds)")
        precondition(picker.frame.minY >= CGFloat(topLine.y + topLine.height), "with no room above, the picker sits below the line: \(picker.frame)")
        let red = picker.dotRect(row: 0, column: 3)
        picker.mouseDown(with: mouse(.leftMouseDown, picker.convert(NSPoint(x: red.midX, y: red.midY), to: sheet)))
        precondition(sheet.document.items[0].shade == .red && picker.current == .red, "clicking a dot on the flipped picker colours the line")

        // The flipped picker draws its panel and upward arrow inside the card.
        let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds)!
        sheet.cacheDisplay(in: sheet.bounds, to: rep)
        let k = CGFloat(rep.pixelsWide) / sheet.bounds.width
        func pixel(_ p: NSPoint) -> NSColor {
            rep.colorAt(x: Int(p.x * k), y: Int(p.y * k))!.usingColorSpace(.deviceRGB)!
        }
        let tip = picker.convert(NSPoint(x: picker.bounds.midX, y: 2), to: sheet)
        let tipInk = pixel(tip)
        precondition(tipInk.redComponent < 0.15 && tipInk.greenComponent < 0.15 && tipInk.blueComponent < 0.15,
                     "the flipped picker's arrow points up toward the line: \(tipInk)")
        let redSpot = pixel(picker.convert(NSPoint(x: red.midX + 7.5, y: red.midY), to: sheet))
        precondition(redSpot.redComponent > 0.7 && redSpot.redComponent - redSpot.greenComponent > 0.4, "its shifted dots draw where clicks land: \(redSpot)")

        // A rectangle near the top right: Filled and Outline stay inside the card and still work, arrow aimed at it.
        draw(.rectangle, NSPoint(x: 540, y: 10), NSPoint(x: 590, y: 40))
        _ = sheet.pick(index: 1)
        precondition(picker.offersFill && sheet.bounds.contains(picker.frame), "the wider picker stays inside the card's right edge: \(picker.frame)")
        precondition(abs(picker.frame.minX + picker.arrowX - 565) < 1, "the clamped picker keeps its arrow aimed at the shape: \(picker.arrowX)")
        let outlineBtn = picker.fillRect(outline: true)
        picker.mouseDown(with: mouse(.leftMouseDown, picker.convert(NSPoint(x: outlineBtn.midX, y: outlineBtn.midY), to: sheet)))
        precondition(sheet.document.items[1].outlined == true, "Outline works on the clamped, flipped picker")

        // A shape near the left edge with room above stays above and inside the left edge.
        draw(.ellipse, NSPoint(x: 6, y: 180), NSPoint(x: 36, y: 220))
        _ = sheet.pick(index: 2)
        precondition(sheet.bounds.contains(picker.frame) && picker.frame.maxY <= 180, "near the left edge, the picker stays above and inside the card: \(picker.frame)")

        // A tall shape spanning the capture still keeps the picker inside the card and clear of the toolbar.
        draw(.rectangle, NSPoint(x: 40, y: 10), NSPoint(x: 160, y: 390))
        _ = sheet.pick(index: 3)
        precondition(sheet.bounds.contains(picker.frame) && !picker.frame.intersects(editor.toolbar.frame),
                     "a tall shape's picker stays inside the card and off the toolbar: \(picker.frame) vs \(editor.toolbar.frame)")
        print("Easel canvas: the colour picker stays inside the capture card near its edges (#2710)")
    }

    /// Text on a capture is Arc's (#2154): white and centred on a black band that hugs each line, in a box as wide as its
    /// placeholder where longer text wraps, with no colours to pick; it goes into the capture with its band, and a box
    /// nothing was typed in doesn't. It was the easel's plain text, lost on a page of its own colour.
    // promise: #2154
    @MainActor
    static func captureText() {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.close() }
        let editor = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        let sheet = editor.sheet
        func press(_ x: CGFloat, _ y: CGFloat) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: sheet.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 1,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
                if type == .leftMouseDown { sheet.mouseDown(with: e) } else { sheet.mouseUp(with: e) }
            }
        }
        sheet.tool = .text
        press(100, 100)
        guard let field = sheet.subviews.compactMap({ $0 as? EaselCaptureTextField }).first,
              let typing = field.currentEditor() as? NSTextView else { preconditionFailure("the Text tool starts a box to type in") }
        let box = field.frame
        precondition(box.minX == 100 && box.width > 250 && box.width < 340, "a new box is as wide as its placeholder: \(box)")
        precondition(abs(field.band.boundingBoxOfPath.width - box.width) < 2, "whose band fills it")
        typing.insertText("Hi", replacementRange: NSRange(location: NSNotFound, length: 0))
        let one = field.band.boundingBoxOfPath
        precondition(one.width < 60 && abs(one.midX - box.width / 2) < 1, "the band hugs what is typed, in the middle: \(one)")
        typing.insertText("   ", replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(abs(field.band.boundingBoxOfPath.width - one.width) < 1, "but not the spaces after it: \(field.band.boundingBoxOfPath)")
        typing.insertText(" this is some text that is too long for one line", replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(field.frame.width == box.width && field.frame.height > 1.9 * box.height, "longer text wraps in the box: \(field.frame)")
        precondition(window.firstResponder === typing, "and the typing goes on")
        // Another box with nothing in it.
        window.makeFirstResponder(sheet)
        sheet.tool = .text
        press(100, 300)
        var out: CGImage?
        editor.onDone = { out = $0 }
        editor.finish()
        guard let out else { preconditionFailure("the editor closes with the capture") }
        let rep = NSBitmapImageRep(cgImage: out)
        func shade(_ x: CGFloat, _ y: CGFloat) -> CGFloat { rep.colorAt(x: Int(x), y: Int(y))!.usingColorSpace(.deviceRGB)!.redComponent }
        let band = field.band
        let line = field.frame.minY + 14
        let row = (Int(box.minX)...Int(box.maxX)).filter { band.contains(CGPoint(x: CGFloat($0) - box.minX + 0.5, y: 14)) }
        precondition(shade(CGFloat(row.first! + 3), line) < 0.1 && shade(CGFloat(row.last! - 3), line) < 0.1, "the band is black on both sides of the text")
        precondition(row.contains { shade(CGFloat($0), line) > 0.9 }, "the text on it is white")
        precondition(shade(box.minX - 4, line) > 0.95, "nothing of it beside the box")
        precondition((300 - 20..<300 + 20).allSatisfy { shade(150, CGFloat($0)) > 0.95 }, "a box nothing was typed in isn't in the capture")
        print("Easel canvas: text on a capture sits on Arc's black band (#2154)")
    }

    /// The editor's card springs out of the capture to the middle and, when it closes, back into it, the veil with it; the
    /// capture is handed back once it has landed (#2154). It was in the middle and gone again between two frames.
    // promise: #2154
    @MainActor
    static func captureEditorGlides() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || ReduceMotion.testOff else { return print("Easel canvas: Reduce Motion is on, no glide to check") }
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.close() }
        window.orderFront(nil)
        let editor = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        let from = NSRect(x: 40, y: 60, width: 300, height: 200)
        var done = 0
        editor.onDone = { _ in done += 1 }
        editor.open(from: from)
        guard let card = editor.sheet.superview, let out = card.layer?.animation(forKey: "glide") as? CASpringAnimation,
              let veil = editor.layer?.animation(forKey: "glide") as? CASpringAnimation else { preconditionFailure("the card and the veil spring in") }
        precondition(out.stiffness == CaptureEditorMotion.stiffness && out.damping == CaptureEditorMotion.friction, "on Arc's spring")
        precondition((veil.fromValue as! CGColor).alpha == 0 && (veil.toValue as! CGColor).alpha == CaptureEditorLayout.veil, "the page darkens with it")
        func lands(_ transform: Any?) -> NSRect {
            let t = (transform as! NSValue).caTransform3DValue, layer = card.layer!
            let anchor = CGPoint(x: layer.position.x - card.frame.minX, y: layer.position.y - card.frame.minY)
            return NSRect(x: layer.position.x + t.m41 - anchor.x * t.m11, y: layer.position.y + t.m42 - anchor.y * t.m22,
                          width: card.frame.width * t.m11, height: card.frame.height * t.m22)
        }
        precondition(lands(out.fromValue) == from && lands(out.toValue) == card.frame, "from the capture to the middle: \(lands(out.fromValue))")
        editor.finish()
        guard let back = card.layer?.animation(forKey: "glide") as? CASpringAnimation else { preconditionFailure("the card springs back") }
        precondition(lands(back.toValue) == from && editor.isClosing && editor.superview != nil && done == 0, "into the capture, and is still up on its way")
        editor.finish()
        let end = Date().addingTimeInterval(2)
        while done == 0, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        precondition(done == 1 && editor.superview == nil && !editor.isClosing, "then it goes, once")
        // The capture ended while the card was on its way: nothing is handed back.
        let ended = openCapture(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), in: window)
        ended.onDone = { _ in done += 1 }
        ended.open(from: from)
        ended.finish()
        ended.discard()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(done == 1 && ended.superview == nil, "a capture that ended takes nothing back")
        print("Easel canvas: Capture ▸ Edit moves the capture to the middle and back (#2154)")
    }

    /// Every kind of item drawn as Arc draws it (pixels checked), the picker's colours, the canvas menu,
    /// the rows a capture and a picture add, and Cut on a link card.
    @MainActor
    static func drawingAndMenus(_ window: NSWindow) {
        let saved = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        } ?? []
        defer { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(saved) }
        // Pictures next to the easel: a red one for links and captures, a blue icon.
        func png(_ color: NSColor, _ name: String) -> String {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            color.setFill(); NSRect(x: 0, y: 0, width: 40, height: 20).fill()
            NSGraphicsContext.restoreGraphicsState()
            let file = UUID().uuidString + "-" + name
            try! rep.representation(using: .png, properties: [:])!.write(to: EaselFiles.pictures(UUID()).appendingPathComponent(file))
            return file
        }
        let red = png(.red, "red.png"), blue = png(.blue, "blue.png")
        let rect = Easel.Item(kind: .rectangle, frame: .init(x: 40, y: 120, width: 100, height: 80))
        let shapes = [rect,
                      Easel.Item(kind: .ellipse, frame: .init(x: 160, y: 120, width: 100, height: 80)),
                      Easel.Item(kind: .arrow(from: .init(280, 200), to: .init(380, 120)), frame: .init(x: 280, y: 120, width: 100, height: 80)),
                      Easel.freehand([.init(400, 150), .init(420, 180), .init(450, 130)])!,
                      Easel.Item(kind: .image(file: red), frame: .init(x: 500, y: 120, width: 80, height: 40))]
        let link = Easel.Item(kind: .link(.init(url: "https://example.com/a", title: "A page", image: red, icon: blue)),
                              frame: .init(x: 40, y: 260, width: 459, height: 324))
        let video = Easel.Item(kind: .link(.init(url: "https://www.youtube.com/watch?v=x", title: "A video", image: red)),
                               frame: .init(x: 520, y: 260, width: 459, height: 324))
        let capture = Easel.Item(kind: .capture(.init(url: "https://example.com/c", title: "Captured", image: red, viewport: .init(800, 600),
                                                      scroll: .init(0, 0), area: .init(x: 0, y: 0, width: 400, height: 200))),
                                 frame: .init(x: 40, y: 620, width: 400, height: 200))
        let sheet = EaselSheetView(document: Easel(items: shapes + [link, video, capture]))
        window.setContentSize(NSSize(width: 1000, height: 900))
        window.contentView = sheet
        sheet.frame = NSRect(x: 0, y: 0, width: 1000, height: 900)
        sheet.layoutSubtreeIfNeeded()
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: sheet.convert(p, to: nil), modifierFlags: [], timestamp: 1,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        // The pointer over the capture shows its bar; over the link, a tooltip with its title and address.
        sheet.mouseMoved(with: event(.mouseMoved, NSPoint(x: 200, y: 700)))
        sheet.mouseMoved(with: event(.mouseMoved, NSPoint(x: 200, y: 400)))
        precondition(sheet.toolTip == "A page\nhttps://example.com/a", "a link card's tooltip is its title and address")
        sheet.mouseMoved(with: event(.mouseMoved, NSPoint(x: 200, y: 700)))
        precondition(sheet.toolTip == nil, "only links have it")
        _ = sheet.pick(index: 0)
        precondition(!sheet.colorPicker.isHidden, "the picked rectangle shows the picker")

        // Drawn into an sRGB bitmap, so the pixels compare with Arc's sRGB colours (a display's
        // own space would shift them).
        let k: CGFloat = 2
        window.colorSpace = .sRGB
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheet.bounds.width * k), pixelsHigh: Int(sheet.bounds.height * k),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        rep.size = sheet.bounds.size
        sheet.cacheDisplay(in: sheet.bounds, to: rep)
        func pixel(_ x: CGFloat, _ y: CGFloat) -> NSColor { rep.colorAt(x: Int(x * k), y: Int(y * k))!.usingColorSpace(.sRGB)! }
        // The expected colour drawn and read back the same way, so colour management cancels out.
        final class Swatch: NSView {
            var color = NSColor.clear
            override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
        }
        func expected(_ color: NSColor) -> NSColor {
            let v = Swatch(frame: NSRect(x: 0, y: 0, width: 4, height: 4))
            v.color = color
            sheet.addSubview(v)
            defer { v.removeFromSuperview() }
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
            r.size = v.bounds.size
            v.cacheDisplay(in: v.bounds, to: r)
            return r.colorAt(x: 4, y: 4)!.usingColorSpace(.sRGB)!
        }
        func near(_ c: NSColor, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat = 1, p3: Bool = false, tolerance: CGFloat = 0.02) -> Bool {
            let e = expected(p3 ? NSColor(displayP3Red: r, green: g, blue: b, alpha: alpha) : NSColor(srgbRed: r, green: g, blue: b, alpha: alpha))
            return abs(c.redComponent - e.redComponent) < tolerance && abs(c.greenComponent - e.greenComponent) < tolerance
                && abs(c.blueComponent - e.blueComponent) < tolerance && abs(c.alphaComponent - e.alphaComponent) < tolerance
        }
        let fill = pixel(90, 160)
        precondition(near(fill, 0x34 / 255, 0xE8 / 255, 0x95 / 255, alpha: 0.75, p3: true), "a rectangle is Vibrant light green (Display P3) at 75 %: \(fill)")
        precondition(near(pixel(40, 160), 0x34 / 255, 0xE8 / 255, 0x95 / 255, p3: true), "with a solid edge")
        precondition(near(pixel(210, 160), 0xF5 / 255, 0x37 / 255, 0x14 / 255, alpha: 0.75), "an ellipse is red")
        precondition(near(pixel(540, 140), 1, 0, 0), "a picture is drawn")
        precondition(near(pixel(260, 400), 1, 0, 0), "a link card's picture fills its top")
        precondition(near(pixel(260, 560), 0, 0, 0), "under it, the black bar")
        precondition(near(pixel(40 + 17 + 13, 260 + 324 - 29.5), 0, 0, 1), "with the site's icon")
        let chip = EaselCards.linkChipRect(in: NSRect(x: 40, y: 260, width: 459, height: 324))
        precondition(near(pixel(chip.minX + 3, chip.minY + 3), 0x1B / 255, 0x1B / 255, 0x1B / 255), "and the ↗ chip")
        precondition(near(pixel(750, 393), 1, 1, 1), "a video has a ▶ over its picture")
        precondition(near(pixel(240, 720), 1, 0, 0), "a capture shows its picture")
        let bar = EaselCards.barRect(in: NSRect(x: 40, y: 620, width: 400, height: 200))
        precondition(near(pixel(bar.midX, bar.minY + 3), 0x25 / 255, 0x28 / 255, 0x32 / 255), "and under the pointer its bar")
        let picker = sheet.colorPicker.frame
        let dot = sheet.colorPicker.dotRect(row: 0, column: 1)
        precondition(near(pixel(picker.minX + dot.midX, picker.minY + dot.midY), 0xFF / 255, 0xD3 / 255, 0x35 / 255), "the picker's yellow is Vibrant's")

        // The canvas menu: Paste, Color Palette ▸ Vibrant / Chill, Use Alignment Guides.
        func run(_ m: NSMenu, _ title: String) {
            let row = m.items.first { $0.title == title }!
            _ = row.target!.perform(row.action!, with: row)
        }
        let canvas = sheet.canvasMenu(at: NSPoint(x: 900, y: 50))
        precondition(canvas.items.map(\.title) == ["Paste", "", "Color Palette", "", "Use Alignment Guides"], "Arc's canvas menu")
        let palette = canvas.items[2].submenu!
        precondition(palette.items.map(\.title) == ["Vibrant", "Chill"] && palette.items[0].state == .on, "Vibrant first, and picked")
        run(palette, "Chill")
        precondition(sheet.document.palette == .chill, "Chill switches the palette")
        let guides = EaselSheetView.usesGuides
        run(canvas, "Use Alignment Guides")
        precondition(EaselSheetView.usesGuides == !guides, "the guides switch")
        EaselSheetView.usesGuides = guides

        // A capture's and a picture's own rows.
        let capRows = sheet.objectMenu(for: capture).items.map(\.title)
        precondition(capRows.suffix(3) == ["Show Live Website", "Copy Capture URL", "Set as Easel Thumbnail"], "a capture's rows: \(capRows)")
        run(sheet.objectMenu(for: capture), "Copy Capture URL")
        precondition(NSPasteboard.general.string(forType: .string) == "https://example.com/c", "Copy Capture URL copies its page's address")
        run(sheet.objectMenu(for: capture), "Set as Easel Thumbnail")
        precondition(sheet.document.thumbnail == capture.id && sheet.objectMenu(for: capture).items.last?.title == "Reset to Default Thumbnail",
                     "the capture stands for the easel, and can stop")
        let picture = shapes[4]
        precondition(sheet.objectMenu(for: picture).items.contains { $0.title == "Add Alt Text…" }, "a picture can be described")

        // Cut on a link card: its address for other apps, and it's gone.
        _ = sheet.pick(index: 5)
        sheet.cut(nil)
        precondition(NSPasteboard.general.string(forType: .string) == "https://example.com/a" && !sheet.document.items.contains { $0.id == link.id },
                     "Cut takes a link card, its address on the pasteboard")
        sheet.paste(nil)
        guard case .link(let back)? = sheet.document.items.last?.kind else { fatalError("Paste puts the card back") }
        precondition(back.icon != nil && back.title == "A page", "with its picture and icon")
        // Another app's crafted items naming a file outside the easel's folder paste nothing.
        let crafted = EaselClip(easel: UUID(), items: [Easel.Item(kind: .image(file: "../../../../etc/hosts"), frame: .init(x: 0, y: 0, width: 10, height: 10))])
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(try! JSONEncoder().encode(crafted), forType: .craEaselItems)
        let count = sheet.document.items.count
        sheet.paste(nil)
        precondition(sheet.document.items.count == count, "a pasted item may only name plain picture files")
        print("Easel canvas: Arc's drawing, picker, menus and link cards passed")
    }

    final class FakeLive: EaselLive {
        var onFrame: (NSImage) -> Void = { _ in }
        var onFail: () -> Void = {}
        var isSeen: () -> Bool = { true }
        var closed = false
        var clicks: [Easel.Point] = []
        func click(at p: Easel.Point, open: @escaping (String) -> Void) { clicks.append(p) }
        func close() { closed = true }
    }

    /// Arc 1.172's object menu, undo, copy and paste, links, alignment guides and live captures.
    @MainActor
    static func objectsAndHistory(_ sheet: EaselSheetView, _ window: NSWindow, _ mouse: (NSEvent.EventType, NSPoint, Int) -> NSEvent) {
        let rect = sheet.document.items[0]
        func drag(_ a: NSPoint, _ b: NSPoint) {
            sheet.mouseDown(with: mouse(.leftMouseDown, a, 1))
            sheet.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), 1))
            sheet.mouseDragged(with: mouse(.leftMouseDragged, b, 1))
            sheet.mouseUp(with: mouse(.leftMouseUp, b, 1))
        }
        // Undo and Redo: a move is one step, back and forth.
        drag(NSPoint(x: 420, y: 410), NSPoint(x: 520, y: 510))
        precondition(sheet.document.items[0].frame.x == 500, "the rectangle moved")
        sheet.undo(nil)
        precondition(sheet.document.items[0].frame == rect.frame, "Undo puts a moved item back")
        sheet.redo(nil)
        precondition(sheet.document.items[0].frame.x == 500, "Redo moves it again")
        sheet.undo(nil)
        sheet.undo(nil)
        precondition(sheet.document.items.isEmpty, "Undo takes back the drawing too")
        sheet.redo(nil)
        precondition(sheet.document.items.count == 1, "and Redo brings it back")

        // Copy and Paste: a new item beside the first; Cut takes the original away.
        sheet.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: 420, y: 410), 1))
        sheet.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 420, y: 410), 1))
        let saved = NSPasteboard.general.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        } ?? []
        defer { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(saved) }
        sheet.copy(nil)
        sheet.paste(nil)
        precondition(sheet.document.items.count == 2, "Paste adds a copy")
        let pasted = sheet.document.items[1]
        precondition(pasted.id != rect.id && pasted.kind == .rectangle && pasted.frame.x == rect.frame.x + 20, "the copy is new, 20 pt across")

        // Layering from the object menu (Arc's Bring to Front / Send to Back).
        let menu = sheet.objectMenu(for: pasted)
        func run(_ m: NSMenu, _ title: String) {
            let row = m.items.first { $0.title == title }!
            precondition(row.isEnabled, "\(title) is enabled")
            _ = row.target!.perform(row.action!, with: row)
        }
        precondition(menu.items.first { $0.title == "Bring to Front" }?.isEnabled == false, "the top item can't come further forward")
        run(menu, "Send to Back")
        precondition(sheet.document.items.first?.id == pasted.id, "Send to Back puts it under the rest")
        precondition(sheet.document.item(at: .init(Double(rect.frame.x) + 25, Double(rect.frame.y) + 10))?.id == rect.id, "the other one is now on top where they overlap")
        run(sheet.objectMenu(for: sheet.document.items[0]), "Bring to Front")
        precondition(sheet.document.items.last?.id == pasted.id, "Bring to Front puts it on top again")

        // A shape's colour, from Arc's picker over the picked shape.
        let picker = sheet.colorPicker
        precondition(!picker.isHidden && picker.current == .lightGreen, "a picked rectangle shows the picker, light green ticked")
        precondition(picker.frame.maxY <= CGFloat(sheet.document.items.last!.frame.y), "the picker sits above the shape")
        let purple = picker.dotRect(row: 1, column: 2)
        picker.mouseDown(with: mouse(.leftMouseDown, picker.convert(NSPoint(x: purple.midX, y: purple.midY), to: sheet), 1))
        precondition(sheet.document.items.last?.shade == .purple && picker.current == .purple, "a click on purple colours it")
        sheet.undo(nil)
        precondition(sheet.document.items.last?.shade == nil, "and Undo takes the colour back")
        precondition(menu.items.map(\.title) == ["Bring to Front", "Send to Back", "Delete", "", "Cut", "Copy", "Paste", "", "Duplicate"],
                     "Arc's object menu, in its order")

        // A pasted web address is a link card.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("https://example.com/post", forType: .string)
        var fetched: String?
        EaselHooks.fetchLink = { url, done in fetched = url; done(EaselLinkMetadata(title: "Example post", summary: "Text"), nil, nil) }
        sheet.paste(nil)
        guard case .link(let link) = sheet.document.items.last?.kind else { fatalError("a pasted address becomes a link card") }
        precondition(fetched == "https://example.com/post" && link.title == "Example post" && link.summary == "Text", "the card reads the page")
        NSPasteboard.general.setString("just words", forType: .string)
        let before = sheet.document.items.count
        sheet.paste(nil)
        precondition(sheet.document.items.count == before, "plain text is not a link")
        sheet.deleteSelected()
        precondition(!sheet.document.items.contains { if case .link = $0.kind { return true }; return false }, "the link card deletes")

        // A page read after the easel was deleted fills nothing in, so it can't make the easel again.
        var late: ((EaselLinkMetadata?, Data?, Data?) -> Void)?
        EaselHooks.fetchLink = { _, done in late = done }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("https://example.com/late", forType: .string)
        sheet.paste(nil)
        let deletedEasel = sheet.document
        EaselFiles.deleted.insert(deletedEasel.id)
        late?(EaselLinkMetadata(title: "Late post", summary: "Text"), nil, nil)
        EaselFiles.deleted.remove(deletedEasel.id)
        precondition(sheet.document == deletedEasel, "a page read after the easel was deleted changes nothing")
        sheet.deleteSelected()

        // Alignment guides: a move that ends 4 pt off another item's left edge lines up with it.
        let other = sheet.document.items.first { $0.id == rect.id }!
        let movedFrom = sheet.document.items.first { $0.id == pasted.id }!
        let grab = NSPoint(x: movedFrom.frame.x + 25, y: movedFrom.frame.y + 15)  // its middle, clear of the resize corners
        drag(grab, NSPoint(x: other.frame.x + 29, y: grab.y + 200))
        precondition(sheet.document.items.first { $0.id == pasted.id }!.frame.x == other.frame.x, "the moved item snaps to the other's edge")

        // Arc 1.172.2: a click with the rectangle tool places a 200 pt one, centred on the click.
        sheet.tool = .rectangle
        sheet.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: 1000, y: 900), 1))
        sheet.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 1000, y: 900), 1))
        precondition(sheet.document.items.last?.frame == .init(x: 900, y: 800, width: 200, height: 200), "a click places Arc's 200 pt shape")
        sheet.tool = .pointer

        // A live capture: its page while the easel is on screen, its pictures on the card, gone when it's a screenshot again.
        var made: [FakeLive] = []
        EaselHooks.live = { _, _ in let l = FakeLive(); made.append(l); return l }
        let capture = Easel.Item(kind: .capture(.init(url: "https://example.com", image: "none.png", viewport: .init(1000, 800), scroll: .init(0, 0),
                                                       area: .init(x: 100, y: 100, width: 200, height: 100))),
                                 frame: .init(x: 100, y: 1200, width: 400, height: 200))
        let liveSheet = EaselSheetView(document: Easel(items: [capture]))
        window.contentView = liveSheet
        liveSheet.setLive(true, for: capture.id)
        precondition(made.count == 1, "showing the live website starts its page")
        precondition(made[0].isSeen() == window.occlusionState.contains(.visible), "and it takes pictures only while the window is in sight")
        // Scrolled out of the pane, a card's page takes no pictures; its edge showing is enough to take them again.
        let pane = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        liveSheet.setFrameSize(NSSize(width: 1000, height: 3000))
        pane.documentView = liveSheet
        window.contentView = pane
        liveSheet.windowIsSeen = { _ in true }
        for (y, seen) in [(0, false), (810, true), (1300, true), (1390, true), (1410, false)] as [(CGFloat, Bool)] {
            pane.contentView.scroll(to: NSPoint(x: 0, y: y))
            precondition(made[0].isSeen() == seen, "scrolled to \(y), the live card is \(seen ? "in" : "out of") view")
        }
        pane.contentView.scroll(to: NSPoint(x: 0, y: 1300))
        liveSheet.windowIsSeen = { _ in false }
        precondition(!made[0].isSeen(), "a card in view takes no pictures while its window is out of sight")
        window.contentView = liveSheet
        made[0].onFrame(NSImage(size: NSSize(width: 200, height: 100)))
        precondition(liveSheet.liveImages[capture.id] != nil, "the page's pictures reach the card")
        liveSheet.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: 300, y: 1300), 1))
        liveSheet.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 300, y: 1300), 1))
        liveSheet.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: 300, y: 1300), 1))
        liveSheet.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 300, y: 1300), 1))
        precondition(made[0].clicks == [Easel.Point(100, 50)], "a click on the picked live card reaches the page at the same spot")
        liveSheet.setLive(false, for: capture.id)
        precondition(made[0].closed && liveSheet.liveImages.isEmpty, "back to the screenshot closes the page")
        liveSheet.undo(nil)
        precondition(made.count == 2, "Undo shows the live website again")
        liveSheet.closeLives()
        precondition(made[1].closed, "closing the easel closes its pages")
        EaselHooks.live = nil
        EaselHooks.fetchLink = nil
        print("Easel canvas: undo, copy and paste, layering, colours, links, guides and live captures passed")
    }

    /// A picture goes on the easel once its file is written, in the order added; none on an easel deleted meanwhile.
    @MainActor
    static func addedPictures() {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cra-easel-add-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func svg(_ width: Int) -> URL {
            let url = dir.appendingPathComponent("\(width).svg")
            try! Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(width)" height="40"><rect width="9" height="9"/></svg>"#.utf8).write(to: url)
            return url
        }
        var files: [URL] = []
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        let sheet = EaselSheetView(document: Easel())
        sheet.onChange = { easel in
            for case .image(let file) in easel.items.map(\.kind) {
                let url = EaselFiles.pictures(easel.id).appendingPathComponent(file)
                precondition(FileManager.default.fileExists(atPath: url.path), "a picture on the easel has its file")
                files.append(url)
            }
        }
        func wait(for count: Int, _ seconds: TimeInterval = 10) {
            let end = Date(timeIntervalSinceNow: seconds)
            while sheet.document.items.count < count, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        }
        let pasted = NSImage(size: NSSize(width: 300, height: 200), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        sheet.addPicture(pasted, at: nil)
        sheet.addPictures(from: [svg(80), dir.appendingPathComponent("missing.png"), svg(60)], at: nil)
        precondition(sheet.document.items.isEmpty, "nothing is on the easel before its file is written")
        wait(for: 3)
        precondition(sheet.document.items.map(\.frame.width) == [300, 80, 60], "in the order added: \(sheet.document.items.map(\.frame.width))")

        let id = sheet.document.id
        EaselFiles.deleted.insert(id)
        defer { EaselFiles.deleted.remove(id) }
        sheet.addPictures(from: [svg(50)], at: nil)
        wait(for: 4, 0.5)
        precondition(sheet.document.items.count == 3, "an easel deleted meanwhile gets no picture")
        print("Easel canvas: added pictures land after their files, in order, passed")
    }

    @MainActor
    static func imageEncoding() {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cra-easel-img-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Direct CGImage -> PNG encoding preserves dimensions, pixel values, and Retina 2x point size.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 40, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 40, height: 20)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 40, height: 20).fill()
        NSGraphicsContext.restoreGraphicsState()
        let retinaImage = NSImage(size: NSSize(width: 40, height: 20))
        retinaImage.addRepresentation(rep)

        let cg = retinaImage.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let png = EaselImageEncoding.pngData(from: cg, pointSize: retinaImage.size)!
        precondition(png.starts(with: [0x89, 0x50, 0x4E, 0x47]), "encoded bytes are a valid PNG")
        let pngURL = dir.appendingPathComponent("retina.png")
        try! png.write(to: pngURL)
        let reloaded = NSImage(contentsOf: pngURL)!
        precondition(abs(reloaded.size.width - 40) < 0.5 && abs(reloaded.size.height - 20) < 0.5,
                     "Retina 2x point size is preserved through PNG DPI metadata: \(reloaded.size)")
        let reloadedRep = NSBitmapImageRep(data: png)!
        precondition(reloadedRep.pixelsWide == 80 && reloadedRep.pixelsHigh == 40,
                     "PNG pixel dimensions match original: \(reloadedRep.pixelsWide)x\(reloadedRep.pixelsHigh)")
        let pixel = reloadedRep.colorAt(x: 40, y: 20)!
        precondition(abs(pixel.redComponent - 0.2) < 0.05 && abs(pixel.greenComponent - 0.6) < 0.05 && abs(pixel.blueComponent - 0.9) < 0.05,
                     "PNG pixel colour matches original: \(pixel)")

        // 2. loadImage copies valid PNG files directly without re-encoding.
        let loadedPNG = EaselImageEncoding.loadImage(from: pngURL)!
        precondition(loadedPNG.copySourceURL == pngURL,
                     "valid PNG takes the direct copy path without re-encoding")
        let copiedURL = dir.appendingPathComponent("copied.png")
        precondition(EaselImageEncoding.persist(loadedPNG, to: copiedURL), "persist copies PNG atomically")
        precondition((try? Data(contentsOf: copiedURL)) == png, "copied PNG bytes match source verbatim")
        let linkURL = dir.appendingPathComponent("link.png"), fromLinkURL = dir.appendingPathComponent("from-link.png")
        try! FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: pngURL)
        precondition(EaselImageEncoding.persist(EaselImageEncoding.loadImage(from: linkURL)!, to: fromLinkURL)
                     && (try? FileManager.default.destinationOfSymbolicLink(atPath: fromLinkURL.path)) == nil,
                     "a linked PNG becomes a file of its own")

        // 3. loadImage encodes non-PNG (JPEG) to PNG data.
        let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
        let jpegURL = dir.appendingPathComponent("photo.jpg")
        try! jpeg.write(to: jpegURL)
        let loadedJPEG = EaselImageEncoding.loadImage(from: jpegURL)!
        precondition(loadedJPEG.copySourceURL == nil,
                     "non-PNG image encodes to PNG data instead of raw copy")
        let convertedURL = dir.appendingPathComponent("photo.png")
        precondition(EaselImageEncoding.persist(loadedJPEG, to: convertedURL), "persist writes converted PNG atomically")
        let convertedData = try! Data(contentsOf: convertedURL)
        precondition(convertedData.starts(with: [0x89, 0x50, 0x4E, 0x47]), "converted file is a valid PNG")

        // 4. Corrupt and missing files return nil cleanly.
        let corruptURL = dir.appendingPathComponent("corrupt.png")
        try! Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: corruptURL)
        precondition(EaselImageEncoding.loadImage(from: corruptURL) == nil, "corrupt image fails gracefully")
        precondition(EaselImageEncoding.loadImage(from: dir.appendingPathComponent("missing.png")) == nil,
                     "missing image fails gracefully")

        // 5. ImageIO doesn't read SVG; AppKit does.
        let svgURL = dir.appendingPathComponent("drawing.svg")
        try! Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="40"><rect width="80" height="40" fill="teal"/></svg>"#.utf8)
            .write(to: svgURL)
        let loadedSVG = EaselImageEncoding.loadImage(from: svgURL)
        precondition(loadedSVG?.pointSize == CGSize(width: 80, height: 40) && loadedSVG?.copySourceURL == nil, "an SVG file is drawn")

        print("Easel canvas: direct ImageIO PNG encoding, Retina 2x DPI, copy path, SVG and corrupt inputs passed")
    }
}

/// A mid grey under a sheet whose drawing is measured, so see-through ink reads as how far it moves the grey.
private final class MidGrey: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 1).setFill()
        bounds.fill()
    }
}
