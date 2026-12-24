import SwiftUI

struct ImportFlowView: View {
    @Bindable var model: ImportFlowModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ImportColors(dark: scheme == .dark)
        Group {
            if let intro = model.intro {
                // The first launch's intro over the cover (#1877): the cover's words wait under it and come in as the
                // intro's mark lands in the cover's own mark's place.
                TimelineView(.animation) { context in
                    let frame = intro.frame(at: context.date)
                    ZStack(alignment: .topLeading) {
                        c.background
                        flow(c)
                            .environment(\.coverReveal, frame.cover)
                            .disabled(frame.cover.button < 1)
                        FirstLaunchIntroView(player: intro, frame: frame, c: c)
                    }
                }
            } else {
                flow(c)
            }
        }
        .frame(width: ImportWindowController.size.width, height: ImportWindowController.size.height)
        .ignoresSafeArea()
        // Back from System Settings with Full Disk Access on: read the picked browser again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.recheckFullDiskAccess()
        }
    }

    private func flow(_ c: ImportColors) -> some View {
        ZStack(alignment: .topLeading) {
            c.background
            if model.step == .outro {
                // Dia's RebrandOutroView fills the window: logo, then the welcome line.
                OutroStep(model: model, c: c)
                    .transition(.opacity)
            } else {
                ImportArtPanel(model: model, colors: c)
                    .frame(width: ImportWindowController.size.width - ImportMetrics.artX, height: ImportWindowController.size.height)
                    .offset(x: ImportMetrics.artX)
                    .transition(.opacity)
                Group {
                    switch model.step {
                    case .cover: CoverStep(model: model, c: c)
                    case .defaultBrowser: DefaultBrowserStep(model: model, c: c)
                    case .privacy: PrivacyStep(model: model, c: c)
                    case .source: SourceStep(model: model, c: c)
                    case .safariExport, .passwordsFile: ExportedFileStep(model: model, c: c)
                    case .unlock: UnlockStep(model: model, c: c)
                    case .spaces: SpacesStep(model: model, c: c)
                    case .extensions: ExtensionsStep(model: model, c: c)
                    case .progress: ProgressStep(model: model, c: c)
                    case .credentialsResult: CredentialsResultStep(model: model, c: c)
                    case .pinnedTabs: PinnedTabsStep(model: model, c: c)
                    case .personalization: PersonalizationStep(model: model, c: c)
                    case .outro: EmptyView()
                    }
                }
                .frame(width: ImportMetrics.columnWidth + 2, height: ImportWindowController.size.height, alignment: .topLeading)
                .offset(x: ImportMetrics.inset)
                .id(model.step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: model.forward ? 16 : -16)),
                                        removal: .opacity.combined(with: .offset(x: model.forward ? -16 : 16))))
            }
            if !model.firstRun && (model.step != .progress || model.finished) {
                CloseButton(c: c) { model.onClose() }
                    .offset(x: 887, y: 16)
            }
        }
        .frame(width: ImportWindowController.size.width, height: ImportWindowController.size.height)
    }
}

// MARK: - Steps

struct StepHeader: View {
    let title: String
    let subtitle: String
    let c: ImportColors
    var body: some View {
        // Dia sets these in Exposure; New York is the closest face macOS ships.
        Text(title)
            .font(.system(size: 29, weight: .regular, design: .serif))
            .tracking(-0.6)
            .foregroundStyle(c.title)
            .lineLimit(1)
            .frame(width: ImportMetrics.columnWidth, height: 36, alignment: .leading)
            .offset(y: ImportMetrics.titleTop)
        Text(subtitle)
            .font(.system(size: 15))
            .lineSpacing(2.5)
            .foregroundStyle(c.body)
            .frame(width: 431, height: 46, alignment: .topLeading)
            .offset(y: ImportMetrics.subtitleTop)
    }
}

