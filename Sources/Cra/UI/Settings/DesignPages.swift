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
                                  detail: L10n.tr("Click the address to edit it in place. \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") still opens the command bar."),
                                  isOn: $store.settings.editAddressInPlace) { SettingsArt.editAddressInPlace }
                // Not in Arc (Zen's and Chrome's address bar; asked on X, Victor 5 Dec 2026): Arc opens the centred bar
                // from the toolbar's address on ordinary sites (ToolbarAddressPanel). Only with the toolbar on.
                if SettingsGate.toolbarSuggestions.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Show suggestions under the toolbar’s address",
                                      detail: L10n.tr("Click the toolbar’s address or press \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") to edit it in place, with suggestions below."),
                                      isOn: $store.settings.suggestionsUnderToolbarAddress) { SettingsArt.toolbarSuggestions }
                }
                SettingsCardDivider()
                // Not in Arc (#1253), which has no Reader on the Mac: the button is off until asked for.
                SettingsSwitchRow("Show the Reader button",
                                  detail: L10n.tr("A Reader button on article pages. \(KeyBindingRegistry.shared.action("readerMode")?.primary?.display ?? "⌥⌘R") opens Reader either way."),
                                  isOn: $store.settings.showReaderButton) { SettingsArt.readerButton }
                // Arc's Advanced ▸ "Show full URL when Toolbar is enabled", only while the toolbar is on.
                if SettingsGate.toolbarFullURL.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Show full URL",
                                      detail: "The toolbar shows the whole address, not only the site.",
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
                                   detail: "When the space’s name shows above your tabs.",
                                   picture: { SettingsArt.spaceHeaderAnySpaces },
                                   trailing: {
                                       Picker(L10n.tr("Space header"), selection: Binding(get: { SpaceHeaderChoice(store.settings) },
                                                                                 set: { store.settings = $0.applied(to: store.settings) })) {
                                           ForEach(SpaceHeaderChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                                       }
                                       .labelsHidden().fixedSize()
                                   })
                SettingsCardDivider()
                // Ideas #366, not in Arc: the space's colours thin over a glass (SidebarGlass).
                SettingsSwitchRow("Translucent sidebar",
                                  detail: "The sidebar and window turn to glass.",
                                  isOn: $store.settings.translucentSidebar) { SettingsArt.translucentSidebar }
                SettingsCardDivider()
                // Clear is not in Arc: Tinted is the glass as it shipped, Clear is quieter (ClearGlass).
                SettingsFeatureRow("Liquid Glass sidebar controls",
                                   detail: "Tinted or Clear glass on Favorites, the address field and the player; Tinted also on the open tab. macOS 26+.",
                                   picture: { SettingsArt.liquidGlassSidebarControls(activeOnly: store.settings.glassStyle == .clear) },
                                   trailing: {
                                       Picker(L10n.tr("Liquid Glass sidebar controls"),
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
                                      detail: "Glass only on the selected Favorite or tab.",
                                      isOn: $store.settings.sidebarGlassActiveOnly) { SettingsArt.liquidGlassSidebarControls(activeOnly: true) }
                    if store.settings.sidebarGlassActiveOnly {
                        SettingsCardDivider()
                        SettingsSwitchRow("Monochrome tint on glass",
                                          detail: "The selected Favorite gets the tab’s neutral fill.",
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
                                  detail: "The sidebar takes the color of the page you’re on.",
                                  isOn: $store.settings.sidebarFollowsPage) { SettingsArt.sidebarFollowsPage }
                SettingsCardDivider()
                // GitHub #464, not in Arc: the window's layout in a mirror (SidebarSide).
                SettingsSwitchRow("Sidebar on the right",
                                  detail: "The sidebar and window buttons sit on the right.",
                                  isOn: Binding(get: { store.settings.sidebarSide == .right },
                                                set: { store.settings.sidebarSide = $0 ? .right : .left })) { SettingsArt.sidebarOnRight }
                SettingsCardDivider()
                // GitHub #1277, not in Arc: opt out of the line drawn by default for #1219.
                SettingsSwitchRow("Floating sidebar outline",
                                  detail: "A thin white edge on the floating sidebar in dark mode.",
                                  isOn: $store.settings.floatingSidebarOutline) { SettingsArt.floatingSidebarOutline }
                SettingsCardDivider()
                // GitHub #1229, not in Arc (Zen's): Arc's hidden sidebar waits 0.1 s at the edge (FloatingSidebarGeometry.revealWait).
                SettingsSwitchRow("Show the hidden sidebar without waiting",
                                  detail: "The hidden sidebar slides out without Arc’s short pause.",
                                  isOn: $store.settings.revealHiddenSidebarAtOnce) { SettingsArt.revealHiddenSidebarAtOnce }
                SettingsCardDivider()
                // Not in Arc: Arc 1.176.0 ignores a click on the page beside the open Library (LibraryClickBeside).
                SettingsSwitchRow("Click beside the Library closes it",
                                  detail: "Clicking the page beside the open Library closes it.",
                                  isOn: $store.settings.libraryClickBesideCloses) { SettingsArt.libraryClickBeside }
            }

            SettingsHeader("Tabs").padding(.top, 20)
            SettingsFeatureCard {
                // Discussions #637 and SherpaScott on Discord, not in Arc: the sidebar's rows and their titles (TabSize). Corners,
                // Ideas #1755, not in Arc, sits with them (Victor, 16 Dec): every corner Cra draws as a share of Arc's (CornerRoundness).
                SettingsFeatureRow("Tab size",
                                   detail: "Tab height, text size and corner roundness.",
                                   picture: { SettingsArt.tabSize(store.settings.tabSize) },
                                   trailing: {
                                       VStack(alignment: .trailing, spacing: 0) {
                                           sliderLine(L10n.tr("Height")) {
                                               SettingsPointsSlider(L10n.tr("Tab height"), value: $store.settings.tabHeight,
                                                                    range: TabSize.heightRange, clamp: TabSize.clampedHeight)
                                           }
                                           sliderLine(L10n.tr("Text")) {
                                               SettingsPointsSlider(L10n.tr("Text size"), value: $store.settings.tabTextSize,
                                                                    range: TabSize.textRange, clamp: TabSize.clampedText)
                                           }
                                           sliderLine(L10n.tr("Corners")) {
                                               SettingsPointsSlider("Corners", value: $store.settings.cornerRoundness,
                                                                    range: CornerRoundness.percentRange, clamp: CornerRoundness.clampedPercent,
                                                                    unit: "%", step: CornerRoundness.percentStep)
                                           }
                                       }
                                   })
                SettingsCardDivider()
                SettingsSwitchRow("Tab colors",
                                  detail: "Right-click a tab ▸ Tab Color tints its row.",
                                  isOn: $store.settings.tabColors) { SettingsArt.tabColors(store.settings.tabColors) }
                SettingsCardDivider()
                // Not in Arc: the open tab lit with a hairline and a glow (SelectedTabLook).
                SettingsFeatureRow("Selected tab glow",
                                   detail: "A bright edge and soft glow on the open tab.",
                                   picture: { SettingsArt.tabSize(store.settings.tabSize) },
                                   trailing: {
                                       Picker(L10n.tr("Selected tab glow"), selection: $store.settings.selectedTabGlow) {
                                           ForEach(SelectedTabGlow.allCases, id: \.self) { Text($0.title).tag($0) }
                                       }
                                       .labelsHidden().fixedSize()
                                   })
                SettingsCardDivider()
                // Not in Arc (Dia has it): a card beside a resting tab (TabHoverCard).
                SettingsSwitchRow("Tab card on hover",
                                  detail: "Hover a tab for a card with its name and quick actions.",
                                  isOn: $store.settings.tabHoverCard) { SettingsArt.tabHoverCard }
            }

            SettingsHeader("Favorites").padding(.top, 20)
            SettingsFeatureCard {
                SettingsSwitchRow("Colorful favorite outline",
                                  detail: "The open favorite’s rim takes every color in its logo.",
                                  isOn: $store.settings.favoriteLogoOutline) { SettingsArt.favoriteLogoOutline }
                SettingsCardDivider()
                // Discord #help (Abid, 8 Dec 2026), not in Arc, which stops at four (FavoritesLayout, TabSize.favoritesPerRow).
                SettingsFeatureRow("Favorites per row",
                                   detail: "How many favorites sit side by side.",
                                   picture: { SettingsArt.favoritesPerRow(store.settings.favoritesPerRow) },
                                   trailing: { SettingsPointsSlider("Favorites per row",
                                                                    value: Binding(get: { Double(store.settings.favoritesPerRow) },
                                                                                   set: { store.settings.favoritesPerRow = FavoritesLayout.clampedPerRow(Int($0.rounded())) }),
                                                                    range: Double(FavoritesLayout.perRowRange.lowerBound)...Double(FavoritesLayout.perRowRange.upperBound),
                                                                    clamp: { Double(FavoritesLayout.clampedPerRow(Int($0.rounded()))) }, unit: "") })
                SettingsCardDivider()
                // Discussions #1456, as in Zen, not in Arc: a short last row of favorites fills the width (TabSize.stretchLastFavoritesRow).
                SettingsSwitchRow("Stretch the last row of favorites",
                                  detail: "A short last row of favorites fills the width.",
                                  isOn: $store.settings.stretchLastFavoritesRow) { SettingsArt.stretchLastFavoritesRow }
                SettingsCardDivider()
                // Discussions #988 (tronic1983), not in Arc: denser favorites, pinned extensions and space dock (TabSize.narrow).
                SettingsSwitchRow("Fit more in a narrow sidebar",
                                  detail: "Smaller favorites and icons for a sidebar under 200 pt.",
                                  isOn: $store.settings.narrowSidebar) { SettingsArt.narrowSidebar }
            }

            SettingsHeader("Folders").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #971, not in Arc (Dia has it): open folders on cards (SidebarFolderCards).
                SettingsSwitchRow("Open folders on cards",
                                  detail: "An open folder sits on a colored card, as in Dia.",
                                  isOn: $store.settings.folderCards) { SettingsArt.folderCards }
                // Discord (Ady, 9 Dec 2026), on cards only: Dia's site icon on a folder, or Arc's folder (GroupIcon).
                if SettingsGate.siteIconsOnFolders.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Site icons on folders",
                                      detail: "A folder shows its first tab’s site icon.",
                                      isOn: $store.settings.siteIconsOnFolders) {
                        SettingsArt.siteIconsOnFolders(store.settings.siteIconsOnFolders)
                    }
                }
                SettingsCardDivider()
                // Discussion #1031, not in Arc: Arc keeps only the open tab of a closed folder in sight (FolderPeek.shown).
                SettingsSwitchRow("Show loaded tabs in closed folders",
                                  detail: "A closed folder keeps its loaded tabs in sight.",
                                  isOn: $store.settings.showLoadedTabsInClosedFolders) { SettingsArt.loadedTabsInClosedFolders }
                SettingsCardDivider()
                // Discussion #915, not in Arc: emoji, Replace Folder and Apple Intelligence's suggestions in a folder's
                // Change Icon… (FolderIconLook, FolderIconSuggestion).
                SettingsSwitchRow("More folder icons",
                                  detail: "Change Icon… offers emoji and suggested symbols.",
                                  isOn: $store.settings.moreFolderIcons) { SettingsArt.moreFolderIcons }
            }

            SettingsHeader("Player").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #1317, not in Arc: the now-playing player turned off (SidebarPlayerCards).
                SettingsSwitchRow("Sidebar player",
                                  detail: "Shows what other tabs are playing at the bottom of the sidebar.",
                                  isOn: $store.settings.sidebarPlayer) { SettingsArt.sidebarPlayer }
                if SettingsGate.playerTint.isOpen(gate) {
                    SettingsCardDivider()
                    // Ideas #366, not in Arc: the now-playing cards in the sidebar's colour (NowPlayingTint).
                    SettingsSwitchRow("Player in the space’s colour",
                                      detail: "The player takes your space’s colour.",
                                      isOn: Binding(get: { store.settings.nowPlayingTint == .theme },
                                                    set: { store.settings.nowPlayingTint = $0 ? .theme : .arc })) { SettingsArt.nowPlayingTint }
                }
                if SettingsGate.playerArtwork.isOpen(gate) {
                    SettingsCardDivider()
                    // Discussion #761, not in Arc: the island player (NowPlayingStyle), after Yab's.
                    SettingsSwitchRow("Player with artwork",
                                      detail: "A slim player with artwork, progress and 15-second skips.",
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
                                   detail: "The margin around pages, down to edge to edge.",
                                   picture: {
                                       if store.settings.edgeToEdgeContent { SettingsArt.edgeToEdge } else { SettingsArt.pageMargin(store.settings.pageMargin) }
                                   },
                                   trailing: { PageEdgesSlider(settings: $store.settings) })
                // Ideas #582, not in Arc: edge to edge keeps the round (CardFill.cornerRadius).
                if SettingsGate.roundedCorners.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Rounded corners",
                                      detail: "Edge-to-edge pages keep their rounded corners.",
                                      isOn: $store.settings.edgeToEdgeRoundedCorners) { SettingsArt.edgeToEdgeRounded }
                }
                // Not in Arc (#404): the toolbar floats over the page (ToolbarAutoHide). Only with the toolbar on.
                if SettingsGate.toolbarAutoHide.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsSwitchRow("Hide the toolbar until you need it",
                                      detail: "The toolbar slides in when the pointer reaches the top.",
                                      isOn: $store.settings.autoHideToolbar) { SettingsArt.autoHideToolbar }
                    if store.settings.autoHideToolbar {
                        SettingsCardDivider()
                        // Not in Arc (#404): the same edge and strip, without the pause (ToolbarAutoHide.revealWait).
                        SettingsSwitchRow("Show the toolbar without waiting",
                                          detail: "The hidden toolbar slides in without a pause.",
                                          isOn: $store.settings.revealToolbarAtOnce) { SettingsArt.autoHideToolbar }
                    }
                }
                SettingsCardDivider()
                // Discussion #751, not in Arc: Chromium darkens pages with no dark look of their own (DarkWebsites).
                SettingsSwitchRow("Dark websites",
                                  detail: "Light-only sites are drawn dark too.",
                                  isOn: $store.settings.darkenWebsites) { SettingsArt.darkWebsites }
                // #1452, asked on Discord: sites Dark websites leaves light, also the Site Control Center's Dark Website.
                if SettingsGate.sitesKeptLight.isOpen(gate) {
                    SettingsCardDivider()
                    SettingsFeatureRow("Sites kept light", detail: keptLightDetail,
                                       picture: { SettingsArt.sitesKeptLight },
                                       trailing: { Button(L10n.tr("Sites…")) { showsKeptLightSites = true } })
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
        let n = store.settings.lightWebsiteList.count
        guard n > 0 else { return L10n.tr("These sites stay light.") }
        let listed = L10n.plural("%lld sites listed.", one: "%lld site listed.", n)
        return L10n.tr("These sites stay light. \(listed)")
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
                                  detail: "Site searches, like YouTube’s, take the site’s color.",
                                  isOn: $store.settings.commandBarSiteColor) { SettingsArt.commandBarSiteColor }
                SettingsCardDivider()
                // GitHub #2478, not in Arc: its site search lists only what is typed.
                SettingsSwitchRow("Past searches in site search",
                                  detail: "List what you searched for on the site before.",
                                  isOn: $store.settings.siteSearchHistory) { SettingsArt.siteSearchHistory }
                SettingsCardDivider()
                // Discussion #2011, not in Arc (its bar is a frosted panel): macOS 26's Liquid Glass behind the bar.
                SettingsSwitchRow("Liquid Glass command bar",
                                  detail: "The command bar is drawn in Liquid Glass. macOS 26 or later.",
                                  isOn: $store.settings.liquidGlassCommandBar) { SettingsArt.liquidGlassCommandBar }
                    .disabled(!SidebarControlGlass.isSupported)
                SettingsCardDivider()
                // GitHub #1333, not in Arc: Arc's bar lists five recent tabs and fifteen results.
                SettingsFeatureRow("Recent tabs",
                                 detail: "Recent tabs listed before you type.",
                                 picture: { SettingsArt.commandBarRecentTabs },
                                 trailing: {
                                     Picker(L10n.tr("Recent tabs"), selection: $store.settings.commandBarRecentRows) {
                                         ForEach(CommandBarRowWindow.recentRowChoices, id: \.self) { Text("\($0)").tag($0) }
                                         // Discussions #1563, not in Arc: an empty ⌘T is the field alone.
                                         Divider()
                                         Text(L10n.tr("None")).tag(0)
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                SettingsFeatureRow("Results",
                                 detail: "Results listed as you type.",
                                 picture: { SettingsArt.commandBarResults },
                                 trailing: {
                                     Picker(L10n.tr("Results"), selection: $store.settings.commandBarRows) {
                                         ForEach(CommandBarRowWindow.rowChoices, id: \.self) { Text("\($0)").tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                // GitHub #307, not in Arc: ⌘T finds tabs in the window's space only.
                SettingsSwitchRow("Only this space’s tabs",
                                  detail: "Find open tabs in this space only.",
                                  isOn: $store.settings.commandBarCurrentSpaceOnly) { SettingsArt.commandBarCurrentSpace }
            }
            // Discussion #1686, not in Arc: a short word typed in the command bar opens the address saved for it. A row
            // without a picture, so a card of its own: among the pictures it read as one missing (settings-layout).
            SettingsFeatureCard {
                SettingsPlainRow("Quick Actions",
                                 detail: "Aliases that open URLs or run JavaScript from the command bar.",
                                 trailing: { Button(L10n.tr("Edit…")) { showsQuickActions = true } })
            }
            .padding(.top, 20)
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
                   in: PageEdges.range, step: 1) { Text(L10n.tr("Page edges")) }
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

