import AppKit
import CraCEF
import SwiftUI

/// Arc's Previews card beside a Gmail, Google Calendar, Linear, Notion, Figma or Confluence
/// favorite or pinned tab (Arc 1.172.1, measured on Victor's signed-in Arc, 8 Nov 2026; CraCore
/// FavoritePreviewMetrics and FavoritePreviewMotion). It shows a moment after the pointer lands on a
/// tab that isn't the open one, takes the pointer (rows light up, a click opens the mail, event or
/// page in the tab), and goes once the pointer has left both the tab and the card. Gmail's card
/// lists the unread mail with a ＋ for a new one; Calendar's is today's timeline with a gear (Last
/// fetch, Refresh, Disable Live Calendar) and a ＋; the others list the site's recent pages from
/// the history with a ＋ for a new one (CraCore RecentPagesPreview, GitHub #376).
@MainActor
final class FavoritePreviewCard {
    static let shared = FavoritePreviewCard()

    /// The favorite the pointer is on, and what its card can do.
    struct Target {
        var favorite: String
        var profilePath: String?
        /// Loads a URL in the favorite (and selects it).
        var open: (String) -> Void
        /// Opens a URL in a new tab (Join).
        var openNewTab: (String) -> Void
        /// The calendar gear's last item: Disable Live Calendar, or the preview's own checkbox.
        var turnOff: () -> Void = {}
        /// The site's recent pages, read when the card shows (the history is in hand).
        var recentPages: () -> [RecentPagesPreview.Page] = { [] }
        var favicon: (String) -> NSImage? = { _ in nil }
        var pullRequest: () -> LiveFolderPluginItem? = { nil }
        var checks: (LiveFolderPluginItem) -> PullRequestChecks? = { _ in nil }
        var reservesChecksSlot: (LiveFolderPluginItem) -> Bool = { _ in true }
        var fetchChecks: (LiveFolderPluginItem) -> Void = { _ in }

        /// A pinned tab's row: the card goes right of this view (the sidebar's list), level with
        /// the row's top, instead of under a favorite's tile.
        weak var beside: NSView?
    }

    private var panel: PreviewPanel?
    private weak var tile: NSView?
    private var target: Target?
    private var showWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var wantsShow = false
    private var inbox: [String: GmailPreview.Inbox] = [:]
    private var observers: [NSObjectProtocol] = []

