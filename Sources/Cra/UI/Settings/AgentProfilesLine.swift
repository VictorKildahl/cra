import SwiftUI

/// Settings ▸ AI ▸ Agents ▸ Profiles agents can access: the profiles, what agents may use now, and the two changes.
@MainActor
struct AgentProfilesModel {
    let store: SidebarStore
    let server: MCPServer
    var access: MCPProfileAccess { server.profileAccess }
    var limited: Bool { access.isLimited }
    var ids: [UUID?] { [nil] + store.profiles.map(\.id) }
    func name(_ id: UUID?) -> String { store.profileName(id) }
    func spaces(_ id: UUID?) -> [Space] { store.spaces(usingProfile: id).filter { !store.isIncognito(space: $0.id) } }
    /// A profile's colours: its first space's.
    func colors(_ id: UUID?) -> [String] { spaces(id).first?.theme.colors ?? [] }
    func allows(_ id: UUID?) -> Bool { access.allows(id) }
    func setAll(_ on: Bool) { server.setAllProfiles(on) }
    /// A profile's box. Under All profiles, unchecking one leaves All profiles with every other profile still checked,
    /// so a single click keeps agents out of that profile.
    func toggle(_ id: UUID?) {
        if !limited {
            server.setAllProfiles(false)
            server.setProfile(id, allowed: false)
        } else {
            server.setProfile(id, allowed: !allows(id))
        }
    }
    var summary: String {
        guard limited else { return L10n.tr("All profiles") }
        let on = ids.filter(allows).map(name)
        return on.isEmpty ? L10n.tr("No profiles") : on.joined(separator: ", ")
    }
}

/// A profile's round mark: its first letter on its first space's colours.
struct AgentProfileAvatar: View {
    let name: String
    let colors: [String]
    var size: CGFloat = 26
    var body: some View {
        let fill = colors.isEmpty ? [Color.gray, Color.gray.opacity(0.7)] : colors.map(Color.init(hex:)) + (colors.count == 1 ? [Color(hex: colors[0]).opacity(0.75)] : [])
        Circle()
            .fill(LinearGradient(colors: fill, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.46, weight: .semibold, design: .rounded)).foregroundStyle(.white))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
            .frame(width: size, height: size)
    }
}

/// "All profiles" as a mark: three small circles stacked.
struct AllProfilesMark: View {
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                Circle().fill([Color(hex: "#8389FF"), Color(hex: "#FF8A65"), Color(hex: "#4DB6AC")][i])
                    .overlay(Circle().strokeBorder(Color(nsColor: SettingsPalette.card), lineWidth: 1.5))
                    .frame(width: size * 0.62, height: size * 0.62)
                    .offset(x: CGFloat(i - 1) * size * 0.22)
            }
        }
        .frame(width: size * 1.2, height: size)
    }
}

/// Profiles agents can access (Discussion #1183, Bing Wen): a line in the "Agents can use Cra" card names the profiles
/// agents may use, with their marks, and its menu changes them: All Profiles, as always, or only the checked ones. Under
/// All Profiles, unchecking a profile keeps every other one checked. Victor picked this from five designs on 4 Dec 2026.
struct AgentProfilesLine: View {
    let model: AgentProfilesModel
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.2.fill").font(.system(size: 11)).foregroundStyle(.secondary)
            Text(L10n.tr("Profiles:")).font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: -6) {
                if model.limited {
                    ForEach(model.ids.filter(model.allows), id: \.self) { id in
                        AgentProfileAvatar(name: model.name(id), colors: model.colors(id), size: 18)
                    }
                } else {
                    AllProfilesMark(size: 18)
                }
            }
            Menu(model.summary) {
                Toggle(L10n.tr("All Profiles"), isOn: Binding(get: { !model.limited }, set: { model.setAll($0) }))
                Divider()
                ForEach(model.ids, id: \.self) { id in
                    Toggle(model.name(id), isOn: Binding(get: { model.allows(id) }, set: { _ in model.toggle(id) }))
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .font(.system(size: 12, weight: .medium))
            .help(L10n.tr("Choose the profiles agents can access"))
        }
    }
}
