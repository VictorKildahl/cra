/// Which window a confirmation sheet (Delete Live Folder, Delete Space, a share warning) hangs on. A dialog asked for
/// from a child panel of a browser window, the floating sidebar's above all, goes on that browser window: AppKit hangs a
/// sheet across its window and widens a narrow one to fit it, so on the floating sidebar's panel the browser window
/// shrank from full size, and the sheet flickered with the panel as the pointer went over it, too fast to click
/// (GitHub #1519). Arc shows the same confirmation centred over the whole window.
public enum DialogHost {
    public static func hangsOnParent(isPanel: Bool, hasParent: Bool) -> Bool { isPanel && hasParent }
}
