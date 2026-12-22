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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear(perform: openRequested)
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
        selectedID = id
    }

    private func selectList(_ tabs: Bool) {
        query = ""
        showingTabs = tabs
        selectedID = nil
        if tabs, let current = store.selectedTabID, store.isPinned(current),
           let item = store.item(current), PinnedTabShortcut.accepts(item) {
            selectedID = PinnedTabShortcut.actionID(for: current)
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

    private func conflicts(of a: KeyAction) -> [KeyAction] {
        guard let s = a.primary else { return [] }
        // A key shared with a command cards hide while they are off is no conflict (TabGroupEdits.offers).
        let cards = store.settings.folderCards
        return bindings.actions.filter { $0.id != a.id && $0.shortcuts.contains(s) && TabGroupEdits.offers(action: $0.id, cards: cards) }
    }

    private var tabTargets: [PinnedTabShortcut] {
        let assigned = Dictionary(uniqueKeysWithValues: bindings.tabActions.map { ($0.id, $0.shortcuts) })
        return PinnedTabShortcut.targets(in: store.orderedSpaces, assigned: assigned, tabs: store.tabs(under:))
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
                let prompt = showingTabs ? L10n.tr("Search tabs, spaces or shortcuts") : L10n.tr("Type a feature name or shortcut (like “Command E”)")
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
                    if showingTabs {
                        tabRows(tabs)
                    } else {
                        ForEach(visible, id: \.title) { group in
                            heading(group.title)
                            ForEach(Array(group.actions.enumerated()), id: \.element.id) { i, a in
                                row(a)
                                if i < group.actions.count - 1 { SettingsCardDivider().padding(.horizontal, 14) }
                            }
                        }
                    }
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

    @ViewBuilder private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: Design.TypeSize.body, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 16).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        Rectangle().fill(Color.settingsHairline).frame(height: 1)
    }

    @ViewBuilder private func tabRows(_ tabs: [PinnedTabShortcut]) -> some View {
        let matches = tabs.filter { $0.matches(query) }
        if matches.isEmpty {
            Text(tabs.isEmpty ? L10n.tr("Pin a tab or add a favorite to give it a shortcut.") : L10n.tr("No matching tabs"))
                .font(.system(size: Design.TypeSize.body)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(24).frame(maxWidth: .infinity)
        }
        ForEach(PinnedTabShortcut.Kind.allCases, id: \.self) { kind in
            let group = matches.filter { $0.kind == kind }
            if !group.isEmpty {
                heading(kind.title)
                ForEach(group) { tab in
                    row(tabAction(tab), tab: tab)
                    if group.last?.id != tab.id { SettingsCardDivider().padding(.horizontal, 14) }
                }
            }
        }
    }

    private func tabAction(_ tab: PinnedTabShortcut) -> KeyAction {
        KeyAction(id: tab.id, name: tab.title, section: .none, shortcuts: tab.shortcuts, inCommandBar: false)
    }

    /// The list's key chips: dark in dark mode, as Arc's (#2156, CraCore ShortcutChipStyle).
    private var chip: ShortcutChipStyle { ShortcutChipStyle.style(dark: colorScheme == .dark) }
    private static func color(_ t: ShortcutChipStyle.Tone) -> Color { Color(white: t.white, opacity: t.alpha) }

    private func row(_ a: KeyAction, tab: PinnedTabShortcut? = nil) -> some View {
        let selected = a.id == selectedID
        return Button { selectedID = a.id } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tab?.title ?? L10n.lookup(a.name)).font(.system(size: Design.TypeSize.body)).lineLimit(1)
                    if let tab, !tab.subtitle.isEmpty {
                        Text(tab.subtitle).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(a.shortcuts.isEmpty ? "---" : a.shortcuts.map(\.display).joined(separator: " "))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Self.color(chip.keys))
                    .frame(width: 64, height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Self.color(chip.fill)))
                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(Self.color(chip.edge), lineWidth: 1))
            }
            .padding(.horizontal, 24)
            .frame(height: Self.rowHeight)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color(nsColor: SettingsPalette.selectedRow) : Color.clear)
                .padding(.horizontal, 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Detail

    private func detail(_ tab: PinnedTabShortcut?) -> some View {
        let a = showingTabs ? tab.map(tabAction) : selectedID.flatMap { bindings.action($0) }
        let caps = ShortcutDetailCaps(selected: a != nil, chord: a?.primary)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Array(caps.glyphs.enumerated()), id: \.offset) { index, cap in
                    BigKeyCap(glyph: cap, dim: caps.dimmed)
                        .onAppear { ShortcutsDetailProbe.set(index, cap) }
                        .onChange(of: cap) { _, updated in ShortcutsDetailProbe.set(index, updated) }
                        .onDisappear { ShortcutsDetailProbe.remove(index) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ShortcutsDetailProbe.setWidth($0) }
            .onDisappear { ShortcutsDetailProbe.clear() }
            Text(tab?.title ?? a.map { L10n.lookup($0.name) } ?? (showingTabs ? L10n.tr("Pinned Tabs & Favorites") : L10n.tr("Custom Shortcuts")))
                .font(.system(size: Design.TypeSize.rowTitle, weight: .semibold)).lineLimit(2)
                .padding(.top, 22)
            if let tab, !tab.subtitle.isEmpty {
                Text(tab.subtitle).font(.system(size: Design.TypeSize.tooltip)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 3)
            }
            Text(description(a, tab: tab))
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let a, tab?.kind != .unavailable {
                ShortcutRecorder(action: a).padding(.top, 14)
                let c = conflicts(of: a)
                if !c.isEmpty {
                    Text((c.count == 1 ? L10n.tr("This shortcut conflicts with another shortcut: ") : L10n.tr("This shortcut conflicts with other shortcuts: "))
                         + c.map { L10n.lookup($0.name) }.joined(separator: ", "))
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                if !a.shortcuts.isEmpty { priority(a) }
            }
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
            return L10n.tr("Jump to this tab from any space. Record a shortcut with Command or Control.")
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
                if glyph == "☺" { Image(systemName: "face.smiling").font(.system(size: 26, weight: .semibold)) }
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

/// Records a new shortcut: click it, then press the new keys; Esc cancels, ⌫ removes the shortcut.
struct ShortcutRecorder: View {
    let action: KeyAction
    @Environment(KeyBindingRegistry.self) private var bindings
    @Environment(SidebarStore.self) private var store
    @State private var recording = false
    @State private var monitor: Any?
    @State private var warning: String?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? L10n.tr("Press keys…") : (action.shortcuts.isEmpty ? L10n.tr("Record Shortcut") : L10n.tr("Change Shortcut")))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(recording ? Color.settingsAccent : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: SettingsMetrics.controlHeight)
                .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.primary.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(recording ? Color.settingsAccent : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.tr("Click, then press the new shortcut. Esc cancels, ⌫ removes it."))
        .onChange(of: action.id) { _, _ in stop(); warning = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === bindings.recordingWindow { stop() }
        }
        .onDisappear { stop() }
        if let warning {
            Text(warning).font(.system(size: Design.TypeSize.tooltip)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }

    private func start() {
        warning = nil
        bindings.recordingWindow = NSApp.keyWindow ?? NSApp.currentEvent?.window
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let window = e.window, window === bindings.recordingWindow else {
                stop()
                return e
            }
            handle(e)
            return nil
        }
    }

    private func stop() {
        if recording { bindings.recordingWindow = nil }
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }

    private func handle(_ e: NSEvent) {
        switch Shortcut.recordingStep(keyCode: e.keyCode, modifiers: e.modifierFlags.rawValue) {
        case .cancel: warning = nil; stop(); return                         // esc
        case .clear: bindings.setShortcuts([], for: action.id); stop(); return  // ⌫ / ⌦
        case .record: break                                                 // ⇧⎋ and the like too (#855)
        }
        let isTab = PinnedTabShortcut.tabID(for: action.id) != nil
        let recorded = Shortcut.from(event: e)
        if isTab, let issue = PinnedTabShortcut.recordingIssue(key: recorded?.key, modifiers: e.modifierFlags.rawValue) {
            switch issue {
            case .missingModifier: warning = L10n.tr("Include Command or Control in your shortcut.")
            case .unsupportedKey: warning = L10n.tr("Cra couldn’t record this key. Try another key.")
            }
            return
        }
        guard let s = recorded else { return }
        warning = nil
        if let conflict = bindings.tabConflict(s, for: action.id) {
            if let id = PinnedTabShortcut.tabID(for: conflict.id) {
                if let item = store.item(id), store.isPinned(id), PinnedTabShortcut.accepts(item) {
                    warning = L10n.tr("“\(item.displayTitle)” already uses this shortcut.")
                } else {
                    warning = L10n.tr("Remove this shortcut from Unavailable Tabs to use it here.")
                }
            } else {
                warning = L10n.tr("“\(L10n.lookup(conflict.name))” already uses this shortcut.")
            }
            stop()
            return
        }
        if isTab, let title = bindings.menuConflict(s, in: NSApp.mainMenu) {
            warning = L10n.tr("“\(title)” already uses this shortcut.")
            stop()
            return
        }
        bindings.setShortcuts([s], for: action.id)
        stop()
    }
}

/// One-line descriptions for the detail column (Dia: "Create a new tab.").
@MainActor
enum ShortcutDescriptions {
    static func text(for a: KeyAction) -> String {
        if let description = LiveFolderPluginStore.shared.entry(forCommand: a.id)?.package.manifest.command?.description { return description }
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
