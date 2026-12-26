import AppKit
import SwiftUI

/// Geometry of Arc 1.172.2's Settings window, measured on 11 and 12 Nov 2026 from its window captures and
/// accessibility tree (GitHub #372): 684 × 650 pt, a toolbar of tabs from y 32 to 88, a body of 562 pt under it,
/// cards 556 pt wide with a 64 pt margin.
enum SettingsMetrics {
    /// Arc's 684 × 650, wider by the list of pages down the left of a tab that has them (and its hairline), so the
    /// page beside the list is Arc's width and every pane is laid out as in Arc's window (Pacct's mockups, 11 Dec 2026).
    static let pageWidth: CGFloat = 684
    // Size once across all tabs so switching pages never moves the divider. Keep the original
    // width for short names and let the existing text scaling handle exceptionally long ones.
    static let pageListWidth = listWidth(for: SettingsPage.allCases.map(\.title))

    static let pageTitleSize: CGFloat = 13
    static let pageChevronSize: CGFloat = 10

    static func listWidth(for titles: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: pageTitleSize)
        let longest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        // Two 10 pt insets on each side, the chevron (up to 9 pt) and 6 pt on each side of the gap before it.
        return min(204, max(179, ceil(longest) + 61))
    }

    /// The size it opens at, and the shortest it gets: it can be dragged taller, unlike Arc's (Discussion #2138).
    static let windowSize = CGSize(width: pageListWidth + 1 + pageWidth, height: 650)
    /// The tabs sit 32 pt down (under the title bar); the selected one's pill is 47 pt tall and the bar ends,
    /// with its hairline, at y 88.
    static let tabBarTop: CGFloat = 32
    static let tabBarHeight: CGFloat = 56
    static let tabPillHeight: CGFloat = 47
    static let tabMinWidth: CGFloat = 55
    static let tabCorner: CGFloat = 7
    /// Cards sit 64 pt from the window's sides, 20 pt below the bar.
    static let paneInset: CGFloat = 64
    static let paneTop: CGFloat = 20
    static let paneBottom: CGFloat = 20
    static let cardCorner: CGFloat = Design.Radius.settingsCard
    static let cardRowInset: CGFloat = 10
    static let cardRowHeight: CGFloat = 36
    static let controlHeight: CGFloat = 24
}

/// What a row in the list of pages holds: the page's name and the chevron.
struct SettingsPageLabel: View {
    let title: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 6) {
            // Names longer than the widest allowed list can still shrink to fit.
            Text(title).font(.system(size: SettingsMetrics.pageTitleSize)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: SettingsMetrics.pageChevronSize, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
    }
}

