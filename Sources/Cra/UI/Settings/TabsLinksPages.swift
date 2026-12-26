import SwiftUI

// Settings ▸ Tabs & Links: what tabs and links do, in pages down the left (Pacct's mockups, Discord #general,
// 11 Dec 2026): Previews, Behavior, New tabs and Views (Little Window, Peek and Split View, LinksPane).

/// Tabs & Links ▸ Previews: Arc's "Show Arc Previews:" sheet (General ▸ Previews Settings…), here as a page. What shows
/// when you hover a folder, a pinned tab or a favorite: all seven of Arc's, in its order (GitHub #376); Outlook and
/// Notion Calendar read with the page's own sign-in, as the Google ones do, not Arc's Microsoft sign-in.
struct PreviewsPage: View {
    @Environment(SidebarStore.self) private var store

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            SettingsBlurb("Save a click! Hover your mouse over a Folder, Pinned, or Favorited tab to quickly preview what you need from that site!")
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(L10n.tr("Folders"), isOn: $store.settings.folderPreviews)
                    Toggle(L10n.tr("Google Calendar"), isOn: $store.settings.calendarHoverPreview)
                    Toggle(L10n.tr("Google Mail"), isOn: $store.settings.favoritePreviews)
                    Toggle(L10n.tr("Outlook Calendar"), isOn: $store.settings.outlookCalendarPreviews)
                    Toggle(L10n.tr("Outlook Mail"), isOn: $store.settings.outlookMailPreviews)
                    Toggle(L10n.tr("Recent pages on Linear, Notion, and Figma"), isOn: $store.settings.recentPagesPreviews)
                    Toggle(L10n.tr("Notion Calendar"), isOn: $store.settings.notionCalendarPreviews)
                    Toggle(L10n.tr("GitHub Pull Requests"), isOn: $store.settings.pullRequestPreviews)
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 13))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .settingsSearchTarget("Show Previews")
            .padding(.top, 16)
        }
    }
}

