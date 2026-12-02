import CraCore
import UIKit

/// The tab button's two cards on their way to the tab row or back (`MobileTabStackFlight`): a stand-in for each,
/// placed once a display frame from the spring, at the display's full rate. Out to the row, each rides in the row just
/// over its own card, under the cards to its right as there, and follows that card as the row moves under it (dragged
/// while they fly), so it lands where the card is rather than where it was when the row opened; back in, they go over
/// the bar and the growing tab. The button's own cards and the row's are hidden meanwhile; once they land, `landed`
/// shows them again and the stand-ins go.
final class TabStackFlight: NSObject {
    /// One card's way: its tab, its stand-in, where it starts and ends, how dim it is at each end, and how long it
    /// waits before it sets off (its card's place in the row's wave).
    struct Leg {
        let tab: UUID
        let card: TabFlightCard
        let from: MobileTabStackFlight.Pose
        let to: MobileTabStackFlight.Pose
        let dim: (from: CGFloat, to: CGFloat)
        var delay: TimeInterval = 0
        /// How blurred it is at each end: a private tab's card is in the button, and in the row unless it is the page
        /// the row opened from (`TabCardView.crossfades`); a page is not.
        var frost: (from: CGFloat, to: CGFloat) = (0, 0)
    }

    enum Way { case outOfButton, intoButton }

    /// Where the stand-ins go among the views: in the row, each just over its own card and under the cards to its
    /// right, as that card is; or over the bar and everything under it, the front card over the one behind, as in
    /// the button.
    enum Layering { case inRow(TabSwitcherView), overBar }

    /// For UI tests (`-CraSlowTabStackFlight YES`): flights play ten times slower, so a test can drag the row while
    /// the cards are still on their way.
    private static let slowdown: CFTimeInterval = UserDefaults.standard.bool(forKey: "CraSlowTabStackFlight") ? 10 : 1

    private let way: Way
    private let legs: [Leg]
    /// The row whose cards the legs end on, followed as it moves; none for a flight that ends on fixed poses.
    private weak var row: TabSwitcherView?
    private var landed: (() -> Void)?
    private var link: CADisplayLink?
    private var startedAt: CFTimeInterval?

    init(_ way: Way, legs: [Leg], following row: TabSwitcherView? = nil, landed: @escaping () -> Void) {
        self.way = way
        self.legs = legs
        self.row = row
        self.landed = landed
    }

    func start() {
        legs.forEach { place($0, 0) }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Lands the cards at once: also how a flight still going ends when the row opens or closes again.
    func finish() {
        link?.invalidate()
        link = nil
        legs.forEach { $0.card.removeFromSuperview() }
        landed?()
        landed = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let startedAt = startedAt ?? link.timestamp
        self.startedAt = startedAt
        let spring = way == .outOfButton ? MobileTabStackFlight.outSpring : MobileTabStackFlight.inSpring
        var done = true
        for leg in legs {
            let now = MobileTabStackFlight.progress(on: spring, after: (link.targetTimestamp - startedAt) / Self.slowdown - leg.delay)
            place(leg, now.progress)
            done = done && now.done
        }
        if done { finish() }
    }

    private func place(_ leg: Leg, _ progress: CGFloat) {
        let shown = min(1, max(0, progress))
        // Where its card in the row is now, when it ends there: the path is worked out afresh from the progress each
        // frame, so a card moving under it bends the path rather than leaving the stand-in behind.
        let end = row?.cardLook(for: leg.tab)
        let to = end?.pose ?? leg.to, dimTo = end?.dim ?? leg.dim.to
        let frostTo = way == .outOfButton ? (end?.frost ?? leg.frost.to) : leg.frost.to
        let pose = way == .outOfButton
            ? MobileTabStackFlight.outOfButton(progress: progress, from: leg.from, to: to)
            : MobileTabStackFlight.intoButton(progress: progress, from: leg.from, to: to)
        leg.card.place(pose, dim: leg.dim.from + (dimTo - leg.dim.from) * shown, rowShare: way == .outOfButton ? shown : 1 - shown,
                       frost: leg.frost.from + (frostTo - leg.frost.from) * shown)
    }
}

/// A tab's card in flight between the tab button and the row: its picture filled as the button fills it and sliding
/// to where the row has it (`MobileTabStackFlight.pictureFrame`), dimmed as the row dims cards further back, the row
/// card's favicon and title over its top-left and its shadow growing to the row card's as it gets there.
final class TabFlightCard: UIView {
    private let clip = UIView()
    private let picture = UIImageView()
    private let dimmer = UIView()
    private let icon = UIImageView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let look: TabCardLook

