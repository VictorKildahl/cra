import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Installed unpacked extensions in Dia's card idiom, with the add/manage buttons under the
/// card the way Dia places "Advanced Settings" under its Privacy card, then the Live Folder plugins.
struct ExtensionsPane: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    // The app's one store: a share made here reaches the toolbar and Chrome at once (discussion #595).
    @State private var extensions = ExtensionStore.shared
    @State private var error: String?

    /// The extension "Share across Profiles…" is open for, and the profile it was set up in.
    @State private var sharing: (entry: ExtensionStore.Entry, home: String)?

    var body: some View {
        SettingsCardPane {
            if extensions.entries.isEmpty {
                SettingsHeader("Installed extensions")
                SettingsCard {
                    SettingsCardRow {
                        Text(L10n.tr("No extensions installed. Add one from the Chrome Web Store, a signed .crx file, or an unpacked extension folder (the kind Chrome’s “Load unpacked” takes)."))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: { EmptyView() }
                }
            }
            // Shared across Profiles, then each profile's own, then Cra's own copies (discussion #595's follow-up). Each
            // title after the first has 20 pt above it, the gap that Side panels and Live folder plugins get further down
            // the pane; the first has the pane's.
            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                SettingsHeader(section.title)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Self.titleFrames[index] = $0 }
                    .onDisappear { Self.titleFrames[index] = nil }
                    .padding(.top, index == 0 ? 0 : 20)
                SettingsCard {
                    ForEach(Array(section.rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { SettingsCardDivider() }
                        if let e = extensions.entries.first(where: { $0.extensionID == row.id }) {
                            extensionRow(e, section: section.kind, profile: row.profile)
                        }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Self.cardFrames[index] = $0 }
                .onDisappear { Self.cardFrames[index] = nil }
            }
            // Three buttons don't fit one row at the window's width: the ways to add one, then Chrome's page.
            VStack(alignment: .leading, spacing: 7.5) {
                HStack {
                    Button(L10n.tr("Add Unpacked Extension…")) { addExtension() }
                    // A signed package through Chrome's own installer, which checks it and keeps its updates (#1065).
                    Button(L10n.tr("Install from .crx File…")) { installCrx() }
                        .disabled(!store.settings.chromeEngine)
                    Spacer()
                }
                Button(L10n.tr("Open Chrome’s Extension Manager")) { actions.openURL("chrome://extensions") }
                    .disabled(!store.settings.chromeEngine)
            }
            .padding(.top, 7.5)
            if let error { SettingsFootnote(error).foregroundStyle(.red) }
            SettingsFootnote(store.settings.chromeEngine
                             ? (extensions.needsRestart ? L10n.tr("Restart Cra to apply the change.") : L10n.tr("Extensions load when Cra starts."))
                             : L10n.tr("Extensions need System ▸ Environment ▸ Chrome extensions and DevTools."))
            popups
            sidePanels
            // Live Folder plugins have no Arc tab either: they sit under the extensions.
            PluginsPane().settingsNested().padding(.top, 20)
        }
        .onAppear { extensions.reload() }
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
            if let sharing {
                ShareAcrossProfilesSheet(entry: sharing.entry, home: sharing.home, profiles: profiles) { picked in
                    self.sharing = nil
                    if let picked { confirmShare(sharing.entry, home: sharing.home, profiles: picked) }
                }
            }
        }
    }

    private var sections: [ExtensionsLayout.Section] {
        ExtensionsLayout.sections(
            items: extensions.entries.map {
                ExtensionsLayout.Item(id: $0.extensionID, name: $0.name, installedByChrome: $0.managedByChrome, profiles: $0.profiles)
            },
            shares: extensions.shares, allProfiles: profiles.map(\.folder), names: names)
    }

    private var names: [String: String] { Dictionary(profiles.map { ($0.folder, $0.name) }, uniquingKeysWith: { a, _ in a }) }

    @ViewBuilder
    private func extensionRow(_ e: ExtensionStore.Entry, section: ExtensionsLayout.Kind, profile: String?) -> some View {
        SettingsCardRow {
            HStack(alignment: .top, spacing: 10) {
                logo(e)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(e.name) \(e.version)").font(.system(size: 13))
                    if !e.description.isEmpty {
                        Text(e.description).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    switch section {
                    case .shared:
                        Text(profilesLine(e)).font(.system(size: 11)).foregroundStyle(.secondary)
                        if let home = ExtensionsLayout.homeLine(e.extensionID, shares: extensions.shares, names: names) {
                            Text(home).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    case .craCopies:
                        // Which profiles load Cra's copy (discussion #595).
                        Text(profilesLine(e)).font(.system(size: 11)).foregroundStyle(.secondary)
                    case .profile:
                        EmptyView()
                    }
                }
            }
        } trailing: {
            switch section {
            case .shared:
                if ExtensionStore.canShareData {
                    Toggle(L10n.tr("Turn \(e.name) on or off in every profile it is shared with"),
                           isOn: Binding(get: { extensions.shares.isOn(e.extensionID) }, set: { extensions.setSharedOn(e, $0) }))
                        .labelsHidden().settingsSwitch()
                        .help(L10n.tr("On or off in every profile it is shared with"))
                }
                profilesMenu(e)
                Button(L10n.tr("Remove…")) { confirmRemoveShared(e) }
            case .profile(let folder):
                if e.fromWebStore && ExtensionStore.canShare {
                    Button(ExtensionStore.canShareData ? L10n.tr("Share across Profiles…") : L10n.tr("Share…")) {
                        if ExtensionStore.canShareData { sharing = (e, folder) } else { confirmShare(e) }
                    }
                }
                Button(L10n.tr("Remove…")) { openRemovalPage(e, profile: folder) }
            case .craCopies:
                Button(L10n.tr("Remove")) { extensions.remove(e) }
            }
        }
    }

    /// Not in Arc, whose popups are a detached titled window (#1379, Victor's yes): off by default. After `extensionRow`
    /// for scripts/settings-index.py, as `sidePanels` below.
    @ViewBuilder
    private var popups: some View {
        @Bindable var store = store
        SettingsHeader("Popups").padding(.top, 20)
        SettingsFeatureCard {
            SettingsSwitchRow("Attach popups to their icon",
                              detail: "Popups point at their button, as in Safari and Chrome.",
                              isOn: $store.settings.extensionPopupsAttachedToIcon) { SettingsArt.extensionPopupsAttachedToIcon }
        }
    }

    /// Not in Arc, which has no side panel; after Dia 1.59, off by default (ExtensionSidePanelLook). It sits after
    /// `extensionRow` in this file because scripts/settings-index.py files a switch under the last header above it
    /// (#1089), and the extension rows' switches belong to their own sections, not to this one.
    @ViewBuilder
    private var sidePanels: some View {
        @Bindable var store = store
        SettingsHeader("Side panels").padding(.top, 20)
        SettingsFeatureCard {
            SettingsSwitchRow("Show the side panel’s name above its page",
                              detail: "The side panel’s name sits above its page, as in Dia.",
                              isOn: $store.settings.sidePanelHeaderAbove) { SettingsArt.sidePanelHeaderAbove }
        }
    }

    /// The extension's logo, as chrome://extensions shows it; a puzzle piece for one without icons.
    private func logo(_ e: ExtensionStore.Entry) -> some View {
        let side = CGFloat(ExtensionIcons.settingsPoints)
        return Group {
            if let logo = e.logo {
                Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "puzzlepiece.extension").font(.system(size: 20)).foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// chrome://extensions in the profile whose own install this is (#842), where its Remove removes it from that one.
    private func openRemovalPage(_ e: ExtensionStore.Entry, profile folder: String) {
        actions.openProfilePage("chrome://extensions/?id=\(e.extensionID)", store.profiles.first { $0.directoryName == folder }?.id)
    }

    // MARK: Shared extensions (discussion #595)

    /// Profile folders, Default first, with the names Cra shows for them.
    private var profiles: [(folder: String, name: String)] {
        [("Default", store.profileName(nil))] + store.profiles.map { ($0.directoryName, $0.name) }
    }

    private func profilesLine(_ e: ExtensionStore.Entry) -> String { extensions.profilesLine(for: e, profiles: profiles) }

    /// A checkmark for each profile the shared extension belongs in; the last one can't be taken out (that is Remove).
    private func profilesMenu(_ e: ExtensionStore.Entry) -> some View {
        let folders = profiles.map(\.folder)
        let shares = extensions.shares
        let home = shares.home(of: e.extensionID)
        let canStop = home == nil || shares.canStopSharing(e.extensionID, allProfiles: folders)
        return Menu(L10n.tr("Profiles")) {
            ForEach(profiles, id: \.folder) { p in
                let included = shares.profiles(of: e.extensionID, allProfiles: folders).contains(p.folder)
                Toggle(p.folder == home ? "\(p.name) (its settings)" : p.name, isOn: Binding(get: { included }, set: { on in
                    if on { confirmInclude(e, profile: p) } else { confirmExclude(e, profile: p) }
                }))
                .disabled(included && !shares.canExclude(e.extensionID, profile: p.folder, allProfiles: folders))
            }
            Divider()
            // With one profile's data, sharing stops once that profile is the only one left: it keeps its own.
            Button(canStop ? L10n.tr("Stop Sharing") : L10n.tr("Stop Sharing (uncheck the other profiles first)")) { extensions.stopSharing(e) }
                .disabled(!canStop)
        }
        .fixedSize()
    }

    private func confirmShare(_ e: ExtensionStore.Entry) {
        guard let window = AppDialog.parentWindow else { return }
        AppDialog(title: L10n.tr("Share “\(e.name)” with every profile?"),
                  message: L10n.tr("Cra installs it from the Chrome Web Store in each of your profiles, and in profiles you make later. Each profile keeps its own settings for it.\n\nChrome’s extension manager then shows it as managed by Cra: choose its profiles or remove it here, in Settings."),
                  actions: [DialogAction(L10n.tr("Share")), .cancel]).present(over: window) { response in
            if response == .alertFirstButtonReturn { extensions.share(e) }
        }
    }

    /// "Share across Profiles…" picked `picked`: a profile that has its own install already is asked about first,
    /// because it uses `home`'s settings and sign-in for it from now on.
    private func confirmShare(_ e: ExtensionStore.Entry, home: String, profiles picked: [String]) {
        let replaced = SharedExtensions.replacedInstalls(home: home, profiles: picked, installedIn: e.profiles ?? [])
        guard !replaced.isEmpty, let window = AppDialog.parentWindow else {
            extensions.share(e, from: home, with: picked)
            return
        }
        let homeName = names[home] ?? home
        let list = replaced.map { names[$0] ?? $0 }
        AppDialog(title: L10n.tr("Use \(homeName)’s “\(e.name)” in \(Self.joined(list))?"),
                  message: list.count == 1
                    ? L10n.tr("\(Self.joined(list)) has “\(e.name)” already, with its own settings and sign-in. While it’s shared, it uses \(homeName)’s instead. Websites’ cookies and logins stay each profile’s own.")
                    : L10n.tr("\(Self.joined(list)) have “\(e.name)” already, with their own settings and sign-in. While it’s shared, they use \(homeName)’s instead. Websites’ cookies and logins stay each profile’s own."),
                  actions: [DialogAction(L10n.tr("Share")), .cancel]).present(over: window) { response in
            if response == .alertFirstButtonReturn { extensions.share(e, from: home, with: picked) }
        }
    }

    /// A profile's checkmark put back under a shared extension. One with its own install is asked about, as in Share.
    private func confirmInclude(_ e: ExtensionStore.Entry, profile: (folder: String, name: String)) {
        guard let home = extensions.shares.home(of: e.extensionID), e.profiles?.contains(profile.folder) == true,
              let window = AppDialog.parentWindow else {
            extensions.setShared(e, profile: profile.folder, included: true)
            return
        }
        let homeName = names[home] ?? home
        AppDialog(title: L10n.tr("Use \(homeName)’s “\(e.name)” in \(profile.name)?"),
                  message: L10n.tr("\(profile.name) has “\(e.name)” already, with its own settings and sign-in. While it’s shared, it uses \(homeName)’s instead."),
                  actions: [DialogAction(L10n.tr("Share")), .cancel]).present(over: window) { response in
            if response == .alertFirstButtonReturn { extensions.setShared(e, profile: profile.folder, included: true) }
        }
    }

    /// "A", "A and B", "A, B and C".
    static func joined(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    private func confirmExclude(_ e: ExtensionStore.Entry, profile: (folder: String, name: String)) {
        guard let window = AppDialog.parentWindow else { return }
        AppDialog(title: L10n.tr("Remove “\(e.name)” from \(profile.name)?"),
                  message: L10n.tr("It will be removed from that profile, with its data there. Its other profiles keep it."),
                  actions: [DialogAction(L10n.tr("Remove"), role: .destructive), .cancel]).present(over: window) { response in
            if response == .alertFirstButtonReturn { extensions.setShared(e, profile: profile.folder, included: false) }
        }
    }

    private func confirmRemoveShared(_ e: ExtensionStore.Entry) {
        guard let window = AppDialog.parentWindow else { return }
        AppDialog(title: L10n.tr("Remove “\(e.name)”?"),
                  message: ExtensionRemoval.message(isShared: true, isCraCopy: false, profileCount: e.profiles?.count),
                  actions: [DialogAction(L10n.tr("Remove"), role: .destructive), .cancel]).present(over: window) { response in
            if response == .alertFirstButtonReturn { extensions.removeShared(e) }
        }
    }

    private func installCrx() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let crx = UTType(filenameExtension: "crx") { panel.allowedContentTypes = [crx] }
        panel.prompt = L10n.tr("Install")
        panel.message = L10n.tr("Choose a signed extension package (.crx). Cra asks before adding it.")
        if panel.runModal() == .OK, let url = panel.url { error = actions.installCrx(url) }
    }

    private func addExtension() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("Add")
        panel.message = L10n.tr("Choose an unpacked extension folder (it holds manifest.json).")
        if panel.runModal() == .OK, let url = panel.url {
            do { try extensions.add(folder: url); error = nil } catch { self.error = error.localizedDescription }
        }
    }
}

extension ExtensionsPane {
    /// Where each group's title and card were last laid out, by the group's place in the list, in the window's points.
    private static var titleFrames: [Int: CGRect] = [:]
    private static var cardFrames: [Int: CGRect] = [:]

    /// `cra://debug?extensionTitleGaps=<label>`: how many group titles the pane shows, and how far each title after the
    /// first sits under the card above it, in points, top to bottom (0 when a title touches the card).
    static func titleGapsReadout(_ label: String) -> String {
        let shown = titleFrames.keys.sorted()
        guard !shown.isEmpty else { return "extension title gaps \(label): not shown" }
        let gaps = shown.dropFirst().map { index -> String in
            guard let title = titleFrames[index], let above = cardFrames[index - 1] else { return "?" }
            return "\(Int((title.minY - above.maxY).rounded()))"
        }
        return "extension title gaps \(label): titles=\(shown.count) gaps=\(gaps.isEmpty ? "none" : gaps.joined(separator: ","))"
    }
}
