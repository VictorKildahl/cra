import Foundation

/// Switches for the paths that rest on private or fragile API, so a scenario can run each
/// one and a new macOS that breaks the private path fails a gate instead of shipping.
/// CRA_FLAGS="backdrop=material&sidebarSlide=frozen&sidebar=window" sets them for a test instance; the log names the choice once.
struct FeatureFlags: Equatable {
    enum Backdrop: String { case layer, material }
    /// `layer`: the sidebar's behind-window blur is a CABackdropLayer with Core Animation's
    /// private gaussian CAFilter (ShellView), calibrated against Arc; it falls back to
    /// `material` when the runtime lacks those classes. `material`: NSVisualEffectView only.
    var backdrop: Backdrop = .layer
    /// `live` (Arc's, #613): ⌘S resizes the page every frame of the sidebar's slide. `frozen` (#317): the page is
    /// sized once for where it ends up and the card slides over it.
    var sidebarSlide: SidebarSlidePages = .arcs
    enum Sidebar: String { case panels, window }
    /// Where the floating sidebar and the overlays (the command bar, the find bar, a folder's preview, Peek) are drawn.
    /// `window` (#1927, the default since Victor tried it on 20 Dec 2026): in the browser window itself, over the page, as
    /// Arc's one window does; their panels are never ordered in, so they can't join a Space or outlive their window
    /// (FloatingSidebarController.inWindow). `panels`: each in a child window of its own over the browser window, as
    /// before.
    var sidebar: Sidebar = .window
    /// Local comparison with #337's fixed-height card. Only the test instance opts in.
    var fitLittleCard = false

    init(backdrop: Backdrop = .layer, sidebarSlide: SidebarSlidePages = .arcs, sidebar: Sidebar = .window) {
        self.backdrop = backdrop
        self.sidebarSlide = sidebarSlide
        self.sidebar = sidebar
    }

    /// "backdrop=material&…"; unknown keys and values keep the defaults.
    init(parsing spec: String) {
        self.init()
        for pair in spec.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            if kv[0] == "backdrop", let v = Backdrop(rawValue: kv[1]) { backdrop = v }
            if kv[0] == "sidebarSlide", let v = SidebarSlidePages(rawValue: kv[1]) { sidebarSlide = v }
            if kv[0] == "sidebar", let v = Sidebar(rawValue: kv[1]) { sidebar = v }
            if kv[0] == "littleCard" { fitLittleCard = kv[1] == "fit" }
        }
    }

    static let current = FeatureFlags(parsing: ProcessInfo.processInfo.environment["CRA_FLAGS"] ?? "")

    var summary: String {
        "backdrop=\(backdrop.rawValue) sidebarSlide=\(sidebarSlide.rawValue) sidebar=\(sidebar.rawValue)"
            + (fitLittleCard ? " littleCard=fit" : "")
    }
}
