import AppKit

/// The Command Bar's text field (CommandTextField): edited in a field editor of its own that tells the field when an
/// input method's text not yet confirmed changes (#1803). AppKit's says nothing while text is marked, so the bar listed
/// only for what Return had confirmed ("花束" while "花束さわ" was typed); Arc lists for all of it.
final class CommandInputField: NSTextField {
    override class var cellClass: AnyClass? {
        get { CommandInputCell.self }
        set {}
    }
}

final class CommandInputCell: NSTextFieldCell {
    private let editor: CommandFieldEditor = {
        let e = CommandFieldEditor()
        e.isFieldEditor = true
        return e
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}

/// Posts a text change for every change to the marked text, as for typed text, so the field's delegate hears it
/// (CommandBarComposing decides what the bar does with it).
final class CommandFieldEditor: NSTextView {
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        didChangeText()
    }
}
