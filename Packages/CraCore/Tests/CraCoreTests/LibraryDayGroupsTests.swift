import CraCore
import Foundation
import Testing

struct LibraryDayGroupsTests {
    @Test(arguments: [3, 10])
    func midnightBelongsToTheNewDayEvenWhenClocksChange(month: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: month == 3 ? 29 : 25)))
        let end = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let dates = [day, day + 30, end - 1, end, end + 1, day - 1, day]
        var calls = 0
        let groups = LibraryDayGroups.group(dates, date: \.self, calendar: calendar) { d in
            calls += 1
            return String(calendar.component(.day, from: d))
        }
        let expected = [[0, 1, 2, 6], [3, 4], [5]]
        #expect(groups.map(\.1) == expected)
        #expect(calls < dates.count)
    }

    @Test func sparseDatesAndRepeatedLabelsKeepFirstOccurrenceOrder() {
        let dates = [0, 3, 7, 21].map { Date(timeIntervalSince1970: Double($0 * 86400)) }
        let groups = LibraryDayGroups.group(dates, date: \.self, calendar: .current) { $0 == dates[1] ? "A" : "B" }
        #expect(groups.map(\.0) == ["B", "A"])
        let expected = [[0, 2, 3], [1]]
        #expect(groups.map(\.1) == expected)
        #expect(LibraryDayGroups.group([Date](), date: \.self, calendar: .current) { _ in "" }.isEmpty)
    }
}