    /// A stand-in for the card `look`; with no picture, blank as the button's card is with none.
    init(look: TabCardLook) {
        self.look = look
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 2)
        clip.clipsToBounds = true
        clip.layer.cornerCurve = .continuous
        clip.backgroundColor = look.picture == nil ? TabStackButton.cardFill : TabCardView.fill
        addSubview(clip)
        picture.image = look.picture
        picture.contentMode = .scaleToFill
        clip.addSubview(picture)
        dimmer.backgroundColor = TabCardView.dimColour
        clip.addSubview(dimmer)
        guard let header = look.header else { return }
        icon.image = header.icon
        icon.backgroundColor = header.iconFill
        icon.tintColor = header.iconTint
        icon.contentMode = .scaleAspectFit
        icon.layer.cornerCurve = .continuous
        addSubview(icon)
        title.text = header.title
        title.font = header.titleFont
        title.textColor = header.titleColour
        title.lineBreakMode = .byTruncatingTail
        addSubview(title)
        guard let line = header.subtitle else { return }
        subtitle.text = line
        subtitle.font = header.subtitleFont
        subtitle.textColor = header.subtitleColour
        subtitle.lineBreakMode = .byTruncatingTail
        addSubview(subtitle)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// At `pose`, `dim` over it, `rowShare` of the way to looking like the row's card (0 the button's).
    func place(_ pose: MobileTabStackFlight.Pose, dim: CGFloat, rowShare: CGFloat, frost: CGFloat = 0) {
        setPose(pose)
        clip.frame = bounds
        // Blurred, its picture goes: a private card in the row or the button shows none.
        picture.alpha = 1 - frost
        if frost > 0 { clip.backgroundColor = .clear }
        clip.frostAmount = frost
        clip.layer.cornerRadius = pose.cornerRadius
        picture.frame = MobileTabStackFlight.pictureFrame(image: picture.image?.size ?? .zero, in: bounds, rowShare: rowShare)
        dimmer.frame = bounds
        dimmer.alpha = dim
        if let header = look.header {
            let scale = bounds.width / max(1, look.frame.width)
            icon.frame = MobileTabStackFlight.headerFrame(header.iconFrame, rowCard: look.frame, size: bounds.size)
            icon.layer.cornerRadius = 4 * scale
            icon.alpha = header.iconAlpha * rowShare
            // The title as the row sets it, scaled with the card as a whole, so it shrinks rather than truncating more;
            // a private tab's subtitle with it.
            func place(_ label: UILabel, as row: CGRect) {
                let at = MobileTabStackFlight.headerFrame(row, rowCard: look.frame, size: bounds.size)
                label.transform = .identity
                label.bounds = CGRect(origin: .zero, size: row.size)
                label.center = CGPoint(x: at.midX, y: at.midY)
                label.transform = CGAffineTransform(scaleX: scale, y: scale)
                label.alpha = header.titleAlpha * rowShare
            }
            place(title, as: header.titleFrame)
            if header.subtitle != nil { place(subtitle, as: header.subtitleFrame) }
        }
        layer.shadowOpacity = Float(0.12 + 0.06 * rowShare)
        layer.shadowRadius = 2 + 12 * rowShare
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: pose.cornerRadius).cgPath
    }
}

extension UIView {
    private static let frostTag = 0xF205

