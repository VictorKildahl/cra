/// Where a Peek's page comes from (GitHub #1545).
public enum PeekPage {
    /// A clicked target=_blank link (`newTab`): the engine makes its page, which a Peek then hosts as it hosts a pop-up
    /// (`PeekTrigger.popUpPeeks`, the same decision), rather than the Peek loading the address afresh. The engine's page is asked
    /// for as the click asked: with the clicked page as its referrer. Reddit's picture host answers a picture asked for
    /// without one with the comment it's in, so a pinned Reddit tab's comment picture peeked that comment again
    /// (GitHub #1545). A Shift-click's Peek still loads afresh, and so does WebKit's link, which becomes a tab when the
    /// Peek doesn't take it.
    public static func engineMakes(newTab: Bool, shiftClick: Bool, webKit: Bool) -> Bool {
        newTab && !shiftClick && !webKit
    }
}
