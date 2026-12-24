/// The corner a tip points with: nearly square, where the others are round (#944, #1815). It lies on what the tip names.
public enum TooltipCorner: Sendable {
    case topLeading, bottomLeading

    /// For a tip that hangs from the pointer (a tab's) or from its button. Below it the top corner points, above it, for
    /// want of room, the bottom one. A button's tip the screen's edge pushed along no longer lies on its button, so no
    /// corner points; a tab's still starts by the pointer.
    public static func pointed(followsPointer: Bool, above: Bool, pushedSideways: Bool) -> TooltipCorner? {
        if pushedSideways, !followsPointer { return nil }
        return above ? .bottomLeading : .topLeading
    }
}