    /// How much a private tab's blur covers this view, 0 not at all: the blur is put over everything in it on first
    /// use, and follows its size. A private page shows only on screen, blurred everywhere else, crossfading on the way.
    var frostAmount: CGFloat {
        get { subviews.first { $0.tag == Self.frostTag }?.alpha ?? 0 }
        set {
            var frost = subviews.first { $0.tag == Self.frostTag }
            if frost == nil, newValue > 0 {
                let blur = UIVisualEffectView.frost()
                blur.tag = Self.frostTag
                blur.isUserInteractionEnabled = false
                blur.frame = bounds
                blur.alpha = 0
                blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(blur)
                frost = blur
            }
            guard let frost else { return }
            UIView.performWithoutAnimation {
                frost.frame = bounds
                bringSubviewToFront(frost)
            }
            frost.alpha = newValue
        }
    }

    /// Takes the blur off for good (`frostAmount`).
    func dropFrost() { subviews.filter { $0.tag == Self.frostTag }.forEach { $0.removeFromSuperview() } }
}

extension UIVisualEffectView {
    /// The blur a private tab's card is, wherever it shows but on screen.
    static func frost() -> UIVisualEffectView {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        blur.isUserInteractionEnabled = false
        return blur
    }
}

extension UILabel {
    /// "Incognito" in white, in the middle of a private tab's status band, over its page and on its card.
    static func incognitoBandWord() -> UILabel {
        let label = UILabel()
        label.text = MobileStatusBand.incognitoLabel
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        label.isHidden = true
        return label
    }
}

extension TabCardLook {
    /// Where the card is, level, as a pose to fly to or from.
    var pose: MobileTabStackFlight.Pose { MobileTabStackFlight.Pose(frame: frame, angle: 0, cornerRadius: cornerRadius) }
}

extension BrowserViewController {
    /// How blurred `tab`'s card is in the tab button: wholly, for a private tab.
    func frostInButton(_ tab: UUID) -> CGFloat {
        store.tabs.first { $0.id == tab }?.isIncognito == true ? 1 : 0
    }

    /// The tab button's cards as they are now, front first, and the tabs they preview.
    func tabButtonCards() -> [(tab: UUID, pose: MobileTabStackFlight.Pose)] {
        zip(store.buttonPreview, TabStackButton.Slot.allCases).map { tab, slot in (tab.id, bar.tabsButton.pose(slot, in: view)) }
    }

    /// The row's cards of the tabs the button previews, front first, as they are now.
    func previewCards(in switcher: TabSwitcherView) -> [(tab: UUID, slot: TabStackButton.Slot, look: TabCardLook)] {
        zip(store.buttonPreview, TabStackButton.Slot.allCases).compactMap { tab, slot in
            switcher.cardLook(for: tab.id).map { (tab.id, slot, $0) }
        }
    }

    /// The tab button's `cards` fly out to their tabs' places in `switcher`, as laid out now, each setting off with
    /// its card's place in the row's wave.
    func flyOutOfButton(_ cards: [(tab: UUID, pose: MobileTabStackFlight.Pose)], to switcher: TabSwitcherView) {
        let legs = cards.compactMap { card -> TabStackFlight.Leg? in
            guard let look = switcher.cardLook(for: card.tab) else { return nil }
            return TabStackFlight.Leg(tab: card.tab, card: TabFlightCard(look: look), from: card.pose,
                                      to: look.pose, dim: (0, look.dim), delay: switcher.waveDelay(for: card.tab),
                                      frost: (frostInButton(card.tab), look.frost))
        }
        guard !legs.isEmpty else { return }
        legs.forEach { switcher.setCard($0.tab, away: true) }
        var trace = ""
        fly(.outOfButton, legs, layering: .inRow(switcher)) { [weak self, weak switcher] in
            // Each where its card is now, to half a point: not left where the card was when the row opened.
            let onCards = legs.allSatisfy { leg in
                guard let card = switcher?.cardFrame(for: leg.tab) else { return false }
                let stand = leg.card.frame
                return max(abs(card.minX - stand.minX), abs(card.minY - stand.minY),
                           abs(card.maxX - stand.maxX), abs(card.maxY - stand.maxY)) < 0.5
            }
            legs.forEach { switcher?.setCard($0.tab, away: false) }
            self?.tabStackTraceView.accessibilityValue = trace + (onCards ? ", landed on their cards" : ", landed off their cards")
        }
        let inRow = legs.allSatisfy { switcher.standIn($0.card, liesOver: $0.tab) }
        trace = "\(legs.count) out of the button" + (inRow ? ", each under the cards to its right" : ", over the row")
        tabStackTraceView.accessibilityValue = trace
    }