/// Dia's NewDefaultBrowserView: its DefaultBrowserCheckboxRows (title and subtitle over the rebrand row background)
/// under a two-line title, without Dia's Add to Dock row, which restarted the Dock (#1962).
private struct DefaultBrowserStep: View {
    @Bindable var model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        let system = model.system
        ZStack(alignment: .topLeading) {
            Text(L10n.tr("Fast, secure, and packed with all your browser essentials"))
                .font(.system(size: 29, weight: .regular, design: .serif))
                .tracking(-0.6)
                .foregroundStyle(c.title)
                .lineLimit(2)
                .lineSpacing(1)
                .frame(width: ImportMetrics.columnWidth, alignment: .topLeading)
                .offset(y: ImportMetrics.titleTop)
            VStack(alignment: .leading, spacing: 8) {
                SelectableRow(c: c, checked: system.isDefaultBrowser || model.setAsDefault, disabled: system.isDefaultBrowser,
                              toggle: { model.setAsDefault.toggle() }) {
                    RowTitle(title: L10n.tr("Set Cra as default browser"),
                             caption: system.isDefaultBrowser ? L10n.tr("Cra already opens your links") : L10n.tr("Open links and web pages in Cra by default"), c: c)
                }
                SelectableRow(c: c, checked: model.launchAtLogin.isOn(current: system.launchesAtLogin),
                              toggle: { model.launchAtLogin.toggle(current: system.launchesAtLogin) }) {
                    RowTitle(title: L10n.tr("Open Cra at login"), caption: L10n.tr("Automatically open Cra when you sign in"), c: c)
                }
            }
            .frame(width: ImportMetrics.columnWidth)
            .offset(y: ImportMetrics.listTop)
            if let err = model.systemError {
                Text(err).font(.system(size: 12)).foregroundStyle(.red.opacity(0.8))
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .offset(y: ImportMetrics.buttonTop - 28)
            }
            HStack(spacing: 6) {
                SecondaryButton(title: L10n.tr("Skip"), c: c) { model.continueFromDefaultBrowser(applying: false) }
                    .frame(width: 146)
                PrimaryButton(title: system.isPromptingDefault ? L10n.tr("Confirm in the macOS dialog") : L10n.tr("Continue"),
                              c: c, enabled: !model.applyingSystemOptions, width: 290) { model.continueFromDefaultBrowser() }
            }
            .frame(width: ImportMetrics.columnWidth + 2)
            .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

private struct SourceStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        ZStack(alignment: .topLeading) {
            StepHeader(title: L10n.tr("Import now to get connected"),
                       subtitle: L10n.tr("Import once and stay in your flow. Your spaces, tabs, folders and extensions come with you."), c: c)
            let cols = [GridItem(.fixed(ImportMetrics.card.width), spacing: ImportMetrics.gap),
                        GridItem(.fixed(ImportMetrics.card.width))]
            // Three rows of cards fit, and a fourth shows its top past the soft edge, so the list reads as one that
            // scrolls (#1917).
            ImportList(bottom: 8, rise: ImportMetrics.sourceListRise) {
                LazyVGrid(columns: cols, alignment: .leading, spacing: ImportMetrics.gap) {
                    ForEach(model.listedSources) { s in
                        BrowserCard(source: s, model: model, c: c)
                    }
                }
            }
            if model.needsFullDiskAccess, let name = model.source?.rawValue {
                Text(L10n.tr("macOS keeps \(name)'s data from other apps. Turn on Cra in Full Disk Access, then come back here. If Cra is already on, quit and reopen Cra."))
                    .font(.system(size: 12)).foregroundStyle(c.body)
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: ImportMetrics.columnWidth, height: 44, alignment: .bottomLeading)
                    .offset(y: ImportMetrics.buttonTop - 52)
            } else if let err = model.loadError {
                Text(err).font(.system(size: 12)).foregroundStyle(.red.opacity(0.8))
                    .offset(y: ImportMetrics.buttonTop - 28)
            }
            // A browser macOS keeps from Cra turns Continue into the way to Full Disk Access.
            let title = model.needsFullDiskAccess ? L10n.tr("Open Full Disk Access") : L10n.tr("Continue")
            let enabled = model.needsFullDiskAccess || model.canContinueFromSource
            let action = { model.needsFullDiskAccess ? model.openFullDiskAccessSettings() : model.continueFromSource() }
            if model.firstRun {
                // Dia's onboarding offers "skip the importing process" beside Continue.
                HStack(spacing: 6) {
                    SecondaryButton(title: L10n.tr("Skip"), c: c) { model.skipImport() }.frame(width: 146)
                    PrimaryButton(title: title, c: c, enabled: enabled, width: 290, action: action)
                }
                .frame(width: ImportMetrics.columnWidth + 2)
                .offset(x: -1, y: ImportMetrics.buttonTop)
            } else {
                PrimaryButton(title: title, c: c, enabled: enabled, action: action)
                    .offset(x: -1, y: ImportMetrics.buttonTop)
            }
        }
    }
}

