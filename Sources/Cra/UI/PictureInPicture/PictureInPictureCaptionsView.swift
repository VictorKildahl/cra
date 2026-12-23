import AppKit
import CraCore

/// The subtitle lines over the Picture in Picture window: white on a dark box, bottom centre. It takes no click.
final class PictureInPictureCaptionsView: NSView {
    private let box = NSView()
    private let label = NSTextField(wrappingLabelWithString: "")

    var text = "" {
        didSet { if text != oldValue { needsLayout = true } }
    }
    var controlsShown = false {
        didSet { needsLayout = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(PictureInPictureCaptions.boxAlpha).cgColor
        box.layer?.cornerRadius = PictureInPictureCaptions.boxRadius
        box.layer?.cornerCurve = .continuous
        label.textColor = .white
        label.alignment = .center
        label.isSelectable = false
        box.addSubview(label)
        box.isHidden = true
        addSubview(box)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        box.isHidden = text.isEmpty
        guard !text.isEmpty else { return }
        label.font = .systemFont(ofSize: PictureInPictureCaptions.fontSize(width: bounds.width), weight: .medium)
        label.stringValue = text
        let fit = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: bounds.width * 0.9, height: bounds.height)) ?? .zero
        let size = NSSize(width: ceil(fit.width), height: ceil(fit.height))
        box.frame = NSRect(x: ((bounds.width - size.width) / 2 - 6).rounded(),
                           y: PictureInPictureCaptions.bottom(in: bounds.size, controlsShown: controlsShown),
                           width: size.width + 12, height: size.height + 4)
        label.frame = NSRect(x: 6, y: 2, width: size.width, height: size.height)
    }

    /// `cra://debug?pipCaptions=1`: the lines on screen.
    var readout: String {
        layoutSubtreeIfNeeded()
        return box.isHidden ? "none" : label.stringValue.replacingOccurrences(of: "\n", with: " / ")
    }
}
