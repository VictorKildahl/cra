import Foundation

/// What the Site Control Center offers of Arc's Boosts for a page (#478, #2309).
public enum SiteControlBoosts {
    public struct Parts: Equatable, Sendable {
        /// The Boosts section: the site's boosts, each a switch, and its header's Manage.
        public let list: Bool
        /// New Boost and a row's chevron, which open the editor.
        public let edit: Bool

        public init(list: Bool, edit: Bool) {
            self.list = list
            self.edit = edit
        }
    }

    /// A website with Boosts on lists the site's boosts, in a Peek too: Arc's Peek popover has them, and the Peek's
    /// page takes their switches at once (#2309). The editor works on the tab's page beside it, so a Peek's popover
    /// leaves New Boost and the chevrons out.
    public static func parts(boostsOn: Bool, website: Bool, inPeek: Bool) -> Parts {
        let list = boostsOn && website
        return Parts(list: list, edit: list && !inPeek)
    }
}