/// The tab bar's look for the macOS Cra runs on (SettingsTabBarLook, #2158). cra://debug?settingsTabLook=27|26|system
/// draws another release's look, so the macOS 27 one can be seen and checked on an older Mac.
@MainActor @Observable
final class SettingsTabLookSetting {
    static let shared = SettingsTabLookSetting()
    var forcedMajor: Int?
    var look: SettingsTabBarLook {
        .forMacOS(major: forcedMajor ?? ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
    /// What the chosen tab drew last: "glass" or "outlined" (the readout's proof the look reached the view).
    @ObservationIgnored var drawn = "-"
}

/// Arc's Settings colours as they read in its window captures (raw Display P3 bytes, dark and light). The
/// window follows the system appearance. Victor (12 Nov 2026): not Arc's navy; the window keeps the
/// system's window colour Cra's Settings had before, with the cards and hairlines laid over it as before.
enum SettingsPalette {
    private static func p3(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
        NSColor(displayP3Red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
    private static func dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }
    private static func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(a) }
    private static func black(_ a: CGFloat) -> NSColor { NSColor.black.withAlphaComponent(a) }

    static let window = NSColor.windowBackgroundColor
    /// The hairline under the tabs.
    static let tabLine = dynamic(dark: white(0.08), light: black(0.08))
    static let card = dynamic(dark: white(0.05), light: white(0.6))
    /// Card border and the hairlines between rows.
    static let hairline = dynamic(dark: white(0.1), light: black(0.1))
    static let selectedTab = dynamic(dark: white(0.1), light: p3(255, 255, 255))
    static let selectedTabBorder = dynamic(dark: white(0.12), light: p3(255, 255, 255))
    /// A chosen row of a list (the profiles).
    static let selectedRow = dynamic(dark: white(0.1), light: black(0.06))
}

extension Color {
    /// The system's accent colour (a chosen tab, a chosen choice), as Arc's Settings and every macOS app show it (#1772).
    static let settingsAccent = Color(nsColor: .controlAccentColor)
    static let settingsWindow = Color(nsColor: SettingsPalette.window)
    static let settingsHairline = Color(nsColor: SettingsPalette.hairline)
}

/// The macOS switch, small, in the system's accent colour, as Arc 1.17x's Settings use (#1772). Cra drew its own 36 × 16 pt
/// capsule in a fixed blue, so the accent chosen in System Settings never showed.
extension View {
    func settingsSwitch() -> some View { toggleStyle(.switch).controlSize(.small) }
}

/// A setting's switch. It holds the value it was made with, not the binding, and compares by what it shows: every
/// setting is in one observed value (`SidebarStore.settings`), so any change builds the open page again, and a row whose
/// own values are the same is left as it is instead of being made and laid out again (the whole page did, on every
/// step of a slider).
struct SettingsSwitch: View, Equatable {
    let title: String
    let isOn: Bool
    let enabled: Bool
    private let set: (Bool) -> Void

    init(_ title: String, isOn: Binding<Bool>, enabled: Bool = true) {
        self.title = title
        self.isOn = isOn.wrappedValue && enabled
        self.enabled = enabled
        set = { isOn.wrappedValue = $0 }
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.isOn == b.isOn && a.enabled == b.enabled
    }

    var body: some View {
        Toggle(L10n.lookup(title), isOn: Binding(get: { isOn }, set: { set($0) }))
            .settingsSwitch().labelsHidden()
            .disabled(!enabled)
    }
}

/// A setting's menu of a few named values. Holds what it shows and compares by it, as SettingsSwitch does.
struct SettingsMenu<Value: Hashable & Sendable>: View, Equatable {
    struct Choice: Equatable, Sendable {
        let value: Value
        let label: String
    }

    let title: String
    let selection: Value
    let choices: [Choice]
    let enabled: Bool
    private let set: (Value) -> Void

    init(_ title: String, selection: Binding<Value>, values: [Value], enabled: Bool = true, label: (Value) -> String) {
        self.title = title
        self.selection = selection.wrappedValue
        self.enabled = enabled
        choices = values.map { Choice(value: $0, label: label($0)) }
        set = { selection.wrappedValue = $0 }
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.selection == b.selection && a.choices == b.choices && a.enabled == b.enabled
    }

    var body: some View {
        Picker(L10n.lookup(title), selection: Binding(get: { selection }, set: { set($0) })) {
            ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
        }
        .labelsHidden().fixedSize()
        .disabled(!enabled)
    }
}

private extension View {
    /// Arc's card: a 1 pt hairline round a slightly lighter fill, 5.5 pt corners.
    func settingsCardLook() -> some View {
        frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).fill(Color(nsColor: SettingsPalette.card)))
            .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous)
                .strokeBorder(Color.settingsHairline, lineWidth: 1))
    }
}

/// Rounded card behind grouped rows.
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var id = UUID()
    var body: some View { VStack(spacing: 0) { content }.settingsCardLook().environment(\.settingsCardID, id) }
}

/// One card row: label on the left, control on the right, 36 pt tall.
struct SettingsCardRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.cardRowInset)
        .padding(.vertical, 10)
        .frame(minHeight: SettingsMetrics.cardRowHeight)
        .settingsRowLayout(nil, pictured: false)
    }
}

/// Hairline between card rows, inset 10 like Arc's.
struct SettingsCardDivider: View {
    var body: some View {
        Rectangle().fill(Color.settingsHairline)
            .frame(height: 1)
            .padding(.horizontal, SettingsMetrics.cardRowInset)
    }
}

