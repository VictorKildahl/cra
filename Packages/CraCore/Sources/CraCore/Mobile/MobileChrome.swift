import CoreGraphics
import Foundation

/// What the window's side safe areas mean, for each thing that reads them. iOS reports three kinds of
/// side band on an iPhone: the closed Duo's status column (upright, one side), the closed Duo's camera
/// turned to the side (on its side, one side), and the Dynamic Island in landscape (on its side, both
/// sides alike). Each rule keeps the one it is about and ignores the others:
///
/// - `applied`: the sheet and the dock keep clear of the closed Duo's status column.
/// - `pageScroll`: a page gets no sideways room from the column, which it runs under; landscape keeps the notch's.
/// - `MobileBottomBar.sideInsets`: the bar's buttons keep clear of the camera on its side, and of nothing else.
public enum MobileSideInsets {
    /// Only portrait-shaped windows with side insets use them: the closed Duo's status column, leaving ordinary iPhones unchanged.
    public static func applied(size: CGSize, safeLeft: CGFloat, safeRight: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard size.height > size.width, safeLeft > 0 || safeRight > 0 else { return (0, 0) }
        return (safeLeft, safeRight)
    }

    /// A page's side scroll insets. Its view spans the window, so a side inset is room to slide the
    /// page sideways: in a portrait-shaped window (the closed Duo's status column) there is none.
    /// Landscape keeps the notch's sides. A window with the Duo's column (`MobileSideRail.column`, the open Duo too)
    /// has none, whichever Duo Layout is picked: the rail lays the page out clear of the column (#1682), and with the
    /// bottom bar the column over the page's side would let a light swipe slide it over by its width (#1734).
    public static func pageScroll(size: CGSize, safeLeft: CGFloat, safeRight: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard MobileSideRail.column(size: size, safeLeft: safeLeft, safeRight: safeRight) == nil else { return (0, 0) }
        return size.width > size.height ? (safeLeft, safeRight) : (0, 0)
    }
}

/// The iPhone app's chrome, in points, measured from Arc Search on an iPhone 15 Pro
/// (393 × 852 pt, 2.2545 px per point in the 886 × 1920 recording; docs/ios.md says how).
public enum MobileSearchSheet {
    /// Sheet top to the search field.
    public static let topInset: CGFloat = 16
    public static let fieldHeight: CGFloat = 48
    /// The field's distance from each side of the sheet.
    public static let fieldSideInset: CGFloat = 16
    /// Field bottom to the first suggestion row.
    public static let rowsTopGap: CGFloat = 6
    public static let rowHeight: CGFloat = 56
    /// Arc Search shows four suggestions, and keeps room for them while the field is empty.
    public static let visibleRows = 4
    /// More suggestions wait below the four: scrolling brings them up into the field one by one
    /// (60fps.design's "Arc Search Scroll Morph" clip lists ten).
    public static let listedRows = 10
    /// Last row to the keyboard.
    public static let bottomInset: CGFloat = 8
    /// The sheet's top corners.
    public static let cornerRadius: CGFloat = 38
    /// The incognito toggle's glyph ends this far inside the field's right end (#654).
    public static let incognitoTrailingInset: CGFloat = 13.5
    /// The toggle's width with its word beside it: room for "Incognito" and the mask.
    public static let incognitoLabelledWidth: CGFloat = 130
    /// The gap between the incognito word and the mask.
    public static let incognitoLabelGap: CGFloat = 6.7
    /// The word's width beside the mask: its own, or what `incognitoLabelledWidth` leaves for a longer translation,
    /// which is drawn smaller instead of losing its first letters (#240).
    public static func incognitoWordWidth(_ natural: CGFloat, maskWidth: CGFloat) -> CGFloat {
        min(natural, incognitoLabelledWidth - maskWidth - incognitoLabelGap)
    }

    public static func openFieldFrame(width: CGFloat, sideInsets: (left: CGFloat, right: CGFloat)) -> CGRect {
        CGRect(x: sideInsets.left + fieldSideInset, y: topInset,
               width: width - sideInsets.left - sideInsets.right - 2 * fieldSideInset, height: fieldHeight)
    }

