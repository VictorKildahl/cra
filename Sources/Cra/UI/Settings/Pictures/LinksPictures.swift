import SwiftUI

// MARK: - Parts for the Links pictures

/// A key or two on a small white cap: ⌥⌘N, ⇧, ⌘.
struct ArtKeys: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 6.5, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.75))
            .padding(.horizontal, 3).frame(height: 9)
            .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color.white))
            .artLift(1)
    }
}

/// A Little Window: a small white window with its slim address bar (or none) over a page.
struct ArtLittleWindow: View {
    var tint: ArtTint
    var width: CGFloat = 34
    var height: CGFloat = 26
    var toolbar = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if toolbar {
                HStack(spacing: 2) {
                    ArtLights().scaleEffect(0.8)
                    Capsule().fill(tint.theme.opacity(0.8)).frame(width: width * 0.4, height: 2.6)
                }
                .padding(.horizontal, 2.5).frame(height: 6)
                Rectangle().fill(Color.black.opacity(0.1)).frame(height: 0.5)
            }
            ArtLines(count: 3, width: width - 10, height: 1.6, spacing: 2).padding(.leading, 3).padding(.top, 3)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 2.5, y: 1)
    }
}

/// A Peek: a white card over its page, with the page dimmed behind it.
struct ArtPeek: View {
    var tint: ArtTint
    var width: CGFloat = 34
    var height: CGFloat = 30
    var toolbar = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if toolbar {
                HStack(spacing: 2) {
                    Circle().fill(Color.black.opacity(0.25)).frame(width: 2.4, height: 2.4)
                    Capsule().fill(tint.theme.opacity(0.8)).frame(width: width * 0.35, height: 2.4)
                    Spacer(minLength: 0)
                    ArtSymbol(name: "arrow.up.left.and.arrow.down.right", size: 3.6, color: .black.opacity(0.55), weight: .bold)
                }
                .padding(.horizontal, 2.5).frame(height: 6)
            }
            tint.ink.opacity(0.55).frame(height: 7).padding(.horizontal, 3)
            ArtLines(count: 3, width: width - 10, height: 1.6, spacing: 2).padding(.leading, 3).padding(.top, 3)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 2.5, y: 1)
    }
}

/// A window's page with a link in it (an underlined line in the space's ink).
struct ArtLinkPage: View {
    var tint: ArtTint
    var width: CGFloat = 36
    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            ArtLines(count: 2, width: width)
            VStack(alignment: .leading, spacing: 0.6) {
                Capsule().fill(tint.ink).frame(width: width * 0.5, height: 2)
                Rectangle().fill(tint.ink).frame(width: width * 0.5, height: 0.5)
            }
            ArtLines(count: 2, width: width)
        }
        .padding(.leading, 4).padding(.top, 5)
    }
}

// MARK: - Links

