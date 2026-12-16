import AppKit
import QuartzCore

/// Expanded warning banner shown above the page card while MCP `browser_headers` overrides are active.
/// Offers `Dismiss` (collapses to `HeaderOverrideStripView`) and `Abort` (clears all rules immediately).
final class HeaderOverrideBannerView: NSView {
    static let height: CGFloat = 34

    var onDismiss: (() -> Void)?
    var onAbort: (() -> Void)?

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let dismissButton = NSButton(title: "Dismiss", target: nil, action: nil)
    private let abortButton = NSButton(title: "Abort", target: nil, action: nil)
    private let bottomHairline = NSView()

    private var summary: BrowserHeaders.BannerSummary?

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

        for (btn, sel) in [(dismissButton, #selector(dismissPressed)), (abortButton, #selector(abortPressed))] {
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.font = .systemFont(ofSize: 11, weight: .semibold)
            btn.target = self
            btn.action = sel
            addSubview(btn)
        }

        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with summary: BrowserHeaders.BannerSummary) {
        self.summary = summary
        let headerList = summary.headerNames.prefix(4).joined(separator: ", ")
        let extraHeaders = summary.headerNames.count > 4 ? " +\(summary.headerNames.count - 4)" : ""
        let ruleWord = summary.ruleCount == 1 ? "rule" : "rules"
        if summary.hasConflict {
            let detail = summary.conflictSummary ?? "wire headers did not match"
            label.stringValue = "Header conflict (\(detail)) — \(summary.agentName) · \(summary.ruleCount) \(ruleWord)"
        } else {
            let headersPart = headerList.isEmpty ? "" : ": \(headerList)\(extraHeaders)"
            label.stringValue = "Headers modified on agent tabs by \(summary.agentName) (\(summary.ruleCount) \(ruleWord)\(headersPart)) — clears on session end"
        }
        toolTip = summary.detailLines.joined(separator: "\n")
        applyColors()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let conflict = summary?.hasConflict == true
        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        if conflict {
            bg = dark
                ? NSColor(srgbRed: 0.28, green: 0.12, blue: 0.09, alpha: 0.96)
                : NSColor(srgbRed: 0.99, green: 0.91, blue: 0.89, alpha: 0.98)
            border = dark
                ? NSColor(srgbRed: 0.56, green: 0.23, blue: 0.17, alpha: 0.9)
                : NSColor(srgbRed: 0.90, green: 0.60, blue: 0.54, alpha: 0.95)
            fg = dark
                ? NSColor(srgbRed: 1.00, green: 0.83, blue: 0.78, alpha: 1)
                : NSColor(srgbRed: 0.49, green: 0.12, blue: 0.07, alpha: 1)
        } else {
            bg = dark
                ? NSColor(srgbRed: 0.22, green: 0.16, blue: 0.08, alpha: 0.96)
                : NSColor(srgbRed: 0.99, green: 0.95, blue: 0.86, alpha: 0.98)
            border = dark
                ? NSColor(srgbRed: 0.45, green: 0.31, blue: 0.12, alpha: 0.9)
                : NSColor(srgbRed: 0.90, green: 0.76, blue: 0.48, alpha: 0.95)
            fg = dark
                ? NSColor(srgbRed: 0.99, green: 0.88, blue: 0.68, alpha: 1)
                : NSColor(srgbRed: 0.41, green: 0.26, blue: 0.03, alpha: 1)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = bg.cgColor
        bottomHairline.layer?.backgroundColor = border.cgColor
        CATransaction.commit()

        label.textColor = fg
        let symbolName = conflict ? "exclamationmark.triangle.fill" : "arrow.left.arrow.right"
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        iconView.image = img
        iconView.contentTintColor = fg
    }

    override func layout() {
        super.layout()
        bottomHairline.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        abortButton.sizeToFit()
        dismissButton.sizeToFit()
        let abortW = max(62, ceil(abortButton.frame.width))
        let dismissW = max(70, ceil(dismissButton.frame.width))
        let btnH = abortButton.frame.height
        let btnY = floor((bounds.height - btnH) / 2)
        abortButton.frame = NSRect(x: max(8, bounds.width - abortW - 10), y: btnY, width: abortW, height: btnH)
        dismissButton.frame = NSRect(x: max(8, abortButton.frame.minX - dismissW - 6), y: btnY, width: dismissW, height: btnH)

        let iconSize: CGFloat = 14
        iconView.frame = NSRect(x: 12, y: floor((bounds.height - iconSize) / 2), width: iconSize, height: iconSize)
        let labelX = iconView.frame.maxX + 8
        let labelW = max(0, dismissButton.frame.minX - labelX - 10)
        label.frame = NSRect(x: labelX, y: floor((bounds.height - 15) / 2), width: labelW, height: 15)
    }

    @objc private func dismissPressed() { onDismiss?() }
    @objc private func abortPressed() { onAbort?() }
}

/// Zero-occlusion 6 pt hit strip (4 pt amber/crimson bar) placed above the page card when the banner is dismissed.
/// Hovering highlights the strip with details; clicking re-expands the full `HeaderOverrideBannerView`.
final class HeaderOverrideStripView: NSView {
    static let height: CGFloat = 6

    var onExpand: (() -> Void)?

    private let barView = NSView()
    private var summary: BrowserHeaders.BannerSummary?
    private var hovered = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        barView.wantsLayer = true
        barView.layer?.cornerCurve = .continuous
        barView.layer?.cornerRadius = 2
        addSubview(barView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with summary: BrowserHeaders.BannerSummary) {
        self.summary = summary
        let details = summary.detailLines.joined(separator: "\n")
        toolTip = details.isEmpty
            ? "Click to expand header override banner"
            : details + "\nClick to expand banner"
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
        let barHeight: CGFloat = 4
        let y = floor((bounds.height - barHeight) / 2)
        barView.frame = NSRect(x: 0, y: max(0, y), width: bounds.width, height: min(barHeight, bounds.height))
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
        let conflict = summary?.hasConflict == true
        let alpha: CGFloat = hovered ? 1.0 : 0.88
        let barColor: NSColor
        if conflict {
            barColor = dark
                ? NSColor(srgbRed: 0.96, green: 0.36, blue: 0.27, alpha: alpha)
                : NSColor(srgbRed: 0.86, green: 0.22, blue: 0.14, alpha: alpha)
        } else {
            barColor = dark
                ? NSColor(srgbRed: 0.97, green: 0.69, blue: 0.22, alpha: alpha)
                : NSColor(srgbRed: 0.90, green: 0.56, blue: 0.08, alpha: alpha)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barView.layer?.backgroundColor = barColor.cgColor
        CATransaction.commit()
    }
}