    /// The suggestion rows under the field, `top` down: across the sheet, less its side insets, so on the closed Duo
    /// they keep to the left of the status column as the field does (#1926; they ran under the clock and a live activity).
    public static func listFrame(width: CGFloat, top: CGFloat, rows: Int, sideInsets: (left: CGFloat, right: CGFloat)) -> CGRect {
        CGRect(x: sideInsets.left, y: top, width: max(0, width - sideInsets.left - sideInsets.right),
               height: CGFloat(rows) * rowHeight)
    }

    /// The sheet's height above the keyboard: 302 pt, whatever is typed.
    public static var height: CGFloat {
        topInset + fieldHeight + rowsTopGap + CGFloat(visibleRows) * rowHeight + bottomInset
    }

    /// Where the sheet's top edge sits in a screen `screenHeight` tall with the keyboard up.
    public static func top(screenHeight: CGFloat, keyboardHeight: CGFloat) -> CGFloat {
        screenHeight - keyboardHeight - height
    }

    /// The sheet with `rows` suggestion rows in view.
    public static func height(rows: Int) -> CGFloat {
        topInset + fieldHeight + rowsTopGap + CGFloat(rows) * rowHeight + bottomInset
    }

    /// How many suggestion rows fit between the keyboard and the top of the screen: four in
    /// portrait, fewer in landscape, where the keyboard leaves little room; the field always stays.
    public static func rowsInView(screenHeight: CGFloat, keyboardHeight: CGFloat, safeTop: CGFloat) -> Int {
        let room = screenHeight - keyboardHeight - safeTop - height(rows: 0)
        guard room > 0 else { return 0 }
        return min(visibleRows, Int(room / rowHeight))
    }

    /// The sheet's top edge with as many rows as fit.
    public static func top(screenHeight: CGFloat, keyboardHeight: CGFloat, safeTop: CGFloat) -> CGFloat {
        screenHeight - keyboardHeight - height(rows: rowsInView(screenHeight: screenHeight, keyboardHeight: keyboardHeight, safeTop: safeTop))
    }

    /// Where the sheet's top is while it opens. Pulled out of the pill and let go (#623), it stays
    /// where the finger left it, `heldAt`, until the keyboard's own animation takes it up, as in
    /// Arc Search (the reporter's 60 fps recording: straight up with the keyboard, settled in
    /// about 0.28 s). Laid out for no keyboard in the meantime, it sank towards the bar first.
    public static func openingTop(screenHeight: CGFloat, keyboardHeight: CGFloat, safeTop: CGFloat, heldAt: CGFloat?) -> CGFloat {
        heldAt ?? top(screenHeight: screenHeight, keyboardHeight: keyboardHeight, safeTop: safeTop)
    }

    /// Where a drawer pulled up out of the pill heads the moment it is let go, before the keyboard
    /// has said where it will be: its open place over `expectedKeyboard`, the keyboard last seen,
    /// so it carries on from the finger instead of waiting still for the keyboard. With no keyboard
    /// seen yet that place is only a guess, so it never sends the drawer down from where it was
    /// let go.
    public static func releasedTop(screenHeight: CGFloat, expectedKeyboard: CGFloat, keyboardSeen: Bool,
                                   safeTop: CGFloat, releasedAt: CGFloat) -> CGFloat {
        let open = top(screenHeight: screenHeight, keyboardHeight: expectedKeyboard, safeTop: safeTop)
        return keyboardSeen ? open : min(open, releasedAt)
    }

    /// The field's button at its right end (clear, incognito): 44 pt square, its centre 26.5 pt
    /// from the field's right end.
    public static func accessoryFrame(field: CGRect) -> CGRect {
        CGRect(x: field.maxX - 26.5 - 22, y: field.midY - 22, width: 44, height: 44)
    }

    /// The incognito toggle, whose glyph sits at its right edge: 13.5 pt from the field's right
    /// end whether it is off (the glyph alone) or on (the glyph with "Incognito" to its left,
    /// `labelledWidth` wide). Off, it used to end at the accessory's edge, 7.5 pt from the end,
    /// so the glyph sat hard against the field's rim (#654).
    public static func incognitoToggleFrame(field: CGRect, labelledWidth: CGFloat? = nil) -> CGRect {
        let accessory = accessoryFrame(field: field)
        let width = labelledWidth ?? accessory.width
        return CGRect(x: field.maxX - incognitoTrailingInset - width, y: accessory.minY, width: width, height: accessory.height)
    }

