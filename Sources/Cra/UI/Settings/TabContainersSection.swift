import SwiftUI

/// Settings ▸ Profiles ▸ Tab Containers (#1535): each container's colour and name, Remove, and Add Container. A tab goes in
/// one from its menu (Move to Container ▸); removing one puts its tabs back in their space's profile and deletes its
/// cookies and site data at the next launch.
struct TabContainersSection: View {
    @Environment(SidebarStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsHeader("Tab Containers")
            Text("A tab in a container keeps its own cookies and site data, so you can be signed in to two accounts of one site side by side. Right-click a tab and choose Move to Container.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsCard {
                ForEach(Array(store.tabContainers.enumerated()), id: \.element.id) { i, c in
                    if i > 0 { SettingsCardDivider() }
                    row(c)
                }
                if !store.tabContainers.isEmpty { SettingsCardDivider() }
                SettingsCardRow {
                    Button("Add Container") {
                        let used = Set(store.tabContainers.map(\.color))
                        store.addContainer(name: "Container \(store.tabContainers.count + 1)",
                                           color: TabContainer.Color.allCases.first { !used.contains($0) } ?? .blue)
                    }
                } trailing: { EmptyView() }
            }
        }
    }

    private func row(_ c: TabContainer) -> some View {
        SettingsCardRow {
            HStack(spacing: 8) {
                Menu {
                    ForEach(TabContainer.Color.allCases, id: \.self) { color in
                        Button { var e = c; e.color = color; store.updateContainer(e) } label: {
                            Label { Text(color.title) } icon: { Image(nsImage: SidebarMenus.containerDot(color)) }
                        }
                    }
                } label: {
                    Circle().fill(Color(nsColor: NSColor(hex: c.color.hex))).frame(width: 12, height: 12)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Colour")
                TextField("Name", text: Binding(get: { c.name }, set: { var e = c; e.name = $0; store.updateContainer(e) }))
                    .textFieldStyle(.plain).font(.system(size: 13))
            }
        } trailing: {
            Button("Remove") { store.removeContainer(c.id) }
                .help("Its tabs go back to their space’s profile; its cookies and site data are deleted.")
        }
    }
}