/// 11 pt secondary title above a card ("Your Data and Settings" in Arc's Profiles). The kit's rows hold their English
/// (Settings search and the layout probes read it) and show it in Cra's language (`L10n.lookup`, #240).
struct SettingsHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(L10n.lookup(text)).font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.leading, SettingsMetrics.cardRowInset)
            .padding(.bottom, 6)
            .settingsSearchTarget(text)
    }
}

/// 11 pt secondary note under a card.
struct SettingsFootnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(L10n.lookup(text)).font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.leading, SettingsMetrics.cardRowInset)
            .padding(.top, 6)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The card around rows with a picture (Arc's Max card); the same look as every card.
struct SettingsFeatureCard<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var id = UUID()
    var body: some View { VStack(spacing: 0) { content }.settingsCardLook().environment(\.settingsCardID, id) }
}

/// Arc frames each Max picture in white: 3 pt round an 88×56 tile with 5 pt corners.
struct SettingsPictureFrame<Content: View>: View {
    /// The framed picture's height: the tile and 3 pt above and below.
    static var height: CGFloat { 62 }
    @ViewBuilder let content: Content
    var body: some View {
        content
            .frame(width: 88, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
            .accessibilityHidden(true)
    }
}

/// One setting as Arc's Max pane draws a feature: the picture of what it does, its name over a
/// line saying what changes, the control on the right. Only settings that change how Cra looks
/// get a picture; the rest are SettingsPlainRow and SettingsToggleRow. `below` holds what belongs to the setting
/// under its description: a duration menu, a button, a narrower option.
struct SettingsFeatureRow<Picture: View, Trailing: View, Below: View>: View {
    let title: String
    let detail: Text
    @ViewBuilder let picture: Picture
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let below: Below

    init(_ title: String, detail: Text, @ViewBuilder picture: () -> Picture,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.picture = picture()
        self.trailing = trailing()
        self.below = below()
    }

    init(_ title: String, detail: String, @ViewBuilder picture: () -> Picture,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.init(title, detail: Text(L10n.lookup(detail)), picture: picture, trailing: trailing, below: below)
    }

    private var hasPicture: Bool { Picture.self != EmptyView.self }
    @State private var size = SettingsRowSizeProbe()
    @State private var slot = SettingsRowSlot()
    @Environment(\.settingsRowMount) private var mount

    var body: some View {
        if mount?.draws(slot, pictured: hasPicture) ?? true {
            row
        } else {
            Color.clear.frame(height: SettingsRowStaging.rowHeight(pictured: hasPicture))
        }
    }

    @ViewBuilder private var row: some View {
        let _ = SettingsRowBuilds.note(title)
        HStack(alignment: .center, spacing: 14) {
            if hasPicture {
                SettingsPictureFrame { picture }
                    .onAppear { SettingsShownRows.pictureAppeared(title) }
                    .onDisappear { SettingsShownRows.pictureDisappeared(title) }
            }
            VStack(alignment: .leading, spacing: hasPicture ? 4 : 2) {
                VStack(alignment: .leading, spacing: hasPicture ? 4 : 2) {
                    Text(L10n.lookup(title)).font(.system(size: 13))
                    detail
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .settingsRowHeight(size, \.detail)
                }
                .settingsRowHeight(size, \.text)
                below
                    .font(.system(size: 11))
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
                .settingsRowHeight(size, \.control)
        }
        .padding(.horizontal, SettingsMetrics.cardRowInset)
        .padding(.vertical, hasPicture ? 10 : 9)
        .settingsRowLayout(title, pictured: hasPicture)
        .settingsSearchTarget(title)
        .onAppear { if SettingsRowSizes.measuring { size.show(title, pictured: hasPicture) } }
        .onDisappear { if SettingsRowSizes.measuring { size.hide() } }
    }
}

/// A row's place on the page it opened with (SettingsRowMount).
@MainActor
final class SettingsRowSlot {
    fileprivate var top: Double?
    fileprivate var drawn = false
}

/// Draws a page's rows over its first frames: those in sight at once, the rest a few a frame (CraCore
/// SettingsRowStaging). One for each scrolling page, made as it opens.
@MainActor @Observable
final class SettingsRowMount {
    private var staging: SettingsRowStaging?
    /// The same without telling the rows: a row takes its place while it is being built.
    @ObservationIgnored private var placing: SettingsRowStaging?
    @ObservationIgnored private var advancing = false
    /// Every row the page opened with is drawn.
    @ObservationIgnored private var opened = false
    /// For `cra://debug?settingsMount`: the page opened last.
    private(set) static weak var latest: SettingsRowMount?

