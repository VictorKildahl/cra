import Foundation

/// What became of a call's Picture in Picture window in the second after Cra asked the page for it (#1044), for Export
/// Diagnostics. Read once a second on, a window that never opened and one Chrome closed again within the second both
/// read `windows=0`; looked at every few frames, the log says which, and when.
public struct CallWindowWatch: Equatable, Sendable {
    /// Milliseconds after the ask when a window was first up, and when it was gone again.
    public private(set) var openedAt: Int?
    public private(set) var closedAt: Int?

    public init() {}

    /// A look `ms` after the ask, with `windows` Document Picture in Picture windows up.
    public mutating func look(at ms: Int, windows: Int) {
        if windows > 0 {
            if openedAt == nil { openedAt = ms }
            closedAt = nil
        } else if openedAt != nil, closedAt == nil {
            closedAt = ms
        }
    }

    /// "no window opened", "opened after 120 ms" or "opened after 120 ms, closed after 160 ms".
    public var summary: String {
        guard let openedAt else { return "no window opened" }
        guard let closedAt else { return "opened after \(openedAt) ms" }
        return "opened after \(openedAt) ms, closed after \(closedAt) ms"
    }
}
