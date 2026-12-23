import Foundation

/// A question for a system service that may be slow to answer, or never answer (#2479): asked in the background, so the
/// screen never waits for it. Until there is an answer `value` is the one to go on with. Used on the main thread.
public final class MobileLateAnswer<Value: Equatable> {
    public private(set) var value: Value
    public private(set) var isKnown = false
    /// The answer changed what `value` was.
    public var changed: () -> Void = {}

    private var isAsking = false
    private var waiting: [() -> Void] = []
    private let background: (@escaping () -> Void) -> Void
    private let main: (@escaping () -> Void) -> Void
    private let later: (TimeInterval, @escaping () -> Void) -> Void
    private let ask: () -> Value

    public init(until fallback: Value,
                background: @escaping (@escaping () -> Void) -> Void = { work in DispatchQueue.global(qos: .userInitiated).async { work() } },
                main: @escaping (@escaping () -> Void) -> Void = { work in DispatchQueue.main.async { work() } },
                later: @escaping (TimeInterval, @escaping () -> Void) -> Void = { seconds, work in
                    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { work() }
                },
                ask: @escaping () -> Value) {
        value = fallback
        self.background = background
        self.main = main
        self.later = later
        self.ask = ask
    }

    /// Asks again. One question at a time: a service that never answers holds up one thread, not one more each time.
    public func refresh() {
        guard !isAsking else { return }
        isAsking = true
        background { [self] in
            let answer = ask()
            main { [self] in take(answer) }
        }
    }

    /// Runs `then` once: now when the answer is known, else when it comes, or after `seconds` without one.
    public func whenKnown(within seconds: TimeInterval, _ then: @escaping () -> Void) {
        guard !isKnown else { return then() }
        var ran = false
        let once = {
            guard !ran else { return }
            ran = true
            then()
        }
        waiting.append(once)
        refresh()
        later(seconds, once)
    }

    private func take(_ answer: Value) {
        isAsking = false
        isKnown = true
        let isNew = answer != value
        value = answer
        if isNew { changed() }
        let run = waiting
        waiting = []
        run.forEach { $0() }
    }
}
