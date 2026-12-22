import CraCore
import UIKit

protocol PageMenuDelegate: AnyObject {
    func pageMenuGoBack()
    func pageMenuGoForward()
    func pageMenuReload()
    func pageMenuCopyLink()
    /// The address in the capsule: edit it in the search sheet (#572).
    func pageMenuEditAddress()
    func pageMenu(didPick tile: MobilePageMenu.Tile)
    func pageMenu(didPick row: MobilePageMenu.Row)
    func pageMenuZoom(up: Bool)
    func pageMenuResetZoom()
    func pageMenuReloadWithoutBlockers()
    /// Display Options opened or closed: the sheet changes height.
    func pageMenuDidChangeHeight()
}

/// What the page menu shows about the page it was opened on.
struct PageMenuState {
    var host: String
    var canGoBack: Bool
    var canGoForward: Bool
    var zoom: Double
    var isDesktopSite: Bool
    var canSummarize: Bool
    var blockedCount: Int
    var isFavorite = false
    /// With the Mac's Spaces on the phone: Arc Search's pin menu for the page (nil: Pin toggles the favorite).
    var pinMenu: MobilePinMenu?
    var isTranslated = false
    var isReader = false
}

/// The page menu's content, laid out to `MobilePageMenu` (Arc Search 1.49, Victor's recording).
final class PageMenuView: UIView {
    weak var delegate: PageMenuDelegate?
    /// The Pin tile's menu, asked for each time it opens (Arc Search's "Pin to Space:").
    var pinMenuProvider: (() -> UIMenu?)?
    private(set) var state: PageMenuState
    /// Display Options is open.
    private(set) var displayOptionsOpen = false

    private let capsule = UIView()
    /// The bar's plus glyph, over the capsule while it is, or is becoming, the plus (`setFold`).
    private let plusGlyph = UIImageView()
    /// The menu grown out of the bar (`setFold`): the bar's plus, where it sits in this view with the menu closed, how
    /// far the capsule is from it to its own place, and how far the rest of the menu is in. None: simply open.
    private var fold: (pill: BarButton, at: CGRect, morph: CGFloat, shown: CGFloat)?
    private let back = UIButton(type: .system)
    private let forward = UIButton(type: .system)
    private let hostLabel = PageMenuAddressLabel()
    private let link = UIButton(type: .system)
    private let reload = UIButton(type: .system)
    private var tiles: [(MobilePageMenu.Tile, PageMenuTile)] = []
    private let optionsBox = UIView()
    private let optionsHeader: PageMenuRow
    private var options: [(MobilePageMenu.Row, PageMenuRow)] = []
    private let siteBox = UIView()
    private let siteRow: PageMenuRow
    private let footer = UIControl()
    private let scrubbed = UILabel()
    private let restore = UILabel()

