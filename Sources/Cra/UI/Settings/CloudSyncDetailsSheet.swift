import AppKit
import CraCore
import SwiftUI

/// Settings ▸ Sync ▸ Details…, with CloudKit (#1670): what the rounds did (CloudSyncDetails), Copy Report for a bug
/// report, and Fetch Everything Again for a download that never became whole. Only words and counts: no file's contents
/// and no path on this Mac.
struct CloudSyncDetailsSheet: View {
    @Environment(SettingsSyncService.self) private var sync
    let done: () -> Void

    @State private var copied = false

    private static func date(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: L10n.dateLocale())) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.tr("Sync with iCloud")).font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(sync.cloudDetails.rows(date: Self.date), id: \.label) { row in
                    GridRow {
                        Text(row.label).font(.system(size: 12)).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        Text(row.value).font(.system(size: 12)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(L10n.tr("Fetch Everything Again reads every record in iCloud again. Use it when another Mac’s changes never arrive."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? L10n.tr("Copied") : L10n.tr("Copy Report")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sync.cloudDetails.report(date: Self.date), forType: .string)
                    copied = true
                }
                Button(L10n.tr("Fetch Everything Again")) { sync.fetchEverythingAgain() }
                Spacer()
                Button(L10n.tr("Done")) { done() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
