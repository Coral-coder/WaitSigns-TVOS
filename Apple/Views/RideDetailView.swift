import Charts
import MapKit
import SwiftUI

struct RideDetailView: View {
    @Environment(PlannerModel.self) private var model
    let rideId: String
    let parkId: String
    @State private var maxWait = 30

    var body: some View {
        let board = model.parks.boards.first { $0.id == parkId }
        let ride = board.flatMap { b in (b.rides + b.greetings).first { $0.id == rideId } }
        List {
            if let b = board, let r = ride {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading) {
                            Text(r.status == .operating ? "Standby now" : r.status.label)
                                .font(.subheadline).foregroundStyle(.secondary)
                            if let note = r.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        WaitBadge(ride: r).scaleEffect(1.3)
                    }
                    if let u = model.usualNow(r.id, board: b) {
                        LabeledContent("Usual at this time", value: "\(Fmt.minutes(u)) min")
                    }
                    if let sr = r.singleRider {
                        LabeledContent("Single rider", value: "\(sr) min")
                    }
                }
                if r.returnLane != nil || r.paidLane != nil {
                    Section {
                        if let lane = r.returnLane { laneRow("Return time", lane, b) }
                        if let lane = r.paidLane { laneRow("Paid return time", lane, b) }
                    } header: {
                        Text("Return times")
                    } footer: {
                        Text("Return time is the window you'd get if you joined the ride's free virtual queue now (like Universal Virtual Line). Paid return time is Lightning Lane or Express Pass. You book these in the park's own app; ParkWait shows them and can't book them.")
                    }
                }
                curveSection(r, b)
                watchSection(r, b)
                if let p = model.parks.places[r.id] {
                    Section {
                        Button {
                            let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)))
                            item.name = r.name
                            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                        } label: {
                            Label("Walk there in Maps", systemImage: "figure.walk")
                        }
                        if let walk = model.walkMinutes(to: r.id) {
                            Text("About \(max(1, Int(walk.rounded()))) min from here").foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button {
                        model.logRide(r)
                    } label: {
                        Label("Rode it", systemImage: "checkmark.circle")
                    }
                    let times = model.ridesToday.filter { $0.rideId == r.id }.count
                    if times > 0 { Text("Ridden \(times) time\(times == 1 ? "" : "s") today").foregroundStyle(.secondary) }
                }
            } else {
                Text("This ride isn't in the latest reading.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(ride?.name ?? "Ride")
        .toolbar {
            ToolbarItem {
                Button {
                    model.toggleFavorite(rideId)
                } label: {
                    Label(model.isFavorite(rideId) ? "Unstar" : "Star", systemImage: model.isFavorite(rideId) ? "star.fill" : "star")
                }
            }
        }
        .onAppear { maxWait = model.alerts.watch(for: rideId)?.maxWait ?? max(10, ((ride?.wait ?? 40) / 2 / 5) * 5) }
    }

    @ViewBuilder
    private func curveSection(_ r: RideWait, _ b: ParkBoard) -> some View {
        let current = r.status == .operating ? r.wait.map(Double.init) : nil
        let curve = model.curveToday(r.id, board: b, current: current)
        let parkCurve = r.parkForecast.filter { $0.at >= Date().addingTimeInterval(-30 * 60) }
        Section("Rest of today") {
            if !parkCurve.isEmpty {
                Chart {
                    ForEach(parkCurve) { p in
                        LineMark(x: .value("Time", p.at), y: .value("Minutes", p.minutes),
                                 series: .value("Line", "Park forecast"))
                            .foregroundStyle(Theme.gold)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                            .interpolationMethod(.monotone)
                    }
                    ForEach(curve) { p in
                        LineMark(x: .value("Time", p.at), y: .value("Minutes", p.minutes),
                                 series: .value("Line", "ParkWait"))
                            .foregroundStyle(Theme.teal)
                            .interpolationMethod(.monotone)
                    }
                    RuleMark(x: .value("Now", Date())).foregroundStyle(.secondary.opacity(0.5))
                }
                .chartYAxisLabel("min")
                .frame(height: 180)
                HStack(spacing: 14) {
                    Label("Park's own forecast", systemImage: "line.diagonal").foregroundStyle(Theme.gold)
                    if !curve.isEmpty { Label("ParkWait's model", systemImage: "line.diagonal").foregroundStyle(Theme.teal) }
                }
                .font(.caption)
                if let low = parkCurve.filter({ $0.at > Date().addingTimeInterval(30 * 60) }).min(by: { $0.minutes < $1.minutes }) {
                    LabeledContent("Park forecast lowest later", value: "\(low.minutes) min at \(Fmt.time(low.at, tz: b.timeZone))")
                }
            }
            if let m = model.model(for: r.id), !curve.isEmpty {
                if parkCurve.isEmpty {
                    Chart(curve) { p in
                        AreaMark(x: .value("Time", p.at), y: .value("Minutes", p.minutes))
                            .foregroundStyle(Theme.teal.opacity(0.18))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", p.at), y: .value("Minutes", p.minutes))
                            .foregroundStyle(Theme.teal)
                            .interpolationMethod(.monotone)
                    }
                    .chartYAxisLabel("min")
                    .frame(height: 180)
                }
                if let best = model.bestLater(r.id, board: b, current: current) {
                    LabeledContent("Shortest later", value: "~\(Fmt.minutes(best.minutes)) min at \(Fmt.time(best.at, tz: b.timeZone))")
                }
                Text(accuracy(m))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if model.model(for: r.id) != nil {
                Text("No ParkWait prediction for the rest of today: it hasn't been seen running later than this.")
                    .foregroundStyle(.secondary)
            } else if parkCurve.isEmpty {
                LearningNote()
            }
        }
    }

    private func laneRow(_ title: String, _ lane: ReturnWindow, _ b: ParkBoard) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(lane.stateLabel).font(.caption).foregroundStyle(lane.isAvailable ? Theme.teal : Theme.dim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if lane.isAvailable, let s = lane.start {
                    Text(lane.end.map { "\(Fmt.time(s, tz: b.timeZone)) to \(Fmt.time($0, tz: b.timeZone))" } ?? Fmt.time(s, tz: b.timeZone))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                if let price = lane.price { Text(price).font(.caption).foregroundStyle(Theme.gold) }
            }
        }
    }

    private func accuracy(_ m: WaitModel) -> String {
        var s = "Learned on this device from \(m.days) day\(m.days == 1 ? "" : "s") of waits."
        if let miss = m.typicalMiss { s += " On the newest day it was off by \(Int(miss.rounded())) min on average." }
        return s
    }

    @ViewBuilder
    private func watchSection(_ r: RideWait, _ b: ParkBoard) -> some View {
        let watching = model.alerts.watch(for: r.id) != nil
        Section {
            Toggle("Alert me", isOn: Binding(
                get: { watching },
                set: { on in
                    model.alerts.setWatch(on ? RideWatch(rideId: r.id, parkId: b.id, name: r.name, maxWait: maxWait) : nil, rideId: r.id)
                }))
            if watching {
                Stepper("At \(maxWait) min or less", value: $maxWait, in: 5...180, step: 5)
                    .onChange(of: maxWait) { _, v in
                        model.alerts.setWatch(RideWatch(rideId: r.id, parkId: b.id, name: r.name, maxWait: v), rideId: r.id)
                    }
                Text("Also when it goes down or comes back up.").font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            #if os(iOS)
            Text("Alerts come while ParkWait is open, and when iOS lets it check in the background.")
            #else
            Text("Alerts come while ParkWait is open.")
            #endif
        }
    }
}
