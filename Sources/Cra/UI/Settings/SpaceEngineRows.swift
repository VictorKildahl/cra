import SwiftUI

/// Under Settings ▸ Profiles' Search engine: a line for each of the profile's spaces that searches another engine
/// ("Work searches with Startpage"), with Reset, which gives the space the profile's engine again. A space's own engine
/// (#306) comes before the profile's, so without the line a pick here seemed to do nothing in that space (#2481). No
/// lines while every space searches the profile's engine. Not in Arc, whose spaces have no engine of their own.
struct SpaceEngineRows: View {
    let store: SidebarStore
    /// The profile whose card this is (nil is Default).
    let profileID: UUID?
    /// Goes up with each pick in the card's menu: Chromium's prefs aren't observed, so the rows are read again.
    let picks: Int

    var body: some View {
        ForEach(Self.rows(profileID: profileID, store: store)) { row in
            let line = L10n.tr("\(row.space) searches with \(row.engine)")
            SettingsCardDivider()
            SettingsCardRow {
                Text(line).font(.system(size: Design.TypeSize.body)).lineLimit(1).truncationMode(.middle).help(line)
            } trailing: {
                Button(L10n.tr("Reset")) { Self.reset(row, store: store) }
                    .help(L10n.tr("Search with the Profile’s engine"))
                    .accessibilityLabel(L10n.tr("Reset \(row.space)’s search engine"))
            }
            .onAppear { SettingsShownRows.appeared(line) }
            .onDisappear { SettingsShownRows.disappeared(line) }
            .id(line)
        }
    }

    static func rows(profileID: UUID?, store: SidebarStore) -> [SpaceSearchElsewhere] {
        let path = store.profilePath(profile: profileID)
        return SpaceSearchElsewhere.list(store.spaces(usingProfile: profileID),
                                         default: SearchEngines.shared.defaultEngine(profilePath: path, legacy: store.settings.searchEngine),
                                         among: SearchEngines.shared.keywords(profilePath: path, custom: store.settings.customSearchEngines))
    }

    static func reset(_ row: SpaceSearchElsewhere, store: SidebarStore) {
        store.setSearchEngine(nil, forSpace: row.id)
    }
}
