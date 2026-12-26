import AppKit

/// The strip that stays in sight of a Picture in Picture window tucked away at the screen's edge (#2680): the video under
/// the hover controls' even dark layer, with a chevron pointing back into the screen. Presses go through to the overlay,
/// which brings the window back or drags it.
@MainActor
final class PictureInPictureStripView: NSView {
    var onPress: () -> Void = {}
    private let chevron = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(PictureInPictureLayout.scrimAlpha).cgColor
        // Chromium's window is rounded; the layer stays inside its corners (#463).
        layer?.cornerRadius = PictureInPictureLayout.cornerRadius
        layer?.cornerCurve = .continuous
        chevron.contentTintColor = .white
        chevron.symbolConfiguration = .init(pointSize: 18, weight: .semibold)
        addSubview(chevron)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.tr("Show video"))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Along the edge of a window of `size` that is still on screen, for one tucked away past `side`.
    func show(_ side: PictureInPictureTuck.Side, in size: NSSize) {
        let width = PictureInPictureTuck.strip
        frame = NSRect(x: side == .right ? 0 : size.width - width, y: 0, width: width, height: size.height)
        autoresizingMask = side == .right ? [.height] : [.height, .minXMargin]
        layer?.maskedCorners = side == .right ? [.layerMinXMinYCorner, .layerMinXMaxYCorner] : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        chevron.image = NSImage(systemSymbolName: side == .right ? "chevron.compact.left" : "chevron.compact.right", accessibilityDescription: nil)
        chevron.frame = bounds
        chevron.autoresizingMask = [.width, .height]
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}
