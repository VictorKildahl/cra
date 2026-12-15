import Foundation

/// An `ext+container:` link (#1716): another app, a script or a command line asks for a page in a named tab container.
/// The format is the Firefox extension's ("Open external links in a container"), so tools written for it work with Cra:
///
///     ext+container:name=work-admin&url=https%3A%2F%2Fexample.com&color=blue&icon=fingerprint
///
/// Its values are read as a web form's are (`+` is a space, `%xx` an escaped byte). `color` names the colour of a
/// container the link makes; `icon`, `pinned`, `signature` and anything else Cra has no use for are ignored.
public struct ContainerLink: Equatable, Sendable {
    public static let scheme = "ext+container"

    /// The container's name, as the link gives it (trimmed).
    public var name: String
    /// The page: always an http or https address.
    public var url: String
    /// The colour asked for, when it is one of the eight; only a container the link makes uses it.
    public var color: TabContainer.Color?

    /// A name longer than this is no container name a tool would send: the link is refused.
    public static let longestName = 100

    public init(name: String, url: String, color: TabContainer.Color? = nil) {
        self.name = name
        self.url = url
        self.color = color
    }

    /// Whether `link` is an `ext+container:` link, which is dealt with here and never loads as a page.
    public static func isLink(_ link: String) -> Bool {
        link.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(scheme + ":")
    }

    /// The link's container and page, or nil when it has no name, or no page Cra opens from a link like this: only
    /// http and https, so no `javascript:`, `file:`, `data:` or `cra:` address gets in this way.
    public static func parse(_ link: String) -> ContainerLink? {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        guard isLink(trimmed) else { return nil }
        var values: [String: String] = [:]
        for pair in trimmed.dropFirst(scheme.count + 1).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first.flatMap({ formDecoded($0) })?.lowercased(), values[key] == nil else { continue }
            values[key] = parts.count > 1 ? formDecoded(parts[1]) : ""
        }
        guard let name = values["name"]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              name.count <= longestName, !name.contains(where: \.isNewline),
              let url = values["url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
              parsed.host?.isEmpty == false else { return nil }
        return ContainerLink(name: name, url: url, color: values["color"].flatMap { TabContainer.Color(rawValue: $0.lowercased()) })
    }

    /// The container the page opens in: the one with the link's name, written the same way first, else in any case, so
    /// `name=work` finds Cra's Work. Nil when there is none, and the link makes it.
    public func existing(in containers: [TabContainer]) -> TabContainer? {
        containers.first { $0.name == name }
            ?? containers.first { $0.name.compare(name, options: [.caseInsensitive]) == .orderedSame }
    }

    /// The colour of the container the link makes: the one it asks for, else the first none of `containers` has,
    /// as New Container picks.
    public func colorForNew(among containers: [TabContainer]) -> TabContainer.Color {
        if let color { return color }
        let used = Set(containers.map(\.color))
        return TabContainer.Color.allCases.first { !used.contains($0) } ?? .blue
    }

    /// The link in a command line's arguments (the program's own name left out): `Cra 'ext+container:…'`, as
    /// tools start Firefox. Nil when there is none.
    public static func inArguments(_ arguments: [String]) -> String? {
        arguments.first { isLink($0) }
    }

    private static func formDecoded(_ s: Substring) -> String? {
        s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }
}
