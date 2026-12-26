import AppKit
import QuartzCore

/// Discussion #1123's marks in the sidebar (Toni Biočić), each behind its setting in Settings ▸ AI ▸ Agents, off by default:
/// the agent's card in the player's stack (AgentCardView, its spinner an AgentRingLayer), a glow in Dia's gradient
/// round the row (AgentRowGlowLayer, Discussion #1227) and a tint of it over the row (AgentTintLayer). The colours are the page glow's
/// (MCPAgentPresence.PageGlow.colours); with Reduce Motion nothing in them moves (SidebarMark.moves).
@MainActor
enum AgentMarkColors {
    static var dia: [CGColor] {
        MCPAgentPresence.PageGlow.colours.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1).cgColor }
    }
    static var moves: Bool { MCPAgentPresence.SidebarMark.moves(reduceMotion: ReduceMotion.isOn) }
}

/// A thin ring in Dia's gradient, a light running round it: the agent card's spinner. With Reduce Motion it stays still.
@MainActor
final class AgentRingLayer: CALayer {
    private let gradient = CAGradientLayer()
    private let ring = CAShapeLayer()
    static let width: CGFloat = 1.6
    static let gap: CGFloat = 2

    override init() {
        super.init()
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        let c = AgentMarkColors.dia
        gradient.colors = c + [c[0]]
        addSublayer(gradient)
        ring.fillColor = nil
        ring.strokeColor = NSColor.black.cgColor
        ring.lineWidth = Self.width
        mask = ring
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Round `icon` (in the superlayer's coordinates), `radius` its corners.
    func place(around icon: CGRect, radius: CGFloat) {
        let outer = icon.insetBy(dx: -(Self.gap + Self.width), dy: -(Self.gap + Self.width))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = outer
        let side = max(outer.width, outer.height) * 1.5
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: outer.width / 2, y: outer.height / 2)
        let inset = Self.width / 2
        ring.frame = bounds
        ring.path = CGPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), cornerWidth: radius + Self.gap,
                           cornerHeight: radius + Self.gap, transform: nil)
        CATransaction.commit()
        run()
    }

    /// The light runs round, or stays still with Reduce Motion.
    func run() {
        guard AgentMarkColors.moves else { return gradient.removeAnimation(forKey: "turn") }
        guard gradient.animation(forKey: "turn") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 2.4
        turn.repeatAsAmbient()
        gradient.add(turn, forKey: "turn")
    }
}

/// A soft glow in Dia's gradient round a row or a favorite's tile, slowly pulsing while the agent works (Mark in the
/// sidebar ▸ Glow around the row, Toni's E in Discussion #1227). The gradient runs blue to orange across, in the page
/// glow's colours (MCPAgentPresence.RowGlow.colours); it shows through a mask that is a 1 pt edge on the row's outline and that edge's blurred shadow, so it lies
/// round the row and fades out past it. The pulse grows the blur and brightens it (MCPAgentPresence.RowGlow); with
/// Reduce Motion it stays still between the two.
@MainActor
final class AgentRowGlowLayer: CALayer {
    private let gradient = CAGradientLayer()
    private let edge = CAShapeLayer()
    typealias G = MCPAgentPresence.RowGlow