    /// The row's `cards` fly into the tab button, where it is once laid out, over the growing tab.
    func flyIntoButton(_ cards: [(tab: UUID, slot: TabStackButton.Slot, look: TabCardLook)]) {
        guard !cards.isEmpty else { return }
        let legs = cards.map { card in
            TabStackFlight.Leg(tab: card.tab, card: TabFlightCard(look: card.look),
                               from: card.look.pose, to: bar.tabsButton.pose(card.slot, in: view), dim: (card.look.dim, 0),
                               frost: (card.look.frost, frostInButton(card.tab)))
        }
        cards.forEach { switcher?.setCard($0.tab, away: true) }
        fly(.intoButton, legs, layering: .overBar) {}
        tabStackTraceView.accessibilityValue = "\(legs.count) into the button"
    }

    /// The page `tab` left by a swipe to a tab on its right flies, as its card at `pose` showing `picture`, into the
    /// tab button's front card (`MobilePageSwipe.leavesIntoTabButton`), which the button's other card has made way for.
    func flyPageIntoButton(_ tab: UUID, from pose: MobileTabStackFlight.Pose, picture: UIImage?, landed: @escaping () -> Void) {
        let look = TabCardLook(frame: pose.frame, cornerRadius: pose.cornerRadius, picture: picture)
        let leg = TabStackFlight.Leg(tab: tab, card: TabFlightCard(look: look), from: pose,
                                     to: bar.tabsButton.pose(.front, in: view), dim: (0, 0), frost: (0, frostInButton(tab)))
        fly(.intoButton, [leg], layering: .overBar, hidingButton: false, landed: landed)
        tabStackTraceView.accessibilityValue = "page into the button"
    }

    /// The tab button, its new preview in it already, starts just under the screen's edge, to rise into its place as
    /// the bar comes back and fade in as it does.
    func raiseTabButton() {
        let button = bar.tabsButton
        let rise = MobileTabStackFlight.buttonRise(buttonCenterY: bar.convert(button.center, to: view).y,
                                                   buttonHeight: button.bounds.height, screenHeight: view.bounds.height)
        UIView.performWithoutAnimation { button.transform = CGAffineTransform(translationX: 0, y: rise) }
        tabStackTraceView.accessibilityValue = "button rises"
    }

    /// Flies `legs`, front card first, placed among the views by `layering`; the button's own cards are hidden until
    /// they land unless `hidingButton` is false.
    private func fly(_ way: TabStackFlight.Way, _ legs: [TabStackFlight.Leg], layering: TabStackFlight.Layering,
                     hidingButton: Bool = true, landed: @escaping () -> Void) {
        tabStackFlight?.finish()
        for leg in legs {
            switch layering {
            case let .inRow(switcher): switcher.insertStandIn(leg.card, over: leg.tab)
            // Each straight over the bar, so under the ones put there before it: the front card, first, ends on top.
            case .overBar: view.insertSubview(leg.card, aboveSubview: bar)
            }
        }
        if hidingButton { bar.tabsButton.cardsAway = true }
        var flight: TabStackFlight?
        let row: TabSwitcherView? = if case let .inRow(switcher) = layering { switcher } else { nil }
        flight = TabStackFlight(way, legs: legs, following: row) { [weak self] in
            landed()
            if hidingButton { self?.bar.tabsButton.cardsAway = false }
            if self?.tabStackFlight === flight { self?.tabStackFlight = nil }
        }
        tabStackFlight = flight
        flight?.start()
    }
}
