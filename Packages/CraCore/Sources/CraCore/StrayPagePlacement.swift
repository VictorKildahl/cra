/// Where a page goes that Chromium opened in a window of its own (a ⇧-clicked link Cra didn't take as a Peek, an
/// extension's windows.create, Chrome's own new window), which Cra opens as one of its tabs and closes Chromium's
/// window. The engine names the page's profile folder, nil off the record.
public enum StrayPagePlacement: Equatable, Sendable {
    /// A new incognito window, as Chrome's ⇧-click from an incognito window makes one.
    case incognitoWindow
    /// A tab in a space on that profile (ExtensionPagePlacement).
    case tab(profile: String)

    /// A page from an incognito window never leaves incognito: it went to a normal window, on the normal profile's
    /// history and cookies (#907).
    public static func place(profile: String?) -> StrayPagePlacement {
        profile.map { .tab(profile: $0) } ?? .incognitoWindow
    }
}
