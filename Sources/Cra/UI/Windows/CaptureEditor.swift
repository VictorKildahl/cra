import AppKit

/// Arc's image editor for a capture (Capture ▸ Edit, `EaselUI.ModalImageEditor`; #851), measured live on Arc 1.174:
/// the page goes dark under a black veil and the capture shows in a card in the middle, a point per pixel, with
/// Easel's seven tools at its bottom left (CaptureEditorLayout). Shapes, arrows, text, pictures and drawing go on it
/// as on an easel. A click on the dark page around the card puts the drawing into the capture and closes the editor;
/// Escape leaves it open, as in Arc. The card comes out of the capture and goes back into it (CaptureEditorMotion, #2154).
@MainActor
final class CaptureEditorView: NSView, CaptureEditing {
    private let image: CGImage
    private let card = FlippedCardView()
    private let picture = CALayer()
    let sheet: EaselSheetView
    let toolbar = EaselToolbar()
    private let easelID: UUID
    /// The editor closed: the capture with what was drawn on it, at the capture's own pixels.
    var onDone: (CGImage) -> Void = { _ in }
    /// Where the capture shows; nil: the editor comes and goes at once.
    private var capture: NSRect?
    /// The card is on its way back into the capture.
    private(set) var isClosing = false

    init(frame: NSRect, image: CGImage) {
        self.image = image
        let document = Easel(title: "")
        easelID = document.id
        sheet = EaselSheetView(document: document)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0, alpha: CaptureEditorLayout.veil).cgColor
        card.wantsLayer = true
        card.layer?.cornerRadius = CaptureEditorLayout.cornerRadius
        card.layer?.masksToBounds = true
        picture.contents = image
        picture.contentsGravity = .resize
        card.layer?.addSublayer(picture)
        sheet.editsImage = true
        card.addSubview(sheet)
        toolbar.showsDuplicate = false
        card.addSubview(toolbar)
        addSubview(card)
        sheet.onToolDone = { [weak self] in self?.toolbar.tool = .pointer; self?.sheet.tool = .pointer }
        let pick: (Easel.Tool) -> Void = { [weak self] tool in
            guard let self else { return }
            if tool == .image { self.sheet.addPictureFromFile(); return }
            self.sheet.tool = tool
            self.toolbar.tool = tool
        }
        toolbar.onPick = pick
        sheet.onToolKey = pick
        setAccessibilityLabel(L10n.tr("Edit Capture"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var cardFrame: NSRect { card.frame }

    override func layout() {
        super.layout()
        let c = CaptureEditorLayout.card(pixels: CGSize(width: image.width, height: image.height), in: bounds.size)
        card.frame = c
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = card.bounds
        CATransaction.commit()
        let bar = CaptureEditorLayout.toolbar(in: c.size)
        toolbar.frame = bar
        sheet.avoidedRect = bar
        sheet.frame = card.bounds
    }

    /// The sheet takes the keys, so a tool's letter picks it.
    func focus() { window?.makeFirstResponder(sheet) }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !card.frame.contains(p) { finish() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return isClosing && hit != nil ? self : hit
    }

    func open(from capture: NSRect) {
        self.capture = capture
        isClosing = false
        glide(out: true)
    }

    /// cra://debug?captureEditor=: "type:<text>" types it in a new text box in the middle of the capture, "done" is the click
    /// beside the card. Then "from=40,40 320x200 card=…  gliding=0 text=0,0 320x58 ink=#FFFFFF lines=2".
    func debug(_ command: String) -> String {
        if command.hasPrefix("type:") { sheet.debugType(String(command.dropFirst(5))) }
        if command == "done" { finish() }
        func words(_ r: NSRect) -> String { "\(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))" }
        let gliding = card.layer?.animation(forKey: "glide") != nil
        return "from=\(capture.map(words) ?? "-") card=\(words(card.frame)) gliding=\(gliding ? 1 : 0) \(sheet.debugText)"
    }

    /// The card between the capture and the middle, and the veil with it. False when there is nothing to show it on.
    @discardableResult
    private func glide(out: Bool) -> Bool {
        guard let capture, window != nil, !ReduceMotion.isOn, let layer, let moving = card.layer, card.frame.width > 0 else { return false }
        let at = CGPoint(x: (moving.position.x - card.frame.minX) / card.frame.width, y: (moving.position.y - card.frame.minY) / card.frame.height)
        let o = CaptureEditorMotion.offset(of: card.frame, over: capture, anchor: at)
        let over = CATransform3DScale(CATransform3DMakeTranslation(o.dx, o.dy, 0), o.scaleX, o.scaleY, 1)
        let clear = NSColor.clear.cgColor, veil = NSColor(white: 0, alpha: CaptureEditorLayout.veil).cgColor
        // Interrupted, each goes on from where it is.
        let card = moving.animation(forKey: "glide") == nil ? nil : moving.presentation()?.transform
        let dark = layer.animation(forKey: "glide") == nil ? nil : layer.presentation()?.backgroundColor
        moving.add(Self.spring("transform", from: NSValue(caTransform3D: card ?? (out ? over : CATransform3DIdentity)),
                               to: NSValue(caTransform3D: out ? CATransform3DIdentity : over), stays: !out), forKey: "glide")
        layer.add(Self.spring("backgroundColor", from: dark ?? (out ? clear : veil), to: out ? veil : clear, stays: !out), forKey: "glide")
        return true
    }

    private static func spring(_ key: String, from: Any, to: Any, stays: Bool) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: key)
        (spring.mass, spring.stiffness, spring.damping) = (1, CaptureEditorMotion.stiffness, CaptureEditorMotion.friction)
        (spring.fromValue, spring.toValue) = (from, to)
        spring.duration = spring.settlingDuration
        if stays { (spring.fillMode, spring.isRemovedOnCompletion) = (.forwards, false) }
        return spring
    }

