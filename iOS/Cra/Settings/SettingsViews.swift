import CraCore
import SwiftUI

/// What the settings sheets read and change: `settings.json`, plus the things only the browser
/// can do (open the archive, clear data).
final class SettingsModel: ObservableObject {
    @Published private(set) var settings: MobileSettings
    private let store: MobileSettingsStore
    /// The site the sheet was opened on, when it was opened from a page.
    let host: String?
    let canSummarize: Bool
    var showArchive: () -> Void = {}
    var showDownloads: () -> Void = {}
    var clearData: (_ history: Bool, _ siteData: Bool) -> Void = { _, _ in }
    var exportData: (CGRect) -> Void = { _ in }
    var showOnboarding: () -> Void = {}
    var showWidgetGuide: () -> Void = {}
    var showIconDock: () -> Void = {}
    var showSpaces: () -> Void = {}
    var shareCra: (CGRect) -> Void = { _ in }
    /// The screen has the iPhone Duo's status column: App Settings offers Duo Layout (#1734).
    var offersDuoLayout = false
    var done: () -> Void = {}
    /// Something changed: the browser lays out again.
    var changed: () -> Void = {}

    init(store: MobileSettingsStore, host: String?, canSummarize: Bool) {
        self.store = store
        self.host = host.map(MobileSettings.siteKey)
        self.canSummarize = canSummarize
        settings = store.value
    }

    func update(_ change: (inout MobileSettings) -> Void) {
        store.update(change)
        settings = store.value
        changed()
    }

    /// The options of the sheet's site.
    var site: MobileSiteOptions {
        get { settings.options(for: host) }
        set {
            guard let host else { return }
            update { $0.setOptions(newValue, for: host) }
        }
    }

    func siteBinding<Value>(_ keyPath: WritableKeyPath<MobileSiteOptions, Value>) -> Binding<Value> {
        Binding(get: { self.site[keyPath: keyPath] }, set: { self.site[keyPath: keyPath] = $0 })
    }

    func globalBinding<Value>(_ keyPath: WritableKeyPath<MobileSiteOptions, Value>) -> Binding<Value> {
        Binding(get: { self.settings.siteDefaults[keyPath: keyPath] },
                set: { value in self.update { $0.siteDefaults[keyPath: keyPath] = value } })
    }

    func binding<Value>(_ keyPath: WritableKeyPath<MobileSettings, Value>) -> Binding<Value> {
        Binding(get: { self.settings[keyPath: keyPath] }, set: { value in self.update { $0[keyPath: keyPath] = value } })
    }
}

/// A row's icon: a white glyph on a rounded colour tile, as in Arc Search's settings.
struct SettingIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(color)
            .frame(width: 29, height: 29)
            .overlay(Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white))
    }
}

private struct SettingLabel: View {
    let title: String
    let symbol: String
    let color: Color
    var subtitle: String?