private struct SpacesStep: View {
    @Bindable var model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        let plan = model.plan
        let name = model.source?.rawValue ?? "Arc"
        ZStack(alignment: .topLeading) {
            BackLink(c: c) { model.go(.source) }
            StepHeader(title: L10n.tr("Select spaces to import"),
                       subtitle: model.source?.kind == .bookmarksFile ? L10n.tr("Your bookmarks come over as one space, with their folders.")
                           : L10n.tr("We'll import your \(name) spaces, tabs, and folders to Cra."), c: c)
            ImportList {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array((plan?.spaces ?? []).enumerated()), id: \.offset) { i, sp in
                        SelectableRow(c: c, checked: model.selectedSpaces.contains(i),
                                      onHover: { if $0 { model.previewSpace = i } },
                                      toggle: { model.toggleSpace(i) }) {
                            // An Icon-tab glyph (Arc, Ardia, Yab) shows as its symbol, else the emoji.
                            Group {
                                if let symbol = sp.symbol { SpaceSymbolImage(name: symbol, size: 15).foregroundStyle(c.body) }
                                else { Text(sp.emoji).font(.system(size: 18)) }
                            }
                            .frame(width: 24)
                            RowTitle(title: sp.title, caption: L10n.plural("%lld tabs", sp.itemCount), c: c)
                        }
                    }
                    if let plan, !plan.favorites.isEmpty || !plan.archive.isEmpty || model.includeSettings {
                        Text(L10n.tr("Also bring over"))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(c.caption)
                            .padding(.top, 8).padding(.leading, 2)
                        if !plan.favorites.isEmpty {
                            SelectableRow(c: c, checked: model.includeFavorites, toggle: { model.includeFavorites.toggle() }) {
                                RowSymbol(name: "star.fill", c: c)
                                RowTitle(title: L10n.tr("Favorites"), caption: L10n.tr("\(plan.favorites.count) in your current space"), c: c)
                            }
                        }
                        if !plan.archive.isEmpty {
                            SelectableRow(c: c, checked: model.includeArchive, toggle: { model.includeArchive.toggle() }) {
                                RowSymbol(name: "archivebox.fill", c: c)
                                RowTitle(title: L10n.tr("Archived Tabs"), caption: L10n.tr("\(plan.archive.count) tabs"), c: c)
                            }
                        }
                        if !plan.settings.isEmpty {
                            SelectableRow(c: c, checked: model.includeSettings, toggle: { model.includeSettings.toggle() }) {
                                RowSymbol(name: "gearshape.fill", c: c)
                                RowTitle(title: L10n.tr("Settings"), caption: plan.settings.linkRoutes.isEmpty ? L10n.tr("Auto-archive, sidebar width and toolbar") : L10n.tr("Auto-archive, toolbar and Air Traffic Control"), c: c)
                            }
                        }
                    }
                }
            }
            PrimaryButton(title: L10n.tr("Continue"), c: c, enabled: model.hasAnythingSelected) { model.continueFromSpaces() }
                .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

