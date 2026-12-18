import SwiftUI

// Settings ▸ Design: how Cra looks, in pages down the left (Pacct's mockups, Discord #general, 11 Dec 2026): Address
// bar, Sidebar, Pages, App icon and Command bar. Every setting has a line saying what it changes, and the ones that
// change how Cra looks a picture of it, the way Arc's Max pane draws a feature. A row that only does something while
// another setting is on shows only then, right under it and lined up with it (SettingsGate, SettingsRowLayout).

/// Design ▸ Address bar: what the address does. Where it goes is on General.
struct DesignAddressBarPage: View {
    @Environment(SidebarStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let gate = SettingsGate.State(settings: store.settings)
        SettingsCardPane {
            // Where the address bar goes is General's: its two pictures lead that tab (Victor, 11 Dec 2026).
            // So the toolbar-only rows below sit flush, not indented: their parent isn't on this page.
            SettingsFeatureCard {
                // GitHub #344, not in Arc: Arc's address opens its address panel on a click (#663).
                // It applies to the toolbar's address as well (Discord #help, 25 Nov).
                SettingsSwitchRow("Edit the address in place",
                                  detail: "Clicking the address, at the top of the sidebar or in the toolbar, lets you edit it right there instead of opening the command bar. \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") still opens the command bar.",
                                  isOn: $store.settings.editAddressInPlace) { SettingsArt.editAddressInPlace }
                // Not in Arc (Zen's and Chrome's address bar; asked on X, Victor 5 Dec 2026): Arc opens the centred bar
                // from the toolbar's address on ordinary sites (ToolbarAddressPanel). Only with the toolbar on.
                if SettingsGate.toolbarSuggestions.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Show suggestions under the toolbar’s address",
                                      detail: "Clicking the toolbar’s address or pressing \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") edits the address right where it is, with suggestions dropping down under it. Off, as in Arc, the command bar opens in the middle of the window.",
                                      isOn: $store.settings.suggestionsUnderToolbarAddress) { SettingsArt.toolbarSuggestions }
                }
                SettingsCardDivider()
                // Not in Arc (#1253), which has no Reader on the Mac: the button is off until asked for.
                SettingsSwitchRow("Show the Reader button",
                                  detail: "On a page with an article, a Reader button sits in the toolbar after the Extensions button, and in the sidebar’s address field. \(KeyBindingRegistry.shared.action("readerMode")?.primary?.display ?? "⌥⌘R") and View ▸ Show Reader open Reader either way.",
                                  isOn: $store.settings.showReaderButton) { SettingsArt.readerButton }
                // Arc's Advanced ▸ "Show full URL when Toolbar is enabled", only while the toolbar is on.
                if SettingsGate.toolbarFullURL.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Show full URL",
                                      detail: "The toolbar shows the page’s whole address, with its path, instead of only the site. As in Arc, off by default.",
                                      isOn: $store.settings.toolbarShowsFullURL) { SettingsArt.toolbarFullURL }
                }
            }
        }
    }
}