    private func stopGlide() {
        card.layer?.removeAnimation(forKey: "glide")
        layer?.removeAnimation(forKey: "glide")
    }

    // Escape, and keys the sheet doesn't take, stay in the editor rather than ending the capture.
    override func keyDown(with event: NSEvent) {}
    override func cancelOperation(_ sender: Any?) {}

    /// Puts the drawing into the capture and closes (the click on the dark page, or the test hook).
    func finish() {
        guard superview != nil, !isClosing else { return }
        sheet.clearPicks()
        sheet.dropEmptyTexts()
        guard let edited = sheet.document.items.isEmpty ? image : flattened() else { NSSound.beep(); return }
        sheet.closeLives()
        guard glide(out: false) else { return close(with: edited) }
        isClosing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + CaptureEditorMotion.duration) { [weak self] in
            // The capture may have ended meanwhile (discard).
            guard let self, self.isClosing else { return }
            self.close(with: edited)
        }
    }

    private func close(with edited: CGImage) {
        isClosing = false
        removeFromSuperview()
        stopGlide()
        onDone(edited)
    }

    func discard() {
        isClosing = false
        sheet.closeLives()
        removeFromSuperview()
        // Pictures added with the Image tool were kept beside a throwaway easel: its own folder, and nothing else.
        let pictures = EaselFiles.pictures(easelID)
        if pictures.lastPathComponent == easelID.uuidString { try? FileManager.default.removeItem(at: pictures) }
    }

    /// The capture with the sheet drawn over it, at the capture's pixels.
    private func flattened() -> CGImage? {
        let w = image.width, h = image.height
        guard sheet.bounds.width > 0, sheet.bounds.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = sheet.bounds.size
        sheet.cacheDisplay(in: sheet.bounds, to: rep)
        guard let drawing = rep.cgImage, let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(image, in: all)
        ctx.draw(drawing, in: all)
        return ctx.makeImage()
    }
}

private final class FlippedCardView: NSView {
    override var isFlipped: Bool { true }
}
