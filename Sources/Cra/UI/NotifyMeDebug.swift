import AppKit

/// `cra://debug?pageWatch=<step>&label=<label>`: Notify Me's popover and service for scenarios (Tests/Scenarios/
/// page-watch.scenario). The popover steps go through the popover's own controls, so the real path is what runs.
///   setting:on|off   Settings ▸ Max ▸ Notify Me
///   open             the popover for the front tab, then "page watch popover <label>: shown|none primary=<title> stop=<0|1>
///                    frequency=<title> field=<text>" once it has had time to show (it is open under the site controls' button)
///   type:<text>      the popover's field; choose:hourly|daily|weekly its frequency menu; confirm its main button; stop
///                    Stop Watching (each logs "page watch popover <label>: ..." as `open` does, after the popover closes or not)
///   error:<text>     the error line, as a refused confirm shows it; layout logs where the popover's title and button are
///   checkNow         Check Now on every watch, in order
///   settled          waits for the check under way and what follows it, then state
///   state            "page watch <label>: on= offered= checking= popover= error= note= watches= delivered=", then a line per
///                    watch ("page watch <label> #<n>: url= lookFor= interval= last= summary= lines= failures= unread=") and,
///                    after a match, "page watch <label> delivered: title= body=" (what the notification said)
extension MainWindowController {
    func debugPageWatch(_ step: String, label: String) {
        let service = PageWatchService.shared
        let view = notifyMePopover.content
        func popoverLine() {
            // The popover animates in and out; read it once that is done.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                let v = self.notifyMePopover.content
                let shown = self.notifyMePopover.isShown && v != nil
                CraLog.note("page watch popover \(label): \(shown ? "shown" : "none") primary=\(v?.primary.title ?? "-") stop=\(v?.stop == nil ? 0 : 1) frequency=\(v?.frequency.title ?? "-") field=\(v?.field.stringValue ?? "-")")
            }
        }
        switch step {
        case "open":
            showNotifyMe()
            popoverLine()
        case "confirm":
            view?.confirm()
            popoverLine()
        case "stop":
            view?.stop?.action()
            popoverLine()
        case "layout":
            CraLog.note("page watch layout \(label): \(view?.debugLayout ?? "closed")")
        case "checkNow":
            for watch in service.watches.watches { service.checkNow(id: watch.id) }
        case "settled":
            waitUntilIdle(service, tries: 300) { [weak self] in self?.debugPageWatch("state", label: label) }
        case "state":
            let notifier = PageWatchNotifier.shared
            let tab = selectedTabID.flatMap { store.item($0)?.tab }
            let offered = PageWatchCommand.offered(url: tab?.url, incognito: selectedTabID.map { store.isIncognito(item: $0) } ?? false)
            CraLog.note("page watch \(label): on=\(service.isOn ? 1 : 0) offered=\(offered ? 1 : 0) checking=\(service.checkingID == nil ? 0 : 1) popover=\(notifyMePopover.isShown ? "shown" : "none") error=\"\(view?.errorText ?? "")\" note=\(view?.notificationsNoteIsShown == true ? 1 : 0) broken=\(notifier.brokenCount) watches=\(service.watches.watches.count) delivered=\(notifier.deliveredCount)")
            for (n, w) in service.watches.watches.enumerated() {
                let unread = store.allTabs().contains { $0.tab?.url == w.url && $0.isUnread }
                CraLog.note("page watch \(label) #\(n + 1): url=\(w.url) lookFor=\"\(w.lookFor)\" interval=\(w.interval.rawValue) last=\(w.lastEvent?.outcome.rawValue ?? "none") summary=\"\(w.lastEvent?.summary ?? "")\" lines=\(w.snapshot?.count ?? -1) failures=\(w.failures) unread=\(unread ? 1 : 0)")
            }
            if let d = notifier.lastDelivered { CraLog.note("page watch \(label) delivered: title=\"\(d.title)\" body=\"\(d.body)\"") }
            if let b = notifier.lastBroken { CraLog.note("page watch \(label) broken: title=\"\(b.title)\" body=\"\(b.body)\"") }
        default:
            if step.hasPrefix("setting:") {
                store.settings.notifyMe = step == "setting:on"
            } else if step.hasPrefix("watch:") {
                // A watch on an address no tab shows (one that redirects), for any change, checked at once.
                service.add(url: String(step.dropFirst(6)), title: "Watched", profileID: nil, lookFor: "", interval: .hourly, incognito: false)
            } else if step.hasPrefix("forget:") {
                let url = String(step.dropFirst(7))
                for watch in service.watches.watches where watch.url == url { service.remove(id: watch.id) }
            } else if step.hasPrefix("type:") {
                view?.type(String(step.dropFirst(5)))
            } else if step.hasPrefix("error:") {
                view?.show(error: String(step.dropFirst(6)))
            } else if step.hasPrefix("choose:"), let choice = PageWatchInterval(rawValue: String(step.dropFirst(7))) {
                view?.choose(choice)
            }
        }
    }

    private func waitUntilIdle(_ service: PageWatchService, tries: Int, then done: @escaping () -> Void) {
        guard service.checkingID != nil, tries > 0 else { return done() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.waitUntilIdle(service, tries: tries - 1, then: done)
        }
    }
}