    var readout: String { placing.map { "\($0.openedWith) of \($0.rows) rows at first, \($0.done ? "all" : "not all") drawn" } ?? "no rows" }

    fileprivate func draws(_ slot: SettingsRowSlot, pictured: Bool) -> Bool {
        if slot.drawn { return true }
        var s = placing ?? SettingsRowStaging(visible: Self.visibleHeight)
        Self.latest = self
        if slot.top == nil {
            slot.top = s.place(pictured: pictured)
            // One that comes once the page is drawn (a switch above it turned on) shows at once.
            if opened { s.finish() }
            placing = s
            advance()
        }
        slot.drawn = s.draws(top: slot.top ?? 0)
        // Told when the next rows come.
        if !slot.drawn { _ = staging }
        return slot.drawn
    }

    /// Everything now: a search went to a row of this page.
    func finish() {
        guard var s = placing ?? staging, !s.done else { return }
        s.finish()
        placing = s
        staging = s
    }

    private func advance() {
        guard !advancing, !opened else { return }
        advancing = true
        // A frame on, so what is drawn shows first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            guard let self else { return }
            advancing = false
            guard var s = placing else { return }
            if !s.done {
                s.advance()
                placing = s
                staging = s
            }
            if s.done { opened = true } else { advance() }
        }
    }

    /// The Settings window's height, as its controller last saw it.
    static var windowHeight = SettingsMetrics.windowSize.height
    /// The part of the window a page shows in.
    private static var visibleHeight: Double {
        Double(windowHeight - SettingsMetrics.tabBarTop - SettingsMetrics.tabBarHeight)
    }
}

private struct SettingsRowMountKey: EnvironmentKey { static let defaultValue: SettingsRowMount? = nil }

extension EnvironmentValues {
    var settingsRowMount: SettingsRowMount? {
        get { self[SettingsRowMountKey.self] }
        set { self[SettingsRowMountKey.self] = newValue }
    }
}

/// How many times each Settings row was built, for `cra://debug?settingsBuilds`: a change to one setting must leave the
/// other rows of the open page as they are. Only a scripted Cra counts.
@MainActor
enum SettingsRowBuilds {
    private(set) static var counts: [String: Int] = [:]
    static func note(_ title: String) { if SettingsRowSizes.measuring { counts[title, default: 0] += 1 } }
    static func reset() { counts = [:] }
}

/// A row's measured heights, kept in `SettingsRowSizes` while it shows, for `cra://debug?settingsLayout`
/// (SettingsRowFit says what doesn't fit). Only a scripted Cra measures.
@MainActor
final class SettingsRowSizeProbe {
    private let id = UUID()
    private var title: String?
    private var pictured = false
    var text: CGFloat = 0 { didSet { publish() } }
    var detail: CGFloat = 0 { didSet { publish() } }
    var control: CGFloat = 0 { didSet { publish() } }

    func show(_ title: String, pictured: Bool) {
        self.title = title
        self.pictured = pictured
        publish()
    }

    func hide() {
        title = nil
        SettingsRowSizes.rows[id] = nil
    }

    private func publish() {
        guard let title else { return }
        SettingsRowSizes.rows[id] = SettingsRowSize(title: title, picture: pictured ? Double(SettingsPictureFrame<EmptyView>.height) : nil,
                                                    text: Double(text),
                                                    detailLines: detail > 0 ? max(1, Int((detail / SettingsRowSizes.line).rounded())) : 0,
                                                    control: Double(control))
    }
}

/// Every shown Settings row's heights (SettingsRowSizeProbe).
@MainActor
enum SettingsRowSizes {
    static var rows: [UUID: SettingsRowSize] = [:]
    /// Only a scripted Cra (scenarios, CRA_COMMAND_FILE) measures its rows: nobody else reads them.
    nonisolated static let measuring = ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"] != nil
    /// A description's line: 11 pt system type.
    static let line = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: 11))
}

