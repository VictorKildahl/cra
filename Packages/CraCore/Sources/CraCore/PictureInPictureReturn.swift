import Foundation

/// A video on Safari's engine coming back from Picture in Picture, with the floating sidebar out (GitHub #1844).
///
/// That Picture in Picture is the system's own window, at the utility level (19). Coming back, macOS grows it to the
/// video's place in the page and keeps it there until WebKit takes the video back, and the floating sidebar, a child
/// window at the normal level over the browser window, was drawn under it for that moment. Cra can't change the
/// system's window, so the sidebar's panels go one level above it for the return: from the back-to-tab press until the
/// page has its video again, at most `longest`, and only while the sidebar is out and Cra is the app in front, so the
/// sidebar never shows over another app's windows.
public enum PictureInPictureReturn {
    /// The system's Picture in Picture window's level (kCGUtilityWindowLevel).
    public static let systemWindowLevel = 19
    /// The longest the sidebar stays lifted, should the page never say it has its video back.
    public static let longest: TimeInterval = 2

    /// The level the floating sidebar's panels take: above the system's window while a video comes back, otherwise
    /// `normal`, the level they have.
    public static func sidebarLevel(returning: Bool, sidebarOut: Bool, appActive: Bool, normal: Int) -> Int {
        returning && sidebarOut && appActive ? max(normal, systemWindowLevel + 1) : normal
    }
}
