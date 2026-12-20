import CoreGraphics
import Foundation

/// The main thread attaches and detaches windows while the spring sends frames from its own thread.
public final class LittleWindowGrowthSession: @unchecked Sendable {
    public enum Phase { case waiting, growing, ended, cancelled }
    struct Update {
        let id: UInt32
        let frame: CGRect
        let scale: CGFloat
        let generation: UInt64
    }

    private let lock = NSCondition()
    private var frames: [UInt32: CGRect] = [:]
    private var phase: Phase = .waiting
    private var scale = LittleWindowGrowth.startScale
    private var generation: UInt64 = 0
    private var pending: [UInt32: UInt64] = [:]
    private var applying: Set<UInt32> = []
    private let transform: (UInt32, CGRect, CGFloat) -> Bool

    public init(transform: @escaping (UInt32, CGRect, CGFloat) -> Bool) {
        self.transform = transform
    }

    /// Between ticks a child takes the spring's current scale. A sample taken before a newer tick
    /// cannot shrink the window, and the wait stays at the start scale.
    @discardableResult
    public func add(_ id: UInt32, frame: CGRect, scale: CGFloat = LittleWindowGrowth.startScale) -> Bool {
        update(id, frame: frame, sample: scale, joining: true)
    }

    @discardableResult
    public func move(_ id: UInt32, frame: CGRect, scale: CGFloat = LittleWindowGrowth.startScale) -> Bool {
        update(id, frame: frame, sample: scale, joining: false)
    }

    private func update(_ id: UInt32, frame: CGRect, sample: CGFloat, joining: Bool) -> Bool {
        let change: Update? = lock.withLock {
            guard phase == .waiting || phase == .growing, joining || frames[id] != nil else { return nil }
            frames[id] = frame
            if phase == .growing { scale = max(scale, sample) }
            return snapshot(id, frame, scale)
        }
        return change.map(apply) ?? true
    }

    @discardableResult
    public func begin(scale: CGFloat) -> Bool {
        guard let changes = nextFrame(scale: scale, starting: true) else { return false }
        return apply(changes).isEmpty
    }

    @discardableResult
    public func step(scale: CGFloat) -> Bool {
        guard let changes = nextFrame(scale: scale) else { return false }
        return apply(changes).isEmpty
    }

    func nextFrame(scale: CGFloat, starting: Bool = false) -> [Update]? {
        lock.withLock {
            guard phase == (starting ? .waiting : .growing) else { return nil }
            phase = .growing
            self.scale = max(self.scale, scale)
            return frames.map { snapshot($0.key, $0.value, self.scale) }
        }
    }

    /// Returns windows whose final transform could not be restored.
    public func remove(_ id: UInt32) -> [UInt32] {
        let restore = lock.withLock {
            frames.removeValue(forKey: id).map { snapshot(id, $0, 1) }
        }
        guard let restore else { return [] }
        return apply(restore) ? [] : [id]
    }

    public func end(cancelled: Bool = false, finalFrames: [UInt32: CGRect] = [:]) -> [UInt32] {
        let restore: [Update] = lock.withLock {
            guard phase == .waiting || phase == .growing else { return [] }
            phase = cancelled ? .cancelled : .ended
            defer { frames.removeAll() }
            return frames.map { snapshot($0.key, finalFrames[$0.key] ?? $0.value, 1) }
        }
        return apply(restore)
    }

    /// Under the lock. A move supersedes only this window's part of an outstanding frame.
    private func snapshot(_ id: UInt32, _ frame: CGRect, _ scale: CGFloat) -> Update {
        generation += 1
        pending[id] = generation
        return Update(id: id, frame: frame, scale: scale, generation: generation)
    }

    func apply(_ changes: [Update]) -> [UInt32] {
        changes.compactMap { apply($0) ? nil : $0.id }
    }

    /// A generation check alone leaves a gap before the call. Reserve this window until the call returns:
    /// a newer transform (including a restore) must land last, but other windows can proceed meanwhile.
    private func apply(_ change: Update) -> Bool {
        let id = change.id
        lock.lock()
        while applying.contains(id) && pending[id] == change.generation { lock.wait() }
        guard pending[id] == change.generation else { lock.unlock(); return true }
        pending[id] = nil
        applying.insert(id)
        lock.unlock()

        let ok = transform(id, change.frame, change.scale)

        lock.lock()
        applying.remove(id)
        lock.broadcast()
        lock.unlock()
        return ok
    }
}