    private init() {
        observers = [LiveCalendarClient.changed, OutlookClient.changed, LiveFolderManager.checksChanged].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { FavoritePreviewCard.shared.contentChanged() }
            }
        }
    }

    // MARK: Pointer

    func hover(_ tile: NSView, target: Target) {
        closeWork?.cancel()
        if self.tile === tile, panel != nil { return }
        if panel != nil { dismiss(animated: false) }
        self.tile = tile
        self.target = target
        wantsShow = false
        showWork?.cancel()
        switch SidebarTabPreview.card(for: target.favorite) {
        case .gmail: GmailPreview.feedURL(for: target.favorite).map { fetchMail($0, profilePath: target.profilePath, for: tile) }
        case .calendar, .notionCalendar:
            LiveCalendarClient.shared.refresh(favorite: Self.googleCalendar(target), profilePath: target.profilePath, ifOlderThan: 60)
        case .outlookMail, .outlookCalendar: OutlookClient.shared.refresh(favorite: target.favorite, profilePath: target.profilePath, ifOlderThan: 60)
        case .pullRequest:
            if let item = target.pullRequest() { target.fetchChecks(item) }
        case .recentPages, nil: break
        }
        let work = DispatchWorkItem { [weak self, weak tile] in
            guard let self, let tile, self.tile === tile, tile.window != nil else { return }
            self.wantsShow = true
            self.showIfReady()
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FavoritePreviewMotion.showDelay, execute: work)
    }

    func leave(_ tile: NSView) {
        guard self.tile === tile else { return }
        showWork?.cancel()
        scheduleClose()
    }

    /// The tile was clicked, or its window went: the card goes at once.
    func cancel(_ tile: NSView) {
        guard self.tile === tile else { return }
        dismiss(animated: false)
    }

    fileprivate func pointerEnteredCard() { closeWork?.cancel() }
    fileprivate func pointerLeftCard() { scheduleClose() }

    private func scheduleClose() {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let p = NSEvent.mouseLocation
            if let panel = self.panel, panel.frame.contains(p), panel.cardFrame.contains(p) { return }
            if let tile = self.tile, let w = tile.window, w.convertToScreen(tile.convert(tile.bounds, to: nil)).contains(p) { return }
            self.dismiss(animated: true)
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FavoritePreviewMotion.closeDelay, execute: work)
    }

    func dismiss(animated: Bool) {
        showWork?.cancel()
        closeWork?.cancel()
        wantsShow = false
        tile = nil
        target = nil
        guard let p = panel else { return }
        panel = nil
        p.close(animated: animated)
    }

    // MARK: Content

    private func fetchMail(_ feed: String, profilePath: String?, for tile: NSView) {
        CraCEFRuntime.fetchURL(feed, headers: nil, profilePath: profilePath) { status, _, _, body in
            MainActor.assumeIsolated {
                // Arc shows its "exhale" card whenever it has no unread mail to list, signed out
                // included (seen on a space with no Google sign-in, 7 Nov 2026).
                let parsed = status == 200 ? GmailPreview.parse(body) : nil
                let key = feed + "|" + (profilePath ?? "")
                let new = parsed ?? self.inbox[key] ?? GmailPreview.Inbox(unread: 0, mails: [])
                self.inbox[key] = new
                guard self.tile === tile else { return }
                if self.panel != nil { self.refreshPanel() } else { self.showIfReady() }
            }
        }
    }

    private func contentChanged() {
        guard let target else { return }
        switch SidebarTabPreview.card(for: target.favorite) {
        case .calendar, .notionCalendar, .outlookMail, .outlookCalendar: break
        case .pullRequest:
            guard target.pullRequest() != nil else { dismiss(animated: false); return }
        default: return
        }
        if panel != nil { refreshPanel() } else { showIfReady() }
    }

    /// The Google calendar a card reads: the favorite's own, or the profile's first for Notion
    /// Calendar (its calendars are Google's; Arc shows them the same way).
    private static func googleCalendar(_ target: Target) -> String {
        SidebarTabPreview.card(for: target.favorite) == .notionCalendar ? NotionCalendarPreview.googleCalendar : target.favorite
    }

    /// The calendar card's state: Google's, or Outlook's in the same shape.
    private func calendarState(_ target: Target) -> LiveCalendarClient.State? {
        if SidebarTabPreview.card(for: target.favorite) == .outlookCalendar {
            return OutlookClient.shared.state(for: target.favorite, profilePath: target.profilePath).map {
                LiveCalendarClient.State(events: $0.events, signedOut: $0.signedOut, failed: $0.failed, fetched: $0.fetched)
            }
        }
        return LiveCalendarClient.shared.state(for: Self.googleCalendar(target), profilePath: target.profilePath)
    }

    private func refreshCalendar(_ target: Target) {
        if SidebarTabPreview.card(for: target.favorite) == .outlookCalendar {
            OutlookClient.shared.refresh(favorite: target.favorite, profilePath: target.profilePath)
        } else {
            LiveCalendarClient.shared.refresh(favorite: Self.googleCalendar(target), profilePath: target.profilePath)
        }
    }

    private func content() -> AnyView? {
        guard let target else { return nil }
        if let site = RecentPagesPreview.site(for: target.favorite) {
            return AnyView(RecentPagesPreviewView(site: site, pages: target.recentPages(), now: Date(), favicon: target.favicon,
                                                  open: { [weak self] in self?.open($0) },
                                                  new: { [weak self] in self?.open(site.newURL) }))
        }
        if let feed = GmailPreview.feedURL(for: target.favorite) {
            guard let inbox = inbox[feed + "|" + (target.profilePath ?? "")] else { return nil }
            return AnyView(GmailPreviewView(inbox: inbox, now: Date(), open: { [weak self] in self?.open($0) },
                                            compose: { [weak self] in GmailPreview.composeURL(for: target.favorite).map { self?.open($0) } }))
        }
        switch SidebarTabPreview.card(for: target.favorite) {
        case .calendar, .notionCalendar, .outlookCalendar:
            // Arc's card shows its timeline whether or not the fetch worked; Cra waits for a first answer.
            guard let state = calendarState(target) else { return nil }
            let service = SidebarTabPreview.card(for: target.favorite) == .outlookCalendar ? "Outlook" : "Google Calendar"
            return AnyView(CalendarPreviewView(state: state, now: Date(), service: service, actions: calendarActions(target)))
        case .pullRequest:
            guard let item = target.pullRequest() else { return nil }
            return AnyView(PullRequestPreviewView(card: PullRequestPreview.card(item: item, checks: target.checks(item), now: Date()),
                                                  reservesChecksSlot: target.reservesChecksSlot(item),
                                                  open: { [weak self] in self?.open(item.url) }))
        case .outlookMail:
            guard let state = OutlookClient.shared.state(for: target.favorite, profilePath: target.profilePath) else { return nil }
            if state.signedOut || state.inbox == nil {
                // Arc's MailPreviewLoginView line; Cra's button opens the favorite to sign in there.
                guard state.signedOut else { return nil }
                return AnyView(SignInCard(text: "Sign in to your Email to see messages at a glance.") { [weak self] in self?.open(target.favorite) })
            }
            return AnyView(GmailPreviewView(inbox: state.inbox!, now: Date(), open: { [weak self] in self?.open($0) },
                                            compose: { [weak self] in OutlookPreview.composeURL(for: target.favorite).map { self?.open($0) } }))
        default:
            return nil
        }
    }

    private func calendarActions(_ target: Target) -> CalendarPreviewView.Actions {
        let card = SidebarTabPreview.card(for: target.favorite)
        let newEvent = switch card {
        case .notionCalendar: NotionCalendarPreview.newEventURL
        case .outlookCalendar: OutlookPreview.newEventURL(for: target.favorite)
        default: CalendarPreview.newEventURL(for: target.favorite)
        }
        return CalendarPreviewView.Actions(
            // Notion Calendar's events are Google's: a click opens Notion Calendar, not Google's page.
            open: { [weak self] url in self?.open(card == .notionCalendar ? target.favorite : url) },
            join: { [weak self] url in self?.dismiss(animated: false); target.openNewTab(url) },
            newEvent: { [weak self] in newEvent.map { self?.open($0) } },
            gear: { [weak self] point in self?.gearMenu(target, at: point) },
            signIn: { [weak self] in self?.open(target.favorite) })
    }

    private func open(_ url: String) {
        let t = target
        dismiss(animated: false)
        t?.open(url)
    }

    /// Arc's gear on the Calendar card: Last fetch, Refresh, then Disable Live Calendar (Outlook's
    /// and Notion Calendar's turn off their own preview).
    private func gearMenu(_ target: Target, at point: CGPoint) {
        guard let panel else { return }
        let m = NSMenu()
        m.autoenablesItems = false
        MenuItems.add(m, CalendarPreview.lastFetch(calendarState(target)?.fetched, now: Date()), enabled: false) {}
        MenuItems.add(m, "Refresh") { [weak self] in self?.refreshCalendar(target) }
        m.addItem(.separator())
        MenuItems.add(m, SidebarTabPreview.card(for: target.favorite)?.turnOffTitle ?? "Disable Live Calendar") { [weak self] in
            self?.dismiss(animated: false)
            target.turnOff()
        }
        guard let view = panel.contentView else { return }
        // The menu holds the pointer: keep the card while it is up.
        closeWork?.cancel()
        m.popUp(positioning: nil, at: view.convert(point, from: nil), in: view)
        scheduleClose()
    }

    private func showIfReady() {
        guard wantsShow, panel == nil, let tile, let window = tile.window, let view = content() else { return }
        let p = PreviewPanel(content: view)
        let t = window.convertToScreen(tile.convert(tile.bounds, to: nil))
        if let list = target?.beside, list.window === window {
            // A pinned tab: right of the sidebar as Arc's folder preview is, level with the row,
            // kept inside the window.
            let side = window.convertToScreen(list.convert(list.bounds, to: nil))
            let height = p.cardFrame.height
            let top = max(t.maxY, window.frame.minY + FolderPreviewMetrics.windowInset + height)
            let x = window.sidebarSide.cardMinX(beside: side, gap: FolderPreviewMetrics.gapFromSidebar, width: p.cardFrame.width)
            p.place(cardTopLeft: NSPoint(x: x, y: top))
        } else {
            // Arc: the card's left edge 4 pt in from the tile's right edge, its top 3.5 pt above the tile's bottom.
            // With the sidebar on the right, its right edge 4 pt in from the tile's left one (#464).
            p.place(cardTopLeft: NSPoint(x: window.sidebarSide.cardMinX(beside: t, gap: -4, width: p.cardFrame.width), y: t.minY + 3.5))
        }
        window.addChildWindow(p, ordered: .above)
        p.open()
        panel = p
        let size = p.cardFrame.size
        CraLog.note("preview card shown: \(Int(size.width))x\(Int(size.height))\(target?.beside == nil ? "" : " pinned")")
    }

    /// cra://debug?previewFill (#992): the shown card's background colour, or "none".
    func debugFill(out: String? = nil) -> String { panel?.debugFill(out: out) ?? "none" }

    private func refreshPanel() {
        guard let panel, let view = content() else { return }
        panel.replace(view)
    }

    // MARK: Testing

    var isShown: Bool { panel != nil }

    /// cra://debug?gmailPreview=<unread>: the card for a sample inbox where Arc's 264 pt sidebar
    /// has its fourth favorite tile.
    func demoGmail(unread: Int, in window: NSWindow) {
        let now = Date()
        let mails = (0..<min(unread, 20)).map {
            GmailPreview.Mail(from: "Sender \($0 + 1)", subject: "Subject line \($0 + 1)", snippet: "The first lines of mail \($0 + 1), long enough to run onto a second line of the card.",
                              received: now.addingTimeInterval(-Double($0 + 1) * 2400))
        }
        let favorite = "https://mail.google.com/mail/u/0/"
        inbox[GmailPreview.feedURL(for: favorite)! + "|"] = GmailPreview.Inbox(unread: unread, mails: mails)
        demo(favorite, in: window)
    }

    /// cra://debug?calendarPreview=1: today's card with a meeting starting in 90 s and two
    /// overlapping events, as if fetched.
    func demoCalendar(in window: NSWindow) {
        let favorite = "https://calendar.google.com/calendar/u/0/r"
        let now = Date()
        let events = [
            CalendarPreview.Event(title: "Design review", start: now.addingTimeInterval(90), end: now.addingTimeInterval(90 + 1800),
                                  meetingURL: "https://meet.google.com/cra-demo"),
            CalendarPreview.Event(title: "Lunch", start: now.addingTimeInterval(7200), end: now.addingTimeInterval(9000)),
            CalendarPreview.Event(title: "Call with Ada", start: now.addingTimeInterval(7800), end: now.addingTimeInterval(9600),
                                  meetingURL: "https://zoom.us/j/1"),
        ]
        LiveCalendarClient.shared.setDemo(events, favorite: favorite, profilePath: nil)
        demo(favorite, in: window)
    }

    /// cra://debug?outlookPreview=mail|calendar|signedOut[&unread=n]: the Outlook card, as if read.
    func demoOutlook(_ which: String, unread: Int, in window: NSWindow) {
        let now = Date()
        let favorite = which == "calendar" ? "https://outlook.live.com/calendar/0/" : "https://outlook.live.com/mail/0/"
        let mails = (0..<min(unread, 20)).map {
            GmailPreview.Mail(from: "Sender \($0 + 1)", subject: "Subject line \($0 + 1)", snippet: "The first lines of mail \($0 + 1), long enough to run onto a second line of the card.",
                              received: now.addingTimeInterval(-Double($0 + 1) * 2400))
        }
        let events = [CalendarPreview.Event(title: "Standup", start: now.addingTimeInterval(90), end: now.addingTimeInterval(990),
                                            meetingURL: "https://teams.microsoft.com/l/meetup-join/cra-demo")]
        OutlookClient.shared.setDemo(which == "signedOut" ? .init(signedOut: true, fetched: now)
                                     : .init(inbox: GmailPreview.Inbox(unread: unread, mails: mails), events: events, fetched: now), favorite: favorite)
        demo(favorite, in: window)
    }

    /// cra://debug?notionCalendarPreview=1: a Notion Calendar favorite's card (Google's events), as if read.
    func demoNotionCalendar(in window: NSWindow) {
        let now = Date()
        LiveCalendarClient.shared.setDemo([CalendarPreview.Event(title: "Planning", start: now.addingTimeInterval(1800), end: now.addingTimeInterval(5400))],
                                          favorite: NotionCalendarPreview.googleCalendar, profilePath: nil)
        demo("https://calendar.notion.so/", in: window)
    }

    /// cra://debug?recentPages=<site>[&pages=<n>]: the site's card for n sample pages (0: Arc's
    /// empty line), as if from the history.
    func demoRecentPages(_ site: RecentPagesPreview.Site, count: Int, in window: NSWindow) {
        let now = Date()
        let favorite = switch site {
        case .linear: "https://linear.app/cra/"
        case .notion: "https://www.notion.so/cra/"
        case .figma: "https://www.figma.com/"
        case .confluence: "https://acme.atlassian.net/wiki/"
        }
        let pages = (0..<min(count, RecentPagesPreview.limit)).map {
            RecentPagesPreview.Page(title: "Recent page \($0 + 1) with a title long enough to be cut", url: favorite + "demo-\($0 + 1)",
                                    lastVisit: now.addingTimeInterval(-Double($0 + 1) * 1500))
        }
        demo(favorite, in: window, pages: pages)
    }

    private func demo(_ favorite: String, in window: NSWindow, pages: [RecentPagesPreview.Page] = []) {
        guard let content = window.contentView else { return }
        dismiss(animated: false)
        let anchor = NSView(frame: NSRect(x: 200, y: content.bounds.height - 44 - 47, width: 56, height: 47))
        content.addSubview(anchor)
        tile = anchor
        target = Target(favorite: favorite, profilePath: nil, open: { CraLog.note("preview opens \($0)") },
                        openNewTab: { CraLog.note("preview joins \($0)") }, recentPages: { pages })
        wantsShow = true
        showIfReady()
        anchor.removeFromSuperview()
        if panel == nil { CraLog.note("preview card shown: none") }
    }
}

