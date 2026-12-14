import SwiftUI

/// How busy each park is now and over the next three hours, and where lines are shortest.
struct ParkHopView: View {
    @Environment(PlannerModel.self) private var model

    private struct Load: Identifiable {
        var id: String { board.id }
        let board: ParkBoard
        let now: Double?
        let usual: Double?
        let next: Double?
        let open: Bool
    }

    var body: some View {
        NavigationStack {
            List {
                let loads = model.parks.boards.map(load)
                let candidates = loads.filter { $0.open && ($0.next ?? $0.now) != nil }
                if let best = candidates.min(by: { ($0.next ?? $0.now)! < ($1.next ?? $1.now)! }), candidates.count > 1 {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Shortest lines").font(.subheadline).foregroundStyle(.secondary)
                            Text(best.board.name).font(.title2.weight(.bold)).foregroundStyle(Theme.gold)
                            Text(best.next != nil ? "Lowest average expected over the next 3 hours." : "Lowest average right now.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("Parks") {
                    ForEach(loads) { l in row(l) }
                }
                if model.parkModel(model.parks.boards.first?.id ?? "") == nil, !model.parks.boards.isEmpty {
                    Section { LearningNote() }
                }
            }
            .navigationTitle("Park hop")
            .refreshable { model.parks.refreshNow() }
        }
    }

    private func load(_ b: ParkBoard) -> Load {
        let now = model.averageNow(b)
        let pk = HistoryStore.parkKey(b.id)
        let usual = model.usualNow(pk, board: b)
        let curve = model.curveToday(pk, board: b, current: now)
        let soon = curve.filter { $0.at < Date().addingTimeInterval(3 * 3600) }
        let next = soon.isEmpty ? nil : soon.map(\.minutes).reduce(0, +) / Double(soon.count)
        return Load(board: b, now: now, usual: usual, next: next, open: model.isOpenNow(b))
    }

    private func row(_ l: Load) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(l.board.name).font(.headline)
                Spacer()
                if let n = l.now {
                    Text("\(Fmt.minutes(n)) min avg").font(.headline.monospacedDigit()).foregroundStyle(Theme.waitColor(Int(n)))
                } else {
                    Text(l.open ? "No waits posted" : "Closed").foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                if let n = l.now, let u = l.usual {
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
