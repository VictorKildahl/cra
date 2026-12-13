/// What a page's fullscreen transition does inside a Peek vs a Little Window (#1642).
///
/// A Peek is a transient preview over a browser window rather than a full-screen window of its own.
/// When an open Peek's page enters element fullscreen, it promotes to a Today tab and enters
/// fullscreen in the browser window so live video and fullscreen state stay intact. A Little Window
/// keeps its own full-screen behaviour (#277, #540).
public enum PeekFullscreen {
    public enum Action: Equatable, Sendable {
        case promoteAndEnterFullscreen
        case exitPageFullscreen
        case resetOnly
        case littleWindow(fullscreen: Bool)
    }

    public static func action(isPeek: Bool, fullscreen: Bool, hasPage: Bool, closing: Bool) -> Action {
        guard isPeek else { return .littleWindow(fullscreen: fullscreen) }
        if fullscreen {
            return (!closing && hasPage) ? .promoteAndEnterFullscreen : .exitPageFullscreen
        }
        return .resetOnly
    }
}

/// Whether an adopted live page's fullscreen state should be synced in its destination manager (#1642).
///
/// WebKit pages own their native full-screen window and never enter full screen via `BrowserManager`.
public enum AdoptedPageFullscreen {
    public static func shouldSync(inPageFullscreen: Bool, isWebKit: Bool) -> Bool {
        inPageFullscreen && !isWebKit
    }
}
