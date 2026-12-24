import AppKit
import CraEngine

/// Reports the windows a page opens, in front-to-back order, for `cra://debug?pageDialogs=<label>`.
/// These include Cra's native JavaScript sheets, Chromium's dialogs and bubbles, and system pickers.
/// Each line gives the window's placement, title and accessible controls. The scenario can fill a
/// field or press a button through accessibility without sending pointer or keyboard events.
@MainActor
enum PageDialogs {
    /// The windows, front to back. Not `NSApp.orderedWindows`: it leaves panels out, and Chrome's
    /// "Leave site?" alert is one.
    static func windows() -> [NSWindow] {
        frontToBack().filter { w in
            guard w.isVisible, w.alphaValue > 0, !CraEngineRuntime.isPageWindow(w) else { return false }
            let cls = NSStringFromClass(type(of: w))
            if cls == "RenderWidgetPopupWindow" { return true }
            if w is NSColorPanel { return true }
            // The page’s native JavaScript sheet and Chrome’s app-modal "Leave site?" alert.
            if cls == "_NSAlertPanel" { return true }
            // macOS's share picker (navigator.share), a popover from the page's view.
            if cls == "_NSPopoverWindow" { return true }
            return cls == ChromiumDialog.windowClass && w.parent.map { CraEngineRuntime.isPageWindow($0) } == true
        }
    }

    static func readout(_ label: String, page: NSView?, window: NSWindow?, press: String?, fill: [String]?) -> String {
        let pageRect = page.flatMap { v in v.window.map { $0.convertToScreen(v.convert(v.bounds, to: nil)) } }
        let shown = windows()
        var lines = shown.map { line(label, $0, page: pageRect, window: window) }
        lines.append("page dialogs \(label): n=\(shown.count)")
        // A page sheet belongs to a pane-sized child of the browser window. Other panes' sheets
        // stay in the readout so scenarios can check placement, but only the target's can be answered.
        let actionable = shown.filter { dialog in
            guard let pane = dialog.sheetParent, let owner = pane.parent else { return true }
            let centre = CGPoint(x: pane.frame.midX, y: pane.frame.midY)
            return owner === window && pageRect?.contains(centre) == true
        }
        if let fill, let w = actionable.first {
            let fields = elements(in: w.contentView).filter { $0.accessibilityRole() == .textField }
            for (field, text) in zip(fields, fill) {
                if let cell = field as? NSTextFieldCell, (cell.controlView as? NSTextField)?.currentEditor() != nil {
                    // While editing, AppKit accepts replacement through the AX selection.
                    cell.setAccessibilitySelectedTextRange(NSRange(location: 0, length: cell.accessibilityNumberOfCharacters()))
                    cell.setAccessibilitySelectedText(text)
                } else {
                    field.setAccessibilityValue(text)
                }
            }
            lines.append("page dialogs \(label): filled \(min(fields.count, fill.count)) of \(fields.count)")
        }
        if let press {
            let button = actionable.lazy.compactMap { w in elements(in: w.contentView).first { isButton($0, titled: press) } }.first
            button?.accessibilityPerformPress()
            lines.append("page dialogs \(label): \(button == nil ? "no button \(press)" : "pressed \(press)")")
        }
        return lines.joined(separator: "\n")
    }

    private static func line(_ label: String, _ w: NSWindow, page: CGRect?, window: NSWindow?) -> String {
        let cls = NSStringFromClass(type(of: w))
        let kind = w is NSColorPanel ? "colors" : cls == "RenderWidgetPopupWindow" ? "popup" : cls == "_NSAlertPanel" ? "alert"
            : cls == "_NSPopoverWindow" ? "popover" : "chrome"
        let at = PageDialogPlacement.of(w.frame, page: page, window: window?.frame ?? .zero)
        let sheetOnPageWindow = window.map { owner in
            w.isSheet && (w.sheetParent === owner || w.sheetParent?.parent === owner)
        } ?? false
        let all = elements(in: w.contentView)
        let text = all.filter { $0.accessibilityRole() == .staticText }
            .compactMap { ($0.accessibilityValue() as? String) ?? $0.accessibilityLabel() }
            .map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }.filter { !$0.isEmpty }
        let buttons = all.filter { $0.accessibilityRole() == .button }.compactMap { $0.accessibilityTitle() ?? $0.accessibilityLabel() }
            .map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }.filter { !$0.isEmpty }
        let fields = all.filter { $0.accessibilityRole() == .textField }.count
        return "page dialog \(label): \(kind) \(Int(w.frame.width))x\(Int(w.frame.height)) at=\(at.rawValue) front=\(inFront(w) ? 1 : 0)"
            + " text=\(text.joined(separator: "|")) buttons=\(buttons.joined(separator: "|")) fields=\(fields)"
            // How far its middle is from the page's and its top from the page's top, in points (#1513: Arc's chooser 0 0).
            + (page.map { " dx=\(Int((w.frame.midX - $0.midX).rounded())) top=\(Int(($0.maxY - w.frame.maxY).rounded()))" } ?? "")
            // The window's own title: a Chrome bubble's heading ("Cast <site>") sits in its frame, outside the content.
            + " title=\(w.title)" + (sheetOnPageWindow ? " sheet=1" : "")
    }

    /// Whether it is the first of Cra's windows at its centre that shows and takes clicks, on its own macOS Space.
    private static func inFront(_ w: NSWindow) -> Bool {
        let centre = CGPoint(x: w.frame.midX, y: w.frame.midY)
        let first = frontToBack().first {
            $0.isOnActiveSpace == w.isOnActiveSpace && $0.isVisible && $0.alphaValue > 0 && !$0.ignoresMouseEvents && $0.frame.contains(centre)
        }
        return first === w
    }

    /// Cra's windows, panels included, in the window server's order, front first. Every macOS Space's: with another
    /// app in full screen, a test copy's windows are not on the active one.
    private static func frontToBack() -> [NSWindow] {
        var seen = Set<ObjectIdentifier>()
        return (NSWindow.windowNumbers(options: .allSpaces) ?? []).compactMap { number in
            guard let window = NSApp.window(withWindowNumber: number.intValue) else { return nil }
            // AppKit can list only the glass child of a sheet or app-modal alert.
            // The parent owns the controls and occupies that position in the window order.
            let surface = window.parent.flatMap { parent in
                parent.isSheet || parent === NSApp.modalWindow ? parent : nil
            } ?? window
            return seen.insert(ObjectIdentifier(surface)).inserted ? surface : nil
        }
    }

    private static func isButton(_ e: NSAccessibilityProtocol, titled title: String) -> Bool {
        e.accessibilityRole() == .button && (e.accessibilityTitle() == title || e.accessibilityLabel() == title)
    }

    /// The window's accessibility tree, depth first.
    private static func elements(in root: Any?) -> [NSAccessibilityProtocol] {
        var out: [NSAccessibilityProtocol] = []
        func walk(_ element: Any?, _ depth: Int) {
            guard depth < 40, let e = element as? NSAccessibilityProtocol else { return }
            out.append(e)
            for child in e.accessibilityChildren() ?? [] { walk(child, depth + 1) }
        }
        walk(root, 0)
        return out
    }
}