    init(state: PageMenuState) {
        self.state = state
        optionsHeader = PageMenuRow(row: .displayOptions, showsSeparator: false)
        siteRow = PageMenuRow(row: .siteSettings, showsSeparator: false)
        super.init(frame: .zero)

        capsule.backgroundColor = Palette.barControlFill
        capsule.layer.cornerCurve = .continuous
        capsule.layer.borderWidth = 0.5
        capsule.layer.borderColor = Palette.barControlBorder.cgColor
        // Clipped, so its controls are cut off rather than squeezed as it folds into the bar's plus (`setFold`).
        capsule.clipsToBounds = true
        addSubview(capsule)
        plusGlyph.contentMode = .center
        plusGlyph.alpha = 0
        capsule.addSubview(plusGlyph)
        configure(back, symbol: "chevron.left", size: 17, weight: .semibold, id: "menu-back", label: L10n.tr("Back"), action: #selector(backTapped))
        configure(forward, symbol: "chevron.right", size: 17, weight: .semibold, id: "menu-forward", label: L10n.tr("Forward"), action: #selector(forwardTapped))
        configure(link, symbol: "link", size: 17, weight: .medium, id: "menu-copy-link", label: L10n.tr("Copy Link"), action: #selector(linkTapped))
        configure(reload, symbol: "arrow.clockwise", size: 17, weight: .medium, id: "menu-reload", label: L10n.tr("Reload"), action: #selector(reloadTapped))
        hostLabel.font = UIFont(MobilePageMenu.hostText)
        hostLabel.textColor = Palette.primaryText
        hostLabel.textAlignment = .center
        hostLabel.lineBreakMode = .byTruncatingTail
        hostLabel.accessibilityIdentifier = "menu-host"
        hostLabel.accessibilityHint = L10n.tr("Edits the address")
        // A tap on the address edits it, as the reporter of #572 expected.
        hostLabel.isUserInteractionEnabled = true
        hostLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(addressTapped)))
        // Still read as the page's site (UIKit would make a tappable label a button).
        hostLabel.accessibilityTraits = .staticText
        capsule.addSubview(hostLabel)

        for tile in MobilePageMenu.tiles(canSummarize: state.canSummarize) {
            let view = PageMenuTile(tile: tile)
            view.addAction(UIAction { [weak self, weak view] _ in
                if let view { PressHaptics.release(view) }
                self?.delegate?.pageMenu(didPick: tile)
            }, for: .touchUpInside)
            tiles.append((tile, view))
            addSubview(view)
        }

        for box in [optionsBox, siteBox] {
            box.backgroundColor = Palette.barControlFill
            box.layer.cornerRadius = MobilePageMenu.rowCornerRadius
            box.layer.cornerCurve = .continuous
            box.clipsToBounds = true
            addSubview(box)
        }
        optionsHeader.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            PressHaptics.release(self.optionsHeader)
            self.toggleDisplayOptions()
        }, for: .touchUpInside)
        optionsBox.addSubview(optionsHeader)
        for row in MobilePageMenu.displayOptions {
            let view = PageMenuRow(row: row, showsSeparator: true)
            view.addAction(UIAction { [weak self, weak view] _ in
                if let view { PressHaptics.release(view) }
                self?.delegate?.pageMenu(didPick: row)
            }, for: .touchUpInside)
            if row == .pageZoom {
                view.onZoom = { [weak self] up in self?.delegate?.pageMenuZoom(up: up) }
                view.onResetZoom = { [weak self] in self?.delegate?.pageMenuResetZoom() }
            }
            view.alpha = 0
            options.append((row, view))
            optionsBox.addSubview(view)
        }
        siteRow.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            PressHaptics.release(self.siteRow)
            self.delegate?.pageMenu(didPick: .siteSettings)
        }, for: .touchUpInside)
        siteBox.addSubview(siteRow)
        installTypeReadout()

        // "Arc scrubbed 22 trackers / Problems? Tap to restore original page": the whole card reloads
        // the page without blockers.
        footer.backgroundColor = Palette.barControlFill
        footer.layer.cornerRadius = MobilePageMenu.rowCornerRadius
        footer.layer.cornerCurve = .continuous
        footer.accessibilityIdentifier = "menu-reload-without-blockers"
        // One button for VoiceOver: the hint says what it does, the count is its value.
        footer.isAccessibilityElement = true
        footer.accessibilityTraits = .button
        footer.accessibilityLabel = MobilePageMenu.restoreHint
        footer.addTarget(self, action: #selector(withoutBlockersTapped), for: .touchUpInside)
        footer.addTarget(self, action: #selector(footerPressed), for: .touchDown)
        addSubview(footer)
        scrubbed.isUserInteractionEnabled = false
        footer.addSubview(scrubbed)
        restore.text = MobilePageMenu.restoreHint
        restore.font = .systemFont(ofSize: 15, weight: .regular)
        restore.textColor = Palette.menuSecondaryInk
        restore.adjustsFontSizeToFitWidth = true
        restore.minimumScaleFactor = 0.7
        restore.isUserInteractionEnabled = false
        footer.addSubview(restore)
        apply(state)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configure(_ button: UIButton, symbol: String, size: CGFloat, weight: UIImage.SymbolWeight, id: String, label: String, action: Selector) {
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: weight)), for: .normal)
        button.tintColor = Palette.glyph
        button.accessibilityIdentifier = id
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        button.addTarget(self, action: #selector(capsuleTouchedDown(_:)), for: .touchDown)
        capsule.addSubview(button)
    }

    func apply(_ state: PageMenuState) {
        self.state = state
        hostLabel.text = state.host
        back.isEnabled = state.canGoBack
        forward.isEnabled = state.canGoForward
        back.tintColor = state.canGoBack ? Palette.glyph : Palette.placeholder
        forward.tintColor = state.canGoForward ? Palette.glyph : Palette.placeholder
        for (tile, view) in tiles where tile == .pin {
            view.setPinned(state.isFavorite || state.pinMenu?.isPinned == true)
            view.menuProvider = state.pinMenu == nil ? nil : { [weak self] in self?.pinMenuProvider?() }
        }
        for (tile, view) in tiles where tile == .readerMode {
            view.setTitle(MobilePageMenu.readerLabel(isReader: state.isReader))
        }
        for (row, view) in options {
            switch row {
            case .pageZoom: view.setZoomLabel(MobilePageMenu.zoomLabel(state.zoom))
            case .requestDesktopSite: view.setTitle(state.isDesktopSite ? L10n.tr("Request Mobile Site") : row.label)
            case .translate: view.setTitle(state.isTranslated ? L10n.tr("Show Original") : row.label)
            case .readerMode: view.setTitle(state.isReader ? L10n.tr("Exit Reader Mode") : row.label)
            default: break
            }
        }
        if let label = MobilePageMenu.scrubbedLabel(state.blockedCount) {
            let text = NSMutableAttributedString(string: label.text, attributes: [
                .font: UIFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: Palette.primaryText,
            ])
            if let range = label.text.range(of: label.number) {
                text.addAttribute(.font, value: UIFont.systemFont(ofSize: 17, weight: .bold), range: NSRange(range, in: label.text))
            }
            scrubbed.attributedText = text
            footer.accessibilityValue = label.text
            scrubbed.isHidden = false
        } else {
            footer.accessibilityValue = nil
            scrubbed.isHidden = true
        }
        setNeedsLayout()
    }

    /// The menu `shown` of the way in, its capsule `morph` of the way from the bar's plus `pill` to its own place,
    /// the plus sitting at `at` in this view with the menu closed into the bar (`MobilePageMenu.capsuleFold`). At 0 the
    /// capsule is drawn as the plus is, glass, rim and glyph, so the plus can take its place with nothing changing.
    func setFold(towards pill: BarButton, at: CGRect, morph: CGFloat, shown: CGFloat) {
        fold = (pill, at, morph, shown)
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func layOutFold(_ folded: MobilePageMenu.CapsuleFold?) {
        guard let fold, let folded else { return }
        for view in subviews where view !== capsule { view.alpha = fold.shown }
        for view in [back, forward, link, reload, hostLabel] as [UIView] { view.alpha = folded.controls }
        plusGlyph.bounds = CGRect(origin: .zero, size: fold.at.size)
        plusGlyph.center = CGPoint(x: capsule.bounds.midX, y: capsule.bounds.midY)
        plusGlyph.alpha = folded.plus
        // The plus as the bar draws it now: its ink can change as the bar's colour comes back while the menu closes.
        plusGlyph.image = fold.pill.glyphImage
        plusGlyph.tintColor = fold.pill.glyphInk
        // The capsule's glass and rim turn into the plus's as it folds.
        let toPill = 1 - min(1, max(0, fold.morph))
        func mix(_ own: UIColor, _ pill: UIColor?) -> UIColor {
            own.resolvedColor(with: traitCollection).blended(with: (pill ?? .clear).resolvedColor(with: traitCollection), by: toPill)
        }
        capsule.backgroundColor = mix(Palette.barControlFill, fold.pill.backgroundColor)
        capsule.layer.borderColor = mix(Palette.barControlBorder, fold.pill.layer.borderColor.map(UIColor.init(cgColor:))).cgColor
        capsule.layer.borderWidth = 0.5 + (fold.pill.layer.borderWidth - 0.5) * toPill
    }

    private func toggleDisplayOptions() {
        displayOptionsOpen.toggle()
        optionsHeader.setOpen(displayOptionsOpen)
        delegate?.pageMenuDidChangeHeight()
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            for (_, view) in self.options { view.alpha = self.displayOptionsOpen ? 1 : 0 }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = MobilePageMenu.inset
        let home = CGRect(x: inset, y: inset, width: bounds.width - 2 * inset, height: MobilePageMenu.capsuleHeight)
        let folded = fold.map { MobilePageMenu.capsuleFold(home: home, pill: $0.at, morph: $0.morph) }
        capsule.frame = folded?.frame ?? home
        capsule.layer.cornerRadius = capsule.bounds.height / 2
        // Glyph centres from the recording: 25 and 65 pt from the capsule's left, 65 and 27 from its right. Laid out
        // for the capsule's own width and centred in it, so folding clips them rather than squeezing them.
        let mid = capsule.bounds.midY, width = home.width, dx = (capsule.bounds.width - width) / 2
        back.frame = CGRect(x: dx + 25 - 22, y: mid - 22, width: 44, height: 44)
        forward.frame = CGRect(x: dx + 65 - 22, y: mid - 22, width: 44, height: 44)
        link.frame = CGRect(x: dx + width - 65 - 22, y: mid - 22, width: 44, height: 44)
        // The reload glyph reads a touch low in the capsule: its button sits 1 pt higher.
        reload.frame = CGRect(x: dx + width - 27 - 22, y: mid - 22 - 1, width: 44, height: 44)
        hostLabel.frame = CGRect(x: dx + 92, y: 0, width: max(0, width - 184), height: capsule.bounds.height)
        layOutFold(folded)

        let frames = MobilePageMenu.tileFrames(count: tiles.count, width: bounds.width)
        for (index, (_, tile)) in tiles.enumerated() {
            let box = frames[index]
            tile.frame = CGRect(x: box.minX - 6, y: box.minY, width: box.width + 12, height: box.height + MobilePageMenu.tileLabelDrop + 12)
        }

        let rowWidth = bounds.width - 2 * inset
        let groupTop = inset + MobilePageMenu.capsuleHeight + MobilePageMenu.tilesGap
            + MobilePageMenu.tileSide(in: bounds.width) + MobilePageMenu.rowsGap
        let open = displayOptionsOpen
        optionsBox.frame = CGRect(x: inset, y: groupTop, width: rowWidth,
                                  height: CGFloat(open ? 1 + options.count : 1) * MobilePageMenu.rowHeight)
        optionsHeader.frame = CGRect(x: 0, y: 0, width: rowWidth, height: MobilePageMenu.rowHeight)
        for (index, (_, row)) in options.enumerated() {
            row.frame = CGRect(x: 0, y: CGFloat(index + 1) * MobilePageMenu.rowHeight, width: rowWidth, height: MobilePageMenu.rowHeight)
        }
        siteBox.frame = CGRect(x: inset, y: optionsBox.frame.maxY + MobilePageMenu.groupGap, width: rowWidth, height: MobilePageMenu.rowHeight)
        siteRow.frame = siteBox.bounds
        footer.frame = CGRect(x: inset, y: siteBox.frame.maxY + MobilePageMenu.groupGap, width: rowWidth, height: MobilePageMenu.footerHeight)
        // The two lines start 20.7 pt in; with nothing scrubbed the hint sits alone in the middle.
        if scrubbed.isHidden {
            restore.frame = CGRect(x: 20.7, y: 0, width: rowWidth - 41.4, height: footer.bounds.height)
        } else {
            scrubbed.frame = CGRect(x: 20.7, y: 8, width: rowWidth - 41.4, height: 21)
            restore.frame = CGRect(x: 20.7, y: 29, width: rowWidth - 41.4, height: 19)
        }
    }

    @objc private func backTapped() {
        PressHaptics.release(back)
        delegate?.pageMenuGoBack()
    }

    @objc private func forwardTapped() {
        PressHaptics.release(forward)
        delegate?.pageMenuGoForward()
    }

    @objc private func reloadTapped() {
        PressHaptics.release(reload)
        delegate?.pageMenuReload()
    }

    @objc private func linkTapped() {
        PressHaptics.release(link)
        delegate?.pageMenuCopyLink()
    }

    @objc private func addressTapped() { delegate?.pageMenuEditAddress() }

    @objc private func capsuleTouchedDown(_ button: UIButton) { PressHaptics.prepare(button) }

    @objc private func footerPressed() { PressHaptics.press(footer) }

    @objc private func withoutBlockersTapped() { delegate?.pageMenuReloadWithoutBlockers() }
}

