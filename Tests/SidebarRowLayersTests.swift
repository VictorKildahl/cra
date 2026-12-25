import AppKit
import SwiftUI

private var passed = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    guard condition() else {
        fputs("FAIL line \(line): \(message)\n", stderr)
        exit(1)
    }
    passed += 1
}

// MARK: - Minimal stubs for compiling SidebarRowView and SidebarJumpPill in isolation

final class ArcTooltipAnchorView: NSView {
    var text = ""
    override init(frame: NSRect) { super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
}

protocol ArcTooltipTarget: AnyObject {}

final class FieldEditorTint {
    func apply(to field: NSTextField, selection: [NSAttributedString.Key: Any], caret: NSColor) {}
    func restore() {}
}

enum CraLog {
    static func note(_ message: String) {}
}

struct SpacePalette {
    var isDark: Bool
    var textPrimary = Color.primary
    var textSecondary = Color.secondary
    var textTertiary = Color.secondary
    var hoverFill = Color.clear
    var selectedFill = Color.white.opacity(0.74)
    var separator = Color.gray
    var pillFill = Color.clear
    var pillHoverFill = Color.clear
    var countBadgeFill = Color.clear
    func grounds(along stretch: ClosedRange<Double>) -> [RGB] { [] }
}

enum CraMetrics {
    static let rowCorner: CGFloat = 10
    static let roundness: CornerRoundness = .arc
}

enum SidebarListMetrics {
    static let gapSlide: TimeInterval = 0.125
    static let gapTiming = CAMediaTimingFunction(name: .easeOut)
}

enum PageFirstClickPatch {
    static func bringsCraForward(_ event: NSEvent?) -> Bool { false }
    static func broughtCraForward(_ event: NSEvent?) -> Bool { false }
}

enum TestGesture {
    static func posted(_ event: NSEvent) -> Bool { false }
}

final class FocusRingLayer: CALayer {
    init(ink: NSColor, radius: CGFloat) { super.init() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    func setInk(_ ink: NSColor) {}
}

final class SidebarControlGlass {
    var background: NSView?
    func show(in view: NSView, opacity: CGFloat, dark: Bool, cornerRadius: CGFloat) {}
    func fit(to rect: CGRect) {}
    func remove() {}
}

final class SidebarLabel: NSTextField {}

@MainActor
final class CombineDropPreview: NSView {
    private(set) var leading: Bool
    func move(toLeading leading: Bool) { self.leading = leading }
    init(leading: Bool, target: Any, palette: SpacePalette, favicons: Any) {
        self.leading = leading
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
final class FavoritePreviewCard {
    static let shared = FavoritePreviewCard()
    func cancel(_ view: NSView) {}
}

@MainActor
final class TabHoverCardController {
    static let shared = TabHoverCardController()
    func cancel(_ view: NSView) {}
}

final class FloatingSidebarPanel: NSPanel {
    var craWasActiveAtPress = false
}

extension NSView {
    var floatingSidebarPanel: FloatingSidebarPanel? { window as? FloatingSidebarPanel }
}

@MainActor
final class SpaceListView {
    enum RowKey: Hashable { case item(UUID) }
    struct Settings { var switchTabsFromBehind = false }
    struct Store {
        var settings = Settings()
        func item(_ id: UUID) -> Any? { id }
    }
    var store = Store()
    var preparesControlGlass = false
    var palette = SpacePalette(isDark: false)
    var favicons: Any = ()
    /// The room over the list and what a row asked to have drawn there (#2102).
    var glowRoom = 0.0
    var spill: Double?
    func placeGlowSpill(for row: SidebarRowView, fill: CGRect, corner: CGFloat, look: SelectedTabLook, strength: Double) { spill = strength }
    func hideGlowSpill(for row: SidebarRowView) { spill = nil }
    func debugGlowSpill(for row: SidebarRowView) -> Double? { spill.flatMap { $0 > 0 ? $0 : nil } }
    func takeSelectionGlass() -> SidebarControlGlass { SidebarControlGlass() }
    func returnSelectionGlass(_ glass: SidebarControlGlass) {}
    func depth(of key: RowKey) -> Int { 0 }
    func beginDrag(_ id: UUID, from row: SidebarRowView, event: NSEvent) {}
    static func paintCard(_ layer: CALayer, dark: Bool, color: GroupColor) {
        layer.borderWidth = 1
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class BoxableRowView: SidebarRowView {
    var level: Int?
    override func boxLevel() -> Int? { level }
}

// MARK: - Helpers

private func lightPalette() -> SpacePalette { SpacePalette(isDark: false) }

private func darkPalette() -> SpacePalette { SpacePalette(isDark: true) }

private func fillLayer(of row: SidebarRowView) -> CALayer {
    guard let fill = row.layer?.sublayers?.first else {
        fputs("FAIL: missing fillLayer\n", stderr)
        exit(1)
    }
    return fill
}

private func pathPointer(_ path: CGPath?) -> UnsafeMutableRawPointer? {
    path.map { Unmanaged.passUnretained($0).toOpaque() }
}

private func shadowLayer(in fill: CALayer) -> CALayer? {
    fill.sublayers?.first(where: { !($0 is CAGradientLayer) })
}

private func hairlineLayer(in fill: CALayer) -> CAGradientLayer? {
    fill.sublayers?.compactMap { $0 as? CAGradientLayer }.first
}

@MainActor
private func makeRowHost(colors: SidebarColors, rowY: CGFloat, rowWidth: CGFloat = 220, rowHeight: CGFloat = 41)
    -> (window: NSWindow, scroll: NSScrollView, document: FlippedView, row: SidebarRowView, list: SpaceListView) {
    let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 300, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 400))
    let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 240, height: 800))
    scroll.documentView = document
    window.contentView?.addSubview(scroll)

