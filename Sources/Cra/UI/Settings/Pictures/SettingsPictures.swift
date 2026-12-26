import SwiftUI

/// The pictures on Settings rows for settings that change how Cra looks (see SettingsArt.swift
/// for the parts).
enum SettingsArt {
    /// Favicon colours for made-up tabs.
    static let blue = Color(hex: "#4285F4")
    static let red = Color(hex: "#EA4335")
    static let yellow = Color(hex: "#FBBC05")
    static let green = Color(hex: "#34A853")
    static let purple = Color(hex: "#9B51E0")
}

// MARK: - Tabs

extension SettingsArt {
    /// A new tab lands at the top of the list.
    static var newTabsAtTop: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(selected: true, symbol: "sparkle", ink: t.ink)
                ArtTabRow(favicon: yellow, title: 0.7)
                ArtTabRow(favicon: green, title: 0.45)
                ArtTabRow(favicon: blue, title: 0.8)
                ArtTabRow(favicon: red, title: 0.55)
            }
            .at(12, 3)
            ArtSymbol(name: "arrow.up", size: 11, color: t.ink, weight: .heavy).at(69, 4)
        }
    }

    /// A new folder lands at the top of Pinned, above the pinned tabs, its name ready to type (#1649).
    static var newFoldersAtTop: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(title: 0.5, selected: true, symbol: "folder", ink: t.ink)
                ArtTabRow(favicon: blue, title: 0.7)
                ArtTabRow(favicon: red, title: 0.45)
                ArtTabRow(favicon: green, title: 0.8)
                ArtTabRow(favicon: yellow, title: 0.55)
            }
            .at(12, 3)
            ArtSymbol(name: "arrow.up", size: 11, color: t.ink, weight: .heavy).at(69, 4)
        }
    }

    /// The New Tab button sits above the tabs instead of under them.
    static var newTabButtonAtTop: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(title: 0.45, selected: true, symbol: "plus", ink: t.ink)
                Rectangle().fill(Color.white.opacity(0.6)).frame(width: 46, height: 0.6).padding(.vertical, 1.5)
                ArtTabRow(favicon: blue, title: 0.7)
                ArtTabRow(favicon: red, title: 0.5)
                ArtTabRow(favicon: green, title: 0.8)
            }
            .at(18, 3)
        }
    }

    /// Discussions #637: the tabs closer together, more of them in the same sidebar.
    /// GitHub #971, after Dia: an open folder and its tabs on Dia's card, closed rows flat around it.
    static var folderCards: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: red, title: 0.55, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    ArtTabRow(favicon: Color.white.opacity(0.85), width: 42, title: 0.5, symbol: "folder", height: 7)
                    ArtTabRow(favicon: green, width: 42, title: 0.6, selected: true, height: 7)
                    ArtTabRow(favicon: yellow, width: 42, title: 0.45, height: 7)
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.black.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Color.black.opacity(0.1), lineWidth: 0.5)))
                ArtTabRow(favicon: purple, title: 0.65, height: 7)
            }
            .at(18, 3)
        }
    }

    /// Site icons on folders (Discord, Ady): two folders on cards, the open one on its card, each with the site icon of its
    /// first tab as in Dia, or with the switch off Arc's folder (GroupIcon).
    static func siteIconsOnFolders(_ on: Bool) -> some View {
        let t = ArtTint.mint
        let folder = Color.white.opacity(0.85)
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: on ? blue : folder, title: 0.5, symbol: on ? nil : "folder", height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    ArtTabRow(favicon: on ? green : folder, width: 42, title: 0.55, symbol: on ? nil : "folder", height: 7)
                    ArtTabRow(favicon: green, width: 42, title: 0.6, selected: true, height: 7)
                    ArtTabRow(favicon: yellow, width: 42, title: 0.45, height: 7)
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.black.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Color.black.opacity(0.1), lineWidth: 0.5)))
                ArtTabRow(favicon: purple, title: 0.65, height: 7)
            }
            .at(18, 3)
        }
    }

    /// Discussion #1031: a closed folder, a plain row, keeps its loaded tabs in sight under it, the open tab among them
    /// (FolderPeek.shown). They sit one level in, a favicon's width, as the sidebar indents by CraMetrics.indent.
    static var loadedTabsInClosedFolders: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: red, title: 0.55, height: 7)
                ArtTabRow(title: 0.5, symbol: "folder", height: 7)
                ArtTabRow(favicon: green, width: 41, title: 0.6, selected: true, height: 7).padding(.leading, 5)
                ArtTabRow(favicon: yellow, width: 41, title: 0.45, height: 7).padding(.leading, 5)
                ArtTabRow(favicon: blue, title: 0.65, height: 7)
            }
            .at(18, 3)
        }
    }

    /// Discussion #915: two folders, each with its tabs one level in under it, whose icons take the folder's place
    /// (FolderIconLook): an emoji in its own colors, and a symbol in the folder's black, with Apple Intelligence's
    /// sparkles beside it for the symbols it suggests.
    static var moreFolderIcons: some View {
        let t = ArtTint.rose
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: blue, title: 0.55, height: 7)
                ArtTabRow(title: 0.45, emoji: "🍕", height: 7)
                ArtTabRow(favicon: yellow, width: 41, title: 0.6, height: 7).padding(.leading, 5)
                ArtTabRow(title: 0.5, symbol: "music.note", height: 7)
                ArtTabRow(favicon: green, width: 41, title: 0.5, selected: true, height: 7).padding(.leading, 5)
            }
            .at(18, 3)
            ArtSymbol(name: "sparkles", size: 8, color: t.ink, weight: .bold).at(73, 29)
        }
    }

    /// The sidebar's rows drawn at the Tab height and Text size the sliders set (Discussions #637, TabSize): Arc's
    /// 40 pt row is 9 of the picture's points, its 14 pt title a 2.2 pt line, so lower rows fit more of them.
    static func tabSize(_ size: TabSize) -> some View {
        let t = ArtTint.mint
        let rows: [(Color, CGFloat)] = [(blue, 0.7), (red, 0.5), (yellow, 0.8), (green, 0.45), (purple, 0.65), (blue, 0.55), (red, 0.6)]
        let h = size.rowHeight * 9 / 40, text = size.textSize / 14
        return ArtKeyed(key: [size.rowHeight, size.textSize, size.roundness.factor]) {
            ArtCanvas(tint: t) {
                ArtSidebar(tint: t) {
                    ArtTabRow(favicon: green, title: 0.6, selected: true, height: h, text: text,
                              corner: min(2.5 * size.roundness.factor, h / 2))
                    ForEach(rows.indices, id: \.self) { i in
                        ArtTabRow(favicon: rows[i].0, title: rows[i].1, height: h, text: text)
                    }
                }
                .clipped()
                .at(18, 3)
            }
        }
    }

    /// Tab colors (#2178, not in Arc): rows tinted with the colour picked under Tab Color; off, the same rows plain.
    static func tabColors(_ on: Bool) -> some View {
        let t = ArtTint.mint
        let rows: [(Color, CGFloat, Color?)] = [(red, 0.5, red), (yellow, 0.8, nil), (green, 0.45, purple), (purple, 0.65, nil), (blue, 0.55, yellow)]
        return ArtKeyed(key: on) {
            ArtCanvas(tint: t) {
                ArtSidebar(tint: t) {
                    ArtTabRow(favicon: green, title: 0.6, selected: true)
                    ForEach(rows.indices, id: \.self) { i in
                        ArtTabRow(favicon: rows[i].0, title: rows[i].1, fill: on ? rows[i].2?.opacity(0.3) : nil)
                    }
                }
                .clipped()
                .at(18, 3)
            }
        }
    }

    /// Favorites per row (Discord #help, Abid; not in Arc): two rows of favorites, `perRow` to a row, over two tabs.
    /// Arc's four are its 47 pt tiles; past four they are the narrow sidebar's small squares.
    static func favoritesPerRow(_ perRow: Int) -> some View {
        let t = ArtTint.sky
        let logos = [blue, red, yellow, green, purple, blue, red, green]
        let n = FavoritesLayout.clampedPerRow(perRow), gap: CGFloat = n > 4 ? 1.2 : 1.6
        let w = (34 - CGFloat(n - 1) * gap) / CGFloat(n), h = n > 4 ? w : 7.5
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t, width: 40) {
                VStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { r in
                        HStack(spacing: gap) {
                            ForEach(0..<n, id: \.self) { c in
                                RoundedRectangle(cornerRadius: min(2.5, w / 3), style: .continuous)
                                    .fill(Color.white.opacity(r == 0 && c == 0 ? 1 : 0.55))
                                    .frame(width: w, height: h)
                                    .overlay(RoundedRectangle(cornerRadius: 0.8, style: .continuous)
                                        .fill(logos[(r * n + c) % logos.count]).frame(width: min(5, w * 0.55), height: min(5, w * 0.55)))
                            }
                        }
                    }
                }
                .frame(width: 34)
                .padding(.bottom, 1)
                ArtTabRow(favicon: green, width: 34, title: 0.6, selected: true, height: 6)
                ArtTabRow(favicon: blue, width: 34, title: 0.45, height: 6)
                ArtTabRow(favicon: purple, width: 34, title: 0.7, height: 6)
            }
            .at(24, 3)
        }
    }

    /// Discussions #1456 (as in Zen; not in Arc): ten favorites four to a row over two tabs, the last row's two
    /// tiles stretched across the whole width.
    static var stretchLastFavoritesRow: some View {
        let t = ArtTint.mint
        let logos = [blue, red, yellow, green, purple, blue, red, green, yellow, purple]
        let gap: CGFloat = 1.6, tileWidth = (34 - 3 * gap) / 4
        return ArtKeyed(key: "stretchLastFavoritesRow") {
            ArtCanvas(tint: t) {
                ArtSidebar(tint: t, width: 40) {
                    VStack(spacing: gap) {
                        ForEach(0..<2, id: \.self) { r in
                            HStack(spacing: gap) {
                                ForEach(0..<4, id: \.self) { c in
                                    ArtFavorite(logo: logos[r * 4 + c], width: tileWidth, height: 7.5, selected: r == 0 && c == 0)
                                }
                            }
                        }
                        HStack(spacing: gap) {
                            ForEach(8..<10, id: \.self) { i in
                                ArtFavorite(logo: logos[i], width: (34 - gap) / 2, height: 7.5)
                            }
                        }
                    }
                    .frame(width: 34)
                    .padding(.bottom, 1)
                    ArtTabRow(favicon: green, width: 34, title: 0.6, selected: true, height: 6)
                    ArtTabRow(favicon: blue, width: 34, title: 0.45, height: 6)
                }
                .at(24, 3)
            }
        }
    }

    /// Discussions #988 (tronic1983): a narrow sidebar that still holds seven pinned extensions in one row, four
    /// square favorites per row and every space's icon in the dock.
    static var narrowSidebar: some View {
        let t = ArtTint.peach
        let logos = [blue, red, yellow, green, purple, blue, red, green]
        let spaces = ["house.fill", "briefcase.fill", "star.fill", "book.fill", "music.note", "leaf.fill"]
        return ArtKeyed(key: "narrowSidebar") {
            ArtCanvas(tint: t) {
                ArtSidebar(tint: t, width: 40) {
                    HStack(spacing: 1) {
                        ForEach(0..<7, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 0.8, style: .continuous).fill(Color.white.opacity(0.55)).frame(width: 3.86, height: 4)
                                .overlay(Circle().fill(logos[i]).frame(width: 2, height: 2))
                        }
                    }
                    .padding(.bottom, 1)
                    VStack(spacing: 1.3) {
                        ForEach(0..<2, id: \.self) { r in
                            HStack(spacing: 1.3) {
                                ForEach(0..<4, id: \.self) { c in
                                    ArtFavorite(logo: logos[r * 4 + c], width: 7.5, height: 7.5, selected: r == 0 && c == 0)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 1)
                    ArtTabRow(favicon: green, width: 34, title: 0.6, selected: true, height: 6)
                    ArtTabRow(favicon: blue, width: 34, title: 0.45, height: 6)
                    Spacer(minLength: 0)
                    HStack(spacing: 1.6) {
                        ForEach(spaces.indices, id: \.self) { i in
                            ArtSymbol(name: spaces[i], size: 3.6, color: i == 0 ? t.ink : Color.black.opacity(0.35), weight: .bold)
                                .frame(width: 4, height: 4)
                        }
                    }
                    .frame(width: 34)
                }
                .at(24, 3)
            }
        }
    }

    /// Not in Arc, after Dia: the pointer rests on a tab, and a card beside the sidebar shows its name over Pin, Add to
    /// Favorites, Split View and Ask on Page (TabHoverCard).
    static var tabHoverCard: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t, width: 40) {
                ArtTabRow(favicon: blue, width: 34, title: 0.6, selected: true, height: 7)
                ArtTabRow(favicon: red, width: 34, title: 0.5, height: 7)
                ArtTabRow(favicon: green, width: 34, title: 0.8, height: 7)
                ArtTabRow(favicon: yellow, width: 34, title: 0.45, height: 7)
                ArtTabRow(favicon: purple, width: 34, title: 0.65, height: 7)
            }
            .at(6, 3)
            ArtCard(width: 36, height: 22) {
                VStack(alignment: .leading, spacing: 3.5) {
                    ArtLines(count: 2, width: 28, height: 2, spacing: 2, color: Color(white: 0.6)).padding(.leading, 3.5)
                    HStack(spacing: 0) {
                        ForEach(["pin", "star", "rectangle.split.2x1", "bubble.left"], id: \.self) { name in
                            ArtSymbol(name: name, size: 4.5, color: Color(white: 0.45), weight: .medium).frame(width: 9)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .at(48, 14.5)
            ArtCursor(size: 8).at(28, 23)
        }
    }

    /// The open favorite's rim in its logo's colours.
    static var favoriteLogoOutline: some View {
        let t = ArtTint.lemon
        let logo = AngularGradient(colors: [red, yellow, green, blue, red], center: .center)
        return ArtCanvas(tint: t) {
            HStack(spacing: 4) {
                ArtFavorite(logo: blue, width: 20, height: 16)
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white)
                    .frame(width: 20, height: 16)
                    .overlay(Circle().fill(logo).frame(width: 7, height: 7))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(logo, lineWidth: 1.6).padding(-2))
                ArtFavorite(logo: purple, width: 20, height: 16)
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(t.theme))
            .artLift()
            .at(9, 14)
        }
    }

    /// The page reaches the window's edges, with no margin round it.
    static var edgeToEdge: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, edgeToEdge: true) {
                VStack(alignment: .leading, spacing: 4) {
                    t.ink.opacity(0.7).frame(height: 16)
                        .overlay(ArtSymbol(name: "arrow.up.left.and.arrow.down.right", size: 8, color: .white, weight: .bold))
                    ArtLines(count: 4, width: 36).padding(.leading, 4)
                }
            }
            .at(9, 5)
        }
    }

    /// A light-only page drawn dark, its text turned light, with the moon on it (Discussion #751).
    static var darkWebsites: some View {
        let t = ArtTint.mauve
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                ZStack(alignment: .topLeading) {
                    Color(white: 0.14)
                    ArtLines(count: 5, width: 36, color: Color(white: 0.42)).padding(.leading, 4).padding(.top, 5)
                    ArtSymbol(name: "moon.fill", size: 9, color: Color(white: 0.88), weight: .bold).at(38, 26)
                }
                .frame(width: 50, height: 42, alignment: .topLeading)
            }
            .at(9, 5)
        }
    }

    /// The room round the page, drawn at the margin the slider sets (Ideas #366): 6 of the picture's points
    /// at Arc's 10, less than one at 1.
    static func pageMargin(_ margin: Double) -> some View {
        let t = ArtTint.lemon
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, margin: CGFloat(PageMargin.clamped(margin)) * 0.6) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
        }
    }

    /// Edge to edge, the page keeps its rounded corners: no margin, only the round (#582).
    static var edgeToEdgeRounded: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, edgeToEdge: true, roundedPage: true) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
        }
    }

    /// A miniature of the address field, four Favorites and the active tab.
    static func liquidGlassSidebarControls(activeOnly: Bool) -> some View {
        let t = ArtTint.lavender
        let logos = [blue, red, green, purple]
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtLights().padding(.bottom, 1)
                ArtTabRow(width: 46, title: 0.65, symbol: "magnifyingglass", ink: t.ink, height: 8)
                    .background(glassSurface(opacity: activeOnly ? 0 : 1))
                HStack(spacing: 2) {
                    ForEach(logos.indices, id: \.self) { i in
                        ArtFavorite(logo: logos[i], width: 10, height: 9)
                            .overlay(glassRim(opacity: activeOnly ? 0 : 1))
                    }
                }
                ArtTabRow(favicon: yellow, title: 0.65, height: 9)
                    .background(glassSurface(opacity: 1))
                ArtTabRow(favicon: blue, title: 0.45, height: 8)
            }
            .at(18, 3)
        }
    }

    /// A closer look at the active row as the opacity slider moves.
    static func glassOpacity(_ percent: Double) -> some View {
        let t = ArtTint.lavender
        let opacity = AppSettings.clampedSidebarGlassOpacity(percent) / 100
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t, width: 68, height: 36) {
                ArtTabRow(favicon: yellow, width: 62, title: 0.65, height: 15, text: 1.35)
                    .background(glassSurface(opacity: opacity))
                ArtTabRow(favicon: blue, width: 62, title: 0.45, height: 13, text: 1.35)
            }
            .at(10, 10)
        }
    }

    private static func glassSurface(opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(Color.white.opacity(0.35 + 0.25 * opacity))
            .overlay(glassRim(opacity: opacity))
    }

    private static func glassRim(opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white, ArtTint.lavender.ink.opacity(0.25), .white],
                                         startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            .opacity(opacity)
    }

    /// The sidebar a dark glass, the desktop's colours showing through it (#366).
    static var translucentSidebar: some View {
        let t = ArtTint.rose
        return ArtCanvas(tint: t) {
            // The desktop behind the window: two soft shapes the glass lets through.
            Circle().fill(ArtTint.lemon.theme).frame(width: 26, height: 26).blur(radius: 1).at(4, 22)
            Circle().fill(ArtTint.sky.theme).frame(width: 22, height: 22).blur(radius: 1).at(-2, 2)
            ArtWindow(tint: t, glass: true) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
        }
    }

    /// The sidebar in the colour at the top of the page, one band with the page's header (PageTint).
    static var sidebarFollowsPage: some View {
        let site = Color(red: 0.13, green: 0.42, blue: 0.33)
        let t = ArtTint(bg: ArtTint.mint.bg, theme: site, ink: Color(white: 0.92))
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                VStack(alignment: .leading, spacing: 4) {
                    site.frame(height: 10)
                    ArtLines(count: 4, width: 36).padding(.leading, 4)
                }
            }
            .at(9, 5)
        }
    }

    /// The dark floating sidebar out over the page, with Arc's thin white line just inside its rounded edge (#1219, #1277).
    static var floatingSidebarOutline: some View {
        let t = ArtTint.slate
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, sidebar: false) {
                ArtLines(count: 5, width: 36).padding(.leading, 24).padding(.top, 4)
            }
            .at(9, 5)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(white: 0.16))
                ArtLights().at(3, 3.5)
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Color.white.opacity(i == 1 ? 0.32 : 0.14))
                        .frame(width: 15, height: 3.2)
                        .at(2.5, 10 + CGFloat(i) * 5.2)
                }
                RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.white.opacity(0.9), lineWidth: 0.8)
            }
            .frame(width: 20, height: 42, alignment: .topLeading)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .at(11, 7)
        }
    }

    /// The now-playing card at the bottom of the sidebar in the space's own colour, a selected tab's
    /// white over it, with its play controls (#366).
    static var nowPlayingTint: some View {
        let t = ArtTint.mauve
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
            ZStack {
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(t.theme.blendedToward(.white, NowPlayingTint.selectedWhite(dark: false)))
                HStack(spacing: 1.6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(t.ink.opacity(0.7)).frame(width: i == 1 ? 2.2 : 1.5, height: i == 1 ? 2.2 : 1.5)
                    }
                }
            }
            .frame(width: 13, height: 6)
            .at(11.5, 42)
        }
    }

    /// Arc's now-playing card at the bottom of the sidebar, in its white with its play controls, the switch's "on" (#1317).
    static var sidebarPlayer: some View {
        let t = ArtTint.slate
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
            ZStack {
                RoundedRectangle(cornerRadius: 1.2, style: .continuous).fill(Color.white)
                HStack(spacing: 1.6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(Color.black.opacity(0.6)).frame(width: i == 1 ? 2.2 : 1.5, height: i == 1 ? 2.2 : 1.5)
                    }
                }
            }
            .frame(width: 13, height: 6)
            .shadow(color: .black.opacity(0.18), radius: 0.8, y: 0.4)
            .at(11.5, 42)
        }
    }

    /// The album cover and the expanded card share the same colours.
    static var nowPlayingGradient: some View {
        let t = ArtTint.mauve
        let wash = LinearGradient(colors: [ArtTint.peach.theme, ArtTint.rose.theme, ArtTint.lavender.theme, ArtTint.sky.theme],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 2) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(wash)
                    .overlay(Color.white.opacity(0.28).clipShape(RoundedRectangle(cornerRadius: 3)))
                RoundedRectangle(cornerRadius: 1.4).fill(wash).frame(width: 8, height: 8).at(3, 3)
                Capsule().fill(t.ink).frame(width: 14, height: 1.6).at(13, 4)
                Capsule().fill(t.ink.opacity(0.5)).frame(width: 9, height: 1.2).at(13, 8)
                Capsule().fill(t.ink.opacity(0.4)).frame(width: 25, height: 1).at(3, 13)
                Image(systemName: "play.fill").font(.system(size: 5)).foregroundStyle(t.ink).at(13, 16)
            }
            .frame(width: 31, height: 23)
            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
            .at(10, 26)
        }
    }

    /// The island player at the bottom of the sidebar: a bar with a tab row's corners in the player's own white, its
    /// artwork, a line of title and level bars (Discussion #761).
    static var nowPlayingIsland: some View {
        let t = ArtTint.mauve
        let cover = ArtTint.peach.theme
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.2, style: .continuous).fill(t.theme.blendedToward(.white, 0.9))
                HStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 0.7, style: .continuous).fill(cover).frame(width: 3.4, height: 3.4)
                    Capsule().fill(t.ink.opacity(0.6)).frame(width: 3.6, height: 1)
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: 0.45) {
                        ForEach([1.8, 2.8, 1.3, 2.3], id: \.self) { h in
                            Capsule().fill(t.ink.opacity(0.6)).frame(width: 0.6, height: h)
                        }
                    }
                }
                .padding(.horizontal, 0.9)
            }
            .frame(width: 13, height: 5.4)
            .clipShape(RoundedRectangle(cornerRadius: 1.2, style: .continuous))
            .at(11.5, 42)
        }
    }

    /// The page fills the card, and the toolbar slides in over its top where the pointer is.
    static var autoHideToolbar: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
                    VStack(spacing: 0) {
                        HStack(spacing: 2) {
                            Capsule().fill(t.ink.opacity(0.7)).frame(width: 22, height: 3)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 3).frame(height: 7)
                        .background(Color.white)
                        Rectangle().fill(Color.black.opacity(0.14)).frame(height: 0.6)
                    }
                    .artLift(1)
                }
            }
            .at(9, 5)
            ArtCursor(size: 8).at(48, 2)
        }
    }

    /// The sidebar, traffic lights and all, on the window's right (#464).
    static var sidebarOnRight: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, sidebarOnRight: true) {
                ArtLines(count: 5, width: 36).padding(.leading, 4).padding(.top, 4)
            }
            .at(9, 5)
        }
    }

    /// The space's name at the top and its icon at the bottom of the sidebar.
    /// Settings ▸ Tabs ▸ Space header: the space's name above its tabs, with several spaces' icons at the bottom.
    static var spaceHeaderAnySpaces: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                HStack(spacing: 3) {
                    ArtSymbol(name: "briefcase.fill", size: 5.5, color: t.ink, weight: .bold)
                    Capsule().fill(Color.black.opacity(0.4)).frame(width: 18, height: 2.6)
                }
                .padding(.horizontal, 3).frame(height: 9)
                ArtTabRow(favicon: blue, title: 0.7, selected: true)
                ArtTabRow(favicon: red, title: 0.5)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Spacer()
                    ArtSymbol(name: "briefcase.fill", size: 5.5, color: t.ink, weight: .bold)
                    Circle().fill(Color.white.opacity(0.6)).frame(width: 2.5, height: 2.5)
                    Circle().fill(Color.white.opacity(0.6)).frame(width: 2.5, height: 2.5)
                    Spacer()
                }
            }
            .at(18, 3)
        }
    }

    static var spaceHeader: some View {
        let t = ArtTint.mauve
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                HStack(spacing: 3) {
                    ArtSymbol(name: "star.fill", size: 5.5, color: t.ink, weight: .bold)
                    Capsule().fill(Color.black.opacity(0.4)).frame(width: 18, height: 2.6)
                }
                .padding(.horizontal, 3).frame(height: 9)
                ArtTabRow(favicon: blue, title: 0.7, selected: true)
                ArtTabRow(favicon: green, title: 0.5)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Spacer()
                    ArtSymbol(name: "star.fill", size: 5.5, color: t.ink, weight: .bold)
                    Circle().fill(Color.white.opacity(0.6)).frame(width: 2.5, height: 2.5)
                    Spacer()
                }
            }
            .at(18, 3)
        }
    }
}

