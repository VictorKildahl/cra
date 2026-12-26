import AppKit
import SwiftUI

@main
enum DialogTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // The sheets take the app's appearance (#990): the checks below were measured on Arc's dark one, so they run
        // in Dark mode whatever the Mac (or CI's runner) is set to; checkLightSheet switches to Light itself.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        for style in [DialogButton.Style.primary, .accent, .destructive] {
            let tint = NSColor(style.hoverTint).usingColorSpace(.sRGB)!
            expect(tint.redComponent == 0 && tint.greenComponent == 0 && tint.blueComponent == 0,
                   "primary and destructive buttons darken on hover: \(style)")
        }
        let secondaryHover = NSColor(DialogButton.Style.secondary.hoverTint).usingColorSpace(.sRGB)!
        expect(secondaryHover.redComponent == 1 && secondaryHover.greenComponent == 1 && secondaryHover.blueComponent == 1,
               "secondary buttons brighten on hover")
        if let directory = ProcessInfo.processInfo.environment["CRA_DIALOG_SNAPSHOTS"] { try snapshots(in: directory) }
        checkEaselDeletion()
        checkArchiveClearing()
        checkLocalizedButtonRow()
        checkKeyBadges()
        checkReturnGlyphAtEveryScale()
        checkLightSheet()
        checkPanelDrawnInAnotherWindow()
        let parent = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.orderBack(nil)
        parent.resignKey()
        parent.resignMain()
        expect(NSApp.keyWindow == nil && NSApp.mainWindow == nil, "the background-window check has no key or main window")
        expect(AppDialog.parentWindow === parent, "an inactive app still anchors dialogs to its visible browser window")

        let acknowledgement = AppDialog(title: "You need at least one space.")
        acknowledgement.present(over: parent) { _ in }
        let acknowledgementWindow = sheet(over: parent)
        expect(acknowledgementWindow.isSheet && acknowledgementWindow.sheetParent === parent,
               "dialogs use the same native sheet presentation as the Space editor")
        guard let acknowledgementView = acknowledgementWindow.contentView else { fatalError("Dialog content missing") }
        expect(acknowledgementWindow.hasShadow && acknowledgementWindow.animationBehavior == .default,
               "AppKit owns the sheet's shadow and animations")
        expect(acknowledgementView.bounds.width == 450 && acknowledgementView.bounds.height < 400,
               "the panel fits the card rather than covering the browser window")
        let acknowledgementBitmap = bitmap(of: acknowledgementView)
        let face = acknowledgementBitmap.colorAt(x: 15, y: acknowledgementBitmap.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
        let reference = AppDialog(title: "You need at least one space.").prepareWindow()
        let referenceBitmap = bitmap(of: reference.contentView!)
        let referenceFace = referenceBitmap.colorAt(x: 15, y: referenceBitmap.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
        expect(abs(face.redComponent - referenceFace.redComponent) < 0.025 && abs(face.blueComponent - referenceFace.blueComponent) < 0.025,
               "the parent window's dim must not change the card's colors")
        reference.close()
        let buttonPoint = blueButtonCenter(in: acknowledgementBitmap, view: acknowledgementView)
        let hit = acknowledgementView.hitTest(buttonPoint)
        expect(hit != nil, "the sheet content receives pointer events")
        acknowledgementWindow.close()

        for code: UInt16 in [36, 53, 76] {
            let dialog = AppDialog.easelDeletion()
            var responses: [NSApplication.ModalResponse] = []
            dialog.present(over: parent) { responses.append($0) }
            let window = sheet(over: parent)
            expect(window.sheetParent === parent, "Easel deletion is attached to its source window")
            expect(window.animationBehavior == .default, "Easel deletion keeps native sheet animations")
            expect(window.canBecomeKey, "the dialog can receive keyboard input")
            window.sendEvent(key(code, window: window))
            expect(window.isDismissing, "answering ends the native sheet session")
            expect(responses == [code == 53 ? .alertSecondButtonReturn : .alertFirstButtonReturn], "Return and Escape keep the original response indices")
            expect(parent.attachedSheet == nil, "answering detaches the sheet")
            window.close()
            expect(responses.count == 1, "a completion runs exactly once")
        }

        let rename = AppDialog(title: "Rename your Profile", actions: [DialogAction("Save"), .cancel], input: "", requiresInput: true, icon: .none)
        var renamed: NSApplication.ModalResponse?
        rename.present(over: parent) { renamed = $0 }
        let renameWindow = sheet(over: parent)
        let inputContainer = findInputContainer(in: renameWindow.contentView)
        expect(inputContainer != nil, "input dialogs host a native AppKit input field outside the scroll view")
        if let inputContainer {
            renameWindow.makeFirstResponder(inputContainer.field)
            expect(inputContainer.field.currentEditor() != nil, "focusing the input field opens its text editor for typing and paste")
            inputContainer.field.currentEditor()?.insertText("https://example.com/feed.xml")
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: inputContainer.field)
            expect(rename.input == "https://example.com/feed.xml", "typing or pasting into the field updates dialog.input")
            rename.input = ""
        }
        renameWindow.sendEvent(key(36, window: renameWindow))
        expect(renamed == nil && renameWindow.isVisible, "empty names cannot submit")
        rename.input = "Work"
        renameWindow.sendEvent(key(36, window: renameWindow))
        expect(renamed == .alertFirstButtonReturn && rename.input == "Work", "the edited text survives dismissal")

        let profile = AppDialog(title: "Change Profile", actions: [DialogAction("Change Profile"), .cancel], suppressionTitle: "Don’t ask again")
        var suppressed = false
        profile.present(over: parent) { _ in suppressed = profile.isSuppressed }
        profile.isSuppressed = true
        profile.select(0)
        expect(suppressed, "the suppression choice is available in the completion")

        checkShareWarning(over: parent)
        checkExtensionInstallSheet(over: parent)
        checkPasswordSaveSheet(over: parent)
        checkPasswordSaveSheetOnChildPanel(over: parent)
        checkExtensionInstallSheetOnChildPanel(over: parent)

        let confirmation = AppDialog(title: "Quit Cra?", actions: [DialogAction("Quit"), .cancel])
        RunLoop.current.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated {
                expect(sheet(over: parent).sheetParent === parent, "a synchronous confirmation also uses a native sheet")
                confirmation.select(1)
            }
        }
        expect(confirmation.runModal(over: parent) == .alertSecondButtonReturn, "a synchronous sheet returns Cancel after native dismissal")
        expect(parent.attachedSheet == nil, "the synchronous sheet leaves no attached modal behind")
        checkQuitKeyAgain(over: parent)

        let externallyDismissed = AppDialog(title: "Rename your Profile", actions: [DialogAction("Save"), .cancel], input: "Work")
        var externalResponse: NSApplication.ModalResponse?
        externallyDismissed.present(over: parent) { externalResponse = $0 }
        parent.endSheet(sheet(over: parent))
        expect(externalResponse == .abort, "native dismissal without a button cancels the operation")

        var dismissCustom: (() -> Void)?
        expect(DialogPanel.present(over: parent) { close in
            dismissCustom = close
            return Text("Profile settings").frame(width: 450, height: 338)
        }, "custom profile and URL views use the same sheet presenter")
        let customPanel = sheet(over: parent)
        expect(customPanel.contentView?.bounds.size == NSSize(width: 450, height: 338), "custom content keeps its measured size")
        expect(!DialogPanel.present(over: parent) { _ in Text("Duplicate") }, "custom content cannot replace an open sheet")
        dismissCustom?()
        expect(parent.attachedSheet == nil && !customPanel.isVisible, "closing custom content dismisses the native sheet")
        dismissCustom = nil

        let permission = AppDialog(title: "example.com wants to use your camera", actions: [DialogAction("Allow"), DialogAction("Block", role: .cancel)])
        var permissionResponse: NSApplication.ModalResponse?
        permission.present(over: parent) { permissionResponse = $0 }
        let permissionWindow = sheet(over: parent)
        var duplicateResponse: NSApplication.ModalResponse?
        AppDialog(title: "Another request").present(over: parent) { duplicateResponse = $0 }
        expect(duplicateResponse == .abort, "a duplicate request completes without replacing the first")
        expect(sheet(over: parent) === permissionWindow, "the original request stays visible")
        let permissionSize = permissionWindow.frame.size
        parent.setFrame(NSRect(x: -9900, y: -9900, width: 1100, height: 800), display: true)
        expect(permissionWindow.sheetParent === parent && permissionWindow.frame.size == permissionSize,
               "AppKit keeps the card attached without stretching it on parent resize")
        parent.close()
        expect(permissionResponse == .abort && !permissionWindow.isVisible, "closing the parent denies a pending permission")

        let modal = AppDialog(title: "Cra is still open", actions: [DialogAction("Try Again"), DialogAction("Force Quit", role: .destructive), .cancel])
        let modalWindow = modal.prepareWindow()
        modalWindow.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        expect(modalWindow.contentView?.bounds.width == 450 && modalWindow.hasShadow,
               "a standalone panel fits its card and uses the system shadow")
        RunLoop.current.perform(inModes: [.modalPanel]) { MainActor.assumeIsolated { modal.select(1) } }
        expect(modal.runModal(over: nil) == .alertSecondButtonReturn, "a standalone modal returns its selected action")
        expect(!modalWindow.isVisible, "the standalone modal closes after a response")

        let autoClosing = AppDialog(title: "An older Cra is still open")
        let autoClosingWindow = autoClosing.prepareWindow()
        autoClosingWindow.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        RunLoop.current.perform(inModes: [.modalPanel]) { NSApp.stopModal(withCode: .OK) }
        expect(autoClosing.runModal(over: nil) == .OK, "the old-copy timer can stop the modal without a button press")
        expect(!autoClosingWindow.isVisible, "external modal dismissal also removes the window")

        let error = AppDialog(error: NSError(domain: "DialogTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not save", NSLocalizedRecoverySuggestionErrorKey: "Try another folder."]))
        expect(error.title == "Could not save" && error.message == "Try another folder.", "errors keep their description and recovery advice")
        let errorWindow = error.prepareWindow()
        errorWindow.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        RunLoop.current.perform(inModes: [.modalPanel]) { MainActor.assumeIsolated { errorWindow.sendEvent(key(53, window: errorWindow)) } }
        expect(error.runModal(over: nil) == .alertFirstButtonReturn, "Escape acknowledges a one-button error")
        print("Dialogs: \(checks) checks passed")
    }

    /// A panel whose content is drawn in another window (the floating sidebar in the browser window) hangs a sheet asked
    /// from it on that window, and the sheet still counts as asked from the sidebar, which keeps it out under the dim
    /// (#1519). Asked over the window, it hung there as any sheet does and sent the sidebar away (#1841's rule).
    @MainActor
    private static func checkPanelDrawnInAnotherWindow() {
        let browser = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700),
                               styleMask: [.titled], backing: .buffered, defer: false)
        browser.isReleasedWhenClosed = false
        let panel = DrawnElsewherePanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 600), styleMask: [.borderless],
                                        backing: .buffered, defer: false)
        panel.drawnIn = browser
        expect(DialogPanel.host(for: panel) === browser, "a panel drawn in the browser window hands its sheets to that window")
        let sheet = DialogPanel(over: panel, content: Text("Delete?"))
        expect(sheet.askedFromSidebar, "a sheet asked from a panel drawn in the window counts as asked from the sidebar")
        let plain = DialogPanel(over: browser, content: Text("Quit?"))
        expect(!plain.askedFromSidebar, "a sheet asked over the window itself doesn't")
        panel.drawnIn = nil
        expect(DialogPanel.host(for: panel) === panel, "drawn in no other window, the panel keeps its own sheets")
    }

    @MainActor
    private static func checkEaselDeletion() {
        let dialog = AppDialog.easelDeletion()
        expect(dialog.title == "Are you sure you want to delete this Easel?", "Easel deletion uses Arc's title")
        expect(dialog.message == "Doing so will delete the Easel permanently.", "Easel deletion explains permanence")
        expect(dialog.icon == .mark && dialog.width == 450, "Easel deletion uses the branded dialog card")
        expect(dialog.actions.buttons.map(\.title) == ["Delete", "Cancel"], "Easel deletion offers Delete and Cancel")
        expect(dialog.actions.buttons[0].role == .destructive, "Delete uses the destructive button style")
        expect(dialog.actions.trailingOrder == [1, 0], "Cancel precedes Delete visually")
        expect(dialog.actions.key(at: 0) == "↩" && dialog.actions.key(at: 1) == "ESC", "Easel deletion shows its keyboard shortcuts")
        for code: UInt16 in [36, 53, 76] {
            let window = AppDialog.easelDeletion().prepareWindow()
            window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            expect(window.contentView?.bounds.width == 450, "Easel deletion fits its card")
            expect(window.handleKey?(key(code, window: window)) == true, "Easel deletion handles Return, Escape and keypad Enter")
            expect(window.isDismissing, "a keyboard choice closes the dialog")
        }
    }

    @MainActor
    private static func checkLocalizedButtonRow() {
        let dialog = AppDialog(title: "Quitter Cra ?", actions: [
            DialogAction("Quitter"), DialogAction("Annuler", role: .cancel),
            DialogAction("Quitter et ne plus demander", role: .secondary)
        ], icon: .application, buttonSpacing: 45.5)
        let window = dialog.prepareWindow()
        defer { window.close() }
        expect((window.contentView?.bounds.width ?? 0) > dialog.width, "the French quit buttons widen the card to keep their margins")
        let english = AppDialog(title: "Quit Cra?", actions: [
            DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)
        ], icon: .application, buttonSpacing: 45.5)
        let arcs = english.prepareWindow()
        defer { arcs.close() }
        expect(arcs.contentView?.bounds.width == 450, "the English Quit card keeps Arc's 450 pt")
    }

    // promise: #876
    /// The key badges on Arc's Quit sheet (the reporter's 2x capture of Arc, 27 Nov 2026): ESC 35 × 20 pt,
    /// ↩ 28 × 20 pt with the return glyph (12 × 10.5 pt of ink) in its middle. Cra's ↩ was a text arrow
    /// 1.25 pt above the middle of a 27 × 19 pt badge.
    @MainActor
    private static func checkKeyBadges() {
        let window = AppDialog(title: "Quit Cra?", actions: [DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)],
                               icon: .application, buttonSpacing: 49.5, buttonOutset: 10.5).prepareWindow()
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        guard let view = window.contentView else { fatalError("Dialog content missing") }
        // At 2x, as the Arc capture was, whatever display the test runs on: a point is two pixels, so half a point shows.
        view.window?.colorSpace = .sRGB
        view.layoutSubtreeIfNeeded()
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                           bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("Dialog bitmap missing") }
        image.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: image)
        let scale: CGFloat = 2
        func near(_ c: NSColor, _ hex: (Int, Int, Int)) -> Bool {
            abs(c.redComponent * 255 - CGFloat(hex.0)) < 6 && abs(c.greenComponent * 255 - CGFloat(hex.1)) < 6 && abs(c.blueComponent * 255 - CGFloat(hex.2)) < 6
        }
        // The rows that hold at least `run` pixels of a colour, then the columns filled through most of those rows: a
        // badge's fill, not the pixels round a button's outline or a title's letters that blend to the same colour.
        func box(in area: (Int, Int, Int, Int)? = nil, run: Int = 1, _ match: (NSColor) -> Bool) -> (Int, Int, Int, Int)? {
            let (x0, y0, x1, y1) = area ?? (0, 0, image.pixelsWide - 1, image.pixelsHigh - 1)
            // The raw components, as the window's sRGB draws them (the rep calls them calibrated RGB).
            var hits = Set<Int>()
            for y in y0...y1 { for x in x0...x1 { if let c = image.colorAt(x: x, y: y), match(c) { hits.insert(y * image.pixelsWide + x) } } }
            let ys = (y0...y1).filter { y in (x0...x1).filter { hits.contains(y * image.pixelsWide + $0) }.count >= run }
            guard let minY = ys.min(), let maxY = ys.max() else { return nil }
            let xs = (x0...x1).filter { x in ys.filter { hits.contains($0 * image.pixelsWide + x) }.count * 2 >= ys.count }
            guard let minX = xs.min(), let maxX = xs.max() else { return nil }
            return (minX, minY, maxX, maxY)
        }
        func size(_ b: (Int, Int, Int, Int)) -> CGSize { CGSize(width: CGFloat(b.2 - b.0 + 1) / scale, height: CGFloat(b.3 - b.1 + 1) / scale) }
        // The badges' fills (#464DFB on Quit, #4E4C77 on Cancel); the stroke round Quit's is lighter, so its fill sits 1 pt in.
        guard let quit = box(run: Int(8 * scale), { near($0, (0x46, 0x4D, 0xFB)) }), let esc = box(run: Int(8 * scale), { near($0, (0x4E, 0x4C, 0x77)) }) else {
            fatalError("Quit's and Cancel's key badges are missing")
        }
        let quitBadge = size(quit), escBadge = size(esc)
        expect(abs(quitBadge.width + 2 - 28) <= 0.5 && abs(quitBadge.height + 2 - 20) <= 0.5, "Quit's ↩ badge is Arc's 28 × 20 pt, not \(quitBadge)")
        expect(abs(escBadge.width - 35) <= 0.5 && abs(escBadge.height - 20) <= 0.5, "Cancel's ESC badge is Arc's 35 × 20 pt, not \(escBadge)")
        var glyphBox: (Int, Int, Int, Int)?
        for y in quit.1...quit.3 { for x in quit.0...quit.2 {
            guard let c = image.colorAt(x: x, y: y), c.redComponent > 0.8, c.greenComponent > 0.8 else { continue }
            glyphBox = glyphBox.map { (min($0.0, x), min($0.1, y), max($0.2, x), max($0.3, y)) } ?? (x, y, x, y)
        } }
        guard let glyph = glyphBox else { fatalError("The ↩ glyph is missing") }
        let ink = size(glyph)
        expect(ink.width >= 11.5 && ink.width <= 13.5 && ink.height >= 10 && ink.height <= 12, "the ↩ glyph is Arc's return glyph, about 12 × 10.5 pt, not \(ink)")
        let dy = (CGFloat(glyph.1 + glyph.3) - CGFloat(quit.1 + quit.3)) / 2 / scale
        let dx = (CGFloat(glyph.0 + glyph.2) - CGFloat(quit.0 + quit.2)) / 2 / scale
        expect(abs(dy) <= 0.5 && abs(dx) <= 0.5, "the ↩ sits in the middle of its badge, not \(dx) pt across and \(dy) pt down")
        window.close()
    }

    // promise: #876
    /// The ↩ sits in the middle of its key on a 1x screen as well as on Retina. Arc's 11 pt symbol is 15 pt wide, so
    /// centred in the Quit sheet's 28 pt key it starts at 6.5 pt: a 1x screen rounds that down, and its 1x glyph
    /// lands a further half point left, so CI's 1x runner saw the ↩ a point left of the middle. Both keys Cra draws
    /// it in, 28 pt (dialogs) and 27 pt (Edit Pinned URL), at both scales.
    @MainActor
    private static func checkReturnGlyphAtEveryScale() {
        for badge in [CGSize?.none, CGSize(width: 27, height: 20)] {
            for displayScale: CGFloat in [1, 2] {
                let host = NSHostingView(rootView: DialogButton(title: "Quit", key: "↩", enabled: true, style: .accent, badge: badge) {}
                    .environment(\.displayScale, displayScale).environment(\.colorScheme, .dark))
                // In an sRGB window, as checkKeyBadges reads it, drawn into a 2x bitmap on any display.
                let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: host.fittingSize),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.colorSpace = .sRGB
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                let scale: CGFloat = 2
                guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale), pixelsHigh: Int(host.bounds.height * scale),
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("Button bitmap missing") }
                image.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: image)
                defer { window.close() }
                var glyph: (Int, Int, Int, Int)?
                func grow(_ box: (Int, Int, Int, Int)?, _ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
                    box.map { (min($0.0, x), min($0.1, y), max($0.2, x), max($0.3, y)) } ?? (x, y, x, y)
                }
                // The key's fill (#464DFB): the rows holding at least 8 pt of it, then the columns filled through most of
                // those rows, not the button's anti-aliased outline that blends to the same colour.
                var hits = Set<Int>()
                for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide {
                    guard let c = image.colorAt(x: x, y: y) else { continue }
                    if abs(c.redComponent * 255 - 0x46) < 6 && abs(c.greenComponent * 255 - 0x4D) < 6 && abs(c.blueComponent * 255 - 0xFB) < 6 { hits.insert(y * image.pixelsWide + x) }
                } }
                let rows = (0..<image.pixelsHigh).filter { y in (0..<image.pixelsWide).filter { hits.contains(y * image.pixelsWide + $0) }.count >= Int(8 * scale) }
                let columns = (0..<image.pixelsWide).filter { x in rows.filter { hits.contains($0 * image.pixelsWide + x) }.count * 2 >= rows.count }
                let key = rows.isEmpty || columns.isEmpty ? nil : (columns.min()!, rows.min()!, columns.max()!, rows.max()!)
                guard let fill = key else { fatalError("The ↩ key is missing at \(displayScale)x") }
                for y in fill.1...fill.3 { for x in fill.0...fill.2 {
                    guard let c = image.colorAt(x: x, y: y), c.redComponent > 0.8, c.greenComponent > 0.8 else { continue }
                    glyph = grow(glyph, x, y)
                } }
                guard let ink = glyph else { fatalError("The ↩ glyph is missing at \(displayScale)x") }
                let dx = (CGFloat(ink.0 + ink.2) - CGFloat(fill.0 + fill.2)) / 2 / scale
                let dy = (CGFloat(ink.1 + ink.3) - CGFloat(fill.1 + fill.3)) / 2 / scale
                expect(abs(dx) <= 0.5 && abs(dy) <= 0.5,
                       "the ↩ sits in the middle of its \(badge?.width ?? 28) pt key at \(displayScale)x, not \(dx) pt across and \(dy) pt down")
            }
        }
    }

    // promise: #990
    /// With the app in Light mode the Quit sheet is Arc's light one (the reporter's 2x capture of Arc, 30 Nov 2026): a
    /// #FAFBFF card, Cancel white with a light grey ESC key (#E5E5E5), and Quit still blue. Cra drew it dark navy (#161C2F)
    /// in both appearances. Back in Dark mode, the same sheet is dark again.
    @MainActor
    private static func checkLightSheet() {
        func render() -> NSBitmapImageRep {
            let window = AppDialog(title: "Quit Cra?", actions: [DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)],
                                   icon: .application, buttonSpacing: 49.5, buttonOutset: 10.5).prepareWindow()
            window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            guard let view = window.contentView else { fatalError("Dialog content missing") }
            // As checkKeyBadges draws it: the window's sRGB into a plain RGB bitmap, read as raw components.
            view.window?.colorSpace = .sRGB
            view.layoutSubtreeIfNeeded()
            guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2),
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                               bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("Dialog bitmap missing") }
            image.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: image)
            window.close()
            return image
        }
        func count(_ image: NSBitmapImageRep, _ hex: (Int, Int, Int)) -> Int {
            var n = 0
            for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide {
                guard let c = image.colorAt(x: x, y: y) else { continue }
                if abs(c.redComponent * 255 - CGFloat(hex.0)) < 3 && abs(c.greenComponent * 255 - CGFloat(hex.1)) < 3
                    && abs(c.blueComponent * 255 - CGFloat(hex.2)) < 3 { n += 1 }
            } }
            return n
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        let light = render()
        // The card's empty top right, clear of the icon, the title and the sheet's edge.
        func cardColor(_ image: NSBitmapImageRep) -> NSColor {
            image.colorAt(x: image.pixelsWide * 4 / 5, y: image.pixelsHigh / 6)!
        }
        let card = cardColor(light)
        expect(abs(card.redComponent * 255 - 0xFA) < 3 && abs(card.greenComponent * 255 - 0xFB) < 3 && abs(card.blueComponent * 255 - 0xFF) < 3,
               "in Light mode the sheet's card is Arc's #FAFBFF, not \(card)")
        let pixels = light.pixelsWide * light.pixelsHigh / 1000
        expect(count(light, (0xE5, 0xE5, 0xE5)) > pixels, "in Light mode Cancel's ESC key is Arc's light grey #E5E5E5")
        expect(count(light, (0x32, 0x39, 0xFB)) > pixels, "in Light mode Quit stays Arc's blue")
        expect(count(light, (0x16, 0x1C, 0x2F)) == 0, "nothing of the dark card is left in Light mode")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let dark = render()
        let darkCard = cardColor(dark)
        expect(abs(darkCard.redComponent * 255 - 0x16) < 3 && abs(darkCard.greenComponent * 255 - 0x1C) < 3 && abs(darkCard.blueComponent * 255 - 0x2F) < 3,
               "in Dark mode the sheet keeps Arc's dark card #161C2F, not \(darkCard)")
    }

    // promise: #356
    /// Arc's share warning (Share Folder…, Share N Items…): Return copies the link, Escape doesn't, and the
    /// "Never show me this again." choice reaches the completion. Arc's older sheet: 560 × 308 pt.
    @MainActor
    private static func checkShareWarning(over parent: NSWindow) {
        for code: UInt16 in [36, 53] {
            let share = AppDialog.shareLink()
            var answer: (NSApplication.ModalResponse, Bool)?
            share.present(over: parent) { answer = ($0, share.isSuppressed) }
            let window = sheet(over: parent)
            expect(window.contentView?.bounds.size == NSSize(width: 560, height: 308), "the share warning has Arc's size")
            share.isSuppressed = code == 36
            window.sendEvent(key(code, window: window))
            window.close()
            expect(answer?.0 == (code == 36 ? .alertFirstButtonReturn : .alertSecondButtonReturn) && answer?.1 == (code == 36),
                   "Return copies the share link and Escape cancels")
        }
    }

    // promise: #998
    /// Cra's install sheet (Arc 1.176.0's dialog with Dia's "It can:" box): only a plain install is Cra's to ask, Add
    /// Extension stays off for Chromium's half second (Return too), then answers yes; Cancel, Escape and the window
    /// closing answer no, each once. With permissions the box is drawn; without, Arc's line and no box.
    @MainActor
    private static func checkExtensionInstallSheet(over parent: NSWindow) {
        let clock = ManualScheduler()
        let prompts = ExtensionInstallPrompts(clock: clock)
        let lines: [ExtensionInstallAsk.Permission] = [.init("Read and change all your data on all websites"), .init("Display notifications"),
                                                       .init("Manage your downloads")]
        var answers: [Bool] = []
        expect(prompts.offer(ExtensionInstallAsk(kind: .reEnable, name: "Snake"), icon: nil, over: parent) { answers.append($0) } == nil
               && parent.attachedSheet == nil, "a prompt to turn an extension back on stays Chromium's")
        expect(prompts.offer(ExtensionInstallAsk(name: "Snake", extras: ["siteAccess"]), icon: nil, over: parent) { answers.append($0) } == nil
               && parent.attachedSheet == nil, "an install with a part the sheet doesn't draw stays Chromium's")
        expect(prompts.readout() == "none", "no sheet reads none")

        guard let snake = prompts.offer(ExtensionInstallAsk(name: "Snake"), icon: nil, over: parent, answer: { answers.append($0) }) else {
            fatalError("a plain install shows Cra's sheet")
        }
        let window = sheet(over: parent)
        expect(snake.title == "Add the “Snake” extension to Cra?" && snake.message == "This extension requires no special permissions." && snake.list == nil,
               "with no permissions the sheet says Arc's line")
        expect(snake.actions.buttons.map(\.title) == ["Add Extension", "Cancel"] && snake.actions.key(at: 0) == "↩" && snake.actions.key(at: 1) == "ESC",
               "Add Extension takes Return and Cancel Escape")
        expect(prompts.readout().contains("message=This extension requires no special permissions. add=off"), "Add Extension starts off: \(prompts.readout())")
        expect(prompts.offer(ExtensionInstallAsk(name: "Claude"), icon: nil, over: parent) { answers.append($0) } == nil,
               "a second prompt while a sheet is up is left to Chromium")
        window.sendEvent(key(36, window: window))
        clock.advance(by: 0.49)
        window.sendEvent(key(36, window: window))
        expect(answers.isEmpty && !window.isDismissing, "Return does nothing before Chromium's half second is up")
        clock.advance(by: 0.01)
        expect(prompts.readout().contains("add=on"), "Add Extension comes on after half a second")
        window.sendEvent(key(36, window: window))
        expect(answers == [true] && parent.attachedSheet == nil && prompts.readout() == "none", "then Return adds the extension")

        _ = prompts.offer(ExtensionInstallAsk(name: "Snake"), icon: nil, over: parent) { answers.append($0) }
        let escaped = sheet(over: parent)
        escaped.sendEvent(key(53, window: escaped))
        expect(answers == [true, false], "Escape cancels at once, held or not")
        let cancelled = prompts.offer(ExtensionInstallAsk(name: "Snake"), icon: nil, over: parent) { answers.append($0) }
        cancelled?.select(1)
        expect(answers == [true, false, false], "Cancel answers no")

        let other = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.orderBack(nil)
        _ = prompts.offer(ExtensionInstallAsk(name: "Snake"), icon: nil, over: other) { answers.append($0) }
        other.close()
        expect(answers == [true, false, false, false], "closing the window under the sheet answers no, once")

        // Drawn: Dia's box (DialogPalette.listFill on the card) only when there are lines, and Arc's arrow in both.
        func pixels(_ dialog: AppDialog, _ rgb: RGB) -> Int {
            let window = dialog.prepareWindow()
            window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            defer { window.close() }
            let image = bitmap(of: window.contentView!)
            var n = 0
            // The raw components, as the window's sRGB draws them (checkKeyBadges reads them the same way).
            for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide {
                guard let c = image.colorAt(x: x, y: y) else { continue }
                if abs(c.redComponent - rgb.r) * 255 < 2 && abs(c.greenComponent - rgb.g) * 255 < 2 && abs(c.blueComponent - rgb.b) * 255 < 2 { n += 1 }
            } }
            return n
        }
        func install(_ lines: [ExtensionInstallAsk.Permission]) -> AppDialog {
            ExtensionInstallPrompts.sheet(for: ExtensionInstallAsk(name: "Claude", permissions: lines), icon: nil)
        }
        let palette = DialogPalette.dark
        let boxed = pixels(install(lines), palette.listFill), plain = pixels(install([]), palette.listFill)
        // The placeholder icon is drawn on the same fill, so both have some; the box adds a card-wide band.
        expect(boxed > plain + 10_000, "three permissions draw Dia's box: \(boxed) pixels of its fill against \(plain)")
        expect(pixels(install([]), palette.arrow) > 40, "the arrow is drawn in Arc's #575B6B")
    }

    // promise: #1513
    /// Arc's save-password sheet: "Save password for <host>?" over the key tile, Never on this site at the left, No (Esc)
    /// and Save (Return) at the right. Return saves, Escape is No, Never on this site blocks the site, and the window
    /// closing under it (or Chromium taking the prompt back) is no answer; each answers once. A window with a sheet up
    /// leaves the prompt to Chromium.
    @MainActor
    private static func checkPasswordSaveSheet(over parent: NSWindow) {
        let prompts = PasswordSavePrompts()
        var answers: [PasswordSavePrompt.Answer] = []
        expect(prompts.readout() == "none", "no sheet reads none")
        guard let dialog = prompts.offer(PasswordSavePrompt(host: "the-internet.herokuapp.com"), over: parent, answer: { answers.append($0) }) else {
            fatalError("a save prompt shows Cra's sheet")
        }
        let window = sheet(over: parent)
        expect(dialog.title == "Save password for the-internet.herokuapp.com?" && dialog.message == "That way, it’ll be auto-filled next time"
               && dialog.icon == .passwordKey, "the sheet says Arc's words over the key tile")
        expect(prompts.readout().contains("buttons=Never on this site|No|Save"), "Never on this site at the left, Save last: \(prompts.readout())")
        expect(dialog.actions.key(at: 0) == "↩" && dialog.actions.key(at: 1) == "ESC", "Save takes Return and No Escape")
        expect(prompts.offer(PasswordSavePrompt(host: "b.test"), over: parent) { answers.append($0) } == nil,
               "a second prompt while a sheet is up is left to Chromium")
        window.sendEvent(key(36, window: window))
        expect(answers == [.save] && parent.attachedSheet == nil && prompts.readout() == "none", "Return saves")

        _ = prompts.offer(PasswordSavePrompt(host: "a.test"), over: parent) { answers.append($0) }
        let escaped = sheet(over: parent)
        escaped.sendEvent(key(53, window: escaped))
        expect(answers == [.save, .notNow], "Escape is No")
        prompts.offer(PasswordSavePrompt(host: "a.test"), over: parent) { answers.append($0) }?.select(2)
        expect(answers == [.save, .notNow, .never], "Never on this site blocks the site")
        prompts.offer(PasswordSavePrompt(host: "a.test"), over: parent) { answers.append($0) }?.close()
        expect(answers == [.save, .notNow, .never, .dismissed] && parent.attachedSheet == nil,
               "taken back by Chromium, the sheet goes with no answer")

        let other = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.orderBack(nil)
        _ = prompts.offer(PasswordSavePrompt(host: "a.test"), over: other) { answers.append($0) }
        other.close()
        expect(answers == [.save, .notNow, .never, .dismissed, .dismissed], "closing the window under the sheet is no answer, once")
    }

    @MainActor
    private static func checkPasswordSaveSheetOnChildPanel(over host: NSWindow) {
        let child = NSPanel(contentRect: NSRect(x: -9900, y: -9900, width: 420, height: 320),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        host.addChildWindow(child, ordered: .above)
        defer { host.removeChildWindow(child); child.close() }
        let prompts = PasswordSavePrompts()
        var firstAnswers: [PasswordSavePrompt.Answer] = [], childAnswers: [PasswordSavePrompt.Answer] = []
        guard let first = prompts.offer(PasswordSavePrompt(host: "first.test"), over: host, answer: { firstAnswers.append($0) }) else {
            fatalError("a save prompt on the host shows Cra's sheet")
        }
        let firstSheet = sheet(over: host)
        expect(child.attachedSheet == nil && DialogPanel.host(for: child) === host, "a child panel has no sheet of its own")
        expect(prompts.offer(PasswordSavePrompt(host: "second.test"), over: child, answer: { childAnswers.append($0) }) == nil,
               "a child panel leaves the prompt to Chromium when its host already has a sheet")
        expect(childAnswers.isEmpty && prompts.readout().contains("first.test") && host.attachedSheet === firstSheet,
               "declining a child panel prompt neither answers it nor clobbers the host's sheet")
        first.close()
        expect(firstAnswers == [.dismissed] && host.attachedSheet == nil, "the host's sheet still closes once")
        guard let overChild = prompts.offer(PasswordSavePrompt(host: "child.test"), over: child, answer: { childAnswers.append($0) }) else {
            fatalError("a child panel whose host has no sheet can present a save prompt")
        }
        expect(sheet(over: host).sheetParent === host, "the child panel's prompt hangs on its host")
        overChild.close()
        expect(childAnswers == [.dismissed] && host.attachedSheet == nil, "closing it answers once")
    }

    /// A page in a panel (a Peek) asks for an install: its sheet hangs on the browser window, so with one up there the
    /// question is left to Chromium, unanswered.
    @MainActor
    private static func checkExtensionInstallSheetOnChildPanel(over host: NSWindow) {
        let child = NSPanel(contentRect: NSRect(x: -9900, y: -9900, width: 420, height: 320),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        host.addChildWindow(child, ordered: .above)
        defer { host.removeChildWindow(child); child.close() }
        let prompts = ExtensionInstallPrompts(clock: ManualScheduler())
        var hostAnswers: [Bool] = [], childAnswers: [Bool] = []
        guard let first = prompts.offer(ExtensionInstallAsk(name: "Snake"), icon: nil, over: host, answer: { hostAnswers.append($0) }) else {
            fatalError("an install on the host shows Cra's sheet")
        }
        expect(prompts.offer(ExtensionInstallAsk(name: "Claude"), icon: nil, over: child, answer: { childAnswers.append($0) }) == nil,
               "a panel leaves the install to Chromium when its host already has a sheet")
        expect(childAnswers.isEmpty && prompts.readout().contains("Snake"), "that is no answer, and the host's sheet is still the one shown")
        first.close()
        guard let second = prompts.offer(ExtensionInstallAsk(name: "Claude"), icon: nil, over: child, answer: { childAnswers.append($0) }) else {
            fatalError("a panel whose host has no sheet shows Cra's sheet")
        }
        expect(sheet(over: host).sheetParent === host, "the panel's install question hangs on its host")
        second.close()
        expect(hostAnswers == [false] && childAnswers == [false] && host.attachedSheet == nil, "closing each answers no, once")
    }

    // promise: #2320
    /// Arc's sheet before Clear Archive: its words over the archive box's tile, Clear Archive red on Return, Cancel on Escape.
    @MainActor
    private static func checkArchiveClearing() {
        let dialog = AppDialog.archiveClearing()
        expect(dialog.title == "Are you sure you’d like to Clear Archive?" && dialog.message == "This action is permanent."
               && dialog.icon == .archive, "Clear Archive asks in Arc's words over the archive box")
        expect(dialog.actions.buttons.map(\.title) == ["Clear Archive", "Cancel"] && dialog.actions.buttons[0].role == .destructive
               && dialog.actions.key(at: 0) == "↩" && dialog.actions.key(at: 1) == "ESC", "Return clears and Escape keeps the archive")
    }

    @MainActor
    private static func snapshots(in directory: String) throws {
        let examples: [(String, AppDialog)] = [
            ("delete-easel", .easelDeletion()),
            ("clear-archive", .archiveClearing()),
            ("delete-space", AppDialog(title: "Delete your “Work main” Space?", message: "This will archive all the tabs and folders inside it.",
                                       actions: [DialogAction("Delete", role: .destructive), .cancel])),
            ("rename-profile", AppDialog(title: "Rename your Profile", message: "This won’t affect the names of any of the Spaces associated with this Profile.",
                                         actions: [DialogAction("Save"), .cancel], input: "Work", requiresInput: true,
                                         icon: .none, width: 496, buttonSpacing: 30)),
            ("quit", AppDialog(title: "Quit Cra?", actions: [DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)],
                               icon: .application, buttonSpacing: 49.5, buttonOutset: 10.5)),
            ("long-message", AppDialog(title: "Move these spaces to their Arc profiles?", message: Array(repeating: "Work → Work Profile", count: 80).joined(separator: "\n"),
                                       actions: [DialogAction("Move and Restart"), .cancel])),
            ("last-space", AppDialog(title: "You need at least one space.")),
            ("quit-fr", AppDialog(title: "Quitter Cra ?", actions: [DialogAction("Quitter"), DialogAction("Annuler", role: .cancel),
                                                                      DialogAction("Quitter et ne plus demander", role: .secondary)],
                                  icon: .application, buttonSpacing: 49.5, buttonOutset: 10.5)),
            ("share-link", .shareLink()),
            ("share-link-ticked", { let d = AppDialog.shareLink(); d.isSuppressed = true; return d }()),
            ("extension-install", ExtensionInstallPrompts.sheet(for: ExtensionInstallAsk(name: "Snake"), icon: nil)),
            ("extension-install-permissions", ExtensionInstallPrompts.sheet(for: ExtensionInstallAsk(name: "Claude", permissions: [
                .init("Access the page debugger backend"), .init("Read and change all your data on all websites"), .init("Display notifications"),
                .init("Manage your downloads")]), icon: nil)),
            ("password-save", PasswordSavePrompts.sheet(for: PasswordSavePrompt(host: "the-internet.herokuapp.com")))
        ]
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, dialog) in examples {
            let window = dialog.prepareWindow()
            window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            guard let view = window.contentView else { fatalError("Dialog content missing") }
            let bitmap = bitmap(of: view)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Dialog PNG missing") }
            try png.write(to: folder.appendingPathComponent(name + ".png"))
            window.close()
        }
    }

    @MainActor
    private static func bitmap(of view: NSView) -> NSBitmapImageRep {
        // Keep fixed RGB assertions independent of the monitor's ICC profile.
        view.window?.colorSpace = .sRGB
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Dialog bitmap missing") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    @MainActor
    private static func blueButtonCenter(in bitmap: NSBitmapImageRep, view: NSView) -> NSPoint {
        var minX = bitmap.pixelsWide, maxX = 0, minY = bitmap.pixelsHigh, maxY = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.blueComponent > 0.8, color.redComponent < 0.4, color.greenComponent < 0.4 else { continue }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard minX < maxX, minY < maxY else { fatalError("The acknowledgement button must remain bright blue above the dim") }
        let x = CGFloat(minX + maxX) / 2 * view.bounds.width / CGFloat(bitmap.pixelsWide)
        let y = CGFloat(minY + maxY) / 2 * view.bounds.height / CGFloat(bitmap.pixelsHigh)
        return NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y)
    }

    @MainActor
    private static func sheet(over parent: NSWindow) -> DialogPanel {
        guard let window = parent.attachedSheet as? DialogPanel else {
            fatalError("Native dialog sheet missing")
        }
        return window
    }

    /// ⌘Q again while "Quit Cra?" runs modal answers Quit, as Arc's "Quit Arc?" takes it; the Quit menu item is off
    /// meanwhile, so the sheet reads the key. A held first ⌘Q's auto-repeats don't: the question stays for an answer.
    @MainActor
    private static func checkQuitKeyAgain(over parent: NSWindow) {
        func commandQ(_ window: NSWindow, repeat: Bool) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1, windowNumber: window.windowNumber,
                             context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: `repeat`, keyCode: 12)!
        }
        let quit = AppDialog(title: "Quit Cra?", actions: [DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)],
                             icon: .application, buttonSpacing: 45.5)
        quit.firstButtonKey = { $0.modifierFlags.contains(.command) && $0.charactersIgnoringModifiers == "q" }
        RunLoop.current.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated {
                let window = sheet(over: parent)
                expect(window.handleKey?(commandQ(window, repeat: true)) == false && !window.isDismissing,
                       "a held ⌘Q's auto-repeat leaves Quit Cra? open")
                expect(window.handleKey?(commandQ(window, repeat: false)) == true, "⌘Q again is the sheet's to answer")
            }
        }
        expect(quit.runModal(over: parent) == .alertFirstButtonReturn, "⌘Q again while Quit Cra? runs modal answers Quit")
        expect(parent.attachedSheet == nil, "⌘Q's answer takes the sheet down")
    }

    @MainActor
    private static func key(_ code: UInt16, window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                         context: nil, characters: code == 53 ? "\u{1b}" : "\r", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        checks += 1
    }

    @MainActor
    private static func findInputContainer(in view: NSView?) -> DialogInputContainer? {
        guard let view else { return nil }
        if let container = view as? DialogInputContainer { return container }
        for subview in view.subviews {
            if let found = findInputContainer(in: subview) { return found }
        }
        return nil
    }
}

/// A panel drawn in another window, as the floating sidebar's is in the browser window (checkPanelDrawnInAnotherWindow).
private final class DrawnElsewherePanel: NSPanel, DialogHostingPanel {
    weak var drawnIn: NSWindow?
    var dialogHost: NSWindow? { drawnIn }
}
