import SwiftUI

/// Christmas Day on the sign. Nothing is saved and no setting is touched: the app keeps asking whether
/// it is December 25 on this Apple TV, so the look comes on at midnight and is gone at the next one.
enum Christmas {
    /// When the yule log is on screen.
    enum LogTurn {
        /// One turn in every round of the sign's screens.
        case rotation
        /// On its own while every park on the sign is closed; the sign as usual while any is open.
        case parksClosed
    }

    static let logTurn = LogTurn.rotation

    /// The TV's own calendar day, whatever calendar the TV is set to show.
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static func isOn(_ date: Date) -> Bool {
        let day = calendar.dateComponents([.month, .day], from: date)
        return day.month == 12 && day.day == 25
    }

    static func secondsToMidnight(from date: Date) -> Double {
        let c = calendar
        guard let next = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: date)) else { return 10 }
        return next.timeIntervalSince(date)
    }

    /// True when every park on the sign has its hours for today and none is open: outside all of today's
    /// hours (special events too), and no ride is running with a posted wait, which covers a park still
    /// open after midnight. Hours that haven't loaded count as open, so waits keep showing.
    static func allParksClosed(_ boards: [ParkBoard], now: Date = Date()) -> Bool {
        !boards.isEmpty && boards.allSatisfy { b in
            b.scheduleUpdated != nil
                && !b.hoursToday.contains { h in
                    guard let open = h.opening else { return false }
                    return now >= open && (h.closing.map { now < $0 } ?? true)
                }
                && !b.rides.contains { $0.status == .operating && $0.wait != nil }
        }
    }

    /// Evergreen, holly red and candle gold.
    static let palette = Palette(
        id: "christmas", name: "Christmas Day",
        night: Color(red: 0.02, green: 0.10, blue: 0.11), deep: Color(red: 0.01, green: 0.05, blue: 0.05),
        card: Color(red: 0.03, green: 0.16, blue: 0.13), line: Color(red: 0.62, green: 0.17, blue: 0.18),
        gold: Color(red: 1.00, green: 0.83, blue: 0.42), teal: Color(red: 0.42, green: 0.90, blue: 0.54),
        rose: Color(red: 1.00, green: 0.42, blue: 0.40), dim: Color(red: 0.76, green: 0.87, blue: 0.80),
        glow: Color(red: 0.07, green: 0.19, blue: 0.18), art: .stars)
}
