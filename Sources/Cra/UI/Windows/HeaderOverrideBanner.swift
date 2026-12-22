import AppKit
import QuartzCore

/// Expanded warning banner shown inside an affected pane card while MCP `browser_headers` overrides are active or paused.
/// Trailing controls (left to right): `[Abort] | [Pause / Resume] [Dismiss]`.
final class HeaderOverrideBannerView: NSView {
    static let height: CGFloat = 34

    var onDismiss: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onAbort: (() -> Void)?

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let abortButton = NSButton(title: L10n.tr("Abort"), target: nil, action: nil)
    private let buttonDivider = NSView()
    private let pauseButton = NSButton(title: L10n.tr("Pause"), target: nil, action: nil)
    private let dismissButton = NSButton(title: L10n.tr("Dismiss"), target: nil, action: nil)
    private let bottomHairline = NSView()

    private var summary: BrowserHeaders.BannerSummary?
    private var currentTier: BrowserHeaders.BannerLayoutTier = .full
    private var lastAppliedTier: BrowserHeaders.BannerLayoutTier?
    private var lastAppliedSummary: BrowserHeaders.BannerSummary?
    private var fixedPauseTextWidth: CGFloat = 66
    private var reduceTransparencyObserver: NSObjectProtocol?

    var displayedText: String { label.stringValue }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerCurve = .continuous

        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        addSubview(label)

        for (btn, sel) in [
            (abortButton, #selector(abortPressed)),
            (pauseButton, #selector(pausePressed)),
            (dismissButton, #selector(dismissPressed)),
        ] {
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.font = .systemFont(ofSize: 11, weight: .semibold)
            btn.target = self
            btn.action = sel
            addSubview(btn)
        }
        abortButton.hasDestructiveAction = true
        abortButton.toolTip = L10n.tr("Clear header overrides for this session immediately")

        // Measure both Pause and Resume once so toggling never causes horizontal shift.
        pauseButton.title = L10n.tr("Pause")
        pauseButton.sizeToFit()
        let pauseW = ceil(pauseButton.frame.width)
        pauseButton.title = L10n.tr("Resume")
        pauseButton.sizeToFit()
        let resumeW = ceil(pauseButton.frame.width)
        fixedPauseTextWidth = max(66, max(pauseW, resumeW))
        pauseButton.title = L10n.tr("Pause")

        buttonDivider.wantsLayer = true
        addSubview(buttonDivider)

        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)

        reduceTransparencyObserver = NotificationCenter.default.addObserver(
            forName: ReduceTransparency.changed,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyColors() }
        }
    }

