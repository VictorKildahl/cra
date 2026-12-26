import SwiftUI

/// Settings ▸ Tabs ▸ Memory ▸ "Always keep these sites active" (GitHub #458): Arc's list at
/// arc://settings/performance, drawn as Air Traffic Control's sheet is. Chrome's dialog adds a typed
/// address or a site from "Currently open sites"; here Add Site's menu offers both. Each row is the
/// address, whether its subdomains count, and a remove button. The same sheet edits Dark websites' sites kept
/// light (#1452), given its list and its words.
struct KeepActiveSitesView: View {
    /// What the sheet says: its title and subtitle, what an empty list shows and the note under the list.
    struct Copy {
        var title: String
        var subtitle: String
        var empty: String
        var footnote: String

        static let keepActive = Copy(
            title: L10n.tr("Always keep these sites active"),
            subtitle: L10n.tr("Their tabs stay in memory and keep running while hidden."),
            empty: L10n.tr("Tabs on the sites you add here are never put to sleep or frozen, however long they stay hidden."),
            footnote: "“example.com” with its subdomains also covers app.example.com, never notexample.com. The same list is at chrome://settings/performance.")
        static let keptLight = Copy(
            title: L10n.tr("Sites kept light"),
            subtitle: L10n.tr("Dark websites leaves their pages as the site draws them."),
            empty: L10n.tr("Pages on the sites you add here are never drawn dark. The Site Control Center’s Dark Website switch adds and removes the site you’re on."),
            footnote: "“example.com” with its subdomains also covers app.example.com, never notexample.com.")
    }

    @Environment(SidebarStore.self) private var store
    var list: WritableKeyPath<AppSettings, [KeepActiveSite]> = \.keepActiveSites
    var copy = Copy.keepActive
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedSite: UUID?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy.title).font(.system(size: 13, weight: .bold))
                    Text(copy.subtitle)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                addMenu
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .light)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.tr("Close"))
                .keyboardShortcut(.cancelAction)
                .padding(.leading, 24)
            }
            .frame(height: 76)
            .padding(.top, 8)
            Divider()
            sites
            Divider()
            Text(copy.footnote)
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 24)
        .frame(width: 508, height: 440)
        .onAppear { DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
        .onDisappear { store.settings[keyPath: list] = KeepActiveSite.tidied(store.settings[keyPath: list]) }
    }

    /// Chrome's two ways in: an address typed into a new row, or a site a tab has open now.
    private var addMenu: some View {
        Menu {
            Button(L10n.tr("Type an Address")) { addSite("") }
            let open = openSites
            if !open.isEmpty {
                Section(L10n.tr("Currently Open Sites")) {
                    ForEach(open, id: \.self) { host in
                        Button(host) { addSite(host) }
                    }
                }
            }
        } label: {
            Text(L10n.tr("Add Site"))
        }
        .menuStyle(.button)
        .fixedSize()
        .controlSize(.large)
    }

    private var sites: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 12) {
                    ForEach(store.settings[keyPath: list]) { site in
                        siteRow(site.id).id(site.id)
                    }
                }
                .padding(.vertical, 20)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if store.settings[keyPath: list].isEmpty {
                    Text(copy.empty)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
            }
            .onChange(of: store.settings[keyPath: list].last?.id) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func siteRow(_ id: UUID) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "globe").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField(L10n.tr("Address"), text: binding(id, \.host), prompt: Text("example.com"))
                .textFieldStyle(.roundedBorder)
                .focused($focusedSite, equals: id)
                .frame(width: 200)
            Picker(L10n.tr("Scope"), selection: binding(id, \.includesSubdomains)) {
                Text(L10n.tr("and its subdomains")).tag(true)
                Text(L10n.tr("this address only")).tag(false)
            }
            .labelsHidden()
            .frame(width: 160)
            Button { removeSite(id) } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 13))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.background, .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Remove"))
        }
    }

    /// Hosts of the open tabs that no entry covers yet, most tabs first. Incognito tabs and a locked space's aren't offered.
    private var openSites: [String] {
        var counts: [String: Int] = [:]
        for item in store.allTabs() where !store.isIncognito(item: item.id) && !store.isLocked(item: item.id) {
            // www. dropped: example.com with its subdomains covers www.example.com and the rest.
            guard let url = item.tab?.url, url.hasPrefix("http"), let host = AppSettings.siteKey(for: url),
                  !store.settings[keyPath: list].contains(where: { $0.matches(url: url) }) else { continue }
            counts[host, default: 0] += 1
        }
        return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(20).map(\.key)
    }

    private func binding<T>(_ id: UUID, _ key: WritableKeyPath<KeepActiveSite, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: list].first { $0.id == id }.map { $0[keyPath: key] } ?? KeepActiveSite(host: "")[keyPath: key] },
            set: { value in
                guard let i = store.settings[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
                var sites = store.settings[keyPath: list]
                sites[i][keyPath: key] = value
                store.settings[keyPath: list] = sites
            })
    }

    private func addSite(_ host: String) {
        let site = KeepActiveSite(host: host)
        store.settings[keyPath: list].append(site)
        if host.isEmpty { focusedSite = site.id }
    }

    private func removeSite(_ id: UUID) {
        if focusedSite == id { focusedSite = nil }
        store.settings[keyPath: list].removeAll { $0.id == id }
    }
}
