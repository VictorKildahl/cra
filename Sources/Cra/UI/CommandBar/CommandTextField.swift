import AppKit

/// The command bar's NSTextField with Chrome/Arc-style inline completion: the
/// completed suffix is inserted selected, so typing replaces it and
/// Backspace removes it without re-completing. CommandBarView calls `update`
/// whenever the controller changes.
@MainActor
final class CommandTextField {
    let controller: CommandBarController
    let field: NSTextField
    private let coordinator: Coordinator
    /// A placeholder of the host's own in place of the bar's (the home page keeps its "Search or enter address").
    var placeholderOverride: NSAttributedString? {
        didSet { if let p = placeholderOverride { field.placeholderAttributedString = p } }
    }

    init(controller: CommandBarController) {
        self.controller = controller
        coordinator = Coordinator(controller: controller)
        field = Self.makeField(controller: controller, coordinator: coordinator)
    }

    /// Arc's address panel (#663) types in 13 pt, the full bar in 18; the panel over the developer bar or the toolbar in
    /// the bar's own font (`barFont`: monospaced 12 pt on the developer bar, #663 follow-up).
    func setCompact(_ compact: Bool, barFont: NSFont? = nil) {
        let size: CGFloat = barFont?.pointSize ?? (compact ? CGFloat(SidebarAddressPanel.fontSize) : CommandBarType.fieldSize)
        let font: NSFont = barFont ?? .systemFont(ofSize: size, weight: NSFont.Weight(CommandBarType.fieldWeight))
        guard field.font != font else { return }
        field.font = font
        field.placeholderAttributedString = Self.placeholder(controller.placeholder, size: size)
    }

    /// The field's own cell, whose editor (CommandFieldEditor) is the field's alone.
    private var cell: CommandInputCell? { field.cell as? CommandInputCell }

    /// Arc fills the field's selected text with a colour of the space's theme (its subtitle colour, #2115) or a searched
    /// site's, and leaves the system's highlight colour to the caret (#1759). The editor is the field's alone, so no
    /// other field sees it.
    func setSelectionFill(_ colour: NSColor, ink: NSColor? = nil) {
        guard CommandBarType.fieldSelection != .system, let cell else { return }
        var selection: [NSAttributedString.Key: NSColor] = [.backgroundColor: colour]
        selection[.foregroundColor] = ink
        if cell.selection != selection { cell.selection = selection }
    }

    /// cra://debug?commandBarType: "subtitle" when the selection takes the space's subtitle colour `subtitle` (#2115),
    /// "row" when it takes the selected row's colour `row` (a site search's), else "system".
    func debugSelection(row: NSColor, subtitle: NSColor?) -> String {
        let fill = cell?.editor.selectedTextAttributes[.backgroundColor] as? NSColor
        func same(_ c: NSColor?) -> Bool {
            guard let fill, let c else { return false }
            return fill.isEqual(c) || fill.usingColorSpace(.sRGB) == c.usingColorSpace(.sRGB)
        }
        return same(row) ? "row" : same(subtitle) ? "subtitle" : "system"
    }