@MainActor
extension FavoritePreviewCard.Target {
    /// The card for a favorite or pinned tab: its profile, Live Calendar's off switch, and its
    /// site's recent pages from the history (the one history_search reads) with their favicons.
    static func sidebarTab(_ id: UUID, url: String, store: SidebarStore, favicons: FaviconCache?, beside: NSView? = nil,
                           open: @escaping (String) -> Void, openNewTab: @escaping (String) -> Void) -> Self {
        var t = Self(favorite: url, profilePath: store.profilePath(item: id), open: open, openNewTab: openNewTab,
                     turnOff: { SidebarTabPreview.card(for: url)?.turnOff(&store.settings) })
        t.recentPages = { [weak store] in store.map { RecentPagesPreview.pages(for: url, history: Array($0.history.values)) } ?? [] }
        t.favicon = { [weak favicons] page in
            guard let favicons else { return nil }
            return favicons.image(for: page) ?? FaviconKey.key(for: page).flatMap { favicons.image(forKey: FaviconKey.siteKey(of: $0)) }
        }
        if beside != nil {
            t.pullRequest = { LiveFolderManager.shared.pullRequestItem(for: id) }
            t.checks = { LiveFolderManager.shared.checks(for: $0, tab: id) }
            t.reservesChecksSlot = { LiveFolderManager.shared.reservesChecksSlot(for: $0, tab: id) }
            t.fetchChecks = { LiveFolderManager.shared.fetchChecks(for: $0, tab: id) }
        }
        t.beside = beside
        return t
    }
}

