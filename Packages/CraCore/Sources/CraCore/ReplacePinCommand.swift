/// Arc's command bar "Replace Pin with Current Page" (#1537): the context menu's Replace Pinned URL
/// with Current, for the tab in front. It makes the page the pinned tab or favorite shows now its
/// pinned page, so the row is there only when that changes something.
public enum ReplacePinCommand {
    public static let id = "replacePinWithCurrent"
    public static let title = L10n.tr("Replace Pin with Current Page")
    public static let symbol = "square.on.square"
    public static let triggers = ["replace", "pin", "pinned", "url", "current", "page", "home"]

    /// A pinned tab or favorite (not a live folder's item) that has left its pinned page.
    public static func offered(pinned: Bool, liveItem: Bool, url: String, savedURL: String) -> Bool {
        pinned && !liveItem && !savedURL.isEmpty && !url.isEmpty && url != savedURL
    }
}