private struct SettingsRowHeight: ViewModifier {
    let probe: SettingsRowSizeProbe
    let part: ReferenceWritableKeyPath<SettingsRowSizeProbe, CGFloat>

    func body(content: Content) -> some View {
        if SettingsRowSizes.measuring {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { probe[keyPath: part] = $0 }
        } else {
            content
        }
    }
}

extension View {
    /// Records this part's height in the row's probe, in a scripted Cra only.
    func settingsRowHeight(_ probe: SettingsRowSizeProbe, _ part: ReferenceWritableKeyPath<SettingsRowSizeProbe, CGFloat>) -> some View {
        modifier(SettingsRowHeight(probe: probe, part: part))
    }
}

/// A setting that doesn't change how Cra looks: no picture, just its name, what it does and the
/// control on the right.
struct SettingsPlainRow<Trailing: View, Below: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let below: Below

    init(_ title: String, detail: String, @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
        self.below = below()
    }

    var body: some View {
        SettingsFeatureRow(title, detail: detail, picture: { EmptyView() }, trailing: { trailing }, below: { below })
    }
}

/// A plain row whose control is a switch. Off and greyed while `enabled` is false.
struct SettingsToggleRow<Below: View>: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var enabled = true
    @ViewBuilder let below: Below

    init(_ title: String, detail: String, isOn: Binding<Bool>, enabled: Bool = true,
         @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
        self.enabled = enabled
        self.below = below()
    }

    var body: some View {
        SettingsSwitchRow(title, detail: detail, isOn: $isOn, enabled: enabled, picture: { EmptyView() }, below: { below })
    }
}

/// A picture row whose control is a switch. Off and greyed while `enabled` is false.
struct SettingsSwitchRow<Picture: View, Below: View>: View {
    let title: String
    let detail: Text
    @Binding var isOn: Bool
    var enabled = true
    @ViewBuilder let picture: Picture
    @ViewBuilder let below: Below

    init(_ title: String, detail: Text, isOn: Binding<Bool>, enabled: Bool = true,
         @ViewBuilder picture: () -> Picture, @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
        self.enabled = enabled
        self.picture = picture()
        self.below = below()
    }

    init(_ title: String, detail: String, isOn: Binding<Bool>, enabled: Bool = true,
         @ViewBuilder picture: () -> Picture, @ViewBuilder below: () -> Below = { EmptyView() }) {
        self.init(title, detail: Text(L10n.lookup(detail)), isOn: isOn, enabled: enabled, picture: picture, below: below)
    }

    var body: some View {
        SettingsFeatureRow(title, detail: detail, picture: { picture }, trailing: {
            SettingsSwitch(title, isOn: $isOn, enabled: enabled)
        }, below: { below })
    }
}

/// A menu under a setting's description: "After: [12 hours]".
struct SettingsInlinePicker<Value: Hashable, Options: View>: View {
    let label: String
    @Binding var selection: Value
    var enabled = true
    @ViewBuilder let options: Options
    var body: some View {
        HStack(spacing: 6) {
            Text(L10n.lookup(label)).foregroundStyle(enabled ? .primary : .secondary)
            Picker(L10n.lookup(label), selection: $selection) { options }
                .labelsHidden()
                .fixedSize()
                .disabled(!enabled)
        }
    }
}

private struct SettingsNestedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// A pane shown inside another tab's pane (Tabs' cards in General, Performance in Advanced): its
    /// sections go into the outer pane's scroll view instead of making a second one.
    var settingsNested: Bool {
        get { self[SettingsNestedKey.self] }
        set { self[SettingsNestedKey.self] = newValue }
    }
}

extension View {
    /// This pane's sections join the pane around it (see `settingsNested`).
    func settingsNested() -> some View { environment(\.settingsNested, true) }
}

/// Card-style pane body: 20 pt below the tabs, 64 pt from the sides, scrolling.
struct SettingsCardPane<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.settingsNested) private var nested

    var body: some View {
        if nested {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            SettingsScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, SettingsMetrics.paneInset)
                    .padding(.top, SettingsMetrics.paneTop)
                    .padding(.bottom, SettingsMetrics.paneBottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
    }
}