/// Design ▸ Sidebar: the sidebar itself, then its tabs, favorites, folders and player.
struct DesignSidebarPage: View {
    @Environment(SidebarStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let gate = SettingsGate.State(settings: store.settings)
        let glassEnabled = store.settings.liquidGlassSidebarControls && SidebarControlGlass.isSupported
        SettingsCardPane {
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
                // Not in Arc: optically matches emojis, SF symbols and custom space pictures across the dock and header
                // (SpaceIconSize). Off by default.
                SettingsSwitchRow("Normalize space icon sizes",
                                  detail: "Matches the visual size of emojis, symbols and custom images across the space dock and header, trimming extra padding and balancing heavy shapes.",
                                  isOn: $store.settings.normalizeSpaceIconSize) { SettingsArt.normalizeSpaceIconSize }
                SettingsCardDivider()
                // Ideas #366, not in Arc: the space's colours thin over a glass (SidebarGlass).
                SettingsSwitchRow("Translucent sidebar",
                                  detail: "The sidebar and the window around your pages turn to glass, so what’s behind the window shows through, darkened on a dark theme. The floating sidebar lets the page under it show through, and the now-playing player turns to glass with it.",
                                  isOn: $store.settings.translucentSidebar) { SettingsArt.translucentSidebar }
                SettingsCardDivider()
                // Clear is not in Arc: Tinted is the glass as it shipped, Clear is quieter (ClearGlass).
                SettingsFeatureRow("Liquid Glass sidebar controls",
                                   detail: "Use Liquid Glass behind Favorites tiles, the sidebar address bar, and the active sidebar tab. Tinted wears the Favorite’s color on its glass, the open tab included. Clear keeps the glass clear, lit only as you point at it, rings the open Favorite in its icon’s color, and leaves tabs as tabs. Requires macOS 26 or later.",
                                   picture: { SettingsArt.liquidGlassSidebarControls(activeOnly: store.settings.glassStyle == .clear) },
                                   trailing: {
                                       Picker("Liquid Glass sidebar controls",
                                              selection: Binding(get: { GlassControlsChoice(store.settings) },
                                                                 set: { store.settings = $0.applied(to: store.settings) })) {
                                           ForEach(GlassControlsChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                                       }
                                       .labelsHidden().fixedSize()
                                       .disabled(!SidebarControlGlass.isSupported)
                                   })
                if glassEnabled && store.settings.glassStyle == .tinted {
                    SettingsCardDivider()
                    SettingsSwitchRow("Glass on active items only",
                                      detail: "Show glass on the selected Favorite or tab, and on the sidebar address bar while editing it.",
                                      isOn: $store.settings.sidebarGlassActiveOnly) { SettingsArt.liquidGlassSidebarControls(activeOnly: true) }
                    if store.settings.sidebarGlassActiveOnly {
                        SettingsCardDivider()
                        SettingsSwitchRow("Monochrome tint on glass",
                                          detail: "Give the selected Favorite the same neutral fill as the selected tab and hide its colored outline.",
                                          isOn: $store.settings.sidebarGlassMonochromeTint) { SettingsArt.liquidGlassSidebarControls(activeOnly: true) }
                    }
                    SettingsCardDivider()
                    SettingsFeatureRow("Glass opacity",
                                       detail: "At 0%, sidebar controls use their usual backgrounds.",
                                       picture: { SettingsArt.glassOpacity(store.settings.sidebarGlassOpacity) },
                                       trailing: { SettingsPointsSlider("Glass opacity", value: $store.settings.sidebarGlassOpacity, range: 0...100,
                                                                        clamp: AppSettings.clampedSidebarGlassOpacity, unit: "%",
                                                                        step: AppSettings.sidebarGlassOpacityStep) })
                }
                SettingsCardDivider()
                // Not in Arc (Safari's bar): the sidebar takes the colour the toolbar takes from the page (PageTint).
                SettingsSwitchRow("Sidebar follows the page",
                                  detail: "The sidebar and the window around your pages take the color at the top of the page you’re on, like the toolbar, so the two read as one band, as in Safari. A new tab, or a page whose color isn’t known yet, keeps the space’s color.",
                                  isOn: $store.settings.sidebarFollowsPage) { SettingsArt.sidebarFollowsPage }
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
                SettingsSwitchRow("Show the hidden sidebar without waiting",
                                  detail: "With the sidebar hidden, it slides out as soon as the pointer reaches the window’s edge. Off, as in Arc, it waits a tenth of a second there, so brushing past the edge doesn’t bring it out.",
                                  isOn: $store.settings.revealHiddenSidebarAtOnce) { SettingsArt.revealHiddenSidebarAtOnce }
                SettingsCardDivider()
                // Not in Arc: Arc 1.176.0 ignores a click on the page beside the open Library (LibraryClickBeside).
                SettingsSwitchRow("Click beside the Library closes it",
                                  detail: "With the Library open, a click on the page beside it closes the Library, as its back arrow does, and you can type in the page. The click goes no further, so a link under it doesn’t open.",
                                  isOn: $store.settings.libraryClickBesideCloses) { SettingsArt.libraryClickBeside }
            }

            SettingsHeader("Tabs").padding(.top, 20)
            SettingsFeatureCard {
                // Discussions #637 and SherpaScott on Discord, not in Arc: the sidebar's rows and their titles (TabSize). Corners,
                // Ideas #1755, not in Arc, sits with them (Victor, 16 Dec): every corner Cra draws as a share of Arc's (CornerRoundness).
                SettingsFeatureRow("Tab size",
                                   detail: "Height: how tall tabs and folders are in the sidebar, from 28 to 44 pt (Arc’s is 40). Text size: how large their names are, from 11 to 16 pt (Arc’s is 14). Lower fits more before the sidebar scrolls. Corners: how round tabs, favorites, folders, the address field and the page are, from square to round; at 100% every corner is Arc’s. The window’s own corners and menus stay as macOS draws them.",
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
                                           sliderLine("Corners") {
                                               SettingsPointsSlider("Corners", value: $store.settings.cornerRoundness,
                                                                    range: CornerRoundness.percentRange, clamp: CornerRoundness.clampedPercent,
                                                                    unit: "%", step: CornerRoundness.percentStep)
                                           }
                                       }
                                   })
                SettingsCardDivider()
                // Not in Arc: the open tab lit with a hairline and a glow (SelectedTabLook).
                SettingsFeatureRow("Selected tab glow",
                                   detail: "The open tab gets a light fill, a fine edge brighter along its top and a soft glow around it. Soft keeps the glow faint. Off is Arc’s tab.",
                                   picture: { SettingsArt.tabSize(store.settings.tabSize) },
                                   trailing: {
                                       Picker("Selected tab glow", selection: $store.settings.selectedTabGlow) {
                                           ForEach(SelectedTabGlow.allCases, id: \.self) { Text($0.title).tag($0) }
                                       }
                                       .labelsHidden().fixedSize()
                                   })
                SettingsCardDivider()
                // Not in Arc (Dia has it): a card beside a resting tab (TabHoverCard).
                SettingsSwitchRow("Tab card on hover",
                                  detail: "Rest the pointer on a tab, and a card beside the sidebar shows its full name with buttons to pin it, add it to Favorites and open it in Split View, as in Dia. With Ask on Page on, a fourth asks about the page.",
                                  isOn: $store.settings.tabHoverCard) { SettingsArt.tabHoverCard }
            }

