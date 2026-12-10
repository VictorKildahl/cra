import SwiftUI

/// Arc's Links tab (Arc 1.172.2, GitHub #372): a picture band, a line on Little Windows and the switches that open
/// one, a rule, a line on Peek and its switches, a rule, and "Choose where links open" with Air Traffic Control…. Cra
/// puts Air Traffic Control first, under the picture band.
/// Cra adds "Peek in every tab" to the Peek card and a last card for where new tabs go and what "Open Link in New
/// Tab" does. Every switch has
/// a picture of what it does, as the Tabs section's do (Victor, 30 Nov 2026; Pictures/LinksPictures.swift).
struct LinksPane: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsAirTrafficControl = false
    @State private var showsLinkHandlers = false
    @State private var showsApps = false

    var body: some View {
        @Bindable var store = store
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LinksHero()
                VStack(alignment: .leading, spacing: 0) {
                    // Air Traffic Control first (Victor, 30 Nov 2026; Arc has it last).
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
                        .settingsTextColumn()
                    }
                    .padding(.top, 20)

                    SettingsRule().padding(.top, 24)

                    SettingsBlurb("Little Window is a smaller, simpler window. It’s perfect for quick lookups and reading funny tweets your friends send you.")
                        .padding(.top, 24)
                    // Arc's Little Window switches, each with a picture of what it does (Victor, 30 Nov 2026).
                    SettingsFeatureCard {
                        // Arc: "Open Little Arc when I press ⌥⌘N in any app" (#195).
                        SettingsSwitchRow("Open Little Window when I press \(shortcut) in any app",
                                          detail: "Wherever you are on your Mac, \(shortcut) opens a Little Window over it for a quick look.",
                                          isOn: $store.settings.littleWindowShortcutEverywhere) { SettingsArt.littleWindowShortcut }
                        SettingsCardDivider()
                        // Arc: "Open Little Arc when clicking on links with ⌥⌘ held" (#373). Off in Cra: a ⌘⌥-click opens
                        // Split View otherwise (#298).
                        SettingsSwitchRow("Open Little Window when clicking on links with ⌥⌘ held",
                                          detail: "A link you click with ⌥⌘ held opens in a Little Window. Off, a ⌥⌘-click opens the link in Split View.",
                                          isOn: $store.settings.littleWindowOnOptionCommandClick) { SettingsArt.littleWindowOptionCommandClick }
                        SettingsCardDivider()
                        SettingsSwitchRow("Links from other apps open in Little Window",
                                          detail: "A link you click in Mail, Slack or any other app opens in a Little Window instead of a new tab.",
                                          isOn: $store.settings.openExternalLinksInLittleWindow) { SettingsArt.externalLinksLittleWindow }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #435): the toolbar floats over the page (ToolbarAutoHide.littleWindowFloats).
                        SettingsSwitchRow("Hide the Little Window toolbar until you need it",
                                          detail: "The page takes the toolbar’s room. Move the pointer to the top of the window and the toolbar slides in over the page. ⌘L still edits the address.",
                                          isOn: $store.settings.autoHideLittleWindowToolbar) { SettingsArt.autoHideLittleWindowToolbar }
                        SettingsCardDivider()
                        // Arc: "Archive Little Arcs after:" 1 hour, 6 hours (default), 12 hours.
                        SettingsCardRow { Text("Archive Little Windows after:").font(.system(size: 13)) } trailing: {
                            Picker("Archive Little Windows after", selection: $store.settings.littleWindowArchiveAfter) {
                                ForEach(LittleWindowArchive.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                        .settingsTextColumn()
                    }
                    .padding(.top, 20)

                    SettingsRule().padding(.top, 24)

                    SettingsBlurb("Peek is a way to preview a link without opening a new tab. It’s perfect for quickly looking at a link from an email, news article, or tweet.")
                        .padding(.top, 24)
                    SettingsFeatureCard {
                        SettingsSwitchRow("Open a Peek window when clicking on links with Shift held",
                                          detail: "A link you click with ⇧ held opens in a Peek over the page, to read and close again.",
                                          isOn: $store.settings.peekOnShiftClick) { SettingsArt.peekOnShiftClick }
                        SettingsCardDivider()
                        SettingsSwitchRow("Open a Peek window when clicking on links to other sites",
                                          detail: "A link from a favorite or pinned tab to another site opens in a Peek, so the tab stays on its own site. This only affects Favorites and Pinned tabs.",
                                          isOn: $store.settings.peekLinksToOtherSites) { SettingsArt.peekLinksToOtherSites }
                        // Cra's addition (#12), only while the switch above is on (SettingsGate).
                        if SettingsGate.peekInEveryTab.isOpen(SettingsGate.State(settings: store.settings)) {
                            SettingsCardDivider()
                            SettingsSwitchRow("Peek at links to other sites in every tab",
                                              detail: "Today’s tabs open links to other sites in a Peek too, not only favorites and pinned tabs.",
                                              isOn: $store.settings.peekInEveryTab) { SettingsArt.peekInEveryTab }
                                .settingsChild()
                        }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #380): off by default, Expand makes a new tab as in Arc.
                        SettingsSwitchRow("⌘-click Expand opens in the tab",
                                          detail: "Hold ⌘ while you click a Peek’s Expand to open the page in the tab you were peeking from. Back takes that tab to where it was.",
                                          isOn: $store.settings.peekExpandInSourceTab) { SettingsArt.peekExpandInSourceTab }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #493): the Peek's bar floats over its page (ToolbarAutoHide.peekFloats).
                        SettingsSwitchRow("Hide the Peek toolbar until you need it",
                                          detail: "The page takes the toolbar’s room. Move the pointer to the top of the Peek and the toolbar slides in over the page. ⌘L still edits the address. With the address in the sidebar a Peek has no toolbar of its own, as in Arc, and the sidebar’s address shows the Peek; this keeps one that slides in.",
                                          isOn: $store.settings.autoHidePeekToolbar) { SettingsArt.autoHidePeekToolbar }
                    }
                    .padding(.top, 20)

                    // Not in Arc's tab: what "Open Link in New Tab" does (#276), and where new tabs go in the sidebar
                    // (from General, 10 Dec 2026, so every rule for a new tab's place is in one card).
                    SettingsHeader("New tabs").padding(.top, 20)
                    SettingsFeatureCard {
                        SettingsSwitchRow("New tabs at the top",
                                          detail: "A new tab goes above your other tabs instead of below them.",
                                          isOn: $store.settings.newTabsAtTop) { SettingsArt.newTabsAtTop }
                        SettingsCardDivider()
                        SettingsSwitchRow("New Tab button above tabs",
                                          detail: "The + New Tab row sits at the top of the tab list, where you can always reach it.",
                                          isOn: $store.settings.newTabButtonAtTop) { SettingsArt.newTabButtonAtTop }
                        SettingsCardDivider()
                        SettingsSwitchRow("Switch to links opened in new tabs",
                                          detail: "“Open Link in New Tab” brings the new tab to the front. Off, the page you’re reading stays in front, as in Arc. ⌘-click opens a link behind the page and ⇧⌘-click switches to it either way.",
                                          isOn: $store.settings.openLinksInForeground) { SettingsArt.switchToLinksInNewTabs }
                        SettingsCardDivider()
                        // Not in Arc's settings (GitHub #532), off by default: Arc puts a link's tab below its source.
                        SettingsSwitchRow("Open background tabs below the current tab",
                                          detail: "A link you ⌘-click or middle-click opens right below the tab you’re reading, in the order you open them, instead of with your other new tabs. Links from pinned tabs and favorites still open with your new tabs.",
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

                    // Not in Arc (GitHub #498, Discussion #1050): all off by default, a split holds Arc's four panes and a middle
                    // click opens a tab behind the page.
                    SettingsHeader("Split View").padding(.top, 20)
                    SettingsFeatureCard {
                        SettingsSwitchRow("Middle-click a link in a split to add a pane",
                                          detail: "In a split view, a link you click with the middle mouse button opens as a new pane beside the page. Outside a split it still opens a tab behind the page.",
                                          isOn: $store.settings.splitMiddleClickAddsPane) { SettingsArt.splitMiddleClickAddsPane }
                        SettingsCardDivider()
                        SettingsSwitchRow("More than four panes in a split",
                                          detail: "A split view holds up to \(SplitPaneLimit.more) panes instead of Arc’s four.",
                                          isOn: $store.settings.splitMorePanes) { SettingsArt.splitMorePanes }
                        SettingsCardDivider()
                        // Not in Arc (Discussion #1050), off by default: Arc's splits are one row or one column.
                        SettingsSwitchRow("Show four panes as a grid",
                                          detail: "A split of four panes shows them two by two instead of in one row. With more panes, they fill rows of three. Flip Split View Orientation fills columns instead.",
                                          isOn: $store.settings.splitGrid) { SettingsArt.splitGrid }
                        SettingsCardDivider()
                        // Not in Arc (after a split Joyce sent on X), on by default (Victor, 8 Dec 2026): Arc's splits are one
                        // row or one column, and a drop on a pane's top or bottom replaces it.
                        SettingsSwitchRow("Stack panes in a split",
                                          detail: "A tab dropped on the top or bottom edge of a pane in a split goes above or below that pane, in the same column, instead of taking its place. Flip Split View Orientation stacks them side by side in rows instead.",
                                          isOn: $store.settings.splitStacks) { SettingsArt.splitStacks }
                    }
                }
                .padding(.horizontal, SettingsMetrics.paneInset)
                .padding(.bottom, SettingsMetrics.paneBottom)
            }
        }
        .scrollIndicators(.automatic)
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

    private var shortcut: String { KeyBindingRegistry.shared.action("newLittleWindow")?.primary?.display ?? "⌥⌘N" }

    private var routesDetail: String {
        let lead = "Send links from other apps to the space you choose, by what their address contains."
        switch store.settings.linkRoutes.count {
        case 0: return lead
        case 1: return lead + " 1 route set."
        case let n: return lead + " \(n) routes set."
        }
    }
}

/// Arc's Links picture (684 × 135, a rose band with a Little Arc in it, ending in a wavy edge), drawn here with a
/// Little Window of Cra's: its address and the "Open in" button.
private struct LinksHero: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .bottom) {
            (scheme == .dark ? Color(.sRGB, red: 0.87, green: 0.49, blue: 0.52) : Color(.sRGB, red: 1, green: 0.63, blue: 0.64))
            // The Little Window: a title bar with its address pill and "Open in" button, cut off by the band's edge.
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    HStack(spacing: 5) { ForEach(0..<3) { _ in Circle().fill(Color.white.opacity(0.55)).frame(width: 6, height: 6) } }
                    Text("Work").font(.system(size: 6.5)).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.5)))
                    Spacer(minLength: 0)
                    HStack(spacing: 3) { Image(systemName: "lock.fill").font(.system(size: 5)); Text("crabrowser.app").font(.system(size: 7.5)) }
                    Spacer(minLength: 0)
                    Text("Open in Work ⌘O").font(.system(size: 6.5)).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.75)))
                }
                .padding(.horizontal, 8)
                .foregroundStyle(Color.black.opacity(0.55))
                .frame(height: 22)
                Rectangle().fill(Color.white.opacity(0.28)).frame(maxHeight: .infinity)
            }
            .frame(width: 562, height: 88)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.4)))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.bottom, -8)
        }
        .frame(height: 135)
        .clipShape(SettingsScallopedBand())
        .accessibilityHidden(true)
    }
}
