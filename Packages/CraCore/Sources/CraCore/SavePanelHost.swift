/// Where a download's save panel opens, when its profile asks where to save each file (#190, #1459). The windows to try
/// come in order: the key window, the main one, then Cra's others front to back. The panel is a sheet on the first one
/// on screen and on the Space in front, as on the window the download came from; a window full screen on another Space
/// is passed over, because a sheet on it brought that Space forward over the Little Window the download started in
/// (#1459). That window already showing a sheet, or none on the Space in front, gets the panel on its own.
public enum SavePanelHost {
    public struct Candidate: Equatable, Sendable {
        public var visible: Bool
        public var onActiveSpace: Bool
        public var hasSheet: Bool

        public init(visible: Bool, onActiveSpace: Bool, hasSheet: Bool) {
            self.visible = visible
            self.onActiveSpace = onActiveSpace
            self.hasSheet = hasSheet
        }
    }

    public enum Placement: Equatable, Sendable {
        /// A sheet on the candidate at that index.
        case sheet(on: Int)
        /// A panel of its own, on the Space in front.
        case ownPanel
    }

    public static func pick(_ candidates: [Candidate]) -> Placement {
        guard let i = candidates.firstIndex(where: { $0.visible && $0.onActiveSpace }), !candidates[i].hasSheet else { return .ownPanel }
        return .sheet(on: i)
    }
}
