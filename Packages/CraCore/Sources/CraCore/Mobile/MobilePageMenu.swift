import CoreGraphics
import Foundation

/// The sheet behind the bar's up arrow (Arc Search calls it Tab Controls), in Arc Search 1.49's
/// design as Victor's recording shows it (13 Nov 2026, iPhone 16 Pro Max, 440 × 956 pt at 3 px per
/// point): an address capsule (back, forward, the page, copy link, reload), four tiles (Find on
/// Page, Summarize, Pin, Share), "Display Options" that opens in place to Translate, Reader Mode,
/// Page Zoom and Request Desktop Site, "Site Settings", and a footer card that counts what was
/// scrubbed and restores the page without blockers.
public enum MobilePageMenu {
    /// The bar's plus stays hidden while search or the page menu is up (#1324).
    public static func barPlusShows(searching: Bool, menuUp: Bool) -> Bool {
        !searching && !menuUp
    }

    public enum Tile: String, CaseIterable {
        case findOnPage, summarize, readerMode, pin, share

        public var label: String {
            switch self {
            case .findOnPage: return L10n.tr("Find on Page")
            case .summarize: return L10n.tr("Summarize")
            case .readerMode: return L10n.tr("Reader Mode")
            case .pin: return L10n.tr("Pin")
            case .share: return L10n.tr("Share")
            }
        }
    }

    public enum Row: String, CaseIterable {
        case displayOptions, translate, readerMode, pageZoom, requestDesktopSite, siteSettings

        public var label: String {
            switch self {
            case .displayOptions: return L10n.tr("Display Options")
            case .translate: return L10n.tr("Translate")
            case .readerMode: return L10n.tr("Reader Mode")
            case .pageZoom: return L10n.tr("Page Zoom")
            case .requestDesktopSite: return L10n.tr("Request Desktop Site")
            case .siteSettings: return L10n.tr("Site Settings")
            }
        }
    }

    /// What "Display Options" opens to, in its order.
    public static let displayOptions: [Row] = [.translate, .readerMode, .pageZoom, .requestDesktopSite]

    /// The tiles on offer, always four. Summarize needs the device's own model; on a phone without it
    /// Reader Mode takes its place, as in Arc Search (the reporter's iPhone 14 Pro, 7 Dec 2026, #1353),
    /// where it had left an empty slot. Reader Mode stays under Display Options as well.
    public static func tiles(canSummarize: Bool) -> [Tile] {
        [.findOnPage, canSummarize ? .summarize : .readerMode, .pin, .share]
    }

    /// The Reader Mode tile's label: "Exit Reader Mode" while the page is in Reader, as the row's.
    public static func readerLabel(isReader: Bool) -> String {
        isReader ? L10n.tr("Exit Reader Mode") : Row.readerMode.label
    }

    /// Sheet top to the address capsule, and the capsule's and rows' distance from each side.
    public static let inset: CGFloat = 16.3
    public static let capsuleHeight: CGFloat = 47.3
    /// Capsule to tiles.
    public static let tilesGap: CGFloat = 17.3
    /// Four tiles fill the width: 16.33 pt in from each side, 18.33 pt apart (88.1 pt square on
    /// a 440 pt phone; slightly less horizontal padding than the recording's 18.33/20.33).
    public static let tileSideInset: CGFloat = 16.33
    public static let tileSpacing: CGFloat = 18.33
    public static let tileCornerRadius: CGFloat = 22
    /// A tile's label is centred this far under it.
    public static let tileLabelDrop: CGFloat = 15
    /// Tiles to the first row.
    public static let rowsGap: CGFloat = 39
    public static let rowHeight: CGFloat = 48
    public static let rowCornerRadius: CGFloat = 14
    /// Between the Display Options group, Site Settings and the footer card.
    public static let groupGap: CGFloat = 16
    public static let footerHeight: CGFloat = 55.7
    /// The footer card's bottom to the bottom safe area.
    public static let footerBottom: CGFloat = 22.3
    public static let cornerRadius: CGFloat = 38

    /// A label's size and weight in the menu; the app makes the system font from it.
    public struct TextStyle: Equatable, Sendable {
        public enum Weight: String, Sendable { case regular, medium, semibold }
        public var size: CGFloat
        public var weight: Weight

        public init(size: CGFloat, weight: Weight) {
            self.size = size
            self.weight = weight
        }

        /// "14 medium", as the menu's type readout gives it.
        public var readout: String {
            (size == size.rounded() ? String(Int(size)) : String(format: "%.1f", Double(size))) + " " + weight.rawValue
        }
    }

