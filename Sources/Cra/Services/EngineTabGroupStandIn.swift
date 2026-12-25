import Foundation

/// The engine's side of the tab groups cra://debug?engineGroup=<id>&edits=1 makes, so that a scenario reaches what the
/// person's changes send on an engine without `editTabGroup`: it takes an edit and tells of the group afterwards in a
/// later turn, as the bridge does. No extension hears of it.
@MainActor
final class EngineTabGroupStandIn {
    private var groups: [String: EngineTabGroup.Event] = [:]
    private var taken = 0
    private var last = ""

    func holds(_ id: String) -> Bool { groups[id] != nil }

    /// The group `id` as its extension made or changed it; no tabs, it closed.
    func set(_ id: String, _ event: EngineTabGroup.Event) { groups[id] = event.tabs.isEmpty ? nil : event }

    func edit(_ id: String, _ edit: EngineTabGroup.Edit, changed: @escaping @MainActor (String, EngineTabGroup.Event) -> Void) -> [UUID]? {
        guard var group = groups[id] else { return nil }
        if let title = edit.title { group.title = title }
        if let color = edit.color { group.color = color }
        group.tabs = (group.tabs + edit.add).filter { !edit.remove.contains($0) }
        set(id, group)
        taken += 1
        last = " \(id) title=\(edit.title ?? "-") color=\(edit.color.map(String.init) ?? "-") in=\(edit.add.count) out=\(edit.remove.count) "
            + "tabs=\(group.tabs.count)"
        let told = group.tabs.isEmpty ? EngineTabGroup.Event(title: "", color: 0, tabs: []) : group
        DispatchQueue.main.async { changed(id, told) }
        return group.tabs
    }

    /// For cra://debug?engineGroupEdits=: how many edits came in this run, and the last one.
    func readout() -> String { "\(taken)\(last)" }
}
