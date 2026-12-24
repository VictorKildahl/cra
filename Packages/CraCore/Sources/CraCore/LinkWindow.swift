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

    /// A normal browser window as AppKit has it: its window server number, and whether AppKit says it is on the desktop in front.
    public struct Window: Equatable {
        public let id: UUID
        public let number: Int
        public let appKitShows: Bool

        public init(id: UUID, number: Int, appKitShows: Bool) {
            self.id = id
            self.number = number
            self.appKitShows = appKitShows
        }
    }

    /// `ordered` (AppKit's order, front to back), then those of `all` it leaves out, each showing when the window server
    /// lists it among the windows on screen (`onScreen`, from before Cra came forward for the link). AppKit's own word
    /// counts only without that list: with one macOS desktop across three displays (macOS 27.3.1) the link still went to
    /// the window on the desktop the user had left, which the list never had on screen.
    public static func candidates(ordered: [Window], all: [Window], onScreen: [StackedWindow]) -> [Candidate] {
        var seen = Set<UUID>()
        let listed = Set(onScreen.map(\.number))
        return (ordered + all).filter { seen.insert($0.id).inserted }
            .map { Candidate(id: $0.id, onShowingDesktop: listed.isEmpty ? $0.appKitShows : listed.contains($0.number)) }
    }

    /// `windows`: the normal browser windows, front to back.
    public static func choose(inUse: UUID, windows: [Candidate]) -> UUID {
        guard let current = windows.first(where: { $0.id == inUse }), !current.onShowingDesktop else { return inUse }
        return windows.first(where: \.onShowingDesktop)?.id ?? inUse
    }
}
