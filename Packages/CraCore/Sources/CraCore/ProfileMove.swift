import Foundation

/// Arc's question before tabs move to a space on another profile (#2320, Arc's ConfirmInterProfileMoveDialogInfo): a page
/// can't change profile, so each loads anew there, without what was typed into it and without its sign-in.
public struct ProfileMove: Equatable, Sendable {
    public let space: String
    /// More than one tab goes along: a folder, a split or picked tabs. Arc's words for those weren't seen.
    public let several: Bool

    public init(space: String, several: Bool) {
        self.space = space
        self.several = several
    }

    /// A tab that would move: the profile its page is in, and whether it is in a container, which has a profile of its own
    /// that goes along (SpaceContainerRule.arrival asks about that one).
    public struct Tab: Equatable, Sendable {
        public let profile: String?
        public let inContainer: Bool
        public init(profile: String?, inContainer: Bool) {
            self.profile = profile
            self.inContainer = inContainer
        }
    }

    /// What to ask before `tabs` go to `space`, on `profile` (nil for Default); nil when every page stays in its profile.
    public static func question(moving tabs: [Tab], to space: String, on profile: String?) -> ProfileMove? {
        let reloaded = tabs.filter { !$0.inContainer && $0.profile != profile }
        return reloaded.isEmpty ? nil : ProfileMove(space: space, several: tabs.count > 1)
    }

    public var title: String { several ? L10n.tr("Move tabs to \(space)?") : L10n.tr("Move tab to \(space)?") }

    public var message: String {
        (several ? L10n.tr("\(space) is using a different Profile, so you might get logged out or lose your progress in these tabs.")
            : L10n.tr("\(space) is using a different Profile, so you might get logged out or lose your progress in this tab."))
            + "\n\n" + L10n.tr("This can’t be undone!")
    }

    public var confirm: String { several ? L10n.tr("Move them") : L10n.tr("Move it") }
}
