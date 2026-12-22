import SwiftUI

// Pictures for the Design pages' rows that had none once Settings moved into pages (Victor, 11 Dec 2026: "some
// settings are missing previews"): the address bar's switches, the hidden sidebar and the Library, Sites kept light,
// and the command bar's lists. Drawn from SettingsArt.swift's parts like the rest.

// MARK: - Address bar

extension SettingsArt {
    /// A toolbar across the page with its address field, for the address bar's pictures: `address` draws the field's
    /// text, `trailing` sits at the toolbar's right end.
    fileprivate static func toolbarWindow<Address: View, Trailing: View, Over: View>(
        _ t: ArtTint, @ViewBuilder address: () -> Address, @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder over: () -> Over = { EmptyView() }
    ) -> some View {
        ArtWindow(tint: t) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        HStack(spacing: 1.4) { address() }
                            .padding(.horizontal, 2)
                            .frame(width: 34, height: 5, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 1.4, style: .continuous).fill(ArtTint.faint))
                        Spacer(minLength: 0)
                        trailing()
                    }
                    .padding(.horizontal, 2.5)
                    .frame(height: 8)
                    Rectangle().fill(Color.black.opacity(0.1)).frame(height: 0.6)
                    ArtLines(count: 4, width: 34).padding(.leading, 4).padding(.top, 4)
                }
                over()
            }
            .frame(width: 50, height: 42, alignment: .topLeading)
        }
        .at(9, 5)
    }

    /// Edit the address in place (#344): the address at the top of the sidebar opened for editing where it is, its
    /// text selected and the caret after it, with no command bar over the page.
    static var editAddressInPlace: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                HStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 0.6).fill(t.ink.opacity(0.28)).frame(width: 26, height: 3.4)
                        .overlay(alignment: .leading) { Capsule().fill(Color.black.opacity(0.55)).frame(width: 22, height: 2).padding(.leading, 2) }
                    Rectangle().fill(t.ink).frame(width: 0.7, height: 5).padding(.leading, 0.6)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 3)
                .frame(width: 46, height: 9)
                .background(RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(t.ink, lineWidth: 0.7))
                .padding(.bottom, 2)
                ArtTabRow(favicon: blue, title: 0.7, selected: true)
                ArtTabRow(favicon: red, title: 0.5)
                ArtTabRow(favicon: yellow, title: 0.8)
            }
            .at(18, 3)
            ArtSymbol(name: "character.cursor.ibeam", size: 8, color: .black, weight: .medium).at(52, 6)
        }
    }

    /// Show suggestions under the toolbar's address (Victor, 5 Dec 2026): the toolbar's address being typed in, with
    /// its suggestions dropping down under it instead of the command bar in the middle of the window.
    static var toolbarSuggestions: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            toolbarWindow(t, address: {
                Capsule().fill(Color.black.opacity(0.5)).frame(width: 12, height: 1.8)
                Rectangle().fill(t.ink).frame(width: 0.6, height: 3.4)
            }, trailing: { EmptyView() }, over: {
                VStack(alignment: .leading, spacing: 1.4) {
                    ForEach(0..<3, id: \.self) { i in
                        HStack(spacing: 1.5) {
                            RoundedRectangle(cornerRadius: 0.6).fill([blue, red, green][i]).frame(width: 2.6, height: 2.6)
                            Capsule().fill(i == 0 ? Color.white.opacity(0.9) : Color.black.opacity(0.25)).frame(width: [18, 14, 20][i], height: 1.6)
                        }
                        .padding(.horizontal, 1.5)
                        .frame(width: 34, height: 4.2, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 1, style: .continuous).fill(i == 0 ? t.ink : Color.clear))
                    }
                }
                .padding(1.5)
                .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color.white))
                .shadow(color: .black.opacity(0.25), radius: 2, y: 0.8)
                .at(2.5, 7.5)
            })
        }
    }

    /// Show the Reader button (#1253): the Reader button at the toolbar's right end, picked out, on a page with an
    /// article.
    static var readerButton: some View {
        let t = ArtTint.lemon
        return ArtCanvas(tint: t) {
            toolbarWindow(t, address: {
                Capsule().fill(Color.black.opacity(0.35)).frame(width: 16, height: 1.8)
            }, trailing: {
                ArtSymbol(name: "doc.plaintext", size: 4.4, color: t.ink, weight: .bold)
                    .frame(width: 6.5, height: 6)
                    .background(RoundedRectangle(cornerRadius: 1.4, style: .continuous).fill(t.theme.opacity(0.35)))
            })
            ArtCursor(size: 8).at(56, 9)
        }
    }

    /// Show full URL (Arc's Advanced switch, with the toolbar on): the address with its whole path, not only the site.
    static var toolbarFullURL: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            toolbarWindow(t, address: {
                Capsule().fill(Color.black.opacity(0.55)).frame(width: 9, height: 1.8)
                Capsule().fill(Color.black.opacity(0.25)).frame(width: 19, height: 1.8)
            }, trailing: { EmptyView() })
        }
    }
}

