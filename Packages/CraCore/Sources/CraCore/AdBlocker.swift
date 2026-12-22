/// Settings ▸ Privacy ▸ Ad blocker (not in Arc): Cra's own lists (BlockLists), or uBlock Origin. Never both on a page.
public enum AdBlocker: String, Codable, CaseIterable, Sendable {
    case cra, uBlockOrigin

    /// Which blocker a page gets with this choice. uBlock Origin can't run in Safari's engine, so pages there keep
    /// Cra's lists.
    public func blocker(on engine: PageEngine) -> AdBlocker { engine == .webKit ? .cra : self }
}
