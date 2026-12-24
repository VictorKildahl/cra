import SwiftUI

/// Settings ▸ Profiles' search engines, under the Search engine row (CustomSearchEngine): a row for each engine added,
/// with its name, the keyword the command bar takes Tab on, a pencil that changes both and a remove button, then a field
/// that adds one from its address with %s. The list is the app's, so every profile's card shows the same one; the
/// shown profile's own keywords count as taken. Not in Arc, which added engines on Chromium's page only (Search
/// Settings…, still there for the rest); built from its card rows.
struct CustomSearchEngineRows: View {
    let store: SidebarStore
    /// The profile whose card this is (nil is Default).
    let profileID: UUID?
    @State private var address = ""
    /// The engine the pencil opened, with its fields.
    @State private var editing: UUID?
    @State private var name = ""
    @State private var keyword = ""
    /// Why the last add or change wasn't taken, under the row it came from.
    @State private var problem: String?

    var body: some View {
        ForEach(store.settings.customSearchEngines) { engine in
            SettingsCardDivider()
            if editing == engine.id { editRow(engine) } else { row(engine) }
        }
        SettingsCardDivider()
        addRow
        SettingsCardDivider()
        SiteShortcutRows(store: store)
    }

    private func row(_ engine: CustomSearchEngine) -> some View {
        SettingsCardRow {
            HStack(spacing: 6) {
                Text(engine.name).font(.system(size: 13)).lineLimit(1)
                Text(engine.keyword).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .help(engine.address)
        } trailing: {
            Button { startEditing(engine) } label: { Image(systemName: "pencil").font(.system(size: 12)) }
                .help(L10n.tr("Change the name and the keyword"))
                .accessibilityLabel(L10n.tr("Edit \(engine.name)"))
            Button { remove(engine) } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 13))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.background, .secondary)
            }
            .help(L10n.tr("Remove"))
            .accessibilityLabel(L10n.tr("Remove \(engine.name)"))
        }
        .buttonStyle(.borderless)
    }

    private func editRow(_ engine: CustomSearchEngine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField(L10n.tr("Name"), text: $name, prompt: Text(L10n.tr("Name")))
                TextField(L10n.tr("Keyword"), text: $keyword, prompt: Text(L10n.tr("Keyword"))).frame(width: 110)
            }
            .textFieldStyle(.roundedBorder)
            .onSubmit { save(engine) }
            problemLine
            HStack {
                Text(verbatim: engine.address).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Button(L10n.tr("Cancel")) { stopEditing() }
                Button(L10n.tr("Save")) { save(engine) }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, SettingsMetrics.cardRowInset)
        .padding(.vertical, 10)
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("Add a search engine")).font(.system(size: 13))
            Text(verbatim: L10n.tr("Its address, with %s where the search words go. Every profile gets it."))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                TextField(L10n.tr("Address"), text: $address, prompt: Text(verbatim: "https://example.com/search?q=%s"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button(L10n.tr("Add"), action: add).disabled(!CustomSearchEngine.canAdd(address))
            }
            if editing == nil {
                if problem == nil, let hint = CustomSearchEngine.addHint(for: address) {
                    Text(verbatim: hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    problemLine
                }
            }
        }
        .padding(.horizontal, SettingsMetrics.cardRowInset)
        .padding(.vertical, 10)
        .settingsSearchTarget("Add a search engine")
    }

    @ViewBuilder private var problemLine: some View {
        if let problem {
            Text(problem).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        guard CustomSearchEngine.canAdd(address) else { return }
        stopEditing()
        switch SearchEngines.shared.addCustom(address, profileID: profileID, store: store) {
        case .success: address = ""
        case .failure(let reason): problem = reason.message
        }
    }

    private func startEditing(_ engine: CustomSearchEngine) {
        editing = engine.id
        name = engine.name
        keyword = engine.keyword
        problem = nil
    }

    private func stopEditing() {
        editing = nil
        problem = nil
    }

    private func save(_ engine: CustomSearchEngine) {
        if let reason = SearchEngines.shared.editCustom(engine.id, name: name, keyword: keyword, profileID: profileID, store: store) {
            problem = reason.message
        } else {
            stopEditing()
        }
    }

    private func remove(_ engine: CustomSearchEngine) {
        if editing == engine.id { stopEditing() }
        SearchEngines.shared.removeCustom(engine.id, store: store)
    }
}

/// Under them, closed until clicked: the sites Tab searches by themselves (`SiteSearch.all`), each with a pencil that
/// changes its address, as amazon.com to amazon.de, and Reset once it is changed (Discussion #2190). Not in Arc.
private struct SiteShortcutRows: View {
    let store: SidebarStore
    @State private var isExpanded = false
    /// The host of the site the pencil opened, with its field.
    @State private var editing: String?
    @State private var address = ""
    @State private var problem: String?

    var body: some View {
        Button { isExpanded.toggle() } label: {
            SettingsCardRow {
                Text(L10n.tr("Site shortcuts")).font(.system(size: Design.TypeSize.body))
            } trailing: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                    .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.tr("The sites you can search with Tab in the command bar"))
        .accessibilityValue(isExpanded ? L10n.tr("Expanded") : L10n.tr("Collapsed"))
        .settingsSearchTarget("Site shortcuts")
        if isExpanded {
            ForEach(SiteSearch.all, id: \.host) { site in
                SettingsCardDivider()
                if editing == site.host { editRow(site) } else { row(site, changed: store.settings.siteSearchAddresses[site.host]) }
            }
        }
    }

    private func row(_ site: SiteSearch, changed: String?) -> some View {
        SettingsCardRow {
            HStack(spacing: 6) {
                Text(site.name).font(.system(size: Design.TypeSize.body)).lineLimit(1)
                Text(verbatim: changed ?? site.host).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .help(changed ?? site.url)
        } trailing: {
            if changed != nil {
                Button(L10n.tr("Reset")) { store.settings.siteSearchAddresses[site.host] = nil }
                    .help(L10n.tr("Reset to default"))
                    .accessibilityLabel(L10n.tr("Reset \(site.name) to default"))
            }
            Button {
                editing = site.host
                address = changed ?? site.url
                problem = nil
            } label: { Image(systemName: "pencil").font(.callout) }
                .buttonStyle(.borderless)
                .help(L10n.tr("Change the address"))
                .accessibilityLabel(L10n.tr("Edit \(site.name)"))
        }
    }

    private func editRow(_ site: SiteSearch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L10n.tr("Address"), text: $address, prompt: Text(verbatim: site.url))
                .textFieldStyle(.roundedBorder)
                .onSubmit { save(site) }
            if let problem {
                Text(problem).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(site.name).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Button(L10n.tr("Cancel")) { editing = nil }
                Button(L10n.tr("Save")) { save(site) }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, SettingsMetrics.cardRowInset)
        .padding(.vertical, 10)
    }

    private func save(_ site: SiteSearch) {
        problem = store.settings.setSiteSearchAddress(address, forHost: site.host)?.message
        if problem == nil { editing = nil }
    }
}