    /// The address in the capsule: Arc Search's 14 pt medium, fitted to the reporter's Arc Search screenshot of #1744
    /// (402 pt iPhone, 3 px a point: "google.com" 229 × 39 px of ink, 5.2 px strokes). Cra had 18 pt regular,
    /// "github.com" 266 × 50 px. The same fit gives Cra's own 18 pt regular back from Cra's screenshot.
    public static let hostText = TextStyle(size: 14, weight: .medium)
    /// Display Options, Site Settings and the rows Display Options opens: 16 pt medium ("Display Options" 344 × 45 px,
    /// 5.4 px strokes in Arc; 371 × 50 px at Cra's 18 pt regular).
    public static let rowText = TextStyle(size: 16, weight: .medium)
    /// A tile's label: 11 pt medium, the same size in Arc's screenshot ("Find on Page" 203 × 31 px in both), but grey
    /// there (`secondaryInk`), where Cra's was the text's black.
    public static let tileText = TextStyle(size: 11, weight: .medium)
    /// The grey of the tile labels and the footer's restore hint: black at 45 % on a light menu, white at 50 % on a
    /// dark one. Arc's tile labels read the same as Cra's restore hint over the menu (darkest 117, mean 132 of 255).
    public static let secondaryInk: (light: Double, dark: Double) = (0.45, 0.5)

    /// What the app's `-CraMenuTypeReadout YES` element says: the address's, a row's and a tile's type, and whether
    /// the tile's label is the grey (`secondaryInk`) or the text's own colour.
    public static func typeReadout(host: TextStyle, row: TextStyle, tile: TextStyle, tileGrey: Bool) -> String {
        "host \(host.readout); row \(row.readout); tile \(tile.readout) \(tileGrey ? "grey" : "solid")"
    }

    /// The address capsule on its way between the bar's plus and its own place: its frame, and how
    /// much of its own controls and of the plus's glyph show.
    public struct CapsuleFold: Equatable, Sendable {
        public var frame: CGRect
        public var controls: CGFloat
        public var plus: CGFloat

        public init(frame: CGRect, controls: CGFloat, plus: CGFloat) {
            self.frame = frame
            self.controls = controls
            self.plus = plus
        }
    }

    /// The capsule `morph` of the way from the bar's plus at `pill` (0) to its own place at `home`
    /// (1), as the menu grows out of the bar or goes back into it (asked for on 30 Nov 2026). Both
    /// are measured from the menu's top, so the capsule rides the menu's edge. Its controls show
    /// only over the second half and the plus's glyph only over the first, so neither is drawn
    /// squeezed into the other's shape.
    public static func capsuleFold(home: CGRect, pill: CGRect, morph: CGFloat) -> CapsuleFold {
        let p = min(1, max(0, morph))
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        let frame = CGRect(x: mix(pill.minX, home.minX), y: mix(pill.minY, home.minY),
                           width: mix(pill.width, home.width), height: mix(pill.height, home.height))
        return CapsuleFold(frame: frame, controls: max(0, p * 2 - 1), plus: max(0, 1 - p * 2))
    }

    /// A tile's width in a sheet `width` wide.
    public static func tileWidth(in width: CGFloat) -> CGFloat {
        (width - 2 * tileSideInset - 3 * tileSpacing) / 4
    }

    /// A tile's side: the four fill the width, and each button is square (PR #733, a deviation:
    /// the recording's were 3 pt taller than wide).
    public static func tileSide(in width: CGFloat) -> CGFloat {
        tileWidth(in: width)
    }

    /// The sheet's height, with Display Options closed or open, in a sheet `width` wide over a
    /// bottom safe area of `safeBottom`.
    public static func height(displayOptionsOpen: Bool = false, width: CGFloat, safeBottom: CGFloat) -> CGFloat {
        let group = CGFloat(displayOptionsOpen ? 1 + displayOptions.count : 1) * rowHeight
        return inset + capsuleHeight + tilesGap + tileSide(in: width) + rowsGap + group + groupGap + rowHeight + groupGap
            + footerHeight + footerBottom + safeBottom
    }

    /// Where the tiles go in a sheet `width` wide: four fill it; fewer keep the same spacing, centred.
    public static func tileFrames(count: Int, width: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let top = inset + capsuleHeight + tilesGap
        let side = tileSide(in: width)
        let span = CGFloat(count) * side + CGFloat(count - 1) * tileSpacing
        let start = (width - span) / 2
        return (0..<count).map { CGRect(x: start + CGFloat($0) * (side + tileSpacing), y: top, width: side, height: side) }
    }

    /// Page zoom steps: a tenth at a time, half to triple size.
    public static func zoom(_ current: Double, stepping up: Bool) -> Double {
        let next = (current * 10).rounded() / 10 + (up ? 0.1 : -0.1)
        return min(3, max(0.5, (next * 10).rounded() / 10))
    }

    /// "110%" beside the stepper once the page is not at its own size.
    public static func zoomLabel(_ zoom: Double) -> String? {
        let percent = Int((zoom * 100).rounded())
        return percent == 100 ? nil : "\(percent)%"
    }

    /// The footer card's first line, "Cra scrubbed 22 trackers" (the number in bold), or nil
    /// when nothing was blocked.
    public static func scrubbedLabel(_ count: Int) -> (text: String, number: String)? {
        guard count > 0 else { return nil }
        return (count == 1 ? L10n.tr("Cra scrubbed \(count) tracker") : L10n.tr("Cra scrubbed \(count) trackers"), "\(count)")
    }

    /// The footer card's second line: a tap reloads the page without blockers.
    public static let restoreHint = L10n.tr("Problems? Tap to restore original page")
}