    /// A row's "Browse for Me" chip: a capsule 29.5 pt tall, as wide as its title with
    /// `browseChipPadding` either side (Arc Search's fixed 100.5 pt left about 6).
    public static let browseChipHeight: CGFloat = 29.5
    public static let browseChipPadding: CGFloat = 12
    public static func browseChipSize(titleWidth: CGFloat) -> CGSize {
        CGSize(width: (titleWidth + 2 * browseChipPadding).rounded(.up), height: browseChipHeight)
    }

    /// The buttons at the field's right end.
    public struct Accessories: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let mic = Accessories(rawValue: 1 << 0)
        public static let incognito = Accessories(rawValue: 1 << 1)
        public static let clear = Accessories(rawValue: 1 << 2)
        public static let all: [Accessories] = [.mic, .incognito, .clear]
        /// Each one in the set, on its own.
        public var elements: [Accessories] { Self.all.filter(contains) }
    }

    /// Which of them the field shows: the mic and the incognito toggle while it is empty, the
    /// clear button once something is typed; incognito has no mic.
    public static func accessories(hasText: Bool, incognito: Bool) -> Accessories {
        if hasText { return .clear }
        return incognito ? .incognito : [.mic, .incognito]
    }

    /// How the field's end goes from one set of buttons to the next.
    public enum AccessoryChange: Equatable, Sendable {
        /// The same buttons: whatever is moving carries on. Every keystroke after the first.
        case keep
        /// Straight to the new set, nothing moving: a first look, or a sheet out of sight.
        case snap
        /// Typed into or cleared: the old ones leave, then the new ones come in.
        case swap
        /// Incognito switched with the field empty: only the mic comes or goes.
        case mic
    }

    public static func accessoryChange(from previous: Accessories?, to shown: Accessories,
                                       canAnimate: Bool) -> AccessoryChange {
        guard let previous, canAnimate else { return .snap }
        if previous == shown { return .keep }
        return previous.contains(.clear) == shown.contains(.clear) ? .mic : .swap
    }

    /// How much of the field's right end the typed text keeps clear of: the accessory's, or in
    /// incognito the "Incognito" word's too (`wordWidth` wide, left of the `maskWidth` mask), as
    /// the word stays beside the clear button while there is text.
    /// `micShown`: the empty field's microphone and incognito mask stand at its right end, and the
    /// text area stops `micTextGap` short of the mic's glyph. Left to right, "Search..." and the
    /// caret start at the left and never reached them, but a right-to-left keyboard (Arabic,
    /// Hebrew, Persian) puts them at the right end, on the mic (#1243).
    public static func textTrailingReserve(incognitoWordWidth wordWidth: CGFloat?, maskWidth: CGFloat,
                                           micShown: Bool = false) -> CGFloat {
        let base = wordWidth.map { max(49, incognitoTrailingInset + maskWidth + incognitoLabelGap + $0 + 6) } ?? 49
        guard micShown else { return base }
        return max(base, 26.5 + 40 + micGlyphHalfWidth + micTextGap)
    }

    /// Half the mic glyph's width (14 pt symbol, about 16 pt wide), and the gap the empty field's
    /// text keeps from it.
    public static let micGlyphHalfWidth: CGFloat = 8
    public static let micTextGap: CGFloat = 10

    /// The microphone, 40 pt left of the accessory: left of the incognito mask while the field is
    /// empty.
    public static func micFrame(field: CGRect) -> CGRect {
        accessoryFrame(field: field).offsetBy(dx: -40, dy: 0)
    }

    /// How the open address field sits on what is behind it.
    public enum FieldStyle: Equatable, Sendable {
        /// The page menu's address editor: the sheet's own grey field.
        case standard
        /// The new tab drawer over a light page.
        case lightPage
        /// The new tab drawer over a dark page.
        case darkPage

        /// The new tab drawer's field follows the page under the bar; a sheet in place of the page
        /// menu keeps its own.
        public init(growsFromBar: Bool, pageIsLight: Bool) {
            self = !growsFromBar ? .standard : pageIsLight ? .lightPage : .darkPage
        }

        /// What the open field is drawn with.
        public enum Fill: Equatable, Sendable {
            /// The sheet's own grey field.
            case sheet
            /// The page menu's address capsule: the bar's control fill and rim.
            case capsule
            /// The drawer's material alone, frosted.
            case material
        }

        /// The new tab drawer's field looks like the page menu's address capsule over any page
        /// and over the tab switcher (asked for on 30 Nov 2026; before, a white lift over the
        /// drawer's material). Incognito's dark field is the material alone, the menu having no
        /// look for it; the page menu's address editor keeps the sheet's own field.
        public func fill(incognito: Bool) -> Fill {
            switch self {
            case .standard: .sheet
            case _ where incognito: .material
            case .lightPage, .darkPage: .capsule
            }
        }

        /// Whether the placeholder and the field's icons take the light page's pale ink, made for
        /// the frosted field over a light page; on the capsule they take the usual grey.
        public func lightInk(incognito: Bool) -> Bool {
            self == .lightPage && fill(incognito: incognito) == .material
        }
    }

    /// The chrome's moves under way (the sheet, the bar, the page behind). The sheet is put away into the pill only
    /// once the last of them has ended. Closing, the keyboard sends two notices and each starts a move; the second
    /// moves nothing, so it ended at once and put the sheet away on the close's first frame, leaving the keyboard to
    /// go down on its own. Arc Search's field rides down on the keyboard into the + pill.
    public struct Settling: Equatable, Sendable {
        public private(set) var running = 0

        public init() {}

        public mutating func began() { running += 1 }

        /// One has ended: whether it was the last.
        public mutating func ended() -> Bool {
            running = max(0, running - 1)
            return running == 0
        }
    }
}

