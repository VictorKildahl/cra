import SwiftUI

/// Settings ▸ Advanced ▸ "Sites with their own engine" (#1203, not in Arc): the sites set to Safari's
/// engine or back to Chromium with the Site Control Center's switch (or moved by Widevine that
/// failed), each with a remove button that gives the site back to the engine Cra picks by itself.
/// Drawn as "Always keep these sites active" is. The choices live in protected-media.json
/// (PageEngines), not in settings.json.
struct SiteEnginesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [SiteEngineChoice] = PageEngines.choices.siteEngines

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Sites with their own engine")).font(.system(size: 13, weight: .bold))
                    Text(L10n.tr("Set with Safari’s Engine in a site’s controls, or Open in Safari’s Engine in the command bar."))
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
            list
            Divider()
            Text(L10n.tr("Removing a site gives it back the engine Cra picks: Safari’s for streaming services that need its DRM, like Netflix and Spotify, and Chromium for the rest. Tabs already open on it keep their engine until Cra opens them again."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 24)
        .frame(width: 508, height: 440)
    }

    private var list: some View {
        ScrollView(.vertical) {
            VStack(spacing: 12) {
                ForEach(rows) { row in
                    HStack(spacing: 8) {
                        Image(systemName: row.engine == .webKit ? "safari" : "globe").font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(row.site).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(row.engine == .webKit ? L10n.tr("Safari’s Engine") : "Chromium").font(.system(size: 12)).foregroundStyle(.secondary)
                        Button { remove(row.site) } label: {
                            Image(systemName: "minus.circle.fill").font(.system(size: 13))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.background, .secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.tr("Remove \(row.site)"))
                    }
                }
            }
            .padding(.vertical, 20)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if rows.isEmpty {
                Text(L10n.tr("Every site opens in the engine Cra picks. A site you move to Safari’s engine, or take back to Chromium, shows here."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func remove(_ site: String) {
        PageEngines.forget(site)
        rows = PageEngines.choices.siteEngines
    }
}
