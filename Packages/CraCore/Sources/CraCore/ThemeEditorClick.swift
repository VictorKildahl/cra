/// What a mouse-down does to the open theme editor (Edit Theme Color…). Arc closes it on a click anywhere else, and a
/// click on the brush that opened it (a Library ▸ Spaces card's) only closes it. The brush acts on its mouse-up, so
/// the editor that the click's mouse-down had closed opened again at once: a flicker, and the editor still up.
public enum ThemeEditorClick: Equatable, Sendable {
    /// In the editor: it stays open, and the click is the editor's.
    case keep
    /// Anywhere else: it closes, and the click goes on to what is under it (another card's brush opens its own).
    case close
    /// On the button that opened it: it closes, and the click goes no further, its mouse-up included.
    case closeOnly

    /// `inEditor`: the click is in the editor's window. `onOpener`: it is on the button that opened the editor
    /// (false when a menu row or a command opened it). `leftButton`: a right click on the brush closes the editor
    /// and opens the card's menu, as before.
    public static func outcome(inEditor: Bool, onOpener: Bool, leftButton: Bool) -> ThemeEditorClick {
        if inEditor { return .keep }
        return onOpener && leftButton ? .closeOnly : .close
    }
}
