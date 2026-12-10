import SwiftUI

/// Settings ▸ Advanced, after Arc's switches: what General held until 10 Dec 2026 that few people change (each on
/// under a tenth of the Macs that send usage reports from 0.1.69, Victor's call to move them), under the section
/// names General uses, so a row is where its neighbours suggest. None of these is in Arc. Rows that only do something
/// while another setting is on show only then (SettingsGate).
struct AdvancedLayoutSections: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsKeptLightSites = false

    var body: some View {
        @Bindable var store = store
        let gate = SettingsGate.State(settings: store.settings)
        // Plain rows start where a picture row's text does, while the toolbar's picture row is in the card.
        let toolbarArt = SettingsGate.toolbarAutoHide.isOpen(gate)
        SettingsCardPane {
            SettingsHeader("Address bar")
            SettingsFeatureCard {
                // Not in Arc (#1253), which has no Reader on the Mac: the button is off until asked for.
                SettingsToggleRow("Show the Reader button",
                                  detail: "On a page with an article, a Reader button sits in the toolbar after the Extensions button, and in the sidebar’s address field. \(KeyBindingRegistry.shared.action("readerMode")?.primary?.display ?? "⌥⌘R") and View ▸ Show Reader open Reader either way.",
                                  isOn: $store.settings.showReaderButton)
                    .padding(.leading, toolbarArt ? 94 + 14 : 0)
                // Not in Arc (Zen's and Chrome's address bar; asked on X, Victor 5 Dec 2026): Arc opens the centred bar
                // from the toolbar's address on ordinary sites (ToolbarAddressPanel). Only with the toolbar on.
                if SettingsGate.toolbarSuggestions.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsToggleRow("Show suggestions under the toolbar’s address",
                                      detail: "Clicking the toolbar’s address or pressing \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") edits the address right where it is, with suggestions dropping down under it. Off, as in Arc, the command bar opens in the middle of the window.",
                                      isOn: $store.settings.suggestionsUnderToolbarAddress)
                        .padding(.leading, toolbarArt ? 94 + 14 : 0)
                }
                // Not in Arc (#404): the toolbar floats over the page (ToolbarAutoHide). Only with the toolbar on.
                if SettingsGate.toolbarAutoHide.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Hide the toolbar until you need it",
                                      detail: "The page takes the toolbar’s room. Move the pointer to the top of the page and the toolbar slides in over it.",
                                      isOn: $store.settings.autoHideToolbar) { SettingsArt.autoHideToolbar }
                }
            }

            SettingsHeader("Sidebar").padding(.top, 20)
            SettingsFeatureCard {
                // Arc's single-space mode ("Hide Space Header" on the space's menu) and SherpaScott's "never" (Discord,
                // 30 Nov 2026), one menu since 10 Dec 2026 (SpaceHeaderChoice).
                SettingsFeatureRow("Space header",
                                   detail: "When the space’s name shows above your tabs. With two or more spaces is Arc’s: with one space, its name and its icon at the bottom of the sidebar go. Never, your tabs start right under your favorites, and you switch spaces with the icons at the bottom.",
                                   picture: { SettingsArt.spaceHeaderAnySpaces },
                                   trailing: {
                                       Picker("Space header", selection: Binding(get: { SpaceHeaderChoice(store.settings) },
                                                                                 set: { store.settings = $0.applied(to: store.settings) })) {
                                           ForEach(SpaceHeaderChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                                       }
                                       .labelsHidden().fixedSize()
                                   })
                SettingsCardDivider()
                // Not in Arc (Dia has it): a card beside a resting tab (TabHoverCard).
                SettingsSwitchRow("Tab card on hover",
                                  detail: "Rest the pointer on a tab, and a card beside the sidebar shows its full name with buttons to pin it, add it to Favorites and open it in Split View, as in Dia. With Ask on Page on, a fourth asks about the page.",
                                  isOn: $store.settings.tabHoverCard) { SettingsArt.tabHoverCard }
                SettingsCardDivider()
                // Discussion #1031, not in Arc: Arc keeps only the open tab of a closed folder in sight (FolderPeek.shown).
                SettingsSwitchRow("Show loaded tabs in closed folders",
                                  detail: "A closed folder or Tidy Tabs group keeps every tab whose page is loaded in sight under it, not only the tab you’re on. A tab put to sleep to free memory goes back inside. Off, as in Arc, a closed folder shows only the tab you’re on.",
                                  isOn: $store.settings.showLoadedTabsInClosedFolders) { SettingsArt.loadedTabsInClosedFolders }
                SettingsCardDivider()
                // GitHub #464, not in Arc: the window's layout in a mirror (SidebarSide).
                SettingsSwitchRow("Sidebar on the right",
                                  detail: "The sidebar, with the window’s close, minimize and zoom buttons, sits on the right of the window. Hidden, it slides in from the right edge.",
                                  isOn: Binding(get: { store.settings.sidebarSide == .right },
                                                set: { store.settings.sidebarSide = $0 ? .right : .left })) { SettingsArt.sidebarOnRight }
                SettingsCardDivider()
                // GitHub #1277, not in Arc: opt out of the line drawn by default for #1219.
                SettingsSwitchRow("Floating sidebar outline",
                                  detail: "Draw a thin white line just inside the floating sidebar’s rounded edge in dark mode, as in Arc. Off, the dark panel has no line around it.",
                                  isOn: $store.settings.floatingSidebarOutline) { SettingsArt.floatingSidebarOutline }
                SettingsCardDivider()
                // GitHub #1229, not in Arc (Zen's): Arc's hidden sidebar waits 0.1 s at the edge (FloatingSidebarGeometry.revealWait).
                SettingsToggleRow("Show the hidden sidebar without waiting",
                                  detail: "With the sidebar hidden, it slides out as soon as the pointer reaches the window’s edge. Off, as in Arc, it waits a tenth of a second there, so brushing past the edge doesn’t bring it out.",
                                  isOn: $store.settings.revealHiddenSidebarAtOnce)
                    .settingsTextColumn()
            }

            SettingsHeader("Favorites").padding(.top, 20)
            SettingsFeatureCard {
                // Discord #help (Abid, 8 Dec 2026), not in Arc, which stops at four (FavoritesLayout, TabSize.favoritesPerRow).
                SettingsFeatureRow("Favorites per row",
                                   detail: "How many favorites can sit side by side at the top of the sidebar, from 4 to 8. Arc’s is 4. Past 4 they turn into small squares, and only as many fit as the sidebar is wide enough for, so widen it to fit more.",
                                   picture: { SettingsArt.favoritesPerRow(store.settings.favoritesPerRow) },
                                   trailing: { SettingsPointsSlider("Favorites per row",
                                                                    value: Binding(get: { Double(store.settings.favoritesPerRow) },
                                                                                   set: { store.settings.favoritesPerRow = FavoritesLayout.clampedPerRow(Int($0.rounded())) }),
                                                                    range: Double(FavoritesLayout.perRowRange.lowerBound)...Double(FavoritesLayout.perRowRange.upperBound),
                                                                    clamp: { Double(FavoritesLayout.clampedPerRow(Int($0.rounded()))) }, unit: "") })
                SettingsCardDivider()
                // Discussions #1456, as in Zen, not in Arc: a short last row of favorites fills the width (TabSize.stretchLastFavoritesRow).
                SettingsSwitchRow("Stretch the last row of favorites",
                                  detail: "When the last row of favorites isn’t full, its tiles spread across the whole width, as in Zen, so ten favorites four to a row end in two wide tiles. Off, as in Arc, they keep the other tiles’ width and leave the rest of the row empty.",
                                  isOn: $store.settings.stretchLastFavoritesRow) { SettingsArt.stretchLastFavoritesRow }
            }

            SettingsHeader("Pages").padding(.top, 20)
            SettingsFeatureCard {
                // Discussion #751, not in Arc: Chromium darkens pages with no dark look of their own (DarkWebsites).
                SettingsSwitchRow("Dark websites",
                                  detail: "While websites are dark, those with only a light look are shown dark too. Sites with a dark mode of their own keep it.",
                                  isOn: $store.settings.darkenWebsites) { SettingsArt.darkWebsites }
                // #1452, asked on Discord: sites Dark websites leaves light, also the Site Control Center's Dark Website.
                if SettingsGate.sitesKeptLight.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsPlainRow("Sites kept light", detail: keptLightDetail) {
                        Button("Sites…") { showsKeptLightSites = true }
                    }
                    .settingsTextColumn()
                }
            }
            .sheet(isPresented: $showsKeptLightSites) {
                KeepActiveSitesView(list: \.lightWebsiteList, copy: .keptLight).environment(store)
            }

            SettingsHeader("Tabs").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #601, not in Arc: Arc's ⇧⌘T switches to the space of the tab closed last.
                SettingsToggleRow("Reopen tabs from this Space only",
                                  detail: "Restore Last Closed Tab (⇧⌘T) brings back the tab you closed last in the Space you’re in, instead of switching to another Space.",
                                  isOn: $store.settings.reopenClosedTabCurrentSpaceOnly)
                SettingsCardDivider()
                // Not in Arc: Arc's ⇧⌘T and ⌘Z select whatever they bring back (ReopenClosedTab.Decision.selects).
                SettingsToggleRow("Reopen tabs without switching to them",
                                  detail: "Restore Last Closed Tab (⇧⌘T) and ⌘Z put a tab you closed while on another tab back in its place, and you stay where you are. A tab you closed while on it opens again. Off, as in Arc, every tab they bring back opens.",
                                  isOn: $store.settings.reopenClosedTabKeepsSelection)
                SettingsCardDivider()
                // GitHub #1015, not in Arc: Arc's first click from behind another app only brings it forward (PageFirstClick).
                SettingsToggleRow("Switch tabs from behind other apps",
                                  detail: "While another app is in front, one click on a tab in the sidebar brings Cra forward and opens that tab. Off, as in Arc, that click only brings Cra forward and the next one opens the tab.",
                                  isOn: $store.settings.switchTabsFromBehind)
                SettingsCardDivider()
                // Not in Arc: Arc 1.176.0 ignores a click on the page beside the open Library (LibraryClickBeside).
                SettingsToggleRow("Click beside the Library closes it",
                                  detail: "With the Library open, a click on the page beside it closes the Library, as its back arrow does, and you can type in the page. The click goes no further, so a link under it doesn’t open.",
                                  isOn: $store.settings.libraryClickBesideCloses)
            }
        }
    }

    private var keptLightDetail: String {
        let lead = "Pages on these sites keep their light look."
        switch store.settings.lightWebsiteList.count {
        case 0: return lead
        case 1: return lead + " 1 site listed."
        case let n: return lead + " \(n) sites listed."
        }
    }
}
