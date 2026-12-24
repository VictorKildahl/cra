import AppKit
import Observation
import SwiftUI

/// Arc's tab switcher (ModalItemSwitcher): ⌃Tab shows the space's five most recent tabs
/// the way ⌘Tab shows apps. While ⌃ is held, Tab / ⇧Tab, ` (back) and ← / → move the selection
/// (wrapping) and the pointer picks the card it moves over; releasing ⌃, Return or a click
/// switches, Esc cancels, ⌘W closes the highlighted card's tab (#2473). A quick tap switches to the previous tab without showing the
/// panel. Arc 1.170 measured 27 Oct 2026: no animation on open, move or close. Only a card closing (⌘W) has one:
/// the cards after it slide into place (SwitcherCloseSlide).
@MainActor
@Observable
final class TabSwitcher {
    private(set) var items: [Item] = []

    /// The highlighted card. Setting it moves the keys' place along.
    var selectedIndex: Int {
        get { highlighted.card }
        set { highlighted = SwitcherHighlight(newValue) }
    }

    private var highlighted = SwitcherHighlight()

    private(set) var isOpen = false

    /// The space's selection colour and appearance, set before opening.
    var highlight: Color = .clear

    var isDark = true

    var palette: SpacePalette?

    @ObservationIgnored var onShow: () -> Void = {}

    @ObservationIgnored var onHide: () -> Void = {}

    @ObservationIgnored var onCommit: (UUID) -> Void = { _ in }

    /// The direction a key press cycles in when it is one of the switcher's own shortcuts.
    @ObservationIgnored var direction: (NSEvent) -> Int? = { _ in nil }

    /// Whether a key press is Close Tab, given the modifiers that hold the switcher open (TabSwitcherKeys.closes, #2473).
    @ObservationIgnored var closes: (NSEvent, NSEvent.ModifierFlags) -> Bool = { _, _ in false }

    /// Close this card's tab. It is off the list `makeItems` gives once this returns.
    @ObservationIgnored var onClose: (Item) -> Void = { _ in }

    /// A card closed with the panel on screen: the cards slide from this many places to the right of their own
    /// (SwitcherCloseSlide). Set by the view.
    @ObservationIgnored var onSlide: ([Int]) -> Void = { _ in }

    /// The cards as the switcher was opened with, read again after one closes.
    @ObservationIgnored private var makeItems: () -> [Item] = { [] }

    /// Whether the panel was asked for: a quick tap never shows it.
    @ObservationIgnored private var isShown = false

    @ObservationIgnored private var hold: NSEvent.ModifierFlags = []

    @ObservationIgnored private var monitor: Any?

    @ObservationIgnored private var showWork: DispatchWorkItem?

    /// Reads Esc while ⌘ holds the switcher open (SwitcherEscapeWatch, #2366).
    @ObservationIgnored private var escapeTimer: Timer?

    /// When reading Esc closed the switcher, until the next other key press: that Esc can still come as a key (#2366).
    @ObservationIgnored private var escapeReadAt: TimeInterval?

    @ObservationIgnored private var lateMonitor: Any?

    @ObservationIgnored private var pointerAtShow: NSPoint?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }
    }
}

extension TabSwitcher {
    struct Item: Identifiable {
        /// The tab picking the card goes to (a split's pane on screen or used last).
        let id: UUID
        var title: String
        var iconKey: String?
        var snapshot: NSImage?
        /// The tab's space, shown on its card when the switcher spans every space (⌃⌥Tab, #467).
        var space: SpaceLabel? = nil
        /// A split's panes, in pane order (#554); empty for a tab.
        var panes: [Pane] = []
    }

    /// One pane of a split's card: its page and its share of the split's width.
    struct Pane: Identifiable {
        let id: UUID
        var title: String
        var iconKey: String?
        var snapshot: NSImage?
        var width: CGFloat
    }

    struct SpaceLabel {
        var title: String
        var icon: NSImage?
    }