/// A one-line card row with a switch, as most of Arc's rows are: the name on the left, the switch on the right.
struct SettingsSwitchLine<Note: View>: View {
    let title: String
    @Binding var isOn: Bool
    var enabled = true
    @ViewBuilder let note: Note

    init(_ title: String, isOn: Binding<Bool>, enabled: Bool = true, @ViewBuilder note: () -> Note = { EmptyView() }) {
        self.title = title
        self._isOn = isOn
        self.enabled = enabled
        self.note = note()
    }

    var body: some View {
        SettingsCardRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.lookup(title)).font(.system(size: 13))
                note
            }
        } trailing: {
            SettingsSwitch(title, isOn: $isOn, enabled: enabled).opacity(enabled ? 1 : 0.5)
        }
        .environment(\.settingsRowTitle, title)
        .settingsSearchTarget(title)
    }
}

/// Arc's rule between a pane's groups (Links): a hairline across the pane's width.
struct SettingsRule: View {
    var body: some View { Rectangle().fill(Color.settingsHairline).frame(height: 1) }
}

/// A line of body text over a card (Arc's Links and Max panes explain themselves in 13 pt before the rows).
struct SettingsBlurb: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(L10n.lookup(text)).font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SettingsMetrics.cardRowInset)
    }
}

/// The picture bands at the top of Arc's Max and Links panes end in a wavy edge, a scallop every 17 pt.
struct SettingsScallopedBand: Shape {
    var wave: CGFloat = 4
    var period: CGFloat = 17
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let base = rect.maxY - wave
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: base))
        var x = rect.maxX
        while x > rect.minX {
            let next = max(x - period, rect.minX)
            p.addQuadCurve(to: CGPoint(x: next, y: base), control: CGPoint(x: (x + next) / 2, y: base + wave * 2))
            x = next
        }
        p.closeSubpath()
        return p
    }
}

/// A row of Arc's Advanced tab: a 20 pt coloured tile with its glyph, the name, the switch.
struct SettingsTileRow: View {
    enum Tile {
        case blue, green, red, purple
        var color: Color {
            switch self {
            case .blue: return Color(.sRGB, red: 0.2, green: 0.5, blue: 1)
            case .green: return Color(.sRGB, red: 0.3, green: 0.8, blue: 0.4)
            case .red: return Color(.sRGB, red: 0.93, green: 0.3, blue: 0.28)
            case .purple: return Color(.sRGB, red: 0.8, green: 0.3, blue: 0.9)
            }
        }
    }

    let title: String
    let symbol: String
    let tile: Tile
    @Binding var isOn: Bool

    init(_ title: String, symbol: String, tile: Tile, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        self.tile = tile
        self._isOn = isOn
    }

    var body: some View {
        SettingsCardRow {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tile.color))
                Text(L10n.lookup(title)).font(.system(size: 13))
            }
        } trailing: {
            SettingsSwitch(title, isOn: $isOn)
        }
        .environment(\.settingsRowTitle, title)
        .settingsSearchTarget(title)
    }
}

/// Settings ▸ Pages ▸ Margin (Ideas #366): a slider over PageMargin.range in whole points, its value beside it.
/// The window follows while it moves. Greyed while Edge to edge is on, which takes the margin away.
struct SettingsMarginSlider: View, Equatable {
    private let slider: SettingsPointsSlider

    init(margin: Binding<Double>, enabled: Bool = true) {
        slider = SettingsPointsSlider("Margin", value: margin, range: PageMargin.range, clamp: PageMargin.clamped,
                                      enabled: enabled, disabledValue: 0)
    }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.slider == b.slider }

    var body: some View { slider }
}

