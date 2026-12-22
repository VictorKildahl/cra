import SwiftUI

struct QuickActionsView: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing: String?
    @State private var alias = ""
    @State private var url = ""
    @State private var kind: QuickAction.Kind = .url
    @State private var script = QuickActionInvocation.template
    @State private var error: String?
    @FocusState private var aliasFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Quick Actions")).font(.system(size: 13, weight: .bold))
                    Text(L10n.tr("Type an alias and any arguments in the command bar, then press Return."))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .light))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.tr("Close"))
                .keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField(L10n.tr("Alias"), text: $alias).frame(width: 100).focused($aliasFocused)
                Picker(L10n.tr("Destination"), selection: $kind) {
                    ForEach(QuickAction.Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Spacer(minLength: 0)
                if editing != nil {
                    Button(L10n.tr("Cancel")) { edit(nil) }
                }
                Button(editing == nil ? L10n.tr("Add") : L10n.tr("Save")) {
                    let action: QuickAction = kind == .url ? .url(url) : .javaScript(script)
                    error = store.saveQuickAction(alias: alias, action: action, replacing: editing)
                    if error == nil { edit(nil) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(alias.isEmpty || (kind == .url ? url : script).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if kind == .url {
                TextField("https://example.com/team", text: $url).accessibilityLabel(L10n.tr("URL"))
            } else {
                CodeEditor(text: $script)
                    .frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel(L10n.tr("Quick Action JavaScript"))
                Text(L10n.tr("args: words after the alias · currentURL: page URL or null\nReturn an HTTP(S) URL, or null to search normally."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(store.quickActions.entries.keys.sorted(), id: \.self) { name in
                        HStack {
                            Text(name).frame(width: 100, alignment: .leading)
                            Text(summary(name)).foregroundStyle(.secondary)
                            Spacer()
                            Button { edit(name) } label: { Image(systemName: "pencil") }
                                .accessibilityLabel(L10n.tr("Edit \(name)"))
                            Button {
                                store.removeQuickAction(name)
                                if editing == name { edit(nil) }
                            } label: { Image(systemName: "minus.circle.fill") }
                            .accessibilityLabel(L10n.tr("Remove \(name)"))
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
                if store.quickActions.entries.isEmpty {
                    Text(L10n.tr("Add an alias above. Quick Actions stay on this Mac."))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .settingsLabelLines("Quick Actions empty", fontSize: 12)
                }
            }
        }
        .padding(24)
        .frame(width: 508)
        .onChange(of: kind) { _, _ in error = nil }
    }

    private func summary(_ name: String) -> String {
        switch store.quickActions.entries[name] {
        case .url(let url)?: return url
        case .javaScript?: return "JavaScript"
        case nil: return ""
        }
    }

    private func edit(_ name: String?) {
        editing = name
        alias = name ?? ""
        let action = name.flatMap { store.quickActions.entries[$0] }
        kind = action?.kind ?? .url
        if case .url(let saved)? = action { url = saved } else { url = "" }
        if case .javaScript(let saved)? = action { script = saved } else { script = QuickActionInvocation.template }
        error = nil
        aliasFocused = true
    }
}
