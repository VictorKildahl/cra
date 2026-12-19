import SwiftUI

/// Settings ▸ Tabs & Links ▸ Containers (#1535): each container's colour and name, Remove, and Add Container. Not Arc's:
/// Firefox's and Ardia's tab containers, on from the start with Firefox's four (Victor, 14 Dec 2026), one list for every
/// profile, so a page of its own beside the other tab settings, as Firefox keeps them, not inside each profile's card.
/// A tab goes in one from its menu (Move to Container ▸); Clear Data… opens Chrome's Delete browsing data in a tab in that
/// container, which deletes its cookies and site data at once and keeps it; removing one puts its tabs back in their
/// space's profile and deletes its cookies and site data at the next launch. Only spaces on Default have containers, as a
/// space uses a profile or containers, never both (Discussion #1749).
struct ContainersPage: View {
    @Environment(SidebarStore.self) private var store
    let actions: SettingsActions

    var body: some View {
        SettingsCardPane {
            SettingsBlurb("A tab in a container keeps its own cookies and site data, so you can be signed in to two accounts of one site side by side. Right-click a tab and choose Move to Container; links and pop-ups it opens stay in its container. To open a space’s new tabs in one, right-click the space and choose Default Container. Containers work in spaces on the Default profile; a space on another profile keeps that profile’s sign-ins and has none.")
            // #2047, not in Arc (whose tabs had none): off, the menus offer no containers and new tabs ignore a space's
            // default one. Tabs already in a container stay in it, and their menu keeps the row to take them out.
            SettingsFeatureCard {
                SettingsToggleRow("Use tab containers",
                                  detail: "Offer containers in tab and space menus.",
                                  isOn: Binding(get: { store.settings.tabContainersEnabled },
                                                set: { store.settings.tabContainersEnabled = $0 }))
            }
            .padding(.top, 16)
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
            .settingsSearchTarget("Tab Containers")
            .padding(.top, 16)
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
                    // An image, not a SwiftUI shape: a borderless menu on macOS draws no shape as its label.
                    Image(nsImage: SidebarMenus.containerDot(c.color, size: 14))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Colour")
                TextField("Name", text: Binding(get: { c.name }, set: { var e = c; e.name = $0; store.updateContainer(e) }))
                    .textFieldStyle(.plain).font(.system(size: 13))
            }
        } trailing: {
            HStack(spacing: 8) {
                Button("Clear Data…") { actions.clearContainerData(c.id) }
                    .help("Choose what to delete from this container, such as its cookies and cached files. The container and its tabs stay.")
                Button("Remove") { store.removeContainer(c.id) }
                    .help("Its tabs go back to their space’s profile; its cookies and site data are deleted.")
            }
        }
    }
}
