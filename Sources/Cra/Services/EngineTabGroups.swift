import CraEngine
import Foundation

/// Tab groups an extension makes in the engine (chrome.tabs.group: Claude in Chrome's, while it works) as groups in the
/// sidebar on Open folders on cards. CraCore's `EngineTabGroup` decides where a group goes and what a later change from
/// the engine does to it; this applies that to the store. The engine's group ids live here, in memory only, so after a
/// relaunch a group shown before is the person's, and keeps only its extension's icon (GroupIcon). On an engine that takes
/// edits, what the person changes in the sidebar goes back to it, one turn after the change; on an older one it stays in
/// Cra's sidebar.
@MainActor
final class EngineTabGroups {
    static let shared = EngineTabGroups()

    /// The sidebar group shown for each engine group, by the engine's group id.
    private var links: [String: EngineTabGroup.Link] = [:]
    private var store: SidebarStore?
    private var tabID: (CraBrowser) -> UUID? = { _ in nil }
    private var page: (UUID) -> CraBrowser? = { _ in nil }
    /// Whether the engine tells of its groups: one built with the bridge's tab group handler, not an older one.
    private(set) var engineHasHandler = false
    /// Whether the engine takes the person's changes to a group: one built with `editTabGroup`, not an older one.
    private let engineTakesEdits = CraEngineRuntime.responds(
        to: #selector(CraEngineRuntime.editTabGroup(_:title:color:addingPages:removingPages:)))
    /// The groups of cra://debug?engineGroup= with edits=1, which take edits on any engine.
    let standIn = EngineTabGroupStandIn()
    private var lookScheduled = false

    /// Hears of the engine's groups where the engine tells of them, and of each change to the sidebar. `tabID` finds a
    /// page's tab, and `page` a tab's page. On an engine without the handler nothing calls `changed`.
    func install(store: SidebarStore, tabID: @escaping (CraBrowser) -> UUID?, page: @escaping (UUID) -> CraBrowser?) {
        self.store = store
        self.tabID = tabID
        self.page = page
        store.onChange.append { [weak self] in self?.scheduleLook() }
        // Sync put the sidebar together anew: nobody moved a tab here, so the look that follows sends nothing of it.
        NotificationCenter.default.addObserver(forName: SidebarStore.documentReplaced, object: store, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.sidebarReplaced() }
        }
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setExtensionTabGroupHandler(_:))) else { return }
        engineHasHandler = true
        CraEngineRuntime.setExtensionTabGroupHandler { id, title, color, pages in
            MainActor.assumeIsolated {
                let groups = EngineTabGroups.shared
                groups.changed(id, EngineTabGroup.Event(title: title, color: color, tabs: pages.compactMap(groups.tabID),
                                                        maker: Self.maker(of: id)))
            }
        }
    }

    /// The id of the extension that made the engine group `id`: nil once the group closed, and on an engine built before
    /// -11, which doesn't note it.
    private static func maker(of id: String) -> String? {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.extensionThatMadeTabGroup(_:))) else { return nil }
        return CraEngineRuntime.extensionThatMadeTabGroup(id)
    }

    /// The engine group `id` changed, or closed when `event` has no tabs. cra://debug?engineGroup= calls it as the
    /// engine's handler does.
    func changed(_ id: String, _ event: EngineTabGroup.Event) {
        guard let store else { return }
        let item: (UUID) -> SidebarItem? = { store.item($0) }
        let cards = store.settings.folderCards
        guard let link = links[id] else {
            let titles: (UUID) -> Set<String> = { sid in
                Set(store.items.values.compactMap { $0.isFolder && store.spaceID(ofItem: $0.id) == sid ? $0.title : nil })
            }
            guard let made = EngineTabGroup.make(event, cards: cards, item: item, takesGroups: { !store.isStandalone(space: $0) },
                                                 folderTitles: titles) else { return }
            let group = store.createFolder(named: made.name, in: made.parent, index: made.index).id
            store.setGroupColor(made.color, for: group)
            store.setGroupMaker(made.maker, for: group)
            store.moveItems(made.tabs, to: group, index: nil)
            var linked = made.link(group: group, event: event)
            // As the store saved them, so the next change tells the person's name and color from Cra's.
            linked.title = store.item(group)?.title
            linked.color = store.item(group)?.groupColor
            links[id] = engineTakesEdits || standIn.holds(id) ? EngineTabGroup.shared(linked, event: event) : linked
            return
        }
        let linked = Set(links.values.map(\.group))
        let before = links.mapValues { EngineTabGroup.inside($0, linked: linked, item: item) }
        let update = EngineTabGroup.update(event, link: link, cards: cards, item: item, hasPage: { page($0) != nil })
        var after = update.link
        if let name = update.rename {
            store.rename(link.group, to: name)
            after?.title = store.item(link.group)?.title
        }
        if let color = update.recolor {
            store.setGroupColor(color, for: link.group)
            after?.color = store.item(link.group)?.groupColor
        }
        if let parent = store.item(link.group)?.parentID, var at = store.item(parent)?.children.firstIndex(of: link.group) {
            for t in update.moveOut {
                at += 1
                store.moveItem(t, to: parent, index: at)
            }
        }
        if !update.moveIn.isEmpty { store.moveItems(update.moveIn, to: link.group, index: nil) }
        // The engine's group closed: what the sidebar group still holds stays loose in its place, as chrome.tabs.ungroup
        // of every tab leaves the tabs in Chrome.
        if update.separate { store.separateTabs(link.group) }
        links[id] = after
        let linkedNow = Set(links.values.map(\.group))
        for (other, held) in links where other != id {
            links[other] = EngineTabGroup.landed(held, before: before[other] ?? [], linked: linkedNow, item: item)
        }
    }

    /// Whether the color of the sidebar group `group` goes to the extension that made it, as the person's.
    func sharesColor(of group: UUID) -> Bool { links.values.contains { $0.group == group && $0.shared != nil } }

    private func sidebarReplaced() {
        guard let store else { return }
        let linked = Set(links.values.map(\.group))
        links = links.mapValues {
            EngineTabGroup.restarted($0, linked: linked, item: { store.item($0) }, hasPage: hasLivePage)
        }
    }

    /// Whether `tab` has a page the engine can put in a group.
    private func hasLivePage(_ tab: UUID) -> Bool { page(tab).map { $0.isCreated && !$0.isClosed } ?? false }

    /// `tab`'s page was made, loads or closed, which is no change to the sidebar: a tab in a group joins the engine's once
    /// it has a page.
    func pageUpdated(_ tab: UUID) {
        guard !links.isEmpty else { return }
        if page(tab) == nil { links = links.mapValues { EngineTabGroup.pageClosed(tab, link: $0) } } else { scheduleLook() }
    }

    /// In a turn of its own, once for all the steps of a change: a change to the sidebar can come from inside an engine
    /// callback, and Chromium stops at a tab strip changed in the middle of another change to it.
    private func scheduleLook() {
        guard !lookScheduled, links.values.contains(where: { $0.shared != nil }) else { return }
        lookScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.lookScheduled = false
            self?.look()
        }
    }

    /// Sends the engine what the person changed in each group's sidebar group since the last look.
    private func look() {
        guard let store else { return }
        let linked = Set(links.values.map(\.group))
        var edits: [(id: String, edit: EngineTabGroup.Edit, before: EngineTabGroup.Link)] = []
        for (id, before) in links {
            let (edit, after) = EngineTabGroup.look(before, linked: linked, cards: store.settings.folderCards, item: { store.item($0) },
                                                    hasPage: hasLivePage)
            links[id] = after
            if let edit { edits.append((id, edit, before)) }
        }
        // Joins first: a tab moved from one group to another leaves the first as it joins, one change to the extension.
        for (id, edit, before) in edits.sorted(by: { ($0.edit.add.isEmpty ? 1 : 0, $0.id) < ($1.edit.add.isEmpty ? 1 : 0, $1.id) }) {
            guard let after = links[id] else { continue }
            links[id] = EngineTabGroup.answered(edit, before: before, after: after, tabs: send(edit, to: id))
        }
    }

    /// The group's tabs after `edit`; nil when the engine doesn't know the group.
    private func send(_ edit: EngineTabGroup.Edit, to id: String) -> [UUID]? {
        if standIn.holds(id) { return standIn.edit(id, edit, changed: changed) }
        guard engineTakesEdits else { return nil }
        return CraEngineRuntime.editTabGroup(id, title: edit.title, color: edit.color.map { NSNumber(value: $0) },
                                             addingPages: edit.add.compactMap(page), removingPages: edit.remove.compactMap(page))?
            .compactMap(tabID)
    }

    /// For cra://debug?engineGroups=: "handler=yes|no", then each engine group shown, "<name> color=<color>
    /// in=<section or group>[<index>] tabs=<title>,…", sorted, " | " between, or "none".
    func readout() -> String {
        let handler = "handler=\(engineHasHandler ? "yes" : "no")"
        guard let store else { return "\(handler) no store" }
        let rows = links.values.map { link -> String in
            guard let group = store.item(link.group), let parent = group.parentID.flatMap(store.item) else { return "removed" }
            let section: String
            switch parent.container {
            case .today?: section = "today"
            case .pinned?: section = "pinned"
            case .favorites?: section = "favorites"
            case nil: section = parent.displayTitle
            }
            let index = parent.children.firstIndex(of: group.id) ?? -1
            let tabs = group.children.compactMap(store.item).map(\.displayTitle).joined(separator: ",")
            return "\(group.displayTitle) color=\((group.groupColor ?? .neutral).rawValue) in=\(section)[\(index)] tabs=\(tabs)"
        }
        return "\(handler) " + (rows.isEmpty ? "none" : rows.sorted().joined(separator: " | "))
    }
}