/// The bar at the bottom of a page: tabs, the pill that opens search, and the menu.
public enum MobileBottomBar {
    /// The bar above the home indicator's safe area.
    public static let height: CGFloat = 42
    /// The controls' centre below the bar's top edge. They sit low: with a 34 pt safe area the
    /// centre is 44.5 pt above the screen's bottom edge.
    public static let controlsCenterY: CGFloat = 31.5
    public static let pillSize = CGSize(width: 76, height: 39)
    /// The round buttons either side of the pill.
    public static let sideButtonDiameter: CGFloat = 35
    /// A side button's centre from its edge of the screen.
    public static let sideButtonCenterInset: CGFloat = 41
    /// The bar's material, one of UIKit's: the colour comes from the material itself rather than
    /// from tints laid over one. Incognito has none dark enough, so it lays near-black over it.
    public enum Material: Equatable, Sendable {
        /// Over a dark page: the thinnest, so the page's colour shows through.
        case page
        /// Over a light page: a thick light one, so a white page gives a nearly white bar.
        case lightPage
        /// The new tab drawer: thin, so the backdrop shows blurred through it.
        case drawer
        /// The new tab drawer in dark mode: the thinnest, a neutral grey haze over it giving its
        /// colour (`MobileNewTabDrawer.haze`), so about 40% of the backdrop shows through it.
        case darkDrawer
    }

    /// Matched in dark mode to jefvel's screenshots of the drawer over a light page and a dark one
    /// (30 Nov 2026), where the thin material and its purple haze let too little through.
    public static func material(drawerShowing: Bool, pageIsLight: Bool, incognito: Bool, darkMode: Bool) -> Material {
        if drawerShowing { return darkMode && !incognito ? .darkDrawer : .drawer }
        return pageIsLight && !incognito ? .lightPage : .page
    }

    /// The crossfade as a tab's light or dark page changes the bar's material.
    public static let materialFade: TimeInterval = 0.2

    /// Whether the page under the bar is light, from the status bar's ink: dark text means a light
    /// page. With no band showing, the app's own appearance decides, as `.default` text does.
    public static func pageIsLight(statusBarFill: String?, darkMode: Bool) -> Bool {
        statusBarFill.map { !MobileStatusBand.lightContent(fill: $0) } ?? !darkMode
    }

