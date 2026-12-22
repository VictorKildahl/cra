import AppKit
import SwiftUI

struct PrivacyPane: View {
    @Environment(SidebarStore.self) private var store
    let actions: SettingsActions
    private let uBlockOrigin = UBlockOriginInstall.shared

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            SettingsHeader("Content blocking")
            SettingsFeatureCard {
                // Not in Arc: Cra's own lists, or uBlock Origin (AdBlocker). Never both on a page.
                SettingsPlainRow("Ad blocker",
                                   detail: store.settings.adBlocker == .cra
                                       ? L10n.tr("Cra’s own lists, on every page.")
                                       : L10n.tr("Cra’s lists still block on pages in Safari’s engine, where uBlock Origin can’t run."),
                                   trailing: {
                    Picker(L10n.tr("Ad blocker"), selection: $store.settings.adBlocker) {
                        Text(verbatim: "Cra").tag(AdBlocker.cra)
                        Text(verbatim: "uBlock Origin").tag(AdBlocker.uBlockOrigin)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                })
                SettingsCardDivider()
                if store.settings.adBlocker == .uBlockOrigin {
                    // One row for whatever is installed: Install fetches its package and hands it to Chrome's installer
                    // (UBlockOriginInstall), and the Web Store's old copy is offered the one that updates.
                    SettingsPlainRow("uBlock Origin", detail: uBlockOriginDetail, trailing: {
                        switch uBlockOrigin.copies {
                        case .none:
                            installButton(L10n.tr("Install…")) { uBlockOrigin.install(using: actions.installCrx) }
                        case .old:
                            dashboardButton(UBlockOrigin.webStoreID)
                            installButton(L10n.tr("Replace…")) { uBlockOrigin.replaceOldCopy(using: actions.installCrx) }
                        case .both:
                            dashboardButton(UBlockOrigin.webStoreID)
                            Button(L10n.tr("Remove Old Copy")) { uBlockOrigin.removeOldCopy(from: uBlockOrigin.profilesWithBoth) }
                        case .current:
                            dashboardButton(UBlockOrigin.extensionID)
                        }
                    })
                } else {
                    SettingsToggleRow("Block ads and trackers",
                                      detail: "Blocks known ad and tracker domains. Turn it off per site.",
                                      isOn: $store.settings.blocksAdsAndTrackers)
                    if store.settings.blocksAdsAndTrackers {
                        SettingsCardDivider()
                        SettingsPlainRow("Blocking",
                                           detail: store.settings.adBlockingLevel == .strict
                                               ? L10n.tr("Adds EasyList and EasyPrivacy. Catches more, breaks a page now and then.")
                                               : L10n.tr("Well-known ad servers and YouTube ads. Rarely breaks a page."),
                                           trailing: {
                            Picker(L10n.tr("Blocking"), selection: $store.settings.adBlockingLevel) {
                                Text(L10n.tr("Standard")).tag(AdBlockingLevel.standard)
                                Text(L10n.tr("Strict")).tag(AdBlockingLevel.strict)
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        })
                    }
                }
                SettingsCardDivider()
                // Arc: Settings ▸ General "Block Cookie Banners", off by default.
                SettingsToggleRow("Block cookie banners",
                                  detail: "Hides cookie banners from common consent tools.",
                                  isOn: $store.settings.blockCookieBanners)
                SettingsCardDivider()
                // Not in Arc: Cra's Chromium (fingerprinting-protection.patch).
                SettingsToggleRow("Fingerprinting protection",
                                  detail: "Adds faint noise to what fingerprinting sites read.",
                                  isOn: $store.settings.fingerprintingProtection)
                if store.settings.adBlocker == .cra {
                    SettingsCardDivider()
                    SettingsPlainRow("Block lists",
                                       detail: "Pick lists one by one, add a list by its address or write your own filters."
                                           + (BlockLists.shared.inUse.map { " " + BlockListCount.inUse(rules: $0.rules, lists: $0.lists) } ?? ""),
                                       trailing: { Button(L10n.tr("Advanced…")) { showsBlockLists = true } })
                }
            }

            SettingsHeader("Connection security").padding(.top, 20)
            SettingsFeatureCard {
                SettingsToggleRow("Always use secure connections",
                                  detail: "Load pages over HTTPS, with a warning when a site can’t.",
                                  isOn: $store.settings.httpsOnly)
                SettingsCardDivider()
                SecureDNSRows(error: $dnsError, footnote: dnsFootnote)
            }
            if let dnsError { SettingsFootnote(dnsError).foregroundStyle(.red) }

            // Not in Arc's settings (Arc leaves it to macOS's prompt): Crest and Ardia show this row, Victor's ask
            // (8 Dec 2026). PasskeyAccess decides what it says.
            SettingsHeader("Passkeys").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Passkeys saved on this Mac", detail: passkeys.access.explanation, trailing: {
                    switch passkeys.access.action {
                    case .ask:
                        Button(L10n.tr("Allow Cra to Use Passkeys…")) { passkeys.ask() }.disabled(passkeys.isAsking)
                    case .openPrivacySettings, .openAutoFillSettings:
                        Button(L10n.tr("Open System Settings")) { passkeys.access.action.map(passkeys.perform) }
                    case nil:
                        EmptyView()
                    }
                })
            }
            .onAppear { passkeys.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                passkeys.refresh()
            }

            // GitHub #1311: Google Translate instead of Apple's on-device translation, Victor's yes (7 Dec 2026).
            SettingsHeader("Translation").padding(.top, 20)
            SettingsFeatureCard {
                SettingsToggleRow("Translate with Google",
                                  detail: "Faster, but sends the page’s text to Google.",
                                  isOn: $store.settings.translateWithGoogle)
            }

            SettingsHeader("Data").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Clear browsing data",
                                   detail: "Delete history, cookies and cache for this space’s profile.",
                                   trailing: { Button(L10n.tr("Clear…")) { actions.openURL(BrowsingDataClear.pageURL) } })
                SettingsCardDivider()
                // Discussion #1282: one switch that stops everything Cra itself sends.
                SettingsToggleRow("Send anonymous data to Cra",
                                  detail: "A daily anonymous count. Off, Cra sends nothing about itself.",
                                  isOn: $store.settings.sendAnonymousData) {
                    HStack(spacing: 12) {
                        Button(L10n.tr("Show What’s Sent")) { SharingService.shared.showCheckIn() }
                        Link(L10n.tr("How Cra handles your data"), destination: URL(string: SiteLinks.tagged("https://crabrowser.app/privacy", from: .privacy))!)
                    }
                }
                SettingsCardDivider()
                SettingsToggleRow("Share anonymous usage stats",
                                  detail: "Daily rough counts and changed settings. Never sites or searches.",
                                  isOn: $store.settings.shareUsageStats, enabled: store.settings.sendAnonymousData) {
                    Button(L10n.tr("Show What’s Sent")) { SharingService.shared.showStats() }
                        .disabled(!store.settings.sendAnonymousData)
                }
                SettingsCardDivider()
                SettingsPlainRow("Crash reports",
                                   detail: "What Cra was doing when it crashed, with nothing that identifies you.",
                                   trailing: { EmptyView() }) {
                    // While sending is off this reads Never send (what happens) and keeps the choice underneath.
                    Picker(L10n.tr("Crash reports"), selection: Binding(get: { store.settings.crashReportsInEffect },
                                                               set: { store.settings.crashReports = $0 })) {
                        Text(L10n.tr("Ask each time")).tag(CrashReportChoice.ask)
                        Text(L10n.tr("Send automatically")).tag(CrashReportChoice.send)
                        Text(L10n.tr("Never send")).tag(CrashReportChoice.never)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!store.settings.sendAnonymousData)
                }
            }
        }
        .sheet(isPresented: $showsBlockLists) { BlockListsSheet().environment(store) }
    }

    /// What is installed and what its button does, or why the last press didn't work.
    private var uBlockOriginDetail: String {
        if case .failed(let why) = uBlockOrigin.phase { return why }
        return switch uBlockOrigin.copies {
        case .none: L10n.tr("Not installed yet, so most pages have no ad blocking. Chrome asks before adding it.")
        case .old: L10n.tr("The Web Store’s copy no longer updates. Replacing it resets its settings: back them up first.")
        case .both: L10n.tr("The Web Store’s old copy is still here. Removing it deletes its settings: back them up first.")
        case .current: L10n.tr("Version \(uBlockOrigin.installed?.version ?? ""). Chrome updates it from uBlock Origin’s releases.")
        }
    }

    /// uBlock Origin's own settings page, which also backs them up.
    private func dashboardButton(_ id: String) -> some View {
        Button(L10n.tr("Settings…")) { actions.openURL("chrome-extension://\(id)/dashboard.html") }
    }

    @ViewBuilder
    private func installButton(_ title: String, action: @escaping () -> Void) -> some View {
        if uBlockOrigin.phase == .fetching { ProgressView().controlSize(.small) } else { Button(title, action: action) }
    }

    @State private var dnsError: String?
    @State private var showsBlockLists = false
    private let passkeys = PasskeyAccessService.shared

    private var dnsFootnote: String? {
        let dns = SecureDNSSetting.shared
        guard let summary = dns.inEffect?.summary, !summary.isEmpty else { return nil }
        return dns.isManaged ? L10n.tr("Set by your organization. ") + summary : summary
    }
}

