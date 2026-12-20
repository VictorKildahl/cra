import SwiftUI

/// Settings ▸ Tabs & Links ▸ Views: Arc's Links tab (Arc 1.172.2, GitHub #372) without its last card. A picture band,
/// a line on Little Windows and the switches that open one, a rule, a line on Peek and its switches, then Split View.
/// Air Traffic Control and the other link rows are on Behavior, where new tabs go on New tabs (Pacct's mockups, 11 Dec
/// 2026). Every switch has a picture of what it does (Victor, 30 Nov 2026; Pictures/LinksPictures.swift).
struct LinksPane: View {
    @Environment(SidebarStore.self) private var store

    var body: some View {
        @Bindable var store = store
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LinksHero()
                VStack(alignment: .leading, spacing: 0) {
                    SettingsBlurb("Little Window is a smaller, simpler window. It’s perfect for quick lookups and reading funny tweets your friends send you.")
                        .padding(.top, 24)
                    // Arc's Little Window switches, each with a picture of what it does (Victor, 30 Nov 2026).
                    SettingsFeatureCard {
                        // Arc: "Open Little Arc when I press ⌥⌘N in any app" (#195).
                        SettingsSwitchRow("Open Little Window when I press \(shortcut) in any app",
                                          detail: "\(shortcut) opens a Little Window from anywhere.",
                                          isOn: $store.settings.littleWindowShortcutEverywhere) { SettingsArt.littleWindowShortcut }
                        SettingsCardDivider()
                        // Arc: "Open Little Arc when clicking on links with ⌥⌘ held" (#373), on by default as Arc's (#1771).
                        // Off, a ⌘⌥-click opens Split View (#298).
                        SettingsSwitchRow("Open Little Window when clicking on links with ⌥⌘ held",
                                          detail: "⌥⌘-click opens a link in a Little Window, not Split View.",
                                          isOn: $store.settings.littleWindowOnOptionCommandClick) { SettingsArt.littleWindowOptionCommandClick }
                        SettingsCardDivider()
                        SettingsSwitchRow("Links from other apps open in Little Window",
                                          detail: "Links from other apps open in a Little Window.",
                                          isOn: $store.settings.openExternalLinksInLittleWindow) { SettingsArt.externalLinksLittleWindow }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #435): the toolbar floats over the page (ToolbarAutoHide.littleWindowFloats).
                        SettingsSwitchRow("Hide the Little Window toolbar until you need it",
                                          detail: "The toolbar slides in when the pointer reaches the top.",
                                          isOn: $store.settings.autoHideLittleWindowToolbar) { SettingsArt.autoHideLittleWindowToolbar }
                        SettingsCardDivider()
                        // Arc: "Archive Little Arcs after:" 1 hour, 6 hours (default), 12 hours.
                        // Its picture, not text among the card's pictures (Victor, 11 Dec 2026).
                        SettingsFeatureRow("Archive Little Windows after",
                                           detail: "Unused Little Windows close after this long.",
                                           picture: { SettingsArt.littleWindowArchive },
                                           trailing: {
                                               Picker("Archive Little Windows after", selection: $store.settings.littleWindowArchiveAfter) {
                                                   ForEach(LittleWindowArchive.allCases, id: \.self) { Text($0.label).tag($0) }
                                               }
                                               .labelsHidden().fixedSize()
                                           })
                        SettingsCardDivider()
                        // Not in Arc (Discussions #1806): Default keeps Little Arc's strip in every space (#549).
                        SettingsFeatureRow("Little Window color",
                                           detail: "The color of the Little Window’s bar.",
                                           picture: { SettingsArt.littleWindowColor },
                                           trailing: {
                                               Picker("Little Window color", selection: $store.settings.littleWindowColor) {
                                                   ForEach(LittleWindowColor.allCases, id: \.self) { Text($0.label).tag($0) }
                                               }
                                               .labelsHidden().fixedSize()
                                           })
                    }
                    .padding(.top, 20)

                    SettingsRule().padding(.top, 24)

                    SettingsBlurb("Peek is a way to preview a link without opening a new tab. It’s perfect for quickly looking at a link from an email, news article, or tweet.")
                        .padding(.top, 24)
                    SettingsFeatureCard {
                        SettingsSwitchRow("Open a Peek window when clicking on links with Shift held",
                                          detail: "⇧-click opens a link in a Peek over the page.",
                                          isOn: $store.settings.peekOnShiftClick) { SettingsArt.peekOnShiftClick }
                        SettingsCardDivider()
                        SettingsSwitchRow("Open a Peek window when clicking on links to other sites",
                                          detail: "Links to other sites from pinned tabs open in a Peek.",
                                          isOn: $store.settings.peekLinksToOtherSites) { SettingsArt.peekLinksToOtherSites }
                        // Cra's addition (#12), only while the switch above is on (SettingsGate).
                        if SettingsGate.peekInEveryTab.isOpen(SettingsGate.State(settings: store.settings)) {
                            SettingsCardDivider()
                            SettingsSwitchRow("Peek at links to other sites in every tab",
                                              detail: "Today’s tabs open other sites’ links in a Peek too.",
                                              isOn: $store.settings.peekInEveryTab) { SettingsArt.peekInEveryTab }
                        }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #380): off by default, Expand makes a new tab as in Arc.
                        SettingsSwitchRow("⌘-click Expand opens in the tab",
                                          detail: "⌘-click Expand to open the page in the tab you peeked from.",
                                          isOn: $store.settings.peekExpandInSourceTab) { SettingsArt.peekExpandInSourceTab }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #493): the Peek's bar floats over its page (ToolbarAutoHide.peekFloats).
                        SettingsSwitchRow("Hide the Peek toolbar until you need it",
                                          detail: "The Peek’s toolbar slides in when the pointer reaches the top.",
                                          isOn: $store.settings.autoHidePeekToolbar) { SettingsArt.autoHidePeekToolbar }
                        SettingsCardDivider()
                        // Not in today's Arc (GitHub #2062): Arc did it until January 2026; off, the Peek stays (#1976).
                        SettingsSwitchRow("Swipe back on a Peek’s first page to close it",
                                          detail: "Back on the page a Peek opened with closes the Peek.",
                                          isOn: $store.settings.peekClosesOnBack) { SettingsArt.peekClosesOnBack }
                    }
                    .padding(.top, 20)

                    // Not in Arc (GitHub #498, Discussion #1050): all off by default, a split holds Arc's four panes and a middle
                    // click opens a tab behind the page.
                    SettingsHeader("Split View").padding(.top, 20)
                    SettingsFeatureCard {
                        SettingsSwitchRow("Middle-click a link in a split to add a pane",
                                          detail: "Middle-click a link in a split to open a new pane.",
                                          isOn: $store.settings.splitMiddleClickAddsPane) { SettingsArt.splitMiddleClickAddsPane }
                        SettingsCardDivider()
                        SettingsSwitchRow("More than four panes in a split",
                                          detail: "Up to \(SplitPaneLimit.more) panes in a split, not Arc’s four.",
                                          isOn: $store.settings.splitMorePanes) { SettingsArt.splitMorePanes }
                        SettingsCardDivider()
                        // Not in Arc (Discussion #1050), off by default: Arc's splits are one row or one column.
                        SettingsSwitchRow("Show four panes as a grid",
                                          detail: "Four panes show two by two, not in one row.",
                                          isOn: $store.settings.splitGrid) { SettingsArt.splitGrid }
                        SettingsCardDivider()
                        // Not in Arc (after a split Joyce sent on X), on by default (Victor, 8 Dec 2026): Arc's splits are one
                        // row or one column, and a drop on a pane's top or bottom replaces it.
                        SettingsSwitchRow("Stack panes in a split",
                                          detail: "Drop a tab on a pane’s top or bottom edge to stack it.",
                                          isOn: $store.settings.splitStacks) { SettingsArt.splitStacks }
                    }
                }
                .padding(.horizontal, SettingsMetrics.paneInset)
                .padding(.bottom, SettingsMetrics.paneBottom)
            }
        }
        .scrollIndicators(.automatic)
    }

    private var shortcut: String { KeyBindingRegistry.shared.action("newLittleWindow")?.primary?.display ?? "⌥⌘N" }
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
