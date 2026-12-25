import Foundation

/// The yule log's time of year: from Thanksgiving Day, the fourth Thursday of November, through December 31,
/// by the calendar and clock of the device that asks.
enum YuleSeason {
    static func isOn(_ date: Date = Date()) -> Bool {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        let day = c.dateComponents([.year, .month, .day], from: date)
        guard day.month == 11 else { return day.month == 12 }
        guard let first = c.date(from: DateComponents(year: day.year, month: 11, day: 1)) else { return false }
        // Thursday is the fifth day of the week.
        let thanksgiving = 22 + (5 - c.component(.weekday, from: first) + 7) % 7
        return (day.day ?? 0) >= thanksgiving
    }
}
