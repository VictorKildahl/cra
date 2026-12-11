import CraCEF
import SwiftUI

// Settings ▸ System: Cra on this Mac, in pages down the left (Pacct's mockups, Discord #general, 11 Dec 2026): About
// (the version, updates, and Cra opening and quitting), Environment (sounds and touch, the page engine, memory and
// power) and Reports (PerformancePane).

/// System ▸ About: the version, updates, and everything about Cra opening and quitting, Arc's General and Advanced rows
/// among them.
struct SystemAboutPage: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    @State private var error: String?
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
                            Text("Cra \(Self.version)").font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help("Copy the Cra version")
                        .editorPointer(.link)
                        Text(EngineVersion.label(chromium: CraCEFRuntime.chromiumVersion(), cef: CraCEFRuntime.cefVersion()))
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
                                  detail: "Cra downloads new versions in the background and installs them the next time it opens.",
                                  isOn: $updater.automaticallyUpdates)
                    .disabled(!updater.isAvailable).opacity(updater.isAvailable ? 1 : 0.5)
                SettingsCardDivider()
                SettingsCardRow {
                    HStack(spacing: 8) {
                        Button("Check for Updates…") { updater.checkForUpdates(nil) }
                            .disabled(!updater.isAvailable)
                        Text(updater.lastCheckSummary).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } trailing: { EmptyView() }
                SettingsCardDivider()
                // GitHub #476, not in Arc: a version that breaks something stays on New until it's fixed.
                SettingsPlainRow("Update channel",
                                 detail: "New gets each version of Cra the day it comes out. Stable gets a version once it has held up on New.",
                                 trailing: {
                                     Picker("Update channel", selection: $updater.channel) {
                                         ForEach(UpdateChannel.allCases, id: \.self) { Text($0.title).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                     .disabled(!updater.isAvailable)
                                 }) {
                    // Sparkle never installs an older version: going back to Stable now is a download.
                    if let stable = updater.olderStable, let diskImage = stable.diskImageURL {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Stable is Cra \(stable.version). This Mac stays on Cra \(Self.version) until Stable passes it, or you can install Stable now.")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button("Download Cra \(stable.version)") { actions.openURL(diskImage) }
                        }
                    }
                }
                .onAppear { updater.lookUpStable() }
            }

            // Everything about Cra opening and quitting, together: Arc's General (Warn before quitting) and Advanced
            // (restore windows, window dragging) rows with what Dia asks in onboarding (default browser, Dock, login).
            SettingsHeader("Startup").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Default browser",
                                 detail: system.isDefaultBrowser
                                     ? "Links you click in other apps open in Cra."
                                     : "Links you click in other apps open in \(system.defaultBrowserName ?? "another browser"). Cra works best as your default browser.",
                                 trailing: {
                    if system.isDefaultBrowser {
                        Label("Default", systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    } else {
                        Button(system.isPromptingDefault ? "Confirm in the Dialog…" : "Make Default") {
                            Task { await system.makeDefaultBrowser() }
                        }
                        .disabled(system.isPromptingDefault)
                    }
                })
                SettingsCardDivider()
                SettingsPlainRow("Dock",
                                 detail: system.isInDock ? "Cra is in the Dock." : "Keep Cra in the Dock to open it with one click.",
                                 trailing: {
                    if system.isInDock {
                        Label("In the Dock", systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    } else {
                        Button("Add to Dock") { if !system.addToDock() { error = "Cra could not be added to the Dock." } }
                    }
                })
                SettingsCardDivider()
                SettingsToggleRow("Open Cra at login",
                                  detail: "Cra opens by itself when you log in to your Mac.",
                                  isOn: Binding(get: { system.launchesAtLogin }, set: { error = system.setLaunchAtLogin($0) }))
                SettingsCardDivider()
                // Arc's Advanced ▸ "When opening Arc, restore windows from previous session".
                SettingsToggleRow("Restore windows from the last session",
                                  detail: "When Cra opens, every window you had open when you quit comes back. Off, only the window you used last opens.",
                                  isOn: $store.settings.restoreWindows)
                SettingsCardDivider()
                // Not in Arc (X DM 7 Nov 2026): Arc opens on the tab in use last.
                SettingsToggleRow("Start on a new tab",
                                  detail: "When Cra opens, it starts on a new tab instead of the tab you used last.",
                                  isOn: $store.settings.startOnNewTab)
                SettingsCardDivider()
                // Arc's Advanced ▸ "Allow window dragging from the top of webpages".
                SettingsToggleRow("Allow window dragging from the top of webpages",
                                  detail: "A drag near the top of a page moves the window, as in Arc.",
                                  isOn: $store.settings.pageTopWindowDrag)
                SettingsCardDivider()
                // Arc's General ▸ "Warn before quitting". Off while Keep Cra in the menu bar is on: say so rather than
                // leave a greyed switch to puzzle over.
                SettingsToggleRow("Warn before quitting",
                                  detail: store.settings.keepInMenuBar
                                      ? "Off while Cra stays in the menu bar, where ⌘Q leaves it."
                                      : "⌘Q asks “Quit Cra?” first.",
                                  isOn: $store.settings.warnBeforeQuitting)
                    .disabled(store.settings.keepInMenuBar).opacity(store.settings.keepInMenuBar ? 0.5 : 1)
                SettingsCardDivider()
                // GitHub #231, not in Arc: ⌘Q puts Cra in the menu bar instead of quitting.
                SettingsToggleRow("Keep Cra in the menu bar",
                                  detail: "⌘Q closes Cra’s windows and pages but leaves it running in the menu bar, so \(newLittleWindow) opens a Little Window at once. Quit it from the menu bar.",
                                  isOn: $store.settings.keepInMenuBar)
            }
            if let error { SettingsFootnote(error).foregroundStyle(.red) }

            // Arc's Advanced buttons.
            HStack(spacing: 16) {
                Button("More Settings…") { actions.openURL("chrome://settings") }
                ResetTranslatedSitesButton(reset: actions.resetTranslatedSitePrompts)
                Spacer(minLength: 0)
            }
            .padding(.top, 14)
        }
        .onAppear { system.refresh() }
    }
}