// MARK: - Command bar

extension SettingsArt {
    /// The command bar after Tab on a site: filled with the site's colour, its pill before the field (#457).
    /// The bar over a page, the page's colours showing through its glass, a bright rim round it (Discussion #2011).
    static var liquidGlassCommandBar: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            LinearGradient(colors: [Color(hex: "#FF8A65"), Color(hex: "#7E57C2"), Color(hex: "#29B6F6")],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: 70, height: 46).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous)).at(9, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    ArtSymbol(name: "magnifyingglass", size: 3.4, color: .white, weight: .bold)
                    Capsule().fill(Color.white.opacity(0.85)).frame(width: 18, height: 2)
                }
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: 42, height: 0.5)
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(Color.white.opacity(i == 0 ? 0.8 : 0.55)).frame(width: CGFloat(30 - i * 5), height: 1.8)
                }
            }
            .padding(4)
            .frame(width: 50, height: 30, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.7), lineWidth: 0.6))
            .artLift(2)
            .at(19, 13)
        }
    }

    static var commandBarSiteColor: some View {
        let t = ArtTint.rose
        let site = Color(hex: "#FF0000")
        return ArtCanvas(tint: t) {
            ZStack(alignment: .topLeading) {
                Color(red: 75 / 255, green: 35 / 255, blue: 35 / 255)
                HStack(spacing: 3) {
                    Capsule().fill(site).frame(width: 15, height: 6)
                    Capsule().fill(Color.white.opacity(0.45)).frame(width: 22, height: 2.4)
                }
                .at(5, 5)
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 60, height: 0.6).at(5, 15)
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(site).frame(width: 60, height: 7)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.9)).frame(width: 30, height: 2.2).padding(.leading, 4)
                        }
                    ArtLines(count: 2, width: 40, color: Color.white.opacity(0.35)).padding(.leading, 4)
                }
                .at(5, 19)
            }
            .frame(width: 70, height: 42, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 2.5, y: 1)
            .at(9, 7)
        }
    }

    /// A site search completed to an earlier search on the site, which is the first row, with another one and then what is typed under it (#2478).
    static var siteSearchHistory: some View {
        let t = ArtTint.rose
        let site = Color(hex: "#FF0000")
        return ArtCanvas(tint: t) {
            ZStack(alignment: .topLeading) {
                Color(red: 42 / 255, green: 40 / 255, blue: 42 / 255)
                HStack(spacing: 3) {
                    Capsule().fill(site).frame(width: 15, height: 6)
                    HStack(spacing: 0.5) {
                        Capsule().fill(Color.white.opacity(0.75)).frame(width: 9, height: 2.4)
                        RoundedRectangle(cornerRadius: 1, style: .continuous).fill(Color.white.opacity(0.3)).frame(width: 19, height: 5)
                    }
                }
                .at(5, 4)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(site).frame(width: 60, height: 7)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 3) {
                            Image(systemName: "magnifyingglass").font(.system(size: 5, weight: .semibold)).foregroundStyle(Color.white)
                            Capsule().fill(Color.white.opacity(0.9)).frame(width: 28, height: 2.2)
                        }
                        .padding(.leading, 3)
                    }
                    .at(5, 13)
                VStack(alignment: .leading, spacing: 2.5) {
                    ForEach([22, 9], id: \.self) { width in
                        HStack(spacing: 3) {
                            Image(systemName: "magnifyingglass").font(.system(size: 5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.7))
                            Capsule().fill(Color.white.opacity(0.5)).frame(width: CGFloat(width), height: 2.2)
                        }
                    }
                }
                .at(8, 23)
            }
            .frame(width: 70, height: 42, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 2.5, y: 1)
            .at(9, 7)
        }
    }
}