    /// Whether the bar's plus and menu button take the light bar's dark grey ink, rim and glass.
    /// The bar is light over a light page and dark over a dark one, whatever the app's appearance
    /// (jefvel's screenshots in light mode, 30 Nov 2026; before, a light app made it light over a
    /// dark page too); incognito's black bar and the floating buttons over the home or the tab row
    /// are never light. `overDrawer`: the control sits on the new tab drawer's colour, which
    /// follows the app's appearance instead.
    public static func lightChrome(darkMode: Bool, pageIsLight: Bool, incognito: Bool,
                                   floats: Bool, overDrawer: Bool) -> Bool {
        if incognito || floats { return false }
        if overDrawer { return !darkMode }
        return pageIsLight
    }

    /// Incognito's black bar and drawer take the dark appearance. Over the tab row with no
    /// drawer out, the floating buttons take the app's own appearance.
    public static func darkAppearance(incognito: Bool, floats: Bool, drawerShowing: Bool) -> Bool {
        incognito && (!floats || drawerShowing)
    }

    public struct Frames: Equatable {
        public var bar: CGRect
        public var tabs: CGRect
        public var pill: CGRect
        public var menu: CGRect
    }

    /// How far the bar's side buttons keep in from each edge: on its side, the closed iPhone Duo's
    /// camera column. Turned clockwise, its camera sits in the bottom-right corner, right over the
    /// page-menu button, and iOS reports it as a band down that one side. An iPhone on its side
    /// reports the same band on both sides for its Dynamic Island, which stands at mid-height,
    /// clear of the bar, so its buttons keep their places. Upright, none: the column is above the bar.
    /// Open, the Duo's inner screen is wider than tall as well, with its status column down the right at the top:
    /// it is a wide screen (`MobileScreenClass`), whose buttons keep to the 540 pt band in the middle.
    public static func sideInsets(size: CGSize, safeLeft: CGFloat, safeRight: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard size.width > size.height, size.height < MobileScreenClass.wideShortSide, safeLeft != safeRight else {
            return (0, 0)
        }
        return (safeLeft, safeRight)
    }

    /// The room the bar needs under it: the pill ends 8 pt above the screen's edge.
    public static let leastSafeBottom: CGFloat = 17

    /// What to add to the screen's own bottom safe area. An iPhone or iPad with a Home button has none, and the
    /// controls, which sit low over a home indicator's strip, ran 9 pt off the screen there (#2706). Screens with a strip get nothing.
    public static func addedSafeBottom(own: CGFloat) -> CGFloat { max(0, leastSafeBottom - own) }

    /// The bar and its three controls in a view of `size` whose bottom safe area is `safeBottom`,
    /// the controls kept `sides` in from its edges (`sideInsets`).
    /// `band`: how far across the side buttons may sit, centred (MobileScreenClass.barBand: 540 pt on the open Duo, #866).
    public static func frames(in size: CGSize, safeBottom: CGFloat, band: CGFloat = .infinity,
                              sides: (left: CGFloat, right: CGFloat) = (0, 0)) -> Frames {
        let barHeight = height + safeBottom
        let bar = CGRect(x: 0, y: size.height - barHeight, width: size.width, height: barHeight)
        let room = size.width - sides.left - sides.right
        let across = min(room, band), left = sides.left + (room - across) / 2
        let centerY = bar.minY + controlsCenterY
        func circle(_ centerX: CGFloat) -> CGRect {
            CGRect(x: centerX - sideButtonDiameter / 2, y: centerY - sideButtonDiameter / 2,
                   width: sideButtonDiameter, height: sideButtonDiameter)
        }
        let pill = CGRect(x: sides.left + (room - pillSize.width) / 2, y: centerY - pillSize.height / 2,
                          width: pillSize.width, height: pillSize.height)
        return Frames(bar: bar, tabs: circle(left + sideButtonCenterInset), pill: pill,
                      menu: circle(left + across - sideButtonCenterInset))
    }

    /// The bar's top edge with the bar `progress` of the way down its travel: at its open place,
    /// a bar above the safe area, at 0, and on the safe area's own line at 1, where only the
    /// strip along the home indicator is left on screen. Dragged, this is the page's bottom edge.
    /// With the display's `scale` it keeps to the pixel grid, so a step too small to show moves
    /// neither the bar nor the page's viewport under it.
    public static func top(in size: CGSize, safeBottom: CGFloat, progress: CGFloat, scale: CGFloat = 0) -> CGFloat {
        let open = frames(in: size, safeBottom: safeBottom).bar.minY
        let top = open + min(1, max(0, progress)) * height
        return scale > 0 ? (top * scale).rounded() / scale : top
    }