/// The address capsule's label: one very subtle tick as a finger comes down to edit the
/// address, unless it is already being edited.
final class PageMenuAddressLabel: UILabel {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard !isFirstResponder else { return }
        PressHaptics.press(self)
    }
}

/// A square tile with its label underneath.
final class PageMenuTile: UIControl {
    private let box = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let tile: MobilePageMenu.Tile
    /// The label's font and colour, for the menu's type readout.
    var labelLook: (font: UIFont, color: UIColor) { (label.font, label.textColor) }

    init(tile: MobilePageMenu.Tile) {
        self.tile = tile
        super.init(frame: .zero)
        box.backgroundColor = Palette.barControlFill
        box.layer.cornerRadius = MobilePageMenu.tileCornerRadius
        box.layer.cornerCurve = .continuous
        box.isUserInteractionEnabled = false
        addSubview(box)
        icon.image = Self.image(for: tile, pinned: false)
        icon.tintColor = Palette.glyph
        icon.contentMode = .center
        box.addSubview(icon)
        label.text = tile.label
        label.font = UIFont(MobilePageMenu.tileText)
        // Grey under the tiles, as Arc Search's (#1744).
        label.textColor = Palette.menuSecondaryInk
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = tile.label
        accessibilityIdentifier = "menu-tile-\(tile.rawValue)"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A menu that opens on a tap instead of the tile's action (the Pin tile with the Mac's Spaces).
    var menuProvider: (() -> UIMenu?)? {
        didSet {
            isContextMenuInteractionEnabled = menuProvider != nil
            showsMenuAsPrimaryAction = menuProvider != nil
        }
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu = menuProvider?() else { return nil }
        let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
        // In the order Arc Search lists them, never turned over because the menu opens upward.
        configuration.preferredMenuElementOrder = .fixed
        return configuration
    }

