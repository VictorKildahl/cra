/// Onboarding's "Open Cra at login" tick. What macOS says comes a moment after launch, so the tick shows that until the
/// user picks, and only a pick that differs from it changes the login item: a copy taken before macOS answered would
/// switch off, on Continue, a login item the user already had (#1677).
public struct LoginItemChoice: Equatable, Sendable {
    public private(set) var picked: Bool?

    public init() {}

    public func isOn(current: Bool) -> Bool { picked ?? current }

    public mutating func toggle(current: Bool) { picked = !isOn(current: current) }

    /// What to set the login item to on Continue, or nil to leave it alone.
    public func change(current: Bool) -> Bool? {
        guard let picked, picked != current else { return nil }
        return picked
    }
}
