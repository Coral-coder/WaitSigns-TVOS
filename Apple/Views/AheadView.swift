import Charts
import SwiftUI

/// Expected crowd levels for the next week, from what the model learned about each weekday.
struct AheadView: View {
    @Environment(PlannerModel.self) private var model
    @State private var picked: String?

    var body: some View {
        NavigationStack {
            List {
                let days = upcomingDays()
                let any = days.contains { !forecasts($0).isEmpty }
                if !any {
                    Section { LearningNote() }
                }
                ForEach(days, id: \.self) { date in
                    let list = forecasts(date)
                    if !list.isEmpty {
                        Section(header: Text(label(date))) {
                            ForEach(list) { f in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(f.parkName).font(.headline)
                                        Spacer()
                                        Text("~\(Fmt.minutes(f.average)) min avg")
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(Theme.waitColor(Int(f.average)))
                                    }
                                    HStack(spacing: 12) {
                                        if let q = f.quietest { Text("Quietest \(hour(q.at, f))") }
                                        if let b = f.busiest { Text("Busiest \(hour(b.at, f))") }
                                        if f.hours == nil { Text("Hours not posted yet") }
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                    if picked == f.id {
                                        Chart(f.curve) { p in
                                            LineMark(x: .value("Time", p.at), y: .value("Minutes", p.minutes))
                                                .foregroundStyle(Theme.gold)
                                                .interpolationMethod(.monotone)
                                        }
                                        .chartYAxisLabel("avg min")
                                        .frame(height: 150)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { picked = picked == f.id ? nil : f.id }
                            }
                        }
                    }
                }
                if any {
                    Section {
                        Text("Based on the average wait across each park's rides on the same weekday, learned on this device. Holidays and events it hasn't seen yet won't show.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Ahead")
        }
    }

    private var tz: TimeZone { model.parks.boards.first?.timeZone ?? .current }

    private func upcomingDays() -> [String] {
        (0..<7).map { HistoryStore.dayString(Date().addingTimeInterval(Double($0) * 86_400), tz: tz) }
    }

    private func forecasts(_ date: String) -> [DayForecast] {
        model.parks.boards.compactMap { b in
            model.forecast(parkId: b.id, name: b.name, date: date, tz: b.timeZone)
        }
        .sorted { $0.average < $1.average }
    }

    private func label(_ date: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: date) else { return date }
        let out = DateFormatter()
        out.timeZone = tz
        out.dateFormat = "EEEE, MMM d"
        return out.string(from: d)
    }

    private func hour(_ d: Date, _ f: DayForecast) -> String {
        Fmt.time(d, tz: model.parks.boards.first { $0.id == f.parkId }?.timeZone ?? tz)
    }
}