    /// Testing (#1759): the modifier keys a posted ⌃Tab finds held, as a person's hand on ⌃ keeps them, until the
    /// switcher closes. A scenario's posted key leaves the keyboard's own state alone.
    static var debugKeysHeld: NSEvent.ModifierFlags?

    /// Testing (#2366): Esc as the keyboard's state has it, with no key press coming to Cra.
    static var debugEscapeDown: Bool?

    /// The switcher's shortcut (⌃Tab forward, ⌃⇧Tab back). The first press opens it on the
    /// next (or last) card; the shortcut's modifiers are what holds it open.
    func cycle(_ delta: Int, current: UUID?, event: NSEvent?, items make: @escaping () -> [Item]) {
        if isOpen { move(delta); return }
        let list = make()
        // Arc 1.171 shows the switcher with one open tab too (its only card); with none, nothing.
        guard !list.isEmpty else { return }
        items = list
        makeItems = make
        selectedIndex = delta > 0 ? (list[0].id == current ? 1 % list.count : 0) : list.count - 1
        isOpen = true
        // From a menu or the command bar nothing is held: switch straight away.
        let pressed = event.flatMap { $0.type == .keyDown ? $0.modifierFlags : nil } ?? []
        hold = pressed.intersection([.control, .option, .command])
        guard !hold.isEmpty, (Self.debugKeysHeld ?? NSEvent.modifierFlags).isSuperset(of: hold) else { commit(); return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        watchEscape()
        // Arc waits a moment, so a quick tap never flashes the panel.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isOpen else { return }
            self.pointerAtShow = NSEvent.mouseLocation
            self.isShown = true
            self.onShow()
        }
        showWork = work
        let wait = TabSwitcherReveal.wait(pressedAt: event?.timestamp, now: ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Testing: open on the second card without a held key. `held`: as if those keys were held, so
    /// the keys go to the switcher as they do from ⌃Tab and letting go of them switches (#696).
    func debugOpen(_ list: [Item], held: NSEvent.ModifierFlags = [], items make: @escaping () -> [Item]) {
        guard !list.isEmpty else { return }
        items = list
        makeItems = make
        selectedIndex = min(1, list.count - 1)
        isOpen = true
        if !held.isEmpty, monitor == nil {
            hold = held
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
            watchEscape()
        }
        isShown = true
        onShow()
    }

    /// Scenarios (#696): "open=1 card=2/5 Title" or "open=0".
    var debugState: String {
        guard isOpen, items.indices.contains(selectedIndex) else { return "open=0" }
        return "open=1 card=\(selectedIndex)/\(items.count) \(items[selectedIndex].title)"
    }

    func move(_ delta: Int) {
        highlighted.step(delta, count: items.count)
    }

    /// The pointer moved over a card. A panel that opens under a resting pointer keeps its
    /// keyboard selection until the pointer moves.
    func hover(_ index: Int) {
        guard isOpen, NSEvent.mouseLocation != pointerAtShow else { return }
        pointerAtShow = nil
        point(at: index)
    }

    /// Highlights a card for the pointer; the keys go on from their own (SwitcherHighlight, #2320).
    func point(at index: Int) {
        guard isOpen, items.indices.contains(index) else { return }
        highlighted.point(at: index)
    }

    func click(_ index: Int) {
        selectedIndex = index
        commit()
    }

    /// ⌘W (#2473): the highlighted card's tab closes, the cards after it move up and the next recent tab fills the row.
    func closeSelected() {
        guard isOpen, items.indices.contains(selectedIndex) else { return }
        onClose(items[selectedIndex])
        guard isOpen else { return }
        let list = makeItems()
        guard let next = TabSwitcherKeys.selection(afterClosing: selectedIndex, count: list.count) else { cancel(); return }
        let places = SwitcherCloseSlide.places(before: items.map(\.id), after: list.map(\.id))
        items = list
        selectedIndex = next
        guard isShown else { return }
        // The cards move under a resting pointer: it picks one only once it moves again.
        pointerAtShow = NSEvent.mouseLocation
        onShow()
        onSlide(places)
    }

    func updateSnapshot(_ id: UUID, _ image: NSImage?) {
        guard let image else { return }
        for i in items.indices {
            if items[i].id == id { items[i].snapshot = image }
            for p in items[i].panes.indices where items[i].panes[p].id == id { items[i].panes[p].snapshot = image }
        }
    }

    func commit() {
        guard isOpen else { return }
        let id = items.indices.contains(selectedIndex) ? items[selectedIndex].id : nil
        close()
        if let id { onCommit(id) }
    }

    func cancel() {
        guard isOpen else { return }
        close()
    }

    private static var escapeDown: Bool { debugEscapeDown ?? CGEventSource.keyState(.combinedSessionState, key: 53) }

    /// ⌘Esc can go to macOS or another program and never come to Cra as a key (SwitcherEscapeWatch, #2366).
    private func watchEscape() {
        endLateEscape()
        guard SwitcherEscapeWatch.needed(hold: hold.rawValue) else { return }
        var watch = SwitcherEscapeWatch(escDown: Self.escapeDown)
        let timer = Timer(timeInterval: SwitcherEscapeWatch.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, watch.cancels(escDown: Self.escapeDown) else { return }
                CraLog.note("tab switcher: Esc is down, with no key press so far")
                self.cancel()
                self.escapeReadAt = ProcessInfo.processInfo.systemUptime
                self.lateMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    self?.takesLateEscape(event) == true ? nil : event
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        escapeTimer = timer
    }

    /// The Esc that closed the switcher by its reading, coming as a key press after all: not the page's.
    private func takesLateEscape(_ event: NSEvent) -> Bool {
        guard let escapeReadAt else { return false }
        if SwitcherEscapeWatch.isLatePress(keyCode: event.keyCode, pressedAt: event.timestamp, isRepeat: event.isARepeat,
                                           closedAt: escapeReadAt) { return true }
        endLateEscape()
        return false
    }

    private func endLateEscape() {
        escapeReadAt = nil
        if let lateMonitor { NSEvent.removeMonitor(lateMonitor) }
        lateMonitor = nil
    }

    private func close() {
        isOpen = false
        isShown = false
        makeItems = { [] }
        escapeTimer?.invalidate()
        escapeTimer = nil
        Self.debugKeysHeld = nil
        showWork?.cancel()
        showWork = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pointerAtShow = nil
        onHide()
    }

    /// A key press a window got without the app's key monitors seeing it: Chrome hands the keys of a page that has
    /// the keyboard straight to its window, so the open switcher saw ⌃Tab (its shortcut, through the menu) but none of
    /// its other keys, the arrows among them (#1611). True when the switcher took it.
    func takesKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        guard isOpen else { return takesLateEscape(event) }
        guard monitor != nil else { return false }
        return handle(event) == nil
    }

    /// Every key goes to the switcher while it is open; releasing the held modifier switches.
    /// A click anywhere else closes it and goes through.
    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if !(event.window is TabSwitcherPanel) { cancel() }
            return event
        }
        if event.type == .flagsChanged {
            if !event.modifierFlags.isSuperset(of: hold) { commit() }
            return event
        }
        if let d = direction(event) { move(d); return nil }
        if closes(event, hold) {
            // Held down, it closes one tab, not a row of them.
            if !event.isARepeat { closeSelected() }
            return nil
        }
        // Tab, ` (back, #696), the arrows, Return and Esc: TabSwitcherKeys.
        switch TabSwitcherKeys.action(keyCode: event.keyCode, shift: event.modifierFlags.contains(.shift)) {
        case .move(let d): move(d)
        case .cancel: cancel()
        case .commit: commit()
        case nil: break
        }
        return nil
    }
}

/// The switcher's floating window: above the page windows, never key (keys come in
/// through the switcher's event monitor), clicks and hover still reach the cards.
final class TabSwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}