extension SettingsArt {
    /// ⌥⌘N in any app opens a Little Window over it.
    static var littleWindowShortcut: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            // Another app's window behind.
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(white: 0.96)).frame(width: 58, height: 40)
                .overlay(alignment: .topLeading) { ArtLights().padding(3.5) }
                .artLift().at(6, 6)
            ArtLittleWindow(tint: t).at(46, 20)
            ArtKeys(text: "⌥⌘N").at(9, 40)
        }
    }

    /// A link ⌥⌘-clicked opens in a Little Window.
    static var littleWindowOptionCommandClick: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, width: 60, height: 44) { ArtLinkPage(tint: t, width: 30) }.at(5, 6)
            ArtLittleWindow(tint: t, width: 30, height: 24).at(53, 24)
            ArtCursor(size: 7).at(30, 22)
            ArtKeys(text: "⌥⌘").at(8, 41)
        }
    }

    /// A link from Mail or Slack opens in a Little Window.
    static var externalLinksLittleWindow: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(white: 0.96)).frame(width: 40, height: 40)
                .overlay { ArtSymbol(name: "envelope.fill", size: 13, color: t.ink.opacity(0.75)) }
                .overlay(alignment: .topLeading) { ArtLights().padding(3.5) }
                .artLift().at(5, 8)
            ArtSymbol(name: "arrow.right", size: 7, color: t.ink, weight: .heavy).at(48, 24)
            ArtLittleWindow(tint: t, width: 30, height: 30).at(54, 13)
        }
    }

    /// A Little Window left alone for a while goes to the archive.
    static var littleWindowArchive: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            ArtLittleWindow(tint: t, width: 30, height: 30).opacity(0.55).at(6, 13)
            ArtSymbol(name: "clock.fill", size: 9, color: t.ink).at(30, 8)
            ArtSymbol(name: "arrow.right", size: 7, color: t.ink, weight: .heavy).at(43, 24)
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(white: 0.96)).frame(width: 30, height: 30)
                .overlay { ArtSymbol(name: "archivebox.fill", size: 13, color: t.ink.opacity(0.75)) }
                .artLift().at(53, 13)
        }
    }

    /// Three Little Windows, their bars in Little Arc's colours, a space's and black.
    static var littleWindowColor: some View {
        let t = ArtTint.mint
        func window(_ bar: Color) -> some View {
            VStack(spacing: 0) {
                Rectangle().fill(bar).frame(height: 6)
                    .overlay(alignment: .leading) { ArtLights().scaleEffect(0.7).padding(.leading, 1.5) }
                ArtLines(count: 2, width: 14, height: 1.6, spacing: 2).padding(.top, 3)
                Spacer(minLength: 0)
            }
            .frame(width: 24, height: 26)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 2.5, y: 1)
        }
        return ArtCanvas(tint: t) {
            window(Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x38 / 255)).at(8, 15)
            window(t.theme).at(35, 10)
            window(.black).at(62, 15)
        }
    }

    /// A Little Window with no bar; at its top edge the bar slides in over the page.
    static var autoHideLittleWindowToolbar: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            ArtLittleWindow(tint: t, width: 52, height: 38, toolbar: false).at(18, 10)
            HStack(spacing: 2) {
                Capsule().fill(t.ink.opacity(0.7)).frame(width: 18, height: 2.6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3).frame(width: 52, height: 6)
            .background(Color.white).artLift(1).at(18, 10)
            ArtCursor(size: 7).at(48, 5)
        }
    }

    /// ⇧-click a link and it opens in a Peek over the page.
    static var peekOnShiftClick: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) { ArtLinkPage(tint: t, width: 36) }
                .overlay(Color.black.opacity(0.22).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                .at(9, 5)
            ArtPeek(tint: t).at(35, 13)
            ArtKeys(text: "⇧").at(12, 40)
        }
    }

    /// A pinned tab's or a favorite's link to another site opens in a Peek.
    static var peekLinksToOtherSites: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 3, selected: 0) { ArtLinkPage(tint: t, width: 36) }
                .overlay(Color.black.opacity(0.22).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                .at(9, 5)
            ArtSymbol(name: "pin.fill", size: 4, color: t.ink).at(14.5, 9.5)
            ArtPeek(tint: t).at(35, 13)
            ArtSymbol(name: "globe", size: 6, color: t.ink, weight: .bold).at(60, 19)
        }
    }

    /// Every tab, Today's too, peeks at links to other sites.
    static var peekInEveryTab: some View {
        let t = ArtTint.rose
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 5, selected: 3) { ArtLinkPage(tint: t, width: 36) }
                .overlay(Color.black.opacity(0.22).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                .at(9, 5)
            ArtPeek(tint: t).at(35, 13)
        }
    }

    /// ⌘ on a Peek's Expand opens the page in the tab it came from.
    static var peekExpandInSourceTab: some View {
        let t = ArtTint.rose
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t, rows: 4, selected: 1).at(9, 5)
            ArtPeek(tint: t, width: 30, height: 26).at(44, 8)
            ArtSymbol(name: "arrow.turn.down.left", size: 7, color: t.ink, weight: .heavy).at(36, 32)
            ArtCursor(size: 7).at(68, 9)
            ArtKeys(text: "⌘").at(12, 40)
        }
    }

    /// A Peek with no bar; at its top edge the bar slides in.
    static var autoHidePeekToolbar: some View {
        let t = ArtTint.rose
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t)
                .overlay(Color.black.opacity(0.22).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                .at(9, 5)
            ArtPeek(tint: t, width: 40, height: 34, toolbar: false).at(30, 13)
            HStack(spacing: 2) {
                Capsule().fill(t.ink.opacity(0.7)).frame(width: 14, height: 2.4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3).frame(width: 40, height: 6)
            .background(Color.white).artLift(1).at(30, 13)
            ArtCursor(size: 7).at(56, 8)
        }
    }

    /// Two fingers swipe right over a Peek on its first page: it goes.
    static var peekClosesOnBack: some View {
        let t = ArtTint.lavender
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t)
                .overlay(Color.black.opacity(0.22).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                .at(9, 5)
            ArtPeek(tint: t, width: 40, height: 34).opacity(0.55).at(34, 13)
            ArtSymbol(name: "arrow.right", size: 7, color: t.ink, weight: .heavy).at(22, 27)
            ArtSymbol(name: "xmark", size: 6, color: t.ink, weight: .heavy).at(78, 10)
        }
    }

    /// The link's new tab comes to the front.
    static var switchToLinksInNewTabs: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: blue, title: 0.6, height: 7)
                ArtTabRow(favicon: green, title: 0.5, selected: true, height: 7)
                    .overlay(alignment: .trailing) { ArtSymbol(name: "arrow.left", size: 5, color: t.ink, weight: .heavy).padding(.trailing, 3) }
                ArtTabRow(favicon: red, title: 0.7, height: 7)
                ArtTabRow(favicon: yellow, title: 0.45, height: 7)
            }
            .at(18, 3)
        }
    }

    /// Links opened behind the page go right below it, in the order they were opened.
    static var backgroundTabsBelowCurrent: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: blue, title: 0.6, selected: true, height: 7)
                ArtTabRow(favicon: green, title: 0.5, height: 7).padding(.leading, 3).overlay(alignment: .leading) {
                    Circle().fill(t.ink).frame(width: 2, height: 2)
                }
                ArtTabRow(favicon: green, title: 0.4, height: 7).padding(.leading, 3).overlay(alignment: .leading) {
                    Circle().fill(t.ink).frame(width: 2, height: 2)
                }
                ArtTabRow(favicon: red, title: 0.7, height: 7)
            }
            .at(18, 3)
            ArtKeys(text: "⌘").at(72, 6)
        }
    }

    /// ⌘-clicked links and the tab they came from in a folder of their own.
    static var groupCommandClickedLinks: some View {
        let t = ArtTint.peach
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: red, title: 0.55, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    ArtTabRow(width: 42, title: 0.35, symbol: "folder", height: 7)
                    ArtTabRow(favicon: blue, width: 42, title: 0.6, selected: true, height: 7)
                    ArtTabRow(favicon: green, width: 42, title: 0.5, height: 7)
                    ArtTabRow(favicon: green, width: 42, title: 0.4, height: 7)
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.black.opacity(0.07)))
            }
            .at(18, 3)
            ArtKeys(text: "⌘").at(72, 6)
        }
    }

    /// A link ⌥⇧-clicked in a group's tab opens in that group, behind the page.
    static var optionShiftClickOpensTabInGroup: some View {
        let t = ArtTint.mint
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                ArtTabRow(favicon: red, title: 0.55, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    ArtTabRow(width: 42, title: 0.35, symbol: "folder", height: 7)
                    ArtTabRow(favicon: blue, width: 42, title: 0.6, selected: true, height: 7)
                    ArtTabRow(favicon: yellow, width: 42, title: 0.45, height: 7)
                    ArtTabRow(favicon: green, width: 42, title: 0.5, height: 7)
                        .overlay(alignment: .trailing) { ArtSymbol(name: "arrow.left", size: 5, color: t.ink, weight: .heavy).padding(.trailing, 3) }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.black.opacity(0.07)))
            }
            .at(12, 3)
            ArtKeys(text: "⌥⇧").at(67, 6)
        }
    }

    /// A link ⌘-clicked in a pinned folder's tab opens in that folder, not in Today.
    static var linksStayInPinnedFolders: some View {
        let t = ArtTint.sky
        return ArtCanvas(tint: t) {
            ArtSidebar(tint: t) {
                VStack(alignment: .leading, spacing: 1) {
                    ArtTabRow(width: 42, title: 0.35, symbol: "folder", height: 7)
                        .overlay(alignment: .trailing) { ArtSymbol(name: "pin.fill", size: 4.5, color: t.ink, weight: .heavy).padding(.trailing, 3) }
                    ArtTabRow(favicon: blue, width: 42, title: 0.6, selected: true, height: 7)
                    ArtTabRow(favicon: green, width: 42, title: 0.5, height: 7)
                        .overlay(alignment: .trailing) { ArtSymbol(name: "arrow.left", size: 5, color: t.ink, weight: .heavy).padding(.trailing, 3) }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.black.opacity(0.07)))
                ArtTabRow(favicon: red, title: 0.55, height: 7)
            }
            .at(12, 3)
            ArtKeys(text: "⌘").at(67, 6)
        }
    }

    /// A middle click in a split adds the link as a pane.
    static var splitMiddleClickAddsPane: some View {
        let t = ArtTint.lemon
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                HStack(spacing: 1.5) {
                    ArtLinkPage(tint: t, width: 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Rectangle().fill(Color.black.opacity(0.12)).frame(width: 0.6)
                    ArtLines(count: 4, width: 12).padding(.leading, 3).padding(.top, 5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(t.theme.opacity(0.15))
                }
            }
            .at(9, 5)
            ArtSymbol(name: "computermouse.fill", size: 8, color: t.ink).at(12, 40)
        }
    }

    /// Up to eight panes in a split.
    static var splitMorePanes: some View {
        let t = ArtTint.lemon
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                VStack(spacing: 1.5) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 1.5) {
                            ForEach(0..<4, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ArtTint.faint)
                                    .overlay(alignment: .topLeading) { ArtLines(count: 2, width: 6, height: 1.2, spacing: 1.5).padding(1.5) }
                            }
                        }
                    }
                }
                .padding(1.5)
            }
            .at(9, 5)
        }
    }

    /// Two panes stacked on the left, one at full height beside them.
    static var splitStacks: some View {
        let t = ArtTint.lemon
        func pane() -> some View {
            RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ArtTint.faint)
                .overlay(alignment: .topLeading) { ArtLines(count: 2, width: 12, height: 1.2, spacing: 1.5).padding(1.5) }
        }
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                HStack(spacing: 1.5) {
                    VStack(spacing: 1.5) { pane(); pane() }
                    pane()
                }
                .padding(1.5)
            }
            .at(9, 5)
        }
    }

    /// Four panes two by two.
    static var splitGrid: some View {
        let t = ArtTint.lemon
        return ArtCanvas(tint: t) {
            ArtWindow(tint: t) {
                VStack(spacing: 1.5) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 1.5) {
                            ForEach(0..<2, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ArtTint.faint)
                                    .overlay(alignment: .topLeading) { ArtLines(count: 2, width: 12, height: 1.2, spacing: 1.5).padding(1.5) }
                            }
                        }
                    }
                }
                .padding(1.5)
            }
            .at(9, 5)
        }
    }
}