/// Tabs & Links ▸ Behavior: what tabs do, where links from other apps go, and videos.
struct BehaviorPage: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsAirTrafficControl = false
    @State private var showsLinkHandlers = false
    @State private var showsApps = false

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            SettingsFeatureCard {
                SettingsToggleRow("Reuse existing tabs",
                                  detail: "A link or address already open in this Space switches to its tab.",
                                  isOn: $store.settings.reuseExistingTabs)
                SettingsCardDivider()
                SettingsToggleRow("Create Today headers manually",
                                  detail: "Right-click selected Today tabs ▸ New Header names a group.",
                                  isOn: $store.settings.manualTabHeaders)
                SettingsCardDivider()
                // #154: Arc's favorites, one set per profile.
                SettingsToggleRow("Share Favorites across Spaces",
                                  detail: "Spaces on the same profile share their Favorites.",
                                  isOn: Binding(get: { store.settings.sharedFavorites }, set: { store.setFavoritesShared($0) }))
                SettingsCardDivider()
                // GitHub #2589, not in Arc: its Blank Window has no Favorites.
                SettingsToggleRow("Show Favorites in dragged-out windows",
                                  detail: "Drag a tab out and its window has your Favorites too.",
                                  isOn: $store.settings.favoritesInDraggedOutWindows)
                SettingsCardDivider()
                SettingsToggleRow("Open pinned tabs in Today",
                                  detail: "Clicking a pinned tab opens its saved page in a new Today tab. The pin stays unchanged.",
                                  isOn: $store.settings.openPinnedTabsInToday)
                SettingsCardDivider()
                // GitHub #1422, not in Arc: Arc's "Auto archived N tabs" toast always shows (AutoArchiveNotice).
                SettingsToggleRow("Show a toast when tabs are archived",
                                  detail: "A toast says how many tabs were archived.",
                                  isOn: $store.settings.autoArchiveToast)
                SettingsCardDivider()
                // Discussion #1807: read through a batch of links without returning to the page that opened them.
                SettingsToggleRow("Follow sidebar order when closing tabs",
                                  detail: "Choose whether closing a tab opens the one above or below it.",
                                  isOn: $store.settings.followSidebarOrderOnClose) {
                    if store.settings.followSidebarOrderOnClose {
                        SettingsInlinePicker(label: "Prefer the tab", selection: $store.settings.sidebarCloseDirection) {
                            Text(L10n.tr("Above")).tag(CloseSuccessor.Direction.above)
                            Text(L10n.tr("Below")).tag(CloseSuccessor.Direction.below)
                        }
                    }
                }
                SettingsCardDivider()
                // GitHub #601, not in Arc: Arc's ⇧⌘T switches to the space of the tab closed last.
                SettingsToggleRow("Reopen tabs from this Space only",
                                  detail: "⇧⌘T reopens tabs from the Space you’re in.",
                                  isOn: $store.settings.reopenClosedTabCurrentSpaceOnly)
                SettingsCardDivider()
                // Not in Arc: Arc's ⇧⌘T and ⌘Z select whatever they bring back (ReopenClosedTab.Decision.selects).
                SettingsToggleRow("Reopen tabs without switching to them",
                                  detail: "⇧⌘T and ⌘Z reopen a tab without switching to it.",
                                  isOn: $store.settings.reopenClosedTabKeepsSelection)
                SettingsCardDivider()
                // GitHub #1015, not in Arc: Arc's first click from behind another app only brings it forward (PageFirstClick).
                SettingsToggleRow("Switch tabs from behind other apps",
                                  detail: "One click on a tab brings Cra forward and opens it.",
                                  isOn: $store.settings.switchTabsFromBehind)
                SettingsCardDivider()
                // Not in Arc (#1526): Arc 1.177's ⌃Tab lists every Space's recent tabs (TabSwitcherScope); this was Cra's ⌃Tab before.
                SettingsToggleRow("⌃Tab stays in the current Space",
                                  detail: "⌃Tab lists recent tabs from this Space only.",
                                  isOn: $store.settings.recentTabsInCurrentSpace)
                SettingsCardDivider()
                // Not in Arc (#1526): Arc 1.177 shows a switcher pick from another Space only as selected (TabSwitcherRing).
                SettingsToggleRow("Ring tabs the tab switcher brings from another Space",
                                  detail: "A tab ⌃Tab brings from another Space gets a ring.",
                                  isOn: $store.settings.tabSwitcherRingsAcrossSpaces)
                SettingsCardDivider()
                // Not in Arc (asked on X, Victor 2 and 5 Dec 2026; Favorites #1715, 15 Dec; folders #2233, 21 Dec): Arc draws every tab alike
                // (UnloadedTabFade). A tick per kind, as Agents ▸ Profiles picks several.
                SettingsPlainRow("Fade tabs that aren’t loaded",
                                 detail: "Tabs that aren’t loaded show faded, and so do folders of them.",
                                 trailing: {
                                     let choice = UnloadedTabFadeChoice(store.settings)
                                     Menu(choice.title) {
                                         ForEach(UnloadedTabFadeChoice.Kind.allCases, id: \.self) { kind in
                                             Toggle(kind.title, isOn: Binding(
                                                get: { UnloadedTabFadeChoice(store.settings).kinds.contains(kind) },
                                                set: { _ in store.settings = UnloadedTabFadeChoice(store.settings).toggling(kind).applied(to: store.settings) }))
                                         }
                                     }
                                     .fixedSize()
                                     .accessibilityLabel(L10n.tr("Fade tabs that aren’t loaded"))
                                 })
                SettingsCardDivider()
                // Not in Arc (Zen's; asked on X, Victor 5 Dec 2026): Arc keeps each pinned tab where it was (PinnedLaunchReset).
                SettingsToggleRow("Reset pinned tabs when Cra opens",
                                  detail: "Pinned tabs start on their pinned page when Cra opens.",
                                  isOn: $store.settings.resetPinnedTabsOnLaunch)
                SettingsCardDivider()
                // Not in Arc (asked by a Zen user, GitHub #1283): Arc loads a pinned tab when it's first opened (PinnedLaunchLoad).
                SettingsToggleRow("Load pinned tabs when Cra opens",
                                  detail: "Pinned tabs load in the background when Cra opens.",
                                  isOn: $store.settings.loadPinnedTabsOnLaunch)
                SettingsCardDivider()
                // Not in Arc (GitHub #1560): Arc's renamed pinned tab keeps its name on every page (RenamedTabTitle).
                SettingsToggleRow("Renamed pinned tabs show the page you’re on",
                                  detail: "A renamed pinned tab shows the page’s title once you browse away.",
                                  isOn: $store.settings.renamedPinnedTabsShowPage)
            }

            SettingsHeader("Links").padding(.top, 20)
            SettingsCard {
                SettingsCardRow {
                    Text(L10n.tr("Choose where links open inside Cra.")).font(.system(size: 13))
                        .help(routesDetail)
                } trailing: {
                    Button(L10n.tr("Air Traffic Control…")) { showsAirTrafficControl = true }
                }
                SettingsCardDivider()
                // Not in Arc (GitHub #1103): the sites a profile let open email and other links.
                SettingsPlainRow("Websites that open links",
                                 detail: "Sites like Gmail that open email links instead of an app.") {
                    Button(L10n.tr("Websites…")) { showsLinkHandlers = true }
                }
                SettingsCardDivider()
                // Not in Arc (Discussion #470): sites installed with File ▸ Install Page as App….
                SettingsPlainRow("Sites installed as apps",
                                 detail: "Each has its own window and Dock icon. Open or remove them here.") {
                    Button(L10n.tr("Apps…")) { showsApps = true }
                }
                SettingsCardDivider()
                SettingsCardRow {
                    Text(L10n.tr("Links to other sites in apps:")).font(.system(size: 13))
                        .help(L10n.tr("A link you click in an installed app to another site opens in Cra, through Air Traffic Control, or stays in the app’s window."))
                } trailing: {
                    SettingsMenu("Links to other sites in apps", selection: $store.settings.appLinks, values: WebAppLinkPolicy.allCases) { $0.label }
                }
            }

            SettingsHeader("Videos").padding(.top, 20)
            SettingsFeatureCard {
                // Discord #ideas (9 Dec 2026), not in Arc: Arc takes the whole window full screen with the video.
                SettingsSwitchRow("Full-screen videos in their own Space",
                                  detail: "A full-screen video gets its own Space; the window stays put.",
                                  isOn: $store.settings.fullscreenVideosOwnSpace) { SettingsArt.fullscreenVideosOwnSpace }
                SettingsCardDivider()
                // GitHub #2680, not in Arc: its window springs back into a corner.
                SettingsSwitchRow("Tuck Picture in Picture away at the screen’s edge",
                                  detail: "Drag it past the left or right edge. Click the strip to bring it back.",
                                  isOn: $store.settings.pictureInPictureTucksAway) { SettingsArt.pictureInPictureTucksAway }
            }
            // Arc's Advanced ▸ the third card's first switch.
            SettingsCard {
                SettingsTileRow("Enable Picture in Picture when you leave a video tab", symbol: "play.square", tile: .purple, isOn: $store.settings.autoPictureInPicture)
                // GitHub #1044, not in Arc: the video follows you to another space too.
                if store.settings.autoPictureInPicture {
                    SettingsCardDivider()
                    SettingsTileRow("Also when you switch to another space", symbol: "square.stack", tile: .purple,
                                    isOn: $store.settings.autoPictureInPictureOnSpaceSwitch)
                }
            }
            .padding(.top, 9)
        }
        .sheet(isPresented: $showsAirTrafficControl) {
            AirTrafficControlView().environment(store)
        }
        .sheet(isPresented: $showsLinkHandlers) {
            LinkHandlersView().environment(store)
        }
        .sheet(isPresented: $showsApps) {
            InstalledAppsView().environment(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: LinkHandlersView.show)) { _ in showsLinkHandlers = true }
    }

    private var routesDetail: String {
        let lead = L10n.tr("Send links from other apps to the space you choose, by what their address contains.")
        let count = store.settings.linkRoutes.count
        guard count > 0 else { return lead }
        return "\(lead) \(L10n.plural("%lld routes set.", one: "%lld route set.", count))"
    }
}