/// Settings ▸ Privacy ▸ Block lists ▸ Advanced…: every list one by one (#507, #791), for people who know
/// them. The pane itself keeps one switch and Standard/Strict.
private struct BlockListsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.tr("Block lists")).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 10)
            Divider()
            ScrollView { BlockListRows().padding(24) }
            Divider()
            HStack {
                Spacer()
                Button(L10n.tr("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 480)
    }
}

/// Catalog entries stay visible when switched off. A custom subscription stays until removed.
private struct BlockListRows: View {
    @Environment(SidebarStore.self) private var store
    private let lists = BlockLists.shared
    @State private var adding = false
    @State private var editingRules = false
    @State private var draft = ""
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader("Built-in lists")
            SettingsFeatureCard {
                SettingsToggleRow("AdAway", detail: "Built in. Ad and tracker domains, in-app ads included.", isOn: $store.settings.adAwayEnabled) {
                    RuleCountLine(count: lists.builtInCounts["adaway"])
                }
                SettingsCardDivider()
                SettingsToggleRow("Anudeep’s Blacklist", detail: "Built in. Known advertising and tracking servers.", isOn: $store.settings.anudeepEnabled) {
                    RuleCountLine(count: lists.builtInCounts["anudeep"])
                }
            }
            SettingsHeader("Filter lists").padding(.top, 14)
            ForEach(DesktopFilterList.groups(selected: Set(store.settings.customBlocklists))) { group in
                FilterListGroupCard(title: group.category.title, selected: group.selectedCount, total: group.entries.count,
                                    isExpanded: [.ads, .tracking, .security].contains(group.category)) {
                    ForEach(group.entries) { list in
                        SettingsCardDivider()
                        listRow(list.address, name: list.name, detail: list.detail)
                    }
                }.padding(.bottom, 6)
            }
            SettingsFootnote("Lists block third-party domains on the pages you visit.")
            HStack {
                SettingsHeader("Manage lists")
                Spacer()
                Button(L10n.tr("Update Enabled Lists")) { store.settings.customBlocklists.forEach { lists.fetch($0) } }
                    .disabled(store.settings.customBlocklists.isEmpty || !lists.fetching.isEmpty)
                Button(L10n.tr("Add List…")) { error = nil; text = ""; adding = true }.disabled(adding)
            }.padding(.top, 14)
            if !store.settings.customFilterAddresses.isEmpty || adding {
                SettingsHeader("Your lists").padding(.top, 14)
                SettingsFeatureCard {
                    ForEach(store.settings.customFilterAddresses, id: \.self) { address in
                        listRow(address, name: lists.cached[address]?.name ?? address, detail: address, removable: true)
                        if address != store.settings.customFilterAddresses.last || adding { SettingsCardDivider() }
                    }
                    if adding { addListRow }
                }
            }
            if let failure = lists.networkFailure { SettingsFootnote(failure).foregroundStyle(.red) }
            if let error { SettingsFootnote(error).foregroundStyle(.red) }
            SettingsFootnote("Lists update by themselves from their hosts. Filtering stays on this Mac.")
            SettingsHeader("Custom filters").padding(.top, 14)
            SettingsFeatureCard {
                SettingsToggleRow("Use my filters", detail: "Apply your saved rules.", isOn: $store.settings.personalFiltersEnabled)
                SettingsCardDivider()
                SettingsPlainRow("My filters", detail: "One domain, network rule, exception or element filter per line.", trailing: {
                    Button(L10n.tr("Edit…")) { draft = store.settings.personalBlockFilters ?? ""; editingRules = true }
                        .disabled(editingRules)
                }) {
                    RuleCountLine(count: lists.personalCount(store.settings.personalBlockFilters))
                    if editingRules {
                        TextEditor(text: $draft)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 84)
                            .accessibilityLabel(L10n.tr("Custom filters"))
                        Text(L10n.tr("To allow network requests on a site, enter @@||example.org^$document."))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button(L10n.tr("Cancel")) { editingRules = false }
                            Button(L10n.tr("Save Changes")) {
                                store.settings.personalBlockFilters = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draft
                                editingRules = false
                            }
                            .disabled(draft == (store.settings.personalBlockFilters ?? ""))
                        }
                    }
                }
            }
        }
    }

    private func listRow(_ address: String, name: String, detail: String, removable: Bool = false) -> some View {
        SettingsPlainRow(name, detail: name == detail ? "" : detail, trailing: {
            if lists.fetching.contains(address) { ProgressView().controlSize(.mini) }
            if removable {
                Button { store.settings.forgetFilterList(address) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help(L10n.tr("Remove this list")).accessibilityLabel(L10n.tr("Remove \(name)"))
            }
            Toggle(name, isOn: Binding(
                get: { store.settings.customBlocklists.contains(address) },
                set: { store.settings.setFilterList(address, enabled: $0) }
            ))
            .settingsSwitch().labelsHidden()
            .accessibilityLabel(Text(verbatim: name == detail ? name : name + ", " + detail))
            .help(address)
        }) {
            if let failure = lists.failures[address] { Text(failure).font(.caption).foregroundStyle(.red) }
            if store.settings.customBlocklists.contains(address) { RuleCountLine(count: lists.count(address)) }
        }
    }

    private var addListRow: some View {
        SettingsCardRow {
            TextField(L10n.tr("List address"), text: $text, prompt: Text("https://example.com/list.txt"))
                .textFieldStyle(.roundedBorder).onSubmit(addTyped)
        } trailing: {
            Button(L10n.tr("Choose File…"), action: chooseFile)
            Button(L10n.tr("Cancel")) { adding = false; error = nil }
            Button(L10n.tr("Add"), action: addTyped).keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func addTyped() {
        apply(CustomBlocklist.adding(text, to: store.settings.customBlocklists, httpsOnly: false))
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = L10n.tr("Choose a block list: a hosts file, a list of domains or an Adblock Plus list.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        apply(CustomBlocklist.adding(url, to: store.settings.customBlocklists))
    }

    private func apply(_ addition: CustomBlocklist.Addition) {
        switch addition {
        case .invalid:
            error = L10n.tr("Enter the list’s web address, like https://example.com/list.txt.")
            return
        case .added(let next):
            if let address = next.last { store.settings.setFilterList(address, enabled: true) }
        case .alreadyAdded:
            break
        }
        error = nil
        adding = false
    }

}

/// A block list's rules under its row: "48,210 rules · 3,102 Cra can’t use" (BlockListCount).
private struct RuleCountLine: View {
    let count: BlockListCount?

    var body: some View {
        if let summary = count?.summary, !summary.isEmpty {
            Text(summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityIdentifier("ruleCount")
        }
    }
}

/// Chromium's secure DNS setting (chrome://settings/security) as a menu, under "Always use
/// secure connections": the lookup before the page (#133). Custom adds a row for the template.
private struct SecureDNSRows: View {
    @Binding var error: String?
    /// What the current setting does, or that the organization sets it.
    let footnote: String?
    private let dns = SecureDNSSetting.shared
    @State private var editingCustom = false
    @State private var customText = ""

    var body: some View {
        SettingsPlainRow("DNS over HTTPS",
                         detail: footnote ?? L10n.tr("Encrypted lookups of site addresses."),
                         trailing: { EmptyView() }) {
            DNSProviderMenu(choice: choice)
            .fixedSize()
            .disabled(dns.prefs == nil || dns.isManaged)
            .onAppear { dns.refresh() }
            .onChange(of: liveCustom, initial: true) { if let liveCustom { customText = liveCustom } }
        }
        if showsCustom {
            SettingsCardDivider()
            SettingsCardRow {
                TextField(L10n.tr("Custom provider"), text: $customText, prompt: Text("https://dns.example/dns-query{?dns}"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit(saveCustom)
                    .disabled(dns.isManaged)
            } trailing: {
                Button(L10n.tr("Use"), action: saveCustom)
                    .disabled(dns.isManaged || customText.trimmingCharacters(in: .whitespacesAndNewlines) == liveCustom)
            }
        }
    }

    private var current: SecureDNSChoice { dns.prefs?.choice ?? .automatic }
    private var liveCustom: String? { current == .custom ? dns.prefs?.templates : nil }
    private var showsCustom: Bool { editingCustom || current == .custom }

    private var choice: Binding<SecureDNSChoice> {
        Binding(get: { editingCustom ? .custom : current }, set: { new in
            error = nil
            if new == .custom {
                if !showsCustom { customText = "" }
                editingCustom = true
                return
            }
            editingCustom = false
            if let prefs = SecureDNSPrefs(new), !dns.apply(prefs) { error = L10n.tr("Cra couldn’t change secure DNS.") }
        })
    }

    private func saveCustom() {
        guard let prefs = SecureDNSPrefs(.custom, custom: customText) else {
            error = L10n.tr("Enter one or more https:// templates, like https://dns.example/dns-query{?dns}.")
            return
        }
        error = nil
        if dns.apply(prefs) {
            editingCustom = false
            customText = prefs.templates
        } else {
            error = L10n.tr("Cra couldn’t change secure DNS.")
        }
    }
}
