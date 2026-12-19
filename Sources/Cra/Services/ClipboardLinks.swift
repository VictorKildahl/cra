import AppKit

/// Visit from clipboard's AppKit side (CraCore VisitFromClipboard decides): the clipboard's change count, what macOS lets
/// Cra do with it, macOS's answer whether a copy is likely a web address, and the read. One for the app: the clipboard is
/// the Mac's, and a copy spent in one window is spent in every window.
@MainActor
final class ClipboardLinks {
    static let shared = ClipboardLinks()

    private(set) var memory = VisitFromClipboard()

    /// cra://debug?clipboardAccess=: the guard a scenario runs under, nil for the board's own. A test copy's board is a
    /// named one, which macOS never guards.
    var accessOverride: VisitFromClipboard.Access?

    /// The copy macOS is asked about now, so a bar that lists again meanwhile doesn't ask twice.
    private var asking: Int?

    /// cra://debug?visitFromClipboard: how often the row read the clipboard's text since the last readout.
    private var reads = 0

    /// The Mac's clipboard, or a test copy's own (CRA_TEST_PASTEBOARD).
    private var board: NSPasteboard { AppDelegate.pasteboard }

    var access: VisitFromClipboard.Access {
        if let accessOverride { return accessOverride }
        guard #available(macOS 15.4, *) else { return .allowed }
        switch board.accessBehavior {
        case .alwaysAllow: return .allowed
        case .alwaysDeny: return .denied
        default: return .guarded
        }
    }

    /// The row an empty ⌘T lists now and the copy it is for, nil for none. It reads the change count and the types, which
    /// raise no alert, and the text only where macOS allows that without one. Under the guard, with macOS not yet asked
    /// about this copy, it asks (no alert either) and calls `cameIn` once macOS says it is likely a web address.
    /// `pageInFront`: the address of the tab in front, whose own link lists no row.
    func row(pageInFront: String?, cameIn: @escaping () -> Void) -> (copy: Int, row: VisitFromClipboard.Row)? {
        let copy = board.changeCount
        switch memory.listing(copy: copy, hasText: board.types?.contains(.string) == true, access: access,
                              pageInFront: pageInFront, read: read) {
        case .none:
            return nil
        case .row(let row):
            return (copy, row)
        case .ask:
            ask(about: copy, then: cameIn)
            return nil
        }
    }

    /// Return, ⌘Return, ⌥Return or a click on the row: what opens, nil when the clipboard held no text. Under the guard
    /// this is the one read of the text, and macOS may ask the user about it: they asked for it.
    func open(_ row: VisitFromClipboard.Row, copy: Int) -> VisitFromClipboard.Opens? {
        let opens = memory.opened(row, copy: copy, read: read)
        switch opens {
        case .link(let link)?: CraLog.note("visit from clipboard: opened \(CraLog.host(link))")
        case .pasteAndGo?: CraLog.note("visit from clipboard: no full address, opens as Paste and Go")
        case nil: CraLog.note("visit from clipboard: no link on the clipboard")
        }
        return opens
    }

    /// A bar that listed the row for `copy` closed without opening it.
    func closed(copy: Int) {
        memory.closed(copy: copy)
        CraLog.note("visit from clipboard: closed \(memory.closes) of \(VisitFromClipboard.closesBeforeItGoes)")
    }

    /// cra://debug?visitFromClipboard: "access=<allowed|guarded|denied> closes=<n> spent=0|1 reads=<n>", the reads since
    /// the last readout, which starts the count again.
    func debugReadout() -> String {
        defer { reads = 0 }
        return "access=\(access) closes=\(memory.closes) spent=\(memory.spent ? 1 : 0) reads=\(reads)"
    }

    private func ask(about copy: Int, then cameIn: @escaping () -> Void) {
        guard asking != copy else { return }
        asking = copy
        let board = board
        Task { @MainActor in
            var found = false
            if #available(macOS 15.4, *), let patterns = try? await board.detectedPatterns(for: [\.probableWebURL]) {
                found = patterns.contains(\.probableWebURL)
            }
            if self.asking == copy { self.asking = nil }
            self.memory.answered(probableLink: found, copy: copy)
            CraLog.note("visit from clipboard: macOS says the copy is \(found ? "" : "not ")likely a link")
            if found { cameIn() }
        }
    }

    private func read() -> String? {
        reads += 1
        return board.string(forType: .string)
    }
}
