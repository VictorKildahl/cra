import Foundation

/// The close button on a sidebar row and what ⌘W does, as in Arc 1.171
/// (TabCellState.closeButtonConfiguration; recorded live and in Arc's code, GitHub #139).
///
/// "Keep" is Arc's `deselect`: the tab unloads, goes back to its pinned page and stays in the
/// sidebar (a minus). "Archive" is `close`: the item leaves the sidebar for the archive (an ✕).
public enum SidebarClose {
    public enum Action: Equatable, Sendable {
        case keep
        case archive
    }

    public struct Button: Equatable, Sendable {
        public let action: Action
        /// The tooltip, with "(⌘W)" when the row is the open one (ArcTooltipLabel turns it into keycaps).
        public let help: String
        public var minus: Bool { action == .keep }

        public init(action: Action, help: String) {
            self.action = action
            self.help = help
        }
    }

    /// A tab's row. A Today tab archives. A pinned tab keeps its place while it is the open tab,
    /// while it is away from its pinned page, or while it shows under a closed folder; otherwise
    /// (in the background on its own page, loaded or not) it archives.
    public static func tab(pinned: Bool, current: Bool, navigatedAway: Bool, peeked: Bool) -> Button {
        let keep = pinned && (current || navigatedAway || peeked)
        return Button(action: keep ? .keep : .archive,
                      help: (keep ? L10n.tr("Close and Keep Pinned") : L10n.tr("Archive this tab")) + (current ? " (⌘W)" : ""))
    }

    /// Settings ▸ Tabs & Links ▸ Behavior ▸ "Remove button on pinned tabs" off (Discussion #1880): a pinned row has no ✕, which
    /// sits where the open tab's minus was a click ago. The minus stays, as does Archive in the row's menu.
    public static func hides(_ button: Button, pinned: Bool, removeButton: Bool) -> Bool {
        pinned && !removeButton && button.action == .archive
    }

    /// Where a split row's buttons go: a pinned split, or a Today split in the background, has
    /// one at the row's end for the whole split; an open Today split has an ✕ on every pane
    /// (each archives its pane, the split falls apart into the other).
    public enum SplitButtons: Equatable, Sendable {
        case row(Button)
        case perPane(Button)
    }

    public static func split(pinned: Bool, current: Bool) -> SplitButtons {
        if !pinned && current { return .perPane(Button(action: .archive, help: L10n.tr("Archive this item"))) }
        let keep = pinned && current
        return .row(Button(action: keep ? .keep : .archive,
                           help: (keep ? L10n.tr("Close this item") : L10n.tr("Archive this item")) + (current ? " (⌘W)" : "")))
    }

    /// What a pane's button in an open Today split shows. Holding ⌥ turns its ✕ into Arc's separate
    /// button, which moves the page out of the split into a tab of its own (Arc flag
    /// option-click-split-tab-close-button-to-unsplit; GitHub #1539).
    public enum PaneButton: Equatable, Sendable {
        case close(Button)
        case separate

        public var help: String {
            switch self {
            case .close(let b): b.help
            case .separate: L10n.tr("Separate from Split View")
            }
        }
    }

    public static func splitPane(_ close: Button, option: Bool) -> PaneButton {
        option ? .separate : .close(close)
    }

    /// ⌘W on the open tab, or on every picked tab when it is one of them: if any is a Today tab
    /// they are all archived, pinned ones and favorites too; otherwise they all keep their place.
    public static func commandW(anyToday: Bool) -> Action { anyToday ? .archive : .keep }
}
