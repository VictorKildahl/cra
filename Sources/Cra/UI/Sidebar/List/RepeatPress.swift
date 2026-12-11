import AppKit

/// AppKit sends the second and later presses of a multi-click to the view that took the first, without hitting again.
/// A row's × that faded out on the first press got them and closed nothing: the next tab's × had slid under the pointer,
/// as in Arc, where each rapid click archives the tab under it (#1347). Such a press goes on to the view under it now.
///
/// That view may hand the press straight back: a row's name is a label, and on macOS 27 a label's own mouseDown sent the
/// press to the view that took the first one, which passed it on to the label again until Cra ran out of stack
/// (crash-sidebar-button-press-loop). A press that comes back stops here: the button doesn't take it either.
@MainActor
final class RepeatPress {
    /// The view this press went on to, until its release.
    private(set) weak var passedOn: NSView?
    /// While the press is with that view: whatever comes back to the button meanwhile is the same press.
    private var relaying = false

    /// The view a repeated press (clickCount > 1) on `owner` belongs to now, when it isn't `owner`.
    static func viewUnder(_ event: NSEvent, owner: NSView) -> NSView? {
        guard event.clickCount > 1, let frameView = owner.window?.contentView?.superview,
              let hit = frameView.hitTest(frameView.convert(event.locationInWindow, from: nil)), hit !== owner else { return nil }
        return hit
    }

    /// True when the button must leave this press alone: it went on to the view under the pointer, or came back from it.
    func down(_ event: NSEvent, owner: NSView) -> Bool {
        if relaying { return true }
        passedOn = Self.viewUnder(event, owner: owner)
        guard let view = passedOn else { return false }
        relay { view.mouseDown(with: event) }
        return true
    }

    func dragged(_ event: NSEvent) -> Bool {
        if relaying { return true }
        guard let view = passedOn else { return false }
        relay { view.mouseDragged(with: event) }
        return true
    }

    func up(_ event: NSEvent) -> Bool {
        if relaying { return true }
        guard let view = passedOn else { return false }
        passedOn = nil
        relay { view.mouseUp(with: event) }
        return true
    }

    private func relay(_ send: () -> Void) {
        relaying = true
        defer { relaying = false }
        send()
    }
}
