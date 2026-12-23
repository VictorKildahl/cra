import CoreGraphics

/// The trailing shortcut hint offered on the command bar's input row ("Search YouTube  Tab" or
/// "Search YouTube  Tab or Space", #2048): the key labels, connector, and right-to-left layout shared by
/// the command bar and the home page search bar.
public struct CommandBarScopeHint: Equatable, Sendable {
    public let text: String
    public let keys: [String]
    public static var connector: String { L10n.tr("or") }
    /// The keycaps' names. "Tab" and "Space" are a browser tab and a Cra space everywhere else, so the keys have
    /// keys of their own (#2469).
    public static var tabKey: String { L10n.lookup(L10n.key("Tab key"), english: "Tab") }
    public static var spaceKey: String { L10n.lookup(L10n.key("Space key"), english: "Space") }

    public init(text: String, acceptsSpace: Bool) {
        self.text = text
        self.keys = acceptsSpace ? [Self.tabKey, Self.spaceKey] : [Self.tabKey]
    }

    public var showsSpace: Bool { keys.count > 1 }

    /// Plain description of the offered hint, e.g. "Search YouTube Tab" or "Search YouTube Tab or Space".
    public var summary: String { L10n.tr("\(text) \(keys.joined(separator: " \(Self.connector) "))") }

    /// Command bar keycap and spacing metrics: Arc 1.170 measured 23 pt tall, 4 pt padding around the key name,
    /// 10 pt after the hint and 14 pt before the text field; the #2048 Arc capture shows equal gaps around "or"
    /// matching `hintToKeycapGap`.
    public static let keycapHeight: CGFloat = 23
    public static let keycapCornerRadius: CGFloat = 6
    public static let keycapPaddingX: CGFloat = 4
    public static let hintToKeycapGap: CGFloat = 10
    public static let leadingGap: CGFloat = 14
    /// Home page search bar spacing (NSTextField labels carry ~2 pt side padding, matching the visual gaps above).
    public static let homeHintToKeycapGap: CGFloat = 8
    public static let homeLeadingGap: CGFloat = 10

    public struct Layout: Equatable, Sendable {
        public var hint: CGRect
        public var tabKeycap: CGRect
        public var connector: CGRect?
        public var spaceKeycap: CGRect?
        /// The trailing edge left for the text field (before `leadingGap`).
        public var fieldMaxX: CGFloat
    }

    /// Places the hint, its Tab keycap, and (when both `connectorSize` and `spaceKeycapSize` are given) "or" and the
    /// Space keycap working inward from `rightEdge`, vertically centred on `midY`.
    public static func layout(rightEdge: CGFloat, midY: CGFloat, hintSize: CGSize,
                              tabKeycapSize: CGSize, connectorSize: CGSize?,
                              spaceKeycapSize: CGSize?, hintToKeycapGap: CGFloat = hintToKeycapGap,
                              leadingGap: CGFloat = leadingGap) -> Layout {
        var right = rightEdge
        var spaceRect: CGRect?
        var connectorRect: CGRect?
        if let spaceSize = spaceKeycapSize, let connSize = connectorSize {
            let sr = CGRect(x: right - spaceSize.width, y: midY - spaceSize.height / 2,
                            width: spaceSize.width, height: spaceSize.height)
            spaceRect = sr
            right = sr.minX - hintToKeycapGap
            let cr = CGRect(x: right - connSize.width, y: midY - connSize.height / 2,
                            width: connSize.width, height: connSize.height)
            connectorRect = cr
            right = cr.minX - hintToKeycapGap
        }
        let tabRect = CGRect(x: right - tabKeycapSize.width, y: midY - tabKeycapSize.height / 2,
                             width: tabKeycapSize.width, height: tabKeycapSize.height)
        right = tabRect.minX - hintToKeycapGap
        let hintRect = CGRect(x: right - hintSize.width, y: midY - hintSize.height / 2,
                              width: hintSize.width, height: hintSize.height)
        return Layout(hint: hintRect, tabKeycap: tabRect, connector: connectorRect,
                      spaceKeycap: spaceRect, fieldMaxX: hintRect.minX - leadingGap)
    }
}