/// A slider in whole points with its value beside it: Settings ▸ Pages ▸ Margin, Settings ▸ Tabs ▸ Tab height and
/// Text size. What it shows and sets is `clamp`ed, so a stored value outside `range` shows as the nearest one.
/// It holds the value it was made with and compares by what it shows, as SettingsSwitch does.
struct SettingsPointsSlider: View, Equatable {
    let label: String
    let value: Double
    private let set: (Double) -> Void
    let range: ClosedRange<Double>
    let clamp: (Double) -> Double
    let enabled: Bool
    /// What it reads while greyed (Margin: Edge to edge's 0 pt).
    let disabledValue: Double?
    /// Points, percent, or an empty unit for a count (Favorites per row).
    let unit: String
    /// How far one notch moves it. Each step draws a tick under the slider, so keep the count near the others' 5 to 17.
    let step: Double

    init(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, clamp: @escaping (Double) -> Double,
         enabled: Bool = true, disabledValue: Double? = nil, unit: String = "pt", step: Double = 1) {
        self.unit = unit
        self.step = step
        self.label = label
        self.value = value.wrappedValue
        set = { value.wrappedValue = $0 }
        self.range = range
        self.clamp = clamp
        self.enabled = enabled
        self.disabledValue = disabledValue
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.label == b.label && a.value == b.value && a.range == b.range && a.enabled == b.enabled
            && a.disabledValue == b.disabledValue && a.unit == b.unit && a.step == b.step
    }

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { clamp(value) }, set: { set(clamp($0)) }), in: range, step: step) { Text(L10n.lookup(label)) }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 120)
            Text("\(Int(enabled ? clamp(value) : disabledValue ?? clamp(value)))\(unit == "pt" ? " pt" : unit)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

// MARK: - Search (Discussion #1089)

private struct SettingsHighlightKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The title of the row a Settings search picked: its pane scrolls to it and lights it for a moment.
    var settingsHighlight: String? {
        get { self[SettingsHighlightKey.self] }
        set { self[SettingsHighlightKey.self] = newValue }
    }
}

extension View {
    /// A row Settings search can go to by its title (SettingsEntry.target): its pane's scroll view finds it by
    /// this anchor, and it lights up while it is the one picked.
    func settingsSearchTarget(_ title: String) -> some View { modifier(SettingsSearchTarget(title: title)) }
}

/// What a row's anchor in its pane's scroll view is called (SwiftUI `.id`), so a picked result can be scrolled to.
private func settingsSearchAnchor(_ title: String) -> String { "settings-row:" + title }

/// The rows the open Settings pane holds, by title, for `cra://debug?settingsRows` (SettingsGate hides rows).
@MainActor
enum SettingsShownRows {
    private(set) static var counts: [String: Int] = [:]
    static func contains(_ title: String) -> Bool { (counts[title] ?? 0) > 0 }
    static func appeared(_ title: String) { counts[title, default: 0] += 1 }
    static func disappeared(_ title: String) { counts[title] = max(0, (counts[title] ?? 0) - 1) }

    /// The shown rows that carry a picture, for `cra://debug?settingsPictures` (Victor, 11 Dec 2026: rows moved into
    /// pages had lost theirs).
    private(set) static var pictured: [String: Int] = [:]
    static func hasPicture(_ title: String) -> Bool { (pictured[title] ?? 0) > 0 }
    static func pictureAppeared(_ title: String) { pictured[title, default: 0] += 1 }
    static func pictureDisappeared(_ title: String) { pictured[title] = max(0, (pictured[title] ?? 0) - 1) }
}

// MARK: - Row layout (cra://debug?settingsLayout)

private struct SettingsCardIDKey: EnvironmentKey { static let defaultValue: UUID? = nil }

extension EnvironmentValues {
    /// The card a row sits in, so `SettingsRowLayout` can tell a card's rows apart from the next card's.
    var settingsCardID: UUID? {
        get { self[SettingsCardIDKey.self] }
        set { self[SettingsCardIDKey.self] = newValue }
    }
    /// The title a SettingsCardRow goes by in `SettingsRowLayout`, set by the row kind built on it (SettingsTileRow).
    var settingsRowTitle: String? {
        get { self[SettingsRowTitleKey.self] }
        set { self[SettingsRowTitleKey.self] = newValue }
    }
}

private struct SettingsRowTitleKey: EnvironmentKey { static let defaultValue: String? = nil }

