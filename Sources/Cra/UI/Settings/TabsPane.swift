import SwiftUI

/// Settings ▸ Tabs. Dia draws this pane as a two-column form of checkboxes, whose titles didn't
/// say what each one did. Cra gives every setting a line saying what it changes, and the ones
/// that change how Cra looks a picture of it, the way Arc's Max pane draws a feature. The address
/// bar picks between onboarding's two layout pictures. Links have a pane of their own, as in Arc.
struct TabsPane: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsKeepActiveSites = false
    @State private var showsKeptLightSites = false

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            // #305: onboarding's "Choose where the address bar goes". Arc keeps it in View ▸ Show Toolbar.
            SettingsHeader("Address bar")
            SettingsFeatureCard {
                HStack(spacing: 12) {
                    ForEach(AddressBarPlacement.allCases, id: \.self) { placement in
                        AddressBarTile(placement: placement, selection: $store.settings.addressBarPlacement)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
            }
            SettingsFootnote("\(KeyBindingRegistry.shared.action("toggleToolbar")?.primary?.display ?? "⇧⌘D") in any window, or the View menu’s Show Toolbar, switches it too.")
            SettingsFeatureCard {
                // GitHub #344, not in Arc: Arc's address opens its address panel on a click (#663).
                // It applies to the toolbar's address as well (Discord #help, 25 Nov).
                SettingsToggleRow("Edit the address in place",
                                  detail: "Clicking the address, at the top of the sidebar or in the toolbar, lets you edit it right there instead of opening the command bar. \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") still opens the command bar.",
                                  isOn: $store.settings.editAddressInPlace)
                SettingsCardDivider()
                // Not in Arc (Zen's and Chrome's address bar; asked on X, Victor 5 Dec 2026): Arc opens the centred bar
                // from the toolbar's address on ordinary sites (ToolbarAddressPanel).
                SettingsToggleRow("Show suggestions under the toolbar’s address",
                                  detail: "With the toolbar on, clicking its address or pressing \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") edits the address right where it is, with suggestions dropping down under it. Off, as in Arc, the command bar opens in the middle of the window.",
                                  isOn: $store.settings.suggestionsUnderToolbarAddress)
                SettingsCardDivider()
                // Not in Arc, which has no Reader on the Mac (#1253): the button is off until asked for.
                SettingsToggleRow("Show the Reader button",
                                  detail: "On a page with an article, a Reader button sits in the toolbar after the Extensions button, and in the sidebar’s address field. \(KeyBindingRegistry.shared.action("readerMode")?.primary?.display ?? "⌥⌘R") and View ▸ Show Reader open Reader either way.",
                                  isOn: $store.settings.showReaderButton)
            }
            .padding(.top, 12)

            // Victor, 4 Dec 2026, after Dia (not in Arc): what ⌘T opens (CraCore HomePage). A window with no tab shows the
            // home page either way.
            SettingsHeader("New tab opens").padding(.top, 20)
            SettingsFeatureCard {
                HStack(spacing: 12) {
                    ForEach(NewTabOpens.allCases, id: \.self) { choice in
                        NewTabOpensTile(choice: choice, selection: $store.settings.newTabOpens)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
            }
            SettingsFootnote("A window or space with no tab shows the home page either way: a search that works as the command bar does. Right-click the page to add your own sites under it.")

            // Settings that change how Cra looks carry a picture of the change.
            SettingsHeader("Sidebar").padding(.top, 20)
            SettingsFeatureCard {
                SettingsSwitchRow("New tabs at the top",
                                  detail: "A new tab goes above your other tabs instead of below them.",
                                  isOn: $store.settings.newTabsAtTop) { SettingsArt.newTabsAtTop }
                SettingsCardDivider()
                SettingsSwitchRow("New Tab button above tabs",
                                  detail: "The + New Tab row sits at the top of the tab list, where you can always reach it.",
                                  isOn: $store.settings.newTabButtonAtTop) { SettingsArt.newTabButtonAtTop }
                SettingsCardDivider()
                // Discussions #637 and SherpaScott on Discord, not in Arc: the sidebar's rows and their titles (TabSize).
                SettingsFeatureRow("Tab height",
                                   detail: "How tall tabs and folders are in the sidebar, from 28 pt to 44 pt. Arc’s is 40 pt. Lower fits more of them before the sidebar scrolls.",
                                   picture: { SettingsArt.tabSize(store.settings.tabSize) },
                                   trailing: { SettingsPointsSlider("Tab height", value: $store.settings.tabHeight,
                                                                    range: TabSize.heightRange, clamp: TabSize.clampedHeight) })
                SettingsCardDivider()
                SettingsFeatureRow("Text size",
                                   detail: "How large the names of tabs and folders are in the sidebar, from 11 pt to 16 pt. Arc’s is 14 pt.",
                                   picture: { SettingsArt.tabSize(store.settings.tabSize) },
                                   trailing: { SettingsPointsSlider("Text size", value: $store.settings.tabTextSize,
                                                                    range: TabSize.textRange, clamp: TabSize.clampedText) })
                SettingsCardDivider()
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
                SettingsCardDivider()
                // Discussions #988 (tronic1983), not in Arc: denser favorites, pinned extensions and space dock (TabSize.narrow).
                SettingsSwitchRow("Fit more in a narrow sidebar",
                                  detail: "Favorites stay four to a row as small squares, pinned extensions sit closer together, and the spaces at the bottom of the sidebar show their icons, smaller, instead of turning into dots. Made for a sidebar under 200 pt wide.",
                                  isOn: $store.settings.narrowSidebar) { SettingsArt.narrowSidebar }
                SettingsCardDivider()
                // GitHub #971, not in Arc (Dia has it): open folders on cards (SidebarFolderCards).
                SettingsSwitchRow("Open folders on cards",
                                  detail: "An open folder and its tabs sit on a rounded card, as in Dia, so you can see where the folder ends. A folder open inside it gets a card of its own. A Tidy Tabs group sits on a card too, and opens and closes as a folder does. A folder’s or group’s name has a chevron after it, and a closed one is a plain row. A folder or group takes one of eight colors, or a color of its own, from the top of its menu.",
                                  isOn: $store.settings.folderCards) { SettingsArt.folderCards }
                SettingsCardDivider()
                // Discord (Ady, 9 Dec 2026), on cards only: Dia's site icon on a folder, or Arc's folder (GroupIcon).
                SettingsSwitchRow("Site icons on folders",
                                  detail: "With Open folders on cards on, a folder shows the site icon of its first tab, as in Dia. Off, every folder keeps Arc’s folder icon. An icon you pick for a folder in Change Icon… shows either way.",
                                  isOn: $store.settings.siteIconsOnFolders, enabled: store.settings.folderCards) {
                    SettingsArt.siteIconsOnFolders(store.settings.siteIconsOnFolders)
                }
                SettingsCardDivider()
                // Discussion #1031, not in Arc: Arc keeps only the open tab of a closed folder in sight (FolderPeek.shown).
                SettingsSwitchRow("Show loaded tabs in closed folders",
                                  detail: "A closed folder or Tidy Tabs group keeps every tab whose page is loaded in sight under it, not only the tab you’re on. A tab put to sleep to free memory goes back inside. Off, as in Arc, a closed folder shows only the tab you’re on.",
                                  isOn: $store.settings.showLoadedTabsInClosedFolders) { SettingsArt.loadedTabsInClosedFolders }
                SettingsCardDivider()
                // Not in Arc (Dia has it): a card beside a resting tab (TabHoverCard).
                SettingsSwitchRow("Tab card on hover",
                                  detail: "Rest the pointer on a tab, and a card beside the sidebar shows its full name with buttons to pin it, add it to Favorites and open it in Split View, as in Dia. With Ask on Page on, a fourth asks about the page.",
                                  isOn: $store.settings.tabHoverCard) { SettingsArt.tabHoverCard }
                // Discussion #915, not in Arc: emoji, Replace Folder and Apple Intelligence's suggestions in a folder's
                // Change Icon… (FolderIconLook, FolderIconSuggestion).
                SettingsSwitchRow("More folder icons",
                                  detail: "A folder’s Change Icon… offers emoji too, and its icon can take the folder’s place instead of sitting inside it. With Apple Intelligence on, it suggests symbols that fit the folder’s name and tabs.",
                                  isOn: $store.settings.moreFolderIcons) { SettingsArt.moreFolderIcons }
                SettingsCardDivider()
                SettingsSwitchRow("Colorful favorite outline",
                                  detail: "The open favorite’s rim follows every color in its logo, around the tile, instead of its main color.",
                                  isOn: $store.settings.favoriteLogoOutline) { SettingsArt.favoriteLogoOutline }
                SettingsCardDivider()
                // Not in Arc (SherpaScott on Discord): no space header at the top of the tabs (SpaceHeaderVisibility).
                SettingsSwitchRow("Space header",
                                  detail: "Show the space’s name above your tabs. Off, your tabs start right under your favorites; switch spaces with the icons at the bottom of the sidebar.",
                                  isOn: $store.settings.showSpaceHeader) { SettingsArt.spaceHeaderAnySpaces }
                SettingsCardDivider()
                // Arc's single-space mode ("Hide Space Header" on the space's menu), for people who
                // don't use spaces.
                SettingsSwitchRow("Space header with one space",
                                  detail: "Show the space’s name at the top and its icon at the bottom of the sidebar, even while you have only one space.",
                                  isOn: $store.settings.showSpaceHeaderOnSingleSpace) { SettingsArt.spaceHeader }
                SettingsCardDivider()
                // GitHub #1229, not in Arc (Zen's): Arc's hidden sidebar waits 0.1 s at the edge (FloatingSidebarGeometry.revealWait).
                SettingsToggleRow("Show the hidden sidebar without waiting",
                                  detail: "With the sidebar hidden, it slides out as soon as the pointer reaches the window’s edge. Off, as in Arc, it waits a tenth of a second there, so brushing past the edge doesn’t bring it out.",
                                  isOn: $store.settings.revealHiddenSidebarAtOnce)
                SettingsCardDivider()
                // GitHub #464, not in Arc: the window's layout in a mirror (SidebarSide).
                SettingsSwitchRow("Sidebar on the right",
                                  detail: "The sidebar, with the window’s close, minimize and zoom buttons, sits on the right of the window. Hidden, it slides in from the right edge.",
                                  isOn: Binding(get: { store.settings.sidebarSide == .right },
                                                set: { store.settings.sidebarSide = $0 ? .right : .left })) { SettingsArt.sidebarOnRight }
                SettingsCardDivider()
                // Ideas #366, not in Arc: the space's colours thin over a glass (SidebarGlass).
                SettingsSwitchRow("Translucent sidebar",
                                  detail: "The sidebar and the window around your pages turn to glass, so what’s behind the window shows through, darkened on a dark theme. The floating sidebar lets the page under it show through, and the now-playing player turns to glass with it.",
                                  isOn: $store.settings.translucentSidebar) { SettingsArt.translucentSidebar }
                SettingsCardDivider()
                // GitHub #1277, not in Arc: opt out of the line drawn by default for #1219.
                SettingsSwitchRow("Floating sidebar outline",
                                  detail: "Draw a thin white line just inside the floating sidebar’s rounded edge in dark mode, as in Arc. Off, the dark panel has no line around it.",
                                  isOn: $store.settings.floatingSidebarOutline) { SettingsArt.floatingSidebarOutline }
                SettingsCardDivider()
                // GitHub #1317, not in Arc: the now-playing player turned off (SidebarPlayerCards).
                SettingsSwitchRow("Sidebar player",
                                  detail: "Show the now-playing player at the bottom of the sidebar for tabs playing sound or video that you aren’t looking at. Off, it never shows, and sound, video and Picture in Picture play on as before.",
                                  isOn: $store.settings.sidebarPlayer) { SettingsArt.sidebarPlayer }
                SettingsCardDivider()
                // Ideas #366, not in Arc: the now-playing cards in the sidebar's colour (NowPlayingTint).
                SettingsSwitchRow("Player in the space’s colour",
                                  detail: "The now-playing player at the bottom of the sidebar takes your space’s colour, like a selected tab, instead of Arc’s white or black. With a translucent sidebar it is glass either way.",
                                  isOn: Binding(get: { store.settings.nowPlayingTint == .theme },
                                                set: { store.settings.nowPlayingTint = $0 ? .theme : .arc })) { SettingsArt.nowPlayingTint }
                SettingsCardDivider()
                // Discussion #761, not in Arc: the island player (NowPlayingStyle), after Yab's.
                SettingsSwitchRow("Player with artwork",
                                  detail: "The now-playing player becomes a slim bar with the artwork, title and artist of what’s playing. Hover it for a progress bar and 15-second skips.",
                                  isOn: Binding(get: { store.settings.nowPlayingStyle == .island },
                                                set: { store.settings.nowPlayingStyle = $0 ? .island : .arc })) { SettingsArt.nowPlayingIsland }
                SettingsCardDivider()
                // Not in Arc: Arc 1.176.0 ignores a click on the page beside the open Library (LibraryClickBeside).
                SettingsToggleRow("Click beside the Library closes it",
                                  detail: "With the Library open, a click on the page beside it closes the Library, as its back arrow does, and you can type in the page. The click goes no further, so a link under it doesn’t open.",
                                  isOn: $store.settings.libraryClickBesideCloses)
                    .settingsTextColumn()
            }

            SettingsHeader("Pages").padding(.top, 20)
            SettingsFeatureCard {
                // Ideas #366, not in Arc: the room round the pages (PageMargin); Edge to edge is its zero.
                SettingsFeatureRow("Margin",
                                   detail: "How much room is left around your pages, from 1 pt to Arc’s 10 pt. Edge to edge takes it away.",
                                   picture: { SettingsArt.pageMargin(store.settings.pageMargin) },
                                   trailing: { SettingsMarginSlider(margin: $store.settings.pageMargin, enabled: !store.settings.edgeToEdgeContent) })
                SettingsCardDivider()
                SettingsSwitchRow("Edge to edge",
                                  detail: "Pages fill the window, with no margin around them and square corners, unless Rounded corners is on.",
                                  isOn: $store.settings.edgeToEdgeContent) { SettingsArt.edgeToEdge }
                SettingsCardDivider()
                // Ideas #582, not in Arc: edge to edge keeps the round (CardFill.cornerRadius).
                SettingsSwitchRow("Rounded corners",
                                  detail: "Edge to edge, pages keep rounded corners, still with no margin or shadow around them. In a split every page is rounded.",
                                  isOn: $store.settings.edgeToEdgeRoundedCorners,
                                  enabled: store.settings.edgeToEdgeContent) { SettingsArt.edgeToEdgeRounded }
                SettingsCardDivider()
                // Not in Arc (#404): the toolbar floats over the page (ToolbarAutoHide).
                SettingsSwitchRow("Hide the toolbar until you need it",
                                  detail: "The page takes the toolbar’s room. Move the pointer to the top of the page and the toolbar slides in over it.",
                                  isOn: $store.settings.autoHideToolbar,
                                  enabled: store.settings.addressBarPlacement == .toolbar) { SettingsArt.autoHideToolbar }
                SettingsCardDivider()
                // Discussion #751, not in Arc: Chromium darkens pages with no dark look of their own (DarkWebsites).
                SettingsSwitchRow("Dark websites",
                                  detail: "While websites are dark, those with only a light look are shown dark too. Sites with a dark mode of their own keep it.",
                                  isOn: $store.settings.darkenWebsites) { SettingsArt.darkWebsites }
                SettingsCardDivider()
                // #1452, asked on Discord: sites Dark websites leaves light, also the Site Control Center's Dark Website.
                SettingsPlainRow("Sites kept light", detail: keptLightDetail) {
                    Button("Sites…") { showsKeptLightSites = true }
                        .disabled(!store.settings.darkenWebsites)
                }
            }
            .sheet(isPresented: $showsKeptLightSites) {
                KeepActiveSitesView(list: \.lightWebsiteList, copy: .keptLight).environment(store)
            }

            SettingsHeader("Tabs and Favorites").padding(.top, 20)
            SettingsFeatureCard {
                // #154: Arc's favorites, one set per profile.
                SettingsToggleRow("Share Favorites across Spaces",
                                  detail: "Spaces on the same profile show the same Favorites, as in Arc. Turning it on combines their Favorites; turning it off gives each Space its own copy.",
                                  isOn: Binding(get: { store.settings.sharedFavorites }, set: { store.setFavoritesShared($0) }))
                SettingsCardDivider()
                // GitHub #1422, not in Arc: Arc's "Auto archived N tabs" toast always shows (AutoArchiveNotice).
                SettingsToggleRow("Show a toast when tabs are archived",
                                  detail: "After tabs you haven’t used are archived, a toast says how many, and clicking it opens the Archive. Off, tabs are still archived, without the toast. On, as in Arc.",
                                  isOn: $store.settings.autoArchiveToast)
                SettingsCardDivider()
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
                // Not in Arc (asked on X, Victor 2 Dec 2026): Arc draws every pinned tab alike (UnloadedTabFade).
                SettingsToggleRow("Fade pinned tabs that aren’t loaded",
                                  detail: "A pinned tab whose page isn’t open, because it hasn’t loaded since you opened Cra or was put to sleep to free memory, shows its icon and name faded. It loads when you open it. Off, as in Arc, every pinned tab looks the same.",
                                  isOn: $store.settings.fadeUnloadedPinnedTabs)
                SettingsCardDivider()
                // Not in Arc (asked on X, Victor 5 Dec 2026): the same fade for Today's tabs (UnloadedTabFade).
                SettingsToggleRow("Fade Today tabs that aren’t loaded",
                                  detail: "A tab in Today whose page isn’t open, because it hasn’t loaded since you opened Cra or was put to sleep to free memory, shows its icon and name faded. It loads when you open it. Off, as in Arc, every tab in Today looks the same.",
                                  isOn: $store.settings.fadeUnloadedTodayTabs)
                SettingsCardDivider()
                // Not in Arc (Zen's; asked on X, Victor 5 Dec 2026): Arc keeps each pinned tab where it was (PinnedLaunchReset).
                SettingsToggleRow("Reset pinned tabs when Cra opens",
                                  detail: "Every pinned tab and Favorite starts on its pinned page each time you open Cra, wherever you had browsed to in it. Off, as in Arc, each opens on the page you left it on.",
                                  isOn: $store.settings.resetPinnedTabsOnLaunch)
                SettingsCardDivider()
                // Not in Arc (asked by a Zen user, GitHub #1283): Arc loads a pinned tab when it's first opened (PinnedLaunchLoad).
                SettingsToggleRow("Load pinned tabs when Cra opens",
                                  detail: "Every pinned tab and Favorite loads in the background as soon as you open Cra, so its page is ready when you go to it. Off, as in Arc, each loads the first time you open it.",
                                  isOn: $store.settings.loadPinnedTabsOnLaunch)
            }

            SettingsHeader("Memory").padding(.top, 20)
            SettingsFeatureCard {
                // Tab sleeping (GitHub #153): Arc's 4 hours and nothing more unless you ask.
                SettingsToggleRow("Free memory from unused tabs",
                                  detail: "A tab you haven’t used for a while is forced out of memory and reloads when you open it.",
                                  isOn: $store.settings.tabSleepTimerEnabled) {
                    SettingsInlinePicker(label: "After", selection: $store.settings.tabSleepAfter, enabled: store.settings.tabSleepTimerEnabled) {
                        ForEach(TabSleepThreshold.allCases) { Text($0.label).tag($0) }
                    }
                }
                SettingsCardDivider()
                SettingsToggleRow("Free memory when the Mac runs short",
                                  detail: "While macOS is short of memory, the tabs hidden longest are forced out of it, a few at a time.",
                                  isOn: $store.settings.tabSleepOnMemoryPressure)
                SettingsCardDivider()
                // #458: Arc's (and Chrome's) list at arc://settings/performance.
                SettingsPlainRow("Always keep these sites active", detail: keepActiveDetail) {
                    Button("Sites…") { showsKeepActiveSites = true }
                }
            }
            SettingsFootnote(tabSleepNote)
        }
        .sheet(isPresented: $showsKeepActiveSites) {
            KeepActiveSitesView().environment(store)
        }
    }

    private var keptLightDetail: String {
        let lead = "While Dark websites is on, pages on these sites keep their light look."
        switch store.settings.lightWebsiteList.count {
        case 0: return lead
        case 1: return lead + " 1 site listed."
        case let n: return lead + " \(n) sites listed."
        }
    }

    private var keepActiveDetail: String {
        let lead = "Tabs on these sites stay in memory and keep running, however long they’re hidden."
        switch store.settings.keepActiveSites.count {
        case 0: return lead
        case 1: return lead + " 1 site listed."
        case let n: return lead + " \(n) sites listed."
        }
    }

    /// Says which tabs stay in memory, before the user finds out.
    private var tabSleepNote: String {
        let s = store.settings
        var note = "Tabs playing sound, recording or holding text you typed stay in memory."
        if s.tabSleepTimerEnabled, TabSleepPolicy.timer(s.tabSleepAfter).keepsRecentTabs {
            note += s.tabSleepOnMemoryPressure ? " So do the 10 tabs you used last, unless the Mac is short of memory." : " So do the 10 tabs you used last."
        }
        // #458: Chrome's urgent discarding takes kept sites after every other tab; say so where it applies.
        if !s.keepActiveSites.isEmpty, s.tabSleepOnMemoryPressure {
            note += " Sites you keep active are the last to go when the Mac is short of memory."
        }
        return note
    }
}

