import SwiftUI

/// Rides in the chosen park, ordered by a mix of line length and walk, with the park's day around them.
struct NowView: View {
    @Environment(PlannerModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var booking: DiningWait?
    @State private var showClosed = false
    @State private var search = ""
    @State private var filter: RideFilter = .all

    enum RideFilter: String, CaseIterable, Identifiable {
        case all, favorites, short, returnTime, singleRider
        var id: String { rawValue }

        var label: String {
            switch self {
            case .all: return "All"
            case .favorites: return "Favorites"
            case .short: return "20 min or less"
            case .returnTime: return "Return times"
            case .singleRider: return "Single rider"
            }
        }

        var symbol: String {
            switch self {
            case .all: return "list.bullet"
            case .favorites: return "star.fill"
            case .short: return "hare.fill"
            case .returnTime: return "bolt.fill"
            case .singleRider: return "person.fill"
            }
        }
    }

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
                        HeroCard(board: b)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    picksSection(b)
                    Section {
                        chips
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .listRowBackground(Color.clear)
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
                            Button {
                                model.location.begin()
                            } label: {
                                Label("Use my location for walking times", systemImage: "location")
                            }
                            #endif
                        }
                        if !model.hasPredictions(b) { LearningNote() }
                    }
                    let rows = rows(for: b)
                    Section(rows.isEmpty ? emptyTitle : "Best next") {
                        ForEach(rows) { r in
                            NavigationLink(value: r.ride.id) { rideRow(r, b) }
                                .swipeActions(edge: .leading) { favoriteButton(r.ride.id) }
                                .contextMenu { favoriteButton(r.ride.id) }
                        }
                    }
                    showsSection(b)
                    meetsSection(b)
                    diningSection(b)
                    let others = matching(b.rides.filter { $0.status != .operating || $0.wait == nil })
                    if !others.isEmpty {
                        Section {
                            DisclosureGroup("Not posting a wait (\(others.count))", isExpanded: $showClosed) {
                                ForEach(others.sorted { $0.name < $1.name }) { r in
                                    NavigationLink(value: r.id) {
                                        HStack {
                                            Text(r.name)
                                            if model.isFavorite(r.id) {
                                                Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.gold)
                                            }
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
            .themedList()
            .task(id: model.currentBoard?.id) { model.refreshSoon(force: true) }
            .onChange(of: model.showReturnTimes) { _, on in if !on, filter == .returnTime { filter = .all } }
            .searchable(text: $search, prompt: "Rides, shows, dining")
            .navigationTitle(model.currentBoard?.name ?? "Park Pulse")
            .navigationDestination(for: String.self) { id in
                if let b = model.parks.boards.first(where: { $0.rides.contains { $0.id == id } || $0.greetings.contains { $0.id == id } }) {
                    RideDetailView(rideId: id, parkId: b.id)
                }
            }
            .toolbar {
                ToolbarItem { ParkPicker() }
                ToolbarItem {
                    #if os(macOS)
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                    #else
                    Button { model.showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    #endif
                }
            }
            .refreshable { model.parks.refreshNow() }
        }
        #if os(iOS)
        .onAppear { if model.location.status != .notDetermined { model.location.begin() } }
        #endif
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return search.isEmpty ? "Nothing running right now" : "No rides match"
        case .favorites: return model.favorites.isEmpty ? "No favorites yet. Swipe right on a ride to star it." : "No favorites running right now"
        default: return "No rides match"
        }
    }

    private var hasWalking: Bool {
        #if os(iOS)
        return model.location.point != nil && !model.parks.places.isEmpty
        #else
        return false
        #endif
    }

    // MARK: - Filters

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(RideFilter.allCases.filter { $0 != .returnTime || model.showReturnTimes }) { f in
                    Button {
                        withAnimation(.snappy) { filter = f }
                    } label: {
                        Label(f.label, systemImage: f.symbol)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(filter == f ? Theme.gold : Theme.card, in: Capsule())
                            .foregroundStyle(filter == f ? Color.black : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func matching(_ list: [RideWait]) -> [RideWait] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return list.filter { r in
            if !q.isEmpty && !r.name.localizedCaseInsensitiveContains(q) { return false }
            switch filter {
            case .all: return true
            case .favorites: return model.isFavorite(r.id)
            case .short: return r.status == .operating && (r.wait ?? 999) <= 20
            case .returnTime: return r.returnLane != nil || r.paidLane != nil
            case .singleRider: return r.singleRider != nil
            }
        }
    }

    private func rows(for b: ParkBoard) -> [Row] {
        let open = matching(b.rides.filter { $0.status == .operating && $0.wait != nil })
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

    @ViewBuilder
    private func favoriteButton(_ id: String) -> some View {
        Button {
            model.toggleFavorite(id)
        } label: {
            Label(model.isFavorite(id) ? "Unstar" : "Star", systemImage: model.isFavorite(id) ? "star.slash" : "star")
        }
        .tint(Theme.gold)
    }

    private func rideRow(_ r: Row, _ b: ParkBoard) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(r.ride.name).font(.body.weight(.semibold))
                    if model.isFavorite(r.ride.id) {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.gold)
                    }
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
                if model.showReturnTimes, r.ride.returnLane != nil || r.ride.paidLane != nil {
                    HStack(spacing: 10) {
                        if let lane = r.ride.returnLane { ReturnChip(title: "Return", window: lane, tz: b.timeZone) }
                        if let lane = r.ride.paidLane { ReturnChip(title: "Paid", window: lane, tz: b.timeZone) }
                    }
                }
            }
            Spacer()
            WaitBadge(ride: r.ride)
        }
    }

    // MARK: - Next hour

    @ViewBuilder
    private func picksSection(_ b: ParkBoard) -> some View {
        if model.showPicks, model.homeServer.isSetUp, filter == .all, search.isEmpty {
            let picks = model.picks(b.id)
            Section {
                if let s = model.soon[b.id] {
                    if !s.ready {
                        Text("Your home server is still training the ride model on the history. Picks show here once it's done.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if picks.isEmpty {
                        Text("No ride is far off its usual in the next hour.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Array(picks.prefix(8))) { p in
                        NavigationLink(value: p.id) { pickRow(p) }
                    }
                    if !s.closures.isEmpty {
                        ForEach(s.closures, id: \.key) { c in
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(c.show ?? "Show"): \(c.what)").font(.subheadline)
                                    Text("Until \(Fmt.time(Date(timeIntervalSince1970: c.to), tz: b.timeZone)). Approximate area, from \(c.source).")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "nosign").foregroundStyle(Theme.rose)
                            }
                        }
                    }
                } else if let e = model.soonError {
                    Text(e).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ProgressView("Asking your home server")
                }
            } header: {
                Label("Next hour", systemImage: "sparkles")
            } footer: {
                if let m = model.soon[b.id]?.measured, let a = m.miss30, let same = m.miss30StaysSame {
                    Text("Predicted. Tested on days it never trained on, 30 minutes ahead it was off by about \(Int(a.rounded())) min, against \(Int(same.rounded())) min for assuming the wait stays the same.\(model.walkMinutes(to: picks.first?.id ?? "") == nil ? " Turn on location to count your walk." : "")")
                }
            }
        }
    }

    private func pickRow(_ p: RidePick) -> some View {
        HStack(spacing: 12) {
            Image(systemName: p.kind.symbol)
                .font(.title3)
                .foregroundStyle(p.kind == .shortNow ? Theme.teal : p.kind == .dropsSoon ? Theme.gold : Theme.rose)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(.body.weight(.semibold))
                Text(p.title).font(.caption.weight(.semibold))
                    .foregroundStyle(p.kind == .shortNow ? Theme.teal : p.kind == .dropsSoon ? Theme.gold : Theme.rose)
                Text(p.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            let m = Int(((p.kind == .dropsSoon ? p.then : p.arrive) / 5).rounded()) * 5
            VStack(spacing: 0) {
                Text("\(m)").font(.title2.weight(.heavy).monospacedDigit())
                Text("min").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Theme.waitColor(m))
            .frame(minWidth: 56)
        }
    }

    // MARK: - Rest of the park

    @ViewBuilder
    private func showsSection(_ b: ParkBoard) -> some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        let soon = b.showsToday
            .filter { $0.start > Date().addingTimeInterval(-5 * 60) }
            .filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
        if !soon.isEmpty, filter == .all {
            Section("Shows coming up") {
                ForEach(Array(soon.prefix(8))) { s in
                    HStack {
                        Image(systemName: "theatermasks.fill").foregroundStyle(Theme.gold)
                        Text(s.name)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(Fmt.time(s.start, tz: b.timeZone)).font(.subheadline.weight(.semibold).monospacedDigit())
                            Text(Self.untilText(s.start)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private static func untilText(_ d: Date) -> String {
        let mins = Int(d.timeIntervalSinceNow / 60)
        if mins <= 0 { return "Starting" }
        if mins < 60 { return "in \(mins) min" }
        return "in \(mins / 60) h \(mins % 60) min"
    }

    @ViewBuilder
    private func meetsSection(_ b: ParkBoard) -> some View {
        let meets = matching(b.greetings).filter { $0.status == .operating }
            .sorted { ($0.wait ?? 999) != ($1.wait ?? 999) ? ($0.wait ?? 999) < ($1.wait ?? 999) : $0.name < $1.name }
        if !meets.isEmpty, filter == .all || filter == .favorites || filter == .short {
            Section("Character meets") {
                ForEach(meets) { r in
                    NavigationLink(value: r.id) {
                        HStack {
                            Image(systemName: "person.2.fill").foregroundStyle(Theme.teal)
                            Text(r.name)
                            Spacer()
                            WaitBadge(ride: r)
                        }
                    }
                    .swipeActions(edge: .leading) { favoriteButton(r.id) }
                }
            }
        }
    }

    @ViewBuilder
    private func diningSection(_ b: ParkBoard) -> some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        let list = b.dining
            .filter { $0.wait != nil }
            .filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            .filter { filter != .favorites || model.isFavorite($0.id) }
        if !list.isEmpty, filter == .all || filter == .favorites {
            Section {
                ForEach(list) { d in
                    HStack {
                        Image(systemName: "fork.knife").foregroundStyle(Theme.teal)
                        Text(d.name)
                        if model.isFavorite(d.id) {
                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.gold)
                        }
                        Spacer()
                        if let w = d.wait {
                            Text("\(w) min").font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Theme.waitColor(w))
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { booking = d }
                    .swipeActions(edge: .leading) { favoriteButton(d.id) }
                }
            } header: {
                Text("Dining walk-up waits")
            } footer: {
                Text("As the park lists it, for the smallest party size it posts. Tap a place to join its walk-up list or book.")
            }
            .confirmationDialog(booking?.name ?? "", isPresented: Binding(get: { booking != nil }, set: { if !$0 { booking = nil } }), titleVisibility: .visible) {
                Button("Join the walk-up list") { openURL(DisneyBooking.walkUp) }
                Button("Make a reservation") { openURL(DisneyBooking.reserve) }
            } message: {
                Text("Opens Disney World's page. Walk-up lists are joined in the My Disney Experience app.")
            }
        }
    }
}

/// The top of the Now screen: open or closed, hours, weather and how busy it is against usual.
struct HeroCard: View {
    @Environment(PlannerModel.self) private var model
    let board: ParkBoard

    var body: some View {
        let b = board
        let open = model.isOpenNow(b)
        let running = b.rides.filter { $0.status == .operating }.count
        let down = b.rides.filter { $0.status == .down }.count
        let avg = model.averageNow(b)
        let known = model.predictedRides(b)
        let same = model.averageNow(b, among: known)
        let usual = usualAverage(b)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text(open ? "Open" : "Closed")
                    .font(.caption.weight(.heavy))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(open ? Theme.teal : Theme.rose, in: Capsule())
                    .foregroundStyle(.black)
                if let h = b.mainHours, let o = h.opening, let c = h.closing {
                    Text("\(Fmt.time(o, tz: b.timeZone)) to \(Fmt.time(c, tz: b.timeZone))")
                        .font(.subheadline.weight(.semibold))
                } else {
                    Text("No hours listed today").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if let w = model.weather.current[b.id] {
                    HStack(spacing: 4) {
                        Image(systemName: w.symbol).symbolRenderingMode(.multicolor)
                        Text(Self.temp(w))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(w.words), \(Self.temp(w))")
                }
            }
            HStack(alignment: .bottom, spacing: 18) {
                stat(avg.map { Fmt.minutes($0) } ?? "-", "avg wait", avg.map { Theme.waitColor(Int($0)) } ?? Theme.dim)
                stat("\(running)", "running", Theme.teal)
                stat("\(down)", "down", down > 0 ? Theme.rose : Theme.dim)
                Spacer()
                if let a = same, let u = usual {
                    let diff = a - u
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(abs(diff) < 4 ? "About usual" : diff > 0 ? "Busier than usual" : "Quieter than usual")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(abs(diff) < 4 ? Color.primary : diff > 0 ? Theme.rose : Theme.teal)
                        Text("Usual now \(Fmt.minutes(u)) min on \(known.count) ride\(known.count == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            bandsRow(b)
            HStack {
                if let o = model.weather.outlook[b.id], let start = o.rainStarts {
                    Label(start.timeIntervalSinceNow < 300 ? "Rain now" : "Rain from \(Fmt.time(start, tz: b.timeZone))",
                          systemImage: "cloud.rain")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.teal)
                } else if let w = model.weather.current[b.id], !w.words.isEmpty {
                    Text(w.words).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Fmt.ago(b.liveUpdated)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(
            LinearGradient(colors: [Theme.card, Theme.night], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20)
        )
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line, lineWidth: 1))
    }

    static func temp(_ w: WeatherService.Current) -> String {
        let f = MeasurementFormatter()
        f.unitStyle = .short
        f.numberFormatter.maximumFractionDigits = 0
        // Follows the device's region (Fahrenheit in the US).
        return f.string(from: w.temperature)
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// MagicBands: what this phone hears now, and the last 15 minutes from every paired phone in this park.
    @ViewBuilder
    private func bandsRow(_ b: ParkBoard) -> some View {
        let d = model.bandDensity[b.id]
        #if os(iOS)
        let here = model.countBands && model.inParkForAlerts == b.id ? model.bands.count : nil
        #else
        let here: Int? = nil
        #endif
        if here != nil || d?.now != nil {
            HStack(spacing: 6) {
                Image(systemName: "wave.3.right").foregroundStyle(Theme.gold)
                if let here {
                    Text("\(here) MagicBand\(here == 1 ? "" : "s") near you")
                        .font(.footnote.weight(.semibold))
                }
                if let n = d?.now {
                    Text(here == nil ? "\(Int(n.bands.rounded())) MagicBands heard, last 15 min" : "· \(Int(n.bands.rounded())) avg last 15 min")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let n = d?.now, let u = d?.usual {
                    Text(n.bands > u.bands * 1.2 ? "· more than usual" : n.bands < u.bands * 0.8 ? "· fewer than usual" : "· about usual")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private func usualAverage(_ b: ParkBoard) -> Double? {
        model.usualNow(HistoryStore.parkKey(b.id), board: b)
    }
}
