import Foundation

/// Archives and downloads keep their input order, including when a filter leaves gaps between days.
public enum LibraryDayGroups {
    public static func group<Item>(_ items: [Item], date: KeyPath<Item, Date>, calendar: Calendar,
                                   label: (Date) -> String) -> [(String, [Int])] {
        // Keep only indices while grouping. An archived item may carry an entire tab tree.
        var groups: [(String, [Int])] = []
        var indices: [String: Int] = [:]
        var last: (day: DateInterval, index: Int)?
        for i in items.indices {
            let d = items[i][keyPath: date]
            // DateInterval.contains includes the *next* midnight.
            if let last, d.isAtOrAfter(last.day.start) && d < last.day.end {
                groups[last.index].1.append(i)
                continue
            }
            let title = label(d)
            let index = indices[title] ?? groups.count
            if index == groups.count {
                indices[title] = index
                groups.append((title, []))
            }
            groups[index].1.append(i)
            // Don't pay for a day interval on sparse lists. Proximity is only a hint to cache;
            // the calendar decides membership, including on days with a clock change.
            if i + 1 < items.count, abs(d.timeIntervalSince(items[i + 1][keyPath: date])) < 12 * 3600,
               let day = calendar.dateInterval(of: .day, for: d) {
                last = (day, index)
            }
        }
        return groups
    }
}
