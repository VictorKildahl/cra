import AppKit

extension AppDelegate {
    func observeNextMenu() {
        let center = NotificationCenter.default
        var token: NSObjectProtocol?
        let stopObserving: @MainActor @Sendable () -> Void = {
            if let token { center.removeObserver(token) }
            token = nil
        }
        token = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated { stopObserving() }
            guard let self else { return }
            // Read as the menu shows, a turn later: a WebKit page changes its menu after tracking begins (#2209).
            RunLoop.main.perform(#selector(self.dismissReportedMenu(_:)), target: self, argument: menu,
                                 order: 0, modes: [.eventTracking, .default])
        }
    }

    @objc private func dismissReportedMenu(_ menu: NSMenu) {
        let rows = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title)
        NSLog("Cra menu shown: %@", rows.joined(separator: "|"))
        menu.cancelTrackingWithoutAnimation()
    }
}
