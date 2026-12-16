/// The link under the pointer on a WebKit page, whose frames each report their own (#1771). Safari's engine tells Cra
/// nothing about it, so a script in every frame says which link the pointer is on in that frame, or "" once it is on
/// none. As the pointer crosses from one frame's link onto another's, the two reports can come in either order, so a
/// frame's "" clears only a link that frame reported: Chromium keeps the same rule across its frames
/// (WebContentsImpl::UpdateTargetURL). Only the top frame reported before, so a link in a frame showed no link preview.
public struct FrameLinkHover: Equatable, Sendable {
    /// The link shown, "" for none.
    public private(set) var link = ""
    private var frame = ""

    public init() {}

    /// `frame` reported `link` ("" for none): the link to show when that changes, else nil.
    public mutating func report(_ link: String, frame: String) -> String? {
        if link.isEmpty, frame != self.frame { return nil }
        self.frame = link.isEmpty ? "" : frame
        guard link != self.link else { return nil }
        self.link = link
        return link
    }
}
