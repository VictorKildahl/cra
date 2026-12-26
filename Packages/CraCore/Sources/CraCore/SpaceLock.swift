import Foundation

/// A locked space (Discussion #929, not in Arc): its name and icon stay in sight, its tabs and pages only show after Touch ID
/// or the Mac's password. It hides the space from someone at this Mac and encrypts nothing.
public enum SpaceLock {
    public enum State: Equatable, Sendable {
        /// Never locked, or its lock removed.
        case off
        /// It has a lock and is open until it locks again.
        case open
        case locked
    }

    /// What macOS says before it asks for Touch ID or the password.
    public enum Check: Equatable, Sendable {
        case canAsk
        /// The account has no password, so macOS has nothing to ask for.
        case noPassword
        case failed
    }

    /// Whether Lock Space is offered: never when nothing could open the space again.
    public static func canLock(_ check: Check) -> Bool { check == .canAsk }

    /// Whether a locked space opens without a prompt. Taking the account's password away needs that password, so a Mac
    /// without one opens the space rather than keeping its owner out.
    public static func opensUnasked(_ check: Check) -> Bool { check == .noPassword }

    /// The lock two synced Macs end up with: the side that changed it since `base` wins. An older Cra drops the field, so nil
    /// from the other Mac says nothing and never takes a lock off; Remove Space Lock saves false. With no base to compare (nil),
    /// a lock on either Mac stays: the password opens it, while a lost lock would show the space.
    public static func merged(base: Space?, local: Space, remote: Space) -> Bool? {
        guard let base else { return local.isLockable || remote.isLockable ? true : remote.locked ?? local.locked }
        return local.locked != base.locked ? local.locked : remote.locked ?? local.locked
    }
}

/// The lock's two commands, in the Spaces menu, the command bar and Settings ▸ Shortcuts. They act on the space in front.
public enum SpaceLockCommand {
    /// Locks the space, and opens it again: one row, and one key, that says what it will do.
    public static let toggle = "lockSpace"
    public static let remove = "removeSpaceLock"

    /// What the command `id` is called while the space in front is `state`, in English; `name` for every other command.
    public static func name(_ id: String, name: String, state: SpaceLock.State) -> String {
        switch (id, state) {
        case (toggle, .off): L10n.key("Lock Space…")
        case (toggle, .open): L10n.key("Lock Space Now")
        case (toggle, .locked): L10n.key("Unlock Space…")
        case (remove, .locked): L10n.key("Remove Space Lock…")
        case (remove, _): L10n.key("Remove Space Lock")
        default: name
        }
    }

    /// What puts something in the space in front, or changes its profile: nothing of it would show behind the lock.
    public static let waitForUnlock: Set<String> = ["newFolder", "newEasel", NewDocumentApp.commandID, "changeProfile"]

    /// Whether the command `id` is offered: neither in an Incognito or Blank Window (`standalone`), whose space takes no
    /// lock, and Remove Space Lock only with a lock to remove. A locked space takes nothing new (`waitForUnlock`).
    public static func offers(_ id: String, state: SpaceLock.State, standalone: Bool) -> Bool {
        switch id {
        case toggle: !standalone
        case remove: !standalone && state != .off
        case _ where waitForUnlock.contains(id): standalone || state != .locked
        default: true
        }
    }
}

public extension Space {
    /// It has a lock, whether or not it is open now.
    var isLockable: Bool { locked == true }
}

/// Which locked spaces are open now, and when they lock again. Never saved: every space with a lock starts locked.
public struct SpaceLockSession: Equatable, Sendable {
    /// How long a space may be out of front before it locks again, whether Cra is in use or not.
    public static let awayLimit: TimeInterval = 15 * 60

    /// The open ones, with when each was last in front.
    private var lastInFront: [UUID: Date] = [:]
    /// The space in the window in use, nil while another app is.
    public private(set) var front: UUID?

    public init() {}

    public var open: Set<UUID> { Set(lastInFront.keys) }

    public func state(of space: Space) -> SpaceLock.State {
        guard space.isLockable else { return .off }
        return lastInFront[space.id] == nil ? .locked : .open
    }

    public mutating func unlock(_ id: UUID, at now: Date) { lastInFront[id] = now }

    public mutating func lock(_ id: UUID) { lastInFront[id] = nil }

    /// The Mac slept or its screen locked.
    public mutating func lockAll() { lastInFront = [:] }

    /// The space in front changed. One that was away too long locks first, so coming back to it asks even when
    /// the timer was late (App Nap).
    public mutating func bringToFront(_ id: UUID?, at now: Date) {
        lockAway(at: now)
        if let front, front != id, lastInFront[front] != nil { lastInFront[front] = now }
        front = id
        if let id, lastInFront[id] != nil { lastInFront[id] = now }
    }

    /// Locks every space that has been out of front for `awayLimit`. A clock set back counts as time away too.
    public mutating func lockAway(at now: Date) {
        lastInFront = lastInFront.filter { $0.key == front || abs(now.timeIntervalSince($0.value)) < Self.awayLimit }
    }

    /// When the next one is due to lock, nil when none is away.
    public var nextLock: Date? {
        lastInFront.filter { $0.key != front }.values.min().map { $0.addingTimeInterval(Self.awayLimit) }
    }
}