// MARK: - Join reminder

/// Live Calendar's Show Next Meeting Link: from the chosen lead (Arc's default, two minutes
/// before) until the call ends, a card beside the Calendar favorite names the meeting with a Join
/// button and a close button (Arc's LiveCalendarReminder; its look isn't visible in Arc 1.172.1,
/// whose calendar no longer reads, so the card is Cra's, in the preview card's style).
@MainActor
final class MeetingReminder {
    static let shared = MeetingReminder()
    private var panel: PreviewPanel?
    private var shown: String?
    /// The tile the card hangs beside: only it changes or closes the card while it's on screen (#758).
    private weak var owner: NSView?

    /// In a visible window's current space: a Calendar favorite in another space's column isn't.
    private static func isOnScreen(_ tile: NSView) -> Bool {
        guard let window = tile.window, window.isVisible, !tile.isHiddenOrHasHiddenAncestor else { return false }
        return !tile.visibleRect.isEmpty
    }

    func update(tile: NSView, favorite: String?, events: [CalendarPreview.Event], timing: CalendarPreview.LinkTiming, join: @escaping (String) -> Void) {
        let meeting = favorite == nil ? nil : CalendarPreview.meetingToJoin(in: events, now: Date(), timing: timing,
                                                                            dismissed: LiveCalendarClient.shared.dismissed)
        let step = MeetingCardStep.next(shown: shown, ownerIsCaller: owner === tile, ownerOnScreen: owner.map(Self.isOnScreen) ?? false,
                                        callerOnScreen: Self.isOnScreen(tile), meeting: meeting.map(CalendarPreview.key))
        switch step {
        case .leave: return
        case .close: close(); return
        case .update, .show: break
        }
        guard let meeting, let url = meeting.meetingURL, let window = tile.window else { return }
        let view = AnyView(MeetingReminderView(event: meeting, now: Date(),
                                               join: { [weak self] in self?.close(); LiveCalendarClient.shared.dismiss(meeting); join(url) },
                                               dismiss: { [weak self] in self?.close(); LiveCalendarClient.shared.dismiss(meeting) }))
        if step == .update, let panel { panel.replace(view); return }
        close()
        let p = PreviewPanel(content: view)
        let t = window.convertToScreen(tile.convert(tile.bounds, to: nil))
        p.place(cardTopLeft: NSPoint(x: window.sidebarSide.cardMinX(beside: t, gap: -4, width: p.cardFrame.width), y: t.minY + 3.5))
        window.addChildWindow(p, ordered: .above)
        p.open()
        panel = p
        shown = CalendarPreview.key(meeting)
        owner = tile
        opened += 1
        CraLog.note("meeting link shown: \(meeting.title)")
    }

    func close() {
        panel?.close(animated: true)
        panel = nil
        shown = nil
        owner = nil
    }

    /// cra://debug?meetingCard (#758): "shown=<0|1> visible=<0|1> opened=<n>", n the cards put up so far.
    var debugState: String { "shown=\(shown == nil ? 0 : 1) visible=\(panel?.isVisible == true ? 1 : 0) opened=\(opened)" }
    private var opened = 0
}

private struct MeetingReminderView: View {
    let event: CalendarPreview.Event
    let now: Date
    let join: () -> Void
    let dismiss: () -> Void

    private var when: String {
        let s = Int(event.start.timeIntervalSince(now))
        if s <= 0 { return "Now · " + CalendarPreview.timeRange(event) }
        return "In \(max(1, Int(ceil(Double(s) / 60)))) min · " + CalendarPreview.timeRange(event)
    }

    var body: some View {
        CardStyle.card(
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(CardStyle.text).lineLimit(1)
                    Text(when).font(.system(size: 11)).foregroundStyle(CardStyle.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Join").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(CalendarPreviewView.nowColor))
                    .foregroundStyle(.black.opacity(0.85))
                    .contentShape(Capsule())
                    .onTapGesture(perform: join)
                    .accessibilityAddTraits(.isButton)
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(CardStyle.secondary)
                    .frame(width: 18, height: 18).contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .accessibilityLabel("Dismiss")
                    .accessibilityAddTraits(.isButton)
            }
            .padding(.horizontal, FavoritePreviewMetrics.inset).padding(.vertical, 10)
            .frame(width: FavoritePreviewMetrics.width))
    }
}

// MARK: - Panel

/// The card's window: no key, no title, the card inset by room for its shadow; it scales and
/// fades as Arc's does (the window's own shadow couldn't follow the scale, so the card draws one).
private final class PreviewPanel: NSPanel {
    static let margin: CGFloat = 24
    private let card = NSView()
    private var host: NSHostingView<AnyView>