private struct ExtensionsStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        ZStack(alignment: .topLeading) {
            BackLink(c: c) { model.go(.spaces) }
            StepHeader(title: L10n.tr("Import your extensions"),
                       subtitle: L10n.tr("Pick your essentials. You can always add more extensions later as you settle in with Cra."), c: c)
            ImportList {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.extensions) { e in
                        let installed = ExtensionStore.isInstalled(id: e.id)
                        // Arc keeps extensions per profile: say which profiles it goes to (#131).
                        let profiles = model.profileNames(of: e).map { " · " + $0.joined(separator: ", ") } ?? ""
                        SelectableRow(c: c, checked: model.selectedExtensions.contains(e.id), toggle: { model.toggleExtension(e.id) }) {
                            ExtensionIcon(image: e.icon, size: 24, c: c)
                            RowTitle(title: e.name,
                                     caption: installed ? L10n.tr("Already in Cra · \(e.version)")
                                        : (e.isEnabled ? e.version + profiles : L10n.tr("Turned off in \(model.source?.rawValue ?? "Arc")")),
                                     c: c)
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                SecondaryButton(title: L10n.tr("Skip"), c: c) { model.startImport(withExtensions: false) }
                    .frame(width: 146)
                PrimaryButton(title: model.selectedExtensions.isEmpty ? L10n.tr("Continue") : L10n.plural("Import %lld Extensions", model.selectedExtensions.count),
                              c: c, enabled: true, width: 290) { model.startImport(withExtensions: true) }
            }
            .frame(width: ImportMetrics.columnWidth + 2)
            .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

private struct ProgressStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(model.finished ? L10n.tr("Imported from \(model.source?.rawValue ?? "Arc")") : L10n.tr("Importing from \(model.source?.rawValue ?? "Arc")"))
                .font(.system(size: 29, weight: .regular, design: .serif))
                .tracking(-0.6)
                .foregroundStyle(c.title)
                .frame(width: ImportMetrics.columnWidth, height: 36, alignment: .leading)
                .offset(y: ImportMetrics.titleTop)
            HStack(spacing: 8) {
                if !model.finished { ProgressView().controlSize(.small) }
                Text(model.finished ? (model.failures.isEmpty ? L10n.tr("Everything is in place.") : L10n.tr("Some import steps failed:")) : L10n.tr("Hold on while we fetch your data"))
                    .font(.system(size: 15)).foregroundStyle(model.finished ? c.body : c.loading)
            }
            .frame(height: 22)
            .offset(y: ImportMetrics.subtitleTop)
            // Up to eight tiles: a fourth row only fits above the notes and the button when the
            // tiles are shorter.
            let compact = model.categories.count > 6
            let gap: CGFloat = compact ? 8 : ImportMetrics.gap
            let cols = [GridItem(.fixed(ImportMetrics.card.width), spacing: ImportMetrics.gap),
                        GridItem(.fixed(ImportMetrics.card.width))]
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: cols, alignment: .leading, spacing: gap) {
                    ForEach(model.categories) { CategoryTile(category: $0, c: c, height: compact ? 52 : 64) }
                }
                // The notes follow the grid, so they never run into the tiles.
                if model.finished {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.failures, id: \.self) { Text($0).lineLimit(2) }
                        if model.importedExtensionCount > 0 {
                            Text(L10n.tr("Cra restarts once to load your extensions. Their settings and sign-ins stay in \(model.source?.rawValue ?? "Arc")."))
                        } else if model.credentialsStaged {
                            Text(L10n.tr("Cra restarts once to bring in your passwords and sign-ins."))
                        }
                    }
                    .font(.system(size: 12)).foregroundStyle(c.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: ImportMetrics.columnWidth, alignment: .topLeading)
            .offset(y: ImportMetrics.listTop - 8)
            PrimaryButton(title: model.needsRelaunch && !model.firstRun && !model.credentialsAttempted ? L10n.tr("Restart Cra") : L10n.tr("Continue"),
                          c: c, enabled: model.finished) { model.continueFromProgress() }
                .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

// MARK: - Controls

/// Dia's ImportBrowserItemView: logo, name, radio; the selected card shows how
/// many spaces will come over, which opens the space picker.
private struct BrowserCard: View {
    let source: ImportSource
    let model: ImportFlowModel
    let c: ImportColors
    @State private var hover = false

    /// The picked browser only: asking means reading inside its folder, which waits for the pick (#757).
    private var blocked: Bool { model.source == source && model.needsFullDiskAccess }
    /// The bookmarks .html of any browser (#928): no browser's name, so its tile says what it takes.
    private var isBookmarksFile: Bool { source.kind == .bookmarksFile }

