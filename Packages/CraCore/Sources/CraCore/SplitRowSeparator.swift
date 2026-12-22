import Foundation

/// The line between a split's panes on its sidebar row (#1817, Arc 1.171 beside Cra in giladgd's pictures): as tall as
/// the panes' site icons and centred on the row, so it spans the icon from top to bottom. Cra's ran the row's height
/// less 9 pt at each end, 22 pt on a 40 pt row against Arc's 16.
public enum SplitRowSeparator {
    /// Its y from the row's bottom and its height, in points.
    public static func frame(rowHeight: Double, iconSize: Double) -> (y: Double, height: Double) {
        let h = max(0, min(iconSize, rowHeight))
        return ((rowHeight - h) / 2, h)
    }
}