    override init() {
        super.init()
        gradient.colors = G.colours.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1).cgColor }
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        addSublayer(gradient)
        edge.fillColor = nil
        edge.strokeColor = NSColor.black.cgColor
        edge.lineWidth = G.edgeWidth
        edge.shadowColor = NSColor.black.cgColor
        edge.shadowOffset = .zero
        edge.shadowOpacity = 1
        edge.shadowRadius = G.restRadius
        mask = edge
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Round `rect` (in the superlayer's coordinates: a row's fill, a favorite's tile), `radius` its corners.
    func place(around rect: CGRect, radius: CGFloat) {
        let outer = G.frame(around: rect)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = outer
        gradient.frame = bounds
        edge.frame = bounds
        let inner = CGRect(x: G.outset, y: G.outset, width: rect.width, height: rect.height).insetBy(dx: G.edgeWidth / 2, dy: G.edgeWidth / 2)
        let path = CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil)
        edge.path = path
        edge.shadowPath = path.copy(strokingWithWidth: G.haloSource, lineCap: .butt, lineJoin: .round, miterLimit: 10)
        CATransaction.commit()
        run()
    }

    /// The halo's blur now and how bright it is, for scenarios: "glow r=<blur> o=<opacity> pulse=<0|1>".
    var readout: String {
        let p = presentation() ?? self
        let r = (edge.presentation() ?? edge).shadowRadius
        return String(format: "glow r=%.1f o=%.2f pulse=%d", r, p.opacity, edge.animation(forKey: "pulse") == nil ? 0 : 1)
    }

    /// The pulse, or the still glow with Reduce Motion.
    func run() {
        guard AgentMarkColors.moves else {
            edge.removeAnimation(forKey: "pulse")
            removeAnimation(forKey: "pulse")
            edge.shadowRadius = G.stillRadius()
            opacity = (G.restOpacity + G.peakOpacity) / 2
            return
        }
        guard edge.animation(forKey: "pulse") == nil else { return }
        edge.shadowRadius = G.restRadius
        opacity = G.restOpacity
        let grow = CABasicAnimation(keyPath: "shadowRadius")
        grow.fromValue = G.restRadius
        grow.toValue = G.peakRadius
        let brighten = CABasicAnimation(keyPath: "opacity")
        brighten.fromValue = G.restOpacity
        brighten.toValue = G.peakOpacity
        for (layer, a) in [(edge as CALayer, grow), (self as CALayer, brighten)] {
            a.duration = G.halfPeriod
            a.autoreverses = true
            a.repeatAsAmbient()
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(a, forKey: "pulse")
        }
    }
}

/// A light tint of Dia's gradient over a row, Dia's shimmer crossing it while the agent works (Mark in the sidebar ▸
/// Tinted row). With Reduce Motion the shimmer stays away and the tint stays.
@MainActor
final class AgentTintLayer: CALayer {
    private let tint = CAGradientLayer()
    private let shimmer = CAGradientLayer()
    static let tintAlpha: Float = 0.32

