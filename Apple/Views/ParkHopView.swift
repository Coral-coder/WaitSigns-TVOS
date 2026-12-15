import SwiftUI

/// How busy each park is now and over the next three hours, and where lines are shortest.
struct ParkHopView: View {
    @Environment(PlannerModel.self) private var model

    private struct Load: Identifiable {
        var id: String { board.id }
        let board: ParkBoard
        let now: Double?
        /// The average now over only the rides the server predicts, to set against `usual` and `next`.
        let same: Double?
        let usual: Double?
        let next: Double?
        let open: Bool
    }

    var body: some View {
        NavigationStack {
            List {
                let loads = model.parks.boards.map(load)
                let open = loads.filter(\.open)
                // Compare like with like: the predicted next 3 hours when every open park has one, else now.
                let useNext = !open.isEmpty && open.allSatisfy { $0.next != nil }
                let candidates = open.filter { (useNext ? $0.next : $0.now) != nil }
                if let best = candidates.min(by: { (useNext ? $0.next : $0.now)! < (useNext ? $1.next : $1.now)! }), candidates.count > 1 {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Shortest lines").font(.subheadline).foregroundStyle(.secondary)
                            Text(best.board.name).font(.title2.weight(.bold)).foregroundStyle(Theme.gold)
                            Text(useNext ? "Lowest average expected over the next 3 hours." : "Lowest average right now.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("Parks") {
                    ForEach(loads) { l in row(l) }
                }
                if !model.parks.boards.isEmpty, !model.parks.boards.contains(where: { model.hasPredictions($0) }) {
                    Section { LearningNote() }
                }
            }
            .themedList()
            .navigationTitle("Park hop")
            .refreshable { model.parks.refreshNow() }
        }
    }

    private func load(_ b: ParkBoard) -> Load {
        let l = model.parkLoad(b)
        return Load(board: b, now: l.now, same: l.same, usual: l.usual, next: l.next, open: model.isOpenNow(b))
    }

    private func row(_ l: Load) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(l.board.name).font(.headline)
                if model.inParkForAlerts == l.board.id {
                    Label("You're here", systemImage: "location.fill").labelStyle(.iconOnly).foregroundStyle(Theme.gold)
                }
                Spacer()
                if let n = l.now {
                    Text("\(Fmt.minutes(n)) min avg").font(.headline.monospacedDigit()).foregroundStyle(Theme.waitColor(Int(n)))
                } else {
                    Text(l.open ? "No waits posted" : "Closed").foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                if let n = l.same, let u = l.usual {
                    let d = n - u
                    Text(abs(d) < 3 ? "About usual" : "\(Int(abs(d).rounded())) min \(d > 0 ? "busier" : "quieter") than usual")
                        .foregroundStyle(abs(d) < 3 ? Color.secondary : (d > 0 ? Theme.rose : Theme.teal))
                }
                if let x = l.next { Text("Next 3 h: ~\(Fmt.minutes(x)) min") }
                if let o = model.weather.outlook[l.board.id], o.rainStarts != nil {
                    Label("Rain", systemImage: "cloud.rain").foregroundStyle(Theme.teal)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let h = l.board.mainHours, let o = h.opening, let c = h.closing {
                Text("Open \(Fmt.time(o, tz: l.board.timeZone)) to \(Fmt.time(c, tz: l.board.timeZone))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
