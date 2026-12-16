import AppKit

/// A window's field editor is shared by every text field in it. A field that colours it for its own edit (the selection,
/// the caret: a sidebar rename, the address edited in place) puts both back on the editor it coloured when the edit ends,
/// however it ends: the field gone or the keys taken by something else included. Left coloured, the next field in the
/// window drew with them: the home page's search took a light space's dark sidebar caret onto its dark bar, where it
/// could not be seen (Victor, 15 Dec 2026; scenario home-page-caret).
@MainActor
final class FieldEditorTint {
    private weak var editor: NSTextView?
    private var selection: [NSAttributedString.Key: Any] = [:]
    private var caret: NSColor?
    private var endObserver: NSObjectProtocol?

    /// Colours `field`'s editor for this edit, keeping what it had to put back.
    func apply(to field: NSTextField, selection newSelection: [NSAttributedString.Key: Any], caret newCaret: NSColor) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        if self.editor !== editor {
            restore()
            self.editor = editor
            selection = editor.selectedTextAttributes
            caret = editor.insertionPointColor
            endObserver = NotificationCenter.default.addObserver(forName: NSText.didEndEditingNotification, object: editor,
                                                                 queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restore() }
            }
        }
        editor.selectedTextAttributes = newSelection
        editor.insertionPointColor = newCaret
    }

    /// The editor's own colours back; nothing when it isn't coloured.
    func restore() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        guard let editor else { return }
        self.editor = nil
        editor.selectedTextAttributes = selection
        editor.insertionPointColor = caret
    }
}
