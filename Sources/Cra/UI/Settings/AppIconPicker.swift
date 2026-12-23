import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Icon (GitHub #1399): the icon in use, large, beside a row of marks and a row of backgrounds that make it,
/// every mark going with every background (AppIconComposition). Then the ready-made pictures, Arc's set, and the user's
/// own image (a row with Remove and Choose Image…; an image dropped on it is used). Arc's Icon tab (1.172.2, #372) is
/// one radio list of whole icons; picking the two parts apart is Cra's own.
struct IconPane: View {
    private let icons = AppIconManager.shared
    @State private var error: String?

    var body: some View {
        let current = icons.selectedID
        let parts = AppIconComposition.parts(of: current)
        SettingsCardPane {
            // The preview beside the two rows that make it, so the whole pane fits Settings' window without scrolling.
            SettingsCard {
                HStack(spacing: 0) {
                    preview(current, parts: parts)
                    Rectangle().fill(Color.settingsHairline).frame(width: 1).padding(.vertical, SettingsMetrics.cardRowInset)
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsHeader("Icon").padding(.top, 10).padding(.leading, 6)
                        IconTileRow {
                            ForEach(AppIconComposition.markTiles(current: current), id: \.part.id) { tile in
                                IconTile(name: tile.part.name, label: L10n.tr("\(tile.part.name) mark"), image: icons.picture(for: tile.id),
                                         selected: tile.selected) { icons.pick(mark: tile.part.id) }
                            }
                        }
                        SettingsCardDivider()
                        SettingsHeader("Background").padding(.top, 10).padding(.leading, 6)
                        IconTileRow {
                            ForEach(AppIconComposition.backgroundTiles(current: current), id: \.part.id) { tile in
                                IconTile(name: tile.part.name, label: L10n.tr("\(tile.part.name) background"), image: icons.picture(for: tile.id),
                                         selected: tile.selected) { icons.pick(background: tile.part.id) }
                            }
                        }
                    }
                }
            }
            if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
                SettingsFootnote("The tiles show the default icon style; the preview follows System Settings ▸ Appearance.")
            }

            SettingsHeader("Ready-made").padding(.top, 14)
            SettingsCard {
                IconTileRow {
                    ForEach(AppIconManager.readyMade) { option in
                        IconTile(name: option.name, label: L10n.tr("\(option.name) app icon"), image: icons.picture(for: option.id),
                                 selected: current == option.id) { icons.select(option.id) }
                    }
                }
            }

            SettingsHeader("Your own").padding(.top, 14)
            SettingsCard {
                IconRow(name: L10n.tr("Your own icon"), image: icons.customImage, selected: current == AppIconManager.customID) {
                    if icons.customImage == nil { chooseImage() } else { icons.select(AppIconManager.customID) }
                } trailing: {
                    if icons.customImage != nil {
                        Button(L10n.tr("Remove")) { icons.removeCustom(); error = nil }
                    }
                    Button(L10n.tr("Choose Image…")) { chooseImage() }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    use(url)
                    return true
                }
            }
            SettingsFootnote("Pick any image or drop one on “Your own icon”. It’s sized to match the other icons in the Dock, and a photo or a logo on a background fills the rounded tile. The Dock keeps the icon after Cra quits.")
            if let error { SettingsFootnote(error).foregroundStyle(.red) }
        }
    }

    private func preview(_ current: String, parts: (mark: String, background: String)?) -> some View {
        let name = AppIconManager.name(of: current) ?? AppIconManager.name(of: AppIconManager.defaultID) ?? ""
        let detail: String = if let parts,
            let mark = AppIconComposition.marks.first(where: { $0.id == parts.mark }),
            let background = AppIconComposition.backgrounds.first(where: { $0.id == parts.background }) {
            L10n.tr("\(mark.name) mark on \(background.name)")
        } else if current == AppIconManager.customID {
            L10n.tr("An image of your own")
        } else {
            L10n.tr("Ready-made")
        }
        return VStack(spacing: 2) {
            IconArt(image: icons.dockLook(for: current), canvas: previewCanvas)
            Text(L10n.tr("CURRENT ICON")).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.settingsAccent)
            Text(name).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8)
        .frame(width: previewWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Current icon: \(name), \(detail)"))
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = L10n.tr("Choose an image for Cra’s icon")
        panel.prompt = L10n.tr("Use as Icon")
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { use(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    private func use(_ url: URL) {
        do {
            try icons.setCustom(from: url)
            error = nil
        } catch {
            self.error = L10n.tr("“\(url.lastPathComponent)” isn’t an image Cra can read.")
        }
    }
}

/// Every picture carries Apple's grid margin round the tile, as in the Dock, so a size here is the whole canvas and the
/// tile is gridBody of it, as Finder's and the Dock's icon sizes are.
private let previewCanvas: CGFloat = 112
private let previewWidth: CGFloat = 164
/// Eight ready-made tiles fit a card's 556 pt at this width.
private let tileCanvas: CGFloat = 56
private let tileWidth: CGFloat = 66

/// An icon at a canvas size, or a dashed tile with a plus where there is no picture (the user's own, not chosen yet).
private struct IconArt: View {
    let image: NSImage?
    let canvas: CGFloat

    var body: some View {
        let tile = canvas * AppIconManager.gridBody
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: tile * 14.3 / 64, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .overlay(Image(systemName: "plus").font(.system(size: tile * 0.28, weight: .medium)).foregroundStyle(.secondary))
                    .frame(width: tile, height: tile)
            }
        }
        .frame(width: canvas, height: canvas)
        .accessibilityHidden(true)
    }
}