    func update(placeholderInk: NSColor? = nil) {
        if let p = placeholderOverride, field.placeholderAttributedString != p { field.placeholderAttributedString = p }
        Self.update(field, controller: controller, coordinator: coordinator, keepsPlaceholder: placeholderOverride != nil, placeholderInk: placeholderInk)
        // A completion needs the field's editor, which exists once the field is first responder
        // (made so on the next turn when the bar opens, unless takeKeys came first): apply what is pending again then.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            Self.update(self.field, controller: self.controller, coordinator: self.coordinator, keepsPlaceholder: self.placeholderOverride != nil, placeholderInk: placeholderInk)
        }
    }

    /// The keys to the field now, once whoever opened the bar has it on screen (a panel not shown yet refuses them), not
    /// on the next turn: what is pressed right after ⌘T, a ⌘V say, is handled before a busy main thread's next turn, and
    /// went nowhere while the field waited for it (Victor, 22 Dec 2026).
    func takeKeys() { coordinator.takePendingKeys() }

    private static func makeField(controller: CommandBarController, coordinator: Coordinator) -> NSTextField {
        let field = CommandInputField(string: controller.fieldText)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: CommandBarType.fieldSize, weight: NSFont.Weight(CommandBarType.fieldWeight))
        // Arc's typed text is (230,231,233) on its dark bar.
        field.textColor = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.9, alpha: 1) : .labelColor }
        field.placeholderAttributedString = placeholder(controller.placeholder)
        field.delegate = coordinator
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        coordinator.field = field
        coordinator.undo = FieldTypingUndo(field: field) { [weak coordinator] text in coordinator?.restoreTyped(text) }
        return field
    }

    private static func placeholder(_ text: String, size: CGFloat = CommandBarType.fieldSize, ink: NSColor? = nil) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: NSFont.Weight(CommandBarType.fieldWeight)),
            // Arc 1.172.1 live: the placeholder's ink peaks at (163,162,162).
            .foregroundColor: ink ?? NSColor(white: 0.64, alpha: 1),
        ])
    }

    private static func update(_ field: NSTextField, controller: CommandBarController, coordinator coord: Coordinator,
                               keepsPlaceholder: Bool, placeholderInk: NSColor?) {
        // The same field serves ⌘L after the card expands.
        if !keepsPlaceholder, field.placeholderAttributedString?.string != controller.placeholder || coord.placeholderInk != placeholderInk {
            coord.placeholderInk = placeholderInk
            field.placeholderAttributedString = placeholder(controller.placeholder, size: field.font?.pointSize ?? CommandBarType.fieldSize, ink: placeholderInk)
        }
        if coord.appliedVersion != controller.fieldTextVersion {
            coord.appliedVersion = controller.fieldTextVersion
            // Text the bar put in itself (opening, a completion accepted): typing before it isn't undone into it.
            coord.undo?.reset(text: controller.fieldText)
            coord.suppressChange = true
            field.stringValue = controller.fieldText
            coord.lastTyped = controller.fieldText
            coord.suppressChange = false
            let selected = controller.fieldTextSelected
            let caret = controller.fieldTextCaret
            controller.fieldTextCaret = nil
            coord.pendingKeys = {
                // If typing already started, focusing the field again selects the whole query, including
                // what was typed before the completion. The next key would replace it all (#1318).
                if field.currentEditor() != nil, coord.lastTyped != controller.fieldText { return }
                field.window?.makeFirstResponder(field)
                guard let editor = field.currentEditor() else { return }
                coord.undo?.adopt(editor)
                let end = (field.stringValue as NSString).length
                if selected { editor.selectAllShowingStart() } else { editor.selectedRange = NSRange(location: min(caret ?? end, end), length: 0) }
            }
            DispatchQueue.main.async { coord.takePendingKeys() }
        }
        if coord.appliedPreview != controller.previewVersion {
            coord.appliedPreview = controller.previewVersion
            coord.showPreview(controller.previewText)
        }
        if controller.previewText != nil {
            // Arrowed onto a row; the field shows that row, not a completion.
        } else if let c = controller.result.inlineCompletion, controller.allowCompletion, coord.pendingCompletion != c {
            coord.applyCompletion(c)
        } else if controller.result.inlineCompletion == nil {
            coord.pendingCompletion = nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let controller: CommandBarController
        weak var field: NSTextField?
        var placeholderInk: NSColor?
        var appliedVersion = 0
        var appliedPreview = 0
        var lastTyped = ""
        var suppressChange = false
        var pendingCompletion: String?
        /// ⌘Z for what was typed (#809).
        var undo: FieldTypingUndo?
        /// Pushed text's focus, selection and caret, not applied yet: by takeKeys, else on the next turn.
        var pendingKeys: (() -> Void)?

        func takePendingKeys() {
            let take = pendingKeys
            pendingKeys = nil
            take?()
        }

        init(controller: CommandBarController) { self.controller = controller }

        /// An undo or redo brings back `text` as typed: in the field with the caret at its end, listed without a
        /// completion (as after deleting).
        func restoreTyped(_ text: String) {
            guard let field else { return }
            suppressChange = true
            field.stringValue = text
            lastTyped = text
            pendingCompletion = nil
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            suppressChange = false
            controller.update(query: text, allowCompletion: false)
        }

        func applyCompletion(_ completion: String) {
            guard let field, let editor = field.currentEditor() else { return }
            let typed = lastTyped
            guard completion.lowercased().hasPrefix(typed.lowercased()), completion.count > typed.count else { return }
            let remainder = String(completion.dropFirst(typed.count))
            pendingCompletion = completion
            suppressChange = true
            field.stringValue = typed + remainder
            editor.selectedRange = NSRange(location: (typed as NSString).length, length: (remainder as NSString).length)
            suppressChange = false
        }

        /// Show the arrowed-to row's text, or restore what was typed.
        func showPreview(_ text: String?) {
            guard let field else { return }
            undo?.interrupted()
            let shown = text ?? controller.query
            suppressChange = true
            field.stringValue = shown
            lastTyped = shown
            pendingCompletion = nil
            field.currentEditor()?.selectedRange = NSRange(location: (shown as NSString).length, length: 0)
            suppressChange = false
        }

        /// If a completion suffix is selected, Enter means "go there". A completion an open tab
        /// supplies leads the list as its "Switch to Tab" row, and Enter switches to that tab, as
        /// in Arc 1.171 ("youtube" → youtube.com with a pinned YouTube). Asking again for the
        /// completed address put the typed row first and opened the site in a new tab instead
        /// (reported on X, 1 Nov 2026).
        private func acceptSelectedCompletion(_ textView: NSTextView) {
            guard pendingCompletion != nil, textView.selectedRange.length > 0 else { return }
            if controller.result.inlineCompletion == pendingCompletion, controller.result.items.first?.tabID != nil { return }
            lastTyped = textView.string
            controller.update(query: textView.string, allowCompletion: false)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !suppressChange, let field else { return }
            let text = field.stringValue
            let deleting = text.count < lastTyped.count || (pendingCompletion != nil && text == lastTyped)
            // An input method's text not yet confirmed lists at once, as in Arc, and waits for Return for the rest (#1803).
            let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
            let change = CommandBarComposing.change(composing: composing, deleting: deleting)
            guard change.settles else {
                pendingCompletion = nil
                controller.update(query: text, allowCompletion: change.completes)
                return
            }
            // Space typed (not pasted) after a keyword scopes the bar to its engine (#944).
            let typedSpace = NSApp.currentEvent.map { $0.type == .keyDown && $0.charactersIgnoringModifiers == " " } ?? false
            if controller.enterScopeBySpace(before: lastTyped, after: text, typed: typedSpace) {
                pendingCompletion = nil
                return
            }
            undo?.adopt(field.currentEditor())
            undo?.typed(from: lastTyped, to: text)
            let previousCompletion = pendingCompletion
            let extendsPrefix = text.count > lastTyped.count && text.hasPrefix(lastTyped)
            lastTyped = text
            pendingCompletion = nil
            controller.update(query: text, allowCompletion: change.completes)
            // AppKit replaces the selected suffix as the key goes in. If the refreshed rows still
            // complete to the same address, restore its selection in this edit, not in the view's
            // queued update: otherwise the typed prefix can draw by itself for a frame.
            if extendsPrefix, !deleting, let previousCompletion,
               controller.allowCompletion, controller.result.inlineCompletion == previousCompletion,
               let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() {
                applyCompletion(previousCompletion)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // ⌃J and ⌃K move the selection, as in Arc (#1102): the field would delete to the end of the line on ⌃K
            // (deleteToEndOfParagraph:) and do nothing on ⌃J (noop:).
            if let e = NSApp.currentEvent, e.type == .keyDown,
               let step = CommandBarSelectionKeys.step(character: e.charactersIgnoringModifiers,
                                                       controlOnly: e.modifierFlags.intersection([.control, .command, .option, .shift]) == .control) {
                controller.moveSelection(by: step)
                return true
            }
            switch selector {
            case #selector(NSResponder.moveDown(_:)):
                controller.moveSelection(by: 1); return true
            case #selector(NSResponder.moveUp(_:)):
                controller.moveSelection(by: -1); return true
            case #selector(NSResponder.insertNewline(_:)):
                acceptSelectedCompletion(textView)
                // Shift-Return: Instant Links on a search row; Return everywhere else.
                if NSApp.currentEvent.map({ $0.type == .keyDown && $0.modifierFlags.intersection([.shift, .control, .option, .command]) == .shift }) == true {
                    controller.commitInstantLinks()
                } else {
                    controller.commit()
                }
                return true
            // The key bindings have nothing for ⌘Return, so the field editor sends noop:, never
            // insertNewline: (GitHub #85).
            case Selector(("noop:")) where NSApp.currentEvent.map { $0.type == .keyDown && Shortcut.isCommandReturn(keyCode: $0.keyCode, modifiers: $0.modifierFlags.rawValue) } == true:
                acceptSelectedCompletion(textView)
                controller.commitInBackground()
                return true
            // ⌥Return, which a field editor reads as a line break.
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                acceptSelectedCompletion(textView)
                controller.commitInSplit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if controller.scope != nil { controller.cancelScope() } else { controller.escape() }
                return true
            case #selector(NSResponder.insertTab(_:)) where controller.enterScope():
                return true
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveToEndOfLine(_:)):
                if pendingCompletion != nil, textView.selectedRange.length > 0 {
                    let text = textView.string
                    textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                    lastTyped = text
                    pendingCompletion = nil
                    controller.update(query: text, allowCompletion: false)
                    return true
                }
                return selector == #selector(NSResponder.insertTab(_:))
            case #selector(NSResponder.deleteBackward(_:)):
                if controller.scope != nil, textView.string.isEmpty {
                    controller.leaveScope()
                    return true
                }
                // On the completion alone, Delete removes the suggestion and keeps what was typed; a selection with what
                // was typed in it (⌘A, ⇧⌘←) is deleted as it is, as in Arc (#1846).
                let selected = textView.selectedRange
                if pendingCompletion != nil, InlineCompletionDelete.removesOnlyTheSuggestion(
                    selectionStart: selected.location, selectionLength: selected.length,
                    typedLength: (lastTyped as NSString).length, fieldLength: (textView.string as NSString).length) {
                    // Remove the suggestion, keep what was typed.
                    let typed = lastTyped
                    pendingCompletion = nil
                    suppressChange = true
                    textView.string = typed
                    textView.setSelectedRange(NSRange(location: (typed as NSString).length, length: 0))
                    suppressChange = false
                    controller.update(query: typed, allowCompletion: false)
                    return true
                }
                return false
            default:
                return false
            }
        }
    }
}