/// One of the two address bar layouts: onboarding's picture (Dia's TabLayout artwork) with a
/// ring when picked, its name and where that puts the address bar underneath.
private struct AddressBarTile: View {
    let placement: AddressBarPlacement
    @Binding var selection: AddressBarPlacement
    @Environment(\.colorScheme) private var scheme

    private static let width: CGFloat = 150

    var body: some View {
        let selected = selection == placement
        let k = Self.width / 230
        VStack(spacing: 4) {
            LayoutArt(toolbar: placement == .toolbar, selected: selected, dark: scheme == .dark)
                .frame(width: 230, height: 180)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: 230 * k, height: 180 * k, alignment: .topLeading)
            Text(placement.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
            Text(placement.detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selection = placement } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(placement.title): the address bar \(placement.detail.lowercased())")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection = placement }
    }
}

/// One of "New tab opens"'s two choices: a picture of what ⌘T does, its name and a line under it.
private struct NewTabOpensTile: View {
    let choice: NewTabOpens
    @Binding var selection: NewTabOpens

    private static let scale: CGFloat = 1.7
    private static let ringWidth: CGFloat = 2.5
    private static let ringGap: CGFloat = 3

    private var title: String { choice == .commandBar ? "Command Bar" : "Home Page" }
    private var detail: String { choice == .commandBar ? "Over the page, as in Arc" : "A New Tab with search, as in Dia" }

    var body: some View {
        let selected = selection == choice
        VStack(spacing: 4) {
            Group { if choice == .commandBar { SettingsArt.newTabCommandBar } else { SettingsArt.newTabHomePage } }
                .scaleEffect(Self.scale, anchor: .topLeading)
                .frame(width: 88 * Self.scale, height: 56 * Self.scale, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
                // The chosen one: the App Icon picker's ring in Settings' blue, a gap out from the picture (Victor, 11 Dec
                // 2026: a line on the picture's edge didn't show which was picked).
                .padding(Self.ringGap + Self.ringWidth)
                .overlay(RoundedRectangle(cornerRadius: 8 + Self.ringGap + Self.ringWidth, style: .continuous)
                    .strokeBorder(Color.settingsBlue, lineWidth: Self.ringWidth)
                    .opacity(selected ? 1 : 0))
            Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selection = choice } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): ⌘T opens \(choice == .commandBar ? "the command bar over the page" : "a New Tab with the home page")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection = choice }
    }
}