    init(content: AnyView) {
        host = FirstMouseHostingView(rootView: content)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        acceptsMouseMovedEvents = true
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        let root = TrackingView()
        root.wantsLayer = true
        contentView = root
        card.wantsLayer = true
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.35
        card.layer?.shadowRadius = 10
        card.layer?.shadowOffset = CGSize(width: 0, height: -4)
        root.addSubview(card)
        card.addSubview(host)
        fit()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The card on screen (the window is larger, for the shadow).
    var cardFrame: NSRect { frame.insetBy(dx: Self.margin, dy: Self.margin) }

    /// cra://debug?previewFill (#992): the card's colour as drawn, as #RRGGBB, 5 pt below its top three quarters of
    /// the way across, where every card shows only its background.
    var debugFill: String { debugFill(out: nil) }

    /// `out`: also saves the card as drawn there, as a PNG.
    func debugFill(out: String?) -> String {
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return "none" }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let out { try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
        let scale = CGFloat(rep.pixelsWide) / max(host.bounds.width, 1)
        guard let c = rep.colorAt(x: Int(host.bounds.width * 0.75 * scale), y: Int(5 * scale))?.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }

    private func fit() {
        let size = host.fittingSize
        let m = Self.margin
        setContentSize(NSSize(width: size.width + 2 * m, height: size.height + 2 * m))
        card.frame = NSRect(x: m, y: m, width: size.width, height: size.height)
        host.frame = card.bounds
        card.layer?.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        (contentView as? TrackingView)?.cardRect = card.frame
    }

    func place(cardTopLeft p: NSPoint) {
        setFrameTopLeftPoint(NSPoint(x: p.x - Self.margin, y: p.y + Self.margin))
    }

    func replace(_ view: AnyView) {
        let top = NSPoint(x: frame.minX, y: frame.maxY)
        host.rootView = view
        fit()
        setFrameTopLeftPoint(top)
    }

    /// Arc's opening: from about 80 % about a point near the tile, fading in, some 4 frames. A card that hangs
    /// from a window goes right above it: ordered to the front, it took a browser window in the background over
    /// the app in use with it (#758).
    func open() {
        if let parent { order(.above, relativeTo: parent.windowNumber) } else { orderFront(nil) }
        guard let layer = card.layer else { return }
        setAnchor(layer)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        var animations: [CAAnimation] = [fade]
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = FavoritePreviewMotion.openScale
            grow.toValue = 1
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = FavoritePreviewMotion.openDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "open")
    }

    func close(animated: Bool) {
        parent?.removeChildWindow(self)
        guard animated, let layer = card.layer else { orderOut(nil); return }
        setAnchor(layer)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.orderOut(nil) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : FavoritePreviewMotion.closeScale
        let group = CAAnimationGroup()
        group.animations = [fade, shrink]
        group.duration = FavoritePreviewMotion.closeDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        layer.add(group, forKey: "close")
        CATransaction.commit()
    }

    /// The scale's fixed point: a third of the way in, near the top (measured from Arc's frames).
    private func setAnchor(_ layer: CALayer) {
        let anchor = CGPoint(x: 0.33, y: 0.86)
        let f = card.frame
        layer.anchorPoint = anchor
        layer.position = CGPoint(x: f.minX + anchor.x * f.width, y: f.minY + anchor.y * f.height)
    }
}

/// Clicks in the card act at once, though its window never becomes key (Arc's
/// HostingViewAcceptingFirstMouse).
private final class FirstMouseHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Tells the card's controller when the pointer comes onto the card and leaves it.
private final class TrackingView: NSView {
    var cardRect: NSRect = .zero { didSet { updateTrackingAreas() } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: cardRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { MainActor.assumeIsolated { FavoritePreviewCard.shared.pointerEnteredCard() } }
    override func mouseExited(with event: NSEvent) { MainActor.assumeIsolated { FavoritePreviewCard.shared.pointerLeftCard() } }
}

// MARK: - Views

/// The card's colours for the Mac's appearance: Arc's light card in Light mode, its dark one in Dark (CraCore
/// FavoritePreviewTones, #992). Read when the card's views are made, which is each time it shows.
private enum CardStyle {
    static var tones: FavoritePreviewTones { FavoritePreviewTones(dark: SystemAppearance.shared.isDark) }
    static func color(_ i: FavoritePreviewTones.Ink) -> Color { Color(.sRGB, red: i.rgb.r, green: i.rgb.g, blue: i.rgb.b, opacity: i.alpha) }
    static var fill: Color { color(tones.fill) }
    static var edge: Color { color(tones.edge) }
    static var line: Color { color(tones.line) }
    static var text: Color { color(tones.text) }
    static var secondary: Color { color(tones.secondary) }
    static var hover: Color { color(tones.hover) }
    static var muted: Color { color(tones.muted) }

    static func card<V: View>(_ v: V) -> some View {
        v.background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(edge, lineWidth: 1))
    }
}

/// A card for a preview whose site isn't signed in: a line and Sign In, which opens the tab.
private struct SignInCard: View {
    let text: String
    let signIn: () -> Void

    var body: some View {
        CardStyle.card(
            VStack(spacing: 8) {
                Text(text).font(.system(size: 13)).multilineTextAlignment(.center).foregroundStyle(CardStyle.muted)
                Button("Sign In", action: signIn).buttonStyle(.borderedProminent).controlSize(.small)
            }
            .padding(.vertical, 14).padding(.horizontal, 16)
            .frame(width: FavoritePreviewMetrics.width))
    }
}

/// Arc's round buttons at the card's bottom right: 32 pt, dark with a light rim (＋), or lighter (gear).
private struct RoundButton: View {
    let symbol: String
    var light = false
    var label: String
    let run: (CGPoint) -> Void
    @State private var hovered = false

    var body: some View {
        GeometryReader { g in
            let t = CardStyle.tones
            Circle()
                .fill(CardStyle.color(light ? (hovered ? t.gearHover : t.gear) : (hovered ? t.plusHover : t.plus)))
                .overlay(Circle().strokeBorder(CardStyle.color(light ? t.gearRing : t.plusRing), lineWidth: 1))
                .overlay(Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(CardStyle.color(t.glyph)))
                .shadow(color: .black.opacity(t.buttonShadow), radius: 4, y: 1)
                .contentShape(Circle())
                .onHover { hovered = $0 }
                .onTapGesture {
                    let f = g.frame(in: .global)
                    run(CGPoint(x: f.midX, y: f.maxY))
                }
        }
        .frame(width: FavoritePreviewMetrics.buttonSize, height: FavoritePreviewMetrics.buttonSize)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }
}

