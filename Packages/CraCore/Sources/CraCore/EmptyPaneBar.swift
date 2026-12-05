import Foundation

/// Add Split View (⌃⇧=) opens an empty pane with the command bar ready to fill it. When the bar goes without a
/// pick, the pane goes with it (GitHub #1226): Esc, the bar's ✕, a click on another pane or anywhere else in the
/// window. Measured in Arc 1.175 (5 Dec 2026): Esc and a click on the other pane each closed the bar and the empty
/// pane. Cra closed only the bar and left an empty pane behind.
public enum EmptyPaneBar {
    public enum Closing: Equatable, Sendable {
        /// A row was picked (Return, ⌥Return, Shift-Return): the pick fills the pane, or decides what becomes of it.
        case pick
        /// The bar went without a pick.
        case dismissed
    }

    /// The pane to close as the bar closes, if any.
    /// - Parameters:
    ///   - openedFor: the empty pane the bar was opened to fill, nil for any other bar.
    ///   - closing: how the bar went.
    ///   - stillEmpty: that pane is still a split's pane with no page.
    public static func paneToClose(openedFor: UUID?, closing: Closing, stillEmpty: Bool) -> UUID? {
        guard let openedFor, closing == .dismissed, stillEmpty else { return nil }
        return openedFor
    }
}