    let list = SpaceListView()
    let row = SidebarRowView(key: .item(UUID()), list: list, colors: colors)
    row.frame = NSRect(x: 10, y: rowY, width: rowWidth, height: rowHeight)
    document.addSubview(row)
    window.contentView?.layoutSubtreeIfNeeded()
    return (window, scroll, document, row, list)
}

// MARK: - Tests

@MainActor
private func testSplitPreviewUsesRowFill() {
    let host = makeRowHost(colors: SidebarColors(darkPalette(), glow: .full), rowY: 200)
    let row = host.row
    row.applyDecor(DropDecor(splitLeading: false), animated: false)
    let preview = row.subviews.compactMap { $0 as? CombineDropPreview }.first
    expect(preview?.frame == row.fillRect, "split preview keeps the tab's vertical margins")
    row.applyDecor(DropDecor(splitLeading: true), animated: false)
    expect(preview?.superview === row && preview?.leading == true, "crossing the middle moves the existing preview")
    row.applyDecor(DropDecor(), animated: false)
    expect(preview?.superview == nil, "leaving the target removes the preview")
}

/// The row a drag rests on takes the light and blinks it twice before it opens (SidebarSpring, #2320).
@MainActor
private func testRestingDragLightsAndBlinksTheRow() {
    let colors = SidebarColors(darkPalette(), glow: .full)
    let row = makeRowHost(colors: colors, rowY: 200).row
    let fill = fillLayer(of: row)
    row.applyDecor(DropDecor(springLit: true), animated: false)
    expect(fill.backgroundColor == colors.selectedFill.cgColor, "a row a drag rests on takes the light")
    row.blinkFill()
    let blink = fill.animation(forKey: "springBlink") as? CAKeyframeAnimation
    expect(blink?.values as? [Double] == [0, 1, 0, 1] && blink?.duration == SidebarSpring.blink, "the light goes off twice before the row opens")
    row.applyDecor(DropDecor(), animated: false)
    expect(fill.backgroundColor?.alpha == 0, "the light goes with the drag")
}

/// AppKit gives a drag to the deepest view under the pointer that is registered for it. An NSImageView is, for files, so
/// the "Move to Folder" badge's icon took a PDF from the list and the folder it rested on never opened (#2320).
@MainActor
private func testARowsIconsLeaveADraggedFileToTheList() {
    expect(!NSImageView().registeredDraggedTypes.isEmpty, "an NSImageView asks for dragged files by itself")
    let host = makeRowHost(colors: SidebarColors(darkPalette(), glow: .full), rowY: 200)
    host.row.applyDecor(DropDecor(badge: .init(symbol: "folder", label: "Move to Folder")), animated: false)
    func inside(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + inside($0) } }
    let views = inside(host.row)
    expect(views.contains { $0 is NSImageView }, "the badge has its icon")
    expect(views.allSatisfy(\.registeredDraggedTypes.isEmpty), "nothing in the row takes the drag from the list")
}

@MainActor
private func testUnselectedRowAttachesNoShadowOrHairlineLayers() {
    let colors = SidebarColors(darkPalette(), glow: .full)
    let host = makeRowHost(colors: colors, rowY: 200)
    let fill = fillLayer(of: host.row)

    expect((fill.sublayers ?? []).isEmpty, "unselected row should not attach shadow or hairline sublayers")
    expect(host.row.debugShadow == "none", "unselected debugShadow should be none")
    expect(host.row.debugShadowFalls == "none", "unselected debugShadowFalls should be none")
    expect(host.row.debugGlowFade == "top=none bottom=none", "unselected debugGlowFade should be none")
    expect(host.row.debugDrawnLook.contains("lifted=0"), "unselected debugDrawnLook should report lifted=0")

    host.row.setLifted(false)
    host.row.listScrolled()
    host.row.needsLayout = true
    host.row.layoutSubtreeIfNeeded()
    expect((fill.sublayers ?? []).isEmpty, "setLifted(false), listScrolled, and layout must not create sublayers")
}

@MainActor
private func testArcLiftCreatesOnlyShadowWithoutNestedMask() {
    let darkColors = SidebarColors(darkPalette(), glow: .off)
    let darkHost = makeRowHost(colors: darkColors, rowY: 200)
    darkHost.row.setLifted(true)
    expect((fillLayer(of: darkHost.row).sublayers ?? []).isEmpty, "Arc dark theme row should not create shadow layers")

    let lightColors = SidebarColors(lightPalette(), glow: .off)
    let host = makeRowHost(colors: lightColors, rowY: 200)
    let fill = fillLayer(of: host.row)
    host.row.setLifted(true)

    expect(fill.sublayers?.count == 1, "Arc light lift should attach only shadowLayer, got \(fill.sublayers?.count ?? 0)")
    expect(hairlineLayer(in: fill) == nil, "Arc lift should not create hairlineLayer")
    let shadow = shadowLayer(in: fill)
    let mask = shadow?.mask as? CAShapeLayer
    expect(shadow != nil && mask != nil, "Arc lift should create shadowLayer and CAShapeLayer shadowMask")
    expect(mask?.mask == nil, "Arc lift shadowMask must not attach a nested glowFade mask")
    expect(host.row.debugShadow == "opacity=0.20 radius=0.8 drop=1.0", "unexpected Arc shadow: \(host.row.debugShadow)")
    expect(host.row.debugShadowFalls == "inside=no below=yes", "unexpected Arc shadowFalls: \(host.row.debugShadowFalls)")
    expect(host.row.debugDrawnLook.contains("lifted=1"), "Arc lifted row should report lifted=1")

    host.row.setLifted(false)
    expect(shadow?.isHidden == true && shadow?.shadowOpacity == 0, "unselecting should hide shadowLayer and zero opacity")
    expect(mask?.mask == nil, "unselecting should keep shadowMask.mask detached")
    expect(host.row.debugShadow == "none", "unselected Arc debugShadow should be none")
    expect(host.row.debugShadowFalls == "none", "unselected Arc debugShadowFalls should be none")
}

@MainActor
private func testGlowFadeDetachedInMiddleAndAttachedAtEdges() {
    let colors = SidebarColors(darkPalette(), glow: .full)
    let host = makeRowHost(colors: colors, rowY: 200)
    let fill = fillLayer(of: host.row)

    host.row.setLifted(true)
    let shadow = shadowLayer(in: fill)
    let mask = shadow?.mask as? CAShapeLayer
    let hairline = hairlineLayer(in: fill)
    let hairlineMask = hairline?.mask as? CAShapeLayer

    expect(fill.sublayers?.count == 2, "selected glow row should attach hairlineLayer and shadowLayer")
    expect(shadow != nil && mask != nil && hairline != nil && hairlineMask != nil, "glow layers should exist")
    expect(mask?.mask == nil, "selected row away from list edges must detach shadowMask.mask")
    expect(host.row.debugShadow == "opacity=0.15 radius=15.0 drop=0.5", "unexpected glow shadow: \(host.row.debugShadow)")
    expect(host.row.debugShadowFalls == "inside=no below=yes", "unexpected glow shadowFalls: \(host.row.debugShadowFalls)")
    expect(host.row.debugGlowFade == "top=none bottom=none", "row in middle should have no glow fade: \(host.row.debugGlowFade)")

    let initialShadowPath = pathPointer(shadow?.shadowPath)
    let initialMaskPath = pathPointer(mask?.path)
    let initialHairlinePath = pathPointer(hairlineMask?.path)
    expect(initialShadowPath != nil && initialMaskPath != nil && initialHairlinePath != nil, "paths should be populated")

    // Scroll slightly while still away from both edges: no nested mask, no CGPath rebuilds.
    host.scroll.contentView.scroll(to: NSPoint(x: 0, y: 10))
    host.scroll.reflectScrolledClipView(host.scroll.contentView)
    host.row.listScrolled()
    expect(mask?.mask == nil, "scrolling inside safe middle region must keep shadowMask.mask nil")
    expect(pathPointer(shadow?.shadowPath) == initialShadowPath, "listScrolled must not rebuild shadowPath")
    expect(pathPointer(mask?.path) == initialMaskPath, "listScrolled must not rebuild shadowMask.path")
    expect(pathPointer(hairlineMask?.path) == initialHairlinePath, "listScrolled must not rebuild hairlineMask.path")

    // Scroll so the row sits right below the top clip edge (within glow reach 60.5 pt).
    host.scroll.contentView.scroll(to: NSPoint(x: 0, y: 190))
    host.scroll.reflectScrolledClipView(host.scroll.contentView)
    host.row.listScrolled()
    let fade = mask?.mask as? CAGradientLayer
    expect(fade != nil, "row near top edge must attach glowFade CAGradientLayer mask")
    expect(host.row.debugGlowFade.hasPrefix("top=-") && host.row.debugGlowFade.hasSuffix(" bottom=none"),
           "expected top fade near top edge, got \(host.row.debugGlowFade)")
    expect(pathPointer(shadow?.shadowPath) == initialShadowPath, "listScrolled at edge must not rebuild shadowPath")
    expect(pathPointer(mask?.path) == initialMaskPath, "listScrolled at edge must not rebuild shadowMask.path")
    expect(pathPointer(hairlineMask?.path) == initialHairlinePath, "listScrolled at edge must not rebuild hairlineMask.path")

    // With the space's name over the list the glow goes on behind it, and nothing fades (#2102).
    host.list.glowRoom = 43
    host.row.listScrolled()
    expect(mask?.mask == nil && host.list.spill == 1, "room over the list must take the glow on, not fade it")
    expect(host.row.debugGlowFade == "top=over 1.00 bottom=none", "expected the glow over the edge, got \(host.row.debugGlowFade)")
    host.list.glowRoom = 0
    host.row.listScrolled()
    expect(mask?.mask === fade && host.list.spill == 0, "with no room the glow must fade at the edge")

    // Repeated listScrolled at the same scroll position must short-circuit without mutating glowFade.
    let sentinel: [NSNumber] = [0.123]
    fade?.locations = sentinel
    host.row.listScrolled()
    expect(fade?.locations == sentinel, "listScrolled with unchanged spans and area must short-circuit")

    // Scroll back to the middle: glowFade detaches again.
    host.scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
    host.scroll.reflectScrolledClipView(host.scroll.contentView)
    host.row.listScrolled()
    expect(mask?.mask == nil, "returning to safe middle region must detach shadowMask.mask")
    expect(host.row.debugGlowFade == "top=none bottom=none", "middle glowFade should reset to none")

    // Move near the bottom edge of the 400 pt viewport (y=350, bottom=391 -> 9 pt from bottom edge).
    host.row.frame = NSRect(x: 10, y: 350, width: 220, height: 41)
    host.row.listScrolled()
    expect(mask?.mask is CAGradientLayer, "row near bottom edge must attach glowFade mask")
    expect(host.row.debugGlowFade.hasPrefix("top=none bottom="),
           "expected bottom fade near bottom edge, got \(host.row.debugGlowFade)")

    // Unselect: hides layers and detaches glowFade.
    host.row.setLifted(false)
    expect(shadow?.isHidden == true && shadow?.shadowOpacity == 0, "unselect must hide shadowLayer")
    expect(hairline?.isHidden == true, "unselect must hide hairlineLayer")
    expect(mask?.mask == nil, "unselect must detach glowFade")
    expect(host.row.debugGlowFade == "top=none bottom=none", "unselect must clear glowFadeSpans")
}

@MainActor
private func testPathCachingReusesPathsUntilGeometryChanges() {
    let colors = SidebarColors(darkPalette(), glow: .full)
    let host = makeRowHost(colors: colors, rowY: 200, rowWidth: 220)
    let fill = fillLayer(of: host.row)
    host.row.setLifted(true)

    let shadow = shadowLayer(in: fill)
    let mask = shadow?.mask as? CAShapeLayer
    let hairlineMask = hairlineLayer(in: fill)?.mask as? CAShapeLayer

    let pShadow = pathPointer(shadow?.shadowPath)
    let pMask = pathPointer(mask?.path)
    let pHairline = pathPointer(hairlineMask?.path)

    // Repeat layout and setLifted(true) at the same size: CGPaths must be reused.
    host.row.needsLayout = true
    host.row.layoutSubtreeIfNeeded()
    host.row.setLifted(true)
    expect(pathPointer(shadow?.shadowPath) == pShadow, "unchanged layout must reuse shadowPath")
    expect(pathPointer(mask?.path) == pMask, "unchanged layout must reuse shadowMask.path")
    expect(pathPointer(hairlineMask?.path) == pHairline, "unchanged layout must reuse hairlineMask.path")

    // Resize width: CGPaths must rebuild to match the new bounds.
    host.row.frame = NSRect(x: 10, y: 200, width: 260, height: 41)
    host.row.needsLayout = true
    host.row.layoutSubtreeIfNeeded()
    expect(pathPointer(shadow?.shadowPath) != pShadow, "resized row must rebuild shadowPath")
    expect(pathPointer(mask?.path) != pMask, "resized row must rebuild shadowMask.path")
    expect(pathPointer(hairlineMask?.path) != pHairline, "resized row must rebuild hairlineMask.path")
    expect(abs((shadow?.shadowPath?.boundingBox.width ?? 0) - 260) < 0.01, "rebuilt shadowPath should match new width")
}

@MainActor
private func testJumpPillSkipsArrowRebuildWhenEdgeUnchanged() {
    let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 300, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let pill = SidebarJumpPill(frame: NSRect(origin: .zero, size: SidebarJumpPill.size))
    window.contentView?.addSubview(pill)

    guard let disc = pill.layer?.sublayers?.first, let arrow = disc.sublayers?.first else {
        fputs("FAIL: missing disc/arrow sublayers on SidebarJumpPill\n", stderr)
        exit(1)
    }

    pill.show(edge: .top, title: "First Tab", animated: false)
    expect(pill.edge == .top && !pill.isHidden, "pill should show at top edge")
    expect(pill.tip == "First Tab", "pill tip should match title")
    expect(arrow.contents != nil, "first show must render arrow contents")

    // Put a sentinel object on arrow.contents: scrolling while edge stays .top must not call setArrow.
    let sentinel = NSObject()
    arrow.contents = sentinel
    pill.show(edge: .top, title: "Renamed Tab", animated: true)
    expect(pill.tip == "Renamed Tab", "tip should still update when edge is unchanged")
    expect((arrow.contents as AnyObject?) === sentinel, "show with unchanged edge must skip setArrow")

    // Changing edge from .top to .bottom must rebuild the arrow.
    pill.show(edge: .bottom, title: "Renamed Tab", animated: false)
    expect(pill.edge == .bottom, "pill edge should switch to bottom")
    expect((arrow.contents as AnyObject?) !== sentinel && arrow.contents != nil, "changing edge must update arrow contents")

    // Clicking hides the pill and clears edge; showing again must rebuild the arrow.
    pill.click()
    expect(pill.edge == nil && pill.isHidden, "click must hide pill and clear edge")
    arrow.contents = sentinel
    pill.show(edge: .bottom, title: "Back Again", animated: false)
    expect(pill.edge == .bottom && !pill.isHidden, "showing after click must display pill")
    expect((arrow.contents as AnyObject?) !== sentinel && arrow.contents != nil, "showing after hide must rebuild arrow")
}

@MainActor
private func testModeTransitionsAndBoxedCardClearShadow() {
    let host = makeRowHost(colors: SidebarColors(lightPalette(), glow: .off), rowY: 200)
    let fill = fillLayer(of: host.row)
    host.row.setLifted(true)
    expect(host.row.debugShadow == "opacity=0.20 radius=0.8 drop=1.0", "initial Arc lift shadow")
    expect(hairlineLayer(in: fill) == nil, "no hairline in Arc mode")

    // Switch to Selected tab glow Full on light theme.
    host.row.setColors(SidebarColors(lightPalette(), glow: .full))
    host.row.setLifted(true)
    let hairline = hairlineLayer(in: fill)
    expect(hairline != nil && hairline?.isHidden == false, "switching to glow Full must create and show hairline")
    expect(host.row.debugShadow == "opacity=0.12 radius=12.5 drop=0.5", "glow Full light shadow: \(host.row.debugShadow)")
    expect(host.row.debugShadowFalls == "inside=no below=yes", "glow Full light shadowFalls")

    // Switch to Soft (reach shrinks -> mask path rebuilds, hairline path reused).
    let shadow = shadowLayer(in: fill)
    let mask = shadow?.mask as? CAShapeLayer
    let hairlineMask = hairline?.mask as? CAShapeLayer
    let maskBeforeSoft = pathPointer(mask?.path)
    let hairlineBeforeSoft = pathPointer(hairlineMask?.path)
    host.row.setColors(SidebarColors(lightPalette(), glow: .soft))
    host.row.setLifted(true)
    expect(host.row.debugShadow == "opacity=0.05 radius=7.5 drop=0.5", "glow Soft light shadow: \(host.row.debugShadow)")
    expect(pathPointer(mask?.path) != maskBeforeSoft, "reach change must rebuild shadowMask.path")
    expect(pathPointer(hairlineMask?.path) == hairlineBeforeSoft, "reach change must reuse hairlineMask.path")

    // Switch back to Off on light theme -> hides hairline, restores Arc shadow.
    host.row.setColors(SidebarColors(lightPalette(), glow: .off))
    host.row.setLifted(true)
    expect(hairline?.isHidden == true, "returning to Arc mode must hide hairline")
    expect(host.row.debugShadow == "opacity=0.20 radius=0.8 drop=1.0", "restored Arc shadow: \(host.row.debugShadow)")

    // Switch to dark theme with Off -> hides shadow.
    host.row.setColors(SidebarColors(darkPalette(), glow: .off))
    host.row.setLifted(true)
    expect(host.row.debugShadow == "none", "dark Arc row should have no shadow")

    // Boxed card row clears any shadow and detaches glowFade.
    let list = SpaceListView()
    let boxRow = BoxableRowView(key: .item(UUID()), list: list, colors: SidebarColors(darkPalette(), glow: .full))
    boxRow.frame = NSRect(x: 10, y: 0, width: 220, height: 41)
    host.document.addSubview(boxRow)
    host.window.contentView?.layoutSubtreeIfNeeded()
    boxRow.setLifted(true)
    expect(boxRow.debugShadow != "none", "row should be lit before boxing")
    boxRow.level = 0
    boxRow.refreshBackground()
    expect(boxRow.debugShadow == "none", "boxed card row must clear shadow")
    expect((shadowLayer(in: fillLayer(of: boxRow))?.mask as? CAShapeLayer)?.mask == nil,
           "boxed card row must detach glowFade")
}

@MainActor
private func testSidebarSymbolsCacheAndSoundButtonLazyGuard() {
    let first = SidebarSymbols.image("speaker.wave.3", size: 13, weight: .regular)
    let second = SidebarSymbols.image("speaker.wave.3", size: 13, weight: .regular)
    let differentSize = SidebarSymbols.image("speaker.wave.3", size: 15, weight: .regular)
    let customFirst = SidebarSymbols.image(SidebarSymbols.siteControls, size: 14, weight: .regular)
    let customSecond = SidebarSymbols.image(SidebarSymbols.siteControls, size: 14, weight: .regular)
    expect(first != nil && first === second, "SidebarSymbols.image must cache identical SF symbol requests")
    expect(differentSize != nil && first !== differentSize, "SidebarSymbols.image must key cache by size and weight")
    expect(customFirst != nil && customFirst === customSecond, "SidebarSymbols.image must cache custom glyphs")

    let host = makeRowHost(colors: SidebarColors(lightPalette(), glow: .off), rowY: 200)
    let soundControl = TabRowSoundButton<NSView>()
    var makeCalls = 0
    var configureCalls = 0

    // Silent tabs must never instantiate or attach the sound button.
    let changedSilent = soundControl.sync(in: host.row, audible: false, muted: false, editing: false, make: {
        makeCalls += 1
        return NSView()
    }, configure: { _ in configureCalls += 1 })
    expect(!changedSilent && makeCalls == 0 && configureCalls == 0 && soundControl.view == nil && !soundControl.isShown,
           "silent row must not instantiate sound button")

    // Becoming audible instantiates, attaches, and shows the button once.
    let changedAudible = soundControl.sync(in: host.row, audible: true, muted: false, editing: false, make: {
        makeCalls += 1
        return NSView()
    }, configure: { _ in configureCalls += 1 })
    expect(changedAudible && makeCalls == 1 && configureCalls == 1 && soundControl.isShown
           && soundControl.view?.superview === host.row && soundControl.view?.isHidden == false,
           "audible row must lazily instantiate and show sound button")

    // Editing or returning to silence hides the existing button without re-creating it.
    let changedEditing = soundControl.sync(in: host.row, audible: true, muted: false, editing: true, make: {
        makeCalls += 1
        return NSView()
    }, configure: { _ in configureCalls += 1 })
    expect(changedEditing && makeCalls == 1 && !soundControl.isShown && soundControl.view?.isHidden == true,
           "editing row must hide sound button")

    // Returning to muted reuses and unhides the same button instance.
    let changedMuted = soundControl.sync(in: host.row, audible: false, muted: true, editing: false, make: {
        makeCalls += 1
        return NSView()
    }, configure: { _ in configureCalls += 1 })
    expect(changedMuted && makeCalls == 1 && configureCalls == 2 && soundControl.isShown && soundControl.view?.isHidden == false,
           "muted row must reuse existing sound button")
}

@main
struct SidebarRowLayersTests {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        testSplitPreviewUsesRowFill()
        testRestingDragLightsAndBlinksTheRow()
        testARowsIconsLeaveADraggedFileToTheList()
        testUnselectedRowAttachesNoShadowOrHairlineLayers()
        testArcLiftCreatesOnlyShadowWithoutNestedMask()
        testGlowFadeDetachedInMiddleAndAttachedAtEdges()
        testPathCachingReusesPathsUntilGeometryChanges()
        testModeTransitionsAndBoxedCardClearShadow()
        testJumpPillSkipsArrowRebuildWhenEdgeUnchanged()
        testSidebarSymbolsCacheAndSoundButtonLazyGuard()
        print("SidebarRowLayersTests: \(passed) checks passed")
    }
}