    /// Reader Mode reads "Exit Reader Mode" while the page is in Reader (#1353).
    func setTitle(_ title: String) {
        label.text = title
        accessibilityLabel = title
    }

    /// Pin shows whether the page is a favorite or pinned in a Space ("Pinned").
    func setPinned(_ pinned: Bool) {
        icon.image = Self.image(for: tile, pinned: pinned)
        label.text = pinned ? L10n.tr("Pinned") : tile.label
        accessibilityLabel = label.text
        accessibilityTraits = pinned ? [.button, .selected] : .button
    }

    /// Nudges the glyphs whose optical centre sits off the box's: the share arrow well up, the
    /// folded page a little up, and the magnifier a touch down.
    private var iconLift: CGFloat {
        switch tile {
        case .share: return -4
        case .summarize: return -1
        case .findOnPage: return 1
        default: return 0
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = bounds.width - 12
        box.frame = CGRect(x: 6, y: 0, width: side, height: side)
        icon.frame = box.bounds.offsetBy(dx: tile == .summarize ? -2 : 0, dy: iconLift)
        label.frame = CGRect(x: 0, y: box.frame.maxY + MobilePageMenu.tileLabelDrop - 10, width: bounds.width, height: 20)
    }

    override var isHighlighted: Bool {
        didSet {
            PressHaptics.highlightChanged(for: self, from: oldValue, to: isHighlighted)
            box.alpha = isHighlighted ? 0.55 : 1
        }
    }

    private static func image(for tile: MobilePageMenu.Tile, pinned: Bool) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        switch tile {
        case .findOnPage: return UIImage(systemName: "doc.text.magnifyingglass", withConfiguration: configuration)
        case .pin: return UIImage(systemName: pinned ? "pin.fill" : "pin", withConfiguration: configuration)
        case .share: return UIImage(systemName: "square.and.arrow.up", withConfiguration: configuration)
        case .summarize: return foldedPage()
        case .readerMode: return UIImage(systemName: "doc.plaintext", withConfiguration: configuration)
        }
    }

