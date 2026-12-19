import Foundation

/// Pages shown in Cra's windows while Cra is hidden (⌘H, Hide Cra) (#1912).
///
/// Chrome stops a window's page when the app is hidden: it draws nothing and its document is hidden, as a background
/// tab's is. Chrome does that through its own window's views, which Cra's pages never join (they sit in Cra's windows),
/// and Chromium's occlusion checker leaves a hidden app's windows to those views. So a page Cra showed kept drawing at
/// the display's full rate behind ⌘H, with `document.visibilityState` "visible": about 130 frames a second on a
/// ProMotion MacBook, and 144 on a reporter's 144 Hz display where Chrome drew none, with the GPU and the page's process
/// as busy as when it was on screen. A window covered by another one already stopped drawing (the checker), and so did a background tab.
public enum AppHiddenPages {
    /// Whether a page shown in a window has its view hidden: while Cra is hidden, as a background tab's is, until Cra
    /// shows again. A video in its own full-screen Space is left to that Space, which hiding Cra takes away with it.
    public static func viewHidden(appHidden: Bool, inOwnSpace: Bool) -> Bool { appHidden && !inOwnSpace }
}
