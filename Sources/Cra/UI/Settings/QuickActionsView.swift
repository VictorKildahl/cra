import SwiftUI

struct QuickActionsView: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing: String?
    @State private var alias = ""
    @State private var url = ""
    @State private var error: String?
    @FocusState private var aliasFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Quick Actions").font(.system(size: 13, weight: .bold))
                    Text("Type an alias in the command bar and press Return to open its URL.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .light))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close")
                .keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField("Alias", text: $alias).frame(width: 100).focused($aliasFocused)
                TextField("https://example.com/team", text: $url).accessibilityLabel("URL")
                if editing != nil {
                    Button("Cancel") { edit(nil) }
                }
                Button(editing == nil ? "Add" : "Save") {
                    error = store.saveQuickAction(alias: alias, url: url, replacing: editing)
                    if error == nil { edit(nil) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(alias.isEmpty || url.isEmpty)
            }
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(store.quickActions.destinations.keys.sorted(), id: \.self) { name in
                        HStack {
                            Text(name).frame(width: 100, alignment: .leading)
                            Text(store.quickActions.destinations[name] ?? "").foregroundStyle(.secondary)
                            Spacer()
                            Button { edit(name) } label: { Image(systemName: "pencil") }
                                .accessibilityLabel("Edit \(name)")
                            Button {
                                store.removeQuickAction(name)
                                if editing == name { edit(nil) }
                            } label: { Image(systemName: "minus.circle.fill") }
                            .accessibilityLabel("Remove \(name)")
                        }
                        .lineLimit(1).truncationMode(.middle)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
            // The sheet's width even while empty: an empty list took its content's width, and the line laid over it
            // came out one letter a line (#2046).
            .frame(maxWidth: .infinity)
            .frame(height: 156)
            .overlay {
                if store.quickActions.destinations.isEmpty {
                    Text("Add an alias and a URL above. Quick Actions stay on this Mac.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .settingsLabelLines("Quick Actions empty", fontSize: 12)
                }
            }
        }
        .padding(24)
        .frame(width: 508)
    }

    private func edit(_ name: String?) {
        editing = name
        alias = name ?? ""
        url = name.flatMap { store.quickActions.destinations[$0] } ?? ""
        error = nil
        aliasFocused = true
    }
}
