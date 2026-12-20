import SwiftUI

struct PlannerRoot: View {
    @Environment(PlannerModel.self) private var model

    @State private var tab = UserDefaults.standard.integer(forKey: "startTab")

    var body: some View {
        @Bindable var m = model
        TabView(selection: $tab) {
            NowTab()
                .tabItem { Label("Now", systemImage: "clock") }
                .tag(0)
            ParkMapView()
                .tabItem { Label("Map", systemImage: "map") }
                .tag(1)
            PlanView()
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(2)
            #if os(iOS)
            DayView()
                .tabItem { Label("Day", systemImage: "figure.walk") }
                .tag(3)
            #endif
            SignTab()
                .tabItem { Label("Sign", systemImage: "sparkles.tv") }
                .tag(4)
        }
        .tint(Theme.gold)
        // Rounded letters everywhere, like the park's own signs.
        .fontDesign(.rounded)
        #if os(iOS)
        // MagicBands heard around you, at the top of every tab but the Sign, for a glance at how busy it is.
        .safeAreaInset(edge: .top, spacing: 0) {
            if tab != 4, model.countBands { BandsNearbyBar() }
        }
        .signWhenHalfOpen(model.signWhenHalfOpen, tab: $tab)
        // No status bar on any iPhone or iPad (Info.plist hides it everywhere, sheets included).
        .statusBarHidden(true)
        .findDuo(model)
        #endif
        // A new theme redraws every screen with its colours.
        .id("\(model.themeId)-\(model.themeStamp)")
        .sheet(isPresented: $m.showSettings) { PlannerSettingsView().environment(model) }
        .sheet(isPresented: $m.showWalkthrough) { WalkthroughView() }
        .sheet(isPresented: $m.showWhatsNew) { WhatsNewView() }
        .task { await FirstRun.run(model) }
        .onChange(of: model.hopRequested) { tab = 2 }
        .onAppear { if model.hopRequested > 0 { tab = 2 } }
        .alert(model.hopSuggestion?.title ?? "", isPresented: Binding(
            get: { model.hopSuggestion != nil },
            set: { if !$0 { m.hopSuggestion = nil } }), presenting: model.hopSuggestion) { _ in
            Button("Show Park hop") { model.openParkHop() }
            Button("Not now", role: .cancel) {}
        } message: { s in
            Text(s.body)
        }
        // A new pairing, or a server reached again, fetches predictions straight away.
        .task(id: "\(model.homeServer.isSetUp)\(model.homeServer.status?.model?.ts ?? 0)") { model.refreshPredictions(force: true) }
    }
}

/// Park hop and the days ahead, under one tab.
struct PlanView: View {
    enum Part: String, CaseIterable, Identifiable {
        case hop = "Park hop", ahead = "Days ahead", crowds = "Crowds", together = "Together"
        var id: String { rawValue }
    }

    @Environment(PlannerModel.self) private var model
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
        .onChange(of: model.hopRequested) { part = .hop }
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

/// Says plainly why there's no prediction to show. Predictions come only from the model on the home server.
struct LearningNote: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        let (title, text) = words
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: "server.rack")
                .font(.headline)
                .foregroundStyle(Theme.gold)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var words: (String, String) {
        if !model.homeServer.isSetUp {
            return ("Pair your home server", "Predictions come from the model on your home server. Pair it in Settings.")
        }
        if let e = model.predictionError {
            return ("Can't reach your home server", e)
        }
        if !model.predictionsTried {
            return ("Getting predictions", "Asking your home server for its predictions.")
        }
        return ("No prediction here yet",
                "Your home server has no history for this yet. It adds a ride at its nightly retrain once it has recorded about 200 quarter-hours of its waits.")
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
                .shadow(color: Theme.waitColor(w).opacity(0.55), radius: 6)
            } else {
                Text(ride.status == .operating ? (ride.note == nil ? "Open" : "Queue") : ride.status.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ride.status == .operating ? Theme.teal : Theme.dim)
            }
        }
        .frame(minWidth: 56)
    }
}

#if os(iOS)
/// One line at the top: how many MagicBands this phone heard over the last minute.
struct BandsNearbyBar: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        let b = model.bands
        HStack(spacing: 6) {
            Image(systemName: "wave.3.right").foregroundStyle(Theme.gold)
            if let n = b.count {
                Text("\(n) MagicBand\(n == 1 ? "" : "s") nearby").monospacedDigit()
            } else if b.scanning {
                Text("Counting MagicBands nearby")
            } else {
                Text("MagicBands nearby: Bluetooth is off")
            }
        }
        .font(.footnote.weight(.semibold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(.bar)
    }
}
#endif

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

    /// Average standby of the operating rides right now; with `among`, only over those rides
    /// (the ones the server's park average covers, so the two compare like for like).
    func averageNow(_ b: ParkBoard, among ids: Set<String>? = nil) -> Double? {
        let w = b.rides.filter { $0.status == .operating && (ids?.contains($0.id) ?? true) }.compactMap(\.wait)
        let need = ids.map { min(3, max(1, $0.count)) } ?? 3
        return w.count >= need ? Double(w.reduce(0, +)) / Double(w.count) : nil
    }

    func isOpenNow(_ b: ParkBoard) -> Bool {
        guard let o = b.mainHours?.opening, let c = b.mainHours?.closing else {
            return b.rides.contains { $0.status == .operating }
        }
        let now = Date()
        return now >= o && now < c
    }
}