// MARK: - Sidebar

extension SettingsArt {
    /// Show the hidden sidebar without waiting (#1229): the pointer at the window's edge and the hidden sidebar
    /// already out over the page, with nothing to wait for.
    static var revealHiddenSidebarAtOnce: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, sidebar: false) {
                ArtLines(count: 5, width: 36).padding(.leading, 24).padding(.top, 4)
            }
            .at(9, 5)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(t.theme)
                ArtLights().at(3, 3.5)
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Color.white.opacity(i == 1 ? 0.95 : 0.45))
                        .frame(width: 15, height: 3.2)
                        .at(2.5, 10 + CGFloat(i) * 5.2)
                }
            }
            .frame(width: 20, height: 42, alignment: .topLeading)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .at(11, 7)
            ArtCursor(size: 8).at(6, 30)
            ArtSymbol(name: "bolt.fill", size: 8, color: t.ink, weight: .bold).at(35, 37)
        }
    }

    /// Only spaces along the bottom, with Downloads in the address bar.
    static var hideLibraryInSidebar: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                HStack(spacing: 0) {
                    Capsule().fill(Color.black.opacity(0.3)).frame(width: 21, height: 2)
                    Spacer()
                    ArtSymbol(name: "arrow.down.circle", size: 7, color: t.ink, weight: .bold)
                }
                .padding(.horizontal, 3).frame(width: 46, height: 10)
                .background(RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.white))
                .padding(.bottom, 2)
                ArtTabRow(favicon: green, title: 0.7, selected: true)
                ArtTabRow(favicon: red, title: 0.5)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ArtSymbol(name: "house.fill", size: 5, color: t.ink)
                        .frame(width: 9, height: 8)
                        .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color.white.opacity(0.8)))
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 2.5, height: 2.5)
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 2.5, height: 2.5)
                }
                .frame(width: 46)
                .overlay(alignment: .trailing) { ArtSymbol(name: "plus", size: 5, color: t.ink, weight: .bold) }
            }
            .at(18, 3)
            ArtCursor(size: 8).at(62, 13)
        }
    }

    /// Click beside the Library closes it: the Library open over the sidebar and the page, and a click on the page
    /// beside it.
    static var libraryClickBeside: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                ArtLines(count: 5, width: 36).padding(.leading, 26).padding(.top, 4)
            }
            .at(9, 5)
            ZStack(alignment: .topLeading) {
                Color.white
                ArtSymbol(name: "chevron.left", size: 3.6, color: t.ink, weight: .heavy).at(3, 3)
                Capsule().fill(Color.black.opacity(0.4)).frame(width: 12, height: 2).at(8, 4)
                VStack(spacing: 1.6) {
                    ForEach(0..<3, id: \.self) { r in
                        HStack(spacing: 1.6) {
                            ForEach(0..<3, id: \.self) { c in
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill([t.theme, ArtTint.mint.theme, ArtTint.peach.theme][(r + c) % 3].opacity(0.8))
                                    .frame(width: 6.4, height: 6.4)
                            }
                        }
                    }
                }
                .at(3, 10)
            }
            .frame(width: 30, height: 40, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .at(11, 13)
            Circle().strokeBorder(t.ink, lineWidth: 0.8).frame(width: 9, height: 9).at(56.5, 27.5)
            ArtCursor(size: 8).at(58, 29)
        }
    }
}

