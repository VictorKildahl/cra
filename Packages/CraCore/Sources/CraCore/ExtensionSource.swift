/// Where Cra gets an extension from to put it in another profile or a container: what Settings can share (discussion #595).
public enum ExtensionSource: Equatable, Sendable {
    /// The Chrome Web Store has it: the store's own install.
    case webStore
    /// uBlock Origin's own releases (#2521): the Web Store no longer has it, so its signed package goes into each profile.
    case uBlockOriginReleases

    /// The source of extension `id`, nil when Cra has none (a .crx file someone picked, an unpacked folder). `uBlockOrigin`
    /// is the ID of the releases' copy; `installsPackages`: whether this engine puts a package in a chosen profile.
    public static func of(id: String, fromWebStore: Bool, uBlockOrigin: String = UBlockOrigin.extensionID,
                          installsPackages: Bool) -> ExtensionSource? {
        if fromWebStore { return .webStore }
        return id == uBlockOrigin && installsPackages ? .uBlockOriginReleases : nil
    }
}