    override init() {
        super.init()
        masksToBounds = true
        tint.colors = AgentMarkColors.dia
        tint.startPoint = CGPoint(x: 0, y: 0.5)
        tint.endPoint = CGPoint(x: 1, y: 0.5)
        tint.opacity = Self.tintAlpha
        addSublayer(tint)
        let white = NSColor.white
        shimmer.colors = [white.withAlphaComponent(0).cgColor, white.withAlphaComponent(0.22).cgColor, white.withAlphaComponent(0).cgColor]
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        addSublayer(shimmer)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Over `rect` (the row's fill), `radius` its corners.
    func place(over rect: CGRect, radius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = rect
        cornerRadius = radius
        cornerCurve = .continuous
        tint.frame = bounds
        shimmer.frame = CGRect(x: -bounds.width * 0.4, y: 0, width: bounds.width * 0.4, height: bounds.height)
        CATransaction.commit()
        run()
    }

    func run() {
        guard AgentMarkColors.moves else {
            shimmer.removeAnimation(forKey: "cross")
            shimmer.isHidden = true
            return
        }
        shimmer.isHidden = false
        guard shimmer.animation(forKey: "cross") == nil, bounds.width > 0 else { return }
        let cross = CABasicAnimation(keyPath: "position.x")
        cross.fromValue = -bounds.width * 0.2
        cross.toValue = bounds.width * 1.2
        cross.duration = 2.2
        cross.repeatAsAmbient()
        cross.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        shimmer.add(cross, forKey: "cross")
    }
}

/// The agent's card in the sidebar's player stack (Settings ▸ AI ▸ Agents ▸ Agent card in the sidebar, Discussion #1123): the
/// agent's face, what its pill says it does in that tab, and a small ring in Dia's gradient that turns while it works.
/// It shows while the agent's page isn't on screen (NowPlaying.onScreen: its pill is there then), and a click on it opens
/// that page. Dark, as the agent's pill is, whatever the space's colours.
@MainActor
final class AgentCardView: NSView, NowPlayingCard {
    let tab: UUID
    private let content = NSView()
    private let face = AgentFaceLayer()
    private let label = NSTextField(wrappingLabelWithString: "")
    private let spinner = AgentRingLayer()
    private let open: (AgentCardView) -> Void
    /// A windowless page's card (Discussion #1123): a click offers Take Over, as there is no page to open.
    let windowless: Bool
    private(set) var text = ""
    var colors: NowPlayingColors
    var drawerOpen = false
    var contentHidden: Bool {
        get { content.isHidden }
        set { if content.isHidden != newValue { content.isHidden = newValue } }
    }
    var ghostVisible = false
    private var opened = false
    static let fill = AgentPill.background
    static let faceSide: CGFloat = 18
    static let ringSide: CGFloat = 12

    init(tab: UUID, colors: NowPlayingColors, windowless: Bool = false, open: @escaping (AgentCardView) -> Void) {
        self.tab = tab
        self.windowless = windowless
        self.colors = colors
        self.open = open
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Self.fill.cgColor
        layer?.cornerRadius = NowPlayingMetrics.corner
        layer?.cornerCurve = .continuous
        addSubview(content)
        content.wantsLayer = true
        content.layer?.addSublayer(face)
        content.layer?.addSublayer(spinner)
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = NSColor.white.withAlphaComponent(0.9)
        // Word wrap with the last line truncated: .byTruncatingTail would keep the label to one line whatever
        // maximumNumberOfLines says, so two-line words showed one cut line at the top of a two-line card.
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byWordWrapping
        label.cell?.wraps = true
        label.cell?.truncatesLastVisibleLine = true
        content.addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        toolTip = nil
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ m: NowPlayingCardModel) {}

    /// The card's words: what the agent last did in its tab.
    func apply(card: MCPAgentPresence.AgentCard) {
        guard card.text != text else { return }
        text = card.text
        label.stringValue = card.text
        setAccessibilityLabel(card.text)
        setAccessibilityHelp(windowless ? L10n.tr("Offers Take Over: the agent works in a page with no window") : L10n.tr("Opens the page the agent works in"))
        needsLayout = true
    }

    func setOpened(_ open: Bool, animated: Bool) {
        opened = open
        needsLayout = true
    }

    /// The stack's rest height, which a card with one line keeps when the stack opens (set by the tray's style).
    var restHeight: CGFloat = NowPlayingMetrics.collapsedHeight
    /// The player's corners, so the card matches the cards it stacks with (set by the tray's style): the island's are a
    /// tab row's 10 pt, not Arc's 6 (Victor, 5 Dec: the agent card's corners were tighter than the player's above it).
    var corner: () -> CGFloat = { NowPlayingMetrics.corner } {
        didSet { needsLayout = true }
    }
    private static let lead: CGFloat = 12, gap: CGFloat = 9
    /// Measures words as the label lays them out (its cell's padding included), so the lines the card counts are the
    /// lines the label draws.
    private lazy var measure: NSTextFieldCell = {
        let cell = NSTextFieldCell(textCell: "")
        cell.font = label.font
        cell.wraps = true
        cell.lineBreakMode = .byWordWrapping
        return cell
    }()

    private func measuredHeight(_ words: String, width: CGFloat) -> CGFloat {
        measure.stringValue = words
        return measure.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: CGFloat.greatestFiniteMagnitude)).height
    }

    private var lineHeight: CGFloat { ceil(measuredHeight("X", width: CGFloat.greatestFiniteMagnitude)) }