// MARK: - Videos

extension SettingsArt {
    /// Advanced ▸ "Full-screen videos in their own Space": two Spaces side by side, the browser window on one with the
    /// video's tab standing in for it, the video alone and black on the other.
    static var fullscreenVideosOwnSpace: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, width: 38, height: 30, rows: 3) {
                ZStack {
                    t.theme.opacity(0.35)
                    ArtSymbol(name: "play.rectangle.fill", size: 7, color: t.ink)
                }
            }
            .at(4, 13)
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black)
                ArtSymbol(name: "play.fill", size: 9, color: .white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Capsule().fill(Color.white.opacity(0.35)).frame(width: 28, height: 1.4)
                    .overlay(alignment: .leading) { Capsule().fill(t.theme).frame(width: 11, height: 1.4) }
                    .padding(.leading, 5).padding(.bottom, 4)
            }
            .frame(width: 38, height: 30)
            .artLift()
            .at(46, 13)
            // The two Spaces' dots, as Mission Control's strip.
            HStack(spacing: 32) {
                Circle().fill(t.ink.opacity(0.4)).frame(width: 3, height: 3)
                Circle().fill(t.ink).frame(width: 3, height: 3)
            }
            .at(22, 47)
        }
    }
}

extension SettingsArt {
    /// Behavior ▸ "Tuck Picture in Picture away at the screen’s edge": the browser window whole, the video past the
    /// screen's right edge but for a strip with the chevron that brings it back (PictureInPictureStripView).
    static var pictureInPictureTucksAway: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, width: 60, height: 40, rows: 4) {
                ArtLines(count: 5, width: 28).padding(.leading, 4).padding(.top, 4)
            }
            .at(8, 9)
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black)
                .frame(width: 40, height: 24)
                .overlay(alignment: .leading) {
                    ArtSymbol(name: "chevron.compact.left", size: 9, color: .white, weight: .semibold).frame(width: 11)
                }
                .artLift()
                .at(77, 17)
        }
    }
}

