import Foundation

/// Whether a tooltip that has waited out its delay may show now (#1732, from #942). The pointer resting on a control
/// starts the wait; by the time it ends another window can be over the control (a screen capture tool's, another app's)
/// or Cra can have lost the focus. Arc checks again right before showing; so does Cra.
public enum TooltipGate {
    /// - pointerOnControl: the pointer is still in the control's area and not on a view drawn over it.
    /// - ownWindowFrontmost: the frontmost window under the pointer is one of Cra's, not another app's (a capture tool's
    ///   overlay, a window brought over Cra). Within Cra's windows the control's own check sees what is drawn over it.
    /// - activeWhenWaitBegan, activeNow: whether Cra was the active app when the wait began, and is now. A tip that
    ///   started waiting while Cra was in the background may still show there, as before.
    public static func mayShow(pointerOnControl: Bool, ownWindowFrontmost: Bool, activeWhenWaitBegan: Bool, activeNow: Bool) -> Bool {
        pointerOnControl && ownWindowFrontmost && (activeNow || !activeWhenWaitBegan)
    }
}
