import SwiftUI

/// Rides in the chosen park, ordered by a mix of line length and walk.
struct NowView: View {
    @Environment(PlannerModel.self) private var model
    @State private var showClosed = false

    private struct Row: Identifiable {
        var id: String { ride.id }
        let ride: RideWait
        let usual: Double?
        let walk: Double?
        let score: Double
    }

    var body: some View {
        @Bindable var m = model
        NavigationStack {
            List {
                if let b = model.currentBoard {
                    Section {
                        header(b)
                        if hasWalking {
                            VStack(alignment: .leading, spacing: 2) {
                                Slider(value: $m.walkWeight, in: 0...1)
                                HStack {
                                    Text("Shorter line")
                                    Spacer()
                                    Text("Shorter walk")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        } else {
                            #if os(iOS)
                            Button("Use my location for walking times") { model.location.begin() }
                            #endif
                        }
                        if model.models.isEmpty { LearningNote() }
                    }
                    let rows = rows(for: b)
                    Section(rows.isEmpty ? "Nothing running right now" : "Best next") {
                        ForEach(rows) { r in
                            NavigationLink(value: r.ride.id) { rideRow(r) }
                        }
                    }
                    let others = b.rides.filter { $0.status != .operating || $0.wait == nil }
                    if !others.isEmpty {
                        Section {
                            DisclosureGroup("Not posting a wait (\(others.count))", isExpanded: $showClosed) {
                                ForEach(others.sorted { $0.name < $1.name }) { r in
                                    NavigationLink(value: r.id) {
                                        HStack {
                                            Text(r.name)
                                            Spacer()
                                            WaitBadge(ride: r)
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else if let e = model.parks.lastError {
                    Text(e).foregroundStyle(.secondary)
                } else {
                    ProgressView("Getting live waits")
                }
            }
            .navigationTitle(model.currentBoard?.name ?? "ParkWait")
            .navigationDestination(for: String.self) { id in
                if let b = model.parks.boards.first(where: { $0.rides.contains { $0.id == id } || $0.greetings.contains { $0.id == id } }) {
                    RideDetailView(rideId: id, parkId: b.id)
                }
            }
            .toolbar {
                ToolbarItem { ParkPicker() }
            }
            .refreshable { model.parks.refreshNow() }
        }
        #if os(iOS)
        .onAppear { if model.location.status != .notDetermined { model.location.begin() } }
        #endif
    }

    private var hasWalking: Bool {
        #if os(iOS)
        return model.location.point != nil && !model.parks.places.isEmpty
        #else
        return false
        #endif
    }

    @ViewBuilder
    private func header(_ b: ParkBoard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let h = b.mainHours, let o = h.opening, let c = h.closing {
                    Text("\(Fmt.time(o, tz: b.timeZone)) to \(Fmt.time(c, tz: b.timeZone))")
                } else {
                    Text("No hours listed today")
                }
                Spacer()
                Text(Fmt.ago(b.liveUpdated)).foregroundStyle(.secondary)
            }
            .font(.footnote)
            if let o = model.weather.outlook[b.id], let start = o.rainStarts {
                Label(start.timeIntervalSinceNow < 300 ? "Rain now" : "Rain from \(Fmt.time(start, tz: b.timeZone))",
                      systemImage: "cloud.rain")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.teal)
            }
        }
    }

    private func rows(for b: ParkBoard) -> [Row] {
        let open = b.rides.filter { $0.status == .operating && $0.wait != nil }
        let ww = hasWalking ? model.walkWeight : 0
        return open.map { r in
            let walk = model.walkMinutes(to: r.id)
            let wait = Double(r.wait ?? 0)
            // Both sides in minutes; the slider sets how much each counts.
            let score = (1 - ww) * 2 * wait + ww * 2 * (walk ?? 0)
            return Row(ride: r, usual: model.usualNow(r.id, board: b), walk: walk, score: score)
        }
        .sorted { $0.score != $1.score ? $0.score < $1.score : $0.ride.name < $1.ride.name }
    }

    private func rideRow(_ r: Row) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(r.ride.name).font(.body.weight(.semibold))
                    if model.alerts.watch(for: r.ride.id) != nil {
                        Image(systemName: "bell.fill").font(.caption).foregroundStyle(Theme.gold)
                    }
                }
                HStack(spacing: 10) {
                    if let u = r.usual, let w = r.ride.wait {
                        let diff = Double(w) - u
                        if abs(diff) < 5 {
                            Text("About usual")
                        } else {
                            Text("\(Int(abs(diff).rounded())) \(diff > 0 ? "over" : "under") usual")
                                .foregroundStyle(diff > 0 ? Theme.rose : Theme.teal)
                        }
                    }
                    if let walk = r.walk {
                        Label("\(max(1, Int(walk.rounded()))) min", systemImage: "figure.walk")
                    }
                    if let sr = r.ride.singleRider { Text("Single rider \(sr)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            WaitBadge(ride: r.ride)
        }
    }
}
