import AppKit

/// Every move of tabs to a space that a person makes goes through here (#2320): Move to ▸, the command bar, a drop, a
/// shortcut. Arc asks first when the space is on another profile (CraCore ProfileMove). An agent's moves and Air Traffic
/// Control's don't: nobody may be there to answer.
@MainActor
enum ProfileMoveDialog {
    /// Arc's own key for "Don’t ask again".
    static let bypassKey = "shouldBypassConfirmInterProfileMoveDialog"

    /// Runs `move` at once when `ids` stay in their profile in the space `sid`, else once the person agrees. Cancel leaves
    /// everything as it was, "Don’t ask again" too.
    static func ask(_ ids: [UUID], toSpace sid: UUID, in store: SidebarStore, over window: NSWindow?, move: @escaping @MainActor () -> Void) {
        guard let question = store.profileMove(ids, toSpace: sid), !UserDefaults.standard.bool(forKey: bypassKey),
              let window = window ?? AppDialog.parentWindow else { return move() }
        let dialog = AppDialog(title: question.title, message: question.message, actions: [DialogAction(question.confirm), .cancel],
                               suppressionTitle: L10n.tr("Don’t ask again"), strong: question.space)
        CraLog.note("profile move: asks, \(question.several ? "tabs" : "tab")")
        dialog.present(over: window) { [weak dialog] response in
            guard response == .alertFirstButtonReturn else { return }
            if dialog?.isSuppressed == true { UserDefaults.standard.set(true, forKey: bypassKey) }
            move()
        }
    }
}
