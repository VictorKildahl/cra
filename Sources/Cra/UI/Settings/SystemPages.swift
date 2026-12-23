import CraEngine
import SwiftUI

// Settings ▸ System: Cra on this Mac, in pages down the left (Pacct's mockups, Discord #general, 11 Dec 2026): About
// (the version, updates, and Cra opening and quitting), Environment (sounds and touch, the page engine, memory and
// power) and Reports (PerformancePane).

/// System ▸ About: the version, updates, and everything about Cra opening and quitting, Arc's General and Advanced rows
/// among them.
struct SystemAboutPage: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    private let system = SystemIntegration.shared
    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    var body: some View {
        @Bindable var store = store
        @Bindable var updater = SoftwareUpdater.shared
        let newLittleWindow = KeyBindingRegistry.shared.action("newLittleWindow")?.primary?.display ?? "⌥⌘N"
        SettingsCardPane {
            SettingsFeatureCard {
                HStack(spacing: 14) {
                    BrandMark(size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        // A click copies the version with its build and engine, for a bug report (GitHub #461).
                        Button(action: actions.copyVersion) {
                            Text(L10n.tr("Cra \(Self.version)")).font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("Copy the Cra version"))
                        .editorPointer(.link)
                        Text(EngineVersion.label(chromium: CraEngineRuntime.chromiumVersion()))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(AppPaths.supportDir.path).font(.system(size: 11)).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
            }
            .settingsSearchTarget("About")

            SettingsHeader("Updates").padding(.top, 20)
            SettingsFeatureCard {
                // Arc's General ▸ "Automatically update my Arc".
                SettingsToggleRow("Automatically update Cra",
                                  detail: "Download updates in the background and install them on restart.",
                                  isOn: $updater.automaticallyUpdates)
                    .disabled(!updater.isAvailable).opacity(updater.isAvailable ? 1 : 0.5)
                SettingsCardDivider()
                SettingsCardRow {
                    HStack(spacing: 8) {
                        Button(L10n.tr("Check for Updates…")) { updater.checkForUpdates(nil) }
                            .disabled(!updater.isAvailable)
                        Text(updater.lastCheckSummary).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } trailing: { EmptyView() }
                SettingsCardDivider()
                // GitHub #476, not in Arc: a version that breaks something stays on New until it's fixed.
                SettingsPlainRow("Update channel",
                                 detail: "New gets each version first. Stable gets it once it has held up.",
                                 trailing: {
                                     Picker(L10n.tr("Update channel"), selection: $updater.channel) {
                                         ForEach(UpdateChannel.allCases, id: \.self) { Text($0.title).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                     .disabled(!updater.isAvailable)
                                 }) {
                    // Sparkle never installs an older version: going back to Stable now is a download.
                    if let stable = updater.olderStable, let diskImage = stable.diskImageURL {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.tr("Stable is Cra \(stable.version). This Mac stays on Cra \(Self.version) until Stable passes it, or you can install Stable now."))
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button(L10n.tr("Download Cra \(stable.version)")) { actions.openURL(diskImage) }
                        }
                    }
                }
                .onAppear { updater.lookUpStable() }
            }

            // Cra opening and quitting, past General's default browser, login and restored windows: Arc's General (Warn
            // before quitting) and Advanced (window dragging) rows with Dia's onboarding Dock question.
            SettingsHeader("Opening and quitting").padding(.top, 20)
            SettingsFeatureCard {
                // Read only: Cra never rewrites or restarts the Dock (#1962), so the Dock's own Keep in Dock adds it.
                SettingsPlainRow("Dock",
                                 detail: system.isInDock ? L10n.tr("Cra is in the Dock.") : DockTiles.keepInDockHint,
                                 trailing: {
                    if system.isInDock {
                        Label(L10n.tr("In the Dock"), systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                })
                SettingsCardDivider()
                // Arc's Advanced ▸ "Allow window dragging from the top of webpages".
                SettingsToggleRow("Allow window dragging from the top of webpages",
                                  detail: "A drag near the top of a page moves the window, as in Arc.",
                                  isOn: $store.settings.pageTopWindowDrag)
                SettingsCardDivider()
                // GitHub #2437, not in Arc (off by default): stop dragging empty sidebar space from moving the window.
                SettingsToggleRow("Disable window dragging from empty sidebar space",
                                  detail: "The top of the sidebar and the toolbar still move the window.",
                                  isOn: $store.settings.disableSidebarEmptyWindowDrag)
                SettingsCardDivider()
                // Arc's General ▸ "Warn before quitting". Off while Keep Cra in the menu bar is on: say so rather than
                // leave a greyed switch to puzzle over.
                SettingsToggleRow("Warn before quitting",
                                  detail: store.settings.keepInMenuBar
                                      ? L10n.tr("Off while Cra stays in the menu bar, where ⌘Q leaves it.")
                                      : L10n.tr("⌘Q asks “Quit Cra?” first."),
                                  isOn: $store.settings.warnBeforeQuitting)
                    .disabled(store.settings.keepInMenuBar).opacity(store.settings.keepInMenuBar ? 0.5 : 1)
                SettingsCardDivider()
                // GitHub #231, not in Arc: ⌘Q puts Cra in the menu bar instead of quitting.
                SettingsToggleRow("Keep Cra in the menu bar",
                                  detail: L10n.tr("⌘Q keeps Cra in the menu bar, so \(newLittleWindow) opens at once."),
                                  isOn: $store.settings.keepInMenuBar)
            }

            // Arc's Advanced buttons.
            HStack(spacing: 16) {
                Button(L10n.tr("More Settings…")) { actions.openURL("chrome://settings") }
                ResetTranslatedSitesButton(reset: actions.resetTranslatedSitePrompts)
                Spacer(minLength: 0)
            }
            .padding(.top, 14)
        }
        .onAppear { system.refreshSoon() }
    }
}

/// System ▸ Environment: sounds and touch, the page engine, memory and power.
struct SystemEnvironmentPage: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsSiteEngines = false
    @State private var showsKeepActiveSites = false

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            // Arc's Advanced, its first card.
            SettingsCard {
                SettingsTileRow("Play Cra sound effects", symbol: "speaker.wave.2.fill", tile: .blue, isOn: $store.settings.soundEffects)
                SettingsCardDivider()
                // #2347: the launch shimmer is a light band over the whole window; a switch for people sensitive to it,
                // separate from Reduce Motion so the other animations stay.
                SettingsTileRow("Show launch animation", symbol: "sparkles", tile: .blue, isOn: $store.settings.showLaunchAnimation)
                SettingsCardDivider()
                SettingsTileRow("Haptic feedback when reordering tabs", symbol: "hand.tap.fill", tile: .blue, isOn: $store.settings.hapticFeedbackOnReorder)
                SettingsCardDivider()
                // GitHub #1392, not in Arc: the ticks of a sideways swipe between spaces, and of the new-space ring.
                SettingsTileRow("Haptic feedback when switching spaces", symbol: "hand.tap.fill", tile: .blue, isOn: $store.settings.hapticFeedbackOnSpaceSwipe)
                SettingsCardDivider()
                // GitHub #1003, not in Arc: off, a sideways swipe or wheel over the sidebar (a Magic Mouse's drift) switches nothing.
                SettingsTileRow("Swipe between spaces in the sidebar", symbol: "hand.draw.fill", tile: .blue, isOn: $store.settings.swipeBetweenSpaces)
            }

            // The page engines past General's Engine menu.
            SettingsHeader("Web engine").padding(.top, 20)
            SettingsFeatureCard {
                // `chromeEngine`: Chrome-style page windows rather than embedded views. Its old name, "Chrome engine for
                // pages", read as the Engine menu above; no usage report had it off (10 Dec 2026).
                SettingsToggleRow("Chrome extensions and DevTools",
                                  detail: "Chrome extensions and DevTools in Chromium pages. Needs a restart.",
                                  isOn: $store.settings.chromeEngine)
                SettingsCardDivider()
                // GitHub #1203, not in Arc: Chromium or Safari's engine for any site, set in its Site Control Center.
                SettingsPlainRow("Sites with their own engine",
                                 detail: "Sites you moved to Safari’s engine or back.",
                                 trailing: { Button(L10n.tr("Sites…")) { showsSiteEngines = true } })
            }

            SettingsHeader("Memory").padding(.top, 20)
            SettingsFeatureCard {
                // Tab sleeping (GitHub #153): Arc's 4 hours and nothing more unless you ask.
                SettingsToggleRow("Free memory from unused tabs",
                                  detail: "Unused tabs are freed from memory and reload when opened.",
                                  isOn: $store.settings.tabSleepTimerEnabled) {
                    SettingsInlinePicker(label: "After", selection: $store.settings.tabSleepAfter, enabled: store.settings.tabSleepTimerEnabled) {
                        ForEach(TabSleepThreshold.allCases) { Text($0.label).tag($0) }
                    }
                }
                SettingsCardDivider()
                SettingsToggleRow("Free memory when the Mac runs short",
                                  detail: "When memory runs short, the longest-hidden tabs are freed.",
                                  isOn: $store.settings.tabSleepForMemory) {
                    SettingsInlinePicker(label: "When", selection: $store.settings.tabSleepMemoryLevel, enabled: store.settings.tabSleepForMemory) {
                        ForEach(TabSleepMemoryLevel.allCases) { Text(L10n.lookup($0.label)).tag($0) }
                    }
                }
                SettingsCardDivider()
                // #458: Arc's (and Chrome's) list at arc://settings/performance.
                SettingsPlainRow("Always keep these sites active", detail: keepActiveDetail) {
                    Button(L10n.tr("Sites…")) { showsKeepActiveSites = true }
                }
            }
            SettingsFootnote(tabSleepNote)

            SettingsHeader("Power").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #1068, not in Arc: the see-through window's shadow kept macOS redrawing an idle window on some Macs.
                SettingsPlainRow("Power saving mode",
                                 detail: "Windows drop their shadow to save power, like Arc’s Battery Saver.",
                                 trailing: {
                                     Picker(L10n.tr("Power saving mode"), selection: $store.settings.powerSaving) {
                                         ForEach(PowerSaving.allCases, id: \.self) { Text($0.title).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
            }
        }
        .sheet(isPresented: $showsSiteEngines) { SiteEnginesView() }
        .sheet(isPresented: $showsKeepActiveSites) { KeepActiveSitesView().environment(store) }
    }

    private var keepActiveDetail: String {
        let n = store.settings.keepActiveSites.count
        guard n > 0 else { return L10n.tr("These sites never go to sleep.") }
        let listed = L10n.plural("%lld sites listed.", one: "%lld site listed.", n)
        return L10n.tr("These sites never go to sleep. \(listed)")
    }

    /// Says which tabs stay in memory, before the user finds out.
    private var tabSleepNote: String {
        let s = store.settings
        let recent = s.tabSleepTimerEnabled && TabSleepPolicy.timer(s.tabSleepAfter).keepsRecentTabs
        // #458: Chrome's urgent discarding takes kept sites after every other tab; say so where it applies.
        let kept = !s.keepActiveSites.isEmpty && s.tabSleepForMemory
        // One whole note for each case, so a translation reads as one text (#2389).
        switch (recent, s.tabSleepForMemory, kept) {
        case (true, true, true):
            return L10n.tr("Tabs playing sound, recording or holding text you typed stay in memory. So do the 10 tabs you used last, unless the Mac is short of memory. Sites you keep active are the last to go when the Mac is short of memory.")
        case (true, true, false):
            return L10n.tr("Tabs playing sound, recording or holding text you typed stay in memory. So do the 10 tabs you used last, unless the Mac is short of memory.")
        case (true, false, _):
            return L10n.tr("Tabs playing sound, recording or holding text you typed stay in memory. So do the 10 tabs you used last.")
        case (false, _, true):
            return L10n.tr("Tabs playing sound, recording or holding text you typed stay in memory. Sites you keep active are the last to go when the Mac is short of memory.")
        case (false, _, false):
            return L10n.tr("Tabs playing sound, recording or holding text you typed stay in memory.")
        }
    }
}

/// Arc's "Reset Translated-site Prompts", which says nothing when it is done: the label turns to "Done"
/// for two seconds instead.
private struct ResetTranslatedSitesButton: View {
    let reset: () -> Void
    @State private var done = false

    var body: some View {
        Button(done ? L10n.tr("Done") : L10n.tr("Reset Translated-site Prompts")) {
            reset()
            done = true
            Task { try? await Task.sleep(for: .seconds(2)); done = false }
        }
        .disabled(done)
    }
}