/// A card's tiles, from the left and onto a new line when the next doesn't fit: every tile shows, where a row scrolling
/// sideways hid the backgrounds past the card's edge with nothing to say there were more (PR #1410).
private struct IconTileRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        TileFlow { content }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 10)
    }
}

/// Lays its tiles out left to right, wrapping at the width it is offered, 8 pt between lines.
private struct TileFlow: Layout {
    private let lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

/// For cra://debug?settingsIconTiles=<label>: how many mark, background and ready-made tiles Settings ▸ Icon lays out,
/// and how many lie past the edge of the Settings window, where nobody can see or click them (PR #1410). Each tile
/// records its frame in the window as it is laid out, before any scroll view clips it.
@MainActor
enum AppIconPickerLayout {
    static var tiles: [String: CGRect] = [:]

    static func readout(_ label: String, window: NSWindow?) -> String {
        guard let size = window?.contentView?.bounds.size else { return "settings icon tiles \(label): no window" }
        let shown = CGRect(origin: .zero, size: size)
        func count(_ suffix: String) -> Int { tiles.keys.filter { $0.hasSuffix(suffix) }.count }
        let outside = tiles.values.filter { !shown.contains($0) }.count
        return "settings icon tiles \(label): marks=\(count(" mark")) backgrounds=\(count(" background")) "
            + "ready-made=\(count(" app icon")) outside=\(outside)"
    }
}

/// An icon at the tiles' size with the ring in Settings' blue round it when it is the one in use.
private struct PickableIconArt: View {
    let image: NSImage?
    let selected: Bool

    var body: some View {
        let tile = tileCanvas * AppIconManager.gridBody
        IconArt(image: image, canvas: tileCanvas)
            .overlay {
                RoundedRectangle(cornerRadius: tile * 14.3 / 64 + 4, style: .continuous)
                    .strokeBorder(Color.settingsAccent, lineWidth: 2.5)
                    .frame(width: tile + 9, height: tile + 9)
                    .opacity(selected ? 1 : 0)
            }
    }
}

/// One icon to pick: the picture, a ring in Settings' blue round the chosen one's tile, its name under it.
private struct IconTile: View {
    let name: String
    let label: String
    let image: NSImage?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                PickableIconArt(image: image, selected: selected)
                Text(name)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.settingsAccent : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    // "Fluted Glass" is a tile wide: a gap keeps it off its neighbour's name.
                    .frame(width: tileWidth - 8)
            }
            .frame(width: tileWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { AppIconPickerLayout.tiles[label] = $0 }
        .onDisappear { AppIconPickerLayout.tiles[label] = nil }
        .help(name)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The user's own icon as a row: its picture where the rows above have their first tile, ringed like a tile when it's
/// in use, its name (14 pt semibold) with "CURRENT ICON" under it, then its buttons.
private struct IconRow<Trailing: View>: View {
    let name: String
    let image: NSImage?
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 0) {
                    // IconTileRow's inset, and a tile's art centred in its width.
                    PickableIconArt(image: image, selected: selected).padding(.leading, 8 + (tileWidth - tileCanvas) / 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.system(size: 14, weight: .semibold))
                        if selected {
                            Text(L10n.tr("CURRENT ICON")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.settingsAccent)
                        }
                    }
                    .padding(.leading, 8)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) { trailing }.padding(.trailing, 16)
        }
        .frame(height: tileCanvas + 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("\(name) app icon"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
