import CraCEF
import SwiftUI

/// Settings ▸ Advanced: Dia's Advanced pane (Automatically update, Address Bar routing, When
/// quitting) plus Arc's Advanced switches (sound effects, theme data, window dragging, Boosts)
/// and Cra's own (page engine, import and export). Local agents moved to their own tab, Settings ▸ Agents
/// (1 Dec 2026). None of them changes how Cra looks, so each is a plain row (name, what it does, control);
/// About closes the pane.
struct AdvancedPane: View {
    let actions: SettingsActions
    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    @Environment(SidebarStore.self) private var store
    @State private var showsSiteEngines = false

    var body: some View {
        @Bindable var store = store
        @Bindable var updater = SoftwareUpdater.shared
        let newLittleWindow = KeyBindingRegistry.shared.action("newLittleWindow")?.primary?.display ?? "⌥⌘N"
        SettingsCardPane {
            // Arc's Advanced (Arc 1.172.2, GitHub #372): three cards of switches on coloured tiles, then buttons.
            // Its Shared Quotes switch isn't in Cra (the links it makes are arc.net's).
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
            SettingsCard {
                SettingsTileRow("When opening Cra, restore windows from previous session", symbol: "macwindow", tile: .green, isOn: $store.settings.restoreWindows)
                SettingsCardDivider()
                SettingsTileRow("Allow window dragging from the top of webpages", symbol: "rectangle.topthird.inset.filled", tile: .green, isOn: $store.settings.pageTopWindowDrag)
                SettingsCardDivider()
                SettingsTileRow("Show full URL when Toolbar is enabled", symbol: "ellipsis.rectangle", tile: .red, isOn: $store.settings.toolbarShowsFullURL)
            }
            .padding(.top, 9)
            SettingsCard {
                SettingsTileRow("Enable Picture in Picture when you leave a video tab", symbol: "play.square", tile: .purple, isOn: $store.settings.autoPictureInPicture)
                // GitHub #1044, not in Arc: the video follows you to another space too.
                if store.settings.autoPictureInPicture {
                    SettingsCardDivider()
                    SettingsTileRow("Also when you switch to another space", symbol: "square.stack", tile: .purple,
                                    isOn: $store.settings.autoPictureInPictureOnSpaceSwitch)
                }
                SettingsCardDivider()
                SettingsTileRow("Allow websites to get your theme data", symbol: "paintpalette.fill", tile: .purple, isOn: $store.settings.shareThemeWithWebsites)
                SettingsCardDivider()
                SettingsTileRow("Enable Boosts on websites you visit", symbol: "paintbrush.fill", tile: .purple, isOn: $store.settings.boostsEnabled)
            }
            .padding(.top, 9)
            HStack(spacing: 16) {
                Button("More Settings…") { actions.openURL("chrome://settings") }
                ResetTranslatedSitesButton(reset: actions.resetTranslatedSitePrompts)
                Spacer(minLength: 0)
                // Arc 1.176's Export Data, at the row's trailing edge (GitHub #1200).
                Button("Export Data") { SidebarExport.runDataExport(store, in: NSApp.keyWindow) }
            }
            .padding(.top, 14)

            SettingsHeader("Cra").padding(.top, 20)
            SettingsFeatureCard {
                // The switch is Arc's General ▸ "Automatically update my Arc".
                SettingsPlainRow("Updates",
                                 detail: "Cra downloads new versions in the background and installs them the next time it opens (General).",
                                 trailing: { EmptyView() }) {
                    HStack(spacing: 8) {
                        Button("Check for Updates…") { updater.checkForUpdates(nil) }
                            .disabled(!updater.isAvailable)
                        Text(updater.lastCheckSummary).foregroundStyle(.secondary)
                    }
                }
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
                SettingsCardDivider()
                SettingsToggleRow("Chrome engine for pages",
                                  detail: "Pages run on Chromium, with Chrome extensions and Chrome DevTools. Takes effect when Cra restarts.",
                                  isOn: $store.settings.chromeEngine)
                SettingsCardDivider()
                // GitHub #1203, not in Arc: Chromium or Safari's engine for any site, set in its Site Control Center.
                SettingsPlainRow("Sites with their own engine",
                                 detail: "Sites you set to Safari’s engine, or back to Chromium, from their site controls or the command bar. Safari’s engine has no Chrome extensions.",
                                 trailing: { Button("Sites…") { showsSiteEngines = true } })
                SettingsCardDivider()
                // GitHub #1068, not in Arc: the see-through window's shadow kept macOS redrawing an idle window on some Macs.
                SettingsPlainRow("Power saving mode",
                                 detail: "See-through windows go without their shadow, so macOS doesn’t keep redrawing an idle window, and a page loading in a window behind shows its loading bar still. On some Macs that saves a few watts. The window loses its outline against what’s behind it. On battery does this only while the Mac runs on its battery, and At 20% battery only once the battery is down to 20%, as Arc’s Battery Saver did.",
                                 trailing: {
                                     Picker("Power saving mode", selection: $store.settings.powerSaving) {
                                         ForEach(PowerSaving.allCases, id: \.self) { Text($0.title).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
            }

            SettingsHeader("Videos").padding(.top, 20)
            SettingsFeatureCard {
                // Discord #ideas (9 Dec 2026), not in Arc: Arc takes the whole window full screen with the video.
                SettingsSwitchRow("Full-screen videos in their own Space",
                                  detail: "A video you make full screen gets a Space of its own, and the browser window stays where it was. Swipe with three fingers or press ⌃← or ⌃→ to go between them. Its tab says where it is. Esc, the player’s exit button or closing the tab brings the video back.",
                                  isOn: $store.settings.fullscreenVideosOwnSpace) { SettingsArt.fullscreenVideosOwnSpace }
            }

            // The search engine and its suggestions are in Profiles, where Arc has them.
            SettingsHeader("Command bar").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #457, not in Arc: Arc's bar stays neutral, with the site in the pill and a short wash.
                SettingsSwitchRow("Fill the command bar with the site’s color",
                                  detail: "When Tab starts a search on a site, like YouTube or GitHub, the command bar takes that site’s color until you leave the search.",
                                  isOn: $store.settings.commandBarSiteColor) { SettingsArt.commandBarSiteColor }
                SettingsCardDivider()
                // GitHub #1333, not in Arc: Arc's bar lists five recent tabs and fifteen results.
                SettingsPlainRow("Recent tabs",
                                 detail: "How many recent tabs the command bar lists before you type. Five show at once; scroll or use the arrow keys for the rest.",
                                 trailing: {
                                     Picker("Recent tabs", selection: $store.settings.commandBarRecentRows) {
                                         ForEach(CommandBarRowWindow.recentRowChoices, id: \.self) { Text("\($0)").tag($0) }
                                         Divider()
                                         Text("None").tag(0)
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                SettingsPlainRow("Results",
                                 detail: "How many results the command bar lists once you type. Five show at once; scroll or use the arrow keys for the rest.",
                                 trailing: {
                                     Picker("Results", selection: $store.settings.commandBarRows) {
                                         ForEach(CommandBarRowWindow.rowChoices, id: \.self) { Text("\($0)").tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                 })
                SettingsCardDivider()
                // GitHub #307, not in Arc: ⌘T finds tabs in the window's space only.
                SettingsToggleRow("Only this space’s tabs",
                                  detail: "The command bar finds open tabs in the space you’re in, not in all your spaces.",
                                  isOn: $store.settings.commandBarCurrentSpaceOnly)
                    .settingsTextColumn()
            }

            SettingsHeader("Opening and quitting").padding(.top, 20)
            SettingsFeatureCard {
                // Not in Arc (X DM 7 Nov 2026): Arc opens on the tab in use last.
                SettingsToggleRow("Start on a new tab",
                                  detail: "When Cra opens, it starts on a new tab instead of the tab you used last.",
                                  isOn: $store.settings.startOnNewTab)
                SettingsCardDivider()
                // GitHub #231, not in Arc: ⌘Q puts Cra in the menu bar instead of quitting.
                SettingsToggleRow("Keep Cra in the menu bar",
                                  detail: "⌘Q closes Cra’s windows and pages but leaves it running in the menu bar, so \(newLittleWindow) opens a Little Window at once. Quit it from the menu bar.",
                                  isOn: $store.settings.keepInMenuBar)
            }

            SettingsHeader("Your data").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Import from another browser",
                                   detail: importDetail,
                                   trailing: { Button("Import…") { actions.importData() } })
                SettingsCardDivider()
                SettingsPlainRow("Export spaces and pinned tabs",
                                   detail: "Save every space’s favorites, pinned tabs and folders as a bookmarks file that Chrome, Safari, Firefox and other browsers can import.",
                                   trailing: { Button("Export…") { SidebarExport.run(store, in: NSApp.keyWindow) } })
            }

            SettingsHeader("About").padding(.top, 20)
            SettingsFeatureCard {
                HStack(spacing: 14) {
                    BrandMark(size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        // A click copies the version with its build and engine, for a bug report (GitHub #461).
                        Button(action: actions.copyVersion) {
                            Text("Cra \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
                                .font(.system(size: 14, weight: .semibold))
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
        }
        .sheet(isPresented: $showsSiteEngines) { SiteEnginesView() }
    }

    private var importDetail: String {
        let names = ImportSource.allCases.filter { !$0.kind.takesExportedFile && $0.isAvailable }.map(\.name)
        return names.isEmpty
            ? "Bring bookmarks, open tabs, passwords and sign-ins over from Safari."
            : "Bring spaces, tabs, folders, favorites, passwords, sign-ins and extensions over from \(names.joined(separator: ", ")), Safari and more."
    }
}

/// Chromium's default search engine, the one chrome://settings/searchEngines sets (Arc: Settings ▸
/// Profiles ▸ Default Search Engine, beside "Search Settings"): its built-in engines and whichever is
/// the default. The page adds, edits and removes the rest.
struct SearchEnginePicker: View {
    let store: SidebarStore
    /// The profile whose card this is (nil is Default): the pick is that profile's own, as in Arc (#1057).
    let profileID: UUID?
    @State private var engines: [ChromiumSearchEngine] = []
    @State private var selected = ""
    /// The profile's engine as it searches now, for Kagi's key button (#1284).
    @State private var current: ChromiumSearchEngine?

    var body: some View {
        HStack(spacing: 6) {
            // Not in Arc: Orion's key beside Kagi, for Kagi's private session link (#1284).
            if let current, KagiSessionLink.offers(current) {
                let token = KagiSessionLink.token(of: current)
                Button { askForKagiLink(token: token) } label: {
                    Image(systemName: token == nil ? "key" : "key.fill").font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help(token.map { "Kagi private session link \(KagiSessionLink.masked($0))" } ?? "Add a Kagi private session link…")
                .accessibilityLabel("Kagi Private Session Link")
            }
            Picker("Search engine", selection: Binding(get: { selected }, set: pick)) {
                ForEach(engines, id: \.keyword) { Text($0.name).tag($0.keyword) }
            }
            .labelsHidden()
            .fixedSize()
        }
        .onAppear(perform: reload)
        .onChange(of: profileID) { reload() }
    }

    private func reload() {
        let path = store.profilePath(profile: profileID)
        let current = SearchEngines.shared.defaultEngine(profilePath: path, legacy: store.settings.searchEngine)
        // A profile that never loaded has no list of its own yet: Default's built-in engines are the same ones.
        var list = SearchEngines.shared.keywords(profilePath: path).filter(\.isBuiltIn)
        if list.isEmpty { list = SearchEngines.shared.keywords(profilePath: nil).filter(\.isBuiltIn) }
        engines = ChromiumSearchEngine.settingsChoices(builtIn: list, current: current)
        selected = current.keyword
        self.current = current
    }

    private func pick(_ keyword: String) {
        guard let engine = engines.first(where: { $0.keyword == keyword }) else { return }
        SearchEngines.shared.setDefault(engine, profileID: profileID, store: store)
        selected = keyword
        reload()
    }

    /// The link from kagi.com ▸ Settings ▸ Account, in a field that doesn't show it, with Remove once one is set.
    private func askForKagiLink(token: String?) {
        guard let window = NSApp.keyWindow else { return }
        let alert = NSAlert()
        alert.messageText = "Kagi Private Session Link"
        alert.informativeText = "Paste the private session link from Kagi's Account settings. Searches from this profile, "
            + "its incognito spaces included, then use your Kagi account without signing in. Anyone with the link can search as you."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
        field.placeholderString = token.map { "Set (\(KagiSessionLink.masked($0)))" } ?? "https://kagi.com/search?token=…"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if token != nil { alert.addButton(withTitle: "Remove") }
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            switch response {
            case .alertFirstButtonReturn:
                guard let pasted = KagiSessionLink.token(in: field.stringValue) else {
                    let wrong = NSAlert()
                    wrong.messageText = "That isn't a Kagi session link"
                    wrong.informativeText = "Copy the private session link from kagi.com ▸ Settings ▸ Account and paste it whole."
                    wrong.beginSheetModal(for: window)
                    return
                }
                SearchEngines.shared.setKagiToken(pasted, profileID: profileID, store: store)
            case .alertThirdButtonReturn:
                SearchEngines.shared.setKagiToken(nil, profileID: profileID, store: store)
            default: return
            }
            reload()
        }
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
