import CraEngine
import SwiftUI

/// Settings ▸ Links ▸ Websites…: the sites each profile let open a kind of link (Gmail for email links, GitHub #1103),
/// with a way to remove one. Not in Arc; Chrome lists them at chrome://settings/handlers. A site gets here by asking
/// on its card (navigator.registerProtocolHandler) and Allow; a turned-down one is listed too, so it can ask again.
struct LinkHandlersView: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [Group] = []

    /// Posted to put the sheet up over Settings ▸ Links (cra://debug?linkHandlersSheet).
    static let show = Notification.Name("CraShowLinkHandlers")

    struct Group: Identifiable {
        let id: String
        let name: String
        let profilePath: String?
        let sites: [LinkHandlerSites.Site]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Websites that open links")).font(.system(size: 13, weight: .bold))
                    Text(L10n.tr("Sites you let open email and other links, instead of an app on your Mac."))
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
            Text(L10n.tr("A site asks when you visit it, as Gmail does for email links. Allowing it also makes Cra your Mac’s app for those links. The same list is at chrome://settings/handlers."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 24)
        .frame(width: 508, height: 440)
        .onAppear(perform: reload)
    }

    private var list: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        if groups.count > 1 {
                            Text(group.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        ForEach(group.sites) { site in row(site, in: group) }
                    }
                }
            }
            .padding(.vertical, 20)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if groups.isEmpty {
                Text(L10n.tr("When a website like Gmail asks to open email links and you allow it, it’s listed here."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ site: LinkHandlerSites.Site, in group: Group) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Self.symbol(for: site.scheme)).font(.system(size: 13)).foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(site.host).font(.system(size: 13))
                Text(site.detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button { remove(site, in: group) } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 13))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.background, .secondary)
            }
            .buttonStyle(.plain)
            .help(site.blocked ? L10n.tr("Let it ask again") : L10n.tr("Stop it opening these links"))
            .accessibilityLabel(L10n.tr("Remove"))
        }
        .padding(.trailing, 8)
    }

    private static func symbol(for scheme: String) -> String {
        switch scheme {
        case "mailto": return "envelope"
        case "webcal": return "calendar"
        case "tel", "callto": return "phone"
        case "sms", "smsto", "mms": return "message"
        default: return "link"
        }
    }

    private func reload() { groups = Self.groups(store: store) }

    private func remove(_ site: LinkHandlerSites.Site, in group: Group) {
        _ = LinkHandlersView.remove(site, profilePath: group.profilePath)
        reload()
    }

    /// Every profile's sites, Default first. Empty on an engine without the list (before #1103).
    static func groups(store: SidebarStore) -> [Group] {
        guard CraEngineRuntime.responds(to: NSSelectorFromString("linkHandlersForProfile:")) else { return [] }
        let profiles: [(UUID?, String?)] = [(nil, nil)] + store.profiles.map { ($0.id, ExtensionStore.profilePath($0.directoryName)) }
        return profiles.compactMap { id, path in
            let sites = LinkHandlerSites.ordered(CraEngineRuntime.linkHandlers(forProfile: path).compactMap(LinkHandlerSites.Site.init(row:)))
            guard !sites.isEmpty else { return nil }
            let name = ProfileNames.name(of: id, profiles: store.profiles, defaultProfileName: store.defaultProfileName)
            return Group(id: path ?? "Default", name: name, profilePath: path, sites: sites)
        }
    }

    static func remove(_ site: LinkHandlerSites.Site, profilePath: String?) -> Bool {
        guard CraEngineRuntime.responds(to: NSSelectorFromString("removeLinkHandler:url:blocked:profilePath:")) else { return false }
        let removed = CraEngineRuntime.removeLinkHandler(site.scheme, url: site.url, blocked: site.blocked, profilePath: profilePath)
        CraLog.note("link handlers: \(removed ? "removed" : "couldn't remove") \(site.host) for \(site.scheme):\(site.blocked ? " (turned down)" : "")")
        return removed
    }
}
