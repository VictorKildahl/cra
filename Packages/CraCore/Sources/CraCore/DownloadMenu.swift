import Foundation

/// The context menu of a download row, the same in the tray over the Library button and on
/// Library ▸ Downloads (#272). Arc 1.172's "Download Context Menu" (ContextMenus, read from its
/// binary on 9 Nov 2026): Open %@, Copy %@, Show in Finder, a separator, Cancel Download, a
/// separator, Hide from Arc, Move to Trash. %@ is the file's kind (`Kind`), or else its extension
/// as it is ("Open txt"). Pause Download and Resume Download are Cra's: Arc has a paused row
/// ("Paused") but no item that pauses one.
public enum DownloadMenu {
    public enum Action: Equatable, Sendable {
        case open, copy, showInFinder, pause, resume, cancel, hide, moveToTrash
    }

    /// The kinds Arc names a file by (ARCFoundationBase's URL+DownloadDestination), tested in
    /// this order: a zip is an archive too, and Arc says "Zip Archive".
    public enum Kind: CaseIterable, Equatable, Sendable {
        case image, diskImage, pdf, movie, audio, zip, archive

        private static var archiveName: String {
            let key = L10n.key("Archive file type")
            return L10n.hasTranslation(forKey: key) ? L10n.lookup(key) : L10n.tr("Archive")
        }

        public var name: String {
            switch self {
            case .image: L10n.tr("Image")
            case .diskImage: L10n.tr("Disk Image")
            case .pdf: "PDF"
            case .movie: L10n.tr("Movie")
            case .audio: L10n.tr("Audio")
            case .zip: L10n.tr("Zip Archive")
            case .archive: Self.archiveName
            }
        }

        /// The first kind the file's type conforms to (the app asks UTType).
        public static func first(where conforms: (Kind) -> Bool) -> Kind? { allCases.first(where: conforms) }
    }

    /// The menu's groups, a separator between two. A finished file can be opened, copied, shown,
    /// hidden from the list or trashed; a running or paused one shown (once its file exists),
    /// paused or resumed and cancelled; a failed or cancelled one only hidden.
    public static func sections(for row: DownloadList.Listed, fileExists: (String) -> Bool) -> [[Action]] {
        switch row {
        case .finished(let e):
            guard fileExists(e.path) else { return [[.hide]] }
            return [[.open, .copy, .showInFinder], [.hide, .moveToTrash]]
        case .live(let l):
            guard l.running else { return [[.hide]] }
            let show: [[Action]] = !l.path.isEmpty && fileExists(l.path) ? [[.showInFinder]] : []
            return show + [[l.paused ? .resume : .pause, .cancel]]
        }
    }

    public static func title(_ action: Action, kind: Kind?, fileName: String) -> String {
        let noun = kind?.name ?? { let ext = (fileName as NSString).pathExtension; return ext.isEmpty ? L10n.tr("File") : ext }()
        switch action {
        case .open: return L10n.tr("Open \(noun)")
        case .copy: return L10n.tr("Copy \(noun)")
        case .showInFinder: return L10n.tr("Show in Finder")
        case .pause: return L10n.tr("Pause Download")
        case .resume: return L10n.tr("Resume Download")
        case .cancel: return L10n.tr("Cancel Download")
        case .hide: return L10n.tr("Hide from Cra")
        case .moveToTrash: return L10n.tr("Move to Trash")
        }
    }
}

/// Asked before Cra quits. Arc 1.172 asks "Downloads in progress" while one runs ("There are
/// downloads in progress. Closing the application will cancel them.", Keep browsing / Close Arc),
/// in place of its usual "Quit Arc?" (#272). A restart into an update or another page engine asks
/// neither: the update's own Install and Relaunch asks about downloads before it starts.
///
/// "Quit Cra?" (Warn before quitting, on by default as in Arc, #1999) guards ⌘Q and Cra ▸ Quit, the quit a person can
/// press by mistake. A quit Apple Event (logout, restart, the Dock's Quit, a script, a newer copy replacing this one)
/// and the menu bar item's Quit, the deliberate way out of the menu bar, don't ask it: with the setting on for
/// everyone, a logout would otherwise stop at the question.
public enum QuitPrompt: Equatable, Sendable {
    case none
    /// Settings ▸ Warn before quitting.
    case confirmQuit
    case downloadsInProgress

    public static func on(source: MenuBarMode.QuitSource, downloadsRunning: Bool, warnBeforeQuitting: Bool) -> QuitPrompt {
        guard source != .relaunch, source != .agentsDone else { return .none }
        if downloadsRunning { return .downloadsInProgress }
        return warnBeforeQuitting && source == .appMenu ? .confirmQuit : .none
    }

    /// What a quit that leaves Cra running for the installed sites' apps (MenuBarMode.stayForApps, #2334) asks first. To
    /// the person it is a quit, so ⌘Q asks as Warn before quitting says. Downloads go on in the Cra that stays, except an
    /// incognito window's: they end with its session, so those are asked about. A Cra an agent's bridge opened is hidden
    /// and never asks.
    public static func beforeStayingForApps(source: MenuBarMode.QuitSource, incognitoDownloadsRunning: Bool,
                                            warnBeforeQuitting: Bool) -> QuitPrompt {
        on(source: source, downloadsRunning: incognitoDownloadsRunning, warnBeforeQuitting: warnBeforeQuitting)
    }

    /// The key that answers this question with Quit while it shows: ⌘Q again, as Arc's "Quit Arc?" takes it (Arc 1.17x,
    /// 20 Dec 2026), so ⌘Q twice quits. "Downloads in progress" waits for its answer.
    public var quitKey: KeyChord? {
        self == .confirmQuit ? KeyChord(key: "q", modifiers: KeyChord.Modifiers.command.rawValue) : nil
    }
}

/// One quit at a time (#426). Once a quit is asked about, more requests are part of it. macOS
/// can send quit events while "Quit Cra?" is open (a restart). Chromium's own exit sends a
/// terminate once Cra starts closing its pages. Neither asks again. A quit that doesn't happen
/// (Cancel, Cra staying in the menu bar, a page's "Leave site?" ▸ Stay) lets the next one ask.
public struct QuitRequests: Equatable, Sendable {
    private enum Phase: Equatable, Sendable { case idle, asking, quitting }
    private var phase = Phase.idle

    public init() {}

    public enum Request: Equatable, Sendable {
        /// A new quit: ask, then quit or stay.
        case new
        /// "Quit Cra?" (or "Downloads in progress") is open and answers this one too.
        case asking
        /// Already quitting: go on without asking or saving again.
        case quitting
    }

    /// A terminate request, and what it is part of.
    public mutating func begin() -> Request {
        switch phase {
        case .asking: return .asking
        case .quitting: return .quitting
        case .idle:
            phase = .asking
            return .new
        }
    }

    /// How the question (or no question) came out: quitting, or staying.
    public mutating func answered(quit: Bool) { phase = quit ? .quitting : .idle }

    /// Chromium stopped the quit under way (a page's "Leave site?" ▸ Stay).
    public mutating func cancelled() { phase = .idle }
}
