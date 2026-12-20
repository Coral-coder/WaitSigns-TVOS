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
                            Text(r.status == .operating ? (r.projectedIn.map { "Standby in \($0) min" } ?? "Standby now") : r.status.label)
                                .font(.subheadline).foregroundStyle(.secondary)
                            if let note = r.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        WaitBadge(ride: r).scaleEffect(1.3)
                    }
                    if r.posted != nil, r.posted != r.wait, let p = r.posted {
                        LabeledContent("Posted now", value: "\(p) min")
                    }
                    if let x = r.busyExtra {
                        LabeledContent("Busy around you", value: "+\(x) min")
                    }
                    if let u = model.usualNow(r.id, board: b) {
                        LabeledContent("Usual at this time", value: "\(Fmt.minutes(u)) min")
                    }
                    if let sr = r.singleRider {
                        LabeledContent("Single rider", value: "\(sr) min")
                    }
                }
                if let n = model.soon[b.id]?.rides.first(where: { $0.id == r.id }) {
                    Section {
                        ForEach(n.ahead, id: \.inMinutes) { a in
                            LabeledContent("In \(a.inMinutes) min",
                                           value: "\(Fmt.minutes(a.minutes)) min" + (a.usual.map { " (usual \(Fmt.minutes($0)))" } ?? ""))
                        }
                        if let w = model.walkMinutes(to: r.id) {
                            LabeledContent("When you'd get there (\(max(1, Int(w.rounded()))) min walk)",
                                           value: "\(Fmt.minutes(n.wait(inMinutes: w))) min")
                        }
                        if n.stopLikely == true {
                            Label("This ride often stops around now", systemImage: "pause.circle.fill").foregroundStyle(Theme.rose)
                        }
                    } header: {
                        Text("Next hour")
                    } footer: {
                        Text("Predicted by your home server's ride model from this ride's history, the weather, shows and nearby stops.")
                    }
                }
                if model.showReturnTimes, r.returnLane != nil || r.paidLane != nil {
                    Section {
                        if let lane = r.returnLane { laneRow("Return time", lane, b) }
                        if let lane = r.paidLane { laneRow("Paid return time", lane, b) }
                    } header: {
                        Text("Return times")
                    } footer: {
                        Text("Return time is the window you'd get if you joined the ride's free virtual queue now (like Universal Virtual Line). Paid return time is Lightning Lane or Express Pass. You book these in the park's own app; Park Pulse shows them and can't book them.")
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
        .themedList()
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
        let current = r.status == .operating ? r.postedWait.map(Double.init) : nil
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
                                 series: .value("Line", "Park Pulse"))
                            .foregroundStyle(Theme.teal)
                            .interpolationMethod(.monotone)
                    }
                    RuleMark(x: .value("Now", Date())).foregroundStyle(.secondary.opacity(0.5))
                }
                .chartYAxisLabel("min")
                .frame(height: 180)
                HStack(spacing: 14) {
                    Label("Park's own forecast", systemImage: "line.diagonal").foregroundStyle(Theme.gold)
                    if !curve.isEmpty { Label("Park Pulse's model", systemImage: "line.diagonal").foregroundStyle(Theme.teal) }
                }
                .font(.caption)
                if let low = parkCurve.filter({ $0.at > Date().addingTimeInterval(30 * 60) }).min(by: { $0.minutes < $1.minutes }) {
                    LabeledContent("Park forecast lowest later", value: "\(low.minutes) min at \(Fmt.time(low.at, tz: b.timeZone))")
                }
            }
            if !curve.isEmpty {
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
                Text(accuracy)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if model.hasPrediction(r.id, board: b) {
                Text("No Park Pulse prediction for the rest of today: your home server's forecast for today has ended.")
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

    private var accuracy: String {
        var s = "From the model on your home server."
        if let miss = model.serverModel?.miss {
            s += " On the newest 14 days of history, which it never trained on, it missed by \(String(format: "%.1f", miss)) min on average."
        }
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
            Text("Alerts come while Park Pulse is open, and when iOS lets it check in the background.")
            #else
            Text("Alerts come while Park Pulse is open.")
            #endif
        }
    }
}
