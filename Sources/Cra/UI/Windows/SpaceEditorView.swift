import SwiftUI

/// The profile picked for a space: Default (nil), an existing one, or a new one to make.
enum SpaceProfileChoice: Hashable {
    case existing(UUID?)
    case new
}

/// A new space in a window with no spaces of its own (incognito, Blank): name, icon, profile and, beside them,
/// Arc's theme editor (the same card Edit Theme Color… opens: pad, presets, intensity, grain, Auto / Light /
/// Dark). Other windows make a space on Arc's Create a Space page, and edit one from its menu.
struct SpaceEditorView: View {
    let profiles: [BrowserProfile]
    /// The Default profile's name (#666).
    let defaultProfileName: String
    /// The Search Engine picker's rows (#306) and the name of the default it falls back to.
    let searchEngines: [ChromiumSearchEngine]
    let defaultEngineName: String
    /// Title, icon, theme, profile, a new profile's name, and the search engine's keyword (nil: default).
    let onSave: (String, SpaceIcon, SpaceTheme, SpaceProfileChoice, String, String?) -> Void
    let onCancel: () -> Void

    @State private var title: String
    /// Saved as it is: an untouched symbol or empty icon stays what it was (#205).
    @State private var icon: SpaceIcon
    @State private var pickingIcon = false
    @State private var theme: SpaceTheme
    @State private var profile: SpaceProfileChoice
    @State private var newProfileName = ""
    /// The engine's keyword; empty is the default.
    @State private var searchEngine: String

    private static let emojis = ["🌱", "💼", "🏠", "🎨", "🧪", "📚", "🎮", "🎵", "🛒", "✈️", "💡", "🔥", "🌊", "🍕", "🐦", "🧑‍💻",
                                 "📈", "🧠", "❤️", "⭐️", "🌙", "☕️", "🏃", "📷", "🎬", "🧩", "🪴", "🏔️", "🛠️", "💰", "📝", "🎯"]

