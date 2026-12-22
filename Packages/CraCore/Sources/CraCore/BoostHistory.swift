/// A colour drag previews many values but leaves a single Undo step.
public struct BoostHistory {
    private var steps: [Boost] = []
    private var dragStart: Boost?

    public init() {}

    public var isEmpty: Bool { steps.isEmpty }

    public mutating func editing(_ active: Bool, current: Boost) {
        if active {
            if dragStart == nil { dragStart = current }
        } else if let start = dragStart {
            if current != start { steps.append(start) }
            dragStart = nil
        }
    }

    public mutating func record(_ previous: Boost) {
        if dragStart == nil { steps.append(previous) }
    }

    public mutating func popLast() -> Boost? { steps.popLast() }
}
