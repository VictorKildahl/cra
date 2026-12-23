import AppKit
import CraCore
import SwiftUI

/// The Block lists sheet: whether it is up, and what is typed in My filters. Outside the sheet, so the command bar's Edit Ad
/// Block Filters… and a Settings search can open it, and Done has the text to keep.
@MainActor
@Observable
final class BlockListsSheetState {
    var isShown = false
    /// My filters' text while its editor is open, nil while it isn't.
    var draft: String?

    /// The editor open, on a new line after the saved filters. One that is open already keeps its text.
    func edit(_ store: SidebarStore) {
        if draft == nil { draft = AdBlockFilters.draft(of: store.settings.personalBlockFilters) }
    }

    func save(_ store: SidebarStore) {
        guard let draft else { return }
        if AdBlockFilters.isChanged(draft, from: store.settings.personalBlockFilters) {
            store.settings.personalBlockFilters = AdBlockFilters.saved(from: draft)
        }
        self.draft = nil
    }

    /// Done keeps what is typed: it closed the sheet and dropped the text without a word before. Cancel is there to drop it.
    func done(_ store: SidebarStore) {
        save(store)
        isShown = false
    }
}

/// Settings ▸ Privacy ▸ Block lists ▸ Advanced…: every list one by one (#507, #791), for people who know
/// them. The pane itself keeps one switch and Standard/Strict.
struct BlockListsSheet: View {
    @Bindable var state: BlockListsSheetState
    @Environment(SidebarStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.tr("Block lists")).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 10)
            Divider()
            SettingsScrollView { BlockListRows(state: state).padding(24) }
            Divider()
            HStack {
                Spacer()
                Button(L10n.tr("Done")) { state.done(store) }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 480)
    }
}

/// Catalog entries stay visible when switched off. A custom subscription stays until removed.
private struct BlockListRows: View {
    @Bindable var state: BlockListsSheetState
    @Environment(SidebarStore.self) private var store
    private let lists = BlockLists.shared
    @State private var adding = false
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
                    Button(L10n.tr("Edit…")) { state.edit(store) }
                        .disabled(state.draft != nil)
                }) {
                    RuleCountLine(count: lists.personalCount(store.settings.personalBlockFilters))
                    if let draft = state.draft {
                        FilterTextEditor(text: Binding(get: { state.draft ?? "" }, set: { if state.draft != nil { state.draft = $0 } }))
                            .frame(height: 84)
                        Text(L10n.tr("To allow network requests on a site, enter @@||example.org^$document."))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button(L10n.tr("Cancel")) { state.draft = nil }
                            Button(L10n.tr("Save Changes")) { state.save(store) }
                                .disabled(!AdBlockFilters.isChanged(draft, from: store.settings.personalBlockFilters))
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

/// My filters' text: plain, monospaced, with the keys in it and the cursor after the last filter as it opens. AppKit's, since
/// SwiftUI's TextEditor can't place the cursor on macOS 14. Quotes, dashes and words stay as typed: a filter is code.
private struct FilterTextEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FilterTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.string = text
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.setAccessibilityLabel(L10n.tr("Custom filters"))
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FilterTextEditor
        init(_ parent: FilterTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }
    }
}

/// Takes the keys once it is in the sheet's window.
final class FilterTextView: NSTextView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // After SwiftUI has laid the sheet out: it gives the keys to its own first field otherwise.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
            self.scrollRangeToVisible(self.selectedRange())
        }
    }
}
