import CoreGraphics

/// Little Arc's download card (#1928, cysazi's video of Arc beside Cra): a download started in a Little Window shows,
/// over the page's bottom left corner, a dark card with the download's row as Library ▸ Downloads lists it, Arc's
/// progress badge in the picture's place, its name, "9.0/181.9 MB · 38s" and, while the pointer is over it, the ✕ that
/// cancels it. Cra showed nothing in the Little Window: the download only landed on the browser window's Library button.
///
/// Measured on the video at Arc's 36 pt tab fill (33 px there): the card 289 × 55 pt, 23 pt in from the page's left and
/// bottom edges, corners about 11 pt, a 37 pt badge, the name 14 pt where a downloads-list row has it.
public struct LittleDownloadCard: Equatable, Sendable {
    public static let size = CGSize(width: 288, height: 56)
    public static let inset: CGFloat = 24
    public static let corner: CGFloat = 12
    public static let badge: CGFloat = 36
    /// Narrower than this the card would hide the name: it isn't shown.
    public static let minimumWidth: CGFloat = 160

    /// The download the card stands for; nil while it isn't shown.
    public private(set) var shown: UInt32?
    private var seen: Set<UInt32> = []

    public init() {}

    /// A report on download `id` from this window's page. A new download that runs takes the card, and so does any that
    /// runs while the card is empty; the card's own one ending (finished, cancelled or failed) takes the card away, and
    /// another's end leaves it.
    public mutating func report(_ id: UInt32, running: Bool) {
        let new = seen.insert(id).inserted
        if running {
            if new || shown == nil { shown = id }
        } else if shown == id {
            shown = nil
        }
    }

    /// Whether the card's row shows the ✕ that cancels: Arc's only while the pointer is over the card and the download
    /// runs, where Library ▸ Downloads' running row always has it.
    public static func showsCancel(running: Bool, hovered: Bool) -> Bool { running && hovered }

    /// The card's frame on screen (origin bottom left) over a page at `page`: its bottom left corner, `inset` in from
    /// both edges, as wide as the page leaves room for; nil on a page too small to hold it.
    public static func frame(page: CGRect) -> CGRect? {
        let width = min(size.width, page.width - 2 * inset)
        guard width >= minimumWidth, page.height >= size.height + 2 * inset else { return nil }
        return CGRect(x: page.minX + inset, y: page.minY + inset, width: width, height: size.height)
    }
}