    var body: some View {
        HStack(spacing: 14) {
            SettingIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// A row that does something when tapped, with Arc Search's grey chevron when it leads somewhere.
private struct ActionRow: View {
    let label: SettingLabel
    var chevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                label
                Spacer()
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
    }
}

/// The six per-site options, bound either to one site or to the global defaults.
private struct SiteOptionRows {
    let model: SettingsModel
    let global: Bool

    private func bind<Value>(_ keyPath: WritableKeyPath<MobileSiteOptions, Value>) -> Binding<Value> {
        global ? model.globalBinding(keyPath) : model.siteBinding(keyPath)
    }

    @ViewBuilder var blockers: some View {
        Group {
            Toggle(isOn: bind(\.blockAds)) { SettingLabel(title: L10n.tr("Block Ads"), symbol: "hand.raised.fill", color: Color(red: 1, green: 0.22, blue: 0.33)) }
                .accessibilityIdentifier("setting-block-ads")
            Toggle(isOn: bind(\.blockCookieBanners)) { SettingLabel(title: L10n.tr("Block Cookie Banners"), symbol: "birthday.cake.fill", color: .orange) }
                .accessibilityIdentifier("setting-block-cookie-banners")
            Toggle(isOn: bind(\.blockTrackers)) { SettingLabel(title: L10n.tr("Block Trackers"), symbol: "sunglasses.fill", color: Color(red: 1, green: 0.78, blue: 0.1)) }
                .accessibilityIdentifier("setting-block-trackers")
        }
    }

    @ViewBuilder var behaviour: some View {
        Group {
            if model.canSummarize {
                Toggle(isOn: bind(\.pinchToSummarize)) { SettingLabel(title: L10n.tr("Pinch to Summarize"), symbol: "doc.richtext.fill", color: .blue) }
                    .accessibilityIdentifier("setting-pinch-to-summarize")
            }
            Toggle(isOn: bind(\.collapseBottomBar)) { SettingLabel(title: L10n.tr("Collapse Bottom Bar"), symbol: "iphone.gen3", color: .purple) }
                .accessibilityIdentifier("setting-collapse-bottom-bar")
            ValueRow(label: SettingLabel(title: L10n.tr("Swipe to Navigate"), symbol: "hand.point.up.left.fill", color: .green),
                     selection: bind(\.swipeToNavigate), options: MobileSwipeToNavigate.allCases, title: \.label)
                .accessibilityIdentifier("setting-swipe-to-navigate")
        }
    }
}

/// A row whose value sits at the right in grey and opens a menu of choices, on one line.
private struct ValueRow<Label: View, Value: Hashable>: View {
    let label: Label
    @Binding var selection: Value
    let options: [Value]
    let title: (Value) -> String

    init(label: Label, selection: Binding<Value>, options: [Value], title: @escaping (Value) -> String) {
        self.label = label
        _selection = selection
        self.options = options
        self.title = title
    }

    var body: some View {
        HStack {
            label
            Spacer(minLength: 8)
            Menu {
                Picker("", selection: $selection) {
                    ForEach(options, id: \.self) { Text(title($0)).tag($0) }
                }
            } label: {
                Text(title(selection)).font(.body).lineLimit(1)
            }
            .tint(.secondary)
        }
    }
}

extension View {
    /// Arc Search 1.49's settings lists (Victor's recording, in dark mode): the sheet's material
    /// showing through (grey ~49) with the groups lighter (~75), rows 52 pt.
    func settingsListStyle() -> some View {
        scrollContentBackground(.hidden)
            .background(.regularMaterial)
            .environment(\.defaultMinListRowHeight, 52)
            // Switches stay green while the bar's Done and back take the text colour, as in Arc Search.
            .tint(Color(.systemGreen))
    }

    func settingsRow() -> some View {
        listRowBackground(Color.primary.opacity(0.1))
    }
}

/// Site Settings: the page menu's last row. The site's blockers and behaviour, then App Settings.
struct SiteSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        NavigationStack {
            List {
                let rows = SiteOptionRows(model: model, global: model.host == nil)
                Section(L10n.tr("\(model.host ?? L10n.tr("all sites")) settings").uppercased()) { rows.blockers }.settingsRow()
                Section { rows.behaviour }.settingsRow()
                Section {
                    NavigationLink { AppSettingsList(model: model).toolbarRole(.editor) } label: {
                        SettingLabel(title: L10n.tr("App Settings"), symbol: "gearshape.fill", color: .gray)
                    }
                    .accessibilityIdentifier("setting-app-settings")
                }
                .settingsRow()
            }
            .settingsListStyle()
            .navigationTitle(L10n.tr("Site Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.tr("Done")) { model.done() }.fontWeight(.semibold) } }
        }
        .tint(.primary)
    }
}

/// App Settings on its own, as the tab switcher's gear opens it.
struct AppSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        NavigationStack { AppSettingsList(model: model) }.tint(.primary)
    }
}