    deinit {
        if let reduceTransparencyObserver {
            NotificationCenter.default.removeObserver(reduceTransparencyObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with summary: BrowserHeaders.BannerSummary) {
        self.summary = summary
        toolTip = summary.bannerToolTip
        updateControlsForCurrentWidth(force: true)
        applyColors()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func updateControlsForCurrentWidth(force: Bool = false) {
        let width = bounds.width > 0 ? Double(bounds.width) : 600
        let tier = BrowserHeaders.bannerLayoutTier(width: width)
        guard force || tier != lastAppliedTier || summary != lastAppliedSummary else { return }
        lastAppliedTier = tier
        lastAppliedSummary = summary
        currentTier = tier
        let isPaused = summary?.isPaused == true

        if let summary {
            label.stringValue = summary.bannerText(for: tier)
        } else {
            label.stringValue = ""
        }

        // Pause / Resume button
        pauseButton.toolTip = isPaused ? L10n.tr("Resume header overrides") : L10n.tr("Pause header overrides (keep rules)")
        if tier == .compactAll {
            pauseButton.title = ""
            pauseButton.image = NSImage(
                systemSymbolName: isPaused ? "play.fill" : "pause.fill",
                accessibilityDescription: isPaused ? L10n.tr("Resume") : L10n.tr("Pause")
            )
            pauseButton.imagePosition = .imageOnly
        } else {
            pauseButton.image = nil
            pauseButton.imagePosition = .noImage
            pauseButton.title = isPaused ? L10n.tr("Resume") : L10n.tr("Pause")
        }

        // Dismiss button
        dismissButton.toolTip = L10n.tr("Collapse banner to slim strip")
        if tier == .full {
            dismissButton.isBordered = true
            dismissButton.bezelStyle = .rounded
            dismissButton.image = nil
            dismissButton.imagePosition = .noImage
            dismissButton.title = L10n.tr("Dismiss")
        } else {
            dismissButton.isBordered = false
            dismissButton.title = ""
            dismissButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.tr("Dismiss"))
            dismissButton.imagePosition = .imageOnly
        }
    }

    private func applyColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let reduceTransparency = ReduceTransparency.shared.isOn
        let paused = summary?.isPaused == true
        let conflict = !paused && summary?.hasConflict == true
        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        if paused {
            bg = dark
                ? NSColor(srgbRed: 0.17, green: 0.17, blue: 0.185, alpha: reduceTransparency ? 1.0 : 0.96)
                : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: reduceTransparency ? 1.0 : 0.98)
            border = dark
                ? NSColor(srgbRed: 0.32, green: 0.32, blue: 0.35, alpha: reduceTransparency ? 1.0 : 0.90)
                : NSColor(srgbRed: 0.78, green: 0.78, blue: 0.80, alpha: reduceTransparency ? 1.0 : 0.95)
            fg = dark
                ? NSColor(srgbRed: 0.78, green: 0.79, blue: 0.82, alpha: 1.0)
                : NSColor(srgbRed: 0.32, green: 0.33, blue: 0.36, alpha: 1.0)
        } else if conflict {
            bg = dark
                ? NSColor(srgbRed: 0.28, green: 0.12, blue: 0.09, alpha: reduceTransparency ? 1.0 : 0.96)
                : NSColor(srgbRed: 0.99, green: 0.91, blue: 0.89, alpha: reduceTransparency ? 1.0 : 0.98)
            border = dark
                ? NSColor(srgbRed: 0.56, green: 0.23, blue: 0.17, alpha: reduceTransparency ? 1.0 : 0.90)
                : NSColor(srgbRed: 0.90, green: 0.60, blue: 0.54, alpha: reduceTransparency ? 1.0 : 0.95)
            fg = dark
                ? NSColor(srgbRed: 1.00, green: 0.83, blue: 0.78, alpha: 1.0)
                : NSColor(srgbRed: 0.49, green: 0.12, blue: 0.07, alpha: 1.0)
        } else {
            bg = dark
                ? NSColor(srgbRed: 0.22, green: 0.16, blue: 0.08, alpha: reduceTransparency ? 1.0 : 0.96)
                : NSColor(srgbRed: 0.99, green: 0.95, blue: 0.86, alpha: reduceTransparency ? 1.0 : 0.98)
            border = dark
                ? NSColor(srgbRed: 0.45, green: 0.31, blue: 0.12, alpha: reduceTransparency ? 1.0 : 0.90)
                : NSColor(srgbRed: 0.90, green: 0.76, blue: 0.48, alpha: reduceTransparency ? 1.0 : 0.95)
            fg = dark
                ? NSColor(srgbRed: 0.99, green: 0.88, blue: 0.68, alpha: 1.0)
                : NSColor(srgbRed: 0.41, green: 0.26, blue: 0.03, alpha: 1.0)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = bg.cgColor
        bottomHairline.layer?.backgroundColor = border.cgColor
        buttonDivider.layer?.backgroundColor = border.cgColor
        CATransaction.commit()

        label.textColor = fg
        let symbolName: String
        if paused {
            symbolName = "pause.circle.fill"
        } else if conflict {
            symbolName = "exclamationmark.triangle.fill"
        } else {
            symbolName = "arrow.left.arrow.right"
        }
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        iconView.contentTintColor = fg

        let destructiveRed = dark
            ? NSColor(srgbRed: 1.00, green: 0.48, blue: 0.44, alpha: 1.0)
            : NSColor(srgbRed: 0.76, green: 0.14, blue: 0.10, alpha: 1.0)
        abortButton.attributedTitle = NSAttributedString(
            string: L10n.tr("Abort"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: destructiveRed,
            ]
        )
        abortButton.contentTintColor = destructiveRed
        dismissButton.contentTintColor = currentTier == .full ? nil : fg
        pauseButton.contentTintColor = currentTier == .compactAll ? fg : nil
    }

    override func layout() {
        super.layout()
        let beforeTier = currentTier
        updateControlsForCurrentWidth()
        if currentTier != beforeTier {
            applyColors()
        }

        bottomHairline.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)

        abortButton.sizeToFit()
        let abortW = max(58, ceil(abortButton.frame.width))
        let btnH = abortButton.frame.height
        let btnY = floor((bounds.height - btnH) / 2)

        // Trailing controls left -> right: [Abort] | [Pause / Resume] [Dismiss]
        let dismissFrame: NSRect
        if currentTier == .full {
            dismissButton.sizeToFit()
            let dismissW = max(66, ceil(dismissButton.frame.width))
            dismissFrame = NSRect(x: max(8, bounds.width - dismissW - 10), y: btnY, width: dismissW, height: btnH)
        } else {
            let iconBtn: CGFloat = 22
            dismissFrame = NSRect(x: max(8, bounds.width - iconBtn - 8), y: floor((bounds.height - iconBtn) / 2), width: iconBtn, height: iconBtn)
        }
        dismissButton.frame = dismissFrame

        let pauseW: CGFloat = currentTier == .compactAll ? 28 : fixedPauseTextWidth
        let pauseX = max(8, dismissFrame.minX - pauseW - 6)
        pauseButton.frame = NSRect(x: pauseX, y: btnY, width: pauseW, height: btnH)

        if currentTier == .compactAll {
            buttonDivider.isHidden = true
            abortButton.frame = NSRect(x: max(8, pauseButton.frame.minX - abortW - 6), y: btnY, width: abortW, height: btnH)
        } else {
            buttonDivider.isHidden = false
            let dividerH: CGFloat = 16
            let dividerX = max(8, pauseButton.frame.minX - 7)
            buttonDivider.frame = NSRect(x: dividerX, y: floor((bounds.height - dividerH) / 2), width: 1, height: dividerH)
            abortButton.frame = NSRect(x: max(8, dividerX - abortW - 6), y: btnY, width: abortW, height: btnH)
        }

        let iconSize: CGFloat = 14
        iconView.frame = NSRect(x: 12, y: floor((bounds.height - iconSize) / 2), width: iconSize, height: iconSize)
        let labelX = iconView.frame.maxX + 8
        let labelW = max(0, abortButton.frame.minX - labelX - 10)
        label.frame = NSRect(x: labelX, y: floor((bounds.height - 15) / 2), width: labelW, height: 15)
    }

