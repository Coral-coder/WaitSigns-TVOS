import Charts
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
                }
                curveSection(r, b)
                watchSection(r, b)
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
        .onAppear { maxWait = model.alerts.watch(for: rideId)?.maxWait ?? max(10, ((ride?.wait ?? 40) / 2 / 5) * 5) }
    }

    @ViewBuilder
    private func curveSection(_ r: RideWait, _ b: ParkBoard) -> some View {
        let current = r.status == .operating ? r.wait.map(Double.init) : nil
        let curve = model.curveToday(r.id, board: b, current: current)
        Section("Rest of today") {
            if let m = model.model(for: r.id), !curve.isEmpty {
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
                if let best = model.bestLater(r.id, board: b, current: current) {
                    LabeledContent("Shortest later", value: "~\(Fmt.minutes(best.minutes)) min at \(Fmt.time(best.at, tz: b.timeZone))")
                }
                Text(accuracy(m))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if model.model(for: r.id) != nil {
                Text("No prediction for the rest of today: it hasn't been seen running later than this.")
                    .foregroundStyle(.secondary)
            } else {
                LearningNote()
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
