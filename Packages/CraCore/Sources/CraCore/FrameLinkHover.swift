/// The link under the pointer on a WebKit page, whose frames each report their own (#1771). Safari's engine tells Cra
/// nothing about it, so a script in every frame says which link the pointer is on in that frame, or "" once it is on
/// none. As the pointer crosses from one frame's link onto another's, the two reports can come in either order, so a
/// frame's "" clears only a link that frame reported: Chromium keeps the same rule across its frames
/// (WebContentsImpl::UpdateTargetURL). Only the top frame reported before, so a link in a frame showed no link preview.
public struct FrameLinkHover: Equatable, Sendable {
    /// The link shown, "" for none.
    public private(set) var link = ""
    /// Whether that link is in a frame below the top one, where WebKitBrowser loads a click that asks for no tab, split
    /// or Little Window (LinkPreview.Surface.webKitFrame).
    public private(set) var inFrame = false
    private var frame = ""

    public init() {}

    /// `frame` reported `link` ("" for none); `top`: it is the page's top frame. The link to show when it changes or
    /// moves between the top frame and another, else nil.
    public mutating func report(_ link: String, frame: String, top: Bool) -> String? {
        if link.isEmpty, frame != self.frame { return nil }
        self.frame = link.isEmpty ? "" : frame
        let wasInFrame = inFrame
        inFrame = !link.isEmpty && !top
        guard link != self.link || inFrame != wasInFrame else { return nil }
        self.link = link
        return link
    }
}