    /// `initialProfile` is the space's starting profile (Arc: the focused space's).
    init(profiles: [BrowserProfile], defaultProfileName: String = ProfileNames.defaultName, initialProfile: UUID? = nil,
         searchEngines: [ChromiumSearchEngine] = [], defaultEngineName: String = "Google",
         onSave: @escaping (String, SpaceIcon, SpaceTheme, SpaceProfileChoice, String, String?) -> Void, onCancel: @escaping () -> Void) {
        self.profiles = profiles
        self.defaultProfileName = defaultProfileName
        self.defaultEngineName = defaultEngineName
        self.searchEngines = searchEngines
        _searchEngine = State(initialValue: "")
        _profile = State(initialValue: .existing(initialProfile))
        self.onSave = onSave
        self.onCancel = onCancel
        _title = State(initialValue: "")
        _icon = State(initialValue: .newSpace)
        _theme = State(initialValue: SpaceColorPresets.newSpaceTheme())
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(L10n.tr("New Space")).font(.system(size: 16, weight: .semibold))
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    preview
                    HStack(spacing: 6) {
                        iconButton
                        TextField(L10n.tr("Name"), text: $title).textFieldStyle(.roundedBorder)
                            .onChange(of: title) { _, value in title = Space.limitedTitle(value) }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 4), count: 8), spacing: 4) {
                        ForEach(Self.emojis, id: \.self) { e in
                            Text(e).font(.system(size: 16)).frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: 6).fill(icon == .emoji(e) ? Color.accentColor.opacity(0.25) : .clear))
                                .onTapGesture { icon = .emoji(e) }
                        }
                    }
                    Divider()
                    profileSection
                    searchEngineSection
                    Spacer(minLength: 0)
                }
                .frame(width: 260)
                SpaceStyleEditor(theme: theme) { theme = $0 }
            }
            HStack {
                Button(L10n.tr("Cancel")) { onCancel() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.tr("Create Space")) {
                    onSave(title.isEmpty ? L10n.tr("Space") : title, icon, theme, profile, trimmedProfileName, searchEngine.isEmpty ? nil : searchEngine)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || (profile == .new && trimmedProfileName.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 651)
    }

    /// The space as the sidebar draws it, with the theme being edited.
    private var preview: some View {
        ZStack {
            SpaceBackground(palette: theme.palette)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    glyph(size: 15, color: theme.palette.textPrimary)
                    Text(title.isEmpty ? L10n.tr("Space") : title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.palette.textPrimary)
                    Spacer(minLength: 0)
                }
                RoundedRectangle(cornerRadius: 6).fill(theme.palette.selectedFill).frame(height: 24)
                RoundedRectangle(cornerRadius: 6).fill(theme.palette.hoverFill).frame(height: 24)
            }
            .padding(12)
        }
        .frame(width: 260, height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Arc's icon picker (Emoji / Icon / Remove Icon) in a popover, as Change Space Icon… opens
    /// it; the grid below keeps a few emoji one click away.
    private var iconButton: some View {
        Button { pickingIcon = true } label: {
            Group {
                if icon == .none {
                    Image(systemName: "face.dashed").font(.system(size: 14)).foregroundStyle(.secondary)
                } else {
                    glyph(size: 16, color: .primary)
                }
            }
            .frame(width: 28, height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(pickingIcon ? 0.14 : 0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.tr("Change Icon"))
        .accessibilityLabel(L10n.tr("Change Icon"))
        .popover(isPresented: $pickingIcon, arrowEdge: .bottom) {
            SpaceIconPicker(current: icon.emoji, currentSymbol: icon.symbol, currentImage: icon.image,
                            onPick: { icon = .emoji($0); pickingIcon = false },
                            onPickSymbol: { icon = .symbol($0); pickingIcon = false },
                            onPickImage: { icon = .image($0); pickingIcon = false },
                            onRemove: { icon = .none; pickingIcon = false })
        }
    }

    /// The icon as the sidebar draws it: an emoji, a symbol in the space's text colour, or the user's picture in its own colours.
    @ViewBuilder
    private func glyph(size: CGFloat, color: Color) -> some View {
        switch icon {
        case .emoji(let e): Text(e).font(.system(size: size))
        case .symbol(let name): SpaceSymbolImage(name: name, size: size - 2, weight: .medium).foregroundStyle(color)
        case .image(let data):
            if let image = SpaceIconImage.image(data, points: size + 2) { Image(nsImage: image) }
        case .none: EmptyView()
        }
    }

    private var trimmedProfileName: String { newProfileName.trimmingCharacters(in: .whitespaces) }

    /// Arc's copy: "Profiles make your Spaces truly separate…", or for a new profile "This Space will start fresh…".
    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Picker(L10n.tr("Profile"), selection: $profile) {
                    Text(defaultProfileName).tag(SpaceProfileChoice.existing(nil))
                    ForEach(profiles) { p in Text(p.name).tag(SpaceProfileChoice.existing(p.id)) }
                    Divider()
                    Text(L10n.tr("New Profile…")).tag(SpaceProfileChoice.new)
                }
                if profile == .new {
                    TextField(L10n.tr("Profile name"), text: $newProfileName).textFieldStyle(.roundedBorder)
                }
            }
            Text(profileNote).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// GitHub #306, not in Arc: the engine the command bar searches in this space.
    private var searchEngineSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(L10n.tr("Search Engine"), selection: $searchEngine) {
                Text(L10n.tr("Default (\(defaultEngineName))")).tag("")
                Divider()
                ForEach(searchEngines, id: \.keyword) { e in Text(e.name).tag(e.keyword) }
            }
            Text(L10n.tr("Searches from the command bar in this space go here. Default follows Settings."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var profileNote: String {
        if profile == .new {
            return L10n.tr("This Space will start fresh in your brand new Profile, signed out of every website.")
        }
        return L10n.tr("Profiles make your Spaces truly separate with their own logins, cookies and site data. Spaces with the same Profile share them.")
    }
}

extension Color {
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(round(ns.redComponent * 255)), Int(round(ns.greenComponent * 255)), Int(round(ns.blueComponent * 255)))
    }
}
