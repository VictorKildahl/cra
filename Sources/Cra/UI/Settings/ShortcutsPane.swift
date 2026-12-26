import AppKit
import SwiftUI

/// Arc's Shortcuts tab (Arc 1.172.2, GitHub #372): "Start with the basics" and a button for the Essential Shortcuts,
/// a card with a search field (an action's name, or its keys as words: "command e") over one flat list of actions
/// with their keys on white caps, and a column on the right with the chosen action's keys as big caps, its name
/// and what it does, who gets its keys when a page wants them too (#374), "Reset Shortcut to Default" and a "…" menu.
struct ShortcutsPane: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(KeyBindingRegistry.self) private var bindings
    @Environment(SidebarStore.self) private var store
    @State private var query = ""
    @State private var selectedID: String?
    @State private var showingTabs = false
    @State private var recorder = ShortcutRecorder()
    /// When the big key's face came alive, nil while it's still.
    @State private var faceStart: Date?
    @Environment(\.colorScheme) private var colorScheme

    private static let listWidth: CGFloat = 340
    private static let rowHeight: CGFloat = 48

    var body: some View {
        let tabs = showingTabs ? tabTargets : []
        VStack(spacing: 30) {
            basics
            HStack(alignment: .top, spacing: 16) {
                list(tabs)
                detail(tabs.first { $0.id == selectedID })
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, SettingsMetrics.paneInset)
        .padding(.top, SettingsMetrics.paneTop)
        .padding(.bottom, SettingsMetrics.paneBottom)
        // Arc's width, in the middle of the window, which is wider for the tabs with a list of pages (#2156).
        .frame(maxWidth: SettingsMetrics.pageWidth, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ShortcutsDetailProbe.pane = $0 }
        .frame(maxWidth: .infinity)
        .onAppear {
            openRequested()
            ShortcutsDetailProbe.record = { id in
                showingTabs = PinnedTabShortcut.tabID(for: id) != nil
                record(id)
            }
            faceStart = nav.smiley.plays(reduceMotion: ReduceMotion.isOn) ? Date() : nil
        }
        .onDisappear {
            recorder.stop()
            ShortcutsDetailProbe.record = nil
        }
        .onChange(of: nav.shortcut) { _, id in if id != nil { openRequested() } }
        .onChange(of: nav.highlight) { _, title in if title != nil { openRequested() } }
    }

    /// Use Both's "Edit the shortcut" opens the pane on its action.
    private func openRequested() {
        guard let id = nav.shortcut else {
            if nav.highlight == "Pinned Tabs & Favorites" { selectList(true) }
            return
        }
        nav.shortcut = nil
        query = ""
        showingTabs = PinnedTabShortcut.tabID(for: id) != nil
        choose(id)
    }

    private func choose(_ id: String?) {
        recorder.stop()
        recorder.warning = nil
        selectedID = id
    }

    private func record(_ id: String) {
        choose(id)
        recorder.start(id, in: bindings) { tab in
            guard let item = store.item(tab), store.isPinned(tab), PinnedTabShortcut.accepts(item) else { return nil }
            return item.displayTitle
        }
    }

    private func selectList(_ tabs: Bool) {
        query = ""
        showingTabs = tabs
        choose(nil)
        if tabs, let current = store.selectedTabID, store.isPinned(current),
           let item = store.item(current), PinnedTabShortcut.accepts(item) {
            choose(PinnedTabShortcut.actionID(for: current))
        }
    }

    // MARK: Basics

    private var basics: some View {
        HStack(spacing: 8) {
            Text(L10n.tr("Start with the basics")).font(.system(size: 13)).foregroundStyle(.secondary)
            Button { actions.essentialShortcuts() } label: {
                Label(L10n.tr("Learn the Essential Shortcuts"), systemImage: "command.circle.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.settingsAccent))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.14)))
        .frame(maxWidth: .infinity)
    }

    // MARK: List

    /// Every action but Help's, by name; the ones the user changed first, as Arc's "Customized Shortcuts".
    private var visible: [(title: String, actions: [KeyAction])] {
        // The commands of cards only while Open folders on cards is on (TabGroupEdits.offers).
        let cards = store.settings.folderCards
        let all = bindings.actions.filter {
            $0.section != .help && TabGroupEdits.offers(action: $0.id, cards: cards)
                && ShortcutSearch.matches(query, name: $0.name, shortcuts: $0.shortcuts)
        }
            .sorted { L10n.lookup($0.name).localizedCaseInsensitiveCompare(L10n.lookup($1.name)) == .orderedAscending }
        let customized = all.filter { bindings.isOverridden($0.id) }
        let rest = all.filter { !bindings.isOverridden($0.id) }
        return [(L10n.tr("Customized Shortcuts"), customized), (L10n.tr("Default Shortcuts"), rest)].filter { !$0.1.isEmpty }
    }

    /// Who shares keys with whom. A key shared with a command cards hide while they are off is no conflict
    /// (TabGroupEdits.offers).
    private var conflicts: ShortcutConflicts {
        let cards = store.settings.folderCards
        return ShortcutConflicts(bindings.actions.filter { TabGroupEdits.offers(action: $0.id, cards: cards) }
            .map { ($0.id, L10n.lookup($0.name), $0.shortcuts) })
    }

    private var tabTargets: [PinnedTabShortcut] {
        let assigned = Dictionary(uniqueKeysWithValues: bindings.tabActions.map { ($0.id, $0.shortcuts) })
        return PinnedTabShortcut.targets(in: store.orderedSpaces.filter { !store.isLocked(space: $0.id) }, assigned: assigned, tabs: store.tabs(under:))
    }

    private func list(_ tabs: [PinnedTabShortcut]) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { showingTabs }, set: selectList)) {
                Text(L10n.tr("Commands")).tag(false)
                Text(L10n.tr("Pinned Tabs & Favorites")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().padding(10)
            .accessibilityLabel(L10n.tr("Shortcut Type"))
            .settingsSearchTarget("Pinned Tabs & Favorites")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary)
                let prompt = showingTabs ? L10n.tr("Search tabs, spaces or shortcuts") : L10n.tr("Type a feature name or shortcut (like “⌘E”)")
                TextField("", text: $query, prompt: Text(prompt).foregroundStyle(.secondary))
                    .textFieldStyle(.plain).font(.system(size: 13))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(Color.primary.opacity(0.08))
            SettingsScrollView {
                LazyVStack(spacing: 0, pinnedViews: []) {
                    if showingTabs { tabRows(tabs) } else { commandRows }
                }
            }
            .id(showingTabs)
        }
        .frame(width: Self.listWidth)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).fill(Color(nsColor: SettingsPalette.card)))
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).strokeBorder(Color.settingsHairline, lineWidth: 1))
    }

    @ViewBuilder private var commandRows: some View {
        let conflicts = conflicts
        let groups = visible
        ForEach(groups, id: \.title) { group in
            heading(group.title, first: group.title == groups.first?.title)
            // A row is its section's own: one that moved to the other kept drawing the keys it had there (#2156).
            ForEach(group.actions.map { (id: "\(group.title) \($0.id)", action: $0) }, id: \.id) { _, a in
                row(a, conflict: conflicts.conflict(of: a.id, shortcuts: a.shortcuts))
                if a.id != group.actions.last?.id { SettingsCardDivider().padding(.horizontal, 14) }
            }
        }
    }

    /// Arc's rule and space are under the first heading only; the next stands apart from the rows over it.
    @ViewBuilder private func heading(_ title: String, first: Bool) -> some View {
        Text(title).font(.system(size: Design.TypeSize.body, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 16).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.top, first ? 0 : 20)
        if first {
            Rectangle().fill(Color.settingsHairline).frame(height: 1).padding(.bottom, 10)
        }
    }

    @ViewBuilder private func tabRows(_ tabs: [PinnedTabShortcut]) -> some View {
        let matches = tabs.filter { $0.matches(query) }
        if matches.isEmpty {
            Text(tabs.isEmpty ? L10n.tr("Pin a tab or add a favorite to give it a shortcut.") : L10n.tr("No matching tabs"))
                .font(.system(size: Design.TypeSize.body)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(24).frame(maxWidth: .infinity)
        }
        let kinds = PinnedTabShortcut.Kind.allCases.filter { kind in matches.contains { $0.kind == kind } }
        ForEach(kinds, id: \.self) { kind in
            let group = matches.filter { $0.kind == kind }
            heading(kind.title, first: kind == kinds.first)
            ForEach(group) { tab in
                row(tabAction(tab), conflict: nil, tab: tab)
                if group.last?.id != tab.id { SettingsCardDivider().padding(.horizontal, 14) }
            }
        }
    }

    private func tabAction(_ tab: PinnedTabShortcut) -> KeyAction {
        KeyAction(id: tab.id, name: tab.title, section: .none, shortcuts: tab.shortcuts, inCommandBar: false)
    }

    /// The list's key chips: dark in dark mode, as Arc's (#2156, CraCore ShortcutChipStyle).
    private var chip: ShortcutChipStyle { ShortcutChipStyle.style(dark: colorScheme == .dark) }

    /// An action and its keys: a click on the row shows it at the right, one on its keys records new ones. Keys another
    /// action has too get Arc's red mark, and pointing at them says whose they are.
    private func row(_ a: KeyAction, conflict: (shortcut: KeyChord, name: String)?, tab: PinnedTabShortcut? = nil) -> some View {
        let tint = a.id == selectedID ? ShortcutChipStyle.rowTint(conflict: conflict != nil) : 0
        return Button { choose(a.id) } label: { HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab?.title ?? L10n.lookup(a.name)).font(.system(size: Design.TypeSize.body)).lineLimit(1)
                if let tab, !tab.subtitle.isEmpty {
                    Text(tab.subtitle).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if conflict != nil {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)).foregroundStyle(.red)
                    .accessibilityHidden(true)
            }
            // The key chip's place: it's a button of its own, over the row's.
            Color.clear.frame(width: 64, height: 24)
        }
        .padding(.horizontal, 24)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.settingsAccent.opacity(tint))
            .padding(.horizontal, 8).padding(.vertical, 4))
        .contentShape(Rectangle()) }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { keys(of: a, conflict: conflict, records: tab?.kind != .unavailable).padding(.trailing, 24) }
    }

    /// A tab that's gone keeps its keys on show until they are removed, but records no new ones.
    @ViewBuilder private func keys(of a: KeyAction, conflict: (shortcut: KeyChord, name: String)?, records: Bool) -> some View {
        let chip = ShortcutChip(keys: a.shortcuts.isEmpty ? "---" : a.shortcuts.map(\.display).joined(separator: " "),
                                recording: recorder.recording?.action == a.id, style: chip) {
            if records { record(a.id) } else { choose(a.id) }
        }
        .onChange(of: "\(a.shortcuts.map(\.display).joined(separator: " "))\(conflict == nil ? "" : "!")\(recorder.recording?.action == a.id ? " lit" : "")", initial: true) { _, drawn in
            ShortcutsDetailProbe.chips[a.id] = drawn
        }
        if let conflict {
            chip.arcTooltip(L10n.tr("\(conflict.shortcut.display) is already in use by “\(conflict.name)”"))
        } else {
            chip
        }
    }

    // MARK: Detail

    private func detail(_ tab: PinnedTabShortcut?) -> some View {
        let a = showingTabs ? tab.map(tabAction) : selectedID.flatMap { bindings.action($0) }
        let caps = ShortcutDetailCaps(selected: a != nil, chord: a?.primary, held: recorder.recording?.held)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Array(caps.glyphs.enumerated()), id: \.offset) { index, cap in
                    BigKeyCap(glyph: cap, dim: caps.dimmed, faceStart: faceStart)
                        .onAppear { ShortcutsDetailProbe.set(index, cap) }
                        .onChange(of: cap) { _, updated in ShortcutsDetailProbe.set(index, updated) }
                        .onDisappear { ShortcutsDetailProbe.remove(index) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ShortcutsDetailProbe.setWidth($0) }
            .onDisappear { ShortcutsDetailProbe.clear() }
            Text(tab?.title ?? a.map { L10n.lookup($0.name) } ?? (showingTabs ? L10n.tr("Pinned Tabs & Favorites") : L10n.tr("Custom Shortcuts")))
                .font(.system(size: Design.TypeSize.rowTitle, weight: .semibold)).lineLimit(2)
                // With every key let go while recording there are none, and Arc's text moves up to where they were.
                .padding(.top, caps.glyphs.isEmpty ? 10 : 22)
            if let tab, !tab.subtitle.isEmpty {
                Text(tab.subtitle).font(.system(size: Design.TypeSize.tooltip)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 3)
            }
            Text(description(a, tab: tab))
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let warning = recorder.warning {
                Text(warning).font(.system(size: Design.TypeSize.tooltip)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            if let a, !a.shortcuts.isEmpty { priority(a) }
            Spacer(minLength: 8)
            if showingTabs {
                if let a, !a.shortcuts.isEmpty {
                    Button(L10n.tr("Remove Shortcut")) { bindings.resetShortcuts(for: a.id) }
                }
            } else {
                commandButtons(a)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func description(_ a: KeyAction?, tab: PinnedTabShortcut?) -> String {
        if showingTabs {
            guard let tab else { return L10n.tr("Choose a pinned tab or favorite to switch to it from any space in Cra.") }
            if tab.kind == .unavailable {
                return L10n.tr("This shortcut is inactive. Restore the original pin or remove its shortcut to reuse these keys.")
            }
            return L10n.tr("Jump to this tab from any space. Click its keys and press a shortcut with Command or Control.")
        }
        return a.map { ShortcutDescriptions.text(for: $0) } ?? L10n.tr("Change shortcuts for your favorite actions, and even choose whether Cra or a website takes priority.")
    }

    private func commandButtons(_ a: KeyAction?) -> some View {
        HStack(spacing: 6) {
            if let a {
                Button(L10n.tr("Reset Shortcut to Default")) { bindings.resetShortcuts(for: a.id) }
                    .disabled(!bindings.isOverridden(a.id))
            } else {
                Button(L10n.tr("Reset All Shortcuts")) { bindings.resetOverrides() }
                    .disabled(bindings.tabActions.isEmpty && !bindings.actions.contains { bindings.isOverridden($0.id) })
            }
            Menu {
                Button(L10n.tr("Remove Shortcut")) { if let a { bindings.setShortcuts([], for: a.id) } }
                    .disabled(a == nil || a?.shortcuts.isEmpty == true)
                Divider()
                Button(L10n.tr("Reset All Shortcuts")) { bindings.resetOverrides() }
                Button(L10n.tr("Extension Shortcuts…")) { actions.openURL("chrome://extensions/shortcuts") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.14)))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    /// Arc 1.172.2: under a rule, a pop-up of who gets the keys when the page wants them too, and a
    /// line saying what that means. Only for an action with a shortcut.
    private func priority(_ a: KeyAction) -> some View {
        let p = bindings.priority(of: a.id)
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.settingsHairline).frame(height: 1)
                .padding(.top, 22)
            Picker(L10n.tr("Priority"), selection: Binding(get: { p }, set: { bindings.setPriority($0, for: a.id) })) {
                ForEach(ShortcutPriority.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().fixedSize()
            .padding(.top, 16)
            Text(p.subtitle)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }
}

/// The big key caps `ShortcutsPane` drew in its detail column and their row width, for `cra://debug?shortcutKeyCaps=` (#2348).
@MainActor
enum ShortcutsDetailProbe {
    private(set) static var slots: [Int: String] = [:]
    private(set) static var width: CGFloat = 0

    /// The pane's width, and how often its face came alive (#2156).
    static var pane: CGFloat = 0
    static var facePlays = 0
    /// What each row's key chip last drew: its keys, "!" with the mark, "lit" while it records.
    static var chips: [String: String] = [:]
    /// How many rings have left the chip that records now (#2156).
    static var rings = 0
    /// A click on an action's key chip.
    static var record: ((String) -> Void)?

    static func set(_ index: Int, _ glyph: String) { slots[index] = glyph }
    static func remove(_ index: Int) { slots[index] = nil }
    static func setWidth(_ value: CGFloat) { width = value }
    static func clear() { slots = [:]; width = 0 }

    static func readout(_ label: String) -> String {
        guard !slots.isEmpty else { return "shortcut key caps \(label): none" }
        let glyphs = slots.keys.sorted().compactMap { slots[$0] }.joined(separator: " ")
        return "shortcut key caps \(label): \(glyphs) width=\(Int(width.rounded()))"
    }
}

/// One of the big keys over a shortcut's name: a light cap on a darker rim, in the Mac's accent colour as Arc's (#2156).
struct BigKeyCap: View {
    let glyph: String
    var dim = false
    /// When the face came alive (ShortcutsSmileyFace).
    var faceStart: Date?

    /// The keys' colours for the accent colour now (CraCore ShortcutKeyCapColors).
    static var colors: ShortcutKeyCapColors {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return ShortcutKeyCapColors(accent: RGB(Double(accent.redComponent), Double(accent.greenComponent), Double(accent.blueComponent)))
    }

    private static func color(_ c: RGB) -> Color { Color(.sRGB, red: c.r, green: c.g, blue: c.b) }

    var body: some View {
        let keys = Self.colors
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Self.color(keys.rim))
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Self.color(keys.capTop), Self.color(keys.capBottom)], startPoint: .top, endPoint: .bottom))
                .padding(.init(top: 4, leading: 4, bottom: 8, trailing: 4))
            Group {
                if glyph == "☺" { ShortcutsSmileyFace(start: faceStart, color: Self.color(keys.glyph)) }
                else { Text(glyph).font(.system(size: glyph.count > 2 ? 20 : 30, weight: .bold)) }
            }
            .foregroundStyle(Self.color(keys.glyph))
            .offset(y: -2)
        }
        .frame(width: 64, height: 64)
        .opacity(dim ? 0.4 : 1)
        .accessibilityHidden(true)
    }
}