            SettingsHeader("Favorites").padding(.top, 20)
            SettingsFeatureCard {
                SettingsSwitchRow("Colorful favorite outline",
                                  detail: "The open favorite’s rim follows every color in its logo, around the tile, instead of its main color.",
                                  isOn: $store.settings.favoriteLogoOutline) { SettingsArt.favoriteLogoOutline }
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
                }
                SettingsCardDivider()
                // Discussion #1031, not in Arc: Arc keeps only the open tab of a closed folder in sight (FolderPeek.shown).
                SettingsSwitchRow("Show loaded tabs in closed folders",
                                  detail: "A closed folder or Tidy Tabs group keeps every tab whose page is loaded in sight under it, not only the tab you’re on. A tab put to sleep to free memory goes back inside. Off, as in Arc, a closed folder shows only the tab you’re on.",
                                  isOn: $store.settings.showLoadedTabsInClosedFolders) { SettingsArt.loadedTabsInClosedFolders }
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
                }
                if SettingsGate.playerArtwork.isOpen(gate) {
                    SettingsCardDivider()
                    // Discussion #761, not in Arc: the island player (NowPlayingStyle), after Yab's.
                    SettingsSwitchRow("Player with artwork",
                                      detail: "The player becomes a slim bar with the artwork, title and artist of what’s playing. Hover it for a progress bar and 15-second skips.",
                                      isOn: Binding(get: { store.settings.nowPlayingStyle == .island },
                                                    set: { store.settings.nowPlayingStyle = $0 ? .island : .arc })) { SettingsArt.nowPlayingIsland }
                }
            }
        }
    }

    /// One of Tab size's three sliders (Height, Text, Corners), named in front of it.
    private func sliderLine<Slider: View>(_ name: String, @ViewBuilder slider: () -> Slider) -> some View {
        HStack(spacing: 6) {
            // The name keeps its own width, so the slider beside it gives way, not the word ("Corner" over "s").
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
                .settingsLabelLines(name, fontSize: 11)
            slider()
        }
    }
}