// MARK: - Pages

extension SettingsArt {
    /// Sites kept light (#1452): with Dark websites on, a page drawn dark behind, and a site on the list in front
    /// keeping its light look.
    static var sitesKeptLight: some View {
        let t = ArtTint.mauve
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, width: 52, height: 36) {
                ZStack(alignment: .topLeading) {
                    Color(white: 0.14)
                    ArtLines(count: 4, width: 24, color: Color(white: 0.42)).padding(.leading, 3).padding(.top, 4)
                    ArtSymbol(name: "moon.fill", size: 6, color: Color(white: 0.88), weight: .bold).at(24, 22)
                }
                .frame(width: 32, height: 32, alignment: .topLeading)
            }
            .at(5, 4)
            ArtWindow(tint: t, width: 52, height: 36) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 4, width: 24).padding(.leading, 3).padding(.top, 4)
                    ArtSymbol(name: "sun.max.fill", size: 7, color: ArtTint.lemon.ink, weight: .bold).at(23, 21)
                }
                .frame(width: 32, height: 32, alignment: .topLeading)
            }
            .at(31, 16)
        }
    }
}

// MARK: - Command bar

extension SettingsArt {
    /// The command bar as a card: its field, then rows. `typed` puts text in the field; `count` rows show, the
    /// first picked; `dots` gives each row a space's colour after its favicon.
    fileprivate static func commandBar(_ t: ArtTint, typed: Bool, count: Int, dots: [Color]? = nil) -> some View {
        let favicons = [blue, red, yellow, green, purple, blue, red]
        let widths: [CGFloat] = [26, 20, 30, 18, 24, 28, 22]
        return ArtCard(width: 70, height: 46) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    ArtSymbol(name: "magnifyingglass", size: 4, color: .black.opacity(0.5), weight: .bold)
                    if typed {
                        Capsule().fill(Color.black.opacity(0.55)).frame(width: 14, height: 2.2)
                        Rectangle().fill(t.ink).frame(width: 0.6, height: 4)
                    } else {
                        Rectangle().fill(t.ink).frame(width: 0.6, height: 4)
                        Capsule().fill(Color.black.opacity(0.15)).frame(width: 20, height: 2.2)
                    }
                }
                .padding(.horizontal, 4)
                .frame(height: 9)
                Rectangle().fill(Color.black.opacity(0.08)).frame(height: 0.6)
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(0..<count, id: \.self) { i in
                        HStack(spacing: 2) {
                            if typed && i > 0 {
                                ArtSymbol(name: "magnifyingglass", size: 3, color: .black.opacity(0.4), weight: .bold).frame(width: 3.2)
                            } else {
                                RoundedRectangle(cornerRadius: 0.7).fill(favicons[i % favicons.count]).frame(width: 3.2, height: 3.2)
                            }
                            Capsule().fill(i == 0 ? Color.white.opacity(0.9) : Color.black.opacity(0.22)).frame(width: widths[i % widths.count], height: 1.8)
                            Spacer(minLength: 0)
                            if let dots { Circle().fill(dots[i % dots.count]).frame(width: 2.6, height: 2.6) }
                        }
                        .padding(.horizontal, 2.5)
                        .frame(height: 5)
                        .background(RoundedRectangle(cornerRadius: 1.2, style: .continuous).fill(i == 0 ? t.ink : Color.clear))
                    }
                }
                .padding(2)
            }
        }
    }

    /// Recent tabs (#1333): the command bar before anything is typed, listing your recent tabs.
    static var commandBarRecentTabs: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            commandBar(t, typed: false, count: 6).at(9, 5)
        }
    }

    /// Results (#1333): the command bar once something is typed, its results listed under the field.
    static var commandBarResults: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            commandBar(t, typed: true, count: 6).at(9, 5)
        }
    }

    /// Only this space's tabs (#307): every tab the command bar finds is in the space you're in, its colour after each.
    static var commandBarCurrentSpace: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            commandBar(t, typed: false, count: 5, dots: [t.theme]).at(9, 5)
        }
    }
}