private struct GmailPreviewView: View {
    let inbox: GmailPreview.Inbox
    let now: Date
    let open: (String) -> Void
    let compose: () -> Void

    var body: some View {
        if inbox.mails.isEmpty { empty } else { list }
    }

    /// Arc's "exhale" card (docs/screenshots/arc-gmail-preview-empty.png): 240 pt wide, the line
    /// centred 23.5 pt down, the leaf 38.5 pt, the card 62.5 pt tall.
    private var empty: some View {
        CardStyle.card(
            VStack(spacing: -2) {
                Text(GmailPreview.emptyText).font(.system(size: 13)).multilineTextAlignment(.center)
                Text("🍃").font(.system(size: 14))
            }
            .foregroundStyle(CardStyle.muted)
            .padding(.vertical, 15.5).padding(.horizontal, 16)
            .frame(width: 240))
    }

    private var list: some View {
        let rowStep = FavoritePreviewMetrics.mailRowHeight + 1
        let height = min(CGFloat(inbox.mails.count) * rowStep - 1, FavoritePreviewMetrics.maxHeight)
        return CardStyle.card(
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(inbox.mails.enumerated()), id: \.offset) { i, mail in
                            if i > 0 { Rectangle().fill(CardStyle.line).frame(height: 1) }
                            MailRow(mail: mail, now: now) { mail.link.map(open) }
                        }
                    }
                }
                RoundButton(symbol: "plus", label: "New Email") { _ in compose() }
                    .padding(FavoritePreviewMetrics.buttonInset)
            }
            .frame(width: FavoritePreviewMetrics.width, height: height))
    }
}

/// Recent pages on Linear, Notion, Figma or Confluence (GitHub #376). Arc's card for these isn't
/// visible without accounts on those sites, so the list is Cra's in the Gmail card's style: a row
/// per page with its favicon, tidy title and how long ago you were there, a ＋ for a new page, and
/// Arc's own line when the history has none.
private struct RecentPagesPreviewView: View {
    let site: RecentPagesPreview.Site
    let pages: [RecentPagesPreview.Page]
    let now: Date
    let favicon: (String) -> NSImage?
    let open: (String) -> Void
    let new: () -> Void

    var body: some View {
        if pages.isEmpty { empty } else { list }
    }

    /// Arc's empty line, in the Gmail card's empty card.
    private var empty: some View {
        CardStyle.card(
            Text(site.emptyText).font(.system(size: 13)).multilineTextAlignment(.center)
                .foregroundStyle(CardStyle.muted)
                .padding(.vertical, 15.5).padding(.horizontal, 16)
                .frame(width: 240))
    }

    private var list: some View {
        let rowStep = FavoritePreviewMetrics.pageRowHeight + 1
        // Room under the last row for the ＋, so it never sits on a row's time.
        let room = FavoritePreviewMetrics.buttonSize + FavoritePreviewMetrics.buttonInset
        let height = min(CGFloat(pages.count) * rowStep - 1 + room, FavoritePreviewMetrics.maxHeight)
        return CardStyle.card(
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { i, page in
                            if i > 0 { Rectangle().fill(CardStyle.line).frame(height: 1) }
                            PageRow(page: page, now: now, icon: favicon(page.url)) { open(page.url) }
                        }
                        Color.clear.frame(height: room)
                    }
                }
                RoundButton(symbol: "plus", label: site.newLabel) { _ in new() }
                    .help(site.newLabel)
                    .padding(FavoritePreviewMetrics.buttonInset)
            }
            .frame(width: FavoritePreviewMetrics.width, height: height))
    }
}