    /// How much of a page that runs on to the screen's bottom edge the bar covers with the bar
    /// `progress` of the way down: from the bar's top to that edge, its whole height and the home
    /// indicator's strip open, that strip alone closed. The page is laid out clear of it frame by
    /// frame, so its visible bottom, and a sticky or fixed `bottom: 0` on it, is always the bar's
    /// top, while the page itself shows under the bar's material down to the screen's edge.
    public static func covered(in size: CGSize, safeBottom: CGFloat, progress: CGFloat, scale: CGFloat = 0) -> CGFloat {
        max(0, size.height - top(in: size, safeBottom: safeBottom, progress: progress, scale: scale))
    }

    /// Where a drag up brings back the previous tab rather than opening the tab row (#537): the
    /// tab button and the bar round it, from the screen's edge to halfway to the pill, the bar's
    /// whole height. The button's own 47 pt circle let a thumb that came down beside it open
    /// the tab row instead.
    public static func previousTabZone(in size: CGSize, safeBottom: CGFloat,
                                       sides: (left: CGFloat, right: CGFloat) = (0, 0)) -> CGRect {
        let frames = frames(in: size, safeBottom: safeBottom, sides: sides)
        return CGRect(x: 0, y: frames.bar.minY, width: (frames.tabs.maxX + frames.pill.minX) / 2, height: frames.bar.height)
    }

    /// Where a drag up pulls the new tab drawer out of the bar (#623): all of the bar right of the
    /// tab button's zone (`previousTabZone`), the pill, the menu button and the bar between them,
    /// its whole height (since 30 Nov 2026; before, the pill alone, as in Arc Search, the rest of
    /// the bar dragging the tab row up).
    public static func searchPullZone(in size: CGSize, safeBottom: CGFloat,
                                      sides: (left: CGFloat, right: CGFloat) = (0, 0)) -> CGRect {
        let frames = frames(in: size, safeBottom: safeBottom, sides: sides)
        let left = previousTabZone(in: size, safeBottom: safeBottom, sides: sides).maxX
        return CGRect(x: left, y: frames.bar.minY, width: size.width - left, height: frames.bar.height)
    }

    /// Where a tap brings the bar back after scrolling put it away: the home indicator's strip
    /// along the bottom edge, which pages leave empty. A swipe up from there is the system's
    /// and can open the app switcher, so a tap is the sure way back (#509). A screen with a Home button
    /// has the strip Cra adds there (`addedSafeBottom`, #2706).
    public static func revealStrip(in size: CGSize, safeBottom: CGFloat) -> CGRect {
        CGRect(x: 0, y: size.height - safeBottom, width: size.width, height: safeBottom)
    }
}

/// The bottom bar's place between open and closed while a page is dragged. The bar moves with
/// the finger that scrolls the page, exactly as far as the finger, so the page's own offset never
/// moves it: a bounce at either end and the deceleration after the finger lifts move nothing.
/// Scrolling down hides it from the first point; scrolling up, or turning either way mid-drag,
/// first crosses a dead zone (`deadZone`), so a wobble of the finger leaves the bar alone. Let go,
/// the way the bar was last going picks the end.
/// Site Settings ▸ Collapse Bottom Bar decides per site whether the bar may move at all: with it
/// off the bar stays, however far the page scrolls. A page with nothing to scroll keeps its bar
/// too: hiding the bar would reveal nothing the page could scroll to.
public struct MobileBarCollapse: Equatable {
    /// The bar's travel from open to closed: its own height above the safe area. The finger
    /// travels as far to take it the whole way, so the bar moves exactly as far as the finger
    /// and the page above it, both ways.
    public static let travel = MobileBottomBar.height

    /// The least a page must run past its screen before hiding the bar is worth it: a page with
    /// only a little to scroll keeps its bar.
    public static let minimumScrollable: CGFloat = 100

    /// Whether a page `contentHeight` tall has more to scroll than the `pageHeight` its screen
    /// allows, by more than `minimumScrollable`. A page that fits, or has only a little to
    /// scroll, has nothing behind the bar worth hiding, so the bar stays.
    public static func scrolls(contentHeight: CGFloat, pageHeight: CGFloat) -> Bool {
        contentHeight > pageHeight + minimumScrollable
    }