/// Tabs & Links ▸ New tabs: where a new tab goes in the sidebar, and what a link opened in one does.
struct NewTabsPage: View {
    @Environment(SidebarStore.self) private var store

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            // Not in Arc's settings: what "Open Link in New Tab" does (#276), and where new tabs go in the sidebar.
            SettingsFeatureCard {
                SettingsSwitchRow("New tabs at the top",
                                  detail: "A new tab goes above your other tabs instead of below them.",
                                  isOn: $store.settings.newTabsAtTop) { SettingsArt.newTabsAtTop }
                SettingsCardDivider()
                // Not in Arc (GitHub #1649): Arc's New Folder puts the folder at the end of Pinned.
                SettingsSwitchRow("New folders at the top",
                                  detail: "New folders go above your pinned tabs.",
                                  isOn: $store.settings.newFoldersAtTop) { SettingsArt.newFoldersAtTop }
                SettingsCardDivider()
                SettingsSwitchRow("New Tab button above tabs",
                                  detail: "The + New Tab row sits at the top of the tab list.",
                                  isOn: $store.settings.newTabButtonAtTop) { SettingsArt.newTabButtonAtTop }
                SettingsCardDivider()
                SettingsSwitchRow("Switch to links opened in new tabs",
                                  detail: "“Open Link in New Tab” brings the new tab to the front.",
                                  isOn: $store.settings.openLinksInForeground) { SettingsArt.switchToLinksInNewTabs }
                SettingsCardDivider()
                // Not in Arc's settings (GitHub #532), on by default: Arc puts a link's tab below its source.
                SettingsSwitchRow("Open background tabs below the current tab",
                                  detail: "⌘-clicked links open below the tab you’re reading.",
                                  isOn: $store.settings.backgroundTabsBelowCurrent) { SettingsArt.backgroundTabsBelowCurrent }
                SettingsCardDivider()
                // Not in Arc, off by default: Dia's "⌘-clicking links creates tab groups" (LinkGroupFolder).
                SettingsSwitchRow("Group links you ⌘-click",
                                  detail: "⌘-clicking a link puts both tabs in a folder.",
                                  isOn: $store.settings.groupCommandClickedLinks) { SettingsArt.groupCommandClickedLinks }
                SettingsCardDivider()
                // Not in Arc, off by default, after Dia: a link ⌥⇧-clicked in a tab of a group opens in the group,
                // where new tabs go, with no Peek (GroupLinkClick).
                SettingsSwitchRow("⌥⇧-click opens tab in group",
                                  detail: "⌥⇧-click opens a link in the tab’s group, not a Peek.",
                                  isOn: $store.settings.optionShiftClickOpensTabInGroup) { SettingsArt.optionShiftClickOpensTabInGroup }
                SettingsCardDivider()
                // Not in Arc, off by default: a pinned folder's links open in that folder, not Today
                // (LinkTabPlacement.inPinnedFolder).
                SettingsSwitchRow("Keep links in pinned folders",
                                  detail: "Links you open in a new tab from a pinned folder stay in that folder.",
                                  isOn: $store.settings.linksStayInPinnedFolders) { SettingsArt.linksStayInPinnedFolders }
            }
        }
    }
}
