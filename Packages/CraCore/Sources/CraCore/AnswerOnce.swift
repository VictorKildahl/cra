/// An answer that is given exactly once: the first call answers, later calls do nothing, and an
/// answer let go of without a call gives its fallback.
///
/// WebKit hands its delegate a decision handler that must be called before it goes: one released
/// unanswered raises an exception, which stops the app. Cra's permission requests may be dropped
/// unanswered (the tab closed or its page was unloaded before anyone chose), as Chromium's pages
/// allow. Holding WebKit's handler in one of these answers WebKit no for a request Cra drops
/// (crash-webkit-camera-request-dropped).
///
/// Not thread-safe: answer and release it on one thread (the main thread for WebKit's handlers).
public final class AnswerOnce<Value> {
    private var answer: ((Value) -> Void)?
    private let fallback: Value
    private let dropped: (() -> Void)?

    /// `dropped` runs just before the fallback goes, when the answer was let go of without a call.
    public init(fallback: Value, dropped: (() -> Void)? = nil, answer: @escaping (Value) -> Void) {
        self.answer = answer
        self.fallback = fallback
        self.dropped = dropped
    }

    /// Whether it has answered, by a call or not yet.
    public var isAnswered: Bool { answer == nil }

    public func callAsFunction(_ value: Value) {
        guard let answer else { return }
        self.answer = nil
        answer(value)
    }

    deinit {
        guard let answer else { return }
        dropped?()
        answer(fallback)
    }
}
