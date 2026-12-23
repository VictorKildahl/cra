import SwiftUI

struct FilterListGroupCard<Rows: View>: View {
    let title: String
    let selected: Int
    let total: Int
    @State var isExpanded: Bool
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        let summary = L10n.tr("\(selected) of \(total) selected")
        SettingsFeatureCard {
            Button { isExpanded.toggle() } label: {
                SettingsCardRow {
                    Text(title).fontWeight(.medium)
                } trailing: {
                    Text(summary).foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? L10n.tr("Expanded, \(summary)") : L10n.tr("Collapsed, \(summary)"))
            if isExpanded { rows() }
        }
    }
}