struct AppSettingsList: View {
    @ObservedObject var model: SettingsModel
    @State private var clearing = false
    @State private var exportFrame = CGRect.zero
    @State private var shareFrame = CGRect.zero
    @State private var editingCustom = false
    @State private var customAddress = ""
    @State private var editingKagi = false
    @State private var kagiLink = ""

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Cra \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    capsule(L10n.tr("Downloads"), symbol: "folder", id: "settings-downloads") { model.showDownloads() }
                    capsule(L10n.tr("Archive"), symbol: "archivebox", id: "settings-archive") { model.showArchive() }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            .settingsRow()
            Section {
                NavigationLink { GlobalSiteSettingsView(model: model).toolbarRole(.editor) } label: {
                    SettingLabel(title: L10n.tr("Global Site Settings"), symbol: "globe", color: .black)
                }
                .accessibilityIdentifier("setting-global-site-settings")
            }
            .settingsRow()
            // Arc Search keeps these three in one group.
            Section {
                ActionRow(label: SettingLabel(title: L10n.tr("Set Cra as Default Browser"), symbol: "safari.fill", color: .indigo)) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .accessibilityIdentifier("setting-default-browser")
                ActionRow(label: SettingLabel(title: L10n.tr("Change App Icon"), symbol: "app.badge.fill", color: .blue)) { model.showIconDock() }
                    .accessibilityIdentifier("setting-app-icon")
                ActionRow(label: SettingLabel(title: L10n.tr("Add to Home Screen"), symbol: "iphone.gen3", color: .purple), chevron: false) { model.showWidgetGuide() }
                    .accessibilityIdentifier("setting-add-widget")
            }
            .settingsRow()
            Section {
                ValueRow(label: SettingLabel(title: L10n.tr("Search Engine"), symbol: "magnifyingglass", color: .blue),
                         selection: Binding(get: { model.settings.searchChoice }, set: { choice in
                             // Custom asks for its address first (and again to change it).
                             if choice == .custom {
                                 customAddress = model.settings.customSearchURL ?? "https://"
                                 editingCustom = true
                             } else {
                                 model.update { $0.searchChoice = choice }
                             }
                         }),
                         options: MobileSearchChoice.all(browseForMeAvailable: BrowseForMe.isAvailable),
                         title: { $0 == .custom && model.settings.customSearchURL != nil ? model.settings.search.label : $0.label })
                    .accessibilityIdentifier("setting-search-engine")
                // GitHub #1284, not in Arc Search: Kagi's private session link, as the Mac's key beside the Kagi engine
                // takes it, so Kagi searches come back signed in without taking the custom engine's place.
                if model.settings.searchEngine == .kagi && !model.settings.searchesWithCustom {
                    ActionRow(label: SettingLabel(title: L10n.tr("Kagi Session Link"), symbol: "key.fill", color: .orange,
                                                  subtitle: model.settings.kagiToken.map(KagiSessionLink.masked) ?? L10n.tr("Search signed in to Kagi")),
                              chevron: false) {
                        kagiLink = ""
                        editingKagi = true
                    }
                    .accessibilityIdentifier("setting-kagi-link")
                }
                ValueRow(label: SettingLabel(title: L10n.tr("Languages"), symbol: "character.bubble.fill", color: .green),
                         selection: model.binding(\.answerLanguage),
                         options: [nil] + MobileLanguages.codes.map(Optional.some),
                         title: { code in code.map { Locale.current.localizedString(forLanguageCode: $0)?.capitalized ?? $0 } ?? L10n.tr("Same as iPhone") })
                    .accessibilityIdentifier("setting-languages")
                // #792, not in Arc Search: where Apple Intelligence can't be turned on, Browse for Me and
                // Summarize can go. Only on a phone that could run them.
                if BrowseForMe.deviceState.offersSwitch {
                    Toggle(isOn: model.binding(\.appleIntelligence)) {
                        SettingLabel(title: L10n.tr("Apple Intelligence"), symbol: "sparkles", color: .pink,
                                     subtitle: L10n.tr("Browse for Me and Summarize"))
                    }
                    .accessibilityIdentifier("setting-apple-intelligence")
                }
            }
            .settingsRow()
            Section {
                // Reddit (u/VonkOne, 14 Dec 2026), not in Arc Search: open on the Mac's Spaces, with New Tab in each, and
                // send the tabs left here to the Mac's Today.
                ValueRow(label: SettingLabel(title: L10n.tr("Open To"), symbol: "square.stack.fill", color: .teal,
                                             subtitle: L10n.tr("Search, or your Mac's Spaces with New Tab in each")),
                         selection: Binding(get: { model.settings.opensTo }, set: { choice in model.update { $0.pickOpenTo(choice) } }),
                         options: MobileOpenTo.allCases, title: \.label)
                    .accessibilityIdentifier("setting-open-to")
                Toggle(isOn: model.binding(\.sendsTabsToMac)) {
                    SettingLabel(title: L10n.tr("Send Tabs to Your Mac"), symbol: "macbook.and.iphone", color: .indigo,
                                 subtitle: L10n.tr("Tabs you leave go to Today on your Mac"))
                }
                .accessibilityIdentifier("setting-send-tabs")
                Toggle(isOn: model.binding(\.opensKeyboardOnLaunch)) {
                    SettingLabel(title: L10n.tr("Auto-Open Keyboard"), symbol: "keyboard.fill", color: .yellow)
                }
                .accessibilityIdentifier("setting-keyboard-on-launch")
                // Discussion #751, not in Arc Search: light-only pages drawn dark while the iPhone is dark.
                Toggle(isOn: model.binding(\.darkWebsites)) {
                    SettingLabel(title: L10n.tr("Dark Websites"), symbol: "moon.fill", color: .indigo,
                                 subtitle: L10n.tr("Light-only sites turn dark in Dark Mode"))
                }
                .accessibilityIdentifier("setting-dark-websites")
                // #1734, not in Arc Search: on the iPhone Duo, Cra's buttons in a column beside the camera (#1682), or
                // the bar along the bottom with pages the full width. Only where the Duo's column is.
                if model.offersDuoLayout {
                    ValueRow(label: SettingLabel(title: L10n.tr("Duo Layout"), symbol: "sidebar.right", color: .orange,
                                                 subtitle: L10n.tr("Buttons beside the camera, or a bar at the bottom")),
                             selection: model.binding(\.duoLayout), options: MobileDuoLayout.allCases, title: \.label)
                        .accessibilityIdentifier("setting-duo-layout")
                }
                ValueRow(label: SettingLabel(title: L10n.tr("Archive Inactive Tabs"), symbol: "archivebox.fill", color: .purple),
                         selection: model.binding(\.archiveAfter), options: MobileArchiveAfter.allCases, title: \.settingValue)
                    .accessibilityIdentifier("setting-archive-after")
                ValueRow(label: SettingLabel(title: L10n.tr("Open App Links in..."), symbol: "arrow.up.forward.square", color: .blue),
                         selection: model.binding(\.openAppLinksIn), options: MobileAppLinks.allCases, title: \.label)
                    .accessibilityIdentifier("setting-app-links")
                ActionRow(label: SettingLabel(title: L10n.tr("Clear Browsing Data..."), symbol: "eraser.fill", color: .red), chevron: false) { clearing = true }
                    .accessibilityIdentifier("setting-clear-data")
                ActionRow(label: SettingLabel(title: L10n.tr("Export Data"), symbol: "square.and.arrow.up", color: .blue,
                                              subtitle: L10n.tr("Share your open tab URLs")), chevron: false) { model.exportData(exportFrame) }
                    .accessibilityIdentifier("setting-export-data")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { exportFrame = $0 }
            }
            .settingsRow()
            // Arc Search's "Sync with Arc Desktop / Sign in": Cra's Mac shares its Spaces through iCloud.
            Section {
                ActionRow(label: SettingLabel(title: L10n.tr("Sync with Cra for Mac"), symbol: "arrow.triangle.2.circlepath", color: Color(red: 0.55, green: 0.1, blue: 0.5),
                                              subtitle: FileManager.default.ubiquityIdentityToken == nil ? L10n.tr("Sign in to iCloud") : L10n.tr("Through iCloud"))) { model.showSpaces() }
                    .accessibilityIdentifier("setting-sync")
            }
            .settingsRow()
            // Arc Search's "Gift Arc to a friend" capsule; Cra has nothing to gift, so it shares the app.
            Section {
                Button { model.shareCra(shareFrame) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "gift.fill").font(.system(size: 19, weight: .semibold))
                        Text(L10n.tr("Share Cra with a friend")).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(LinearGradient(colors: [Color(red: 0.32, green: 0.12, blue: 0.75), Color(red: 0.86, green: 0.3, blue: 0.55),
                                                        Color(red: 0.2, green: 0.15, blue: 0.85), Color(red: 0.12, green: 0.2, blue: 0.95)],
                                               startPoint: .leading, endPoint: .trailing), in: Capsule())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("setting-share-cra")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { shareFrame = $0 }
            }
            Section {
                ActionRow(label: SettingLabel(title: L10n.tr("Contact the Team"), symbol: "envelope.fill", color: .gray), chevron: false) {
                    UIApplication.shared.open(URL(string: "https://github.com/crabrowser/cra/issues")!)
                }
                .accessibilityIdentifier("setting-contact")
                ActionRow(label: SettingLabel(title: L10n.tr("Show Onboarding"), symbol: "hand.wave.fill", color: .gray), chevron: false) { model.showOnboarding() }
                    .accessibilityIdentifier("setting-show-onboarding")
                ActionRow(label: SettingLabel(title: L10n.tr("Privacy Policy"), symbol: "doc.text.fill", color: .gray), chevron: false) {
                    UIApplication.shared.open(URL(string: "https://crabrowser.app/privacy")!)
                }
                .accessibilityIdentifier("setting-privacy")
                NavigationLink { LicensesView().toolbarRole(.editor) } label: {
                    SettingLabel(title: L10n.tr("Open Source Licenses"), symbol: "doc.fill", color: .gray)
                }
                .accessibilityIdentifier("setting-licenses")
            } footer: {
                Text(version).frame(maxWidth: .infinity).padding(.top, 12)
                    .accessibilityIdentifier("setting-version")
            }
            .settingsRow()
        }
        .settingsListStyle()
        .alert(L10n.tr("Custom Search Engine"), isPresented: $editingCustom) {
            TextField("https://example.com/search?q=%s", text: $customAddress)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("custom-engine-address")
            Button(L10n.tr("Cancel"), role: .cancel) {}
            Button(L10n.tr("Save")) {
                let address = customAddress.trimmingCharacters(in: .whitespaces)
                guard MobileSearch.isValidTemplate(address) else { return }
                model.update { $0.customSearchURL = address; $0.searchChoice = .custom }
            }
        } message: {
            Text(L10n.tr("The search page's address with %s where the search goes, such as https://search.brave.com/search?q=%s"))
        }
        .alert(L10n.tr("Kagi Session Link"), isPresented: $editingKagi) {
            TextField("https://kagi.com/search?token=…", text: $kagiLink)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("kagi-link-field")
            Button(L10n.tr("Cancel"), role: .cancel) {}
            if model.settings.kagiToken != nil {
                Button(L10n.tr("Remove"), role: .destructive) { model.update { $0.kagiToken = nil } }
            }
            Button(L10n.tr("Save")) {
                // Something that isn't Kagi's link or a token changes nothing.
                guard let token = KagiSessionLink.token(in: kagiLink) else { return }
                model.update { $0.kagiToken = token }
            }
        } message: {
            Text(L10n.tr("Paste the private session link from kagi.com ▸ Settings ▸ Account. Kagi searches then come back signed in."))
        }
        .navigationTitle(L10n.tr("Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.tr("Done")) { model.done() }.fontWeight(.semibold) } }
        .sheet(isPresented: $clearing) {
            ClearDataView { history, siteData in model.clearData(history, siteData) }
                .presentationDetents([.height(300)])
        }
    }

    private func capsule(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 41)
                .background(Color.primary.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// Global Site Settings: the same options for every site that made no choice of its own.
struct GlobalSiteSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        List {
            let rows = SiteOptionRows(model: model, global: true)
            Section {
                rows.blockers
            } header: {
                Text(L10n.tr("Settings will apply to all websites unless overridden."))
                    .font(.subheadline).textCase(nil)
                    .accessibilityIdentifier("default-site-settings-caption")
            }
            .settingsRow()
            // Not in Arc Search (#507): lists added on top of Cra's own, blocked with Block Ads.
            Section {
                NavigationLink { BlockListsView(model: model).toolbarRole(.editor) } label: {
                    HStack {
                        SettingLabel(title: L10n.tr("Block Lists"), symbol: "list.bullet.rectangle.fill", color: Color(red: 1, green: 0.22, blue: 0.33))
                        Spacer()
                        if !model.settings.customBlocklists.isEmpty {
                            Text("\(model.settings.customBlocklists.count)").foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("setting-block-lists")
            }
            .settingsRow()
            Section { rows.behaviour }.settingsRow()
        }
        .settingsListStyle()
        .navigationTitle(L10n.tr("Default Site Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.tr("Done")) { model.done() }.fontWeight(.semibold) } }
    }
}

/// Block Lists (#507): lists added on top of Cra's own, each with what it blocks and when it was
/// fetched; swipe to remove, Add List asks for the address. Blocked where Block Ads is on.
struct BlockListsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var lists = BlockLists.shared
    @State private var adding = false
    @State private var address = ""
    @State private var invalid = false

    var body: some View {
        List {
            Section {
                ForEach(model.settings.customBlocklists, id: \.self) { row($0) }
                    .onDelete { offsets in
                        var next = model.settings.customBlocklists
                        next.remove(atOffsets: offsets)
                        save(next)
                    }
                Button { address = ""; adding = true } label: {
                    Label(L10n.tr("Add List"), systemImage: "plus")
                }
                .accessibilityIdentifier("block-lists-add")
            } footer: {
                Text(L10n.tr("Add a list to block more, like ads in your country. Cra uses hosts files, domain lists and Adblock Plus lists such as EasyList, with their path and element-hiding rules, where Block Ads is on, and fetches each list again every day. Rules the iPhone’s blocker can’t run, like scriptlets, are left out and counted."))
            }
            .settingsRow()
        }
        .settingsListStyle()
        .navigationTitle(L10n.tr("Block Lists"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.tr("Done")) { model.done() }.fontWeight(.semibold) } }
        .alert(L10n.tr("Add Block List"), isPresented: $adding) {
            TextField("https://example.com/list.txt", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("block-lists-address")
            Button(L10n.tr("Cancel"), role: .cancel) {}
            Button(L10n.tr("Add")) { add() }
        } message: {
            Text(L10n.tr("The address of a hosts file, a list of domains or an Adblock Plus list."))
        }
        .alert(L10n.tr("That isn’t a list address"), isPresented: $invalid) {
            Button(L10n.tr("OK"), role: .cancel) {}
        } message: {
            Text(L10n.tr("Enter the list’s https:// address, like https://example.com/list.txt."))
        }
    }

    private func row(_ address: String) -> some View {
        let list = lists.cached[address]
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(list?.name ?? URL(string: address)?.host ?? address).lineLimit(1)
                Group {
                    if let failure = lists.failures[address] {
                        Text(failure).foregroundStyle(.red)
                    } else if let list {
                        // A list with full rules (#570) says how many apply once they're read.
                        let summary = lists.rules[address].map(CustomBlocklist.summary) ?? L10n.tr("Reading the list…")
                        Text(L10n.tr("\(summary) · Updated \(list.fetched.formatted(.relative(presentation: .named)))"))
                    } else {
                        Text(L10n.tr("Fetching…"))
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if lists.fetching.contains(address) {
                ProgressView()
            } else if lists.failures[address] != nil {
                Button(L10n.tr("Try Again")) { lists.fetch(address) }.buttonStyle(.borderless)
            }
        }
        .accessibilityIdentifier("block-list-row")
    }

    private func add() {
        // The app has no App Transport Security exception: an http:// list would never load.
        switch CustomBlocklist.adding(address, to: model.settings.customBlocklists, httpsOnly: true) {
        case .added(let next): save(next)
        case .alreadyAdded: break
        case .invalid: invalid = true
        }
    }

    private func save(_ addresses: [String]) {
        model.update { $0.customBlocklists = addresses }
        lists.set(addresses: addresses)
    }
}

/// Open Source Licenses: Cra's own licence, the notices of the block list it ships and the licence of Ionicons, the
/// font Arc's folder icons are drawn in (#1446).
struct LicensesView: View {
    private static func text(_ name: String, _ ext: String) -> String {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(L10n.tr("Cra is open source under the MIT License, © 2026 Victor Kildahl. Its code is at github.com/crabrowser/cra."))
                Text(Self.text("NOTICE", "txt")).font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("licenses-notice")
                Text("Ionicons").font(.headline)
                Text(Self.text("Ionicons", "txt")).font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("licenses-ionicons")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.regularMaterial)
        .navigationTitle(L10n.tr("Open Source Licenses"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Clear Data: two switches and a wide Clear button.
struct ClearDataView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var history = true
    @State private var siteData = true
    let clear: (_ history: Bool, _ siteData: Bool) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                List {
                    Toggle(L10n.tr("Clear History"), isOn: $history).accessibilityIdentifier("clear-history")
                    Toggle(L10n.tr("Clear Cookies and Site Data"), isOn: $siteData).accessibilityIdentifier("clear-site-data")
                }
                .scrollDisabled(true)
                .frame(height: 140)
                Button {
                    clear(history, siteData)
                    dismiss()
                } label: {
                    Text(L10n.tr("Clear")).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!history && !siteData)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("clear-confirm")
                Spacer(minLength: 0)
            }
            .background(Color(.systemGroupedBackground))
            // Green like the settings list's switches (settingsListStyle), not the text colour App Settings gives its
            // bar: in dark mode that was white, so an on switch was a white pill and Clear white on white (#1340).
            .tint(Color(.systemGreen))
            .navigationTitle(L10n.tr("Clear Data"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel(L10n.tr("Close"))
                }
            }
        }
    }
}

/// The Archive: tabs that were closed or timed out, by day, searchable. A tap reopens one.
struct ArchiveView: View {
    @ObservedObject var model: ArchiveModel
    @State private var query = ""
    @State private var editing: EditMode = .inactive
    @State private var picked = Set<UUID>()

    var body: some View {
        NavigationStack {
            let sections = MobileArchive.sections(model.tabs, matching: query, now: Date())
            List(selection: $picked) {
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.tabs) { tab in
                            Button { model.restore(tab.id) } label: {
                                HStack(spacing: 12) {
                                    FaviconView(image: model.favicon(tab))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.displayTitle).lineLimit(1).foregroundStyle(.primary)
                                        Text(MobileArchive.subtitle(for: tab)).font(.footnote).lineLimit(1).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .tint(.primary)
                            .tag(tab.id)
                            .accessibilityIdentifier("archive-row-\(tab.displayTitle)")
                        }
                        .onDelete { offsets in model.remove(Set(offsets.map { section.tabs[$0].id })) }
                    }
                }
            }
            .overlay {
                if model.tabs.isEmpty {
                    // Arc Search 1.49's empty Archive (Victor's recording, 3:15).
                    VStack(spacing: 14) {
                        Text(L10n.tr("Nothing here yet!")).font(.title2.weight(.bold))
                        Text(L10n.tr("Manually closed and auto-archived tabs will appear here. You can adjust the auto-archive frequency in Settings."))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 28)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("archive-empty")
                } else if sections.isEmpty {
                    Text(L10n.tr("No Results")).foregroundStyle(.secondary)
                }
            }
            .modifier(ArchiveSearch(query: $query, shown: !model.tabs.isEmpty))
            .navigationTitle(L10n.tr("Archive"))
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, $editing)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if editing == .active, !picked.isEmpty {
                        Button(L10n.tr("Delete"), role: .destructive) {
                            model.remove(picked)
                            picked = []
                            editing = .inactive
                        }
                    } else if !model.tabs.isEmpty {
                        Button(editing == .active ? L10n.tr("Cancel") : L10n.tr("Edit")) { editing = editing == .active ? .inactive : .active }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // Arc Search's Archive closes with a blue round check.
                    Button { model.done() } label: {
                        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color(red: 0.30, green: 0.37, blue: 0.99), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("Done"))
                    .accessibilityIdentifier("archive-done")
                }
            }
        }
    }
}

/// The Archive's search field, left out while there is nothing to search (Arc Search shows none then).
private struct ArchiveSearch: ViewModifier {
    @Binding var query: String
    let shown: Bool

    func body(content: Content) -> some View {
        if shown {
            content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.tr("Search"))
        } else {
            content
        }
    }
}

final class ArchiveModel: ObservableObject {
    @Published var tabs: [MobileTab]
    var favicon: (MobileTab) -> UIImage? = { _ in nil }
    var restore: (UUID) -> Void = { _ in }
    var removeTabs: (Set<UUID>) -> Void = { _ in }
    var done: () -> Void = {}

    init(tabs: [MobileTab]) { self.tabs = tabs }

    func remove(_ ids: Set<UUID>) {
        removeTabs(ids)
        tabs.removeAll { ids.contains($0.id) }
    }
}

struct FaviconView: View {
    let image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "globe").foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