/// Design ▸ Pages: the room round the pages, the toolbar over them, and how they look.
struct DesignPagesPage: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsKeptLightSites = false

    var body: some View {
        @Bindable var store = store
        let gate = SettingsGate.State(settings: store.settings)
        SettingsCardPane {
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
                }
                // Not in Arc (#404): the toolbar floats over the page (ToolbarAutoHide). Only with the toolbar on.
                if SettingsGate.toolbarAutoHide.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Hide the toolbar until you need it",
                                      detail: "The page takes the toolbar’s room. Move the pointer to the top of the page and the toolbar slides in over it.",
                                      isOn: $store.settings.autoHideToolbar) { SettingsArt.autoHideToolbar }
                    SettingsCardDivider()
                    // Not in Arc (#404): the same edge and strip, without the pause (ToolbarAutoHide.revealWait).
                    SettingsSwitchRow("Show the toolbar without waiting",
                                      detail: "With the toolbar hidden, it slides in as soon as the pointer reaches the top of the page, instead of after a short pause. Like the sidebar’s edge reveal.",
                                      isOn: $store.settings.revealToolbarAtOnce) { SettingsArt.autoHideToolbar }
                }
                SettingsCardDivider()
                // Discussion #751, not in Arc: Chromium darkens pages with no dark look of their own (DarkWebsites).
                SettingsSwitchRow("Dark websites",
                                  detail: "While websites are dark, those with only a light look are shown dark too. Sites with a dark mode of their own keep it.",
                                  isOn: $store.settings.darkenWebsites) { SettingsArt.darkWebsites }
                // #1452, asked on Discord: sites Dark websites leaves light, also the Site Control Center's Dark Website.
                if SettingsGate.sitesKeptLight.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsFeatureRow("Sites kept light", detail: keptLightDetail,
                                       picture: { SettingsArt.sitesKeptLight },
                                       trailing: { Button("Sites…") { showsKeptLightSites = true } })
                }
            }
            .sheet(isPresented: $showsKeptLightSites) {
                KeepActiveSitesView(list: \.lightWebsiteList, copy: .keptLight).environment(store)
            }

            // Arc's Advanced ▸ the third card's last two switches, beside the pages they reach.
            SettingsCard {
                SettingsTileRow("Allow websites to get your theme data", symbol: "paintpalette.fill", tile: .purple, isOn: $store.settings.shareThemeWithWebsites)
                SettingsCardDivider()
                SettingsTileRow("Enable Boosts on websites you visit", symbol: "paintbrush.fill", tile: .purple, isOn: $store.settings.boostsEnabled)
            }
            .padding(.top, 20)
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

/// Design ▸ Command bar: its colour and how much it lists. The search engine and its suggestions are in Profiles,
/// where Arc has them.
struct DesignCommandBarPage: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsQuickActions = false

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            SettingsFeatureCard {
                // GitHub #457, not in Arc: Arc's bar stays neutral, with the site in the pill and a short wash.
                SettingsSwitchRow("Fill the command bar with the site’s color",
                                  detail: "When Tab starts a search on a site, like YouTube or GitHub, the command bar takes that site’s color until you leave the search.",
                                  isOn: $store.settings.commandBarSiteColor) { SettingsArt.commandBarSiteColor }
                SettingsCardDivider()
                // GitHub #1333, not in Arc: Arc's bar lists five recent tabs and fifteen results.
                SettingsFeatureRow("Recent tabs",
                                 detail: "How many recent tabs the command bar lists before you type. Five show at once; scroll or use the arrow keys for the rest.",
                                 picture: { SettingsArt.commandBarRecentTabs },
                                 trailing: {
                                     Picker("Recent tabs", selection: $store.settings.commandBarRecentRows) {
                                         ForEach(CommandBarRowWindow.recentRowChoices, id: \.self) { Text("\($0)").tag($0) }
                                         // Discussions #1563, not in Arc: an empty ⌘T is the field alone.
                                         Divider()
                                         Text("None").tag(0)
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                SettingsFeatureRow("Results",
                                 detail: "How many results the command bar lists once you type. Five show at once; scroll or use the arrow keys for the rest.",
                                 picture: { SettingsArt.commandBarResults },
                                 trailing: {
                                     Picker("Results", selection: $store.settings.commandBarRows) {
                                         ForEach(CommandBarRowWindow.rowChoices, id: \.self) { Text("\($0)").tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                // GitHub #307, not in Arc: ⌘T finds tabs in the window's space only.
                SettingsSwitchRow("Only this space’s tabs",
                                  detail: "The command bar finds open tabs in the space you’re in, not in all your spaces.",
                                  isOn: $store.settings.commandBarCurrentSpaceOnly) { SettingsArt.commandBarCurrentSpace }
                SettingsCardDivider()
                // Discussion #1686, not in Arc: a short word typed in the command bar opens the address saved for it.
                SettingsPlainRow("Quick Actions",
                                 detail: "Short words that open an address. Type one in the command bar and press Return. They stay on this Mac.",
                                 trailing: { Button("Edit…") { showsQuickActions = true } })
            }
        }
        .sheet(isPresented: $showsQuickActions) { QuickActionsView().environment(store) }
    }
}

/// Design ▸ Pages ▸ Page edges: the margin in whole points, Edge to edge at the left end (PageEdges). The window
/// follows while it moves.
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

