import SwiftUI

/// Settings ▸ General, after Arc's rows and System: the settings people change (Victor, 10 Dec 2026). Usage reports
/// from 0.1.69 picked them: each is changed on about a tenth of Macs or more, or holds a row that is. The rest went to
/// Advanced, under the same section names (AdvancedLayoutSections), and where new tabs go to Links. A row that only
/// does something while another setting is on shows only then, set in under it (SettingsGate).
///
/// Every setting has a line saying what it changes, and the ones that change how Cra looks a picture of it, the way
/// Arc's Max pane draws a feature. The address bar picks between onboarding's two layout pictures.
struct TabsPane: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsKeepActiveSites = false

    var body: some View {
        @Bindable var store = store
        let gate = SettingsGate.State(settings: store.settings)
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
                // Arc's Advanced ▸ "Show full URL when Toolbar is enabled", here beside the toolbar it changes and only
                // while the toolbar is on (changed on about a fifth of Macs).
                if SettingsGate.toolbarFullURL.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsToggleRow("Show full URL",
                                      detail: "The toolbar shows the page’s whole address, with its path, instead of only the site. As in Arc, off by default.",
                                      isOn: $store.settings.toolbarShowsFullURL)
                }
            }
            .padding(.top, 12)

            SettingsHeader("Sidebar").padding(.top, 20)
            SettingsFeatureCard {
                // Discussions #637 and SherpaScott on Discord, not in Arc: the sidebar's rows and their titles (TabSize).
                SettingsFeatureRow("Tab size",
                                   detail: "Height: how tall tabs and folders are in the sidebar, from 28 to 44 pt (Arc’s is 40). Text size: how large their names are, from 11 to 16 pt (Arc’s is 14). Lower fits more before the sidebar scrolls.",
                                   picture: { SettingsArt.tabSize(store.settings.tabSize) },
                                   trailing: {
                                       VStack(alignment: .trailing, spacing: 6) {
                                           sliderLine("Height") {
                                               SettingsPointsSlider("Tab height", value: $store.settings.tabHeight,
                                                                    range: TabSize.heightRange, clamp: TabSize.clampedHeight)
                                           }
                                           sliderLine("Text") {
                                               SettingsPointsSlider("Text size", value: $store.settings.tabTextSize,
                                                                    range: TabSize.textRange, clamp: TabSize.clampedText)
                                           }
                                       }
                                   })
                SettingsCardDivider()
                // Discussions #988 (tronic1983), not in Arc: denser favorites, pinned extensions and space dock (TabSize.narrow).
                SettingsSwitchRow("Fit more in a narrow sidebar",
                                  detail: "Favorites stay four to a row as small squares, pinned extensions sit closer together, and the spaces at the bottom of the sidebar show their icons, smaller, instead of turning into dots. Made for a sidebar under 200 pt wide.",
                                  isOn: $store.settings.narrowSidebar) { SettingsArt.narrowSidebar }
                SettingsCardDivider()
                // Ideas #366, not in Arc: the space's colours thin over a glass (SidebarGlass).
                SettingsSwitchRow("Translucent sidebar",
                                  detail: "The sidebar and the window around your pages turn to glass, so what’s behind the window shows through, darkened on a dark theme. The floating sidebar lets the page under it show through, and the now-playing player turns to glass with it.",
                                  isOn: $store.settings.translucentSidebar) { SettingsArt.translucentSidebar }
            }

            SettingsHeader("Favorites").padding(.top, 20)
            SettingsFeatureCard {
                SettingsSwitchRow("Colorful favorite outline",
                                  detail: "The open favorite’s rim follows every color in its logo, around the tile, instead of its main color.",
                                  isOn: $store.settings.favoriteLogoOutline) { SettingsArt.favoriteLogoOutline }
                SettingsCardDivider()
                // #154: Arc's favorites, one set per profile.
                SettingsToggleRow("Share Favorites across Spaces",
                                  detail: "Spaces on the same profile show the same Favorites, as in Arc. Turning it on combines their Favorites; turning it off gives each Space its own copy.",
                                  isOn: Binding(get: { store.settings.sharedFavorites }, set: { store.setFavoritesShared($0) }))
                    .settingsTextColumn()
            }

            SettingsHeader("Folders").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #971, not in Arc (Dia has it): open folders on cards (SidebarFolderCards).
                SettingsSwitchRow("Open folders on cards",
                                  detail: "An open folder and its tabs sit on a rounded card, as in Dia, so you can see where the folder ends. A folder open inside it gets a card of its own. A Tidy Tabs group sits on a card too, and opens and closes as a folder does. A folder or group takes one of eight colors, or a color of its own, from the top of its menu.",
                                  isOn: $store.settings.folderCards) { SettingsArt.folderCards }
                // Discord (Ady, 9 Dec 2026), on cards only: Dia's site icon on a folder, or Arc's folder (GroupIcon).
                if SettingsGate.siteIconsOnFolders.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Site icons on folders",
                                      detail: "A folder shows the site icon of its first tab, as in Dia. Off, every folder keeps Arc’s folder icon. An icon you pick for a folder in Change Icon… shows either way.",
                                      isOn: $store.settings.siteIconsOnFolders) {
                        SettingsArt.siteIconsOnFolders(store.settings.siteIconsOnFolders)
                    }
                    .settingsChild()
                }
                SettingsCardDivider()
                // Discussion #915, not in Arc: emoji, Replace Folder and Apple Intelligence's suggestions in a folder's
                // Change Icon… (FolderIconLook, FolderIconSuggestion).
                SettingsSwitchRow("More folder icons",
                                  detail: "A folder’s Change Icon… offers emoji too, and its icon can take the folder’s place instead of sitting inside it. With Apple Intelligence on, it suggests symbols that fit the folder’s name and tabs.",
                                  isOn: $store.settings.moreFolderIcons) { SettingsArt.moreFolderIcons }
            }

            SettingsHeader("Player").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #1317, not in Arc: the now-playing player turned off (SidebarPlayerCards).
                SettingsSwitchRow("Sidebar player",
                                  detail: "Show the now-playing player at the bottom of the sidebar for tabs playing sound or video that you aren’t looking at. Off, it never shows, and sound, video and Picture in Picture play on as before.",
                                  isOn: $store.settings.sidebarPlayer) { SettingsArt.sidebarPlayer }
                if SettingsGate.playerTint.isOpen(gate) {
                    SettingsCardDivider()
                    // Ideas #366, not in Arc: the now-playing cards in the sidebar's colour (NowPlayingTint).
                    SettingsSwitchRow("Player in the space’s colour",
                                      detail: "The player takes your space’s colour, like a selected tab, instead of Arc’s white or black. With a translucent sidebar it is glass either way.",
                                      isOn: Binding(get: { store.settings.nowPlayingTint == .theme },
                                                    set: { store.settings.nowPlayingTint = $0 ? .theme : .arc })) { SettingsArt.nowPlayingTint }
                        .settingsChild()
                }
                if SettingsGate.playerArtwork.isOpen(gate) {
                    SettingsCardDivider()
                    // Discussion #761, not in Arc: the island player (NowPlayingStyle), after Yab's.
                    SettingsSwitchRow("Player with artwork",
                                      detail: "The player becomes a slim bar with the artwork, title and artist of what’s playing. Hover it for a progress bar and 15-second skips.",
                                      isOn: Binding(get: { store.settings.nowPlayingStyle == .island },
                                                    set: { store.settings.nowPlayingStyle = $0 ? .island : .arc })) { SettingsArt.nowPlayingIsland }
                        .settingsChild()
                }
            }

            SettingsHeader("Pages").padding(.top, 20)
            SettingsFeatureCard {
                // Ideas #366 and #24, not in Arc: the room round the pages (PageMargin), Edge to edge at its zero (PageEdges).
                SettingsFeatureRow("Page edges",
                                   detail: "How much margin is left around your pages, from Arc’s 10 pt down to 1 pt. All the way left is Edge to edge: pages fill the window, with no margin, shadow or rounded corners.",
                                   picture: {
                                       if store.settings.edgeToEdgeContent { SettingsArt.edgeToEdge } else { SettingsArt.pageMargin(store.settings.pageMargin) }
                                   },
                                   trailing: { PageEdgesSlider(settings: $store.settings) })
                // Ideas #582, not in Arc: edge to edge keeps the round (CardFill.cornerRadius).
                if SettingsGate.roundedCorners.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Rounded corners",
                                      detail: "Edge to edge, pages keep rounded corners, still with no margin or shadow around them. In a split every page is rounded.",
                                      isOn: $store.settings.edgeToEdgeRoundedCorners) { SettingsArt.edgeToEdgeRounded }
                        .settingsChild()
                }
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
                // Not in Arc (asked on X, Victor 2 and 5 Dec 2026): Arc draws every tab alike (UnloadedTabFade).
                SettingsPlainRow("Fade tabs that aren’t loaded",
                                 detail: "A tab whose page isn’t open, because it hasn’t loaded since you opened Cra or was freed from memory, shows its icon and name faded. It loads when you open it. Off, as in Arc, every tab looks the same.",
                                 trailing: {
                                     Picker("Fade tabs that aren’t loaded",
                                            selection: Binding(get: { UnloadedTabFadeChoice(store.settings) },
                                                               set: { store.settings = $0.applied(to: store.settings) })) {
                                         ForEach(UnloadedTabFadeChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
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

    /// One of Tab size's two sliders, named in front of it.
    private func sliderLine<Slider: View>(_ name: String, @ViewBuilder slider: () -> Slider) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
            slider()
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

/// Settings ▸ General ▸ Pages ▸ Page edges: the margin in whole points, Edge to edge at the left end (PageEdges).
/// The window follows while it moves.
private struct PageEdgesSlider: View {
    @Binding var settings: AppSettings

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { PageEdges.value(settings) }, set: { settings = PageEdges.applied($0, to: settings) }),
                   in: PageEdges.range, step: 1) { Text("Page edges") }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 120)
            Text(PageEdges.label(settings))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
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