    /// 0 with the bar open, 1 with it closed away; between the two while the finger drags it.
    public private(set) var progress: CGFloat = 0
    /// The direction the bar last moved in: true when it was closing. That is the end a release
    /// picks.
    private var lastTravelledClosed = false

    /// How far the finger goes before the bar starts back the way it came, or starts opening on
    /// a new touch, so a wobble or the start of a scroll up leaves the bar where it is.
    public static let deadZone: CGFloat = 32
    /// This bar's dead zone (`MobileBarCollapse.deadZone` unless set).
    public let deadZone: CGFloat
    /// The way the bar is going under this touch (true: closing), or nil before it has gone
    /// either way.
    private var direction: Bool?
    /// How far the finger has gone against `direction` (or, before it has one, towards opening)
    /// inside the dead zone.
    private var turn: CGFloat = 0
    /// Whether the touch now on the page has moved the bar at all.
    public private(set) var movedThisTouch = false

    /// How fast the finger must be going as it lets go, in points a second, for the flick to
    /// pick the bar's end by itself: a quick flick that never left the dead zone still sends the
    /// page scrolling, and the bar goes the same way.
    public static let flickSpeed: CGFloat = 300
    /// This bar's flick speed (`MobileBarCollapse.flickSpeed` unless set).
    public let flickSpeed: CGFloat

    public init(deadZone: CGFloat = MobileBarCollapse.deadZone, flickSpeed: CGFloat = MobileBarCollapse.flickSpeed) {
        self.deadZone = deadZone
        self.flickSpeed = flickSpeed
    }

    /// The bar is all there.
    public var isOpen: Bool { progress <= 0 }
    /// The bar is away, with only its strip along the safe area showing.
    public var isClosed: Bool { progress >= 1 }

    /// The least and the most the bar ever covers (`MobileBottomBar.covered`), given to WebKit up front (its minimum and
    /// maximum viewport insets): the page's `lvh` and `svh` hold still across the bar's travel,
    /// and only its visible viewport follows the bar.
    public static func viewportInsets(safeBottom: CGFloat) -> (least: CGFloat, most: CGFloat) {
        (safeBottom, travel + safeBottom)
    }

    /// A finger came down on the page: its drag starts afresh, so closing moves the bar at once
    /// and opening waits the dead zone, whichever way the last touch went.
    public mutating func touchBegan() {
        direction = nil
        turn = 0
        movedThisTouch = false
    }

    /// The finger moved `drag` points, positive with the page moving down: closing the bar. The
    /// bar moves with the finger point for point, going the whole way over `travel` points of
    /// drag. Closing starts at once on a new touch; opening, and a turn either way mid-drag,
    /// waits until the finger has gone `deadZone` points that way, and only the travel beyond it
    /// moves the bar. `collapses` is the site's Collapse Bottom Bar switch; `scrolls` says the
    /// page has more to scroll than its screen shows, so a page that fits keeps its bar. Says
    /// whether the bar moved.
    @discardableResult
    public mutating func dragged(by drag: CGFloat, collapses: Bool, scrolls: Bool) -> Bool {
        // A site with the switch off never moves its bar; nor does a page with nothing to scroll.
        guard collapses, scrolls else {
            let moved = reveal()
            if moved { movedThisTouch = true }
            return moved
        }
        guard drag != 0 else { return false }
        let closing = drag > 0
        var moved = drag
        if direction == closing {
            // On the way it was going: a turn that didn't cross the dead zone is forgotten.
            turn = 0
        } else if direction == nil, closing {
            // Scrolling down hides the bar from the first point.
            direction = true
            turn = 0
        } else {
            // Opening on a new touch, or a turn: the dead zone first, then what lies beyond it.
            turn += drag
            guard abs(turn) > deadZone else { return false }
            moved = turn - (closing ? deadZone : -deadZone)
            direction = closing
            turn = 0
        }
        lastTravelledClosed = closing
        let place = min(1, max(0, progress + moved / Self.travel))
        guard place != progress else { return false }
        progress = place
        movedThisTouch = true
        return true
    }