    /// Arc Search's Summarize glyph: a page folded in three, as a zigzag of leaning panels.
    /// Drawn 1 pt larger than the recording's 30 pt so it reads the same weight as the symbols.
    private static func foldedPage() -> UIImage {
        let size = CGSize(width: 31, height: 31)
        return UIGraphicsImageRenderer(size: size).image { context in
            context.cgContext.scaleBy(x: size.width / 30, y: size.height / 30)
            let path = UIBezierPath()
            for (index, top) in [CGFloat(4), 11.6, 19.2].enumerated() {
                let lean: CGFloat = index % 2 == 0 ? 3.5 : -3.5
                path.move(to: CGPoint(x: 5 + max(0, lean), y: top))
                path.addLine(to: CGPoint(x: 25 + min(0, lean) + max(0, lean), y: top))
                path.addLine(to: CGPoint(x: 25 + min(0, -lean) + max(0, -lean), y: top + 7.6))
                path.addLine(to: CGPoint(x: 5 + max(0, -lean), y: top + 7.6))
                path.close()
            }
            path.lineWidth = 2
            path.lineJoinStyle = .round
            UIColor.black.setStroke()
            path.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// One row of the menu: glyph and title, a chevron for Display Options, the stepper for Page Zoom.
final class PageMenuRow: UIControl {
    private let icon = UIImageView()
    private let title = UILabel()
    /// The title's font, for the menu's type readout.
    var titleFont: UIFont { title.font }
    private let separator = UIView()
    private let chevron = UIImageView()
    private let minus = UIButton(type: .system)
    private let plus = UIButton(type: .system)
    private let stepper = UIView()
    private let stepperLine = UIView()
    private let zoomValue = UIButton(type: .system)
    private let isZoom: Bool
    private let opens: Bool
    var onZoom: ((Bool) -> Void)?
    var onResetZoom: (() -> Void)?

    init(row: MobilePageMenu.Row, showsSeparator: Bool) {
        isZoom = row == .pageZoom
        opens = row == .displayOptions
        super.init(frame: .zero)
        let symbol: String
        switch row {
        case .displayOptions: symbol = "doc.richtext"
        case .translate: symbol = "globe.americas.fill"
        case .readerMode: symbol = "doc.plaintext"
        case .pageZoom: symbol = "textformat.size"
        case .requestDesktopSite: symbol = "laptopcomputer"
        case .siteSettings: symbol = "gearshape"
        }
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular))
        icon.tintColor = Palette.glyph
        icon.contentMode = .center
        addSubview(icon)
        title.text = row.label
        title.font = UIFont(MobilePageMenu.rowText)
        title.textColor = Palette.primaryText
        addSubview(title)
        separator.backgroundColor = Palette.dynamic(light: UIColor(white: 0, alpha: 0.10), dark: UIColor(white: 1, alpha: 0.12))
        separator.isHidden = !showsSeparator
        addSubview(separator)
        if opens {
            chevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
            chevron.tintColor = Palette.glyph
            chevron.contentMode = .center
            addSubview(chevron)
        }
        if isZoom {
            stepper.backgroundColor = Palette.barControlFill
            stepper.layer.cornerRadius = 9
            stepper.layer.cornerCurve = .continuous
            addSubview(stepper)
            stepperLine.backgroundColor = Palette.dynamic(light: UIColor(white: 0, alpha: 0.12), dark: UIColor(white: 1, alpha: 0.14))
            stepper.addSubview(stepperLine)
            for (button, symbol, up) in [(minus, "minus", false), (plus, "plus", true)] {
                button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)), for: .normal)
                button.tintColor = Palette.glyph
                button.accessibilityIdentifier = up ? "menu-zoom-in" : "menu-zoom-out"
                button.accessibilityLabel = up ? L10n.tr("Zoom in") : L10n.tr("Zoom out")
                button.addAction(UIAction { [weak self] _ in self?.onZoom?(up) }, for: .touchUpInside)
                button.addAction(UIAction { [weak button] _ in
                    if let button { PressHaptics.press(button) }
                }, for: .touchDown)
                stepper.addSubview(button)
            }
            zoomValue.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
            zoomValue.tintColor = Palette.secondaryText
            zoomValue.accessibilityIdentifier = "menu-zoom-value"
            zoomValue.addAction(UIAction { [weak self] _ in self?.onResetZoom?() }, for: .touchUpInside)
            zoomValue.addAction(UIAction { [weak zoomValue] _ in
                if let zoomValue { PressHaptics.press(zoomValue) }
            }, for: .touchDown)
            addSubview(zoomValue)
        }
        isAccessibilityElement = !isZoom
        accessibilityTraits = .button
        accessibilityLabel = row.label
        accessibilityIdentifier = "menu-row-\(row.rawValue)"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setTitle(_ text: String) {
        title.text = text
        accessibilityLabel = text
    }

    /// Display Options' chevron turns down while it is open.
    func setOpen(_ open: Bool) {
        UIView.animate(withDuration: 0.25) {
            self.chevron.transform = open ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        }
        accessibilityValue = open ? MobileSpaces.openState(true) : nil
    }

    func setZoomLabel(_ text: String?) {
        zoomValue.setTitle(text, for: .normal)
        zoomValue.isHidden = text == nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Glyph centred 30 pt in, title from 52.7 pt, chevron 26 pt from the right (recording).
        icon.frame = CGRect(x: 30 - 15, y: bounds.midY - 15, width: 30, height: 30)
        title.frame = CGRect(x: 52.7, y: 0, width: bounds.width - 52.7 - 40, height: bounds.height)
        separator.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 1 / UIScreen.main.scale)
        chevron.frame = CGRect(x: bounds.width - 26 - 10, y: bounds.midY - 10, width: 20, height: 20)
        guard isZoom else { return }
        // The stepper: 89 × 31 pt, its right edge 10 pt in, a hairline between − and +.
        stepper.frame = CGRect(x: bounds.width - 10 - 89, y: bounds.midY - 15.5, width: 89, height: 31)
        minus.frame = CGRect(x: 0, y: 0, width: 44.5, height: 31)
        plus.frame = CGRect(x: 44.5, y: 0, width: 44.5, height: 31)
        stepperLine.frame = CGRect(x: 44, y: 7, width: 1, height: 17)
        zoomValue.frame = CGRect(x: stepper.frame.minX - 62, y: 0, width: 56, height: bounds.height)
    }

    override var isHighlighted: Bool {
        didSet {
            PressHaptics.highlightChanged(for: self, from: oldValue, to: isHighlighted)
            backgroundColor = isHighlighted && !isZoom ? Palette.barControlFill : .clear
        }
    }
}