/// A recent page: favicon, title and age on one line, 11 pt in, lit like a mail row under the pointer.
private struct PageRow: View {
    let page: RecentPagesPreview.Page
    let now: Date
    let icon: NSImage?
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let icon { Image(nsImage: icon).resizable().interpolation(.high) } else {
                    Image(systemName: "doc.text").resizable().scaledToFit().foregroundStyle(CardStyle.secondary)
                }
            }
            .frame(width: 16, height: 16)
            Text(page.title).font(.system(size: 13)).foregroundStyle(CardStyle.text).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(GmailPreview.age(of: page.lastVisit, now: now)).font(.system(size: 12)).foregroundStyle(CardStyle.secondary)
        }
        .padding(.horizontal, FavoritePreviewMetrics.inset)
        .frame(maxWidth: .infinity, minHeight: FavoritePreviewMetrics.pageRowHeight, maxHeight: FavoritePreviewMetrics.pageRowHeight)
        .background {
            if hovered {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(CardStyle.hover).padding(FavoritePreviewMetrics.hoverInset)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: open)
        .help(page.url)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Arc's mail row: sender and age, the subject, two lines of the mail, 11 pt in.
private struct MailRow: View {
    let mail: GmailPreview.Mail
    let now: Date
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(mail.from).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let r = mail.received { Text(GmailPreview.age(of: r, now: now)).font(.system(size: 13)) }
            }
            .foregroundStyle(CardStyle.text)
            Text(mail.subject).font(.system(size: 13)).foregroundStyle(CardStyle.text).lineLimit(1)
            Text(mail.snippet).font(.system(size: 12)).foregroundStyle(CardStyle.secondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, FavoritePreviewMetrics.inset)
        .padding(.top, 8.5)
        .frame(maxWidth: .infinity, minHeight: FavoritePreviewMetrics.mailRowHeight, maxHeight: FavoritePreviewMetrics.mailRowHeight, alignment: .topLeading)
        .background {
            if hovered {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(CardStyle.hover).padding(FavoritePreviewMetrics.hoverInset)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Arc's Calendar card: today from the current hour, an hour per 42 pt with its label at the top
/// left, a cream now line with a dot, the events in columns where they overlap, and the gear and
/// ＋ at the bottom right.
struct CalendarPreviewView: View {
    struct Actions {
        var open: (String) -> Void
        var join: (String) -> Void
        var newEvent: () -> Void
        var gear: (CGPoint) -> Void
        var signIn: () -> Void
    }

    let state: LiveCalendarClient.State
    let now: Date
    /// Whose sign-in the signed-out card asks for.
    var service = "Google Calendar"
    let actions: Actions

    static let nowColor = Color(red: 1, green: 0.94, blue: 0.78)

    var body: some View {
        if state.signedOut { signIn } else { timeline }
    }

    /// Arc's CalendarPreviewLoginView: a sign-in, in the card's style.
    private var signIn: some View {
        CardStyle.card(
            VStack(spacing: 8) {
                Text("Sign in to \(service) to see today's meetings here.")
                    .font(.system(size: 13)).multilineTextAlignment(.center).foregroundStyle(CardStyle.muted)
                Button("Sign In", action: actions.signIn).buttonStyle(.borderedProminent).controlSize(.small)
            }
            .padding(.vertical, 14).padding(.horizontal, 16)
            .frame(width: FavoritePreviewMetrics.width))
    }

    private var timeline: some View {
        let hour = FavoritePreviewMetrics.hourHeight
        let placed = CalendarPreview.layout(state.events, day: now, hourHeight: hour)
        return CardStyle.card(
            ZStack(alignment: .bottomTrailing) {
                ScrollViewReader { scroller in
                    ScrollView(.vertical, showsIndicators: false) {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ForEach(0..<24, id: \.self) { h in
                                    VStack(alignment: .leading, spacing: 0) {
                                        Rectangle().fill(CardStyle.line).frame(height: 1)
                                        Text(CalendarPreview.hourLabel(h)).font(.system(size: 11)).foregroundStyle(CardStyle.secondary)
                                            .padding(.leading, 5).padding(.top, 3)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(height: hour)
                                    .id(h)
                                }
                            }
                            GeometryReader { g in
                                let width = g.size.width - FavoritePreviewMetrics.eventsLeft - FavoritePreviewMetrics.eventsRight
                                // The now line under the events, so it never runs through a title; its dot stays clear of them.
                                nowLine(width: g.size.width).offset(y: nowY(hour) - 3)
                                ForEach(Array(placed.enumerated()), id: \.offset) { _, p in
                                    let w = width / CGFloat(p.columns)
                                    EventBlock(event: p.event, now: now, compact: p.height < 30, join: actions.join, open: actions.open)
                                        .frame(width: max(0, w - 2), height: max(0, p.height - 2), alignment: .topLeading)
                                        .clipped()
                                        .offset(x: FavoritePreviewMetrics.eventsLeft + CGFloat(p.column) * w, y: p.top + 1)
                                }
                            }
                        }
                        .frame(height: 24 * hour)
                        .background(GeometryReader { _ in Color.clear.onAppear { scrollToNow(scroller) } })
                    }
                }
                HStack(spacing: FavoritePreviewMetrics.buttonGap) {
                    RoundButton(symbol: "gearshape.fill", light: true, label: "Calendar Settings", run: actions.gear)
                    RoundButton(symbol: "plus", label: "New Event") { _ in actions.newEvent() }
                }
                .padding(FavoritePreviewMetrics.buttonInset)
            }
            .frame(width: FavoritePreviewMetrics.width, height: FavoritePreviewMetrics.calendarHeight))
    }

    private func nowY(_ hour: CGFloat) -> CGFloat {
        CGFloat(now.timeIntervalSince(Calendar.current.startOfDay(for: now)) / 3600) * hour
    }

    private func nowLine(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Circle().fill(CardStyle.color(CardStyle.tones.now)).frame(width: 6, height: 6)
            Rectangle().fill(CardStyle.color(CardStyle.tones.now)).frame(height: 1.5)
        }
        .padding(.leading, FavoritePreviewMetrics.eventsLeft - 3)
        .padding(.trailing, FavoritePreviewMetrics.eventsRight)
        .frame(width: width, height: 6)
    }

    /// The current hour's line 13 pt under the card's top, as Arc opens it.
    private func scrollToNow(_ scroller: ScrollViewProxy) {
        let h = Calendar.current.component(.hour, from: now)
        let anchor = UnitPoint(x: 0, y: 13 / FavoritePreviewMetrics.calendarHeight)
        DispatchQueue.main.async { scroller.scrollTo(h, anchor: anchor) }
    }
}

/// An event on the timeline: its title and time; a call has a Join button.
private struct EventBlock: View {
    let event: CalendarPreview.Event
    let now: Date
    /// Under half an hour: the title and start on one line.
    let compact: Bool
    let join: (String) -> Void
    let open: (String) -> Void
    @State private var hovered = false

    var body: some View {
        let past = event.end.isAtOrBefore(now)
        HStack(alignment: compact ? .center : .top, spacing: 4) {
            if compact {
                (Text(event.title).font(.system(size: 11, weight: .semibold))
                    + Text("  " + CalendarPreview.timeRange(event)).font(.system(size: 10)).foregroundColor(CardStyle.color(CardStyle.tones.eventTime)))
                    .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(CalendarPreview.timeRange(event)).font(.system(size: 10)).foregroundStyle(CardStyle.color(CardStyle.tones.eventTime)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let url = event.meetingURL, !past {
                Text("Join").font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6).padding(.vertical, compact ? 0 : 2)
                    .background(Capsule().fill(CalendarPreviewView.nowColor))
                    .foregroundStyle(.black.opacity(0.85))
                    .contentShape(Capsule())
                    .onTapGesture { join(url) }
                    .accessibilityAddTraits(.isButton)
            }
        }
        .foregroundStyle(CardStyle.text)
        .padding(.horizontal, 5).padding(.vertical, compact ? 0 : 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
        // Opaque, over the hour lines and the now line.
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(CardStyle.color(hovered ? CardStyle.tones.eventHover : CardStyle.tones.event)))
        .opacity(past ? 0.55 : 1)
        .clipped()
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { event.link.map(open) }
        .accessibilityElement(children: .combine)
    }
}

/// Snapshot first, checks when available, in the existing Previews chrome.
private struct PullRequestPreviewView: View {
    let card: PullRequestPreview.Card
    let reservesChecksSlot: Bool
    let open: () -> Void
    @State private var hovered = false

    private let green = Color(red: 63 / 255, green: 185 / 255, blue: 80 / 255)
    private let red = Color(red: 248 / 255, green: 81 / 255, blue: 73 / 255)
    private let amber = Color(red: 210 / 255, green: 153 / 255, blue: 34 / 255)

    private var meta: String {
        (["\(card.repo)#\(card.number)"] + [card.author, card.age.map { "Updated " + $0 }].compactMap { $0 }).joined(separator: " · ")
    }

    var body: some View {
        CardStyle.card(
            HStack(alignment: .top, spacing: 8) {
                PullRequestGlyph(draft: card.draft)
                    .fill(card.draft ? CardStyle.secondary : green)
                    .frame(width: 14, height: 14)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 7) {
                    Text(card.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(CardStyle.text)
                        .lineLimit(3).truncationMode(.tail)
                    Text(meta).font(.system(size: 12)).foregroundStyle(CardStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if card.showsStatusRow(reservingChecks: reservesChecksSlot) {
                        FlowRow(spacing: 8) {
                            if card.draft { status("circle.fill", "Draft", dot: true) }
                            // Keep the snapshot's status items in place when checks arrive.
                            if reservesChecksSlot {
                                ZStack(alignment: .leading) {
                                    status("checkmark", "00/00").hidden()
                                    if let checks = card.checks {
                                        status(checks.state == .passed ? "checkmark" : checks.state == .failed ? "xmark" : "circle.fill",
                                               "\(checks.passed)/\(checks.total)",
                                               color: checks.state == .passed ? green : checks.state == .failed ? red : amber,
                                               dot: checks.state == .pending)
                                    }
                                }
                            }
                            if let count = card.commentCount { status("bubble.left", "\(count)") }
                            if let tasks = card.tasks { status("checklist", "\(tasks.done)/\(tasks.total)") }
                        }
                    }
                    ForEach(Array(card.failing.enumerated()), id: \.offset) { _, name in
                        HStack(spacing: 5) {
                            Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(red)
                            Text(name).lineLimit(1).truncationMode(.tail)
                        }
                        .font(.system(size: 12)).foregroundStyle(CardStyle.secondary)
                    }
                    if card.extraFailing > 0 {
                        Text("and \(card.extraFailing) more").font(.system(size: 12)).foregroundStyle(CardStyle.secondary)
                    }
                    if !card.labels.isEmpty {
                        FlowRow(spacing: 5) {
                            ForEach(Array(card.labels.enumerated()), id: \.offset) { _, label in
                                let color = label.color.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? CardStyle.secondary
                                let textColor = label.textColor.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? CardStyle.secondary
                                Text(label.name).font(.system(size: 11, weight: .medium)).foregroundStyle(textColor)
                                    .lineLimit(1).truncationMode(.tail)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .frame(maxWidth: FavoritePreviewMetrics.width - 2 * FavoritePreviewMetrics.inset - 24)
                                    .background(Capsule().fill(color.opacity(0.18)))
                                    .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 1))
                            }
                            if card.extraLabels > 0 {
                                Text("+\(card.extraLabels)").font(.system(size: 11)).foregroundStyle(CardStyle.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(FavoritePreviewMetrics.inset)
            .frame(width: FavoritePreviewMetrics.width, alignment: .leading)
            .background(hovered ? CardStyle.hover : .clear)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton))
    }

    private func status(_ icon: String, _ text: String, color: Color = CardStyle.secondary, dot: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: dot ? 7 : 12)).foregroundStyle(color)
            Text(text).foregroundStyle(CardStyle.text)
        }
        .font(.system(size: 12))
    }
}

// GitHub Octicons git-pull-request(-draft)-16 SVG outlines: github.com/primer/octicons, MIT licence.
private struct PullRequestGlyph: Shape {
    let draft: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func circle(_ x: Double, _ y: Double, _ radius: Double, hole: Bool = false) {
            path.move(to: CGPoint(x: x + radius, y: y))
            path.addArc(center: CGPoint(x: x, y: y), radius: radius,
                        startAngle: .degrees(0), endAngle: .degrees(hole ? -360 : 360), clockwise: hole)
            path.closeSubpath()
        }
        let left = draft ? 3.25 : 3.75
        for (x, y) in [(left, 3.25), (left, 12.75), (12.75, 12.75)] {
            circle(x, y, 2.25)
            circle(x, y, 0.75, hole: true)
        }
        path.addRect(CGRect(x: left - 0.75, y: 5.372, width: 1.5, height: 5.256))
        if draft {
            circle(12.75, 7.5, 1.25)
            circle(12.75, 3.25, 1.25)
        } else {
            path.move(to: CGPoint(x: 7.177, y: 3.073))
            path.addLine(to: CGPoint(x: 9.573, y: 0.677))
            path.addCurve(to: CGPoint(x: 10, y: 0.854), control1: CGPoint(x: 9.731, y: 0.519), control2: CGPoint(x: 10, y: 0.631))
            path.addLine(to: CGPoint(x: 10, y: 2.5))
            path.addLine(to: CGPoint(x: 11, y: 2.5))
            path.addCurve(to: CGPoint(x: 13.5, y: 5), control1: CGPoint(x: 12.381, y: 2.5), control2: CGPoint(x: 13.5, y: 3.619))
            path.addLine(to: CGPoint(x: 13.5, y: 10.628))
            path.addLine(to: CGPoint(x: 12, y: 10.628))
            path.addLine(to: CGPoint(x: 12, y: 5))
            path.addCurve(to: CGPoint(x: 11, y: 4), control1: CGPoint(x: 12, y: 4.448), control2: CGPoint(x: 11.552, y: 4))
            path.addLine(to: CGPoint(x: 10, y: 4))
            path.addLine(to: CGPoint(x: 10, y: 5.646))
            path.addCurve(to: CGPoint(x: 9.573, y: 5.823), control1: CGPoint(x: 10, y: 5.869), control2: CGPoint(x: 9.731, y: 5.981))
            path.addLine(to: CGPoint(x: 7.177, y: 3.427))
            path.addCurve(to: CGPoint(x: 7.177, y: 3.073), control1: CGPoint(x: 7.079, y: 3.329), control2: CGPoint(x: 7.079, y: 3.171))
            path.closeSubpath()
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}
