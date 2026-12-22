import Foundation

/// The browser window a link from another app opens in, with Cra windows on more than one macOS desktop (#1930).
///
/// The window in use keeps it while it is on a desktop that is showing (this display's, or another display's current
/// one). When it is on a desktop the user has left and a normal window is on a showing one, the frontmost of those
/// takes the link, so macOS stays where the link was clicked instead of switching desktops: Chrome's browser finder
/// matches the current workspace for these links, and Safari does the same. With no window on a showing desktop the
/// window in use takes it, as before.
public enum LinkWindow {
    public struct Candidate: Equatable {
        public let id: UUID
        /// The window is on a desktop (Mission Control Space) that some display is showing.
        public let onShowingDesktop: Bool

        public init(id: UUID, onShowingDesktop: Bool) {
            self.id = id
            self.onShowingDesktop = onShowingDesktop
        }
    }

    /// `windows`: the normal browser windows, front to back.
    public static func choose(inUse: UUID, windows: [Candidate]) -> UUID {
        guard let current = windows.first(where: { $0.id == inUse }), !current.onShowingDesktop else { return inUse }
        return windows.first(where: \.onShowingDesktop)?.id ?? inUse
    }
}