    /// The finger let go after taking the bar somewhere: the direction it travelled in picks the
    /// end. Says which end it wants (true: closed), or nil when the bar is already there. The
    /// caller animates the bar, and the page's bottom edge with it, all the way to that end.
    public func released() -> Bool? {
        let closed = lastTravelledClosed
        guard progress != (closed ? 1 : 0) else { return nil }
        return closed
    }

    /// The finger let go at `velocity` points a second, positive with the page moving down. Quick
    /// enough (`flickSpeed`), the flick picks the end it points at, dead zone or not, and wins
    /// over the way the bar was going. Says which end (true: closed), or nil for a slow release,
    /// a bar already at that end, or one that stays: `collapses` and `scrolls` as for `dragged`.
    public func flicked(velocity: CGFloat, collapses: Bool, scrolls: Bool) -> Bool? {
        guard collapses, scrolls, abs(velocity) >= flickSpeed else { return nil }
        let closed = velocity > 0
        guard progress != (closed ? 1 : 0) else { return nil }
        return closed
    }

    /// The end the bar was last going towards (true: closed): where it settles when nothing
    /// else picks one, such as a touch the system takes away mid-drag.
    public var heading: Bool { lastTravelledClosed }

    /// The finger let go at `velocity` points a second (positive closing), `following` saying
    /// whether the bar was riding this touch. Says the end to walk the bar to, or nil to leave it
    /// (and any settle already playing) alone: a quick flick picks its own end; a touch that
    /// moved the bar settles the way it was going; one that rode the bar without moving it
    /// settles by its heading rather than leave it between its ends.
    public func ended(velocity: CGFloat, collapses: Bool, scrolls: Bool, following: Bool) -> Bool? {
        if let end = flicked(velocity: velocity, collapses: collapses, scrolls: scrolls) { return end }
        if movedThisTouch, let end = released() { return end }
        return following ? heading : nil
    }

    /// The bar's place while a snap plays: the caller drives it frame by frame.
    public mutating func setProgress(_ place: CGFloat) {
        progress = min(1, max(0, place))
    }

    /// A snap arrived: the bar sits at the end, and a release from there would pick it.
    public mutating func settle(atClosed closed: Bool) {
        progress = closed ? 1 : 0
        lastTravelledClosed = closed
    }

    /// The bar comes back at once: another tab, the tab row, the search sheet. Says whether it
    /// moved.
    @discardableResult
    public mutating func reveal() -> Bool {
        lastTravelledClosed = false
        touchBegan()
        guard progress != 0 else { return false }
        progress = 0
        return true
    }

    /// The page went to another address, on a site whose Collapse Bottom Bar is `collapses`.
    /// Says whether the bar comes back: with the switch off a bar that was away comes back; on a
    /// site that collapses it stays as it was.
    public func pageChanged(collapses: Bool) -> Bool {
        !collapses && !isOpen
    }

    /// The page's content settled: `scrolls` says it has more to scroll than its screen shows.
    /// A page that fits has nothing behind the bar to hide, so a bar that was away comes back.
    /// Says whether it comes back; the caller animates it.
    public func contentChanged(scrolls: Bool) -> Bool {
        !scrolls && !isOpen
    }

    /// Whether the page's view runs on under the bar (iOS 26) or ends at the bar's top. Under the
    /// bar, WebKit keeps the bar out of the page's containing block, `innerHeight`, `svh` and a
    /// fixed `bottom: 0`, but `100vh` and `100lvh` are the view's own height, so an app sized to
    /// the screen with them has its bottom under the bar, as Excel for the web's sheet tabs had. A
    /// page the bar never leaves gains nothing by running under it, so it ends at the bar's top,
    /// as every page did before iOS 26:
    /// a site whose Collapse Bottom Bar is off (`collapses`), and a page that has `loaded` with
    /// nothing to scroll (`scrolls`). A page still loading hasn't shown its height yet, and a
    /// bar that isn't all there keeps the page under it, so the view only shortens under an open
    /// bar, where the bar hides the change.
    public func pageRunsUnder(collapses: Bool, scrolls: Bool, loaded: Bool) -> Bool {
        guard isOpen else { return true }
        guard collapses else { return false }
        return !loaded || scrolls
    }
}
