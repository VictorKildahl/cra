import SwiftUI

/// Settings ▸ Max ▸ Notify Me's list of watched pages: each with what it looks for, how often, and how the last check
/// went (PageWatchStatus), and Check Now, Edit and Remove. Editing happens in the row, since a popover has no page
/// to hang from here.
struct NotifyMeWatchList: View {
    private var service: PageWatchService { PageWatchService.shared }
    @State private var editing: UUID?
    @State private var draftLookFor = ""
    @State private var draftInterval: PageWatchInterval = .daily

    var body: some View {
        let watches = service.watches.watches
        if !watches.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SettingsHeader("Watched Pages")
                SettingsCard {
                    // The minute only keeps "2 minutes ago" from going stale; the checks themselves don't depend on it.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        VStack(spacing: 0) {
                            ForEach(Array(watches.enumerated()), id: \.element.id) { index, watch in
                                if index > 0 { SettingsCardDivider() }
                                if editing == watch.id { editor(watch) } else { row(watch, now: context.date) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(_ watch: PageWatch, now: Date) -> some View {
        let checking = service.checkingID == watch.id
        return SettingsCardRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(PageWatchStatus.name(watch)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                Text("\(PageWatchStatus.lookFor(watch)) · \(watch.interval.title)")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                if checking {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12)
                        Text(L10n.tr("Checking…")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } else {
                    Text(PageWatchStatus.line(for: watch, now: now))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .accessibilityElement(children: .combine)
        } trailing: {
            HStack(spacing: 6) {
                Button(L10n.tr("Check Now")) { service.checkNow(id: watch.id) }.disabled(checking)
                Button(L10n.tr("Edit")) {
                    draftLookFor = watch.lookFor
                    draftInterval = watch.interval
                    editing = watch.id
                }
                Button(L10n.tr("Remove")) { service.remove(id: watch.id) }
            }
            .controlSize(.small)
        }
    }

    private func editor(_ watch: PageWatch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PageWatchStatus.name(watch)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
            TextField(L10n.tr("What should Cra look for?"), text: $draftLookFor)
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftLookFor) { _, text in
                    if text.count > PageWatch.maximumLookForLength { draftLookFor = String(text.prefix(PageWatch.maximumLookForLength)) }
                }
                .onSubmit { save(watch) }
            Text(L10n.tr("Leave empty to be told about any change.")).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Picker(L10n.tr("Frequency"), selection: $draftInterval) {
                    ForEach(PageWatchInterval.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer(minLength: 8)
                Button(L10n.tr("Cancel")) { editing = nil }
                Button(L10n.tr("Done")) { save(watch) }.keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, SettingsMetrics.cardRowInset)
        .padding(.vertical, 10)
    }

    private func save(_ watch: PageWatch) {
        service.edit(id: watch.id, lookFor: draftLookFor, interval: draftInterval)
        editing = nil
    }
}
