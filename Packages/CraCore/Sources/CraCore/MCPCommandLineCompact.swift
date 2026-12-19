import Foundation

/// Token-efficient plain-text formatting for `cra --compact` (and `CRA_COMPACT=1`).
/// Keeps `--json` and MCP responses untouched while shrinking `tabs_list`, `tabs_search`,
/// `page_read`, and `page_snapshot` output by 3x to 5x for agent prompts.
public enum MCPCommandLineCompact {
    /// Character ceiling for plain compact `page_read` unless the caller passed `maxChars`.
    public static let defaultReadCharLimit = 8_000
    /// UTF-8 byte ceiling for plain compact `page_snapshot` unless the caller passed `maxElements`.
    public static let defaultSnapshotByteLimit = 9_000

    public static func isEnabled(environment: [String: String]) -> Bool {
        guard let raw = environment["CRA_COMPACT"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return raw == "1" || raw == "true" || raw == "yes"
    }

    public static func format(tool: String, text: String, argumentsJSON: String = "{}") -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8))) as? [String: Any] ?? [:]
        switch tool {
        case "tabs_list", "tabs_search":
            return formatTabs(text) ?? text
        case "page_read":
            return formatRead(text, arguments: args) ?? text
        case "page_snapshot":
            return formatSnapshot(text, arguments: args) ?? text
        default:
            return text
        }
    }

    private static func formatTabs(_ text: String) -> String? {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return nil }
        let tabs: [[String: Any]]
        if let array = parsed as? [[String: Any]] {
            tabs = array
        } else if let obj = parsed as? [String: Any], let array = obj["tabs"] as? [[String: Any]] {
            tabs = array
        } else {
            return nil
        }
        if tabs.isEmpty { return "No tabs." }

        var order: [String] = []
        var grouped: [String: [String]] = [:]
        for tab in tabs {
            let id = (tab["id"] as? String) ?? (tab["tabId"] as? String) ?? ""
            guard !id.isEmpty else { continue }
            let isWindowless = (tab["windowless"] as? Bool == true) || ((tab["section"] as? String) == "windowless")
            let space = isWindowless ? "Windowless" : ((tab["space"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Default")
            if grouped[space] == nil { order.append(space) }

            var flags: [String] = []
            if tab["active"] as? Bool == true { flags.append("active") }
            else if tab["selected"] as? Bool == true { flags.append("selected") }
            if tab["splitId"] != nil { flags.append("split") }
            if tab["dialog"] != nil { flags.append("dialog") }
            if tab["blocker"] != nil { flags.append("blocker") }

            let title = cleanInline(tab["title"] as? String ?? "")
            let url = cleanInline(tab["url"] as? String ?? "")
            var line = id
            if !flags.isEmpty { line += " [" + flags.joined(separator: ",") + "]" }
            if !title.isEmpty { line += " " + title }
            if !url.isEmpty { line += title.isEmpty ? " " + url : " | " + url }
            grouped[space, default: []].append(line)
        }
        if order.isEmpty { return "No tabs." }

        var out: [String] = []
        for space in order {
            out.append("[\(space)]")
            out.append(contentsOf: grouped[space] ?? [])
        }
        return out.joined(separator: "\n")
    }

    private static func formatRead(_ text: String, arguments: [String: Any]) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        if let added = obj["added"] as? String {
            return obj["truncated"] as? Bool == true ? added + "\n[truncated]" : added
        }
        guard let body = obj["text"] as? String else { return nil }

        var lines: [String] = []
        let title = cleanInline(obj["title"] as? String ?? "")
        let url = cleanInline(obj["url"] as? String ?? "")
        if !title.isEmpty { lines.append("# " + title) }
        if !url.isEmpty { lines.append(url) }

        let callerPassedMaxChars = arguments["maxChars"] != nil
        let offset = (arguments["offset"] as? NSNumber)?.intValue ?? 0
        var truncatedLocally = false
        let renderedBody: String
        if !callerPassedMaxChars && body.count > defaultReadCharLimit {
            renderedBody = String(body.prefix(defaultReadCharLimit))
            truncatedLocally = true
        } else {
            renderedBody = body
        }
        if !renderedBody.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append(renderedBody)
        }

        if truncatedLocally {
            let nextOffset = offset + renderedBody.utf16.count
            lines.append("\n[truncated at \(defaultReadCharLimit) chars; pass offset=\(nextOffset), maxChars=20000, or --json for more]")
        } else if let serverNext = (obj["nextOffset"] as? NSNumber)?.intValue {
            lines.append("\n[more available; pass offset=\(serverNext)]")
        }

        if let links = obj["links"] as? [[String: Any]], !links.isEmpty {
            let explicitLinks = (arguments["links"] as? NSNumber).map {
                CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue
            } ?? false
            if explicitLinks {
                lines.append("\nLinks:")
                for link in links {
                    let ltext = cleanInline(link["text"] as? String ?? "")
                    let lurl = cleanInline(link["url"] as? String ?? "")
                    guard !lurl.isEmpty || !ltext.isEmpty else { continue }
                    lines.append(ltext.isEmpty ? "- \(lurl)" : "- \(ltext) | \(lurl)")
                }
            } else {
                lines.append("\n[\(links.count) links omitted; pass links=true or --json]")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func formatSnapshot(_ text: String, arguments: [String: Any]) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        let callerPassedMax = arguments["maxElements"] != nil
        let byteBudget = callerPassedMax ? Int.max : defaultSnapshotByteLimit

        var out: [String] = []
        let title = cleanInline(obj["title"] as? String ?? "")
        let url = cleanInline(obj["url"] as? String ?? "")
        let snapshotId = (obj["snapshotId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var header: String?
        if !title.isEmpty && !url.isEmpty { header = "\(title) (\(url))" }
        else if !title.isEmpty { header = title }
        else if !url.isEmpty { header = url }
        if let snapshotId {
            header = header.map { "\($0) [\(snapshotId)]" } ?? "[\(snapshotId)]"
        }
        if let header { out.append(header) }

        if let fallback = obj["diffFallback"] as? String, !fallback.isEmpty {
            out.append("[diffFallback: \(fallback)]")
        }

        if obj["unchanged"] as? Bool == true {
            out.append("[unchanged]")
            return out.joined(separator: "\n")
        }

        if obj["elements"] == nil && obj["lines"] == nil {
            let added = obj["added"] as? [[String: Any]] ?? []
            let changed = obj["changed"] as? [[String: Any]] ?? []
            let removed = obj["removed"] as? [[String: Any]] ?? []
            let reordered = obj["reordered"] as? Bool == true
            guard !added.isEmpty || !changed.isEmpty || !removed.isEmpty || reordered else {
                return nil
            }
            var deltaLines: [String] = []
            for row in added { deltaLines.append("+ " + formatElementRow(row).dropFirst(2)) }
            for row in changed {
                var line = "~ " + formatElementRow(row).dropFirst(2)
                if let previous = row["previous"] as? [String: Any], !previous.isEmpty {
                    let prev = previous.keys.sorted().map { key -> String in
                        let raw = previous[key]!
                        if raw is NSNull { return "\(key)=null" }
                        if let num = raw as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                            return "\(key)=\(num.boolValue)"
                        }
                        return "\(key)=\(cleanInline(String(describing: raw)))"
                    }.joined(separator: ", ")
                    line += " (was \(prev))"
                }
                deltaLines.append(line)
            }
            for row in removed { deltaLines.append("- " + formatElementRow(row).dropFirst(2)) }

            var usedBytes = out.reduce(0) { $0 + $1.utf8.count + 1 }
            var shown = 0
            var truncatedLocally = false
            for line in deltaLines {
                let cost = line.utf8.count + 1
                if shown > 0 && usedBytes + cost > byteBudget {
                    truncatedLocally = true
                    break
                }
                out.append(line)
                usedBytes += cost
                shown += 1
            }
            if reordered { out.append("[reordered]") }
            if truncatedLocally {
                out.append("[showing \(shown) of \(deltaLines.count) changes; pass maxElements=... or --json]")
            }
            return out.joined(separator: "\n")
        }

        var usedBytes = out.reduce(0) { $0 + $1.utf8.count + 1 }
        var shown = 0
        var total = 0
        var truncatedLocally = false

        if let compactLines = obj["lines"] as? [String] {
            total = compactLines.count
            for line in compactLines {
                let cost = line.utf8.count + 1
                if shown > 0 && usedBytes + cost > byteBudget {
                    truncatedLocally = true
                    break
                }
                out.append(line)
                usedBytes += cost
                shown += 1
            }
        } else if let elements = obj["elements"] as? [[String: Any]] {
            total = elements.count
            for row in elements {
                let line = formatElementRow(row)
                let cost = line.utf8.count + 1
                if shown > 0 && usedBytes + cost > byteBudget {
                    truncatedLocally = true
                    break
                }
                out.append(line)
                usedBytes += cost
                shown += 1
            }
        } else {
            return nil
        }

        if truncatedLocally {
            out.append("[showing \(shown) of \(total) elements; narrow with interactive=true viewport=true query=... or pass maxElements=... / --json]")
        } else if let hint = obj["hint"] as? String, !hint.isEmpty {
            out.append("[\(hint)]")
        }
        return out.joined(separator: "\n")
    }

    private static func formatElementRow(_ row: [String: Any]) -> String {
        let role = row["role"] as? String ?? "node"
        let name = cleanInline(row["name"] as? String ?? "")
        var line = "- \(role)"
        if !name.isEmpty {
            line += " \"\(name.replacingOccurrences(of: "\"", with: "\\\""))\""
        }
        if let ref = row["ref"] as? String, !ref.isEmpty {
            line += " [\(ref)]"
        }
        var tags: [String] = []
        for flag in ["checked", "selected", "expanded", "disabled", "focused", "required"] {
            if let value = row[flag] {
                if let num = value as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                    if num.boolValue { tags.append(flag) }
                } else {
                    tags.append("\(flag)=\(value)")
                }
            }
        }
        if let level = (row["level"] as? NSNumber)?.intValue { tags.append("l\(level)") }
        if let frame = (row["frame"] as? NSNumber)?.intValue, frame > 0 { tags.append("f\(frame)") }
        if !tags.isEmpty { line += " " + tags.joined(separator: " ") }
        return line
    }

    private static func cleanInline(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
