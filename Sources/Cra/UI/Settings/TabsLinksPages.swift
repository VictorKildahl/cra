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
                    Toggle("Folders", isOn: $store.settings.folderPreviews)
                    Toggle("Google Calendar", isOn: $store.settings.calendarHoverPreview)
                    Toggle("Google Mail", isOn: $store.settings.favoritePreviews)
                    Toggle("Outlook Calendar", isOn: $store.settings.outlookCalendarPreviews)
                    Toggle("Outlook Mail", isOn: $store.settings.outlookMailPreviews)
                    Toggle("Recent pages on Linear, Notion, and Figma", isOn: $store.settings.recentPagesPreviews)
                    Toggle("Notion Calendar", isOn: $store.settings.notionCalendarPreviews)
                    Toggle("GitHub Pull Requests", isOn: $store.settings.pullRequestPreviews)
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
                // Not in Arc: Arc's "Copied Current URL" always shows.
                SettingsToggleRow("Show a toast when you copy a page’s URL",
                                  detail: "Copy URL (⇧⌘C), Copy URL as Markdown and Copy URL as Quote say so in a toast. Off, they still copy, without the toast. On, as in Arc.",
                                  isOn: $store.settings.copyURLToast)
                SettingsCardDivider()
                // Not in Arc: Arc's toasts stay 4.85 s (ToastDuration).
                SettingsPlainRow("How long toasts stay",
                                 detail: "Toasts that wait for an answer stay until you close them, and ones that ask you to press a key again stay at least 2 seconds. Swipe or drag a toast with a button up to send it away sooner. 5 seconds, as in Arc.",
                                 trailing: {
                                     Picker("How long toasts stay", selection: $store.settings.toastDuration) {
                                         ForEach(ToastDuration.allCases) { Text($0.label).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                // Discussion #1807: read through a batch of links without returning to the page that opened them.
                SettingsToggleRow("Follow sidebar order when closing tabs",
                                  detail: "When you close the current Today tab, switch to the tab below it. At the bottom of the list, switch to the one above.",
                                  isOn: $store.settings.followSidebarOrderOnClose)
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
                // Not in Arc (#1526): Arc 1.177's ⌃Tab lists every Space's recent tabs (TabSwitcherScope); this was Cra's ⌃Tab before.
                SettingsToggleRow("⌃Tab stays in the current Space",
                                  detail: "The tab switcher (⌃Tab) lists only recent tabs from the Space you’re in. ⌃⌥Tab still lists every Space’s. Off, as in Arc, ⌃Tab lists recent tabs from every Space and goes to the Space of the one you pick.",
                                  isOn: $store.settings.recentTabsInCurrentSpace)
                SettingsCardDivider()
                // Not in Arc (#1526): Arc 1.177 shows a switcher pick from another Space only as selected (TabSwitcherRing).
                SettingsToggleRow("Ring tabs the tab switcher brings from another Space",
                                  detail: "A tab you pick with ⌃Tab or ⌃⌥Tab from another Space gets a yellow-and-black ring, so you can see where you landed. It goes when you select another tab. Off, as in Arc, the tab only shows as selected.",
                                  isOn: $store.settings.tabSwitcherRingsAcrossSpaces)
                SettingsCardDivider()
                // Not in Arc (asked on X, Victor 2 and 5 Dec 2026; Favorites #1715, 15 Dec): Arc draws every tab alike
                // (UnloadedTabFade). A tick per kind, as Agents ▸ Profiles picks several.
                SettingsPlainRow("Fade tabs that aren’t loaded",
                                 detail: "A Favorite or tab whose page isn’t open, because it hasn’t loaded since you opened Cra or was freed from memory, shows its icon and name faded. It loads when you open it. Off, as in Arc, every tab looks the same.",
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
                                     .accessibilityLabel("Fade tabs that aren’t loaded")
                                 })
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
                SettingsCardDivider()
                // Not in Arc (GitHub #1560): Arc's renamed pinned tab keeps its name on every page (RenamedTabTitle).
                SettingsToggleRow("Renamed pinned tabs show the page you’re on",
                                  detail: "A pinned tab you renamed shows the title of the page it’s on once you browse away from its pinned page, and its name again when you go back. Off, as in Arc, it keeps its name wherever you browse.",
                                  isOn: $store.settings.renamedPinnedTabsShowPage)
            }

            SettingsHeader("Links").padding(.top, 20)
            SettingsCard {
                SettingsCardRow {
                    Text("Choose where links open inside Cra.").font(.system(size: 13))
                        .help(routesDetail)
                } trailing: {
                    Button("Air Traffic Control…") { showsAirTrafficControl = true }
                }
                SettingsCardDivider()
                // Not in Arc (GitHub #1103): the sites a profile let open email and other links.
                SettingsPlainRow("Websites that open links",
                                 detail: "Sites like Gmail that you let open email and other links, instead of an app on your Mac.") {
                    Button("Websites…") { showsLinkHandlers = true }
                }
                SettingsCardDivider()
                // Not in Arc (Discussion #470): sites installed with File ▸ Install Page as App….
                SettingsPlainRow("Sites installed as apps",
                                 detail: "Each has its own window and Dock icon. Open or remove them here.") {
                    Button("Apps…") { showsApps = true }
                }
                SettingsCardDivider()
                SettingsCardRow {
                    Text("Links to other sites in apps:").font(.system(size: 13))
                        .help("A link you click in an installed app to another site opens in Cra, through Air Traffic Control, or stays in the app’s window.")
                } trailing: {
                    Picker("Links to other sites in apps", selection: $store.settings.appLinks) {
                        ForEach(WebAppLinkPolicy.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }

            SettingsHeader("Videos").padding(.top, 20)
            SettingsFeatureCard {
                // Discord #ideas (9 Dec 2026), not in Arc: Arc takes the whole window full screen with the video.
                SettingsSwitchRow("Full-screen videos in their own Space",
                                  detail: "A video you make full screen gets a Space of its own, and the browser window stays where it was. Swipe with three fingers or press ⌃← or ⌃→ to go between them. Its tab says where it is. Esc, the player’s exit button or closing the tab brings the video back.",
                                  isOn: $store.settings.fullscreenVideosOwnSpace) { SettingsArt.fullscreenVideosOwnSpace }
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
        let lead = "Send links from other apps to the space you choose, by what their address contains."
        switch store.settings.linkRoutes.count {
        case 0: return lead
        case 1: return lead + " 1 route set."
        case let n: return lead + " \(n) routes set."
        }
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
                                  detail: "A new folder goes above your pinned tabs instead of below them. Off, as in Arc, it goes at the end of Pinned.",
                                  isOn: $store.settings.newFoldersAtTop) { SettingsArt.newFoldersAtTop }
                SettingsCardDivider()
                SettingsSwitchRow("New Tab button above tabs",
                                  detail: "The + New Tab row sits at the top of the tab list, where you can always reach it.",
                                  isOn: $store.settings.newTabButtonAtTop) { SettingsArt.newTabButtonAtTop }
                SettingsCardDivider()
                SettingsSwitchRow("Switch to links opened in new tabs",
                                  detail: "“Open Link in New Tab” brings the new tab to the front. Off, the page you’re reading stays in front, as in Arc. ⌘-click opens a link behind the page and ⇧⌘-click switches to it either way.",
                                  isOn: $store.settings.openLinksInForeground) { SettingsArt.switchToLinksInNewTabs }
                SettingsCardDivider()
                // Not in Arc's settings (GitHub #532), on by default: Arc puts a link's tab below its source.
                SettingsSwitchRow("Open background tabs below the current tab",
                                  detail: "A link you ⌘-click or middle-click opens below the tab you’re reading, after the tabs it opened before and the tabs those opened, instead of with your other new tabs. From a pinned tab or a favorite, the first link opens with your new tabs and the next ones line up after it until another tab opens there.",
                                  isOn: $store.settings.backgroundTabsBelowCurrent) { SettingsArt.backgroundTabsBelowCurrent }
                SettingsCardDivider()
                // Not in Arc, off by default: Dia's "⌘-clicking links creates tab groups" (LinkGroupFolder).
                SettingsSwitchRow("Group links you ⌘-click",
                                  detail: "⌘-clicking or middle-clicking a link in a Today tab puts that tab and the new one in a folder, and more links from it join the folder. From a pinned tab or a favorite, which stays where it is, the second link puts the first and itself in a folder in Today. Once only one tab is left, the folder goes away. Rename the folder to keep it.",
                                  isOn: $store.settings.groupCommandClickedLinks) { SettingsArt.groupCommandClickedLinks }
                SettingsCardDivider()
                // Not in Arc, off by default, after Dia: a link ⌥⇧-clicked in a tab of a group opens in the group,
                // where new tabs go, with no Peek (GroupLinkClick).
                SettingsSwitchRow("⌥⇧-click opens tab in group",
                                  detail: "⌥⇧-clicking a link in a tab of a group, pinned groups too, opens it as a tab in that group, behind the page, instead of a Peek. It goes at the group’s top or bottom, as “New tabs at the top” says. Outside a group, ⌥⇧-click does what ⇧-click does.",
                                  isOn: $store.settings.optionShiftClickOpensTabInGroup) { SettingsArt.optionShiftClickOpensTabInGroup }
            }
        }
    }
}
