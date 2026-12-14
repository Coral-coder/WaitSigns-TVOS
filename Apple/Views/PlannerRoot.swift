import SwiftUI

struct PlannerRoot: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        TabView {
            NowView()
                .tabItem { Label("Now", systemImage: "clock") }
            ParkMapView()
                .tabItem { Label("Map", systemImage: "map") }
            PlanView()
                .tabItem { Label("Plan", systemImage: "calendar") }
            #if os(iOS)
            DayView()
                .tabItem { Label("Day", systemImage: "figure.walk") }
            #endif
            SignTab()
                .tabItem { Label("Sign", systemImage: "sparkles.tv") }
        }
    }
}

/// Park hop and the days ahead, under one tab.
struct PlanView: View {
    enum Part: String, CaseIterable, Identifiable {
        case hop = "Park hop", ahead = "Days ahead", crowds = "Crowds", together = "Together"
        var id: String { rawValue }
    }

    @State private var part: Part = .hop

    var body: some View {
        VStack(spacing: 0) {
            Picker("Plan", selection: $part) {
                ForEach(Part.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.vertical, 8)
            switch part {
            case .hop: ParkHopView()
            case .ahead: AheadView()
            case .crowds: CrowdsView()
            case .together: TogetherView()
            }
        }
    }
}

// MARK: - Small shared pieces

enum Fmt {
    static func time(_ d: Date, tz: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = tz
        f.dateFormat = "h:mm a"
        return f.string(from: d)
    }

    static func minutes(_ v: Double) -> String {
        // Parks post waits in steps of five; predictions read the same way.
        "\(Int((v / 5).rounded()) * 5)"
    }

    static func ago(_ d: Date?) -> String {
        guard let d else { return "Not updated yet" }
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "Updated just now" : "Updated \(m) min ago"
    }
}

/// Says plainly when there isn't enough recorded yet to predict.
struct LearningNote: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        let days = model.daysLearned
        VStack(alignment: .leading, spacing: 4) {
            Label("Still learning", systemImage: "brain")
                .font(.headline)
                .foregroundStyle(Theme.gold)
            Text(days == 0
                 ? "No waits recorded yet. ParkWait records every reading it gets, and copies what the Apple TV has recorded when it's on the same network."
                 : "\(days) day\(days == 1 ? "" : "s") of waits recorded. Predictions start once a ride has \(WaitModel.minDays) days.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct WaitBadge: View {
    let ride: RideWait

    var body: some View {
        Group {
            if ride.status == .operating, let w = ride.wait {
                VStack(spacing: 0) {
                    Text("\(w)").font(.title2.weight(.heavy).monospacedDigit())
                    Text("min").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(Theme.waitColor(w))
            } else {
                Text(ride.status == .operating ? (ride.note == nil ? "Open" : "Queue") : ride.status.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ride.status == .operating ? Theme.teal : Theme.dim)
            }
        }
        .frame(minWidth: 56)
    }
}

struct ParkPicker: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        @Bindable var m = model
        if model.parks.boards.count > 1 {
            Picker("Park", selection: Binding(
                get: { model.selectedParkId ?? model.parks.boards.first?.id ?? "" },
                set: { m.selectedParkId = $0 })) {
                ForEach(model.parks.boards) { b in Text(b.name).tag(b.id) }
            }
            .pickerStyle(.menu)
        }
    }
}

extension PlannerModel {
    var currentBoard: ParkBoard? {
        parks.boards.first { $0.id == selectedParkId } ?? parks.boards.first
    }

    /// Average standby of the operating rides right now.
    func averageNow(_ b: ParkBoard) -> Double? {
        let w = b.rides.filter { $0.status == .operating }.compactMap(\.wait)
        return w.count >= 3 ? Double(w.reduce(0, +)) / Double(w.count) : nil
    }

    func isOpenNow(_ b: ParkBoard) -> Bool {
        guard let o = b.mainHours?.opening, let c = b.mainHours?.closing else {
            return b.rides.contains { $0.status == .operating }
        }
        let now = Date()
        return now >= o && now < c
    }
}
