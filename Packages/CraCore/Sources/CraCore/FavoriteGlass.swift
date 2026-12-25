/// What a Favorite's tile wears of Settings ▸ Design ▸ Sidebar's Liquid Glass: how strong its glass is, nil for none, and
/// whether it has the neutral look of "Monochrome tint on glass" instead of its icon's colour.
public struct FavoriteGlass: Equatable, Sendable {
    public var opacity: Double?
    public var monochrome: Bool

    /// - `open`: the tile is the open one.
    /// - `newTabTakesGlass`: ⌘T's New Tab row has the selection's glass (active items only). The open tile gives its glass
    ///   up to it but is still the open one, so it stays monochrome (#2704).
    /// - `controlOpacity`: the setting's strength, nil while no control has glass (off, 0 %, Reduce transparency).
    /// - `clear`: Clear glass, which every tile keeps and which has no monochrome look of its own.
    public init(open: Bool, newTabTakesGlass: Bool, activeOnly: Bool, monochromeTint: Bool, clear: Bool, controlOpacity: Double?) {
        if clear {
            opacity = controlOpacity
            monochrome = false
            return
        }
        opacity = newTabTakesGlass || (activeOnly && !open) ? nil : controlOpacity
        monochrome = monochromeTint && open && controlOpacity != nil
    }
}
