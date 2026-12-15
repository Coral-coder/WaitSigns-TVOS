import Charts
import SwiftUI

/// What the home server works out: the lightest park each day, how busy each land gets through the day,
/// and the best times for each ride. All of it is estimated.
struct CrowdsView: View {
    @Environment(PlannerModel.self) private var model
    @State private var days: [ServerDay] = []
    @State private var date: String?
    @State private var flow: ServerFlow?
    @State private var best: ServerBest?
    @State private var plan: ServerPlan?
    @State private var error: String?
    @State private var loading = false

    private var parkId: String? { model.currentBoard?.id }
    private var tz: TimeZone { model.currentBoard?.timeZone ?? .current }

    var body: some View {
        NavigationStack {
            Group {
                if !model.homeServer.isSetUp {
                    ContentUnavailableView("Home server not set up", systemImage: "server.rack",
                                           description: Text("Add your home server's address and token in Settings."))
                } else if let error, days.isEmpty {
                    ContentUnavailableView("Can't get crowds", systemImage: "wifi.exclamationmark", description: Text(error))
                } else if days.isEmpty {
                    if loading { ProgressView("Asking the home server") } else {
                        ContentUnavailableView("No forecast yet", systemImage: "chart.line.uptrend.xyaxis",
                                               description: Text("The home server forecasts once it has learned from enough waits."))
                    }
                } else {
                    list
                }
            }
            .themedList()
            .navigationTitle("Crowds")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem { ParkPicker() } }
            .refreshable { await load() }
        }
        .task(id: model.homeServer.isSetUp) { await load() }
        .onChange(of: parkId) { _, _ in Task { await loadPark() } }
        .onChange(of: date) { _, _ in Task { await loadPark() } }
    }

    private var list: some View {
        List {
            Section {
                ForEach(days) { d in
                    Button { date = d.date } label: { dayRow(d) }
                        .buttonStyle(.plain)
                        .listRowBackground(d.date == date ? Theme.card : nil)
                }
            } header: {
                Text("Lightest park by day")
            } footer: {
                Text("Percent of each park's usual waits, estimated.")
            }
            if let flow, !flow.lands.isEmpty {
                Section("How busy each land gets, \(dayLabel(date))") { flowChart(flow) }
            }
            if let plan, !plan.steps.isEmpty {
                Section {
                    ForEach(plan.steps) { s in
                        HStack {
                            Text(Fmt.time(Date(timeIntervalSince1970: s.at), tz: tz)).monospacedDigit().frame(width: 76, alignment: .leading)
                            Text(s.name)
                            Spacer()
                            Text("\(Fmt.minutes(s.expectedWait)) min").foregroundStyle(Theme.waitColor(Int(s.expectedWait)))
                        }
                    }
                } header: {
                    Text("Suggested order")
                } footer: {
                    Text("The busiest rides, each at its quietest expected time. Allows \(Int(plan.stepAllowanceMinutes ?? 15)) min between rides for riding and walking.")
                }
            }
            if let best, !best.rides.isEmpty {
                Section("Best times") {
                    ForEach(best.rides.prefix(15)) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name)
                            Text(r.best.map { "\(Fmt.time(Date(timeIntervalSince1970: $0.ts), tz: tz)) (\(Fmt.minutes($0.minutes)))" }
                                .joined(separator: ", ") + ". Peak \(Fmt.minutes(r.peak)) min.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(Theme.rose) } }
            Section { QueueTimesCredit() }
        }
    }

    private func dayRow(_ d: ServerDay) -> some View {
        let light = d.parks.first { $0.parkId == d.lightest }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(dayLabel(d.date)).font(.headline)
                if let h = d.holiday { Text(h).font(.caption).foregroundStyle(Theme.gold) }
                Spacer()
                if let light { Text(light.park).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.teal) }
            }
            HStack(spacing: 10) {
                ForEach(d.parks) { p in
                    VStack(spacing: 0) {
                        Text(p.index.map { "\(Int(($0 * 100).rounded()))%" } ?? "\(Fmt.minutes(p.expectedAverage))m")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.waitColor(Int(p.expectedAverage)))
                        Text(short(p.park)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func flowChart(_ f: ServerFlow) -> some View {
        let rows = f.lands.sorted { $0.key < $1.key }.flatMap { land, steps in
            steps.map { FlowRow(land: land, at: Date(timeIntervalSince1970: $0.ts), minutes: $0.minutes) }
        }
        return Chart(rows) { row in
            LineMark(x: .value("Time", row.at), y: .value("Minutes", row.minutes))
                .foregroundStyle(by: .value("Land", row.land))
                .interpolationMethod(.catmullRom)
        }
        .chartLegend(position: .bottom, alignment: .leading)
        .frame(height: 240)
        .padding(.vertical, 6)
    }

    private func short(_ name: String) -> String {
        name.replacingOccurrences(of: "Disney's ", with: "").replacingOccurrences(of: "Disney ", with: "")
    }

    private func dayLabel(_ iso: String?) -> String {
        guard let iso, let d = ISODate.parse(iso) else { return "" }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE MMM d")
        return f.string(from: d)
    }

    private func load() async {
        guard model.homeServer.isSetUp else { return }
        loading = true
        defer { loading = false }
        do {
            days = try await model.homeServer.days()
            error = nil
            if date == nil || !days.contains(where: { $0.date == date }) { date = days.first?.date }
            await loadPark()
        } catch {
            self.error = ServerError.describe(error)
        }
    }

    private func loadPark() async {
        guard let parkId, let date else { return }
        let server = model.homeServer
        do {
            async let f = server.flow(park: parkId, date: date)
            async let b = server.best(park: parkId, date: date)
            async let p = server.plan(park: parkId, date: date, rides: nil)
            (flow, best, plan) = try await (f, b, p)
            error = nil
        } catch {
            self.error = ServerError.describe(error)
        }
    }
}

private struct FlowRow: Identifiable {
    var id: String { "\(land)-\(at.timeIntervalSince1970)" }
    let land: String
    let at: Date
    let minutes: Double
}
