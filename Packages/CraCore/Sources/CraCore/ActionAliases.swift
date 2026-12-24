import Foundation

/// The words Arc finds a command by besides its name (#2590): "close" lists Clear Today, "mood board" New Easel. Read
/// from Arc 1.178.2's MainMenu.nib, where each menu item carries its `arcTypeTravelTriggers`, under Cra's action ids
/// and in lower case. A word counts from its start, as a command's own triggers do. Left out: the words of commands
/// Cra hasn't got, "extension" for New Boost and "unload" for Close Tab, which name other commands of Cra's.
public enum ActionAliases {
    public static func words(_ actionID: String) -> [String] { arc[actionID] ?? [] }

    public static let arc: [String: [String]] = [
        "newWindow": ["create window", "copy window", "duplicate window"],
        "newBlankWindow": ["create window"],
        "newIncognitoWindow": ["create incognito window", "new private window"],
        "newLittleWindow": ["quick lookup", "mini window", "floating window"],
        "reopenClosedTab": ["reopen closed tab"],
        "newSpace": ["create new space"],
        "newBoost": ["create boost", "boost the current page", "edit boost"],
        "newEasel": ["mood board"],
        "closeWindow": ["exit window"],
        "closeTab": ["exit tab", "deselect"],
        "capturePage": ["snapshot", "cut out"],
        "captureFullPage": ["full page capture", "capture entire page", "screenshot full page"],
        "capturePortrait": ["screenshot in portrait mode", "capture portrait", "portrait mode"],
        "savePageAs": ["save file"],
        "print": ["print page"],
        "copyURLMarkdown": ["copy link as markdown", "copy markdown"],
        "copyURLQuote": ["copy quote", "copy link to highlight"],
        "find": ["find in page"],
        "toggleSidebar": ["toggle sidebar"],
        "toggleToolbar": ["toggle hide show toolbar"],
        "collapsePinned": ["hide pinned tabs", "show pinned tabs", "pinned"],
        "reload": ["reload page"],
        "hardReload": ["force reload"],
        "toggleDeveloperMode": ["enable developer mode", "disable developer mode"],
        "devTools": ["debug tools"],
        "inspectElement": ["inspect element"],
        "jsConsole": ["toggle console", "console", "js console"],
        "taskManager": ["manager", "cpu", "ram"],
        "addSplitView": ["create split view pane", "new split view"],
        "closeSplitPane": ["close split view"],
        "separateFromSplit": ["separate from split view", "separate tab"],
        "editTheme": ["edit space theme"],
        "manageSpaces": ["space management", "organize", "toggle space manager", "view spaces"],
        "nextSpace": ["focus next space"],
        "previousSpace": ["focus previous space"],
        "pinTab": ["save"],
        "revealTab": ["show tab in sidebar", "reveal in sidebar", "go to current tab"],
        "clearToday": ["close unpinned tabs", "clear tabs"],
        "manageExtensions": ["plugins"],
        "goBack": ["navigate back"],
        "clearArchive": ["delete archive"],
        "viewMedia": ["captures", "videos"],
        "importData": ["bookmarks", "transfer bookmarks", "transfer settings", "transfer logins", "transfer passwords"],
        "shareCra": ["referral"],
        "checkForUpdates": ["download"],
        "essentialShortcuts": ["essential keyboard shortcuts"],
    ]
}
