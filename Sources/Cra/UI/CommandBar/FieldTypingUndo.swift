import AppKit

/// ⌘Z and ⇧⌘Z for what the user typed in a field whose owner also writes into it (#809): the command bar's inline
/// completion and its arrowed-to rows replace the field's whole text, and each replacement emptied the field editor's
/// own undo history, so ⌘Z did nothing (Arc undoes the typing). Here the field editor keeps no history; each typed
/// change is registered with the window's undo manager instead, in steps as TypingUndoSteps groups them, and an undo
/// or redo hands the text back through `restore`, which puts it in the field as typed (no completion).
@MainActor
final class FieldTypingUndo: NSObject {
    private weak var field: NSTextField?
    private var steps = TypingUndoSteps()
    /// What the user has typed now, without a completion's rest: what a redo brings back.
    private var current = ""
    private let restore: (String) -> Void
    /// The undo managers holding this one's steps. An undo manager doesn't retain a step's target, so the steps leave
    /// with this: the bar (the command bar's or the home page's field) closes while its window stays, and a ⌘Z there
    /// afterwards called into freed memory (crash-command-bar-undo-after-close).
    private let registeredOn = NSHashTable<UndoManager>.weakObjects()

    init(field: NSTextField, restore: @escaping (String) -> Void) {
        self.field = field
        self.restore = restore
    }

    deinit {
        // Its owner (the field's coordinator) lives on the main thread, so this ends there.
        guard Thread.isMainThread else { return }
        let managers = registeredOn.allObjects
        let target: AnyObject = self
        MainActor.assumeIsolated {
            for undoManager in managers { undoManager.removeAllActions(withTarget: target) }
        }
    }

    private var undoManager: UndoManager? { field?.window?.undoManager }

    /// The field has its editor: from now on the editor registers nothing of its own.
    func adopt(_ editor: NSText?) {
        (editor as? NSTextView)?.allowsUndo = false
    }

    /// The user changed the text from `before` to `after` (typing, deleting, pasting).
    func typed(from before: String, to after: String) {
        current = after
        guard let undoManager, !undoManager.isUndoing, !undoManager.isRedoing else { return }
        guard steps.startsStep(from: before, to: after) else { return }
        register(before, on: undoManager)
    }

    /// Something other than typing changed the text (a row arrowed to, a completion accepted): the next letters start a
    /// new step.
    func interrupted() { steps.close() }

    /// The field starts over with `text` (the bar opened, or put text in itself): nothing before it can be undone.
    func reset(text: String) {
        current = text
        steps.close()
        undoManager?.removeAllActions(withTarget: self)
    }

    private func register(_ text: String, on undoManager: UndoManager) {
        registeredOn.add(undoManager)
        undoManager.registerUndo(withTarget: self) { me in me.back(to: text) }
        undoManager.setActionName(L10n.tr("Typing"))
    }

    /// An undo or a redo: the text that was there goes on the other stack, and `text` comes back.
    private func back(to text: String) {
        guard let undoManager else { return }
        register(current, on: undoManager)
        current = text
        steps.close()
        restore(text)
    }
}
