import SwiftUI

/// Settings ▸ Links ▸ Apps…: the sites installed as apps with File ▸ Install Page as App… (Discussion #470), each with
/// Open and Remove. Not in Arc. Removing one takes its window, its Dock icon and its launcher in Applications ▸ Cra Apps.
struct InstalledAppsView: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private var installed: InstalledApps { InstalledApps.shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Apps")).font(.system(size: 13, weight: .bold))
                    Text(L10n.tr("Sites you installed as apps, each with its own window and Dock icon."))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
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
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(installed.apps) { app in row(app) }
                }
                .padding(.vertical, 20)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if installed.apps.isEmpty {
                    Text(L10n.tr("Use File ▸ Install Page as App… on any site to give it a window and Dock icon of its own."))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            Text(L10n.tr("Apps open on the profile you installed them from, so you stay signed in. Their launchers are in Applications ▸ Cra Apps."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 24)
        .frame(width: 508, height: 440)
        .onAppear { installed.reload(store: store) }
    }

    private func row(_ app: InstalledApps.App) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(app.app.name).font(.system(size: 13))
                Text(URL(string: app.app.startURL)?.host ?? app.app.startURL).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(L10n.tr("Open")) { installed.open(app) }
            Button { installed.remove(app) } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 13))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.background, .secondary)
            }
            .buttonStyle(.plain)
            .help(L10n.tr("Remove the app"))
            .accessibilityLabel(L10n.tr("Remove"))
        }
        .padding(.trailing, 8)
    }
}
