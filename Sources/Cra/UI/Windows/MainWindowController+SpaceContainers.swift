import AppKit

/// Each profile has containers of its own (GitHub #2012; before, Discussion #1749's way 3: only spaces on Default). A space
/// that holds tabs in another profile's containers (from 1.0, or from before it changed profile) asks once, when a window
/// shows it, what to do with them; one such a tab is dragged or moved into asks at once. Move them to a space on that
/// profile, where they keep their containers and sign-ins, or keep them here, out of their containers, with the space's
/// sign-ins. Answered, none are left, so it never asks again.
extension MainWindowController {
    /// After the refresh that showed the space, so the question comes over the space it is about; or at once from the
    /// window in use when a container tab was just dragged or moved into a profile space, whichever space it shows.
    func askAboutContainerTabsSoon() {
        guard !isStandalone, store.spaceToAskAboutContainers(window: windowID) != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.askAboutContainerTabs() }
    }

    private func askAboutContainerTabs() {
        guard !isTornDown, !isPutAway, let window, window.isVisible, DialogPanel.host(for: window).attachedSheet == nil,
              let sid = store.spaceToAskAboutContainers(window: windowID), let space = store.space(sid) else { return }
        // Another space's question (a drag) comes from the window in use only.
        guard sid == focusedSpaceID || store.activeWindowID == windowID else { return }
        store.containerQuestionAsked.insert(sid)
        store.containerQuestionDue.remove(sid)
        let tabs = store.containerTabs(inSpace: sid).count
        let containerProfile = store.containerTabsProfile(inSpace: sid)
        let target = store.spaceForContainerTab(window: windowID, make: false, containerProfile: containerProfile)
            .flatMap { store.space($0)?.title }
        let profile = store.profileName(space.profileID)
        let q = SpaceContainerRule.question(space: space.title, profile: profile, containerProfile: store.profileName(containerProfile),
                                            tabs: tabs, target: target)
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