// MARK: - Extensions

extension SettingsArt {
    /// After Dia 1.59: an extension's side panel beside the page, its icon, name and ✕ on the window's colour and its
    /// page on a rounded card of its own under them (ExtensionSidePanelLook.headerAbove).
    static var sidePanelHeaderAbove: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3) {
                ZStack(alignment: .topLeading) {
                    t.theme
                    ArtLines(count: 5, width: 22).padding(.leading, 4).padding(.top, 4)
                        .frame(width: 30, height: 42, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.white))
                    HStack(spacing: 1.5) {
                        RoundedRectangle(cornerRadius: 0.6, style: .continuous).fill(t.ink).frame(width: 2.6, height: 2.6)
                        Capsule().fill(Color.black.opacity(0.35)).frame(width: 7, height: 1.6)
                        Spacer(minLength: 0)
                        ArtSymbol(name: "xmark", size: 2.6, color: Color.black.opacity(0.45), weight: .bold)
                    }
                    .padding(.horizontal, 1.5)
                    .frame(width: 18, height: 6)
                    .at(32, 0)
                    ArtLines(count: 3, width: 12, height: 1.4, spacing: 2).padding(.leading, 2.5).padding(.top, 3)
                        .frame(width: 18, height: 36, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.white))
                        .at(32, 6)
                }
            }
            .at(9, 5)
        }
    }

    /// Settings ▸ Extensions ▸ Popups (#1379): an extension's popup hanging from its toolbar button by an arrow.
    static var extensionPopupsAttachedToIcon: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3, toolbar: true) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 4, width: 26).padding(.leading, 4).padding(.top, 5)
                    // The extension's button at the toolbar's right end.
                    RoundedRectangle(cornerRadius: 0.8, style: .continuous).fill(t.ink)
                        .frame(width: 3.6, height: 3.6)
                        .at(41, -4.8)
                    ArtPopoverShape(arrowX: 18.8, arrowHeight: 2.6)
                        .fill(Color.white)
                        .overlay(ArtPopoverShape(arrowX: 18.8, arrowHeight: 2.6).stroke(t.ink.opacity(0.35), lineWidth: 0.5))
                        .frame(width: 24, height: 26)
                        .artLift(2)
                        .at(24, 0.6)
                    ArtLines(count: 4, width: 16, height: 1.6, spacing: 2.4, color: t.theme.opacity(0.7))
                        .at(28, 7)
                }
            }
            .at(9, 5)
        }
    }
}