    @objc private func dismissPressed() { onDismiss?() }
    @objc private func pausePressed() { onTogglePause?() }
    @objc private func abortPressed() { onAbort?() }
}

/// Zero-occlusion 6 pt hit strip (4 pt amber/crimson/grey bar) placed above an affected pane when its banner is dismissed.
/// Hovering highlights the strip with details; clicking re-expands the full `HeaderOverrideBannerView`.
final class HeaderOverrideStripView: NSView {
    static let height: CGFloat = 6

    var onExpand: (() -> Void)?
    /// When docked inside a `PaneCardView`, fills the full 6 pt band edge-to-edge with zero transparent slits
    /// so the window Space gradient cannot bleed between the toolbar and the page.
    var fillsEdgeToEdge = false {
        didSet {
            guard fillsEdgeToEdge != oldValue else { return }
            needsLayout = true
            applyColors()
        }
    }

    private let barView = NSView()
    private var summary: BrowserHeaders.BannerSummary?
    private var hovered = false
    private var trackingArea: NSTrackingArea?
    private var reduceTransparencyObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        barView.wantsLayer = true
        barView.layer?.cornerCurve = .continuous
        barView.layer?.cornerRadius = 2
        addSubview(barView)

        reduceTransparencyObserver = NotificationCenter.default.addObserver(
            forName: ReduceTransparency.changed,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyColors() }
        }
    }

    deinit {
        if let reduceTransparencyObserver {
            NotificationCenter.default.removeObserver(reduceTransparencyObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with summary: BrowserHeaders.BannerSummary) {
        self.summary = summary
        toolTip = summary.stripToolTip
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func layout() {
        super.layout()
        if fillsEdgeToEdge {
            barView.frame = bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            barView.layer?.cornerRadius = 0
            CATransaction.commit()
        } else {
            let barHeight: CGFloat = 4
            let y = floor((bounds.height - barHeight) / 2)
            barView.frame = NSRect(x: 0, y: max(0, y), width: bounds.width, height: min(barHeight, bounds.height))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            barView.layer?.cornerRadius = 2
            CATransaction.commit()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        applyColors()
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        hovered = false
        applyColors()
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onExpand?()
        }
    }

    private func applyColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let reduceTransparency = ReduceTransparency.shared.isOn
        let paused = summary?.isPaused == true
        let conflict = !paused && summary?.hasConflict == true
        let alpha: CGFloat = fillsEdgeToEdge ? 1.0 : (hovered ? 1.0 : (reduceTransparency ? 0.95 : (paused ? 0.84 : 0.88)))
        let barColor: NSColor
        if paused {
            if fillsEdgeToEdge && !hovered {
                barColor = dark
                    ? NSColor(srgbRed: 0.42, green: 0.43, blue: 0.46, alpha: 1.0)
                    : NSColor(srgbRed: 0.66, green: 0.67, blue: 0.70, alpha: 1.0)
            } else {
                barColor = dark
                    ? NSColor(srgbRed: 0.56, green: 0.57, blue: 0.60, alpha: alpha)
                    : NSColor(srgbRed: 0.50, green: 0.51, blue: 0.55, alpha: alpha)
            }
        } else if conflict {
            if fillsEdgeToEdge && !hovered {
                barColor = dark
                    ? NSColor(srgbRed: 0.82, green: 0.30, blue: 0.22, alpha: 1.0)
                    : NSColor(srgbRed: 0.88, green: 0.32, blue: 0.24, alpha: 1.0)
            } else {
                barColor = dark
                    ? NSColor(srgbRed: 0.96, green: 0.36, blue: 0.27, alpha: alpha)
                    : NSColor(srgbRed: 0.82, green: 0.18, blue: 0.11, alpha: alpha)
            }
        } else {
            if fillsEdgeToEdge && !hovered {
                barColor = dark
                    ? NSColor(srgbRed: 0.84, green: 0.58, blue: 0.17, alpha: 1.0)
                    : NSColor(srgbRed: 0.92, green: 0.64, blue: 0.16, alpha: 1.0)
            } else {
                barColor = dark
                    ? NSColor(srgbRed: 0.97, green: 0.69, blue: 0.22, alpha: alpha)
                    : NSColor(srgbRed: 0.86, green: 0.51, blue: 0.05, alpha: alpha)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barView.layer?.backgroundColor = barColor.cgColor
        CATransaction.commit()
    }
}