    private func textWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - (Self.lead + Self.faceSide + Self.gap) - Self.lead - Self.ringSide - Self.gap)
    }

    /// How many lines the words wrap to at the card's width.
    private func neededLines(width: CGFloat) -> Int {
        let w = textWidth(width)
        guard w > 0, !text.isEmpty else { return 1 }
        return max(1, Int((measuredHeight(text, width: w) / lineHeight).rounded()))
    }

    private func cardLayout(width: CGFloat) -> (lines: Int, height: CGFloat) {
        MCPAgentPresence.agentCardLayout(neededLines: neededLines(width: width), opened: opened, lineHeight: lineHeight, rest: restHeight)
    }

    func openHeight(width: CGFloat) -> CGFloat? {
        MCPAgentPresence.agentCardLayout(neededLines: neededLines(width: width), opened: true, lineHeight: lineHeight, rest: restHeight).height
    }

    /// "agent h=48 lines=2 drawn=2 mid=1 r=6 '…'": the card's height, the lines it gives its words, the lines the label
    /// draws in its frame, and whether the words sit in the card's middle as the face and ring do, and its corner radius.
    var debugReadout: String {
        let fits = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: CGFloat.greatestFiniteMagnitude)).height ?? 0
        let oneLine = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)).height ?? 1
        let drawn = min(label.maximumNumberOfLines, Int((fits / max(oneLine, 1)).rounded()))
        let mid = abs(label.frame.midY - bounds.midY) < 1.5 ? 1 : 0
        let r = layer?.cornerRadius ?? 0
        return "agent h=\(Int(frame.height.rounded())) lines=\(label.maximumNumberOfLines) drawn=\(drawn) mid=\(mid) r=\(Int(r.rounded())) '\(text)'"
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // Tab height (Discussions #637) changes the island's corner while the card shows.
        if layer?.cornerRadius != corner() { layer?.cornerRadius = corner() }
        content.frame = bounds
        let scale = window?.backingScaleFactor ?? 2
        let lead = Self.lead, gap = Self.gap
        face.configure(side: Self.faceSide, fill: .white, eyes: Self.fill, outline: nil, scale: scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.frame = CGRect(x: lead, y: (bounds.height - Self.faceSide) / 2, width: Self.faceSide, height: Self.faceSide)
        CATransaction.commit()
        let ringBox = CGRect(x: bounds.width - lead - Self.ringSide, y: (bounds.height - Self.ringSide) / 2,
                             width: Self.ringSide, height: Self.ringSide)
            .insetBy(dx: AgentRingLayer.gap + AgentRingLayer.width, dy: AgentRingLayer.gap + AgentRingLayer.width)
        spinner.place(around: ringBox, radius: ringBox.width / 2)
        let textX = lead + Self.faceSide + gap
        let textW = textWidth(bounds.width)
        let lines = cardLayout(width: bounds.width).lines
        label.maximumNumberOfLines = lines
        let h = lineHeight * CGFloat(lines)
        label.preferredMaxLayoutWidth = textW
        label.frame = CGRect(x: textX, y: (bounds.height - h) / 2, width: textW, height: h)
    }

    // The card takes every click itself: its words are a label, which took a click on them and its mouse-up for itself,
    // so a click there opened nothing, and an untaken press could drag the window instead (Victor, 5 Dec).
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override var mouseDownCanMoveWindow: Bool { false }
    // A scenario's click: its copy stays behind the other apps' windows, where a first click only activates.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { event.map(TestGesture.posted) == true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        open(self)
    }

    override func accessibilityPerformPress() -> Bool { open(self); return true }

    /// For cra://debug?agentCardHits: the face's, the words' and the ring's middles, in the card's coordinates.
    var debugSpots: [(String, NSPoint)] {
        [("face", NSPoint(x: face.frame.midX, y: face.frame.midY)), ("words", NSPoint(x: label.frame.minX + 6, y: label.frame.midY)),
         ("ring", NSPoint(x: spinner.frame.midX, y: spinner.frame.midY)), ("mid", NSPoint(x: content.bounds.midX, y: content.bounds.midY))]
            .map { ($0.0, content.convert($0.1, to: self)) }
    }
}
