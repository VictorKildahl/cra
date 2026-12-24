/// What a sidebar row tells macOS accessibility about its state, as Arc 1.175's rows do (compared on the same Mac by
/// the reporter, #1084 #1085): the open tab's row reads as selected, and its selection moves with the open tab; a
/// folder's row reads as expanded or collapsed and offers the action that turns it the other way.
public enum SidebarRowAccessibility {
    /// The action a folder's row offers: Expand while it is closed, Collapse while it is open.
    public enum FolderAction: String, Sendable {
        case expand = "Expand"
        case collapse = "Collapse"

        /// What VoiceOver reads, in Cra's language.
        public var title: String { self == .expand ? L10n.tr("Expand") : L10n.tr("Collapse") }

        /// Whether the folder is open once the action has run.
        public var opens: Bool { self == .expand }
    }

    /// A tab's or split's row is selected while its page is the one open in its window (pinned or Today).
    public static func selected(openInWindow: Bool) -> Bool { openInWindow }

    public static func folderAction(expanded: Bool) -> FolderAction { expanded ? .collapse : .expand }
}
