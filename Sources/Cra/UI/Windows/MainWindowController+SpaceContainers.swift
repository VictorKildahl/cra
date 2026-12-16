import AppKit

/// Each space uses a profile or tab containers, never both (Discussion #1749, Toni's way 3, Victor 16 Dec 2026). A space on
/// a profile that still holds tabs in containers (from 1.0, or from before it got the profile) asks once, when a window
/// shows it, what to do with them: move them to a space on Default, where they keep their containers and sign-ins, or keep
/// them here, out of their containers, with the space's sign-ins. Answered, none are left, so it never asks again.
extension MainWindowController {
    /// After the refresh that showed the space, so the question comes over the space it is about.
    func askAboutContainerTabsSoon() {
        guard !isStandalone, store.asksAboutContainerTabs(inSpace: focusedSpaceID) else { return }
        DispatchQueue.main.async { [weak self] in self?.askAboutContainerTabs() }
    }

    private func askAboutContainerTabs() {
        let sid = focusedSpaceID
        guard !isTornDown, !isPutAway, let window, window.isVisible, DialogPanel.host(for: window).attachedSheet == nil,
              store.asksAboutContainerTabs(inSpace: sid), let space = store.space(sid) else { return }
        store.containerQuestionAsked.insert(sid)
        let tabs = store.containerTabs(inSpace: sid).count
        let target = store.spaceForContainerTab(window: windowID, make: false).flatMap { store.space($0)?.title }
        let profile = store.profileName(space.profileID)
        let q = SpaceContainerRule.question(space: space.title, profile: profile, tabs: tabs, target: target)
        CraLog.note("container question \(space.title): asked tabs=\(tabs) target=\(target ?? "new")")
        AppDialog(title: q.title, message: q.message, actions: [DialogAction(q.move), DialogAction(q.keep, role: .secondary)])
            .present(over: window) { [weak self] response in
                guard let self else { return }
                switch response {
                case .alertFirstButtonReturn:
                    // The window stays on the space it was asked in; the tabs are in the other one's sidebar.
                    let to = self.store.moveContainerTabs(ofSpace: sid, window: self.windowID).flatMap { self.store.space($0) }
                    CraLog.note("container question \(space.title): moved \(tabs) to \(to?.title ?? "none") profile=\(store.profileName(to?.profileID))")
                case .alertSecondButtonReturn:
                    self.store.keepContainerTabs(inSpace: sid)
                    CraLog.note("container question \(space.title): kept \(tabs), left=\(self.store.containerTabs(inSpace: sid).count)")
                default:
                    CraLog.note("container question \(space.title): not answered")
                }
            }
    }
}
