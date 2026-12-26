import Foundation

/// Token-efficient plain-text formatting for `cra --compact` (and `CRA_COMPACT=1`).
/// Keeps `--json` and MCP responses untouched while shrinking `tabs_list`, `tabs_search`,
/// `page_read`, and `page_snapshot` output by 3x to 5x for agent prompts.
public enum MCPCommandLineCompact {
    /// UTF-16 code-unit ceiling for plain compact `page_read` unless the caller passed `maxChars`.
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
        let envelope: [String: Any]?
        if let array = parsed as? [[String: Any]] {
            tabs = array
            envelope = nil
        } else if let obj = parsed as? [String: Any], let array = obj["tabs"] as? [[String: Any]] {
            tabs = array
            envelope = obj
        } else {
            return nil
        }
        if tabs.isEmpty {
            if let footer = tabsTruncationFooter(envelope: envelope, tabsCount: 0) {
                return "No tabs.\n" + footer
            }
            return "No tabs."
        }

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
            if !isWindowless && tab["owned"] as? Bool == true { flags.append("owned") }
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
        if order.isEmpty {
            if let footer = tabsTruncationFooter(envelope: envelope, tabsCount: 0) {
                return "No tabs.\n" + footer
            }
            return "No tabs."
        }

        var out: [String] = []
        for space in order {
            out.append("[\(space)]")
            out.append(contentsOf: grouped[space] ?? [])
        }
        if let footer = tabsTruncationFooter(envelope: envelope, tabsCount: tabs.count) {
            out.append(footer)
        }
        return out.joined(separator: "\n")
    }

    private static func tabsTruncationFooter(envelope: [String: Any]?, tabsCount: Int) -> String? {
        guard let envelope, envelope["truncated"] as? Bool == true else { return nil }
        let returned = nonBoolInt(envelope["returned"]) ?? tabsCount
        let count = nonBoolInt(envelope["count"]) ?? returned
        return "[showing \(returned) of \(count) tabs; pass limit=... or --json]"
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
        let offset = max(0, nonBoolInt(arguments["offset"]) ?? 0)
        let renderedBody: String
        let localNextOffset: Int?
        if !callerPassedMaxChars {
            let trimmed = trimToUTF16Limit(body, limit: defaultReadCharLimit)
            renderedBody = trimmed.text
            localNextOffset = trimmed.truncated ? offset + trimmed.utf16Count : nil
        } else {
            renderedBody = body
            localNextOffset = nil
        }
        if !renderedBody.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append(renderedBody)
        }

        if let localNextOffset {
            lines.append("\n[truncated at \(defaultReadCharLimit) chars; pass offset=\(localNextOffset), maxChars=20000, or --json for more]")
        } else if let serverNext = nonBoolInt(obj["nextOffset"]) {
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

        if let notes = obj["notes"] as? [String: Any],
           let rawText = notes["text"] as? String {
            let noteText = cleanInline(rawText)
            if !noteText.isEmpty {
                let site = cleanInline(notes["site"] as? String ?? "")
                let more = cleanInline(notes["more"] as? String ?? "")
                let prefix = site.isEmpty ? "notes" : "notes (\(site))"
                let suffix = more.isEmpty ? "" : " (\(more))"
                out.append("[\(prefix): \(noteText)\(suffix)]")
            }
        }

        if let fallback = obj["diffFallback"] as? String, !fallback.isEmpty {
            out.append("[diffFallback: \(fallback)]")
        }

        if obj["unchanged"] as? Bool == true {
            out.append("[unchanged]")
            return out.joined(separator: "\n")
        }

        if obj["elements"] == nil {
            let added = obj["added"] as? [[String: Any]] ?? []
            let changed = obj["changed"] as? [[String: Any]] ?? []
            let removed = obj["removed"] as? [[String: Any]] ?? []
            let reordered = obj["reordered"] as? Bool == true
            guard !added.isEmpty || !changed.isEmpty || !removed.isEmpty || reordered else {
                return nil
            }
            var deltaLines: [String] = []
            for row in added { deltaLines.append("+ " + formatElementBody(row)) }
            for row in changed {
                var line = "~ " + formatElementBody(row)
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
            for row in removed { deltaLines.append("- " + formatElementBody(row)) }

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
                out.append("[showing \(shown) of \(deltaLines.count) changes; pass --json]")
            }
            return out.joined(separator: "\n")
        }

        let elements: [[String: Any]]
        if let dictRows = obj["elements"] as? [[String: Any]] {
            elements = dictRows
        } else if let arrayRows = obj["elements"] as? [[Any]] {
            let columns = (obj["columns"] as? [String]).flatMap { $0.isEmpty ? nil : $0 } ?? MCPSnapshotCompact.columns
            elements = arrayRows.map { decodeCompactRow($0, columns: columns) }
        } else {
            return nil
        }

        var usedBytes = out.reduce(0) { $0 + $1.utf8.count + 1 }
        var shown = 0
        let total = elements.count
        var truncatedLocally = false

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

        let callerOffset = max(0, nonBoolInt(arguments["offset"]) ?? 0)
        let serverHint = (obj["hint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let serverNextOffset = nonBoolInt(obj["nextOffset"])
        let serverSummary = formatServerTruncationSummary(obj)
        let serverTruncated = (obj["truncated"] as? Bool == true) || serverNextOffset != nil || serverHint != nil
        if truncatedLocally {
            let resumeOffset = callerOffset + shown
            out.append("[showing \(shown) of \(total) elements; narrow with interactive=true viewport=true query=... or pass offset=\(resumeOffset), maxElements=... / --json]")
            if serverTruncated {
                // Suppress serverHint and serverNextOffset so agents do not skip rows past the local cutoff.
                out.append("[server truncated]")
                if let serverSummary { out.append(serverSummary) }
            }
        } else {
            if let serverHint { out.append("[\(serverHint)]") }
            if let serverSummary { out.append(serverSummary) }
        }
        return out.joined(separator: "\n")
    }

    private static func decodeCompactRow(_ values: [Any], columns: [String]) -> [String: Any] {
        var row: [String: Any] = [:]
        // Merge attrs first so explicit column fields (role/name/ref) always take precedence.
        if let attrsIndex = columns.firstIndex(of: "attrs"),
           attrsIndex < values.count,
           let attrs = values[attrsIndex] as? [String: Any] {
            for (key, value) in attrs { row[key] = value }
        }
        for (index, column) in columns.enumerated() where index < values.count && column != "attrs" {
            let value = values[index]
            if value is NSNull { continue }
            row[column] = value
        }
        return row
    }

    private static func formatServerTruncationSummary(_ obj: [String: Any]) -> String? {
        var parts: [String] = []
        if let totalMatched = nonBoolInt(obj["totalMatched"]) {
            parts.append("totalMatched=\(totalMatched)")
        }
        if let rawRoles = obj["omittedRoles"] as? [String: Any], !rawRoles.isEmpty {
            let sorted = rawRoles.compactMap { key, value -> (String, Int)? in
                guard let count = nonBoolInt(value), count > 0 else { return nil }
                return (key, count)
            }.sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0 < rhs.0
            }
            if !sorted.isEmpty {
                parts.append("omitted: " + sorted.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
            }
        }
        guard !parts.isEmpty else { return nil }
        return "[" + parts.joined(separator: "; ") + "]"
    }

    private static func formatElementRow(_ row: [String: Any]) -> String {
        "- " + formatElementBody(row)
    }

    private static func formatElementBody(_ row: [String: Any]) -> String {
        let role = row["role"] as? String ?? "node"
        let name = cleanInline(row["name"] as? String ?? "")
        var body = role
        if !name.isEmpty {
            body += " \"\(name.replacingOccurrences(of: "\"", with: "\\\""))\""
        }
        if let ref = row["ref"] as? String, !ref.isEmpty {
            body += " [\(ref)]"
        }
        var tags: [String] = []
        for flag in ["checked", "selected", "expanded", "disabled", "focused", "required"] {
            if let value = row[flag] {
                if let num = value as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                    tags.append(num.boolValue ? flag : "\(flag)=false")
                } else if value is NSNull {
                    continue
                } else {
                    tags.append("\(flag)=\(value)")
                }
            }
        }
        if let level = nonBoolInt(row["level"]) { tags.append("l\(level)") }
        if let frame = nonBoolInt(row["frame"]), frame > 0 { tags.append("f\(frame)") }
        if row["crossSite"] != nil && !(row["crossSite"] is NSNull) { tags.append("crossSite") }
        if !tags.isEmpty { body += " " + tags.joined(separator: " ") }
        return body
    }

    /// Trims `text` to at most `limit` UTF-16 code units on valid `Character` boundaries,
    /// always keeping the first grapheme cluster so pagination can advance.
    private static func trimToUTF16Limit(_ text: String, limit: Int) -> (text: String, utf16Count: Int, truncated: Bool) {
        var usedUTF16 = 0
        var end = text.startIndex
        while end < text.endIndex {
            let next = text.index(after: end)
            let width = text.utf16.distance(from: end, to: next)
            if end != text.startIndex && usedUTF16 + width > limit {
                break
            }
            usedUTF16 += width
            end = next
        }
        if end < text.endIndex {
            return (String(text[..<end]), usedUTF16, true)
        }
        return (text, usedUTF16, false)
    }

    private static func nonBoolInt(_ value: Any?) -> Int? {
        guard let num = value as? NSNumber,
              CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        return num.intValue
    }

    private static func cleanInline(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
