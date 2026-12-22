import AppKit

/// The kind of Space a window is on, read from the WindowServer (private `CGSCopySpacesForWindows` and
/// `CGSSpaceGetType`): `isOnActiveSpace` only says whether it is the one in front. Unknown if the API is gone.
@MainActor
enum WindowSpaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias SpaceType = @convention(c) (Int32, UInt64) -> Int32
    private static func symbol<T>(_ name: String, as: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }   // RTLD_DEFAULT
    }
    private static let connection = symbol("CGSMainConnectionID", as: MainConnection.self)
    private static let spacesForWindows = symbol("CGSCopySpacesForWindows", as: SpacesForWindows.self)
    private static let spaceType = symbol("CGSSpaceGetType", as: SpaceType.self)

    private typealias ManagedSpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let managedSpaces = symbol("CGSCopyManagedDisplaySpaces", as: ManagedSpaces.self)

    /// How many full-screen Spaces the displays have, Cra's and other apps', from the WindowServer's list
    /// (type 4); nil if the API is gone. A window closed in full screen left its Space behind, black, in Mission
    /// Control (#1238): this counts it.
    static func fullScreenSpaceCount() -> Int? {
        guard let connection, let managedSpaces,
              let displays = managedSpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return displays.reduce(0) { n, d in
            n + ((d["Spaces"] as? [[String: Any]]) ?? []).filter { ($0["type"] as? Int) == 4 }.count
        }
    }

    static func space(of window: NSWindow) -> LittleWindowActivation.Space {
        guard let connection, let spacesForWindows, let spaceType, window.windowNumber > 0,
              let list = spacesForWindows(connection(), 7, [window.windowNumber] as CFArray)?.takeRetainedValue() as? [NSNumber]
        else { return .unknown }
        let cid = connection()
        return LittleWindowActivation.space(types: list.map { spaceType(cid, $0.uint64Value) })
    }
}

extension NSWindow {
    /// Whether a hover card, a tip or an agent's pill may be ordered in over this window now (ChildWindowRaise, #1930): a window on another
    /// desktop still gets the pointer's rests, and a panel ordered in over it takes macOS to that desktop.
    var takesHoverPanels: Bool {
        var top = self
        while let parent = top.parent { top = parent }
        let away = (top.windowController as? MainWindowController)?.debugOffActiveSpace == true
        return ChildWindowRaise.raisesNow(windowVisible: isVisible, onActiveSpace: isOnActiveSpace && !away)
    }
}

extension NSApplication {
    /// One of Cra's windows (browser, Little, Settings) on the desktop in front, `besides` and what hangs from it left out.
    func windowOnShowingDesktop(besides: NSWindow? = nil) -> NSWindow? {
        windows.first {
            if let besides, $0 === besides || $0.parent === besides { return false }
            return PictureInPictureFront.isCraWindowOnScreen(shown: $0.isVisible, onActiveSpace: $0.isOnActiveSpace, takesMain: $0.canBecomeMain,
                                                             panel: $0 is NSPanel, littleWindow: $0 is LittleWindow,
                                                             pictureInPicture: PictureInPictureChrome.shared.isVideoWindow($0))
        }
    }
}