    var body: some View {
        let selected = model.source == source
        // Listed but not on this Mac (or nothing to bring over): shown dimmed, not pickable.
        let available = model.sources.contains(source)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape.fill(hover && available ? c.cardHover : .clear)
            shape.strokeBorder(selected ? c.cardBorderSelected : c.cardBorder, lineWidth: 0.5)
            Image(nsImage: source.icon)
                .resizable().interpolation(.high)
                .frame(width: 52, height: 52)
                .saturation(available ? 1 : 0.2)
                .opacity(available ? 1 : 0.45)
                .offset(x: 19, y: 14)
            VStack(alignment: .leading, spacing: 2) {
                // One line, a little smaller if it must: 80 pt beside the dot broke "Bookmarks File" mid-word, and
                // "Bookmarks" alone ran into the dot (#928).
                Text(isBookmarksFile ? L10n.tr("Bookmarks") : source.rawValue).font(.system(size: 16, weight: .medium)).foregroundStyle(c.title)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: isBookmarksFile ? 72 : nil, alignment: .leading)
                    .opacity(available ? 1 : 0.45)
                if isBookmarksFile && available {
                    Text(L10n.tr("An HTML file")).font(.system(size: 11)).foregroundStyle(c.caption).lineLimit(1)
                } else if !available {
                    Text(source.isInstalled ? L10n.tr("Nothing to import") : L10n.tr("Not on this Mac"))
                        .font(.system(size: 11)).foregroundStyle(c.caption).lineLimit(1)
                } else if blocked {
                    Text(L10n.tr("Needs Full Disk Access")).font(.system(size: 11)).foregroundStyle(c.body)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else if selected, let plan = model.plan, !plan.spaces.isEmpty {
                    Button { model.continueFromSource() } label: {
                        Text(L10n.tr("\(model.selectedSpaces.count) of \(plan.spaces.count) spaces"))
                            .font(.system(size: 11)).foregroundStyle(c.body).underline(hover)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }
            .frame(width: available ? 80 : 120, height: ImportMetrics.card.height, alignment: .leading)
            .offset(x: 82)
            if available {
                RadioDot(on: selected, c: c)
                    .offset(x: 161.5, y: 28)
            }
        }
        .frame(width: ImportMetrics.card.width, height: ImportMetrics.card.height)
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { model.select(source) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(available ? source.rawValue : L10n.tr("\(source.rawValue), \(source.isInstalled ? L10n.tr("Nothing to import") : L10n.tr("Not on this Mac"))"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { withAnimation(.easeOut(duration: 0.18)) { model.select(source) } }
    }
}

/// 24 pt ring (1.5 pt); selected adds a 17.5 pt disc.
struct RadioDot: View {
    let on: Bool
    let c: ImportColors
    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? c.ink.opacity(0.98) : c.radioRing, lineWidth: 1.5)
            if on { Circle().fill(c.ink.opacity(0.98)).frame(width: 17.5, height: 17.5).transition(.scale.combined(with: .opacity)) }
        }
        .frame(width: 24, height: 24)
    }
}

/// Dia's rebrand_checkbox: 18 pt rounded square, filled with a tick when on.
struct CheckBox: View {
    let on: Bool
    let c: ImportColors
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            if on {
                shape.fill(c.ink.opacity(0.9))
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(c.background)
            } else {
                shape.strokeBorder(c.ink.opacity(0.3), lineWidth: 1.5)
            }
        }
        .frame(width: 18, height: 18)
    }
}

/// Dia's ImportSelectableCheckBox / SpaceCheckboxView row.
struct SelectableRow<Content: View>: View {
    let c: ImportColors
    let checked: Bool
    /// Already true on this Mac: shown ticked, not changeable.
    var disabled = false
    var onHover: (Bool) -> Void = { _ in }
    let toggle: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 12) {
            content()
            Spacer(minLength: 8)
            CheckBox(on: checked, c: c).opacity(disabled ? 0.45 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .frame(minHeight: 52)
        .background(shape.fill(hover && !disabled ? c.rowFillHover : c.rowFill))
        .overlay(shape.strokeBorder(c.rowBorder, lineWidth: 0.5))
        .contentShape(shape)
        .onHover { hover = $0; onHover($0) }
        .onTapGesture { if !disabled { withAnimation(.easeOut(duration: 0.15)) { toggle() } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if !disabled { withAnimation(.easeOut(duration: 0.15)) { toggle() } } }
    }
}

struct RowTitle: View {
    let title: String
    let caption: String
    let c: ImportColors
    /// More than one for a caption that has to be read whole, however long its translation is.
    var captionLines = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(c.title).lineLimit(1)
            Text(caption).font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(captionLines)
        }
    }
}

