import Foundation

/// What the import window's browser step lists, and which apps its Dock art shows.
public enum ImportSourceList {
    /// The browsers people move to Cra from most, at the top of the list in this order (Victor, 7 Dec 2026).
    public static let leading = ["arc", "dia", "zen", "safari"]

    /// Every browser Cra can import from: `leading` always first, dimmed when it has nothing to bring
    /// over, then the rest in Cra's own order, the ones that have something to bring over before the
    /// others. Everything stays listed so people see what Cra reads.
    public static func ordered(_ ids: [String], available: Set<String>) -> [String] {
        let lead = leading.filter(ids.contains)
        let rest = ids.filter { !lead.contains($0) }
        return lead + rest.filter(available.contains) + rest.filter { !available.contains($0) }
    }

    /// The two apps beside Cra's tile in the default browser step's Dock art. The left one is
    /// the current default browser, where Cra's tile lands; the right one is Arc, or Dia when Arc
    /// is on the left. Cra itself never stands in for either (it is the default on a Mac that has
    /// run Cra before), nor does the same app appear twice: the next installed browser of
    /// `fallbacks` takes the place.
    public static func dockNeighbours(defaultBrowser: String?, installed: Set<String>, isCra: (String) -> Bool,
                                      fallbacks: [String]) -> (left: String?, right: String?) {
        func usable(_ id: String) -> Bool { installed.contains(id) && !isCra(id) }
        var left = defaultBrowser.flatMap { usable($0) ? $0 : nil }
        let right = fallbacks.first { usable($0) && $0 != left }
        if left == nil { left = fallbacks.first { usable($0) && $0 != right } }
        return (left, right)
    }
}
