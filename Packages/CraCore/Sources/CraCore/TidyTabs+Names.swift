import Foundation

/// The names of Tidy Tabs' new groups (#2167). The model sorts the tabs and names each one's group in the same answer,
/// and those names came out broad: "Mathematics" for four pages on eigenvalues, "Shopping" for bike pages. Asking for
/// narrower names there made the groups worse (pair F1 0.42 and 0.48 for 0.55; 12 runs each, macOS 26.7, 23 Dec 2026).
/// So the groups are settled first, and then each is named from its own tabs, with the request Tidy Group Names uses
/// (LinkGroupNames): "Linear Algebra", "Marathon Training". That takes about 0.3 s a group. A group whose name doesn't
/// come keeps its first one.
extension TidyTabs {
    /// The tabs a new group is named from, for `LinkGroupNames.prompt`. Nil for a group that keeps the name it has: one
    /// tab says no more about itself than its title does, and a tab without a title says nothing.
    public static func namingTabs(for group: Proposal, in tabs: [Tab]) -> [LinkGroupNames.Tab]? {
        let own = group.tabs.filter(tabs.indices.contains).map {
            LinkGroupNames.Tab(title: tabs[$0].title, url: tabs[$0].host.isEmpty ? "" : "https://\(tabs[$0].host)/")
        }
        return own.filter(LinkGroupNames.hasTitle).count >= 2 ? own : nil
    }
}

extension TidyTabs.Plan {
    /// The plan with its new groups' names as `names` has them, one for each group in order, nil where none came. A name
    /// Today already has a group for joins that group and two groups given one name become one, as in `TidyTabs.plan`.
    public func named(_ names: [String?], existingGroups: [TidyTabs.ExistingGroup]) -> TidyTabs.Plan {
        var joins = joins
        var groups: [TidyTabs.Proposal] = []
        for (index, group) in newGroups.enumerated() {
            let given = names.indices.contains(index) ? names[index].flatMap(LinkGroupNames.name) : nil
            let name = given ?? group.name
            // Only a new name can match now: the first ones were tried when the plan was made.
            // LinkGroupNames.name expects raw model text and strips trailing punctuation, so a trailing U+2026 scalar
            // means it was cut to fit and only joins an exact name (Prepend characters can merge with "…" as one grapheme).
            if given != nil, let e = TidyTabs.match(name, existingGroups, whole: name.unicodeScalars.last != "\u{2026}") {
                joins[existingGroups[e].id, default: []].append(contentsOf: group.tabs)
            } else if let n = groups.firstIndex(where: { TidyTabs.key($0.name) == TidyTabs.key(name) }) {
                groups[n].tabs.append(contentsOf: group.tabs)
            } else {
                groups.append(.init(name: name, tabs: group.tabs))
            }
        }
        groups = groups.map { .init(name: $0.name, tabs: $0.tabs.sorted()) }
        return TidyTabs.Plan(newGroups: groups, joins: joins.mapValues { $0.sorted() })
    }
}