struct RowSymbol: View {
    let name: String
    let c: ImportColors
    var body: some View {
        Image(systemName: name).font(.system(size: 14)).foregroundStyle(c.body).frame(width: 24)
    }
}

struct ExtensionIcon: View {
    let image: NSImage?
    let size: CGFloat
    let c: ImportColors
    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size, height: size)
        } else {
            Image(systemName: "puzzlepiece.extension.fill").font(.system(size: size * 0.6)).foregroundStyle(c.body).frame(width: size, height: size)
        }
    }
}

/// A progress tile; one with skipped items opens their list when clicked.
struct CategoryTile: View {
    let category: ImportCategory
    let c: ImportColors
    var height: CGFloat = 64
    @State private var hover = false
    @State private var showsSkipped = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let report = category.report.flatMap { $0.skipped.isEmpty ? nil : $0 }
        HStack(spacing: 12) {
            Image(systemName: category.symbol).font(.system(size: 15)).foregroundStyle(c.body).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.title).font(.system(size: 14, weight: .medium)).foregroundStyle(c.title)
                if let report {
                    ViewThatFits(in: .horizontal) {
                        Text("\(category.detail) ›")
                        Text("\(report.shortSummary) ›")
                    }
                    .font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1).underline(hover)
                } else {
                    Text(category.detail).font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Group {
                switch category.state {
                case .waiting: Circle().strokeBorder(c.radioRing, lineWidth: 1.5).frame(width: 18, height: 18)
                case .working: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(c.ink.opacity(0.9))
                case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(.orange)
                }
            }
            .frame(width: 22, height: 22)
            .transition(.scale.combined(with: .opacity))
        }
        .padding(.horizontal, 14)
        .frame(width: ImportMetrics.card.width, height: height)
        .background(shape.fill(hover && report != nil ? c.cardHover : .clear))
        .overlay(shape.strokeBorder(c.tileBorder, lineWidth: 1))
        .animation(.easeOut(duration: 0.2), value: category.state)
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture { if report != nil { showsSkipped = true } }
        .modifier(OpensSkipped(on: report != nil) { showsSkipped = true })
        .popover(isPresented: $showsSkipped, arrowEdge: .bottom) {
            if let report { SkippedList(report: report, c: c) }
        }
    }
}

/// VoiceOver reads a tile with skipped items as one button that opens them; other tiles stay as they were.
private struct OpensSkipped: ViewModifier {
    let on: Bool
    let open: () -> Void
    func body(content: Content) -> some View {
        if on {
            content.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() }
        } else {
            content
        }
    }
}

/// Full-width primary button with Dia's return-key glyph.
struct PrimaryButton: View {
    let title: String
    let c: ImportColors
    let enabled: Bool
    var width: CGFloat = ImportMetrics.columnWidth + 2
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button { if enabled { action() } } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Image(systemName: "return").font(.system(size: 12, weight: .medium)).opacity(0.75)
            }
            .foregroundStyle(enabled ? c.primaryText : c.primaryTextDisabled)
            .frame(maxWidth: .infinity)
            .frame(height: ImportMetrics.buttonHeight)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover && enabled ? c.primaryFillHover : c.primaryFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .frame(width: width)
    }
}

struct SecondaryButton: View {
    let title: String
    let c: ImportColors
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(c.body)
                .frame(maxWidth: .infinity)
                .frame(height: ImportMetrics.buttonHeight)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover ? c.secondaryFillHover : c.secondaryFill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
    }
}

struct BackLink: View {
    let c: ImportColors
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                Text(L10n.tr("Back")).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(hover ? c.title : c.body)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .offset(y: 22)
    }
}

private struct CloseButton: View {
    let c: ImportColors
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .light))
                .foregroundStyle(c.dark ? .white.opacity(hover ? 0.95 : 0.7) : .black.opacity(hover ? 0.8 : 0.5))
                .shadow(color: .black.opacity(c.dark ? 0.3 : 0), radius: 2)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .onHover { hover = $0 }
        .accessibilityLabel(L10n.tr("Close"))
    }
}
