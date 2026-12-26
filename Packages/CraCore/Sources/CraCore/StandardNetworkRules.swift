/// Cra's own network rules for the Mac's Standard ad blocking, on top of the built-in domain lists: scripts from a
/// company whose whole domain can't go on such a list, as its pages need the rest of it.
public enum StandardNetworkRules {
    /// Evolution ADV's full-page ad between pages, on Italian news sites such as adnkronos.com (#2724). Its script takes
    /// every click on a link, a ⌘-click too, and then loads the link in the same tab. With its ad server blocked, as
    /// Standard does, that is all it does. The public lists keep the company's player scripts, which videos there need.
    /// `resources/blocklist/filters.txt`, the iPhone's and iPad's own rules, has the same line.
    public static let lines = ["||evolutionadv.it/evo-vignetta$script,third-party"]

    /// The rules in use: none while the built-in lists are off.
    public static func lines(builtInSources: [String]) -> [String] { builtInSources.isEmpty ? [] : lines }
}