/// Where each shown card row starts and whether it carries a picture, for `cra://debug?settingsLayout`
/// (SettingsRowAlignment says what is out of line).
@MainActor
enum SettingsRowLayout {
    private(set) static var rows: [UUID: SettingsLaidOutRow] = [:]
    static func set(_ id: UUID, _ row: SettingsLaidOutRow) { rows[id] = row }
    static func remove(_ id: UUID) { rows[id] = nil }
    /// Rows out of line (SettingsRowAlignment), then rows that don't fit (SettingsRowFit).
    static func problems() -> [String] {
        SettingsRowAlignment.problems(in: Array(rows.values)) + SettingsRowFit.problems(in: Array(SettingsRowSizes.rows.values))
    }
}

private struct SettingsRowLayoutProbe: ViewModifier {
    let title: String?
    let pictured: Bool
    @Environment(\.settingsCardID) private var card
    @Environment(\.settingsRowTitle) private var rowTitle
    @State private var id = UUID()
    @State private var minX: CGFloat?

    private var row: (CGFloat) -> SettingsLaidOutRow {
        { SettingsLaidOutRow(title: title ?? rowTitle, card: card, pictured: pictured, minX: Double($0)) }
    }

    func body(content: Content) -> some View {
        // Only a scripted Cra measures: it cost every row of every page a geometry pass in everyone's Settings.
        if SettingsRowSizes.measuring {
            content
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { x in
                    minX = x
                    SettingsRowLayout.set(id, row(x))
                }
                .onAppear { if let minX { SettingsRowLayout.set(id, row(minX)) } }
                .onDisappear { SettingsRowLayout.remove(id) }
        } else {
            content
        }
    }
}

extension View {
    /// Records the row for `SettingsRowLayout`: where it starts on the page and whether it has a picture.
    func settingsRowLayout(_ title: String?, pictured: Bool) -> some View {
        modifier(SettingsRowLayoutProbe(title: title, pictured: pictured))
    }
}

/// How many lines each probed label takes, for `cra://debug?settingsLabels`: a short name squeezed onto two lines by
/// the control beside it (Tab size's "Corners" came out as "Corner" over "s").
@MainActor
enum SettingsLabelLines {
    private(set) static var lines: [String: Int] = [:]
    static func set(_ name: String, _ count: Int) { lines[name] = count }
    static func remove(_ name: String) { lines[name] = nil }
}

private struct SettingsLabelLinesProbe: ViewModifier {
    let name: String
    let fontSize: CGFloat

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                let line = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: fontSize))
                SettingsLabelLines.set(name, max(1, Int((height / line).rounded())))
            }
            .onDisappear { SettingsLabelLines.remove(name) }
    }
}

extension View {
    /// Records how many lines this label takes, set in the system font at `fontSize`, for `SettingsLabelLines`.
    func settingsLabelLines(_ name: String, fontSize: CGFloat) -> some View {
        modifier(SettingsLabelLinesProbe(name: name, fontSize: fontSize))
    }
}

private struct SettingsSearchTarget: ViewModifier {
    let title: String
    @Environment(\.settingsHighlight) private var highlight

    func body(content: Content) -> some View {
        let lit = highlight == title
        content
            .onAppear { SettingsShownRows.appeared(title) }
            .onDisappear { SettingsShownRows.disappeared(title) }
            .background {
                RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous)
                    .fill(Color.settingsAccent.opacity(lit ? 0.18 : 0))
                    .animation(.easeOut(duration: lit ? 0.15 : 0.6), value: lit)
            }
            .id(settingsSearchAnchor(title))
    }
}

/// A pane's vertical scroll view that brings the row a Settings search picked into view.
struct SettingsScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.settingsHighlight) private var highlight
    @State private var mount = SettingsRowMount()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) { content }
                .environment(\.settingsRowMount, mount)
                .onAppear { reveal(proxy) }
                .onChange(of: highlight) { _, _ in reveal(proxy) }
        }
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let highlight else { return }
        // Its row may be one of those that come later.
        mount.finish()
        // After the pane has laid out its rows: a tab switch and the scroll come in one go otherwise.
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(settingsSearchAnchor(highlight), anchor: .center) }
        }
    }
}