/// One-line descriptions for the detail column (Dia: "Create a new tab.").
@MainActor
enum ShortcutDescriptions {
    static func text(for a: KeyAction) -> String {
        if let description = LiveFolderPluginStore.shared.entry(forCommand: a.id)?.package.manifest.command?.description { return L10n.lookup(description) }
        if let t = table[a.id] { return L10n.lookup(t) }
        if a.id.hasPrefix("item"), let n = a.id.dropFirst(4).first { return L10n.tr("Switch to the \(n). item in the sidebar. A split counts as one.") }
        if a.id.hasPrefix("space"), let n = a.id.dropFirst(5).first { return L10n.tr("Switch to the \(n). space.") }
        if a.id.hasPrefix("moveTabToSpace"), let n = a.id.dropFirst(14).first { return L10n.tr("Move the current tab, or a Little Window's page, to the \(n). space and switch to it.") }
        return L10n.lookup(a.name) + "."
    }

    private static let table: [String: String] = [
        "newTab": L10n.key("Create a new tab."),
        "newWindow": L10n.key("Open a new window."),
        "newIncognitoWindow": L10n.key("Open a window that keeps no history, cookies or tabs once closed."),
        "newLittleWindow": L10n.key("Open a small, disposable window for a quick look."),
        "reopenClosedTab": L10n.key("Bring back the tab you closed last."),
        "editURL": L10n.key("Open the command bar to search or enter a URL."),
        "newFolder": L10n.key("Create a folder in the sidebar."),
        "newSpace": L10n.key("Create a new space."),
        "closeWindow": L10n.key("Close the current window."),
        "closeTab": L10n.key("Close the current tab."),
        "closeGroup": L10n.key("Close the current tab’s group and every tab in it. Pinned groups stay."),
        "capturePage": L10n.key("Take a screenshot of the page."),
        ChatGPTCommandBar.actionID: L10n.key("Compose a ChatGPT message in the Command Bar."),
        "print": L10n.key("Print the page."),
        "installApp": L10n.key("Make the page an app of its own, with its own window and Dock icon."),
        "notifyMe": L10n.key("Have Cra check the page now and then, and tell you when what you described shows up."),
        "copyURL": L10n.key("Copy the page’s URL."),
        "copyURLMarkdown": L10n.key("Copy the page’s title and URL as a Markdown link."),
        "pasteAndGo": L10n.key("Open the copied link as a new tab, or search the copied text. In a text field it just pastes."),
        "find": L10n.key("Search for text on the page."),
        "findNext": L10n.key("Jump to the next match."),
        "findPrevious": L10n.key("Jump to the previous match."),
        "toggleSidebar": L10n.key("Show or hide the sidebar."),
        "toggleToolbar": L10n.key("Show or hide the toolbar above the page."),
        "readerMode": L10n.key("Show the page’s article alone as clean text, or go back to the page."),
        "toggleDarkWebsites": L10n.key("Turn Dark websites on or off: light sites drawn dark while websites are in dark mode."),
        "toggleDarkWebsiteForSite": L10n.key("Draw the current site dark, or keep it light as it draws itself."),
        "stop": L10n.key("Stop loading the page."),
        ExitShortcut.id: ExitShortcut.summary,
        "reload": L10n.key("Reload the page."),
        "hardReload": L10n.key("Reload the page, ignoring cached content."),
        "clearCache": L10n.key("Clear the browser cache and reload the page."),
        "clearCookies": L10n.key("Clear this site’s cookies and reload the page."),
        "clearSiteData": L10n.key("Clear everything this site stores and reload the page, ignoring cached content."),
        "openPasswords": L10n.key("Open this space’s saved passwords, searched for the site you’re on."),
        "toggleDeveloperMode": L10n.key("Show the full URL and developer tools for this site."),
        "resetZoom": L10n.key("Return the page to its actual size."),
        "zoomIn": L10n.key("Make the page larger."),
        "zoomOut": L10n.key("Make the page smaller."),
        "viewSource": L10n.key("Show the page’s source."),
        "devTools": L10n.key("Open the developer tools."),
        "inspectElement": L10n.key("Open the developer tools on the Elements panel."),
        "jsConsole": L10n.key("Open the developer tools on the Console panel."),
        "pictureInPicture": L10n.key("Pop the playing video out into a floating window."),
        "addSplitView": L10n.key("Open another page beside this one."),
        "addRightSplit": L10n.key("Open another page to the right of the focused pane."),
        "addBottomSplit": L10n.key("Open another page below the focused pane."),
        "closeSplitPane": L10n.key("Close the focused split pane."),
        "separateFromSplit": L10n.key("Move the page out of the split view into its own tab."),
        "expandSplitPane": L10n.key("Give the focused split pane the window, leaving the other panes narrow."),
        "flipSplitOrientation": L10n.key("Switch the split view between side by side and stacked."),
        "nextSplitPane": L10n.key("Focus the next split pane."),
        "previousSplitPane": L10n.key("Focus the previous split pane."),
        "focusPaneLeft": L10n.key("Focus the pane to the left in the split view."),
        "focusPaneRight": L10n.key("Focus the pane to the right in the split view."),
        "focusPaneUp": L10n.key("Focus the pane above in the split view."),
        "focusPaneDown": L10n.key("Focus the pane below in the split view."),
        "nextSpace": L10n.key("Switch to the next space, or out of the Library to the first one."),
        "previousSpace": L10n.key("Switch to the previous space. On the first space, go to the last one."),
        "editTheme": L10n.key("Open the space’s theme editor: its colours, grain and light or dark."),
        "renameSpace": L10n.key("Give the current space a new name."),
        "changeProfile": L10n.key("Pick the profile the space’s sign-ins, cookies and extensions come from."),
        "deleteSpace": L10n.key("Delete the current space."),
        SpaceLockCommand.toggle: L10n.key("Lock the current space behind Touch ID or your Mac’s password, or unlock it."),
        SpaceLockCommand.remove: L10n.key("Take the lock off the current space."),
        "manageSpaces": L10n.key("Open the Library’s Spaces page: every space side by side, to reorder or edit them."),
        "pinTab": L10n.key("Pin the tab or unpin it."),
        "nextTab": L10n.key("Switch to the next tab."),
        "previousTab": L10n.key("Switch to the previous tab."),
        "recentTab": L10n.key("Open the tab switcher and cycle through recent tabs, like ⌘Tab for apps."),
        "recentTabBackward": L10n.key("Cycle backwards through recent tabs in the tab switcher."),
        "recentTabAllSpaces": L10n.key("Open the tab switcher on recent tabs from every space. Picking one goes to its space; a quick tap goes back."),
        "recentTabAllSpacesBackward": L10n.key("Cycle backwards through recent tabs from every space."),
        "clearToday": L10n.key("Archive background Today tabs. Clear again to archive the last tab if it isn’t playing."),
        "favoriteTab": L10n.key("Add the tab to the favorites grid."),
        "renameTab": L10n.key("Give the tab a name of your own."),
        "duplicateTab": L10n.key("Open a copy of the tab."),
        "openTabInLittleWindow": L10n.key("Open the tab’s page in a Little Window. The tab stays where it is."),
        "newGroupWithTab": L10n.key("Put the current tab in a new group in its place, with the group’s name ready to type."),
        "newTabInGroup": L10n.key("Open a new tab at the end of the current tab’s group or folder."),
        "resetTab": L10n.key("Return a pinned tab to its original URL."),
        "unloadTab": L10n.key("Close the open tab’s page to free memory. The tab stays, and loads again when you open it."),
        "muteTab": L10n.key("Mute or unmute the tab."),
        "pauseAllMedia": L10n.key("Pause the audio and video playing in every window, space and profile. Sleeping tabs stay asleep, and nothing starts playing again by itself."),
        "goBack": L10n.key("Go back a page."),
        "goForward": L10n.key("Go forward a page."),
        "viewArchive": L10n.key("Open the browsing history of this space’s profile."),
        "openLibrary": L10n.key("Open the Library."),
        "viewDownloads": L10n.key("Show your downloads."),
        "promoteLittleWindow": L10n.key("Move the Little Window’s or Peek’s page into the space its Open in button names."),
        "closeLittleWindows": L10n.key("Close all Little Windows."),
        "settings": L10n.key("Open Settings."),
        "editAdBlockFilters": L10n.key("Open your own ad block filters, ready to type in."),
        "shareCra": L10n.key("Copy or share a link that helps a friend move from Arc to Cra."),
        "setDefaultBrowser": L10n.key("Make Cra the default browser."),
        "importData": L10n.key("Bring tabs, spaces and extensions over from Arc or Dia."),
        "connectAgent": L10n.key("Let Claude, Codex, Cursor or another AI agent on this Mac use Cra."),
        "rebuildArcProfiles": L10n.key("Put spaces imported from Arc back on their Arc profiles, with their sign-ins and extensions."),
        "clearBrowsingData": L10n.key("Delete history, cookies and cached files with Chrome’s dialog."),
        "languageSettings": L10n.key("Choose the languages websites show their pages in, for this space’s profile."),
        "checkForUpdates": L10n.key("Look for a newer version of Cra."),
    ]
}
