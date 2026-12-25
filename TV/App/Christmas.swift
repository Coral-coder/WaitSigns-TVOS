import SwiftUI

/// Christmas on the sign: the look all December, the yule log from Thanksgiving Day through December 31,
/// every year. Nothing is saved and no setting is touched: the app keeps asking what day it is on this
/// Apple TV, so each comes on at its first midnight and is gone after its last.
enum Christmas {
    /// The TV's own calendar day, whatever calendar the TV is set to show.
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// The day of December on this Apple TV; 0 in any other month.
    private static func decemberDay(_ date: Date) -> Int {
        let day = calendar.dateComponents([.month, .day], from: date)
        return day.month == 12 ? (day.day ?? 0) : 0
    }

    /// The Christmas look: all of December.
    static func lookIsOn(_ date: Date) -> Bool { decemberDay(date) > 0 }

    /// The yule log: from Thanksgiving Day, the fourth Thursday of November, through December 31.
    static func logIsOn(_ date: Date) -> Bool {
        let c = calendar, day = c.dateComponents([.year, .month, .day], from: date)
        guard day.month == 11 else { return day.month == 12 }
        guard let first = c.date(from: DateComponents(year: day.year, month: 11, day: 1)) else { return false }
        // Thursday is the fifth day of the week.
        let thanksgiving = 22 + (5 - c.component(.weekday, from: first) + 7) % 7
        return (day.day ?? 0) >= thanksgiving
    }

    static func secondsToMidnight(from date: Date) -> Double {
        let c = calendar
        guard let next = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: date)) else { return 10 }
        return next.timeIntervalSince(date)
    }

    /// True once every park on the sign has closed for the day (or hasn't opened yet): the yule log then
    /// fills the TV. It takes today's real hours to say so. Hours that are missing, half given or left over
    /// from an earlier day count as open, so the waits keep showing. A ride running with a posted wait
    /// counts as open too, which covers a park still going after midnight.
    static func allParksClosed(_ boards: [ParkBoard], now: Date = Date()) -> Bool {
        // A park with nothing listed is closed today only when the others do have their hours.
        guard boards.contains(where: { !$0.hoursToday.isEmpty }) else { return false }
        return boards.allSatisfy { isClosed($0, now) }
    }

    private static func isClosed(_ b: ParkBoard, _ now: Date) -> Bool {
        guard let read = b.scheduleUpdated else { return false }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = b.timeZone
        guard now.timeIntervalSince(read) < 3600 || c.isDate(read, inSameDayAs: now) else { return false }
        for h in b.hoursToday {
            guard let open = h.opening, let close = h.closing, now < open || now >= close else { return false }
        }
        return !b.rides.contains { $0.status == .operating && $0.wait != nil }
    }

    /// Evergreen, holly red and candle gold.
    static let palette = Palette(
        id: "christmas", name: "Christmas",
        night: Color(red: 0.02, green: 0.10, blue: 0.11), deep: Color(red: 0.01, green: 0.05, blue: 0.05),
        card: Color(red: 0.03, green: 0.16, blue: 0.13), line: Color(red: 0.62, green: 0.17, blue: 0.18),
        gold: Color(red: 1.00, green: 0.83, blue: 0.42), teal: Color(red: 0.42, green: 0.90, blue: 0.54),
        rose: Color(red: 1.00, green: 0.42, blue: 0.40), dim: Color(red: 0.76, green: 0.87, blue: 0.80),
        glow: Color(red: 0.07, green: 0.19, blue: 0.18), art: .stars)
}