/// System ▸ Environment: sounds and touch, the page engine, memory and power.
struct SystemEnvironmentPage: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsSiteEngines = false
    @State private var showsKeepActiveSites = false
    @State private var webEngine = PageEngines.defaultEngine

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            // Arc's Advanced, its first card.
            SettingsCard {
                SettingsTileRow("Play Cra sound effects", symbol: "speaker.wave.2.fill", tile: .blue, isOn: $store.settings.soundEffects)
                SettingsCardDivider()
                SettingsTileRow("Haptic feedback when reordering tabs", symbol: "hand.tap.fill", tile: .blue, isOn: $store.settings.hapticFeedbackOnReorder)
                SettingsCardDivider()
                // GitHub #1392, not in Arc: the ticks of a sideways swipe between spaces, and of the new-space ring.
                SettingsTileRow("Haptic feedback when switching spaces", symbol: "hand.tap.fill", tile: .blue, isOn: $store.settings.hapticFeedbackOnSpaceSwipe)
                SettingsCardDivider()
                // GitHub #1003, not in Arc: off, a sideways swipe or wheel over the sidebar (a Magic Mouse's drift) switches nothing.
                SettingsTileRow("Swipe between spaces in the sidebar", symbol: "hand.draw.fill", tile: .blue, isOn: $store.settings.swipeBetweenSpaces)
            }

            // The page engines in one place.
            SettingsHeader("Web engine").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Engine", detail: webEngine == .chromium
                                     ? "Pages open in Chromium. Streaming sites like Netflix and Spotify open in WebKit to play protected video."
                                     : "Pages open in WebKit, Safari’s engine. Extensions don’t run there.",
                                 trailing: {
                    WebEngineMenu(engine: Binding(get: { webEngine }, set: { webEngine = $0; PageEngines.setDefaultEngine($0) }))
                        .fixedSize()
                })
                SettingsCardDivider()
                // `chromeEngine`: Chrome-style page windows rather than embedded views. Its old name, "Chrome engine for
                // pages", read as the Engine menu above; no usage report had it off (10 Dec 2026).
                SettingsToggleRow("Chrome extensions and DevTools",
                                  detail: "Pages in Chromium can run Chrome extensions and dock Chrome’s DevTools. Off, pages run without them. Takes effect when Cra restarts.",
                                  isOn: $store.settings.chromeEngine)
                SettingsCardDivider()
                // GitHub #1203, not in Arc: Chromium or Safari's engine for any site, set in its Site Control Center.
                SettingsPlainRow("Sites with their own engine",
                                 detail: "Sites you set to Safari’s engine, or back to Chromium, from their site controls or the command bar. Safari’s engine has no Chrome extensions.",
                                 trailing: { Button("Sites…") { showsSiteEngines = true } })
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

            SettingsHeader("Power").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #1068, not in Arc: the see-through window's shadow kept macOS redrawing an idle window on some Macs.
                SettingsPlainRow("Power saving mode",
                                 detail: "See-through windows go without their shadow, so macOS doesn’t keep redrawing an idle window, and a page loading in a window behind shows its loading bar still. On some Macs that saves a few watts. The window loses its outline against what’s behind it. On battery does this only while the Mac runs on its battery.",
                                 trailing: {
                                     Picker("Power saving mode", selection: $store.settings.powerSaving) {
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

/// Arc's "Reset Translated-site Prompts", which says nothing when it is done: the label turns to "Done"
/// for two seconds instead.
private struct ResetTranslatedSitesButton: View {
    let reset: () -> Void
    @State private var done = false

    var body: some View {
        Button(done ? "Done" : "Reset Translated-site Prompts") {
            reset()
            done = true
            Task { try? await Task.sleep(for: .seconds(2)); done = false }
        }
        .disabled(done)
    }
}