/// A popover: a rounded body with an arrow on its top edge at `arrowX` (#1379's picture).
struct ArtPopoverShape: Shape {
    var arrowX: CGFloat
    var arrowHeight: CGFloat
    func path(in rect: CGRect) -> Path {
        let top = rect.minY + arrowHeight, half = arrowHeight * 1.1
        var p = Path(roundedRect: CGRect(x: rect.minX, y: top, width: rect.width, height: rect.height - arrowHeight),
                     cornerRadius: 2.5, style: .continuous)
        p.move(to: CGPoint(x: rect.minX + arrowX - half, y: top + 0.5))
        p.addLine(to: CGPoint(x: rect.minX + arrowX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + arrowX + half, y: top + 0.5))
        p.closeSubpath()
        return p
    }
}

// MARK: New tab opens (Settings ▸ Tabs)

extension SettingsArt {
    /// ⌘T opens Arc's command bar over the page: the page dimmed, the bar with its rows in the middle.
    static var newTabCommandBar: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 5, width: 40).padding(.leading, 4).padding(.top, 5)
                    Color.black.opacity(0.12)
                    VStack(alignment: .leading, spacing: 1.6) {
                        HStack(spacing: 1.5) {
                            ArtSymbol(name: "magnifyingglass", size: 3.2, color: t.ink, weight: .bold)
                            Capsule().fill(ArtTint.line).frame(width: 14, height: 1.6)
                        }
                        .frame(height: 4.5)
                        Rectangle().fill(ArtTint.faint).frame(width: 28, height: 0.5)
                        ForEach(0..<3, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 0.8).fill(i == 0 ? t.ink.opacity(0.85) : ArtTint.faint).frame(width: 28, height: 2.6)
                        }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 1.8, style: .continuous).fill(Color.white).artLift(1.2))
                    .at(10, 9)
                }
            }
            .at(9, 5)
        }
    }

    /// ⌘T opens a New Tab with the home page: the Cra mark, the search box and a row of sites on the empty card.
    static var newTabHomePage: some View {
        let t = ArtTint.mint
        let sites: [Color] = [Color(hex: "#F4B400"), Color(hex: "#4285F4"), Color(hex: "#DB4437"), Color(hex: "#0F9D58")]
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, selected: 0) {
                VStack(spacing: 2.6) {
                    Circle().fill(t.ink.opacity(0.85)).frame(width: 5, height: 5)
                    HStack(spacing: 1.5) {
                        ArtSymbol(name: "magnifyingglass", size: 3.2, color: t.ink, weight: .bold)
                        Capsule().fill(ArtTint.line).frame(width: 13, height: 1.6)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 2)
                    .frame(width: 32, height: 5.5)
                    .background(RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(Color.white).artLift(1))
                    HStack(spacing: 2) {
                        ForEach(sites.indices, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1.2, style: .continuous).fill(Color.black.opacity(0.05)).frame(width: 5.5, height: 5.5)
                                .overlay(Circle().fill(sites[i]).frame(width: 2.6, height: 2.6))
                        }
                    }
                }
                .frame(width: 50, height: 42)
                .background(t.theme.opacity(0.12))
            }
            .at(9, 5)
        }
    }

    /// Web Page (#2008): the new tab is a page of its own, an extension's grid of sites, a puzzle piece by it.
    static var newTabWebPage: some View {
        let t = ArtTint.sky
        let tiles: [Color] = [Color(hex: "#F4B400"), Color(hex: "#4285F4"), Color(hex: "#DB4437"), Color(hex: "#0F9D58"),
                              Color(hex: "#AB47BC"), Color(hex: "#FF7043")]
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, selected: 0) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(9), spacing: 3), count: 3), spacing: 3) {
                    ForEach(tiles.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1.6, style: .continuous).fill(tiles[i].opacity(0.85)).frame(width: 9, height: 7)
                    }
                }
                .frame(width: 50, height: 42)
                .background(Color(hex: "#1F2A44").opacity(0.9))
            }
            .at(9, 5)
            ArtSymbol(name: "puzzlepiece.extension.fill", size: 7, color: t.ink, weight: .bold).at(72, 40)
        }
    }
}

// MARK: Address bar (Settings ▸ General)

extension SettingsArt {
    /// The address bar at the top of the sidebar: the field in the space colour's ink above the tabs, the page with
    /// nothing across its top.
    static var addressBarSidebar: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t)
                .overlay(alignment: .topLeading) { addressField(t, width: 13).at(2.5, 9.2) }
                .at(9, 5)
        }
    }

    /// The address bar in a toolbar above the page: the field in the ink across the page's top, the sidebar only tabs.
    static var addressBarToolbar: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3, selected: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    addressField(t, width: 30).padding(.leading, 2.5).frame(height: 7.5)
                    Rectangle().fill(Color.black.opacity(0.1)).frame(height: 0.6)
                    ArtLines(count: 4, width: 32).padding(.leading, 4).padding(.top, 4)
                }
            }
            .at(9, 5)
        }
    }

    /// The address field the pair is about: a bar in the tint's ink with the address in white.
    private static func addressField(_ t: ArtTint, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.2, style: .continuous).fill(t.ink.opacity(0.85))
            .overlay(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.9)).frame(width: width * 0.55, height: 1.4).padding(.leading, 1.8)
            }
            .frame(width: width, height: 4.4)
    }
}