// MARK: - Type readout

extension PageMenuView {
    /// `-CraMenuTypeReadout YES`: a hidden `menu-type` element says the address's, a row's and a tile's type as
    /// drawn, and whether the tile's label is the grey (MobilePageMenu.typeReadout, #1744). UI tests can't read fonts.
    func installTypeReadout() {
        guard LaunchOptions.value("CraMenuTypeReadout") == "YES", let tile = tiles.first?.1 else { return }
        let look = tile.labelLook
        let grey = look.color.resolvedColor(with: traitCollection) == Palette.menuSecondaryInk.resolvedColor(with: traitCollection)
        let readout = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        readout.isAccessibilityElement = true
        readout.accessibilityIdentifier = "menu-type"
        readout.accessibilityLabel = "Menu type"
        readout.accessibilityValue = MobilePageMenu.typeReadout(host: hostLabel.font.menuTextStyle, row: siteRow.titleFont.menuTextStyle,
                                                                tile: look.font.menuTextStyle, tileGrey: grey)
        readout.isUserInteractionEnabled = false
        addSubview(readout)
    }
}

extension UIFont {
    /// The system font in a menu style's size and weight.
    convenience init(_ style: MobilePageMenu.TextStyle) {
        let weight: UIFont.Weight = switch style.weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }
        self.init(descriptor: UIFont.systemFont(ofSize: style.size, weight: weight).fontDescriptor, size: style.size)
    }

    /// This font's size and weight as a menu style (weights between the three named go to the nearest).
    var menuTextStyle: MobilePageMenu.TextStyle {
        let traits = fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? UIFont.Weight.regular.rawValue
        let named: [(MobilePageMenu.TextStyle.Weight, CGFloat)] = [(.regular, UIFont.Weight.regular.rawValue),
                                                                    (.medium, UIFont.Weight.medium.rawValue),
                                                                    (.semibold, UIFont.Weight.semibold.rawValue)]
        let nearest = named.min { abs($0.1 - w) < abs($1.1 - w) }!.0
        return MobilePageMenu.TextStyle(size: pointSize, weight: nearest)
    }
}
